class_name DemoButton
extends Button
## A pill on the glass: its key, then its name. Lit while what it stands for is on.

const HEIGHT: float = 26.0
const EMPTY_STATES: Array[StringName] = [
	&"normal", &"hover", &"pressed", &"hover_pressed", &"disabled", &"focus",
	&"normal_mirrored", &"hover_mirrored", &"pressed_mirrored", &"hover_pressed_mirrored", &"disabled_mirrored",
]

var active: bool = false:
	set(value):
		if active != value:
			active = value
			queue_redraw()
## `text` belongs to Button, which would draw it a second time.
var caption: String = "":
	set(value):
		caption = value
		_measure()
var _key: String = ""


func _init(key: String, name_text: String) -> void:
	make_plain(self)
	_key = key
	caption = name_text


## Takes away everything Button draws itself, so that a script can draw the whole control.
static func make_plain(button: Button) -> void:
	var nothing: StyleBoxEmpty = StyleBoxEmpty.new()
	for state: StringName in EMPTY_STATES:
		button.add_theme_stylebox_override(state, nothing)
	button.focus_mode = Control.FOCUS_NONE
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND


## Lights one of a group. -1 lights none.
static func light(group: Array[DemoButton], which: int) -> void:
	for i: int in group.size():
		group[i].active = i == which


func _measure() -> void:
	var wide: float = MenuStyle.text_width(caption, 12, 550) + 22.0
	if not _key.is_empty():
		wide += MenuStyle.key_width(_key) - 3.0
	custom_minimum_size = Vector2(ceilf(wide), HEIGHT)
	queue_redraw()


func _draw() -> void:
	var fill: float = 0.07
	if get_draw_mode() == DRAW_PRESSED or get_draw_mode() == DRAW_HOVER_PRESSED:
		fill = 0.3
	elif active:
		fill = 0.3 if is_hovered() else 0.25
	elif is_hovered():
		fill = 0.15
	draw_style_box(MenuStyle.box(fill, 0.5 if active else 0.0, 13), Rect2(Vector2.ZERO, size))
	var middle: float = size.y * 0.5
	var ink: Color = MenuStyle.INK if active or is_hovered() else MenuStyle.INK_SOFT
	if _key.is_empty():
		var wide: float = MenuStyle.text_width(caption, 12, 550)
		MenuStyle.draw_text(self, caption, Vector2((size.x - wide) * 0.5, middle), 12, 550, ink)
		return
	var x: float = 5.0 + MenuStyle.draw_key(self, _key, Vector2(5.0, middle)) + 7.0
	MenuStyle.draw_text(self, caption, Vector2(x, middle), 12, 550, ink)
