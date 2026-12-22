@tool
class_name VolumetricCloudsEffect
extends CompositorEffect
## Compositor pass for VolumetricClouds: noise (once), weather map, ground shadow map,
## half-res trace, temporal accumulation and full-res composite.
##
## The VolumetricClouds node fills `frame_floats` / settings on the main thread every frame;
## this effect only reads them on the render thread (a reference swap, never a partial write).

const SHAPE_SIZE := 128
const DETAIL_SIZE := 64
const WEATHER_SIZE := 512
const SHADOW_SIZE := 512
const UBO_SIZE := 688
const ANVIL_SIZE := 128

## 19 vec4 (304 bytes) of per-frame parameters packed by VolumetricClouds, in CloudParams order
## from cam_pos to outline.
var frame_floats: PackedFloat32Array = PackedFloat32Array()
## shadow_map, steps, shape-noise offset, type heights, fluff and upper-layer vec4s.
var extra_floats: PackedFloat32Array = PackedFloat32Array([0, 0, 1, 0, 30, 900, 0.01, 0, 0, 0, 0, 0,
	250, 700, 1800, 4500, 0.05, 0.7, 0.35, 0.5, 5000, 0, 9000, 0, 0, 0, 0, 0, 2, 2, 0, 0, 0, 1, 0, 0])
var max_view_steps: int = 112
var light_steps: int = 6
var temporal_blend: float = 0.12
var debug_mode: int = 0
## World size (m) of the tiling weather map; the anvil mask converts its radii with it.
var weather_extent: float = 35000.0
## Trace every pixel every frame instead of one pixel per 2x2 block (about 4x the trace cost).
var full_res_trace: bool = false
var weather_push: PackedFloat32Array = PackedFloat32Array([0.4, 0.5, 1.0, 0.0, 7.0, 1.0])
var noise_seed: int = 7
var enabled_effect: bool = true
## Ask for a history reset (teleport, large camera cut).
var reset_requested: bool = false

var _rd: RenderingDevice
var _ok: bool = false
var _shaders: Dictionary = {}
var _pipelines: Dictionary = {}
var _shape_tex: RID
var _detail_tex: RID
var _weather_tex: RID
var _anvil_tex: RID
var _shadow_tex: RID
var _trace_tex: RID
var _trace_depth: RID
var _history: Array[RID] = [RID(), RID()]
var _hist_idx: int = 0
var _trace_size: Vector2i = Vector2i.ZERO
var _full_size: Vector2i = Vector2i.ZERO
var _full_res_active: bool = false
var _ubo: RID
var _s_repeat: RID
var _s_clamp: RID
var _s_nearest: RID
var _noise_done: bool = false
var _frame: int = 0
var _prev_world_to_clip: Projection = Projection.IDENTITY
var _have_prev: bool = false
var _prev_cam_pos: Vector3 = Vector3.ZERO


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_SKY
	access_resolved_color = true
	access_resolved_depth = true
	RenderingServer.call_on_render_thread(_init_gpu)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		var rd := _rd
		var rids: Array[RID] = [_shape_tex, _detail_tex, _weather_tex, _anvil_tex, _shadow_tex, _trace_tex, _trace_depth,
			_history[0], _history[1], _ubo, _s_repeat, _s_clamp, _s_nearest]
		for k in _pipelines:
			rids.append(_pipelines[k])
		for k in _shaders:
			rids.append(_shaders[k])
		_ok = false
		if rd != null:
			RenderingServer.call_on_render_thread(func() -> void:
				for r in rids:
					if r.is_valid():
						rd.free_rid(r)
			)


func _load_kernel(name: String) -> bool:
	var dir: String = (get_script() as Script).resource_path.get_base_dir()
	var sf: RDShaderFile = load(dir.path_join("shaders/%s.glsl" % name)) as RDShaderFile
	if sf == null:
		push_error("VolumetricClouds: cannot load shader %s" % name)
		return false
	var spirv := sf.get_spirv()
	if spirv == null or spirv.compile_error_compute != "":
		push_error("VolumetricClouds: %s compile error: %s" % [name, spirv.compile_error_compute if spirv else "null"])
		return false
	var sh := _rd.shader_create_from_spirv(spirv)
	if not sh.is_valid():
		return false
	_shaders[name] = sh
	_pipelines[name] = _rd.compute_pipeline_create(sh)
	return true


func _sampler(filter: RenderingDevice.SamplerFilter, repeat: RenderingDevice.SamplerRepeatMode) -> RID:
	var s := RDSamplerState.new()
	s.min_filter = filter
	s.mag_filter = filter
	s.repeat_u = repeat
	s.repeat_v = repeat
	s.repeat_w = repeat
	return _rd.sampler_create(s)


func _tex(w: int, h: int, d: int, fmt: RenderingDevice.DataFormat) -> RID:
	var tf := RDTextureFormat.new()
	tf.width = w
	tf.height = h
	tf.depth = d
	tf.texture_type = RenderingDevice.TEXTURE_TYPE_3D if d > 1 else RenderingDevice.TEXTURE_TYPE_2D
	tf.format = fmt
	tf.usage_bits = (RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
		| RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT)
	return _rd.texture_create(tf, RDTextureView.new())


func _init_gpu() -> void:
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		return
	for k in ["cloud_noise_gen", "cloud_weather", "cloud_anvil", "cloud_shadow", "cloud_trace", "cloud_temporal", "cloud_composite"]:
		if not _load_kernel(k):
			return
	_s_repeat = _sampler(RenderingDevice.SAMPLER_FILTER_LINEAR, RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT)
	_s_clamp = _sampler(RenderingDevice.SAMPLER_FILTER_LINEAR, RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE)
	_s_nearest = _sampler(RenderingDevice.SAMPLER_FILTER_NEAREST, RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE)
	_shape_tex = _tex(SHAPE_SIZE, SHAPE_SIZE, SHAPE_SIZE, RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM)
	_detail_tex = _tex(DETAIL_SIZE, DETAIL_SIZE, DETAIL_SIZE, RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM)
	_weather_tex = _tex(WEATHER_SIZE, WEATHER_SIZE, 1, RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM)
	_anvil_tex = _tex(ANVIL_SIZE, ANVIL_SIZE, 1, RenderingDevice.DATA_FORMAT_R8_UNORM)
	_shadow_tex = _tex(SHADOW_SIZE, SHADOW_SIZE, 1, RenderingDevice.DATA_FORMAT_R16_SFLOAT)
	_rd.texture_clear(_shadow_tex, Color(1, 1, 1, 1), 0, 1, 0, 1)
	var zeros := PackedByteArray()
	zeros.resize(UBO_SIZE)
	_ubo = _rd.uniform_buffer_create(UBO_SIZE, zeros)
	_ok = true


func _u_img(binding: int, rid: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	u.binding = binding
	u.add_id(rid)
	return u


func _u_tex(binding: int, sampler: RID, rid: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	u.binding = binding
	u.add_id(sampler)
	u.add_id(rid)
	return u


func _u_ubo() -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
	u.binding = 0
	u.add_id(_ubo)
	return u


func _dispatch(kernel: String, uniforms: Array, groups: Vector3i, push: PackedByteArray = PackedByteArray()) -> void:
	var uset := UniformSetCacheRD.get_cache(_shaders[kernel], 0, uniforms)
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipelines[kernel])
	_rd.compute_list_bind_uniform_set(cl, uset, 0)
	if not push.is_empty():
		_rd.compute_list_set_push_constant(cl, push, push.size())
	_rd.compute_list_dispatch(cl, groups.x, groups.y, groups.z)
	_rd.compute_list_end()


func _gen_noise() -> void:
	for mode in [0, 1]:
		var size: int = SHAPE_SIZE if mode == 0 else DETAIL_SIZE
		var push := PackedInt32Array([size, mode, noise_seed, 0]).to_byte_array()
		var g := ceili(size / 4.0)
		_dispatch("cloud_noise_gen", [_u_img(0, _shape_tex if mode == 0 else _detail_tex)], Vector3i(g, g, g), push)
	_noise_done = true


func _ensure_targets(full: Vector2i) -> void:
	if full == _full_size and _trace_tex.is_valid() and _full_res_active == full_res_trace:
		return
	for r in [_trace_tex, _trace_depth, _history[0], _history[1]]:
		if r.is_valid():
			_rd.free_rid(r)
	_full_size = full
	_full_res_active = full_res_trace
	_trace_size = full if full_res_trace else Vector2i(ceili(full.x / 2.0), ceili(full.y / 2.0))
	_trace_tex = _tex(_trace_size.x, _trace_size.y, 1, RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT)
	_trace_depth = _tex(_trace_size.x, _trace_size.y, 1, RenderingDevice.DATA_FORMAT_R32G32_SFLOAT)
	_history[0] = _tex(_trace_size.x, _trace_size.y, 1, RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT)
	_history[1] = _tex(_trace_size.x, _trace_size.y, 1, RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT)
	for r in _history:
		_rd.texture_clear(r, Color(0, 0, 0, 1), 0, 1, 0, 1)
	_have_prev = false


static func _proj_floats(p: Projection) -> PackedFloat32Array:
	return PackedFloat32Array([
		p.x.x, p.x.y, p.x.z, p.x.w, p.y.x, p.y.y, p.y.z, p.y.w,
		p.z.x, p.z.y, p.z.z, p.z.w, p.w.x, p.w.y, p.w.z, p.w.w])


func _render_callback(callback_type: int, render_data: RenderData) -> void:
	if not _ok or not enabled_effect or callback_type != EFFECT_CALLBACK_TYPE_POST_SKY:
		return
	var floats := frame_floats
	if floats.size() < 19 * 4:
		return
	var buffers := render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	var scene := render_data.get_render_scene_data() as RenderSceneDataRD
	if buffers == null or scene == null:
		return
	var full := buffers.get_internal_size()
	if full.x <= 0 or full.y <= 0:
		return
	if not _noise_done:
		_gen_noise()
	_ensure_targets(full)

	var cam_xf: Transform3D = scene.get_cam_transform()
	# Already the device projection (y flipped, reversed Z in [0, 1]); verified by printing it.
	var proj: Projection = scene.get_cam_projection()
	var world_to_clip: Projection = proj * Projection(cam_xf.affine_inverse())
	var reset := reset_requested or not _have_prev or cam_xf.origin.distance_to(_prev_cam_pos) > 2000.0
	reset_requested = false

	# Rotating 2x2 jitter: each frame traces a different full-res pixel of every block.
	var j := [Vector2i(0, 0), Vector2i(1, 1), Vector2i(1, 0), Vector2i(0, 1)][_frame % 4] as Vector2i
	if _full_res_active:
		j = Vector2i.ZERO

	var ubo := PackedFloat32Array()
	ubo.append_array(_proj_floats(Projection(cam_xf)))
	ubo.append_array(_proj_floats(proj.inverse()))
	ubo.append_array(_proj_floats(_prev_world_to_clip if _have_prev else world_to_clip))
	var head := floats.slice(0, 19 * 4)
	head[0] = cam_xf.origin.x
	head[1] = cam_xf.origin.y
	head[2] = cam_xf.origin.z
	ubo.append_array(head)
	var bytes := ubo.to_byte_array()
	bytes.append_array(PackedInt32Array([full.x, full.y, _trace_size.x, _trace_size.y]).to_byte_array())
	bytes.append_array(PackedInt32Array([_frame, max_view_steps, light_steps, debug_mode]).to_byte_array())
	bytes.append_array(PackedFloat32Array([j.x, j.y, temporal_blend, 1.0 if reset else 0.0]).to_byte_array())
	bytes.append_array(extra_floats.to_byte_array())
	_rd.buffer_update(_ubo, 0, bytes.size(), bytes)

	# 1. Weather map.
	var w := weather_push
	var wpush := PackedByteArray()
	wpush.append_array(PackedInt32Array([WEATHER_SIZE, noise_seed]).to_byte_array())
	wpush.append_array(PackedFloat32Array([w[0], w[1], w[2], w[3], w[4], w[5]]).to_byte_array())
	var wg := ceili(WEATHER_SIZE / 8.0)
	_dispatch("cloud_weather", [_u_img(0, _weather_tex)], Vector3i(wg, wg, 1), wpush)
	# 1b. Anvil mask (cumulonimbus within ~1.8 / 3.4 km), one read per density sample later.
	var apush := PackedByteArray()
	apush.append_array(PackedInt32Array([ANVIL_SIZE]).to_byte_array())
	var ext := maxf(weather_extent, 1.0)
	apush.append_array(PackedFloat32Array([1800.0 / ext, 3400.0 / ext, 0.0]).to_byte_array())
	var ag := ceili(ANVIL_SIZE / 8.0)
	_dispatch("cloud_anvil", [_u_tex(0, _s_repeat, _weather_tex), _u_img(1, _anvil_tex)], Vector3i(ag, ag, 1), apush)

	var dens_u: Array = [_u_ubo(), _u_tex(1, _s_repeat, _shape_tex), _u_tex(2, _s_repeat, _detail_tex), _u_tex(3, _s_repeat, _weather_tex), _u_tex(9, _s_repeat, _anvil_tex)]

	# 2. Ground shadow map.
	var sg := ceili(SHADOW_SIZE / 8.0)
	_dispatch("cloud_shadow", dens_u + [_u_img(4, _shadow_tex)], Vector3i(sg, sg, 1))

	# 3. Trace.
	var depth: RID = buffers.get_depth_layer(0)
	var color: RID = buffers.get_color_layer(0)
	var tg := Vector3i(ceili(_trace_size.x / 8.0), ceili(_trace_size.y / 8.0), 1)
	_dispatch("cloud_trace", dens_u + [_u_tex(4, _s_nearest, depth), _u_img(5, _trace_tex), _u_img(6, _trace_depth)], tg)

	# 4. Temporal.
	var prev_h: RID = _history[_hist_idx]
	var next_h: RID = _history[1 - _hist_idx]
	_dispatch("cloud_temporal", [_u_ubo(), _u_tex(4, _s_nearest, _trace_tex), _u_tex(5, _s_nearest, _trace_depth),
		_u_tex(6, _s_clamp, prev_h), _u_img(7, next_h)], tg)
	_hist_idx = 1 - _hist_idx

	# 5. Composite.
	var cg := Vector3i(ceili(full.x / 8.0), ceili(full.y / 8.0), 1)
	_dispatch("cloud_composite", [_u_ubo(), _u_tex(4, _s_nearest, depth), _u_tex(5, _s_nearest, next_h),
		_u_tex(6, _s_nearest, _trace_depth), _u_tex(7, _s_clamp, _shadow_tex), _u_img(8, color)], cg)

	_prev_world_to_clip = world_to_clip
	_prev_cam_pos = cam_xf.origin
	_have_prev = true
	_frame += 1
