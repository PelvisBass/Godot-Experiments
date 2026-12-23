class_name AnimeDemo
extends Node3D
## Two characters wait for the bus, through a summer day and a rainy night.
##
## Right mouse looks, WASD QE moves, Shift hurries. 1-7 views, N next time of day, C compares with an ordinary material,
## B who is there, V sends a car, M sound, H panel.

const FOLDERS: Array[String] = ["assets", "private"] # private: characters that may not be shared, never committed
const BLEND_SECONDS: float = 6.0

## Everything that differs between the times of day. Colours of the sky are as painted, not as lit.
const MOODS: Array[Dictionary] = [
	{ "name": "Summer noon", "preset": WeatherState.Preset.FAIR_CUMULUS, "sun": Vector2(-50.0, 32.0), "sun_color": Color(1.0, 0.97, 0.91), "sun_energy": 1.5,
		"top": Color(0.17, 0.42, 0.80), "horizon": Color(0.66, 0.82, 0.94), "shade": Color(0.72, 0.76, 0.86), "ambient": 1.0, "exposure": 1.0, "cloud_top": Color(0.42, 0.60, 0.95), "cloud_base": Color(0.46, 0.50, 0.56), "cloud_shadow": 0.35, "cloud_sun": 1.5, "fog": 0.0006, "lamps": 0.0 },
	{ "name": "Golden hour", "preset": WeatherState.Preset.FAIR_CUMULUS, "sun": Vector2(-14.0, 54.0), "sun_color": Color(1.0, 0.68, 0.38), "sun_energy": 2.2,
		"top": Color(0.25, 0.33, 0.62), "horizon": Color(1.0, 0.62, 0.38), "shade": Color(0.62, 0.50, 0.60), "ambient": 1.0, "exposure": 1.05, "cloud_top": Color(0.36, 0.30, 0.46), "cloud_base": Color(0.46, 0.27, 0.25), "cloud_shadow": 0.0, "cloud_sun": 2.0, "fog": 0.0011, "lamps": 0.45 },
	{ "name": "Rainy evening", "preset": WeatherState.Preset.RAIN, "sun": Vector2(-35.0, 40.0), "sun_color": Color(0.70, 0.80, 1.0), "sun_energy": 0.12,
		"top": Color(0.20, 0.27, 0.40), "horizon": Color(0.40, 0.48, 0.60), "shade": Color(0.40, 0.47, 0.58), "ambient": 1.0, "exposure": 1.25, "cloud_top": Color(0.30, 0.36, 0.46), "cloud_base": Color(0.17, 0.21, 0.28), "cloud_shadow": 0.0, "cloud_sun": 0.12, "fog": 0.0060, "lamps": 0.8 },
	{ "name": "Rainy night", "preset": WeatherState.Preset.RAIN, "sun": Vector2(-42.0, -28.0), "sun_color": Color(0.55, 0.68, 1.0), "sun_energy": 0.05,
		"top": Color(0.030, 0.045, 0.095), "horizon": Color(0.075, 0.095, 0.17), "shade": Color(0.085, 0.10, 0.17), "ambient": 1.0, "exposure": 1.35, "cloud_top": Color(0.015, 0.019, 0.038), "cloud_base": Color(0.016, 0.018, 0.032), "cloud_shadow": 0.0, "cloud_sun": 0.01, "fog": 0.0070, "lamps": 1.0 },
]
## from, at, field of view
const VIEWS: Array[Array] = [
	["The bus stop", Vector3(-1.9, 1.05, 6.6), Vector3(0.2, 1.75, -0.8), 44.0],
	["Portrait", Vector3(-0.75, 1.52, 1.95), Vector3(-0.42, 1.44, 0.4), 30.0],
	["The friend", Vector3(0.45, 1.45, 1.15), Vector3(0.72, 1.36, -0.45), 32.0],
	["Through the glass", Vector3(-2.75, 1.60, -1.25), Vector3(0.0, 1.42, 0.35), 44.0],
	["Driver's seat", Vector3(-18.0, 1.12, 3.65), Vector3(0.0, 1.7, 2.4), 46.0],
	["Under the wires", Vector3(-8.6, 0.55, 5.6), Vector3(1.6, 2.7, -3.0), 58.0],
	["From the meadow", Vector3(-5.6, 1.7, -6.4), Vector3(0.3, 1.25, 0.9), 38.0],
]

var characters: Array[AnimeCharacter] = []
var camera: Camera3D = null
var environment: Environment = null
var weather: WeatherSystem = null
var fx: WeatherFX = null
var stop: BusStop = null
var mood: int = 1

var _sky: ProceduralSkyMaterial = null
var _clouds: VolumetricClouds = null
var _sun: DirectionalLight3D = null
var _now: Dictionary = {}
var _blend: float = 1.0
var _from: Dictionary = {}
var _yaw: float = 0.0
var _pitch: float = 0.0
var _plain: bool = false
var _through: bool = true
var _cast: int = 0
var _until_car: float = 6.0
var _driving: bool = false
var _panel: PanelContainer = null
var _readout: Label = null


func _ready() -> void:
	# Temporal anti-aliasing smears falling rain, and multisampling would paint over the volumetric clouds.
	get_viewport().use_taa = false
	get_viewport().screen_space_aa = Viewport.SCREEN_SPACE_AA_SMAA
	RenderingServer.directional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_SOFT_HIGH)
	RenderingServer.positional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_SOFT_HIGH)
	_build_sky()
	camera = Camera3D.new()
	camera.near = 0.04
	camera.far = 40000.0
	add_child(camera)
	camera.make_current()
	weather = WeatherSystem.new()
	weather.initial_preset = MOODS[mood]["preset"]
	add_child(weather)
	_clouds = VolumetricClouds.new()
	_clouds.style = CloudStyleProfile.new()
	_clouds.atmosphere_sunlight = 1.0
	_clouds.auto_ambient = false
	_clouds.auto_haze_color = false
	add_child(_clouds)
	fx = WeatherFX.new()
	fx.puddle_amount = 0.85
	add_child(fx)
	stop = BusStop.new()
	add_child(stop)
	stop.build(fx, _sun)
	add_child(LensDrops.new())
	add_child(WeatherAudio.new())
	_load_characters()
	_build_panel()
	set_mood(mood, true)
	set_view(0)
	await stop.plant_trees()


func _exit_tree() -> void:
	# Settings of the whole engine, back to what the project says.
	for kind: String in ["directional_shadow", "positional_shadow"]:
		var quality: int = ProjectSettings.get_setting("rendering/lights_and_shadows/%s/soft_shadow_filter_quality" % kind)
		if kind == "directional_shadow":
			RenderingServer.directional_soft_shadow_filter_set_quality(quality as RenderingServer.ShadowQuality)
		else:
			RenderingServer.positional_soft_shadow_filter_set_quality(quality as RenderingServer.ShadowQuality)
	var meter: Node = get_tree().root.get_node_or_null(NodePath(AnimeLightMeter.NAME))
	if meter != null:
		meter.queue_free()


func _load_characters() -> void:
	var here: String = (get_script() as Script).resource_path.get_base_dir()
	var places: Array[Transform3D] = [
		Transform3D(Basis(Vector3.UP, -0.22), Vector3(-0.42, 0.0, 0.42)), Transform3D(Basis(Vector3.UP, 0.10), Vector3(0.74, 0.0, -0.42))]
	for group: String in FOLDERS:
		var folder: String = here.path_join(group)
		for name_: String in DirAccess.get_directories_at(folder):
			if characters.size() < places.size() and ResourceLoader.exists(folder.path_join(name_).path_join("setup.json").replace("setup.json", name_ + ".glb")):
				if FileAccess.file_exists(folder.path_join(name_).path_join("setup.json")):
					var made: AnimeCharacter = AnimeCharacter.open(folder.path_join(name_))
					add_child(made)
					made.transform = places[characters.size()]
					characters.append(made)


func _build_sky() -> void:
	_sky = ProceduralSkyMaterial.new()
	_sky.sky_curve = 0.13
	environment = Environment.new()
	environment.background_mode = Environment.BG_SKY
	environment.sky = Sky.new()
	environment.sky.sky_material = _sky
	environment.sky.process_mode = Sky.PROCESS_MODE_REALTIME
	environment.sky.radiance_size = Sky.RADIANCE_SIZE_256
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	environment.ambient_light_sky_contribution = 0.35 # the rest is the mood's `shade`, or shadows turn deep blue
	environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	environment.tonemap_white = 6.0
	environment.ssao_enabled = true
	environment.ssao_radius = 0.8
	environment.ssr_enabled = true
	environment.ssr_max_steps = 80
	environment.glow_enabled = true
	environment.glow_intensity = 0.5
	environment.glow_bloom = 0.03
	environment.glow_hdr_threshold = 1.1
	environment.fog_enabled = true
	environment.fog_sky_affect = 0.0
	environment.fog_aerial_perspective = 0.4
	environment.adjustment_enabled = true
	environment.adjustment_saturation = 1.08
	var world := WorldEnvironment.new()
	world.environment = environment
	add_child(world)
	_sun = DirectionalLight3D.new()
	_sun.shadow_enabled = true
	_sun.directional_shadow_max_distance = 60.0
	_sun.directional_shadow_blend_splits = true
	_sun.directional_shadow_split_1 = 0.08
	add_child(_sun)


# --- What the panel and the keys do ----------------------------------------------------------------------------------

func set_mood(index: int, at_once: bool = false) -> void:
	mood = index
	_from = _now.duplicate()
	_blend = 1.0 if at_once or _from.is_empty() else 0.0
	var sky: WeatherState = WeatherState.from_preset(MOODS[index]["preset"])
	if not _raining():
		sky.cloud_coverage = 0.22 # more blue than the preset
		sky.cloud_top_altitude = 4500.0
	weather.transition_to(sky, 0.05 if at_once else BLEND_SECONDS)
	var wet: bool = _raining()
	if at_once:
		fx.set_ground(1.0 if wet else 0.0, 1.0 if wet else 0.0, 0.0)
		_apply(MOODS[index])
	fx.time_scale = 1.0 if wet else 6.0 # let the ground dry while you watch
	stop.umbrella.visible = wet
	for character: AnimeCharacter in characters:
		if character.has_pose("umbrella"):
			character.set_pose("umbrella" if wet else "relaxed")


func next_mood() -> void:
	set_mood((mood + 1) % MOODS.size())


func set_view(index: int) -> void:
	_driving = index == 4
	if _driving:
		stop.send_car()
	camera.fov = VIEWS[index][3]
	look(VIEWS[index][1], VIEWS[index][2])


func look(from: Vector3, at: Vector3) -> void:
	camera.look_at_from_position(from, at)
	_yaw = camera.rotation.y
	_pitch = camera.rotation.x


func toggle_compare() -> void:
	_plain = not _plain
	for character: AnimeCharacter in characters:
		character.show_plain(_plain)


func toggle_through() -> void:
	_through = not _through
	for character: AnimeCharacter in characters:
		character.show_through_hair(0.6 if _through else 0.0)


## Both, the first alone, the second alone.
func next_cast() -> void:
	show_only((_cast + 1) % 3 - 1 if characters.size() > 1 else -1)


## The place in `characters`, or -1 for everybody.
func show_only(who: int) -> void:
	_cast = who + 1
	for i: int in characters.size():
		characters[i].visible = _cast == 0 or _cast == i + 1
	stop.umbrella.visible = _raining() and characters[0].visible


func send_car() -> void:
	stop.send_car()


func toggle_sound() -> void:
	AudioServer.set_bus_mute(0, not AudioServer.is_bus_mute(0))


func _raining() -> bool:
	return MOODS[mood]["preset"] == WeatherState.Preset.RAIN


# --- Every frame -----------------------------------------------------------------------------------------------------

func _process(delta: float) -> void:
	_move(delta)
	if _blend < 1.0:
		_blend = minf(_blend + delta / BLEND_SECONDS, 1.0)
		_apply(_mixed(_from, MOODS[mood], smoothstep(0.0, 1.0, _blend)))
	_until_car -= delta
	if _until_car < 0.0:
		_until_car = randf_range(16.0, 26.0)
		if not stop.car_is_out():
			stop.send_car()
	var wind_field: GlobalWindField = GlobalWindField.get_or_create(get_tree())
	for character: AnimeCharacter in characters:
		character.wind = wind_field.sample_wind(character.global_position + Vector3.UP)
		character.look_target.global_position = camera.global_position
	if stop.umbrella.visible and not characters.is_empty():
		var who: AnimeCharacter = characters[0]
		var sway: Vector3 = who.wind * 0.004
		stop.umbrella.global_position = who.hand_position()
		stop.umbrella.global_rotation = Vector3(-0.10 + sway.z, who.global_rotation.y, 0.13 - sway.x)
	if _panel.visible:
		_readout.text = "%s, %d fps, GPU %.1f ms%s" % [MOODS[mood]["name"], Engine.get_frames_per_second(),
				RenderingServer.viewport_get_measured_render_time_gpu(get_viewport().get_viewport_rid()), "\nOrdinary material" if _plain else ""]


func _mixed(a: Dictionary, b: Dictionary, t: float) -> Dictionary:
	var out: Dictionary = {}
	for key: String in b:
		if key not in ["name", "preset"]:
			out[key] = lerp(a[key], b[key], t)
	return out


func _apply(state: Dictionary) -> void:
	_now = {}
	for key: String in state:
		if key not in ["name", "preset"]:
			_now[key] = state[key]
	var turn: Vector2 = state["sun"]
	_sun.rotation_degrees = Vector3(turn.x, turn.y, 0.0)
	_sun.light_color = state["sun_color"]
	_sun.light_energy = state["sun_energy"]
	_sun.light_angular_distance = 0.0 # soft suns shadow with noise, which shows without temporal anti-aliasing
	_sun.light_specular = clampf(float(state["sun_energy"]), 0.0, 1.0)
	var horizon: Color = state["horizon"]
	_sky.sky_top_color = state["top"]
	_sky.sky_horizon_color = horizon
	_sky.ground_horizon_color = horizon
	_sky.ground_bottom_color = horizon * 0.5
	environment.ambient_light_color = state["shade"]
	environment.ambient_light_energy = state["ambient"]
	environment.tonemap_exposure = state["exposure"]
	environment.fog_light_color = horizon
	_clouds.ambient_top = state["cloud_top"]
	_clouds.ambient_bottom = state["cloud_base"]
	_clouds.haze_color = horizon
	_clouds.noon_sun_energy = state["cloud_sun"]
	# These shadows darken the finished picture, lamps included, so they are for sunshine only.
	_clouds.style.ground_shadow_strength = state["cloud_shadow"]
	environment.fog_density = state["fog"]
	fx.sky_light = horizon * 0.5
	stop.set_lamps(state["lamps"])
	stop.set_headlights(float(state["lamps"]) > 0.3)


func _move(delta: float) -> void:
	var wish := Vector3(
			float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A)),
			float(Input.is_physical_key_pressed(KEY_E)) - float(Input.is_physical_key_pressed(KEY_Q)),
			float(Input.is_physical_key_pressed(KEY_S)) - float(Input.is_physical_key_pressed(KEY_W)))
	if wish != Vector3.ZERO:
		_driving = false
	if _driving and stop.car_is_out():
		camera.global_position = stop.car.global_transform * Vector3(0.32, 1.22, -0.35)
		stop.car.get_child(0).visible = false # its own roof would be in the way
	else:
		stop.car.get_child(0).visible = true
		var speed: float = 5.0 if Input.is_physical_key_pressed(KEY_SHIFT) else 1.2
		camera.global_position += camera.global_basis * wish.limit_length() * speed * delta
		var at: Vector3 = camera.global_position
		camera.global_position.y = maxf(at.y, maxf(BusStop.height(at.x, at.z), -0.15) + 0.15)
	camera.rotation = Vector3(_pitch, _yaw, 0.0)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		var turn: Vector2 = (event as InputEventMouseMotion).relative * 0.00006 * camera.fov
		_yaw -= turn.x
		_pitch = clampf(_pitch - turn.y, -1.5, 1.5)
	elif event is InputEventKey and event.is_pressed() and not event.is_echo():
		var key: Key = (event as InputEventKey).keycode
		if key >= KEY_1 and key < KEY_1 + VIEWS.size():
			set_view(key - KEY_1)
		match key:
			KEY_N: next_mood()
			KEY_C: toggle_compare()
			KEY_B: next_cast()
			KEY_T: toggle_through()
			KEY_V: send_car()
			KEY_M: toggle_sound()
			KEY_H: _panel.visible = not _panel.visible


func _build_panel() -> void:
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	var layer := CanvasLayer.new()
	add_child(layer)
	_panel = PanelContainer.new()
	_panel.position = Vector2(16.0, 16.0)
	var back := StyleBoxFlat.new()
	back.bg_color = Color(0.05, 0.07, 0.1, 0.72)
	back.set_corner_radius_all(8)
	back.set_content_margin_all(12)
	_panel.add_theme_stylebox_override("panel", back)
	layer.add_child(_panel)
	var column := VBoxContainer.new()
	_panel.add_child(column)
	_readout = Label.new()
	column.add_child(_readout)
	var grid := GridContainer.new()
	grid.columns = 2
	column.add_child(grid)
	for i: int in MOODS.size():
		_button(grid, MOODS[i]["name"], set_mood.bind(i))
	for i: int in VIEWS.size():
		if i != 2 or characters.size() > 1:
			_button(grid, "%d  %s" % [i + 1, VIEWS[i][0]], set_view.bind(i))
	_button(grid, "C  Compare", toggle_compare)
	_button(grid, "T  Eyes through hair", toggle_through)
	_button(grid, "V  Car", send_car)
	if characters.size() > 1:
		_button(grid, "B  Who is there", next_cast)
	_button(grid, "M  Sound", toggle_sound)
	var help := Label.new()
	help.text = "Right mouse and WASD QE move, Shift faster,\nN next time of day, H hide"
	help.add_theme_font_size_override("font_size", 13)
	column.add_child(help)


func _button(parent: Control, text: String, action: Callable) -> void:
	var button := Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_NONE
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.pressed.connect(action)
	parent.add_child(button)
