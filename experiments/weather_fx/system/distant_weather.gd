class_name DistantWeather
extends MeshInstance3D
## Shafts of rain under far clouds, and a rainbow when the sun shines into rain from behind.

@export_range(100.0, 20000.0, 50.0) var radius: float = 2500.0
@export var rainbow: bool = true
@export var sun: DirectionalLight3D
## Set to hold the rainbow at a strength, -1 lets the weather decide.
@export_range(-1.0, 1.0, 0.05) var rainbow_override: float = -1.0

var _bow: float = 0.0
var _material: ShaderMaterial


func _ready() -> void:
	var dome := SphereMesh.new()
	dome.radius = 1.0
	dome.height = 2.0
	dome.radial_segments = 48
	dome.rings = 24
	mesh = dome
	_material = ShaderMaterial.new()
	_material.shader = WeatherFX.load_shader("distant_weather")
	_material.render_priority = -10
	material_override = _material
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	layers = Precipitation.FX_LAYER
	custom_aabb = AABB(Vector3.ONE * -1.0, Vector3.ONE * 2.0)
	if sun == null:
		var lights := get_tree().root.find_children("*", "DirectionalLight3D", true, false)
		sun = lights[0] as DirectionalLight3D if not lights.is_empty() else null


func _process(delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	var fx := WeatherFX.find(get_tree())
	if camera == null or fx == null:
		return
	global_transform = Transform3D(Basis.from_scale(Vector3.ONE * minf(radius, camera.far * 0.9)), camera.global_position)
	var state := WeatherFX.read_provider(get_tree())
	# Showery weather has shafts. Under a closed rain deck everything is one grey veil already.
	var cover: float = state.get("cloud_coverage", 0.5)
	var type: float = state.get("cloud_type", 0.5)
	var falling := maxf(fx.precipitation, smoothstep(0.55, 0.7, type) * 0.7)
	var shafts := falling * smoothstep(0.45, 0.7, type) * 0.75
	var to_sun := Vector3.UP
	var light := 0.0
	if sun != null:
		to_sun = sun.global_basis.z.normalized()
		light = sun.light_energy
	# Rain ahead, sun behind and not higher than 42 degrees. It outlasts the shower a little.
	var target := clampf(fx.rain_rate * 3.0, 0.0, 1.0) * smoothstep(0.35, 0.9, light) * (1.0 - smoothstep(0.62, 0.92, cover))
	target *= smoothstep(-0.02, 0.05, to_sun.y) * smoothstep(0.70, 0.55, to_sun.y)
	if rainbow_override >= 0.0:
		target = rainbow_override
	_bow = move_toward(_bow, target if rainbow else 0.0, delta * (0.25 if target > _bow else 0.06))
	visible = shafts > 0.01 or _bow > 0.01
	_material.set_shader_parameter("shafts", shafts)
	_material.set_shader_parameter("bow", _bow * 0.55)
	_material.set_shader_parameter("to_sun", to_sun)
	_material.set_shader_parameter("sun_colour", Vector3(sun.light_color.r, sun.light_color.g, sun.light_color.b) if sun != null else Vector3.ONE)
	_material.set_shader_parameter("shaft_colour", fx.sky_light * (0.75 + fx.flash * 2.0))
