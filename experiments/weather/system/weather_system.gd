class_name WeatherSystem
extends Node
## Owns the current weather, blends smoothly between states, and drives the shared wind.
##
## Like GlobalWindField it is found softly: consumers look up the first node in the
## "weather_provider" group and call get_weather() (a Dictionary of WeatherState.FLOAT_KEYS),
## so clouds, water and vegetation never need to know this class exists.

signal weather_changed(target: WeatherState)

@export var initial_preset: WeatherState.Preset = WeatherState.Preset.FAIR_CUMULUS
## Optional explicit starting state; overrides initial_preset when set.
@export var initial_state: WeatherState
## Push wind_speed / heading / gust / turbulence into the scene's GlobalWindField every frame.
@export var drive_wind_field: bool = true
## Create a GlobalWindField if none exists yet.
@export var create_wind_field: bool = true

var current: WeatherState
var _from: WeatherState
var _to: WeatherState
var _blend_t: float = 1.0
var _blend_duration: float = 0.0
var _wind: GlobalWindField


static func find(tree: SceneTree) -> WeatherSystem:
	if tree == null:
		return null
	for n in tree.get_nodes_in_group("weather_provider"):
		if n is WeatherSystem:
			return n as WeatherSystem
	return null


func _init() -> void:
	process_priority = -130 # before GlobalWindField (-120) and every consumer


func _enter_tree() -> void:
	add_to_group("weather_provider")


func _exit_tree() -> void:
	remove_from_group("weather_provider")


func _ready() -> void:
	current = (initial_state.duplicate() as WeatherState) if initial_state != null else WeatherState.from_preset(initial_preset)
	_from = current
	_to = current
	if create_wind_field:
		_wind = GlobalWindField.get_or_create(get_tree())
	_push_wind()


## Blend to a preset over `seconds` (0 = instant).
func transition_to_preset(preset: WeatherState.Preset, seconds: float = 20.0) -> void:
	transition_to(WeatherState.from_preset(preset), seconds)


func transition_to(target: WeatherState, seconds: float = 20.0) -> void:
	if current == null: # not in the tree yet: start with it
		initial_state = target
		return
	_from = current
	_to = target
	_blend_duration = maxf(seconds, 0.0)
	_blend_t = 0.0 if _blend_duration > 0.0 else 1.0
	if _blend_t >= 1.0:
		current = _to.duplicate() as WeatherState
	weather_changed.emit(target)


func is_transitioning() -> bool:
	return _blend_t < 1.0


## Provider protocol: a snapshot of the blended weather as plain floats.
func get_weather() -> Dictionary:
	return current.to_dictionary() if current != null else {}


func _process(delta: float) -> void:
	if _blend_t < 1.0:
		_blend_t = minf(_blend_t + delta / maxf(_blend_duration, 0.001), 1.0)
		# Smoothstep so fronts ease in and out instead of snapping at the ends.
		var s := _blend_t * _blend_t * (3.0 - 2.0 * _blend_t)
		current = _from.blended(_to, s)
	_push_wind()


func _push_wind() -> void:
	if not drive_wind_field or current == null:
		return
	if _wind == null or not is_instance_valid(_wind):
		for n in get_tree().get_nodes_in_group("wind_provider"):
			if n is GlobalWindField:
				_wind = n
				break
	if _wind == null:
		return
	var h := deg_to_rad(current.wind_heading_deg)
	_wind.wind_direction = Vector2(cos(h), sin(h))
	_wind.base_speed = current.wind_speed
	_wind.gust_strength = current.gust_strength
	_wind.turbulence = current.turbulence
