class_name DemoSlider
extends HSlider
## A thin slider that writes its value beside itself.

const KNOB: float = 13.0

## The value as text, kept up to date. The slab puts it at the end of the row.
var readout: Label = MenuStyle.label("", 12, 550)
## Writes the value where a format will not do, as "10:30" for a time.
var wording: Callable = Callable():
	set(value):
		wording = value
		_write()
var _format: String
var _factor: float


## The value is multiplied by the factor before it is written.
func _init(low: float, high: float, by: float, start: float, format: String = "%.2f", factor: float = 1.0) -> void:
	var nothing: StyleBoxEmpty = StyleBoxEmpty.new()
	for part: StringName in [&"slider", &"grabber_area", &"grabber_area_highlight", &"focus"]:
		add_theme_stylebox_override(part, nothing)
	# An invisible knob of the right size: HSlider works out what the mouse points at from it.
	var space: ImageTexture = ImageTexture.create_from_image(Image.create_empty(int(KNOB), int(KNOB), false, Image.FORMAT_RGBA8))
	for part: StringName in [&"grabber", &"grabber_highlight", &"grabber_disabled"]:
		add_theme_icon_override(part, space)
	focus_mode = Control.FOCUS_NONE
	scrollable = false # the wheel belongs to the panel or to the camera
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	custom_minimum_size = Vector2(80.0, 22.0)
	_format = format
	_factor = factor
	min_value = low
	max_value = high
	step = by
	set_value_no_signal(start)
	value_changed.connect(_write.unbind(1))
	mouse_entered.connect(queue_redraw)
	mouse_exited.connect(queue_redraw)
	_write()


## Moves the knob without telling anybody.
func show_value(to: float) -> void:
	set_value_no_signal(to)
	_write()


func _write() -> void:
	readout.text = wording.call(value) if wording.is_valid() else _format % (value * _factor)
	queue_redraw()


func _draw() -> void:
	var middle: float = size.y * 0.5
	var knob: float = KNOB * 0.5 + (size.x - KNOB) * get_as_ratio()
	draw_style_box(MenuStyle.box(0.14, 0.0, 2), Rect2(0.0, middle - 2.0, size.x, 4.0))
	draw_style_box(MenuStyle.box(0.7, 0.0, 2), Rect2(0.0, middle - 2.0, knob, 4.0))
	var over: bool = Rect2(Vector2.ZERO, size).has_point(get_local_mouse_position())
	draw_circle(Vector2(knob, middle), KNOB * (0.56 if over else 0.5), MenuStyle.INK, true, -1.0, true)
