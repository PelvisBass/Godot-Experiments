class_name MenuBackdrop
extends ColorRect
## A demo's picture across the whole screen, with depth, and the liquid ring that brings in the next one.

const SHADER: Shader = preload("res://menu/shaders/backdrop.gdshader")
const SECONDS: float = 1.05

## Shared, so that the menu and the cover over a loading demo show the very same picture.
static var _look: Vector2 = Vector2.ZERO
static var _look_frame: int = -1

var _shell: DemoShell
var _material: ShaderMaterial = ShaderMaterial.new()
var _shown: int = -1
var _coming: int = -1
var _wanted: int = -1
var _wanted_origin: Vector2
var _progress: float = 0.0
var _dissolving: bool = false


func _init(shell: DemoShell) -> void:
	_shell = shell
	_material.shader = SHADER
	material = _material
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)


## Without a ring.
func set_picture(index: int) -> void:
	_shown = index
	_wanted = index
	_coming = -1
	_progress = 0.0
	_dissolving = false
	_put(index, "a")
	_material.set_shader_parameter(&"progress", 0.0)
	_material.set_shader_parameter(&"dissolve", 0.0)


## Lets the picture arrive behind a ring that starts at origin. The last wish wins.
func change_to(index: int, origin: Vector2) -> void:
	_wanted = index
	_wanted_origin = origin


## Opens the picture from origin outwards and shows what is behind this control.
func uncover(origin: Vector2) -> void:
	_dissolving = true
	_progress = 0.0001
	_material.set_shader_parameter(&"dissolve", 1.0)
	_material.set_shader_parameter(&"origin", origin)
	while _progress < 1.0:
		await get_tree().process_frame
	_dissolving = false


func set_opacity(value: float) -> void:
	_material.set_shader_parameter(&"opacity", value)


func _put(index: int, slot: String) -> void:
	_material.set_shader_parameter("picture_" + slot, _shell.picture(index))
	_material.set_shader_parameter("depth_" + slot, _shell.picture(index, "_depth"))


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	_lean(delta)
	_material.set_shader_parameter(&"size", size)
	_material.set_shader_parameter(&"look", _look)
	if _dissolving:
		_progress = minf(_progress + minf(delta, 0.05) / SECONDS, 1.0)
	elif _coming >= 0:
		# Hurry when something else is already wanted.
		_progress += minf(delta, 0.05) / SECONDS * (1.0 if _wanted == _coming else 3.0)
		if _progress >= 1.0:
			_shown = _coming
			_coming = -1
			_progress = 0.0
			_put(_shown, "a")
	elif _wanted != _shown and _shell.has_picture(_wanted):
		_coming = _wanted
		_progress = 0.0001
		_put(_coming, "b")
		_material.set_shader_parameter(&"origin", _wanted_origin)
	_material.set_shader_parameter(&"progress", ease(_progress, 1.6) if _progress > 0.0 else 0.0)


## Follows the pointer, and drifts a little by itself.
func _lean(delta: float) -> void:
	if _look_frame == Engine.get_process_frames():
		return
	_look_frame = Engine.get_process_frames()
	var pointer: Vector2 = (get_local_mouse_position() / size * 2.0 - Vector2.ONE).clampf(-1.0, 1.0)
	var now: float = Time.get_ticks_msec() * 0.001
	var drift: Vector2 = Vector2(sin(now * 0.31), cos(now * 0.23) * 0.6) * 0.45
	_look = _look.lerp(-pointer * Vector2(0.8, 0.5) + drift, 1.0 - exp(-delta * 2.6))
