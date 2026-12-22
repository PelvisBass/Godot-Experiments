class_name SkyCoverEffect
extends CompositorEffect
## Copies the depth of an orthographic camera into a float texture that other shaders can read.
## SkyCoverCamera owns one of these. Stores the distance from the camera in metres, or the world
## height of the surface when `store_height` is set.

const EMPTY_HEIGHT: float = -10000.0
const EMPTY_DISTANCE: float = 10000.0

var texture_rid: RID
var size: int = 1024
var store_height: bool = false
var near: float = 0.05
var far: float = 200.0
var camera_height: float = 0.0

var _gpu: WeatherCompute = WeatherCompute.new()


func _init(p_size: int = 1024, p_store_height: bool = false) -> void:
	size = p_size
	store_height = p_store_height
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_OPAQUE
	access_resolved_depth = true
	RenderingServer.call_on_render_thread(_create)


func _create() -> void:
	if _gpu.load_kernels([&"sky_cover_copy"]):
		var empty := EMPTY_HEIGHT if store_height else EMPTY_DISTANCE
		texture_rid = _gpu.texture(size, RenderingDevice.DATA_FORMAT_R32_SFLOAT, Color(empty, 0.0, 0.0))


func _render_callback(_type: int, data: RenderData) -> void:
	var buffers := data.get_render_scene_buffers() as RenderSceneBuffersRD
	if buffers == null or not texture_rid.is_valid():
		return
	var push := PackedFloat32Array([near, far, camera_height, 1.0 if store_height else 0.0]).to_byte_array()
	_gpu.run(&"sky_cover_copy", [_gpu.sampled(buffers.get_depth_texture()), WeatherCompute.image(texture_rid)], size, push)
