@tool
class_name FluidSceneCaptureEffect
extends CompositorEffect

## POST_OPAQUE CompositorEffect that snapshots the current frame's resolved
## opaque-only depth and color buffers into shared Texture2DRD textures before
## transparent water renders. This lets water shaders use depth_draw_always for
## exact wave self-occlusion while sampling clean seabed depth and refraction.

signal targets_ready

const RETIRE_FRAMES: int = 8

var opaque_depth_texture: Texture2DRD = Texture2DRD.new()
var opaque_color_texture: Texture2DRD = Texture2DRD.new()

var _rd: RenderingDevice
var _shader_rid: RID
var _pipeline_rid: RID
var _sampler_rid: RID
var _depth_dst_rid: RID
var _color_dst_rid: RID
var _retired_rids: Array[RID] = []
var _frames_since_resize: int = 0
var _cached_size: Vector2i = Vector2i.ZERO
var _initialized: bool = false
var _bound_on_main: bool = false


func is_capture_ready() -> bool:
	return _bound_on_main and _depth_dst_rid.is_valid() and _color_dst_rid.is_valid()


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_OPAQUE
	access_resolved_depth = true
	access_resolved_color = true
	needs_motion_vectors = false
	needs_normal_roughness = false
	RenderingServer.call_on_render_thread(_init_compute)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		opaque_depth_texture.texture_rd_rid = RID()
		opaque_color_texture.texture_rd_rid = RID()
		var rd := _rd
		var to_free: Array[RID] = _retired_rids.duplicate()
		to_free.append_array([_depth_dst_rid, _color_dst_rid, _sampler_rid, _pipeline_rid, _shader_rid])
		_retired_rids.clear()
		_depth_dst_rid = RID()
		_color_dst_rid = RID()
		_sampler_rid = RID()
		_pipeline_rid = RID()
		_shader_rid = RID()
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
	var shader_path: String = base_dir.path_join("shaders/water_capture_opaque.glsl")
	var shader_file: RDShaderFile = load(shader_path) as RDShaderFile
	if shader_file == null:
		push_error("FluidSceneCaptureEffect: Failed to load %s" % shader_path)
		return
	var spirv: RDShaderSPIRV = shader_file.get_spirv()
	if spirv.compile_error_compute != "":
		push_error("FluidSceneCaptureEffect shader error: %s" % spirv.compile_error_compute)
		return

	_shader_rid = _rd.shader_create_from_spirv(spirv)
	_pipeline_rid = _rd.compute_pipeline_create(_shader_rid)

	var samp_state := RDSamplerState.new()
	samp_state.min_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
	samp_state.mag_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
	samp_state.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	samp_state.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	_sampler_rid = _rd.sampler_create(samp_state)
	_initialized = true


func _ensure_targets(target_size: Vector2i) -> void:
	if _rd == null or target_size.x <= 0 or target_size.y <= 0:
		return
	if _cached_size == target_size and _depth_dst_rid.is_valid() and _color_dst_rid.is_valid():
		_frames_since_resize += 1
		if _frames_since_resize == RETIRE_FRAMES:
			for r: RID in _retired_rids:
				_rd.free_rid(r)
			_retired_rids.clear()
		return

	# Materials keep the old targets until the main thread rebinds them, so free those a few frames later.
	_frames_since_resize = 0
	if _depth_dst_rid.is_valid():
		_retired_rids.append(_depth_dst_rid)
	if _color_dst_rid.is_valid():
		_retired_rids.append(_color_dst_rid)

	var usage: int = (
		RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
		| RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
		| RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
	)

	var d_fmt := RDTextureFormat.new()
	d_fmt.width = target_size.x
	d_fmt.height = target_size.y
	d_fmt.format = RenderingDevice.DATA_FORMAT_R32_SFLOAT
	d_fmt.texture_type = RenderingDevice.TEXTURE_TYPE_2D
	d_fmt.usage_bits = usage
	var new_depth: RID = _rd.texture_create(d_fmt, RDTextureView.new())

	var c_fmt := RDTextureFormat.new()
	c_fmt.width = target_size.x
	c_fmt.height = target_size.y
	c_fmt.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
	c_fmt.texture_type = RenderingDevice.TEXTURE_TYPE_2D
	c_fmt.usage_bits = usage
	var new_color: RID = _rd.texture_create(c_fmt, RDTextureView.new())

	_rd.texture_clear(new_depth, Color(0.0, 0.0, 0.0, 0.0), 0, 1, 0, 1)
	_rd.texture_clear(new_color, Color(0.0, 0.0, 0.0, 1.0), 0, 1, 0, 1)

	_depth_dst_rid = new_depth
	_color_dst_rid = new_color
	_cached_size = target_size

	# Bind Texture2DRD handles safely on the main thread
	call_deferred("_bind_targets_main_thread", new_depth, new_color)


func _bind_targets_main_thread(depth_rid: RID, color_rid: RID) -> void:
	opaque_depth_texture.texture_rd_rid = depth_rid
	opaque_color_texture.texture_rd_rid = color_rid
	_bound_on_main = true
	targets_ready.emit()


func _render_callback(p_effect_callback_type: int, p_render_data: RenderData) -> void:
	if not _initialized or _rd == null or not _pipeline_rid.is_valid():
		return
	if p_effect_callback_type != EFFECT_CALLBACK_TYPE_POST_OPAQUE:
		return

	var buffers: RenderSceneBuffersRD = p_render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	if buffers == null:
		return
	var sz: Vector2i = buffers.get_internal_size()
	if sz.x <= 0 or sz.y <= 0:
		return

	_ensure_targets(sz)

	var src_depth: RID = buffers.get_depth_layer(0)
	var src_color: RID = buffers.get_color_layer(0)
	if not src_depth.is_valid() or not src_color.is_valid():
		return

	var u_src_d := RDUniform.new()
	u_src_d.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	u_src_d.binding = 0
	u_src_d.add_id(_sampler_rid)
	u_src_d.add_id(src_depth)

	var u_src_c := RDUniform.new()
	u_src_c.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	u_src_c.binding = 1
	u_src_c.add_id(_sampler_rid)
	u_src_c.add_id(src_color)

	var u_dst_d := RDUniform.new()
	u_dst_d.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	u_dst_d.binding = 2
	u_dst_d.add_id(_depth_dst_rid)

	var u_dst_c := RDUniform.new()
	u_dst_c.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	u_dst_c.binding = 3
	u_dst_c.add_id(_color_dst_rid)

	var uniform_set: RID = UniformSetCacheRD.get_cache(_shader_rid, 0, [u_src_d, u_src_c, u_dst_d, u_dst_c])
	var push := PackedInt32Array([sz.x, sz.y, 0, 0]).to_byte_array()

	var cl: int = _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipeline_rid)
	_rd.compute_list_bind_uniform_set(cl, uniform_set, 0)
	_rd.compute_list_set_push_constant(cl, push, push.size())
	_rd.compute_list_dispatch(cl, int(ceil(float(sz.x) / 8.0)), int(ceil(float(sz.y) / 8.0)), 1)
	_rd.compute_list_end()


## Automatically attaches or reuses a FluidSceneCaptureEffect on the scene's
## active WorldEnvironment compositor (zero autoloads or manual wiring needed).
static func get_or_attach(tree: SceneTree) -> FluidSceneCaptureEffect:
	if tree == null or tree.root == null:
		return null
	# Search the whole tree (not just current_scene) so the module also works when the
	# water scene is instanced as a sub-scene, streamed in, or run from a test harness.
	var world_env: WorldEnvironment = _find_world_env(tree.root)
	if world_env == null:
		push_warning("fluid_scene_capture_effect: no WorldEnvironment in the scene tree; effect not attached.")
		return null
	if world_env.compositor == null:
		world_env.compositor = Compositor.new()
	for eff in world_env.compositor.compositor_effects:
		if eff is FluidSceneCaptureEffect:
			return eff as FluidSceneCaptureEffect
	var new_eff := FluidSceneCaptureEffect.new()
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
