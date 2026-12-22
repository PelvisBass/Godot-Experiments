class_name DemoMenu
extends Control
## The start screen: one demo fills the screen, the others wait in a row below, and a drop of glass marks the choice.

const CARD: Vector2 = Vector2(124.0, 70.0)
const GROWN: float = 1.24
const GAP: float = 16.0
const CARD_SHADER: Shader = preload("res://menu/shaders/card.gdshader")


class Card:
	extends RefCounted
	var picture: TextureRect
	var caption: Label
	var paint: ShaderMaterial
	var scale: MenuSpring = MenuSpring.new(1.0, 2.8, 0.72)
	var hovered: bool = false
	var middle: float = 0.0


var _shell: DemoShell
var _backdrop: MenuBackdrop
var _glass: MenuGlass
var _cards: Array[Card] = []
var _lens: MenuGlass.Pane
var _drop: MenuGlass.Pane
var _lens_x: MenuSpring = MenuSpring.new(0.0, 2.3, 0.6)
var _drop_x: MenuSpring = MenuSpring.new(0.0, 1.5, 0.8)
var _scroll: MenuSpring = MenuSpring.new(0.0, 1.7, 1.0)
var _arrive: MenuSpring = MenuSpring.new(0.0, 1.5, 0.85)
var _words: VBoxContainer
var _kind: Label
var _title: Label
var _text: Label
var _keys: HBoxContainer
var _open_button: MenuGlassButton
var _full_button: MenuGlassButton
var _quit_button: MenuGlassButton
var _name: Label
var _words_change: float = 1.0
var _words_wanted: int = -1
var _started: bool = false
var _first: int = 0 # chosen when the menu opened


func _ready() -> void:
	_shell = DemoShell.get_or_create(get_tree())
	if not _shell.is_node_ready():
		await _shell.ready
	_build()
	_backdrop.set_picture(_shell.selected)
	_write_words(_shell.selected)
	_words_wanted = _shell.selected
	_first = _shell.selected
	_started = true
	_place(0.0, true)
	_arrive.target = 1.0


func _build() -> void:
	_backdrop = MenuBackdrop.new(_shell)
	add_child(_backdrop)

	for index: int in DemoCatalog.count():
		var card: Card = Card.new()
		card.paint = ShaderMaterial.new()
		card.paint.shader = CARD_SHADER
		card.picture = TextureRect.new()
		card.picture.texture = _shell.picture(index, "_card")
		card.picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		card.picture.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		card.picture.material = card.paint
		card.picture.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		card.picture.gui_input.connect(_on_card_input.bind(index))
		card.picture.mouse_entered.connect(_on_card_hover.bind(index, true))
		card.picture.mouse_exited.connect(_on_card_hover.bind(index, false))
		add_child(card.picture)
		card.caption = MenuStyle.label(DemoCatalog.DEMOS[index]["name"], 11, 550)
		card.caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		add_child(card.caption)
		_cards.append(card)

	_glass = MenuGlass.new()
	add_child(_glass)
	_lens = _glass.add_pane()
	_drop = _glass.add_pane()
	for pane: MenuGlass.Pane in [_lens, _drop]:
		pane.frost = 0.0
		pane.dark = 0.0
		pane.bend = 34.0
		pane.rim = 19.0
		pane.zoom = 1.06

	_name = MenuStyle.label("Experiments", 17, 700)
	add_child(_name)

	_words = VBoxContainer.new()
	_words.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_words.add_theme_constant_override(&"separation", 0)
	add_child(_words)
	_kind = MenuStyle.label("", 14, 550, MenuStyle.INK_SOFT)
	_words.add_child(_kind)
	_title = MenuStyle.label("", 54, 760, MenuStyle.INK, -2)
	_words.add_child(_title)
	_text = MenuStyle.label("", 15, 420, Color(MenuStyle.INK, 0.86))
	_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_text.custom_minimum_size = Vector2(450.0, 0.0)
	_text.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_text.add_theme_constant_override(&"line_spacing", 4)
	_words.add_child(_text)
	var space: Control = Control.new()
	space.custom_minimum_size.y = 18.0
	space.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_words.add_child(space)
	_keys = HBoxContainer.new()
	_keys.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_keys.add_theme_constant_override(&"separation", 16)
	_words.add_child(_keys)

	_open_button = MenuGlassButton.new(_glass, "Open demo", Vector2(152.0, 48.0), 15, 650)
	_open_button.glow = 0.75
	_open_button.pressed.connect(_open)
	add_child(_open_button)
	_full_button = MenuGlassButton.new(_glass, "Full screen", Vector2(112.0, 36.0), 12, 600)
	_full_button.pressed.connect(_shell.toggle_fullscreen)
	add_child(_full_button)
	_quit_button = MenuGlassButton.new(_glass, "Quit", Vector2(66.0, 36.0), 12, 600)
	_quit_button.pressed.connect(_quit)
	add_child(_quit_button)


# --- Choosing --------------------------------------------------------------------------------------------------

func select(index: int) -> void:
	index = clampi(index, 0, _cards.size() - 1)
	if index == _shell.selected or _shell.busy:
		return
	_shell.selected = index
	_words_wanted = index
	_place(0.0, false) # so that the ring starts where the card is
	_backdrop.change_to(index, _cards[index].picture.get_rect().get_center())


func _quit() -> void:
	get_tree().quit()


func _open() -> void:
	_shell.open_demo(_shell.selected)


func _on_card_hover(index: int, over: bool) -> void:
	_cards[index].hovered = over


func _on_card_input(event: InputEvent, index: int) -> void:
	var click: InputEventMouseButton = event as InputEventMouseButton
	if click == null or not click.pressed or click.button_index != MOUSE_BUTTON_LEFT:
		return
	accept_event()
	if index == _shell.selected:
		_open()
	else:
		select(index)


func _unhandled_input(event: InputEvent) -> void:
	if not _started or _shell.busy:
		return
	var wheel: InputEventMouseButton = event as InputEventMouseButton
	if event.is_action_pressed(&"ui_right", true):
		select(_shell.selected + 1)
	elif event.is_action_pressed(&"ui_left", true):
		select(_shell.selected - 1)
	elif event.is_action_pressed(&"ui_home"):
		select(0)
	elif event.is_action_pressed(&"ui_end"):
		select(_cards.size() - 1)
	elif event.is_action_pressed(&"ui_accept"):
		_open()
	elif wheel != null and wheel.pressed and wheel.button_index in [MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_RIGHT]:
		select(_shell.selected + 1)
	elif wheel != null and wheel.pressed and wheel.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_LEFT]:
		select(_shell.selected - 1)
	else:
		return
	get_viewport().set_input_as_handled()


func _write_words(index: int) -> void:
	var demo: Dictionary = DemoCatalog.DEMOS[index]
	_kind.text = demo["kind"]
	_title.text = demo["name"]
	_text.text = demo["text"]
	MenuStyle.fill_keys(_keys, demo["keys"])


# --- Moving ----------------------------------------------------------------------------------------------------

func _process(delta: float) -> void:
	if _started:
		_place(minf(delta, 0.1), false)


func _place(delta: float, at_once: bool) -> void:
	var arrive: float = _arrive.step(delta)
	var here: float = clampf(arrive, 0.0, 1.0)
	var margin: float = clampf(size.x * 0.045, 40.0, 110.0)
	_place_cards(delta, at_once, margin, arrive)

	# Words leave quickly and come back slowly.
	if _words_wanted >= 0:
		_words_change = maxf(_words_change - delta / 0.11, 0.0)
		if _words_change == 0.0 or at_once:
			_write_words(_words_wanted)
			_words_wanted = -1
	else:
		_words_change = minf(_words_change + delta / 0.42, 1.0)
	var settled: float = 1.0 - pow(1.0 - _words_change, 3.0)
	var button_y: float = size.y - 224.0 + (1.0 - arrive) * 24.0
	_words.reset_size()
	_words.position = Vector2(margin, button_y - 24.0 - _words.size.y + (1.0 - settled) * 12.0)
	_words.modulate.a = settled * here
	_open_button.position = Vector2(margin, button_y)
	_open_button.opacity = here
	_name.position = Vector2(margin, 30.0)
	_name.modulate.a = here
	_quit_button.position = Vector2(size.x - margin - _quit_button.size.x, 24.0)
	_full_button.position = Vector2(_quit_button.position.x - 10.0 - _full_button.size.x, 24.0)
	_quit_button.opacity = here
	_full_button.opacity = here


func _place_cards(delta: float, at_once: bool, margin: float, arrive: float) -> void:
	var chosen: int = _shell.selected
	# Resting places first, so that the scroll and the lens aim at where things will be.
	var total: float = CARD.x * (_cards.size() - 1 + GROWN) + GAP * (_cards.size() - 1)
	var goal: float = chosen * (CARD.x + GAP) + CARD.x * GROWN * 0.5
	var room: float = size.x - margin * 2.0
	_scroll.target = margin if total <= room \
			else clampf(size.x * 0.5 - goal, size.x - margin - total, margin)
	_lens_x.target = goal
	_drop_x.target = goal
	if at_once:
		_scroll.jump(_scroll.target)
		_lens_x.jump(goal)
		_drop_x.jump(goal)
	var scroll: float = _scroll.step(delta)
	var lens_x: float = _lens_x.step(delta)
	var drop_x: float = _drop_x.step(delta)
	var middle_y: float = size.y - 92.0

	var x: float = scroll
	for index: int in _cards.size():
		var card: Card = _cards[index]
		card.scale.target = GROWN if index == chosen else (1.05 if card.hovered else 1.0)
		if at_once:
			card.scale.jump(card.scale.target)
		var card_size: Vector2 = CARD * card.scale.step(delta)
		# One after the other when the menu opens.
		var wait: float = absf(index - _first) * 0.09
		var late: float = clampf(arrive * (1.6 + wait) - wait, 0.0, 1.0)
		card.picture.size = card_size
		card.picture.position = Vector2(x, middle_y - card_size.y * 0.5 + (1.0 - late) * 90.0)
		card.paint.set_shader_parameter(&"size", card_size)
		card.paint.set_shader_parameter(&"brightness", lerpf(0.72, 1.0, clampf((card.scale.value - 1.0) / 0.12, 0.0, 1.0)))
		var chosen_share: float = clampf((card.scale.value - 1.0) / (GROWN - 1.0), 0.0, 1.0)
		card.caption.modulate.a = lerpf(0.66, 1.0, chosen_share) * late
		card.caption.size = Vector2(card_size.x, 16.0)
		card.caption.position = Vector2(x, middle_y + CARD.y * GROWN * 0.5 + 15.0 + (1.0 - late) * 90.0)
		x += card_size.x + GAP

	# The lens stretches with its speed, and a drop trails behind and is swallowed again.
	var hurry: float = absf(_lens_x.velocity)
	var rest: Vector2 = CARD * GROWN * 0.5 + Vector2(8.0, 8.0)
	var rise: float = (1.0 - clampf(arrive * 1.6, 0.0, 1.0)) * 90.0
	_lens.centre = Vector2(scroll + lens_x, middle_y + rise)
	_lens.half = rest + Vector2(minf(hurry * 0.022, 34.0), -minf(hurry * 0.012, 14.0))
	_lens.radius = 23.0
	_lens.opacity = clampf(arrive * 1.5, 0.0, 1.0)
	_drop.centre = Vector2(scroll + drop_x, middle_y + rise)
	_drop.half = Vector2.ONE * minf(20.0 + hurry * 0.01, 27.0)
	_drop.radius = 99.0
	_drop.opacity = _lens.opacity
