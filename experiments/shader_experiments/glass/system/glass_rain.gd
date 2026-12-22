class_name GlassRain
extends Node
## Rain on glass. Simulates one square of wet glass that repeats, and every material given to it shows that square,
## so a hundred windows cost the same simulation as one.
##
## A drop rests until its weight, or the wind, overcomes surface tension. Then it runs, takes up the drops in its
## way, leaves a film and small beads behind, and stops when it has become too light. SI units throughout.

const GROUP: StringName = &"glass_rain"
const MAX_DROPS: int = 20480 # a storm settles at about 19000
const MAX_RUNNERS: int = 220
const CELLS: int = 96
const PINS: int = 256 # side of the table of surface irregularities

const GRAVITY: float = 9.81
const DENSITY: float = 1000.0
const SURFACE_TENSION: float = 0.072
const VISCOSITY: float = 0.001
const AIR_DENSITY: float = 1.2
## Volume of a resting drop divided by its radius cubed: a spherical cap at 45 degrees.
const CAP: float = 0.688
## Retention force of a round drop, F = 24 / pi^3 * tension * width * (cos receding - cos advancing).
const RETENTION: float = 0.774 * SURFACE_TENSION * 2.0
const LARGEST: float = 0.0045
const SMALLEST: float = 0.0003 # smaller ones would not fill a pixel of the map

enum Quality { LOW = 1024, HIGH = 2048 }

## How hard it rains against the glass: 0 dry, 0.3 steady rain, 1 a storm blowing straight at it.
@export_range(0.0, 1.0, 0.01) var intensity: float = 0.35
## Follow the precipitation of the first node in the group "weather_provider" instead.
@export var use_weather_provider: bool = false
## Air moving along the glass in m/s, x to the right as seen from outside and y down. Drops on a car's windscreen
## run upwards from about 15 m/s.
@export var wind_along: Vector2 = Vector2.ZERO
## Time for a large drop to dry when the rain stops.
@export_range(5.0, 1200.0, 1.0) var seconds_to_dry: float = 120.0
## Seconds of rain already on the glass at the start.
@export_range(0.0, 120.0, 1.0) var start_wet: float = 45.0
## Materials that show the rain. wet() adds more at run time.
@export var materials: Array[GlassMaterial] = []

@export_group("Glass surface")
## Contact angles in degrees. Clean glass is lower, waxed glass higher. The further they lie apart, the larger a
## drop gets before it runs.
@export_range(10.0, 110.0, 1.0) var advancing_angle: float = 55.0
@export_range(0.0, 100.0, 1.0) var receding_angle: float = 20.0

@export_group("Resolution")
@export var quality: Quality = Quality.HIGH:
	set(value):
		if quality != value:
			quality = value
			if is_inside_tree():
				_build_renderer()
## Metres of glass before the pattern repeats. Smaller is sharper close up but repeats sooner. Set before _ready.
@export_range(0.2, 2.0, 0.05) var tile_size: float = 0.8

var drop_count: int = 0
var runner_count: int = 0
## CPU time of the last step in microseconds.
var step_usec: int = 0

var _renderer: DropMapRenderer = null
var _clock: float = 0.0
var _owed: float = 0.0
var _rng := RandomNumberGenerator.new()
var _asleep: bool = false
var _dry_for: float = 0.0
var _edge_water: float = 0.0 # 0..1, standing on the lower frame

# One entry per drop. A radius of 0 marks a free slot.
var _x := PackedFloat32Array()
var _y := PackedFloat32Array()
var _r := PackedFloat32Array()
var _speed := PackedFloat32Array()
var _since_bead := PackedFloat32Array()
var _runs := PackedByteArray()
var _next := PackedInt32Array()
var _cell := PackedInt32Array()
var _first := PackedInt32Array() # first drop in every cell
var _gpu := PackedFloat32Array()
var _free := PackedInt32Array()
var _runners := PackedInt32Array()
var _pins := PackedFloat32Array()
var _used: int = 0 # slots below this may hold a drop
var _drying: int = 0


static func get_or_create(tree: SceneTree) -> GlassRain:
	var existing := tree.get_first_node_in_group(GROUP) as GlassRain
	if existing != null:
		return existing
	var made := GlassRain.new()
	made.name = "GlassRain"
	(tree.current_scene if tree.current_scene != null else tree.root as Node).add_child(made)
	return made


func _init() -> void:
	process_priority = -80
	_x.resize(MAX_DROPS)
	_y.resize(MAX_DROPS)
	_r.resize(MAX_DROPS)
	_speed.resize(MAX_DROPS)
	_since_bead.resize(MAX_DROPS)
	_runs.resize(MAX_DROPS)
	_next.resize(MAX_DROPS)
	_cell.resize(MAX_DROPS)
	_gpu.resize(MAX_DROPS * 8)
	_first.resize(CELLS * CELLS)
	_first.fill(-1)


func _enter_tree() -> void:
	add_to_group(GROUP)


func _ready() -> void:
	_rng.seed = 20
	_make_pins()
	_build_renderer()
	for i: int in int(_hits_per_second() * start_wet):
		_hit()
		# A drop this heavy would have run off long ago. Without this they would all start at the same moment.
		for heavy: int in _runners:
			_remove(heavy)
		_runners.clear()
	_edge_water = clampf(_edge_target() * start_wet / 20.0, 0.0, 1.0)


func _exit_tree() -> void:
	remove_from_group(GROUP)
	for material: GlassMaterial in materials:
		if material != null:
			material.set_shader_parameter(&"rain_amount", 0.0)
			material.set_shader_parameter(&"drop_map", null)
	if _renderer != null:
		_renderer.release()
		_renderer = null


## Shows the rain on this material. Panes get different parts of the pattern unless an offset is given.
func wet(material: GlassMaterial, offset: Vector2 = Vector2.INF) -> void:
	if not materials.has(material):
		materials.append(material)
	var shift: Vector2 = offset
	if shift == Vector2.INF:
		shift = Vector2(_rng.randf(), _rng.randf()) * tile_size
	material.set_shader_parameter(&"drop_offset", shift)
	_connect_material(material)


## Wipes all water off.
func clear() -> void:
	_r.fill(0.0)
	_runs.fill(0)
	_gpu.fill(0.0)
	_first.fill(-1)
	_runners.clear()
	_free.clear()
	_used = 0
	drop_count = 0
	_set_edge_water(0.0)
	_asleep = false


## Radius in metres at which a drop starts to run on a vertical pane without wind.
func critical_radius() -> float:
	return sqrt(RETENTION * _hysteresis() / (DENSITY * GRAVITY * CAP))


func _build_renderer() -> void:
	if _renderer != null:
		_renderer.release()
	_renderer = DropMapRenderer.new(int(quality), MAX_DROPS)
	_asleep = false
	for material: GlassMaterial in materials:
		if material != null:
			_connect_material(material)


func _connect_material(material: GlassMaterial) -> void:
	if _renderer == null:
		return
	material.set_shader_parameter(&"drop_map", _renderer.texture)
	material.set_shader_parameter(&"drop_tile", tile_size)
	material.set_shader_parameter(&"rain_amount", 1.0)
	material.set_shader_parameter(&"edge_water", _edge_water)


func _process(delta: float) -> void:
	if use_weather_provider:
		var provider: Node = get_tree().get_first_node_in_group(&"weather_provider")
		if provider != null and provider.has_method(&"get_weather"):
			var weather: Dictionary = provider.call(&"get_weather")
			intensity = clampf(float(weather.get("precipitation", 0.0)), 0.0, 1.0)
	if _asleep and intensity <= 0.0:
		return
	var started: int = Time.get_ticks_usec()
	var dt: float = minf(delta, 1.0 / 20.0)
	_clock += dt
	_rain(dt)
	_run_drops(dt)
	_dry(dt)
	_fill_edge(dt)
	step_usec = Time.get_ticks_usec() - started
	runner_count = _runners.size()
	_renderer.render(_gpu.slice(0, _used * 8).to_byte_array(), tile_size, _clock, dt)
	# Dry, and the last film has gone as well.
	_asleep = drop_count == 0 and intensity <= 0.0 and _edge_water <= 0.0 and _film_gone(dt)


## Runners feed the water on the lower frame, unless the wind drives them up. It dries slower than the drops.
func _fill_edge(dt: float) -> void:
	var target: float = _edge_target()
	if target > _edge_water:
		_set_edge_water(minf(_edge_water + dt * intensity / 8.0, target))
	else:
		_set_edge_water(maxf(_edge_water - dt / (seconds_to_dry * 1.5), target))


func _set_edge_water(value: float) -> void:
	if value == _edge_water:
		return
	_edge_water = value
	for material: GlassMaterial in materials:
		if material != null:
			material.set_shader_parameter(&"edge_water", _edge_water)


func _edge_target() -> float:
	return clampf(intensity * 4.0, 0.0, 1.0) if _pull(critical_radius()).y > 0.0 else 0.0


func _film_gone(dt: float) -> bool:
	_dry_for = _dry_for + dt if drop_count == 0 else 0.0
	return _dry_for > 20.0


# --- Rain ------------------------------------------------------------------------------------------------------

func _hits_per_second() -> float:
	return 2000.0 * pow(intensity, 1.5) * tile_size * tile_size


func _rain(dt: float) -> void:
	_owed += _hits_per_second() * dt
	var hits: int = int(_owed)
	_owed -= float(hits)
	for i: int in hits:
		_hit()


## Falling drops are mostly small; the mean grows with the rain (after Marshall and Palmer).
func _hit() -> void:
	var diameter: float = 0.0006 + minf(-log(1.0 - _rng.randf()) * lerpf(0.0004, 0.0009, intensity), 0.004)
	var volume: float = PI / 6.0 * diameter * diameter * diameter
	_add_water(_rng.randf() * tile_size, _rng.randf() * tile_size, volume)


## Adds to the drop that is there, or makes a new one.
func _add_water(x: float, y: float, volume: float) -> void:
	var radius: float = pow(volume / CAP, 1.0 / 3.0)
	var hit: int = _touching(x, y, radius, -1)
	if hit < 0:
		_create(x, y, radius, 1.0, _clock)
		return
	_grow(hit, x, y, volume)
	if _runs[hit] == 0:
		_join_neighbours(hit)
		_let_go_if_heavy(hit)


func _let_go_if_heavy(i: int) -> void:
	if _runs[i] == 1 or _runners.size() >= MAX_RUNNERS:
		return
	var r: float = _r[i]
	var pull: Vector2 = _pull(r)
	var hold: float = RETENTION * _hysteresis() * r * _pin(_x[i], _y[i])
	if pull.length_squared() > hold * hold:
		_runs[i] = 1
		_speed[i] = 0.0
		_since_bead[i] = 0.0
		_runners.append(i)


# --- Running drops ---------------------------------------------------------------------------------------------

func _run_drops(dt: float) -> void:
	for i: int in _runners.duplicate():
		if _r[i] > 0.0 and _runs[i] == 1 and not _run(i, dt):
			_runs[i] = 0
			_gpu[i * 8 + 7] = fposmod(_gpu[i * 8 + 7], 1.0)
	# A drop that was swallowed frees its place for a new one, which may be running by now: list each place once.
	var still := PackedInt32Array()
	for i: int in _runners:
		if _r[i] > 0.0 and _runs[i] == 1:
			_runs[i] = 2
			still.append(i)
	for i: int in still:
		_runs[i] = 1
	_runners = still


## Moves one drop. False when it has come to rest or is gone.
func _run(i: int, dt: float) -> bool:
	var r: float = _r[i]
	var x: float = _x[i]
	var y: float = _y[i]
	var pull: Vector2 = _pull(r)
	var force: float = pull.length()
	# It moves a little easier than it starts.
	var hold: float = RETENTION * _hysteresis() * r * _pin(x, y) * 0.82
	# Drag in the thin wedge of water at the rim: 6 ln(10^4) / angle for each side.
	var drag: float = VISCOSITY * 2.0 * r * 110.0
	var mass: float = DENSITY * CAP * r * r * r
	var target: float = clampf((force - hold) / drag, 0.0, 0.7)
	var speed: float = lerpf(_speed[i], target, 1.0 - exp(-dt * drag / mass))
	if target < 0.002 and speed < 0.004:
		_speed[i] = 0.0
		return false
	_speed[i] = speed

	# Uneven wetting pushes it sideways, more so while it is slow.
	var ahead: Vector2 = pull / maxf(force, 1e-9)
	var side := Vector2(-ahead.y, ahead.x)
	var reach: float = r * 1.5
	var uneven: float = _pin(x - side.x * reach, y - side.y * reach) - _pin(x + side.x * reach, y + side.y * reach)
	var before := Vector2(_gpu[i * 8 + 4], _gpu[i * 8 + 5])
	var heading: Vector2 = (ahead + side * uneven * clampf(0.7 / (speed + 0.06), 1.0, 6.0)).normalized()
	heading = before.lerp(heading, 1.0 - exp(-speed * dt / 0.004)).normalized()

	var left: float = speed * dt
	var hop: float = r * 0.8
	while left > 0.0:
		var length: float = minf(left, hop)
		left -= length
		x = fposmod(x + heading.x * length, tile_size)
		y = fposmod(y + heading.y * length, tile_size)
		_move(i, x, y)
		var met: int = _touching(x, y, _r[i], i)
		while met >= 0:
			_swallow(i, met)
			met = _touching(_x[i], _y[i], _r[i], i)
		x = _x[i]
		y = _y[i]
		_leave_water(i, x, y, heading, length)
	r = _r[i]

	var stretch: float = lerpf(_gpu[i * 8 + 3], 1.0 + minf(speed * 6.0, 1.1), 1.0 - exp(-dt * 10.0))
	var at: int = i * 8
	_gpu[at + 3] = stretch
	_gpu[at + 4] = heading.x
	_gpu[at + 5] = heading.y
	# Random part, 1 for running, and the way since the last frame in millimetres, so that the film has no gaps.
	_gpu[at + 7] = fposmod(_gpu[at + 7], 1.0) + 1.0 + roundf(speed * dt * 1000.0)
	return true


## A film over the full width, thicker for large drops, and now and then a bead that breaks off the tail.
func _leave_water(i: int, x: float, y: float, heading: Vector2, length: float) -> void:
	var r: float = _r[i]
	var relative: float = r / 0.0025
	var lost: float = 2.0 * r * 0.000022 * relative * relative * length
	_since_bead[i] -= length
	if _since_bead[i] <= 0.0:
		_since_bead[i] = r * _rng.randf_range(0.7, 2.4)
		var bead: float = maxf(r * _rng.randf_range(0.09, 0.26), SMALLEST * 1.3)
		var back: float = r * sqrt(_gpu[i * 8 + 3]) + bead * 1.5
		var off: float = r * _rng.randf_range(-0.35, 0.35)
		var bx: float = fposmod(x - heading.x * back - heading.y * off, tile_size)
		var by: float = fposmod(y - heading.y * back + heading.x * off, tile_size)
		_create(bx, by, bead, _rng.randf_range(1.0, 1.5), -10.0)
		lost += CAP * bead * bead * bead
	var volume: float = maxf(CAP * r * r * r - lost, CAP * SMALLEST * SMALLEST * SMALLEST)
	_set_radius(i, pow(volume / CAP, 1.0 / 3.0))


## Weight plus wind, in newtons.
func _pull(r: float) -> Vector2:
	var weight: float = DENSITY * GRAVITY * CAP * r * r * r
	var push: Vector2 = wind_along * wind_along.length() * (0.5 * AIR_DENSITY * 0.5 * 0.55 * r * r)
	return Vector2(push.x, weight + push.y)


func _hysteresis() -> float:
	return maxf(cos(deg_to_rad(receding_angle)) - cos(deg_to_rad(advancing_angle)), 0.01)


# --- Drops -----------------------------------------------------------------------------------------------------

func _create(x: float, y: float, r: float, stretch: float, born: float) -> void:
	var i: int
	if _free.size() > 0:
		i = _free[_free.size() - 1]
		_free.resize(_free.size() - 1)
	elif _used < MAX_DROPS:
		i = _used
		_used += 1
	else:
		return
	drop_count += 1
	_runs[i] = 0
	_speed[i] = 0.0
	_x[i] = x
	_y[i] = y
	_cell[i] = -1
	_move(i, x, y)
	_set_radius(i, r)
	var at: int = i * 8
	_gpu[at + 3] = stretch
	_gpu[at + 4] = 0.0
	_gpu[at + 5] = 1.0
	_gpu[at + 6] = born
	_gpu[at + 7] = _rng.randf() * 0.999


func _remove(i: int) -> void:
	_unlink(i)
	_r[i] = 0.0
	_runs[i] = 0
	_gpu[i * 8 + 2] = 0.0
	_free.append(i)
	drop_count -= 1


func _set_radius(i: int, r: float) -> void:
	r = minf(r, LARGEST)
	_r[i] = r
	_gpu[i * 8 + 2] = r


func _move(i: int, x: float, y: float) -> void:
	_x[i] = x
	_y[i] = y
	_gpu[i * 8] = x
	_gpu[i * 8 + 1] = y
	var per_metre: float = float(CELLS) / tile_size
	var cell: int = mini(int(y * per_metre), CELLS - 1) * CELLS + mini(int(x * per_metre), CELLS - 1)
	if cell == _cell[i]:
		return
	_unlink(i)
	_cell[i] = cell
	_next[i] = _first[cell]
	_first[cell] = i


func _unlink(i: int) -> void:
	var cell: int = _cell[i]
	if cell < 0:
		return
	var at: int = _first[cell]
	if at == i:
		_first[cell] = _next[i]
	else:
		while _next[at] != i:
			at = _next[at]
		_next[at] = _next[i]
	_cell[i] = -1


## The largest drop whose rim a drop of this size would touch, or -1.
func _touching(x: float, y: float, r: float, ignore: int) -> int:
	var per_metre: float = float(CELLS) / tile_size
	var reach: float = r + LARGEST
	var half: float = tile_size * 0.5
	var best: int = -1
	var best_r: float = 0.0
	for cy: int in range(floori((y - reach) * per_metre), floori((y + reach) * per_metre) + 1):
		var row: int = posmod(cy, CELLS) * CELLS
		for cx: int in range(floori((x - reach) * per_metre), floori((x + reach) * per_metre) + 1):
			var i: int = _first[row + posmod(cx, CELLS)]
			while i >= 0:
				var other: float = _r[i]
				if i != ignore and other > best_r:
					var dx: float = absf(_x[i] - x)
					var dy: float = absf(_y[i] - y)
					if dx > half:
						dx = tile_size - dx
					if dy > half:
						dy = tile_size - dy
					var gap: float = (r + other) * 0.92
					if dx * dx + dy * dy < gap * gap:
						best = i
						best_r = other
				i = _next[i]
	return best


## Adds water at x, y to drop i. The drop shifts towards it by its share.
func _grow(i: int, x: float, y: float, volume: float) -> void:
	var own: float = CAP * _r[i] * _r[i] * _r[i]
	var share: float = volume / (own + volume)
	var dx: float = wrapf(x - _x[i], -tile_size * 0.5, tile_size * 0.5)
	var dy: float = wrapf(y - _y[i], -tile_size * 0.5, tile_size * 0.5)
	_move(i, fposmod(_x[i] + dx * share, tile_size), fposmod(_y[i] + dy * share, tile_size))
	_set_radius(i, pow((own + volume) / CAP, 1.0 / 3.0))
	if share > 0.04:
		_gpu[i * 8 + 6] = _clock


func _swallow(i: int, other: int) -> void:
	var r: float = _r[other]
	_grow(i, _x[other], _y[other], CAP * r * r * r)
	_remove(other)


func _join_neighbours(i: int) -> void:
	var met: int = _touching(_x[i], _y[i], _r[i], i)
	while met >= 0 and _runs[met] == 0:
		_swallow(i, met)
		met = _touching(_x[i], _y[i], _r[i], i)


## Evaporation takes the same area from every drop, so small ones go first. A part of the drops each frame.
func _dry(dt: float) -> void:
	if _used == 0:
		return
	var frames: int = 30
	var humid: float = lerpf(1.0, 0.1, minf(intensity * 4.0, 1.0))
	var area: float = 0.0025 * 0.0025 / seconds_to_dry * dt * float(frames) * humid
	for k: int in ceili(float(_used) / float(frames)):
		_drying = (_drying + 1) % _used
		var r: float = _r[_drying]
		if r <= 0.0:
			continue
		var rest: float = r * r - area
		if rest < SMALLEST * SMALLEST:
			_remove(_drying)
		else:
			_set_radius(_drying, sqrt(rest))


# --- Surface ---------------------------------------------------------------------------------------------------

## Dirt and grease make some places hold drops better than others. That is what bends their paths.
func _make_pins() -> void:
	var noise := FastNoiseLite.new()
	noise.seed = 5
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.05
	noise.fractal_octaves = 4
	var image: Image = noise.get_seamless_image(PINS, PINS)
	_pins.resize(PINS * PINS)
	for y: int in PINS:
		for x: int in PINS:
			_pins[y * PINS + x] = lerpf(0.55, 1.45, image.get_pixel(x, y).r)


func _pin(x: float, y: float) -> float:
	var per_metre: float = float(PINS) / tile_size
	return _pins[posmod(int(y * per_metre), PINS) * PINS + posmod(int(x * per_metre), PINS)]
