class_name GroundMemory
extends RefCounted
## GPU side of what the weather leaves on the ground: wetness, water, snow and prints around the
## camera, the rain ripple tile, and the roof edges where water drips and ice hangs.
## The functions run on the render thread. See ground_memory.glsl for what the maps hold.

const MAX_STAMPS: int = 64
const HEADER_FLOATS: int = 16 + 4 * 7
const RIPPLE_SIZE: int = 256
## Roof edges are searched in blocks of this many texels.
const BLOCK_TEXELS: int = 8
const _NOTHING_KNOWN: Color = Color(-20000.0, 0.0, 0.0, 0.0)
const _NO_ROOF: Color = Color(-1.0, 0.0, 0.0, 0.0)

var size: int
var field_rid: RID
var cover_rid: RID
var snow_rid: RID
var look_rid: RID
var edges_rid: RID
var ripple_rid: RID
var is_ready: bool = false

var _gpu: WeatherCompute = WeatherCompute.new()
var _under: RID
var _params: RID


func _init(p_size: int) -> void:
	size = p_size
	RenderingServer.call_on_render_thread(_create)


func _create() -> void:
	if not _gpu.load_kernels([&"ground_memory", &"ground_resize", &"ripples", &"roof_edges"]):
		return
	field_rid = _gpu.texture(size, RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT)
	cover_rid = _gpu.texture(size, RenderingDevice.DATA_FORMAT_R32_SFLOAT, _NOTHING_KNOWN)
	_under = _gpu.texture(size, RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT, _NO_ROOF)
	snow_rid = _gpu.texture(size, RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT)
	look_rid = _gpu.texture(size, RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM)
	@warning_ignore("integer_division")
	edges_rid = _gpu.texture(size / BLOCK_TEXELS, RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT)
	ripple_rid = _gpu.texture(RIPPLE_SIZE, RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT)
	_params = _gpu.buffer((HEADER_FLOATS + MAX_STAMPS * 8) * 4)
	is_ready = true


## Everything starts again from the open-ground values in the next update.
func forget() -> void:
	_gpu.rd.texture_clear(cover_rid, _NOTHING_KNOWN, 0, 1, 0, 1)
	_gpu.rd.texture_clear(_under, _NO_ROOF, 0, 1, 0, 1)


## Takes over the ground from a memory with another texel size. `push` as in ground_resize.glsl.
func take_over(before: GroundMemory, cover_map: RID, push: PackedByteArray) -> void:
	_gpu.run(&"ground_resize", [_gpu.sampled(cover_map), _gpu.sampled(before.field_rid), _gpu.sampled(before.cover_rid),
			_gpu.sampled(before._under), _gpu.sampled(before.look_rid), WeatherCompute.image(field_rid),
			WeatherCompute.image(cover_rid), WeatherCompute.image(_under), WeatherCompute.image(look_rid)], size, push)


## Lets the weather act on the ground. `params` as in ground_memory.glsl.
func update(cover_map: RID, rain_map: RID, params: PackedByteArray) -> void:
	_gpu.rd.buffer_update(_params, 0, params.size(), params)
	_gpu.run(&"ground_memory", [WeatherCompute.storage(_params), _gpu.sampled(cover_map), _gpu.sampled(rain_map),
			WeatherCompute.image(field_rid), WeatherCompute.image(cover_rid), WeatherCompute.image(_under),
			WeatherCompute.image(snow_rid), WeatherCompute.image(look_rid)], size)


func find_edges(cover_map: RID, push: PackedByteArray) -> void:
	@warning_ignore("integer_division")
	_gpu.run(&"roof_edges", [_gpu.sampled(cover_map), WeatherCompute.image(edges_rid)], size / BLOCK_TEXELS, push)


func update_ripples(push: PackedByteArray) -> void:
	_gpu.run(&"ripples", [WeatherCompute.image(ripple_rid)], RIPPLE_SIZE, push)
