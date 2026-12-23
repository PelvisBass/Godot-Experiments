class_name DemoSlab
extends Control
## One slab of glass with controls in a column. Made by DemoPanel.add_slab(), which also places it.

const PAD: Vector2 = Vector2(18.0, 15.0)

var corner: Control.LayoutPreset = Control.PRESET_TOP_LEFT
var pane: MenuGlass.Pane
## Turns this one slab off, the panel's H aside.
var wanted: bool = true
## Add anything to it that the functions below do not offer.
var column: VBoxContainer = VBoxContainer.new()
var _panel: DemoPanel
var _scroll: ScrollContainer = ScrollContainer.new()
var _speed: Label = null
var _stats: GridContainer = null
var _values: Dictionary[String, Label] = {}


func _init(panel: DemoPanel, title: String, at: Control.LayoutPreset, wide: float) -> void:
	_panel = panel
	corner = at
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_force_pass_scroll_events = false
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	_scroll.mouse_filter = Control.MOUSE_FILTER_PASS
	_scroll.position = PAD
	add_child(_scroll)
	column.custom_minimum_size.x = wide
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_theme_constant_override(&"separation", 6)
	_scroll.add_child(column)
	if not title.is_empty():
		var head: HBoxContainer = _row(8)
		head.add_child(MenuStyle.label(title, 18, 720))
		_speed = MenuStyle.label("", 12, 450, MenuStyle.INK_SOFT)
		_speed.size_flags_horizontal = Control.SIZE_EXPAND | Control.SIZE_SHRINK_END
		head.add_child(_speed)


# --- What to put on it -----------------------------------------------------------------------------------------

## A small heading over what follows.
func section(text: String) -> void:
	var gap: Control = Control.new()
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	gap.custom_minimum_size.y = 1.0
	column.add_child(gap)
	column.add_child(MenuStyle.label(text, 11, 650, MenuStyle.INK_SOFT))


## Rows of a name and a value, filled in later with stat().
func stats(names: PackedStringArray) -> void:
	_stats = GridContainer.new()
	_stats.columns = 2
	_stats.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stats.add_theme_constant_override(&"h_separation", 14)
	_stats.add_theme_constant_override(&"v_separation", 1)
	column.add_child(_stats)
	for stat_name: String in names:
		_stats.add_child(MenuStyle.label(stat_name, 12, 450, MenuStyle.INK_SOFT))
		var value: Label = MenuStyle.label("", 12, 550)
		value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_stats.add_child(value)
		_values[stat_name] = value


func stat(stat_name: String, value: String) -> void:
	_values[stat_name].text = value


## list: a key (or nothing), a name and what to call, for each button.
func buttons(columns: int, list: Array) -> Array[DemoButton]:
	var grid: GridContainer = GridContainer.new()
	grid.columns = columns
	grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	grid.add_theme_constant_override(&"h_separation", 5)
	grid.add_theme_constant_override(&"v_separation", 5)
	column.add_child(grid)
	var made: Array[DemoButton] = []
	for entry: Array in list:
		var button: DemoButton = DemoButton.new(entry[0], entry[1])
		button.pressed.connect(entry[2])
		grid.add_child(button)
		made.append(button)
	return made


## A button for each name, on the keys 1, 2, 3 and so on, or F1, F2, F3 with "F" in front. `chosen` gets `base` for the
## first, one more for the next.
func numbered(columns: int, names: PackedStringArray, chosen: Callable, front: String = "", base: int = 0) -> Array[DemoButton]:
	var list: Array = []
	for i: int in names.size():
		list.append(["%s%d" % [front, (i + 1) % 10 if front.is_empty() else i + 1], names[i], chosen.bind(base + i)])
	return buttons(columns, list)


## Two to a row fit when their names are short.
func switches(columns: int, list: Array) -> Array[DemoSwitch]:
	var grid: GridContainer = GridContainer.new()
	grid.columns = columns
	grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	grid.add_theme_constant_override(&"h_separation", 20)
	grid.add_theme_constant_override(&"v_separation", 1)
	column.add_child(grid)
	var made: Array[DemoSwitch] = []
	for entry: Array in list:
		var button: DemoSwitch = DemoSwitch.new(entry[0], entry[1], entry[2])
		button.toggled.connect(entry[3])
		grid.add_child(button)
		made.append(button)
	return made


## `slider` carries its range, start and format; `changed` is called with the new value.
func slider(name_text: String, made: DemoSlider, changed: Callable) -> DemoSlider:
	var row: HBoxContainer = _row(10)
	var title: Label = MenuStyle.label(name_text, 12, 450, MenuStyle.INK_SOFT)
	title.custom_minimum_size.x = 84.0
	row.add_child(title)
	row.add_child(made)
	made.readout.custom_minimum_size.x = 46.0
	made.readout.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(made.readout)
	made.value_changed.connect(changed)
	return made


func choice(key: String, name_text: String, items: PackedStringArray, start: int, chosen: Callable) -> DemoChoice:
	var made: DemoChoice = DemoChoice.new(key, name_text, items, start)
	made.item_selected.connect(chosen)
	made.pressed.connect(_panel.open_list.bind(made))
	column.add_child(made)
	return made


## Keys that have no button of their own. "H" for hiding the panel comes with it.
func keys(pairs: Array) -> void:
	var gap: Control = Control.new()
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	gap.custom_minimum_size.y = 1.0
	column.add_child(gap)
	var flow: HFlowContainer = HFlowContainer.new()
	flow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	flow.add_theme_constant_override(&"h_separation", 13)
	flow.add_theme_constant_override(&"v_separation", 5)
	column.add_child(flow)
	MenuStyle.fill_keys(flow, pairs + [["H", "Hide"]])


func _row(gap: int) -> HBoxContainer:
	var row: HBoxContainer = HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override(&"separation", gap)
	column.add_child(row)
	return row


# --- For the panel ---------------------------------------------------------------------------------------------

func show_speed(text: String) -> void:
	if _speed != null:
		_speed.text = text


## Size and place on the screen. `shown` slides it in from its side.
func place(screen: Vector2, margin: float, shown: float) -> void:
	var inside: Vector2 = column.get_combined_minimum_size()
	inside.y = minf(inside.y, screen.y - margin * 2.0 - PAD.y * 2.0)
	_scroll.size = inside
	size = inside + PAD * 2.0
	var right: bool = corner == Control.PRESET_TOP_RIGHT or corner == Control.PRESET_BOTTOM_RIGHT
	var low: bool = corner == Control.PRESET_BOTTOM_LEFT or corner == Control.PRESET_BOTTOM_RIGHT
	var away: float = (1.0 - shown) * 46.0
	position = Vector2(
		screen.x - size.x - margin + away if right else margin - away,
		screen.y - size.y - margin if low else margin,
	)
	visible = wanted and shown > 0.01
	var seen: float = clampf(shown * 1.3, 0.0, 1.0) if visible else 0.0
	modulate.a = seen
	pane.cover(get_rect())
	pane.opacity = seen
	pane.radius = 24.0
	pane.frost = 0.62
	pane.dark = 0.62
	pane.bend = 34.0
	pane.rim = 20.0
