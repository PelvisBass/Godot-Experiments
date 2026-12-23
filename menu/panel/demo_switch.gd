class_name DemoSwitch
extends Button
## A row with a switch at its end. Use `button_pressed` and `toggled` like those of any toggle button.

const HEIGHT: float = 24.0
const TRACK: Vector2 = Vector2(30.0, 17.0)

var _key: String
var _caption: String
var _slide: MenuSpring = MenuSpring.new(0.0, 4.0, 0.8)


func _init(key: String, name_text: String, on: bool) -> void:
	DemoButton.make_plain(self)
	toggle_mode = true
	set_pressed_no_signal(on)
	_slide.jump(1.0 if on else 0.0)
	_key = key
	_caption = name_text
	var wide: float = MenuStyle.text_width(_caption, 12, 450) + 12.0 + TRACK.x
	if not _key.is_empty():
		wide += MenuStyle.key_width(_key) + 7.0
	custom_minimum_size = Vector2(ceilf(wide), HEIGHT)


func _process(delta: float) -> void:
	_slide.target = 1.0 if button_pressed else 0.0
	if absf(_slide.value - _slide.target) + absf(_slide.velocity) * 0.05 > 0.002:
		_slide.step(delta)
		queue_redraw()


func _draw() -> void:
	var middle: float = size.y * 0.5
	var on: float = clampf(_slide.value, 0.0, 1.0)
	var x: float = 0.0
	if not _key.is_empty():
		x = MenuStyle.draw_key(self, _key, Vector2(0.0, middle)) + 7.0
	MenuStyle.draw_text(self, _caption, Vector2(x, middle), 12, 450, MenuStyle.INK if is_hovered() else MenuStyle.INK_SOFT)
	var track: Rect2 = Rect2(Vector2(size.x - TRACK.x, middle - TRACK.y * 0.5), TRACK)
	draw_style_box(MenuStyle.box(snappedf(lerpf(0.12, 0.88, on), 0.02), 0.22, 9), track)
	var knob: Vector2 = Vector2(lerpf(track.position.x + 8.5, track.end.x - 8.5, _slide.value), middle)
	draw_circle(knob, 5.5, Color(0.86, 0.89, 0.94).lerp(Color(0.07, 0.08, 0.11), on), true, -1.0, true)
