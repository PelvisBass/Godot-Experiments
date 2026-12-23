class_name MenuStyle
extends RefCounted
## Type and colours shared by the menu and the panel inside the demos.

const FONT: FontFile = preload("res://menu/fonts/AdwaitaSans-Regular.ttf")
const INK: Color = Color(0.97, 0.98, 1.0)
const INK_SOFT: Color = Color(0.9, 0.93, 0.98, 0.82)

static var _fonts: Dictionary[int, FontVariation] = {}
static var _boxes: Dictionary[Vector4, StyleBoxFlat] = {}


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


## White laid over glass, with an edge a little brighter than the middle. Strengths from 0 to 1.
static func box(fill: float, edge: float, radius: int, side: float = 0.0) -> StyleBoxFlat:
	var key: Vector4 = Vector4(fill, edge, radius, side)
	if not _boxes.has(key):
		var made: StyleBoxFlat = StyleBoxFlat.new()
		made.bg_color = Color(1.0, 1.0, 1.0, fill)
		made.border_color = Color(1.0, 1.0, 1.0, edge)
		made.set_border_width_all(1 if edge > 0.0 else 0)
		made.set_corner_radius_all(radius)
		made.content_margin_left = side
		made.content_margin_right = side
		made.content_margin_top = 2.0
		made.content_margin_bottom = 2.0
		_boxes[key] = made
	return _boxes[key]


## "PARTLY_CLOUDY" or "partly cloudy" as "Partly cloudy".
static func sentence(text: String) -> String:
	var plain: String = text.capitalize().to_lower()
	return plain.left(1).to_upper() + plain.substr(1)


## The names of an enum, ready to read.
static func names_of(values: Dictionary) -> PackedStringArray:
	var made: PackedStringArray = PackedStringArray()
	for value: String in values:
		made.append(sentence(value))
	return made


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
		cap.add_theme_stylebox_override(&"panel", box(0.11, 0.2, 6, 7.0))
		cap.add_child(label(pair[0], 11, 600))
		row.add_child(cap)
		row.add_child(label(pair[1], 12, 450, INK_SOFT))
		into.add_child(row)


## The same key cap for controls that draw themselves. Returns its width.
static func draw_key(on: Control, key: String, at: Vector2) -> float:
	var wide: float = key_width(key)
	on.draw_style_box(box(0.11, 0.2, 6, 7.0), Rect2(at.x, at.y - 9.0, wide, 18.0))
	draw_text(on, key, Vector2(at.x + 6.0, at.y), 11, 600)
	return wide


static func key_width(key: String) -> float:
	return text_width(key, 11, 600) + 12.0


static func text_width(text: String, size: int, weight: int) -> float:
	return font(weight).get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size).x


## The text, cut off with three dots where it would be wider than this.
static func shorten(text: String, wide: float, size: int, weight: int) -> String:
	if text_width(text, size, weight) <= wide:
		return text
	while not text.is_empty() and text_width(text + "…", size, weight) > wide:
		text = text.left(-1)
	return text.strip_edges() + "…"


## One line of text whose middle is at this height.
static func draw_text(on: Control, text: String, at: Vector2, size: int, weight: int, color: Color = INK) -> void:
	var face: FontVariation = font(weight)
	var base: float = at.y + (face.get_ascent(size) - face.get_descent(size)) * 0.5
	on.draw_string(face, Vector2(at.x, roundf(base)), text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size, color)
