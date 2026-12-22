@tool
class_name FluidSSFRCompositorEffect
extends CompositorEffect

## POST_TRANSPARENT CompositorEffect implementing Narrow-Range Screen-Space
## Fluid Rendering (Truong & Yuksel, ACM I3D 2018) on Vulkan compute.
## Renders detached 3D liquid particles (waterfalls, curling breaking waves,
## heavy splashes) as contiguous glossy refractive 3D liquid sheets with exact
## depth occlusion against opaque geometry and foreground SWE water waves.

var particle_pool_rid: RID
var max_particles: int = 65536
## Drawn radius / radius of a sphere holding the particle's volume. Above 1 so neighbours overlap.
var radius_scale: float = 1.7
var stretch_factor: float = 0.30
## Distance (m) over which particle bumps are smoothed into a surface.
var smoothing_radius: float = 0.07
## Upper limit for that in half-resolution pixels.
var max_filter_radius: int = 9
var narrow_range_thresh: float = 0.12
var sun_direction: Vector3 = Vector3(0.42, 0.76, 0.49).normalized()
## Linear light colour times energy.
var sun_color: Color = Color(1.0, 1.0, 1.0)
var absorption_rgb: Vector3 = Vector3(0.55, 0.16, 0.075)
var scatter_color: Color = Color(0.015, 0.085, 0.125)
var refraction_strength: float = 0.048
## Linear radiance of the sky, set from the environment.
var sky_horizon: Color = Color(0.45, 0.58, 0.75)
var sky_zenith: Color = Color(0.12, 0.25, 0.5)
## Optical depth of a metre of fully aerated water.
var foam_density: float = 32.0
var enabled_render: bool = true

var _rd: RenderingDevice
var _clear_shader: RID
var _clear_pipeline: RID
var _splat_shader: RID
var _splat_pipeline: RID
var _filter_shader: RID
var _filter_pipeline: RID
var _comp_shader: RID
var _comp_pipeline: RID
var _sampler_nearest: RID
var _sampler_linear: RID
var _cam_ubo: RID
var _comp_ubo: RID

var _color_copy_tex: RID
var _depth_buf: RID
var _thick_buf: RID
var _foam_buf: RID
var _ping_a_tex: RID
var _ping_b_tex: RID

var _cached_full: Vector2i = Vector2i.ZERO
var _cached_half: Vector2i = Vector2i.ZERO
var _initialized: bool = false


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	access_resolved_depth = true
	access_resolved_color = true
	needs_motion_vectors = false
	needs_normal_roughness = false
	RenderingServer.call_on_render_thread(_init_compute)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		var rd := _rd
		var to_free: Array[RID] = [
			_color_copy_tex, _depth_buf, _thick_buf, _foam_buf,
			_ping_a_tex, _ping_b_tex, _cam_ubo, _comp_ubo,
			_sampler_nearest, _sampler_linear,
			_clear_pipeline, _splat_pipeline, _filter_pipeline, _comp_pipeline,
			_clear_shader, _splat_shader, _filter_shader, _comp_shader,
		]
		_color_copy_tex = RID()
		_depth_buf = RID()
		_thick_buf = RID()
		_foam_buf = RID()
		_ping_a_tex = RID()
		_ping_b_tex = RID()
		_cam_ubo = RID()
		_comp_ubo = RID()
		if rd != null:
			RenderingServer.call_on_render_thread(func() -> void:
				for r in to_free:
					if r.is_valid():
						rd.free_rid(r)
			)


func _init_compute() -> void:
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		return

	var base_dir: String = (get_script() as Script).resource_path.get_base_dir()
	_clear_shader = _load_shader(base_dir.path_join("shaders/ssfr_clear.glsl"))
	_splat_shader = _load_shader(base_dir.path_join("shaders/ssfr_splat.glsl"))
	_filter_shader = _load_shader(base_dir.path_join("shaders/ssfr_narrow_range.glsl"))
	_comp_shader = _load_shader(base_dir.path_join("shaders/ssfr_composite.glsl"))
	if not _clear_shader.is_valid() or not _splat_shader.is_valid() or not _filter_shader.is_valid() or not _comp_shader.is_valid():
		return

	_clear_pipeline = _rd.compute_pipeline_create(_clear_shader)
	_splat_pipeline = _rd.compute_pipeline_create(_splat_shader)
	_filter_pipeline = _rd.compute_pipeline_create(_filter_shader)
	_comp_pipeline = _rd.compute_pipeline_create(_comp_shader)

	var sn := RDSamplerState.new()
	sn.min_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
	sn.mag_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
	sn.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	sn.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	_sampler_nearest = _rd.sampler_create(sn)

	var sl := RDSamplerState.new()
	sl.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	sl.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	sl.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	sl.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	_sampler_linear = _rd.sampler_create(sl)

	# CameraUBO: 3*mat4 (192B) + ivec4 (16B) + vec4 (16B) = 224B
	var z_cam := PackedByteArray()
	z_cam.resize(224)
	_cam_ubo = _rd.uniform_buffer_create(224, z_cam)

	# CompositeUBO: 2*mat4 (128B) + ivec4 (16B) + 6*vec4 (96B) = 240B
	var z_comp := PackedByteArray()
	z_comp.resize(240)
	_comp_ubo = _rd.uniform_buffer_create(240, z_comp)

	_initialized = true


func _load_shader(path: String) -> RID:
	var sf: RDShaderFile = load(path) as RDShaderFile
	if sf == null:
		push_error("FluidSSFRCompositorEffect: Failed to load %s" % path)
		return RID()
	var spirv: RDShaderSPIRV = sf.get_spirv()
	if spirv.compile_error_compute != "":
		push_error("FluidSSFRCompositorEffect compile error (%s): %s" % [path, spirv.compile_error_compute])
		return RID()
	return _rd.shader_create_from_spirv(spirv)


func _ensure_buffers(full_sz: Vector2i) -> void:
	@warning_ignore("integer_division")
	var half_sz := Vector2i(maxi(full_sz.x / 2, 1), maxi(full_sz.y / 2, 1))
	if _cached_full == full_sz and _cached_half == half_sz and _color_copy_tex.is_valid():
		return

	for r in [_color_copy_tex, _depth_buf, _thick_buf, _foam_buf, _ping_a_tex, _ping_b_tex]:
		if r.is_valid():
			_rd.free_rid(r) # only this effect uses them, and the device defers the actual free

	var usage: int = (
		RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
		| RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
		| RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
	)

	var cf := RDTextureFormat.new()
	cf.width = full_sz.x
	cf.height = full_sz.y
	cf.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
	cf.texture_type = RenderingDevice.TEXTURE_TYPE_2D
	cf.usage_bits = usage
	_color_copy_tex = _rd.texture_create(cf, RDTextureView.new())

	var pf := RDTextureFormat.new()
	pf.width = half_sz.x
	pf.height = half_sz.y
	pf.format = RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT
	pf.texture_type = RenderingDevice.TEXTURE_TYPE_2D
	pf.usage_bits = usage
	_ping_a_tex = _rd.texture_create(pf, RDTextureView.new())
	_ping_b_tex = _rd.texture_create(pf, RDTextureView.new())

	var half_bytes: int = half_sz.x * half_sz.y * 4
	var zeros := PackedByteArray()
	zeros.resize(half_bytes)
	_depth_buf = _rd.storage_buffer_create(half_bytes, zeros)
	_thick_buf = _rd.storage_buffer_create(half_bytes, zeros)
	_foam_buf = _rd.storage_buffer_create(half_bytes, zeros)

	_cached_full = full_sz
	_cached_half = half_sz


func _pack_mat4_transform(t: Transform3D) -> PackedFloat32Array:
	var b: Basis = t.basis
	var o: Vector3 = t.origin
	# GLSL column-major layout
	return PackedFloat32Array([
		b.x.x, b.x.y, b.x.z, 0.0,
		b.y.x, b.y.y, b.y.z, 0.0,
		b.z.x, b.z.y, b.z.z, 0.0,
		o.x,   o.y,   o.z,   1.0,
	])


func _pack_projection(pr: Projection) -> PackedFloat32Array:
	return PackedFloat32Array([
		pr.x.x, pr.x.y, pr.x.z, pr.x.w,
		pr.y.x, pr.y.y, pr.y.z, pr.y.w,
		pr.z.x, pr.z.y, pr.z.z, pr.z.w,
		pr.w.x, pr.w.y, pr.w.z, pr.w.w,
	])


func _render_callback(p_effect_callback_type: int, p_render_data: RenderData) -> void:
	if not _initialized or not enabled_render or _rd == null:
		return
	if p_effect_callback_type != EFFECT_CALLBACK_TYPE_POST_TRANSPARENT:
		return
	if not particle_pool_rid.is_valid() or max_particles <= 0:
		return

	var buffers: RenderSceneBuffersRD = p_render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	var scene_data: RenderSceneDataRD = p_render_data.get_render_scene_data() as RenderSceneDataRD
	if buffers == null or scene_data == null:
		return

	var full_sz: Vector2i = buffers.get_internal_size()
	if full_sz.x <= 0 or full_sz.y <= 0:
		return

	_ensure_buffers(full_sz)
	var half_sz: Vector2i = _cached_half

	var src_depth: RID = buffers.get_depth_layer(0)
	var src_color: RID = buffers.get_color_layer(0)
	if not src_depth.is_valid() or not src_color.is_valid():
		return

	var view_xf: Transform3D = scene_data.get_cam_transform().affine_inverse()
	var proj: Projection = scene_data.get_cam_projection()
	var inv_proj: Projection = proj.inverse()
	var proj_y_sign: float = -1.0 if proj.y.y < 0.0 else 1.0

	# Pixels per metre at 1 m, half resolution
	var focal_px: float = absf(proj.y.y) * half_sz.y * 0.5

	# Update Camera UBO (224 bytes)
	var cam_bytes := PackedByteArray()
	cam_bytes.append_array(_pack_mat4_transform(view_xf).to_byte_array())
	cam_bytes.append_array(_pack_projection(proj).to_byte_array())
	cam_bytes.append_array(_pack_projection(inv_proj).to_byte_array())
	cam_bytes.append_array(PackedInt32Array([full_sz.x, full_sz.y, half_sz.x, half_sz.y]).to_byte_array())
	cam_bytes.append_array(PackedFloat32Array([float(max_particles), radius_scale, proj_y_sign, stretch_factor]).to_byte_array())
	_rd.buffer_update(_cam_ubo, 0, cam_bytes.size(), cam_bytes)

	# Update Composite UBO (240 bytes)
	var sun_d: Vector3 = sun_direction.normalized()
	var comp_bytes := PackedByteArray()
	comp_bytes.append_array(_pack_mat4_transform(view_xf).to_byte_array())
	comp_bytes.append_array(_pack_projection(proj).to_byte_array())
	comp_bytes.append_array(PackedInt32Array([full_sz.x, full_sz.y, half_sz.x, half_sz.y]).to_byte_array())
	comp_bytes.append_array(PackedFloat32Array([
		sun_d.x, sun_d.y, sun_d.z, 0.0,
		sun_color.r, sun_color.g, sun_color.b, 0.0,
		absorption_rgb.x, absorption_rgb.y, absorption_rgb.z, refraction_strength,
		scatter_color.srgb_to_linear().r, scatter_color.srgb_to_linear().g, scatter_color.srgb_to_linear().b, 0.0,
		sky_horizon.r, sky_horizon.g, sky_horizon.b, proj_y_sign,
		sky_zenith.r, sky_zenith.g, sky_zenith.b, foam_density,
	]).to_byte_array())
	_rd.buffer_update(_comp_ubo, 0, comp_bytes.size(), comp_bytes)

	var gx_full: int = int(ceil(float(full_sz.x) / 8.0))
	var gy_full: int = int(ceil(float(full_sz.y) / 8.0))
	var gx_half: int = int(ceil(float(half_sz.x) / 8.0))
	var gy_half: int = int(ceil(float(half_sz.y) / 8.0))

	# Pass 1: Clear SSFR atomic buffers & copy current scene color
	var u_clr: Array[RDUniform] = [
		_samp_tex_u(0, _sampler_nearest, src_color),
		_img_u(1, _color_copy_tex),
		_ssbo_u(2, _depth_buf),
		_ssbo_u(3, _thick_buf),
		_ssbo_u(4, _foam_buf),
	]
	var uset_clr: RID = UniformSetCacheRD.get_cache(_clear_shader, 0, u_clr)
	var push_clr := PackedInt32Array([full_sz.x, full_sz.y, half_sz.x, half_sz.y]).to_byte_array()
	var cl1: int = _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl1, _clear_pipeline)
	_rd.compute_list_bind_uniform_set(cl1, uset_clr, 0)
	_rd.compute_list_set_push_constant(cl1, push_clr, push_clr.size())
	_rd.compute_list_dispatch(cl1, gx_full, gy_full, 1)
	_rd.compute_list_end()

	# Pass 2: Anisotropic velocity-stretched ellipsoid splatting with scene depth occlusion
	var u_splat: Array[RDUniform] = [
		_ssbo_u(0, particle_pool_rid),
		_samp_tex_u(1, _sampler_nearest, src_depth),
		_ssbo_u(2, _depth_buf),
		_ssbo_u(3, _thick_buf),
		_ssbo_u(4, _foam_buf),
		_ubo_u(5, _cam_ubo),
	]
	var uset_splat: RID = UniformSetCacheRD.get_cache(_splat_shader, 0, u_splat)
	var cl2: int = _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl2, _splat_pipeline)
	_rd.compute_list_bind_uniform_set(cl2, uset_splat, 0)
	_rd.compute_list_dispatch(cl2, int(ceil(float(max_particles) / 128.0)), 1, 1)
	_rd.compute_list_end()

	# Pass 3: Two iterations of separable Narrow-Range Depth Filter (H -> V -> H -> V)
	# Produces silky glassy continuous liquid sheets while preserving razor-sharp silhouettes
	var u_fh0: Array[RDUniform] = [
		_ssbo_u(0, _depth_buf),
		_ssbo_u(1, _thick_buf),
		_ssbo_u(2, _foam_buf),
		_img_u(3, _ping_b_tex),
		_img_u(4, _ping_a_tex),
	]
	var uset_fh0: RID = UniformSetCacheRD.get_cache(_filter_shader, 0, u_fh0)
	var push_fh0 := _pack_filter_push(half_sz, Vector2i(1, 0), 0, 1.0, focal_px)
	var cl3a: int = _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl3a, _filter_pipeline)
	_rd.compute_list_bind_uniform_set(cl3a, uset_fh0, 0)
	_rd.compute_list_set_push_constant(cl3a, push_fh0, push_fh0.size())
	_rd.compute_list_dispatch(cl3a, gx_half, gy_half, 1)
	_rd.compute_list_end()

	var u_fv0: Array[RDUniform] = [
		_ssbo_u(0, _depth_buf),
		_ssbo_u(1, _thick_buf),
		_ssbo_u(2, _foam_buf),
		_img_u(3, _ping_a_tex),
		_img_u(4, _ping_b_tex),
	]
	var uset_fv0: RID = UniformSetCacheRD.get_cache(_filter_shader, 0, u_fv0)
	var push_fv0 := _pack_filter_push(half_sz, Vector2i(0, 1), 1, 1.0, focal_px)
	var cl3b: int = _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl3b, _filter_pipeline)
	_rd.compute_list_bind_uniform_set(cl3b, uset_fv0, 0)
	_rd.compute_list_set_push_constant(cl3b, push_fv0, push_fv0.size())
	_rd.compute_list_dispatch(cl3b, gx_half, gy_half, 1)
	_rd.compute_list_end()

	# Second smooth pass (H -> V reading filtered ping_b -> ping_a -> ping_b)
	var push_fh1 := _pack_filter_push(half_sz, Vector2i(1, 0), 1, 0.6, focal_px)
	var cl3c: int = _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl3c, _filter_pipeline)
	_rd.compute_list_bind_uniform_set(cl3c, uset_fh0, 0)
	_rd.compute_list_set_push_constant(cl3c, push_fh1, push_fh1.size())
	_rd.compute_list_dispatch(cl3c, gx_half, gy_half, 1)
	_rd.compute_list_end()

	var push_fv1 := _pack_filter_push(half_sz, Vector2i(0, 1), 1, 0.6, focal_px)
	var cl3d: int = _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl3d, _filter_pipeline)
	_rd.compute_list_bind_uniform_set(cl3d, uset_fv0, 0)
	_rd.compute_list_set_push_constant(cl3d, push_fv1, push_fv1.size())
	_rd.compute_list_dispatch(cl3d, gx_half, gy_half, 1)
	_rd.compute_list_end()

	# Pass 4: Full-res normal reconstruction, refraction, Beer-Lambert shading & composite
	var u_cmp: Array[RDUniform] = [
		_img_u(0, _ping_b_tex),
		_samp_tex_u(1, _sampler_linear, _color_copy_tex),
		_img_u(2, src_color),
		_ubo_u(3, _comp_ubo),
	]
	var uset_cmp: RID = UniformSetCacheRD.get_cache(_comp_shader, 0, u_cmp)
	var cl4: int = _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl4, _comp_pipeline)
	_rd.compute_list_bind_uniform_set(cl4, uset_cmp, 0)
	_rd.compute_list_dispatch(cl4, gx_full, gy_full, 1)
	_rd.compute_list_end()


func _pack_filter_push(half_sz: Vector2i, dir: Vector2i, pass_idx: int, scale: float, focal_px: float) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(32)
	b.encode_s32(0, half_sz.x)
	b.encode_s32(4, half_sz.y)
	b.encode_s32(8, dir.x)
	b.encode_s32(12, dir.y)
	b.encode_s32(16, pass_idx)
	b.encode_s32(20, max_filter_radius)
	b.encode_float(24, narrow_range_thresh)
	b.encode_float(28, smoothing_radius * scale * focal_px)
	return b


## Takes the sky and ambient light from the scene's environment.
func set_environment(env: Environment) -> void:
	if env == null:
		return
	var energy: float = env.background_energy_multiplier
	match env.background_mode:
		Environment.BG_SKY:
			var mat: ProceduralSkyMaterial = env.sky.sky_material as ProceduralSkyMaterial if env.sky != null else null
			if mat != null:
				energy *= mat.energy_multiplier * mat.sky_energy_multiplier
				sky_horizon = mat.sky_horizon_color.srgb_to_linear() * energy
				sky_zenith = mat.sky_top_color.srgb_to_linear() * energy
		Environment.BG_COLOR:
			sky_horizon = env.background_color.srgb_to_linear() * energy
			sky_zenith = sky_horizon


func _samp_tex_u(binding: int, samp: RID, tex: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	u.binding = binding
	u.add_id(samp)
	u.add_id(tex)
	return u


func _img_u(binding: int, rid: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	u.binding = binding
	u.add_id(rid)
	return u


func _ssbo_u(binding: int, rid: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	u.binding = binding
	u.add_id(rid)
	return u


func _ubo_u(binding: int, rid: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
	u.binding = binding
	u.add_id(rid)
	return u


static func get_or_attach(tree: SceneTree) -> FluidSSFRCompositorEffect:
	if tree == null or tree.root == null:
		return null
	# Search the whole tree (not just current_scene) so the module also works when the
	# water scene is instanced as a sub-scene, streamed in, or run from a test harness.
	var world_env: WorldEnvironment = _find_world_env(tree.root)
	if world_env == null:
		push_warning("fluid_ssfr_effect: no WorldEnvironment in the scene tree; effect not attached.")
		return null
	if world_env.compositor == null:
		world_env.compositor = Compositor.new()
	for eff in world_env.compositor.compositor_effects:
		if eff is FluidSSFRCompositorEffect:
			return eff as FluidSSFRCompositorEffect
	var new_eff := FluidSSFRCompositorEffect.new()
	var effects: Array[CompositorEffect] = world_env.compositor.compositor_effects.duplicate()
	effects.append(new_eff)
	world_env.compositor.compositor_effects = effects
	return new_eff


static func _find_world_env(node: Node) -> WorldEnvironment:
	if node is WorldEnvironment:
		return node as WorldEnvironment
	for child in node.get_children():
		var found := _find_world_env(child)
		if found != null:
			return found
	return null
