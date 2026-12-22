class_name RetroSignPainter
extends Control
## Draws the face of a road sign. The demo renders it once into a texture.

enum Face { STOP, SPEED, CURVE, GUIDE, CHEVRON, WORK }

var face: Face = Face.STOP


func _draw() -> void:
	var s: Vector2 = size
	match face:
		Face.STOP:
			draw_rect(Rect2(Vector2.ZERO, s), Color.WHITE)
			draw_colored_polygon(_octagon(s, 0.955), Color(0.62, 0.02, 0.03))
			_text("STOP", s * 0.5, s.y * 0.36, Color.WHITE)
		Face.SPEED:
			_panel(s, Color.WHITE, Color.BLACK)
			_text("SPEED", Vector2(s.x * 0.5, s.y * 0.16), s.y * 0.15, Color.BLACK)
			_text("LIMIT", Vector2(s.x * 0.5, s.y * 0.32), s.y * 0.15, Color.BLACK)
			_text("55", Vector2(s.x * 0.5, s.y * 0.67), s.y * 0.46, Color.BLACK)
		Face.CURVE:
			_panel(s, Color(1.0, 0.62, 0.0), Color.BLACK)
			var points := PackedVector2Array()
			for i: int in 17:
				var t: float = float(i) / 16.0
				points.append(Vector2(lerpf(0.36, 0.60, smoothstep(0.35, 1.0, t)), lerpf(0.80, 0.34, t)) * s)
			draw_polyline(points, Color.BLACK, s.x * 0.095, true)
			var tip: Vector2 = Vector2(0.66, 0.17) * s
			draw_colored_polygon(PackedVector2Array([tip, Vector2(0.46, 0.33) * s, Vector2(0.75, 0.40) * s]), Color.BLACK)
		Face.GUIDE:
			_panel(s, Color(0.0, 0.22, 0.10), Color.WHITE)
			_text("Harbour Bridge", Vector2(s.x * 0.5, s.y * 0.30), s.y * 0.25, Color.WHITE)
			_text("Airport    2 km", Vector2(s.x * 0.5, s.y * 0.68), s.y * 0.25, Color.WHITE)
		Face.CHEVRON:
			draw_rect(Rect2(Vector2.ZERO, s), Color(1.0, 0.62, 0.0))
			var c := PackedVector2Array([Vector2(0.66, 0.08), Vector2(0.30, 0.08), Vector2(0.04, 0.5), Vector2(0.30, 0.92), Vector2(0.66, 0.92), Vector2(0.40, 0.5)])
			for i: int in c.size():
				c[i] = Vector2(c[i].x + 0.14, c[i].y) * s
			draw_colored_polygon(c, Color.BLACK)
		Face.WORK:
			_panel(s, Color(1.0, 0.20, 0.0), Color.BLACK)
			_text("ROAD", Vector2(s.x * 0.5, s.y * 0.36), s.y * 0.24, Color.BLACK)
			_text("WORK", Vector2(s.x * 0.5, s.y * 0.63), s.y * 0.24, Color.BLACK)


func _panel(s: Vector2, fill: Color, border: Color) -> void:
	draw_rect(Rect2(Vector2.ZERO, s), fill)
	var m: float = minf(s.x, s.y)
	draw_rect(Rect2(Vector2.ONE * m * 0.045, s - Vector2.ONE * m * 0.09), border, false, m * 0.022, true)


func _octagon(s: Vector2, scale_factor: float) -> PackedVector2Array:
	var points := PackedVector2Array()
	for i: int in 8:
		var angle: float = PI / 8.0 + float(i) * PI / 4.0
		points.append(s * 0.5 + Vector2(cos(angle), sin(angle)) * s * 0.5 / cos(PI / 8.0) * scale_factor)
	return points


func _text(text: String, center: Vector2, height: float, color: Color) -> void:
	var font := FontVariation.new()
	font.base_font = ThemeDB.fallback_font
	font.variation_embolden = 0.9
	var font_size: int = int(height * 1.25)
	var extent: Vector2 = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	var squeeze: float = minf(1.0, size.x * 0.86 / extent.x)
	draw_set_transform(center, 0.0, Vector2(squeeze, 1.0))
	draw_string(font, Vector2(-extent.x * 0.5, height * 0.45), text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)
	draw_set_transform(Vector2.ZERO)
