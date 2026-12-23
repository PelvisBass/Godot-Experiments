class_name DemoList
extends Control
## The open list of a DemoChoice, on a piece of glass of its own. Covers the screen, so a click anywhere else closes it.

const ROW: float = 25.0
const PAD: float = 7.0

var _glass: MenuGlass = MenuGlass.new()
var _pane: MenuGlass.Pane = _glass.add_pane()
var _rows: Control = Control.new()
var _choice: DemoChoice = null
var _hovered: int = -1
var _open: MenuSpring = MenuSpring.new(0.0, 3.4, 0.78)


func _init() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	visible = false
	mouse_force_pass_scroll_events = false
	add_child(_glass)
	_rows.set_anchors_preset(Control.PRESET_FULL_RECT)
	_rows.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rows.draw.connect(_draw_rows)
	add_child(_rows)


func open(choice: DemoChoice) -> void:
	_choice = choice
	_hovered = choice.selected
	_open.jump(0.0)
	_open.target = 1.0
	visible = true


func close() -> void:
	_choice = null
	visible = false


func _notification(what: int) -> void:
	if what == NOTIFICATION_PAUSED:
		close()


## Below the pill, or as far up as it must go to stay on the screen.
func _area() -> Rect2:
	var pill: Rect2 = _choice.pill()
	pill.position += _choice.global_position
	var wide: float = pill.size.x
	for item: String in _choice.items:
		wide = maxf(wide, MenuStyle.text_width(item, 12, 550) + 46.0)
	var tall: float = ROW * _choice.items.size() + PAD * 2.0
	var left: float = minf(pill.position.x, size.x - wide - 12.0)
	return Rect2(left, maxf(minf(pill.end.y + 6.0, size.y - tall - 12.0), 12.0), wide, tall)


func _gui_input(event: InputEvent) -> void:
	accept_event()
	if _choice == null:
		return
	var mouse: InputEventMouse = event as InputEventMouse
	if mouse == null:
		return
	var area: Rect2 = _area()
	var row: int = floori((mouse.position.y - area.position.y - PAD) / ROW)
	var inside: bool = area.has_point(mouse.position)
	_hovered = row if inside and row >= 0 and row < _choice.items.size() else -1
	var click: InputEventMouseButton = event as InputEventMouseButton
	if click == null or not click.pressed or click.button_index > MOUSE_BUTTON_MIDDLE:
		return
	if inside and _hovered < 0:
		return
	var choice: DemoChoice = _choice
	var picked: int = _hovered
	close()
	if inside:
		choice.choose(picked)


func _process(delta: float) -> void:
	if _choice == null:
		return
	var area: Rect2 = _area()
	var open_by: float = _open.step(delta / maxf(Engine.time_scale, 0.01))
	area.size.y *= lerpf(0.86, 1.0, open_by)
	_pane.cover(area)
	_pane.radius = 19.0
	_pane.opacity = clampf(open_by * 1.6, 0.0, 1.0)
	_pane.frost = 0.62
	_pane.dark = 0.62
	_pane.bend = 24.0
	_pane.rim = 14.0
	_rows.modulate.a = clampf(open_by * 1.6 - 0.3, 0.0, 1.0)
	_rows.queue_redraw()


func _draw_rows() -> void:
	if _choice == null:
		return
	var area: Rect2 = _area()
	for i: int in _choice.items.size():
		var row: Rect2 = Rect2(area.position + Vector2(PAD, PAD + ROW * i), Vector2(area.size.x - PAD * 2.0, ROW))
		var chosen: bool = i == _choice.selected
		if i == _hovered:
			_rows.draw_style_box(MenuStyle.box(0.17, 0.0, 12), row)
		var middle: float = row.get_center().y
		MenuStyle.draw_text(_rows, _choice.items[i], Vector2(row.position.x + 11.0, middle), 12, 650 if chosen else 500,
			MenuStyle.INK if chosen or i == _hovered else MenuStyle.INK_SOFT)
		if chosen:
			var tick: Vector2 = Vector2(row.end.x - 15.0, middle + 3.0)
			_rows.draw_polyline([tick + Vector2(-4.0, -3.5), tick, tick + Vector2(6.0, -7.0)], MenuStyle.INK, 1.6, true)
