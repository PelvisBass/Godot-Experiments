class_name MenuStyle
extends RefCounted
## Type and colours shared by the menu and the panel inside the demos.

const FONT: FontFile = preload("res://menu/fonts/AdwaitaSans-Regular.ttf")
const INK: Color = Color(0.97, 0.98, 1.0)
const INK_SOFT: Color = Color(0.9, 0.93, 0.98, 0.82)

static var _fonts: Dictionary[int, FontVariation] = {}


## The one font in any weight from 100 to 900.
static func font(weight: int, tight: int = 0) -> FontVariation:
	var key: int = weight * 10 - tight
	if not _fonts.has(key):
		var made: FontVariation = FontVariation.new()
		made.base_font = FONT
		made.variation_opentype = { TextServerManager.get_primary_interface().name_to_tag("wght"): weight }
		made.spacing_glyph = tight
		_fonts[key] = made
	return _fonts[key]


static func label(text: String, size: int, weight: int, color: Color = INK, tight: int = 0) -> Label:
	var made: Label = Label.new()
	made.text = text
	made.mouse_filter = Control.MOUSE_FILTER_IGNORE
	made.add_theme_font_override(&"font", font(weight, tight))
	made.add_theme_font_size_override(&"font_size", size)
	made.add_theme_color_override(&"font_color", color)
	return made


## Fills a container with pairs of key and meaning.
static func fill_keys(into: Container, keys: Array) -> void:
	for old: Node in into.get_children():
		into.remove_child(old)
		old.queue_free()
	for pair: Array in keys:
		var row: HBoxContainer = HBoxContainer.new()
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_theme_constant_override(&"separation", 7)
		var cap: PanelContainer = PanelContainer.new()
		cap.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var box: StyleBoxFlat = StyleBoxFlat.new()
		box.bg_color = Color(1.0, 1.0, 1.0, 0.11)
		box.border_color = Color(1.0, 1.0, 1.0, 0.2)
		box.set_border_width_all(1)
		box.set_corner_radius_all(6)
		box.content_margin_left = 7.0
		box.content_margin_right = 7.0
		box.content_margin_top = 2.0
		box.content_margin_bottom = 2.0
		cap.add_theme_stylebox_override(&"panel", box)
		cap.add_child(label(pair[0], 11, 600))
		row.add_child(cap)
		row.add_child(label(pair[1], 12, 450, INK_SOFT))
		into.add_child(row)
