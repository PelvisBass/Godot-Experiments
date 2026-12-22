class_name MenuGlassButton
extends Control
## A glass pill with a word on it. It swells under the pointer and gives when pressed.

signal pressed

var pane: MenuGlass.Pane
var opacity: float = 1.0
var glow: float = 0.0
var dark: float = 0.26
var _label: Label
var _swell: MenuSpring = MenuSpring.new(0.0, 3.6, 0.42)
var _hovered: bool = false
var _held: bool = false


func _init(glass: MenuGlass, text: String, button_size: Vector2, font_size: int = 14, weight: int = 600) -> void:
	size = button_size
	custom_minimum_size = button_size
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	pane = glass.add_pane()
	_label = MenuStyle.label(text, font_size, weight)
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_label.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_label)
	mouse_entered.connect(_on_hover.bind(true))
	mouse_exited.connect(_on_hover.bind(false))


func _gui_input(event: InputEvent) -> void:
	var click: InputEventMouseButton = event as InputEventMouseButton
	if click == null or click.button_index != MOUSE_BUTTON_LEFT:
		return
	accept_event()
	if click.pressed:
		_held = true
	elif _held:
		_held = false
		pressed.emit()


func _on_hover(over: bool) -> void:
	_hovered = over
	_held = _held and over


func _process(delta: float) -> void:
	_swell.target = -0.9 if _held else (1.0 if _hovered else 0.0)
	var swell: float = _swell.step(delta)
	pane.cover(Rect2(global_position, size).grow_individual(swell * 5.0, swell * 2.5, swell * 5.0, swell * 2.5))
	pane.opacity = opacity
	pane.glow = glow + maxf(swell, 0.0) * 0.6
	pane.frost = 0.42
	pane.dark = dark
	pane.bend = 24.0
	pane.rim = minf(size.y * 0.42, 17.0)
	modulate.a = opacity
	pivot_offset = size * 0.5
	mouse_filter = Control.MOUSE_FILTER_STOP if opacity > 0.5 else Control.MOUSE_FILTER_IGNORE
