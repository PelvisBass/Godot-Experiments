class_name SkyProbe
extends RefCounted
## Brings a small patch of the ground maps to the CPU without waiting for the GPU.
## The answer is a few frames old, which is fine for sound.

signal answered

const SIDE: int = 32
const CELL: float = 0.75

var corner: Vector2 = Vector2.ZERO

var _cells: PackedFloat32Array = PackedFloat32Array() # per cell: height of what is on top, puddle 0..1
var _gpu: WeatherCompute = WeatherCompute.new()
var _target: RID
var _busy: bool = false


func _init() -> void:
	RenderingServer.call_on_render_thread(_create)


func _create() -> void:
	if _gpu.load_kernels([&"sky_probe"]):
		_target = _gpu.texture(SIDE, RenderingDevice.DATA_FORMAT_R32G32_SFLOAT)


func request(around: Vector3, memory: GroundMemory, map_extent: float) -> void:
	if _busy or not _target.is_valid():
		return
	_busy = true
	var start := (Vector2(around.x, around.z) / CELL).floor() * CELL - Vector2.ONE * SIDE * CELL * 0.5
	RenderingServer.call_on_render_thread(_run.bind(memory, map_extent, start))


func _run(memory: GroundMemory, map_extent: float, start: Vector2) -> void:
	var push := PackedFloat32Array([start.x, start.y, CELL, map_extent]).to_byte_array()
	_gpu.run(&"sky_probe", [_gpu.sampled(memory.cover_rid, true), _gpu.sampled(memory.look_rid, true), WeatherCompute.image(_target)], SIDE, push)
	if _gpu.rd.texture_get_data_async(_target, 0, _receive.bind(start)) != OK:
		_busy = false


func _receive(data: PackedByteArray, start: Vector2) -> void:
	_store.call_deferred(data.to_float32_array(), start)


func _store(values: PackedFloat32Array, start: Vector2) -> void:
	_cells = values
	corner = start
	_busy = false
	answered.emit()


func has_data() -> bool:
	return not _cells.is_empty()


## The surface in a cell, in world space.
func position_of(x: int, z: int) -> Vector3:
	return Vector3(corner.x + (x + 0.5) * CELL, _cells[(z * SIDE + x) * 2], corner.y + (z + 0.5) * CELL)


func puddle_of(x: int, z: int) -> float:
	return _cells[(z * SIDE + x) * 2 + 1]


## How much of the sky near a point is covered, 0..1.
func shelter(at: Vector3, radius: float = 3.5) -> float:
	if not has_data():
		return 0.0
	var covered := 0.0
	var total := 0.0
	var low := Vector2i(((Vector2(at.x, at.z) - corner - Vector2.ONE * radius) / CELL).floor()).clampi(0, SIDE - 1)
	var high := Vector2i(((Vector2(at.x, at.z) - corner + Vector2.ONE * radius) / CELL).ceil()).clampi(0, SIDE - 1)
	for z: int in range(low.y, high.y + 1):
		for x: int in range(low.x, high.x + 1):
			var place := position_of(x, z)
			var weight := maxf(1.0 - Vector2(place.x - at.x, place.z - at.z).length() / radius, 0.0)
			total += weight
			if place.y > at.y + 0.35:
				covered += weight
	return covered / maxf(total, 1e-4)
