class_name AnimeLightEffect
extends CompositorEffect
## Runs one of the two compute steps around the transparent pass, see anime_meter.glsl. AnimeLightMeter adds a pair of
## these to every view that shows a character with an AnimeMaterial.

const SLOTS: int = 128
const COLUMNS: int = 9

## Shared by every view and both steps. Only touched on the render thread.
class Gpu:
	var rd: RenderingDevice = null
	var shader: RID
	var pipeline: RID
	var light: RID
	var points: RID

	func create(file: RDShaderFile) -> void:
		rd = RenderingServer.get_rendering_device()
		if rd == null or file == null:
			return
		shader = rd.shader_create_from_spirv(file.get_spirv())
		pipeline = rd.compute_pipeline_create(shader)
		var format := RDTextureFormat.new()
		format.format = RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT
		format.width = COLUMNS
		format.height = SLOTS
		format.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT \
				| RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
		light = rd.texture_create(format, RDTextureView.new())
		rd.texture_clear(light, Color(0, 0, 0, 0), 0, 1, 0, 1)
		points = rd.storage_buffer_create(SLOTS * 16)
		rd.buffer_clear(points, 0, SLOTS * 16)

	func set_points(data: PackedByteArray) -> void:
		if points.is_valid():
			rd.buffer_update(points, 0, data.size(), data)

	func destroy() -> void:
		for rid: RID in [shader, light, points]: # the pipeline goes with its shader
			if rid.is_valid():
				rd.free_rid(rid)
		shader = RID()
		light = RID()
		points = RID()

var gpu: Gpu = null
var blend: float = 1.0
var under_sun: float = 1.0

var _reads: bool = false
var _frame: int = 0


func _init(p_gpu: Gpu = null, p_reads: bool = false) -> void:
	gpu = p_gpu
	_reads = p_reads
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT if p_reads else EFFECT_CALLBACK_TYPE_PRE_TRANSPARENT


func _render_callback(_type: int, data: RenderData) -> void:
	var buffers: RenderSceneBuffersRD = data.get_render_scene_buffers() as RenderSceneBuffersRD
	var scene: RenderSceneData = data.get_render_scene_data()
	if gpu == null or not gpu.light.is_valid() or buffers == null or scene == null:
		return
	var size: Vector2i = buffers.get_internal_size()
	var full: Projection = scene.get_view_projection(0) * Projection(scene.get_cam_transform().affine_inverse())
	var floats := PackedFloat32Array()
	for column: int in 4:
		var part: Vector4 = full[column]
		floats.append_array([part.x, part.y, part.z, part.w])
	var push: PackedByteArray = floats.to_byte_array()
	push.resize(96)
	push.encode_s32(64, size.x)
	push.encode_s32(68, size.y)
	push.encode_float(76, blend)
	push.encode_float(80, under_sun)
	_frame += 1
	push.encode_s32(88, _frame)
	push.encode_s32(84, 0 if buffers.get_msaa_3d() == RenderingServer.VIEWPORT_MSAA_DISABLED else 1)
	# The second eye is only repaired, and before the first one, which ends the frame's reading.
	for view: int in range(buffers.get_view_count() - 1, -1, -1):
		push.encode_s32(72, 0 if not _reads else (1 if view == 0 else 2))
		var cached: RID = UniformSetCacheRD.get_cache(gpu.shader, 0, [
			_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, 0, buffers.get_color_layer(view)),
			_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, 1, gpu.light),
			_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 2, gpu.points),
		])
		var list: int = gpu.rd.compute_list_begin()
		gpu.rd.compute_list_bind_compute_pipeline(list, gpu.pipeline)
		gpu.rd.compute_list_bind_uniform_set(list, cached, 0)
		gpu.rd.compute_list_set_push_constant(list, push, push.size())
		gpu.rd.compute_list_dispatch(list, SLOTS, 1, 1)
		gpu.rd.compute_list_end()


func _uniform(type: RenderingDevice.UniformType, binding: int, rid: RID) -> RDUniform:
	var made := RDUniform.new()
	made.uniform_type = type
	made.binding = binding
	made.add_id(rid)
	return made
