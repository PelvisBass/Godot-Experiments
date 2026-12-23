class_name DemoChoice
extends Button
## A row with a pill that shows the chosen thing. Pressing it opens the list, which the panel draws.

signal item_selected(index: int)

const HEIGHT: float = 26.0

var items: PackedStringArray = PackedStringArray()
var selected: int = 0:
	set(value):
		selected = value
		queue_redraw()
var _key: String
var _caption: String


func _init(key: String, name_text: String, list: PackedStringArray, start: int) -> void:
	DemoButton.make_plain(self)
	_key = key
	_caption = name_text
	items = list
	selected = start
	custom_minimum_size = Vector2(200.0, HEIGHT)


## Shows a choice without telling anybody.
func select(index: int) -> void:
	selected = index


func choose(index: int) -> void:
	selected = index
	item_selected.emit(index)


## The pill, seen from this row.
func pill() -> Rect2:
	var from: float = roundf(size.x * 0.4)
	return Rect2(from, 1.0, size.x - from, size.y - 2.0)


func _draw() -> void:
	var middle: float = size.y * 0.5
	var x: float = 0.0
	if not _key.is_empty():
		x = MenuStyle.draw_key(self, _key, Vector2(0.0, middle)) + 7.0
	MenuStyle.draw_text(self, _caption, Vector2(x, middle), 12, 450, MenuStyle.INK_SOFT)
	var back: Rect2 = pill()
	draw_style_box(MenuStyle.box(0.16 if is_hovered() else 0.09, 0.0, 12), back)
	var shown: String = items[selected] if selected >= 0 and selected < items.size() else ""
	shown = MenuStyle.shorten(shown, back.size.x - 36.0, 12, 550)
	MenuStyle.draw_text(self, shown, Vector2(back.position.x + 11.0, middle), 12, 550)
	var tip: Vector2 = Vector2(back.end.x - 14.0, middle + 2.0)
	draw_polyline([tip + Vector2(-3.5, -3.5), tip, tip + Vector2(3.5, -3.5)], MenuStyle.INK_SOFT, 1.5, true)
