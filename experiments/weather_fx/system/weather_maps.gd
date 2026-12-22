class_name WeatherMaps
extends Node3D
## One set of maps around the camera: two captures of the scene and the ground worked out from them.
## WeatherFX makes a new set for every quality and keeps the old one on screen until the new one is filled.

## Frames between two updates of the ground. It changes slowly, and captures use the frames between.
const GROUND_INTERVAL: int = 3

var quality: WeatherQuality
var cover: SkyCoverCamera
var rain: SkyCoverCamera
var memory: GroundMemory
## The first texel in reach of the ground maps, counted from the world origin.
var first: Vector2i = Vector2i.ZERO

var _frame: int = 0
var _owed: float = 0.0       # time that has passed since the last update of the ground
var _edges_due: bool = true


func _init(p_quality: WeatherQuality) -> void:
	quality = p_quality
	var seen: int = 0xFFFFF & ~Precipitation.FX_LAYER
	cover = SkyCoverCamera.new(quality.map_size, quality.map_extent, true, seen & ~WeatherFX.NO_BLANKET_LAYER)
	rain = SkyCoverCamera.new(quality.map_size, quality.map_extent, false, seen)
	var viewport := SkyCoverCamera.make_viewport(quality.map_size)
	viewport.add_child(cover)
	viewport.add_child(rain)
	add_child(viewport)
	memory = GroundMemory.new(quality.map_size)


func texel_size() -> float:
	return quality.map_extent / quality.map_size


## Takes one step and says whether the ground was updated. `before` is a set whose ground this one takes over,
## or null. `hurry` updates every frame, for a while after a jump.
func advance(fx: WeatherFX, eye: Vector3, dt: float, before: WeatherMaps, forget: bool, hurry: bool) -> bool:
	_owed += dt
	# The ground is worked out from captures drawn in earlier frames.
	var due := memory.is_ready and _frame > 1 and (_frame == 2 or forget or hurry or _frame % GROUND_INTERVAL == 1)
	if due:
		_update_ground(fx, before, forget)
	if quality.ripples and fx.rain_rate > 0.0 and memory.is_ready:
		var push := PackedFloat32Array([fx.clock * 1.6, clampf(fx.rain_rate * 1.3, 0.05, 1.0), GroundMemory.RIPPLE_SIZE, 0.0])
		RenderingServer.call_on_render_thread(memory.update_ripples.bind(push.to_byte_array()))
	var turn := _frame % quality.capture_interval
	if turn == 0:
		cover.capture_down(eye, texel_size() * GroundMemory.BLOCK_TEXELS)
		_edges_due = true
	elif _frame == 1 or turn == quality.capture_interval - 1:
		rain.capture_along(eye, fx.settled_fall.normalized())
	_frame += 1
	return due


func _update_ground(fx: WeatherFX, before: WeatherMaps, forget: bool) -> void:
	var texel := texel_size()
	var now := Vector2i((cover.origin_xz / texel).round())
	var last := now if before != null or forget else first
	first = now
	var cover_map := cover.effect.texture_rid
	if forget:
		RenderingServer.call_on_render_thread(memory.forget)
	elif before != null:
		var push := PackedFloat32Array([now.x, now.y, before.first.x, before.first.y, texel, before.texel_size(), 0.0, 0.0])
		RenderingServer.call_on_render_thread(memory.take_over.bind(before.memory, cover_map, push.to_byte_array()))

	var params := PackedFloat32Array()
	for column: int in 4:
		var c: Vector4 = rain.world_to_map[column]
		params.append_array([c.x, c.y, c.z, c.w])
	var wind := Vector2(fx.settled_wind.x, fx.settled_wind.z)
	var heading := wind.normalized() if wind.length() > 0.01 else Vector2.RIGHT
	var stamps := fx.take_stamps()
	params.append_array([
		now.x, now.y, last.x, last.y,
		texel, 1.0 / quality.map_size, stamps.size(), fx.deepest_snow,
		fx.rain_rate, fx.snow_speed(), _owed * fx.time_scale, 0.0,
		fx.wetness, fx.water, fx.snow_depth, 0.0,
		1.0 / fx.seconds_to_soak, 1.0 / fx.seconds_to_dry, 1.0 / fx.seconds_to_fill_puddles, 1.0 / fx.seconds_to_drain_puddles,
		fx.melt_speed(), fx.prints_last, fx.puddle_scale, fx.puddle_amount,
		heading.x, heading.y, clampf(wind.length() / 9.0, 0.15, 1.0), 0.0,
	])
	for stamp: PackedFloat32Array in stamps:
		params.append_array(stamp)
	_owed = 0.0
	RenderingServer.call_on_render_thread(memory.update.bind(cover_map, rain.effect.texture_rid, params.to_byte_array()))
	if _edges_due:
		_edges_due = false
		var push := PackedFloat32Array([cover.origin_xz.x, cover.origin_xz.y, texel, 0.9])
		RenderingServer.call_on_render_thread(memory.find_edges.bind(cover_map, push.to_byte_array()))
