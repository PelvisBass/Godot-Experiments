class_name WeatherLighting
extends Node
## Lets the weather act on the sun, a ProceduralSkyMaterial, the fog and the exposure of a scene.
## Optional: it takes the scene's own settings as those of a clear day and works from there.

@export var sun: DirectionalLight3D
@export var world: WorldEnvironment
## 1 is day, 0 is night with a faint moon.
@export_range(0.0, 1.0, 0.01) var daylight: float = 1.0
@export var overcast_colour: Color = Color(0.66, 0.71, 0.77)
## The sky after sunset, when daylight is about 0.4, and at night.
@export var dusk_colour: Color = Color(0.165, 0.225, 0.345)
@export var night_colour: Color = Color(0.024, 0.035, 0.064)
## How far the eye adapts to the dark.
@export_range(1.0, 4.0, 0.05) var night_exposure: float = 1.5
## Fog density of a clear day, and what a full downpour adds.
@export var clear_fog: float = 0.0004
@export var rain_fog: float = 0.006
@export var snow_fog: float = 0.014
@export_range(0.0, 4.0, 0.05) var sky_flash: float = 1.0

## The sky as it is now, for anything else that needs it, such as clouds.
var zenith: Color
var skyline: Color

var _sun_energy: float = 1.0
var _exposure: float = 1.0
var _top: Color
var _horizon: Color
var _grey: float = 0.0


func _init() -> void:
	process_priority = -84 # after WeatherFX, which it feeds for the next frame


func _ready() -> void:
	if sun == null:
		sun = _first(get_tree().root, "DirectionalLight3D") as DirectionalLight3D
	if world == null:
		world = _first(get_tree().root, "WorldEnvironment") as WorldEnvironment
	if sun != null:
		_sun_energy = sun.light_energy
	if world != null and world.environment != null:
		_exposure = world.environment.tonemap_exposure
		world.environment.fog_enabled = true
		world.environment.fog_aerial_perspective = 0.0
		world.environment.fog_sky_affect = 0.35
		var sky := _sky()
		if sky != null:
			_top = sky.sky_top_color
			_horizon = sky.sky_horizon_color
	_process(0.0)


static func _first(root: Node, type: String) -> Node:
	var found := root.find_children("*", type, true, false)
	return found[0] if not found.is_empty() else null


func _sky() -> ProceduralSkyMaterial:
	return world.environment.sky.sky_material as ProceduralSkyMaterial if world.environment.sky != null else null


func _process(delta: float) -> void:
	if world == null or world.environment == null:
		return
	var state := WeatherFX.read_provider(get_tree())
	var fx := WeatherFX.find(get_tree())
	var falling: float = state.get("precipitation", fx.precipitation if fx != null else 0.0)
	var cover: float = state.get("cloud_coverage", falling)
	var strength: float = state.get("sun_strength", 1.0 - 0.75 * falling)
	var haze: float = state.get("haze", 1.0)
	var snow := fx.snow_rate if fx != null else 0.0
	var flash := fx.flash if fx != null else 0.0
	var grey := clampf(maxf(smoothstep(0.55, 0.95, cover), falling * 1.2), 0.0, 1.0)
	_grey = grey if delta <= 0.0 else lerpf(_grey, grey, 1.0 - exp(-delta / 1.5))
	var dark := lerpf(1.0, 0.68, falling) * lerpf(1.0, 1.2, snow)
	var clouded := overcast_colour * dark
	var day := smoothstep(0.38, 1.0, daylight)
	var gloom := lerpf(1.0, 0.8, falling * (1.0 - snow))
	var late := night_colour.lerp(dusk_colour, smoothstep(0.0, 0.38, daylight)) * gloom
	var top := late.lerp(_top.lerp(clouded * 0.82, _grey), day)
	var horizon := (late * 1.55).lerp(_horizon.lerp(clouded * 1.12, _grey), day)
	var lit := Color(0.62, 0.70, 0.95) * flash * sky_flash * 0.8
	zenith = top + lit
	skyline = horizon + lit
	var environment := world.environment
	var sky := _sky()
	if sky != null:
		sky.sky_top_color = zenith
		sky.sky_horizon_color = skyline
		sky.ground_horizon_color = skyline
		sky.ground_bottom_color = horizon * 0.55
	environment.fog_light_color = horizon + lit * 0.7
	environment.fog_density = clear_fog * haze + rain_fog * falling * (1.0 - clampf(snow * 2.0, 0.0, 1.0)) + snow_fog * snow
	environment.tonemap_exposure = _exposure * lerpf(1.0, lerpf(1.75, 2.8, snow), _grey * day) * lerpf(night_exposure, 1.0, day)
	environment.ambient_light_energy = lerpf(1.7, lerpf(1.0, 1.5, _grey), day)
	if sun != null:
		# A closed deck scatters the sunlight: little of it still casts shadows.
		sun.light_energy = _sun_energy * strength * lerpf(1.0, 0.18, _grey) * lerpf(0.02, 1.0, daylight * daylight)
		sun.light_angular_distance = lerpf(0.5, 5.0, _grey)
		sun.light_specular = pow(1.0 - _grey, 2.0) # no sharp sun in puddles under a closed deck
	if fx != null:
		fx.sky_light = top.lerp(horizon, 0.6) * 0.72
