class_name DemoShell
extends CanvasLayer
## Stays in the tree while scenes come and go: opens demos behind a cover, puts the glass panel over a running demo
## (Esc), and tidies up what a demo changed in the engine. The menu creates it, so a demo started on its own with F6
## never sees it.

const MENU_SCENE: String = "res://menu/demo_menu.tscn"
const NAME: StringName = &"DemoShell"
const HINT_SECONDS: float = 5.0
const VIEWPORT_SETTINGS: Array[StringName] = [
	&"use_taa", &"msaa_3d", &"screen_space_aa", &"scaling_3d_mode", &"scaling_3d_scale", &"debug_draw", &"use_debanding",
]
const ENGINE_SETTINGS: Array[StringName] = [
	&"time_scale", &"physics_ticks_per_second", &"max_physics_steps_per_frame", &"max_fps",
]

## The demo that is open, or that the menu points at.
var selected: int = 0
var busy: bool = false

var _in_demo: bool = false
var _panel_open: bool = false
var _pictures: Dictionary[String, Texture2D] = {}
var _loading: PackedStringArray = PackedStringArray()
var _before: Dictionary[StringName, Variant] = {}
var _mouse_before: Input.MouseMode = Input.MOUSE_MODE_VISIBLE

var _cover: MenuBackdrop
var _glass: MenuGlass
var _blocker: ColorRect # dims the demo and keeps the mouse from it while the panel is open
var _note_pane: MenuGlass.Pane
var _note: Label
var _note_show: MenuSpring = MenuSpring.new(0.0, 2.4, 0.62)
var _note_left: float = 0.0
var _slab: MenuGlass.Pane
var _slab_content: VBoxContainer
var _slab_title: Label
var _slab_keys: HBoxContainer
var _buttons: Array[MenuGlassButton] = []
var _open: MenuSpring = MenuSpring.new(0.0, 2.7, 0.68)


static func get_or_create(tree: SceneTree) -> DemoShell:
	var shell: DemoShell = tree.root.get_node_or_null(NodePath(NAME)) as DemoShell
	if shell == null:
		shell = DemoShell.new()
		shell.name = NAME
		tree.root.add_child.call_deferred(shell)
	return shell


func _init() -> void:
	layer = 100
	process_mode = Node.PROCESS_MODE_ALWAYS
	for index: int in DemoCatalog.count():
		for suffix: String in ["", "_depth", "_card"]:
			var path: String = DemoCatalog.picture_path(index, suffix)
			ResourceLoader.load_threaded_request(path)
			_loading.append(path)


func _ready() -> void:
	for setting: StringName in VIEWPORT_SETTINGS:
		_before[setting] = get_tree().root.get(setting)
	for setting: StringName in ENGINE_SETTINGS:
		_before[setting] = Engine.get(setting)
	_build()


# --- Pictures --------------------------------------------------------------------------------------------------

func has_picture(index: int) -> bool:
	return _pictures.has(DemoCatalog.picture_path(index)) and _pictures.has(DemoCatalog.picture_path(index, "_depth"))


## Waits for the picture if it is still loading.
func picture(index: int, suffix: String = "") -> Texture2D:
	var path: String = DemoCatalog.picture_path(index, suffix)
	if not _pictures.has(path):
		_pictures[path] = ResourceLoader.load_threaded_get(path) as Texture2D
		_loading.erase(path)
	return _pictures[path]


func _collect_pictures() -> void:
	for path: String in _loading.duplicate():
		if ResourceLoader.load_threaded_get_status(path) != ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			_pictures[path] = ResourceLoader.load_threaded_get(path) as Texture2D
			_loading.erase(path)


# --- Going places ----------------------------------------------------------------------------------------------

func open_demo(index: int) -> void:
	if busy:
		return
	busy = true
	selected = index
	_note.text = "Opening %s" % (DemoCatalog.DEMOS[index]["name"] as String).to_lower()
	_note_left = INF
	await _raise_cover(index)
	var path: String = DemoCatalog.scene_path(index)
	ResourceLoader.load_threaded_request(path)
	while ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		await get_tree().process_frame
	var scene: PackedScene = ResourceLoader.load_threaded_get(path) as PackedScene
	if scene == null:
		push_error("The menu could not load %s" % path)
		busy = false
		show_menu()
		return
	await _swap(scene)
	_in_demo = true
	_note_left = 0.0
	# Give the demo a moment behind the cover: shaders compile and water settles in the first frames.
	await get_tree().create_timer(0.7, true, false, true).timeout
	await _cover.uncover(_cover.size * Vector2(0.62, 0.45))
	_cover.visible = false
	_note.text = "Esc for the menu"
	_note_left = HINT_SECONDS
	busy = false


func show_menu() -> void:
	if busy:
		return
	busy = true
	_note_left = 0.0
	await _raise_cover(selected)
	await _swap(load(MENU_SCENE) as PackedScene)
	_in_demo = false
	for i: int in 3:
		await get_tree().process_frame
	_cover.visible = false
	busy = false


func _raise_cover(index: int) -> void:
	_cover.set_picture(index)
	_cover.set_opacity(0.0)
	_cover.visible = true
	_panel_open = false
	var fade: Tween = create_tween().set_ignore_time_scale()
	fade.tween_method(_cover.set_opacity, 0.0, 1.0, 0.32)
	await fade.finished


func _swap(scene: PackedScene) -> void:
	get_tree().paused = false
	get_tree().change_scene_to_packed(scene)
	_restore() # the old scene has left the tree, the new one has not arrived
	await get_tree().scene_changed
	get_tree().root.move_child(self, -1) # last in the tree hears the keys first
	for i: int in 4:
		await get_tree().process_frame


## Undoes what demos change outside their own scene.
func _restore() -> void:
	for setting: StringName in VIEWPORT_SETTINGS:
		get_tree().root.set(setting, _before[setting])
	for setting: StringName in ENGINE_SETTINGS:
		Engine.set(setting, _before[setting])
	AudioServer.set_bus_mute(0, false)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func toggle_fullscreen() -> void:
	var window: Window = get_window()
	window.mode = Window.MODE_WINDOWED if window.mode == Window.MODE_FULLSCREEN else Window.MODE_FULLSCREEN


# --- The panel over a demo -------------------------------------------------------------------------------------

func set_panel(open: bool) -> void:
	if open == _panel_open or busy or not _in_demo:
		return
	_panel_open = open
	_note_left = 0.0
	get_tree().paused = open
	if open:
		_mouse_before = Input.mouse_mode
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		var demo: Dictionary = DemoCatalog.DEMOS[selected]
		_slab_title.text = demo["name"]
		MenuStyle.fill_keys(_slab_keys, demo["keys"])
	else:
		Input.mouse_mode = _mouse_before


func _step_demo(by: int) -> void:
	open_demo(posmod(selected + by, DemoCatalog.count()))


func _input(event: InputEvent) -> void:
	var key: InputEventKey = event as InputEventKey
	if key != null and key.pressed and not key.echo and key.keycode == KEY_F11:
		toggle_fullscreen()
		get_viewport().set_input_as_handled()
	elif _in_demo and not busy and event.is_action_pressed(&"ui_cancel"):
		set_panel(not _panel_open)
		get_viewport().set_input_as_handled()
	elif _panel_open and key != null:
		if key.pressed and not key.echo and key.keycode in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE]:
			set_panel(false)
		get_viewport().set_input_as_handled()


func _build() -> void:
	_cover = MenuBackdrop.new(self)
	_cover.visible = false
	add_child(_cover)
	_blocker = ColorRect.new()
	_blocker.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_blocker)
	_glass = MenuGlass.new()
	add_child(_glass)

	_note_pane = _glass.add_pane()
	_note = MenuStyle.label("", 13, 550)
	add_child(_note)

	_slab = _glass.add_pane()
	_slab_content = VBoxContainer.new()
	_slab_content.alignment = BoxContainer.ALIGNMENT_CENTER
	_slab_content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_slab_content.add_theme_constant_override(&"separation", 12)
	add_child(_slab_content)
	_slab_title = MenuStyle.label("", 30, 720, MenuStyle.INK, -1)
	_slab_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_slab_content.add_child(_slab_title)
	_slab_keys = HBoxContainer.new()
	_slab_keys.alignment = BoxContainer.ALIGNMENT_CENTER
	_slab_keys.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_slab_keys.add_theme_constant_override(&"separation", 18)
	_slab_content.add_child(_slab_keys)

	for entry: Array in [
		["‹", 46.0, _step_demo.bind(-1)], ["All demos", 128.0, show_menu],
		["Resume", 128.0, set_panel.bind(false)], ["›", 46.0, _step_demo.bind(1)],
	]:
		var button: MenuGlassButton = MenuGlassButton.new(_glass, entry[0], Vector2(entry[1], 46.0), 20 if entry[1] < 50.0 else 14)
		button.dark = 0.4
		button.pressed.connect(entry[2])
		_buttons.append(button)
		add_child(button)


func _process(delta: float) -> void:
	_collect_pictures()
	delta = minf(delta / maxf(Engine.time_scale, 0.01), 0.1)
	var screen: Vector2 = _glass.size

	_note_left -= delta
	_note_show.target = 1.0 if _note_left > 0.0 else 0.0
	var shown: float = _note_show.step(delta)
	var note_size: Vector2 = _note.get_minimum_size()
	_note.size = note_size
	_note.position = Vector2((screen.x - note_size.x) * 0.5, screen.y - lerpf(-20.0, 24.0 + note_size.y, shown)).round()
	_note.modulate.a = clampf(shown, 0.0, 1.0)
	_note_pane.cover(Rect2(_note.position, note_size).grow_individual(18.0, 9.0, 18.0, 9.0))
	_note_pane.opacity = clampf(shown * 1.4, 0.0, 1.0)
	_note_pane.dark = 0.34

	_open.target = 1.0 if _panel_open else 0.0
	var open: float = _open.step(delta)
	var seen: float = clampf(open * 1.3, 0.0, 1.0) if open > 0.01 else 0.0
	_blocker.color = Color(0.01, 0.012, 0.02, 0.42 * clampf(open, 0.0, 1.0))
	_blocker.mouse_filter = Control.MOUSE_FILTER_STOP if _panel_open else Control.MOUSE_FILTER_IGNORE
	var slab_size: Vector2 = Vector2(maxf(_slab_content.get_combined_minimum_size().x + 76.0, 430.0), 132.0)
	var middle: Vector2 = Vector2(screen.x * 0.5, screen.y * 0.5 - 30.0 + (1.0 - open) * 46.0)
	_slab.centre = middle
	_slab.half = slab_size * 0.5 * lerpf(0.8, 1.0, open)
	_slab.radius = 38.0
	_slab.opacity = seen
	_slab.frost = 0.62
	_slab.dark = 0.52
	_slab.bend = 46.0
	_slab.rim = 28.0
	_slab_content.size = slab_size
	_slab_content.position = middle - slab_size * 0.5
	_slab_content.modulate.a = seen
	var wide: float = -10.0
	for button: MenuGlassButton in _buttons:
		wide += button.size.x + 10.0
	var x: float = middle.x - wide * 0.5
	for button: MenuGlassButton in _buttons:
		# They bud from the slab and come to rest just below it.
		button.position = Vector2(x, middle.y + slab_size.y * 0.5 + lerpf(-40.0, 14.0, open))
		button.opacity = seen
		x += button.size.x + 10.0
