class_name DemoPanel
extends CanvasLayer
## The controls of a demo, on the same glass as the menu. Only demos use it; nothing in a system/ folder may.
##
##     var panel := DemoPanel.new()
##     add_child(panel)
##     var slab := panel.add_slab("Coastal cove")
##     slab.stats(["Fastest water"])
##     slab.buttons(2, [["1", "Overview", go_to.bind(1)], ["2", "Waterfall", go_to.bind(2)]])
##     slab.keys([["Right drag", "Orbit"]])
##     panel.refresh.connect(func() -> void: slab.stat("Fastest water", "%.1f m/s" % speed))

## Sent a few times a second while the panel is on screen: the moment to write new values.
signal refresh

const MARGIN: float = 16.0
const REFRESH_SECONDS: float = 0.2
const SPEED_SECONDS: float = 0.5
const WIDTH: float = 292.0

## H turns it off and on.
var shown: bool = true

var _root: Control = Control.new()
var _glass: MenuGlass = MenuGlass.new()
var _slabs: Array[DemoSlab] = []
var _list: DemoList = DemoList.new()
var _show: MenuSpring = MenuSpring.new(1.0, 2.7, 0.85)
var _until_refresh: float = 0.0
var _note: Label = MenuStyle.label("", 13, 550)
var _note_pane: MenuGlass.Pane
var _frames: int = 0
var _counted_from: int = 0


func _init() -> void:
	name = &"DemoPanel"
	layer = 20
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)
	_root.add_child(_glass)
	_note_pane = _glass.add_pane()
	_note_pane.opacity = 0.0
	_root.add_child(_note)
	_root.add_child(_list)


func _ready() -> void:
	_counted_from = Time.get_ticks_usec()
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)


## The first slab also shows the frame rate beside its title.
func add_slab(title: String, corner: Control.LayoutPreset = Control.PRESET_TOP_LEFT, wide: float = WIDTH) -> DemoSlab:
	var slab: DemoSlab = DemoSlab.new(self, title, corner, wide)
	slab.pane = _glass.add_pane()
	slab.pane.opacity = 0.0
	_slabs.append(slab)
	_root.add_child(slab)
	_root.move_child(_list, -1)
	return slab


## A line at the top of the screen, for as long as there is something to say.
func note(text: String) -> void:
	_note.text = text


func open_list(choice: DemoChoice) -> void:
	_list.open(choice)


func toggle() -> void:
	shown = not shown
	_list.close()


func _unhandled_key_input(event: InputEvent) -> void:
	var key: InputEventKey = event as InputEventKey
	if key.pressed and not key.echo and key.keycode == KEY_H:
		toggle()
		get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	delta = minf(delta / maxf(Engine.time_scale, 0.01), 0.1) # slow motion is for the demo only
	_count_frames()
	_until_refresh -= delta
	if shown and _until_refresh <= 0.0:
		_until_refresh = REFRESH_SECONDS
		refresh.emit()
	_show.target = 1.0 if shown else 0.0
	var by: float = _show.step(delta)
	var screen: Vector2 = _root.size
	for slab: DemoSlab in _slabs:
		slab.mouse_filter = Control.MOUSE_FILTER_STOP if shown else Control.MOUSE_FILTER_IGNORE
		slab.place(screen, MARGIN, by)
	_place_note(screen)


func _place_note(screen: Vector2) -> void:
	_note.visible = not _note.text.is_empty()
	_note_pane.opacity = 1.0 if _note.visible else 0.0
	_note_pane.dark = 0.5
	_note.size = _note.get_minimum_size()
	_note.position = Vector2((screen.x - _note.size.x) * 0.5, 28.0).round()
	_note_pane.cover(_note.get_rect().grow_individual(18.0, 9.0, 18.0, 9.0))


func _count_frames() -> void:
	_frames += 1
	var now: int = Time.get_ticks_usec()
	var seconds: float = (now - _counted_from) / 1000000.0
	if seconds < SPEED_SECONDS or _slabs.is_empty():
		return
	if _frames >= 5: # fewer means that the demo is still loading
		_show_speed(_frames / seconds)
	_frames = 0
	_counted_from = now


func _show_speed(fps: float) -> void:
	var gpu: float = RenderingServer.viewport_get_measured_render_time_gpu(get_viewport().get_viewport_rid())
	_slabs[0].show_speed("%.0f fps, GPU %.1f ms" % [fps, gpu])
