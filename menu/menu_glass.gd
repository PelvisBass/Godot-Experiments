class_name MenuGlass
extends Control
## Draws all glass shapes of one layer in a single pass over whatever is already on screen, a running demo included.

const SHADER: Shader = preload("res://menu/shaders/liquid_glass.gdshader")
const MOST: int = 16 # as in the shader


## One shape. Its owner moves it; the layer reads it every frame.
class Pane:
	extends RefCounted
	var centre: Vector2 = Vector2.ZERO
	var half: Vector2 = Vector2(10.0, 10.0)
	var radius: float = 999.0
	var frost: float = 0.5
	var dark: float = 0.3
	var opacity: float = 1.0
	var bend: float = 20.0
	var rim: float = 16.0
	var zoom: float = 1.0
	var glow: float = 0.0

	func cover(rect: Rect2) -> void:
		centre = rect.get_center()
		half = rect.size * 0.5


var merge: float = 16.0
var _panes: Array[Pane] = []
var _surface: ColorRect
var _material: ShaderMaterial = ShaderMaterial.new()


func _init() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	process_priority = 100 # after everything that moves a pane
	var copy: BackBufferCopy = BackBufferCopy.new()
	copy.copy_mode = BackBufferCopy.COPY_MODE_VIEWPORT
	add_child(copy)
	_surface = ColorRect.new()
	_surface.set_anchors_preset(Control.PRESET_FULL_RECT)
	_surface.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_material.shader = SHADER
	_surface.material = _material
	add_child(_surface)


func add_pane() -> Pane:
	assert(_panes.size() < MOST)
	var pane: Pane = Pane.new()
	_panes.append(pane)
	return pane


func _process(_delta: float) -> void:
	var boxes: PackedVector4Array = PackedVector4Array()
	var looks: PackedVector4Array = PackedVector4Array()
	var optics: PackedVector4Array = PackedVector4Array()
	for pane: Pane in _panes:
		if pane.opacity <= 0.004:
			continue
		boxes.append(Vector4(pane.centre.x, pane.centre.y, maxf(pane.half.x, 1.0), maxf(pane.half.y, 1.0)))
		looks.append(Vector4(pane.radius, pane.frost, pane.dark, minf(pane.opacity, 1.0)))
		optics.append(Vector4(pane.bend, pane.rim, pane.zoom, pane.glow))
	var used: int = boxes.size()
	visible = used > 0
	if used == 0:
		return
	boxes.resize(MOST)
	looks.resize(MOST)
	optics.resize(MOST)
	_material.set_shader_parameter(&"count", used)
	_material.set_shader_parameter(&"boxes", boxes)
	_material.set_shader_parameter(&"looks", looks)
	_material.set_shader_parameter(&"optics", optics)
	_material.set_shader_parameter(&"size", size)
	_material.set_shader_parameter(&"pointer", get_local_mouse_position())
	_material.set_shader_parameter(&"merge", merge)
