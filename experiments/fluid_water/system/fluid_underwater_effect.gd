@tool
class_name FluidUnderwaterCompositorEffect
extends CompositorEffect

## POST_TRANSPARENT CompositorEffect providing true Underwater Volume Rendering:
##  - Exact per-pixel near-plane waterline test against live SWE surface height
##    (real undulating waves cross the camera lens cleanly when half-submerged)
##  - Beer-Lambert underwater absorption & depth fog
##  - Volumetric sunlit god-rays & suspended particulates
## Zero GPU cost when the camera is strictly above the water surface.

var render_state_rid: RID
var domain_origin_xz: Vector2 = Vector2.ZERO
var domain_size: Vector2 = Vector2(40.0, 40.0)
var ocean_level: float = 0.0
var sim_time: float = 0.0
var sun_direction: Vector3 = Vector3(0.42, 0.76, 0.49).normalized()
var sun_energy: float = 1.95
var fog_color: Color = Color(0.025, 0.16, 0.24)
var fog_density: float = 0.85
var max_water_y: float = 4.0
var enabled_effect: bool = true

var _outside_at: Vector2 = Vector2.ZERO
var _outside_surface: Vector3 = Vector3.ZERO
var _has_outside: bool = false

var _rd: RenderingDevice
var _shader: RID
var _pipeline: RID
var _sampler_nearest: RID
var _sampler_linear: RID
var _ubo: RID
var _fallback_tex: RID
var _initialized: bool = false


## Open-sea surface outside the domain as a plane at `at`: x = height, y and z = slope along X and Z.
func set_outside_surface(at: Vector2, surface: Vector3) -> void:
	_outside_at = at
	_outside_surface = surface
	_has_outside = true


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
		var rids: Array[RID] = [_ubo, _fallback_tex, _sampler_nearest, _sampler_linear, _pipeline, _shader]
		_ubo = RID()
		_fallback_tex = RID()
		_pipeline = RID()
		_shader = RID()
		if rd != null:
			RenderingServer.call_on_render_thread(func() -> void:
				for r in rids:
					if r.is_valid():
						rd.free_rid(r)
			)


func _init_compute() -> void:
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		return

	var base_dir: String = (get_script() as Script).resource_path.get_base_dir()
	var path: String = base_dir.path_join("shaders/water_underwater.glsl")
	var sf: RDShaderFile = load(path) as RDShaderFile
	if sf == null:
		push_error("FluidUnderwaterCompositorEffect: Failed to load %s" % path)
		return
	var spirv: RDShaderSPIRV = sf.get_spirv()
	if spirv.compile_error_compute != "":
		push_error("FluidUnderwaterCompositorEffect compile error: %s" % spirv.compile_error_compute)
		return

	_shader = _rd.shader_create_from_spirv(spirv)
	_pipeline = _rd.compute_pipeline_create(_shader)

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

	# UBO: 2*mat4 (128B) + ivec4 (16B) + 6*vec4 (96B) = 240B
	var zeros := PackedByteArray()
	zeros.resize(240)
	_ubo = _rd.uniform_buffer_create(240, zeros)

	var tf := RDTextureFormat.new()
	tf.width = 2
	tf.height = 2
	tf.format = RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT
	tf.texture_type = RenderingDevice.TEXTURE_TYPE_2D
	tf.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
	_fallback_tex = _rd.texture_create(tf, RDTextureView.new())
	_rd.texture_clear(_fallback_tex, Color(0.0, 0.0, 0.0, 0.0), 0, 1, 0, 1)

	_initialized = true


func _pack_mat4_transform(t: Transform3D) -> PackedFloat32Array:
	var b: Basis = t.basis
	var o: Vector3 = t.origin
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
	if not _initialized or not enabled_effect or _rd == null or not _pipeline.is_valid():
		return
	if p_effect_callback_type != EFFECT_CALLBACK_TYPE_POST_TRANSPARENT:
		return

	var buffers: RenderSceneBuffersRD = p_render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	var scene_data: RenderSceneDataRD = p_render_data.get_render_scene_data() as RenderSceneDataRD
	if buffers == null or scene_data == null:
		return

	var cam_xf: Transform3D = scene_data.get_cam_transform()
	# Fast early-out: zero GPU work when camera is well above maximum water elevation!
	if cam_xf.origin.y > max_water_y + 0.65:
		return

	var sz: Vector2i = buffers.get_internal_size()
	if sz.x <= 0 or sz.y <= 0:
		return

	var src_depth: RID = buffers.get_depth_layer(0)
	var src_color: RID = buffers.get_color_layer(0)
	if not src_depth.is_valid() or not src_color.is_valid():
		return

	var proj: Projection = scene_data.get_cam_projection()
	var inv_proj: Projection = proj.inverse()
	var proj_y_sign: float = -1.0 if proj.y.y < 0.0 else 1.0
	var has_swe: int = 1 if render_state_rid.is_valid() else 0
	var swe_tex: RID = render_state_rid if has_swe == 1 else _fallback_tex
	var sun_d: Vector3 = sun_direction.normalized()

	var bytes := PackedByteArray()
	bytes.append_array(_pack_mat4_transform(cam_xf).to_byte_array())
	bytes.append_array(_pack_projection(inv_proj).to_byte_array())
	bytes.append_array(PackedInt32Array([sz.x, sz.y, has_swe, 0]).to_byte_array())
	bytes.append_array(PackedFloat32Array([
		domain_origin_xz.x, domain_origin_xz.y, domain_size.x, domain_size.y,
		ocean_level, 0.0, sim_time, proj_y_sign,
		sun_d.x, sun_d.y, sun_d.z, sun_energy,
		fog_color.r, fog_color.g, fog_color.b, fog_density,
		_outside_at.x, _outside_at.y, _outside_surface.y, _outside_surface.z,
		_outside_surface.x if _has_outside else ocean_level, 0.0, 0.0, 0.0,
	]).to_byte_array())
	_rd.buffer_update(_ubo, 0, bytes.size(), bytes)

	var u_d := RDUniform.new()
	u_d.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	u_d.binding = 0
	u_d.add_id(_sampler_nearest)
	u_d.add_id(src_depth)

	var u_s := RDUniform.new()
	u_s.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	u_s.binding = 1
	u_s.add_id(_sampler_linear)
	u_s.add_id(swe_tex)

	var u_c := RDUniform.new()
	u_c.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	u_c.binding = 2
	u_c.add_id(src_color)

	var u_ubo := RDUniform.new()
	u_ubo.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
	u_ubo.binding = 3
	u_ubo.add_id(_ubo)

	var uset: RID = UniformSetCacheRD.get_cache(_shader, 0, [u_d, u_s, u_c, u_ubo])
	var cl: int = _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipeline)
	_rd.compute_list_bind_uniform_set(cl, uset, 0)
	_rd.compute_list_dispatch(cl, int(ceil(float(sz.x) / 8.0)), int(ceil(float(sz.y) / 8.0)), 1)
	_rd.compute_list_end()


static func get_or_attach(tree: SceneTree) -> FluidUnderwaterCompositorEffect:
	if tree == null or tree.root == null:
		return null
	# Search the whole tree (not just current_scene) so the module also works when the
	# water scene is instanced as a sub-scene, streamed in, or run from a test harness.
	var world_env: WorldEnvironment = _find_world_env(tree.root)
	if world_env == null:
		push_warning("fluid_underwater_effect: no WorldEnvironment in the scene tree; effect not attached.")
		return null
	if world_env.compositor == null:
		world_env.compositor = Compositor.new()
	for eff in world_env.compositor.compositor_effects:
		if eff is FluidUnderwaterCompositorEffect:
			return eff as FluidUnderwaterCompositorEffect
	var new_eff := FluidUnderwaterCompositorEffect.new()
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
