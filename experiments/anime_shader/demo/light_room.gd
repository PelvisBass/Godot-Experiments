class_name LightRoom
extends Node3D
## A room with a warm end, a dark middle and a blue end. A character paces through it while the bounced light comes from
## one of Godot's systems at a time. Shows that the anime shader follows all of them.

const PACE: float = 0.55 # m/s
const REACH: float = 4.6 # how far from the middle the character walks

var walking: bool = true
var character: AnimeCharacter = null
var camera: Camera3D = null
var environment: Environment = null

var _room: Node3D = null
var _bounce: BounceLight = null
var _heading: float = 1.0
var _plain: bool = false
var _readout: Label = null


func _ready() -> void:
	environment = Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.02, 0.02, 0.03)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.6, 0.65, 0.8)
	environment.ambient_light_energy = 0.04
	environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	environment.sdfgi_min_cell_size = 0.1
	environment.sdfgi_use_occlusion = true
	var world := WorldEnvironment.new()
	world.environment = environment
	add_child(world)
	var here: String = (get_script() as Script).resource_path.get_base_dir()
	_room = (load(here.path_join("assets/light_room/light_room_set.tscn")) as PackedScene).instantiate() as Node3D
	add_child(_room)
	for x: float in [-4.0, 0.0, 4.0]:
		var probe := ReflectionProbe.new()
		probe.position = Vector3(x, 1.5, 0.0)
		probe.size = Vector3(4.6, 3.2, 5.2)
		probe.blend_distance = 0.6
		probe.interior = true
		probe.enable_shadows = true
		probe.cull_mask = 1 # not the character
		probe.ambient_mode = ReflectionProbe.AMBIENT_ENVIRONMENT
		add_child(probe)
	var voxels := VoxelGI.new()
	voxels.position = Vector3(0.0, 1.5, 0.0)
	voxels.size = Vector3(12.6, 3.6, 5.6)
	add_child(voxels)
	voxels.bake()
	character = AnimeCharacter.open(here.path_join("assets/shino"))
	add_child(character)
	for part: Node in character.find_children("*", "MeshInstance3D", true, false):
		(part as MeshInstance3D).gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC # or she would be baked into the room
		(part as MeshInstance3D).layers = 2
	character.position = Vector3(-REACH, 0.0, 0.2)
	camera = Camera3D.new()
	camera.fov = 45.0
	add_child(camera)
	camera.make_current()
	_bounce = BounceLight.new()
	add_child(_bounce)
	_build_panel()


func _exit_tree() -> void:
	var meter: Node = get_tree().root.get_node_or_null(NodePath(AnimeLightMeter.NAME))
	if meter != null:
		meter.queue_free()


func toggle_compare() -> void:
	_plain = not _plain
	character.show_plain(_plain)


func _process(delta: float) -> void:
	if walking:
		character.position.x += _heading * PACE * delta
		if absf(character.position.x) > REACH:
			_heading = -signf(character.position.x)
	character.rotation.y = lerp_angle(character.rotation.y, _heading * 0.5, 1.0 - exp(-delta * 3.0))
	var at := Vector3(character.position.x, 1.05, 0.0)
	camera.look_at_from_position(at + Vector3(0.0, 0.25, 2.35), at)
	_readout.text = "%s, %d fps%s" % [BounceLight.NAMES[_bounce.active], Engine.get_frames_per_second(), "\nOrdinary material" if _plain else ""]


func _unhandled_input(event: InputEvent) -> void:
	var key: InputEventKey = event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	if key.keycode >= KEY_1 and key.keycode < KEY_1 + BounceLight.NAMES.size():
		BounceLight.choose((key.keycode - KEY_1) as BounceLight.Quality)
	elif key.keycode == KEY_C:
		toggle_compare()
	elif key.keycode == KEY_P:
		walking = not walking


func _build_panel() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	var panel := PanelContainer.new()
	panel.position = Vector2(16.0, 16.0)
	var back := StyleBoxFlat.new()
	back.bg_color = Color(0.05, 0.07, 0.1, 0.72)
	back.set_corner_radius_all(8)
	back.set_content_margin_all(12.0)
	panel.add_theme_stylebox_override(&"panel", back)
	layer.add_child(panel)
	var rows := VBoxContainer.new()
	panel.add_child(rows)
	_readout = Label.new()
	rows.add_child(_readout)
	for quality: BounceLight.Quality in BounceLight.NAMES:
		_button(rows, "%d  %s" % [quality + 1, BounceLight.NAMES[quality]], BounceLight.choose.bind(quality))
	_button(rows, "C  Ordinary material", toggle_compare)
	_button(rows, "P  Stop or walk", func() -> void: walking = not walking)


func _button(parent: Control, text: String, action: Callable) -> void:
	var made := Button.new()
	made.text = text
	made.alignment = HORIZONTAL_ALIGNMENT_LEFT
	made.focus_mode = Control.FOCUS_NONE
	made.pressed.connect(action)
	parent.add_child(made)
