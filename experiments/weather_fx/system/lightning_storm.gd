class_name LightningStorm
extends Node3D
## Lightning: crooked, branching bolts to the ground, sheet lightning inside the clouds, and the
## light they throw on the scene. Thunder is left to whoever listens to `struck` (WeatherAudio).
##
## How often it strikes comes from the "lightning" value of the weather provider, or `activity`.
## Clouds can read the current flash from the group "lightning_provider", get_cloud_flash().

## `strength` is 0..1. `distance` is from the camera, so thunder is due after distance / 343 s.
signal struck(position: Vector3, distance: float, strength: float, reached_ground: bool)

const GROUP: StringName = &"lightning_provider"

@export var use_weather_provider: bool = true
@export_range(0.0, 1.0, 0.01) var activity: float = 0.0
## Strikes in a minute at activity 1.
@export_range(1.0, 60.0, 1.0) var strikes_per_minute: float = 14.0
## Share of strikes that come down to the ground.
@export_range(0.0, 1.0, 0.05) var ground_share: float = 0.55
@export var nearest: float = 140.0
@export var farthest: float = 3800.0
## Used when the weather does not say how high the clouds are.
@export var cloud_base: float = 900.0
@export var ground_height: float = 0.0
@export_group("Light")
@export_range(0.0, 4.0, 0.05) var flash_strength: float = 1.0
@export var flash_shadows: bool = true
## One soft swell of light instead of flicker, for players who are sensitive to flashing.
@export var reduce_flashing: bool = false

## Light level of the current flash, 0 when dark.
var flash: float = 0.0

var _light: DirectionalLight3D
var _bolt: MeshInstance3D
var _material: ShaderMaterial
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _wait: float = 4.0
var _age: float = INF
var _pulses: Array[Vector2] = [] # x time, y strength
var _source: Vector3 = Vector3.ZERO
var _reach: float = 0.0


func _init() -> void:
	process_priority = -95 # before clouds (-90) and WeatherFX (-85)


func _enter_tree() -> void:
	add_to_group(GROUP)


func _exit_tree() -> void:
	remove_from_group(GROUP)


func _ready() -> void:
	_rng.randomize()
	_light = DirectionalLight3D.new()
	_light.light_color = Color(0.74, 0.82, 1.0)
	_light.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	_light.shadow_enabled = flash_shadows
	_light.directional_shadow_max_distance = 80.0
	_light.visible = false
	add_child(_light)
	_material = ShaderMaterial.new()
	_material.shader = WeatherFX.load_shader("lightning_bolt")
	_bolt = MeshInstance3D.new()
	_bolt.material_override = _material
	_bolt.layers = Precipitation.FX_LAYER
	_bolt.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_bolt.top_level = true
	_bolt.visible = false
	add_child(_bolt)


## Lets the storm decide where and how the next strike comes, now.
func strike() -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	# Even over the area: far strikes are more common than near ones. Half of them ahead of the camera.
	var distance := lerpf(nearest, farthest, sqrt(_rng.randf()) * _rng.randf_range(0.35, 1.0))
	var ahead := -camera.global_basis.z
	var angle := atan2(ahead.z, ahead.x) + _rng.randfn(0.0, 0.5) if _rng.randf() < 0.55 else _rng.randf() * TAU
	strike_at(camera.global_position + Vector3(cos(angle), 0.0, sin(angle)) * distance, _rng.randf() < ground_share)


## Strikes at a place. A strike that stays in the cloud only lights it up from inside.
func strike_at(target: Vector3, to_ground: bool = true) -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var base := cloud_base
	if use_weather_provider:
		base = float(WeatherFX.read_provider(get_tree()).get("cloud_base_altitude", cloud_base))
	var top := Vector3(target.x + _rng.randfn(0.0, base * 0.2), ground_height + base * 1.08, target.z + _rng.randfn(0.0, base * 0.2))
	_bolt.visible = to_ground
	var foot := _surface_below(target)
	if to_ground:
		_bolt.mesh = _grow_bolt(top, foot)
		_source = foot.lerp(top, 0.35)
	else:
		_source = top + Vector3.UP * base * 0.3
	var place := foot if to_ground else _source
	var distance := camera.global_position.distance_to(place)
	_reach = 1.0 / (1.0 + pow(distance / 900.0, 2.0)) * (1.0 if to_ground else 0.4)
	_pulses.clear()
	if reduce_flashing:
		_pulses.append(Vector2(0.0, 0.6))
	else:
		# One to four return strokes down the same channel, then a dim current that lingers.
		var time := 0.03
		for i: int in _rng.randi_range(1, 4) if to_ground else _rng.randi_range(3, 7):
			_pulses.append(Vector2(time, _rng.randf_range(0.45, 1.0)))
			time += _rng.randf_range(0.04, 0.13)
	_age = 0.0
	struck.emit(place, distance, clampf(_reach * 1.3, 0.05, 1.0), to_ground)


## xyz where the cloud lights up, w how strongly. Read by the cloud module if it is present.
func get_cloud_flash() -> Vector4:
	return Vector4(_source.x, maxf(_source.y, ground_height + cloud_base * 1.15), _source.z, _level() * flash_strength)


func _process(delta: float) -> void:
	if use_weather_provider:
		activity = float(WeatherFX.read_provider(get_tree()).get("lightning", activity))
	if activity > 0.01:
		_wait -= delta * activity * strikes_per_minute / 60.0
		if _wait <= 0.0:
			_wait = clampf(-log(maxf(_rng.randf(), 1e-4)), 0.12, 3.0)
			strike()
	_age += delta
	var level := _level()
	flash = level * _reach * flash_strength
	_light.visible = flash > 0.004
	if _light.visible:
		_light.light_energy = flash * 16.0
		_light.shadow_enabled = flash_shadows
		var camera := get_viewport().get_camera_3d()
		if camera != null:
			var towards := camera.global_position - _source
			if towards.length() > 1.0 and absf(towards.normalized().y) < 0.999:
				_light.global_transform = Transform3D(Basis.looking_at(towards), camera.global_position)
	if _bolt.visible:
		_material.set_shader_parameter("brightness", level)
		_material.set_shader_parameter("grown", clampf(_age / 0.03, 0.0, 1.0) if not reduce_flashing else 1.0)
		if _age > 1.2:
			_bolt.visible = false
	var fx := WeatherFX.find(get_tree())
	if fx != null:
		fx.flash = flash


func _level() -> float:
	if _age > 1.6:
		return 0.0
	if reduce_flashing:
		return 0.6 * smoothstep(0.0, 0.12, _age) * exp(-_age * 3.2)
	var level := 0.0
	for pulse: Vector2 in _pulses:
		if _age >= pulse.x:
			level += pulse.y * exp(-(_age - pulse.x) / 0.038)
	if not _pulses.is_empty() and _age > _pulses[0].x:
		level += 0.12 * exp(-(_age - _pulses[0].x) / 0.22)
	return level if level > 0.003 else 0.0


func _surface_below(target: Vector3) -> Vector3:
	var query := PhysicsRayQueryParameters3D.create(
			Vector3(target.x, ground_height + 400.0, target.z), Vector3(target.x, ground_height - 200.0, target.z))
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	return hit["position"] if not hit.is_empty() else Vector3(target.x, ground_height, target.z)


func _grow_bolt(top: Vector3, foot: Vector3) -> ArrayMesh:
	var points := PackedVector3Array()
	var directions := PackedVector3Array()
	var sides := PackedVector2Array()
	var colours := PackedColorArray()
	var indices := PackedInt32Array()
	var trunk := _crooked(top, foot, 0.11, 8)
	var paths: Array[Array] = [[trunk, 1.0, 1.0, 0.0, 1.0]] # points, width, brightness, start and end along the bolt
	var height := top.distance_to(foot)
	for i: int in _rng.randi_range(7, 14):
		var at := _rng.randf_range(0.08, 0.86)
		_branch(paths, trunk, at, height * _rng.randf_range(0.10, 0.34) * (1.15 - at), 0.5, 0.42, 0.0, 1.0, 1)
	for path: Array in paths:
		var line: PackedVector3Array = path[0]
		var width: float = path[1]
		var bright: float = path[2]
		for i: int in line.size() - 1:
			var a := line[i]
			var b := line[i + 1]
			var f0 := float(i) / float(line.size() - 1)
			var f1 := float(i + 1) / float(line.size() - 1)
			var fade := 1.0 if width >= 1.0 else 1.0 - 0.8 * f0
			var base := points.size()
			for corner: int in 4:
				var end := corner >= 2
				points.append(b if end else a)
				directions.append((b - a).normalized())
				sides.append(Vector2(-1.0 if corner % 2 == 0 else 1.0, lerpf(path[3], path[4], f1 if end else f0)))
				colours.append(Color(width * fade, bright * fade, 0.0))
			indices.append_array([base, base + 1, base + 2, base + 1, base + 3, base + 2])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_NORMAL] = directions
	arrays[Mesh.ARRAY_TEX_UV] = sides
	arrays[Mesh.ARRAY_COLOR] = colours
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.custom_aabb = mesh.get_aabb().grow(60.0)
	return mesh


func _branch(paths: Array[Array], parent: PackedVector3Array, at: float, length: float, width: float, bright: float,
		along_from: float, along_to: float, depth: int) -> void:
	var index := clampi(int(at * (parent.size() - 1)), 0, parent.size() - 2)
	var start := parent[index]
	var heading := (parent[parent.size() - 1] - parent[0]).normalized()
	var turn := heading.cross(Vector3(_rng.randfn(), _rng.randfn(), _rng.randfn())).normalized()
	var direction := heading.rotated(turn, deg_to_rad(_rng.randf_range(18.0, 52.0)))
	var line := _crooked(start, start + direction * length, 0.15, 6 if depth == 1 else 4)
	var here := lerpf(along_from, along_to, at)
	var there := minf(here + 0.35 * (along_to - along_from), 1.0)
	paths.append([line, width, bright, here, there])
	if depth < 3 and length > 25.0:
		for i: int in _rng.randi_range(1, 3):
			_branch(paths, line, _rng.randf_range(0.2, 0.9), length * _rng.randf_range(0.25, 0.5), width * 0.55, bright * 0.6, here, there, depth + 1)


## Splits a line again and again and moves each new point aside.
func _crooked(from: Vector3, to: Vector3, sway: float, rounds: int) -> PackedVector3Array:
	var line := PackedVector3Array([from, to])
	for i: int in rounds:
		var finer := PackedVector3Array()
		for k: int in line.size() - 1:
			var a := line[k]
			var b := line[k + 1]
			var span := a.distance_to(b)
			finer.append(a)
			finer.append((a + b) * 0.5 + Vector3(_rng.randfn(), _rng.randfn() * 0.5, _rng.randfn()) * span * sway)
		finer.append(line[line.size() - 1])
		line = finer
	return line
