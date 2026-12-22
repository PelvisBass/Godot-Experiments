class_name LensDrops
extends CanvasLayer
## Drops on the lens while the camera is out in the rain. They come sooner when it looks up.

@export_range(0.0, 1.0, 0.05) var strength: float = 0.7

var _amount: float = 0.0
var _clock: float = 0.0
var _rect: ColorRect
var _material: ShaderMaterial


func _ready() -> void:
	layer = -1
	_material = ShaderMaterial.new()
	_material.shader = WeatherFX.load_shader("lens_drops")
	_rect = ColorRect.new()
	_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rect.material = _material
	add_child(_rect)


func _process(delta: float) -> void:
	var fx := WeatherFX.find(get_tree())
	var camera := get_viewport().get_camera_3d()
	var target := 0.0
	if fx != null and camera != null:
		var into_rain := clampf(0.45 + 0.9 * (-camera.global_basis.z).dot(-fx.fall.normalized()), 0.0, 1.0)
		target = smoothstep(0.1, 0.9, fx.rain_rate) * into_rain * (1.0 - smoothstep(0.3, 0.7, fx.shelter)) * strength
	_amount = move_toward(_amount, target, delta * (0.35 if target > _amount else 0.12))
	_clock = fposmod(_clock + delta, 1800.0)
	_rect.visible = _amount > 0.01
	_material.set_shader_parameter("amount", _amount)
	_material.set_shader_parameter("clock", _clock)
