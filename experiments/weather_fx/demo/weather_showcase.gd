class_name WeatherShowcase
extends Node3D
## The weather showcase: a village square under every kind of weather.
##
## Right mouse looks, WASD walks, Shift hurries, F toggles flying. 1-9 and 0 weather, N time of day,
## L lightning, B rolls a ball, T fast ground, G quality, F1-F6 views, M sound, H panel.
## (The editor keeps F8 and F9 of a running game for itself, so the weather is not on those keys.)
## From the command line, after `--`: shots=<folder> plan=<name> runs a capture plan and quits.

const VIEWS: Array[Array] = [
	[Vector3(1.6, 1.75, 11.5), Vector3(-1.4, 1.9, -8.0)],
	[Vector3(-6.4, 1.8, -6.2), Vector3(3.2, 1.3, -1.0)],
	[Vector3(2.4, 0.75, 1.6), Vector3(-1.6, 0.5, -7.0)],
	[Vector3(11.3, 1.75, -3.0), Vector3(-3.5, 1.4, -5.6)],
	[Vector3(-8.5, 9.5, 21.0), Vector3(1.0, 1.0, -9.0)],
	[Vector3(-0.8, 1.7, -9.6), Vector3(1.2, 2.4, -16.5)],
]
const TIMES: PackedStringArray = ["Day", "Dusk", "Night"]
const NIGHT: Array[float] = [0.0, 0.62, 1.0] # how far the night has come at each of them
const SUNLIGHT: Color = Color(1.0, 0.93, 0.82)
const MOONLIGHT: Color = Color(0.55, 0.65, 0.95)
const WEATHER_BLEND: float = 14.0

var fx: WeatherFX
var weather: WeatherSystem
var storm: LightningStorm
var audio: WeatherAudio
var lighting: WeatherLighting
var distant: DistantWeather
var hamlet: Hamlet
var clouds: VolumetricClouds
var camera: Camera3D
var sun: DirectionalLight3D
var environment: Environment
var tier: int = WeatherQuality.Tier.HIGH
var time_of_day: int = 1

var _flying: bool = false
var _yaw: float = 0.0
var _pitch: float = 0.0
var _since_step: float = 0.0
var _left: bool = false
var _night: float = 0.6
var _preset: int = WeatherState.Preset.RAIN
var _panel: PanelContainer
var _readout: Label


func _ready() -> void:
	# Temporal anti-aliasing smears rain and rings lightning with dark edges. SMAA keeps both crisp.
	get_viewport().use_taa = false
	get_viewport().screen_space_aa = Viewport.SCREEN_SPACE_AA_SMAA
	_build_light()
	camera = Camera3D.new()
	camera.fov = 68.0
	camera.far = 40000.0
	camera.near = 0.06
	add_child(camera)
	set_view(0)
	weather = WeatherSystem.new()
	weather.initial_preset = _preset as WeatherState.Preset
	add_child(weather)
	clouds = VolumetricClouds.new()
	clouds.style = CloudStyleProfile.new()
	clouds.auto_ambient = false
	clouds.auto_haze_color = false
	add_child(clouds)
	fx = WeatherFX.new()
	fx.quality = WeatherQuality.from_tier(tier as WeatherQuality.Tier)
	fx.puddle_amount = 0.75
	add_child(fx)
	hamlet = Hamlet.new()
	add_child(hamlet)
	storm = LightningStorm.new()
	add_child(storm)
	lighting = WeatherLighting.new()
	lighting.sun = sun
	add_child(lighting)
	distant = DistantWeather.new()
	distant.sun = sun
	add_child(distant)
	add_child(LensDrops.new())
	audio = WeatherAudio.new()
	add_child(audio)
	_build_panel()
	fx.set_ground(1.0, 0.8, 0.0)
	set_time(time_of_day, true)
	await ShowcasePlans.run_from_command_line(self)


func _build_light() -> void:
	var sky := ProceduralSkyMaterial.new()
	sky.sky_top_color = Color(0.17, 0.33, 0.66)
	sky.sky_horizon_color = Color(0.55, 0.68, 0.82)
	sky.sky_curve = 0.12
	environment = Environment.new()
	environment.background_mode = Environment.BG_SKY
	environment.sky = Sky.new()
	environment.sky.sky_material = sky
	environment.sky.process_mode = Sky.PROCESS_MODE_REALTIME
	environment.sky.radiance_size = Sky.RADIANCE_SIZE_256
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	environment.tonemap_mode = Environment.TONE_MAPPER_AGX
	environment.tonemap_exposure = 1.25
	environment.ssao_enabled = true
	environment.ssao_radius = 1.4
	environment.ssr_enabled = true
	environment.ssr_max_steps = 96
	environment.glow_enabled = true
	environment.glow_intensity = 0.55
	environment.glow_bloom = 0.04
	environment.glow_hdr_luminance_cap = 8.0
	var world := WorldEnvironment.new()
	world.environment = environment
	add_child(world)
	sun = DirectionalLight3D.new()
	sun.shadow_enabled = true
	sun.light_energy = 2.6
	sun.light_color = SUNLIGHT
	sun.directional_shadow_max_distance = 90.0
	sun.directional_shadow_blend_splits = true
	sun.rotation_degrees = Vector3(-34.0, 152.0, 0.0)
	add_child(sun)


func set_view(index: int) -> void:
	look(VIEWS[index][0], VIEWS[index][1])


func look(from: Vector3, at: Vector3) -> void:
	camera.look_at_from_position(from, at)
	turn(camera.rotation.y, camera.rotation.x)


func turn(yaw: float, pitch: float) -> void:
	_yaw = yaw
	_pitch = pitch


func set_weather(preset: int, seconds: float = WEATHER_BLEND) -> void:
	_preset = preset
	weather.transition_to_preset(preset as WeatherState.Preset, seconds)


func set_time(index: int, at_once: bool = false) -> void:
	time_of_day = index
	if at_once:
		_night = NIGHT[index]


func next_time() -> void:
	set_time((time_of_day + 1) % NIGHT.size())


func toggle_fast_ground() -> void:
	fx.time_scale = 1.0 if fx.time_scale > 1.0 else 8.0


func toggle_sound() -> void:
	AudioServer.set_bus_mute(0, not AudioServer.is_bus_mute(0))


func next_quality() -> void:
	set_quality((tier + 1) % WeatherQuality.Tier.size())


func set_quality(index: int) -> void:
	tier = index
	fx.quality = WeatherQuality.from_tier(tier as WeatherQuality.Tier)


func roll_ball() -> void:
	var ball := RigidBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = SphereShape3D.new()
	(shape.shape as SphereShape3D).radius = 0.28
	ball.add_child(shape)
	var skin := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.28
	sphere.height = 0.56
	skin.mesh = sphere
	skin.layers = WeatherFX.NO_BLANKET_LAYER
	var paint := StandardMaterial3D.new()
	paint.albedo_color = Color.from_hsv(randf(), 0.75, 0.6)
	paint.roughness = 0.35
	skin.material_override = paint
	ball.add_child(skin)
	add_child(ball)
	fx.convert_materials(skin)
	var track: WeatherInteractor = preload("ball_track.gd").new()
	track.radius = 0.24
	ball.add_child(track)
	ball.global_position = camera.global_position - camera.global_basis.z * 1.0
	ball.linear_velocity = -camera.global_basis.z * 7.0
	get_tree().create_timer(25.0).timeout.connect(ball.queue_free)


func _process(delta: float) -> void:
	_move(delta)
	_night = move_toward(_night, NIGHT[time_of_day], delta * 0.25)
	lighting.daylight = 1.0 - _night
	# The clouds take their light from the same sky, so that they darken with the evening.
	clouds.ambient_top = lighting.zenith.lerp(lighting.skyline, 0.5) * 1.25
	clouds.ambient_bottom = lighting.skyline * 0.42
	clouds.haze_color = lighting.skyline
	hamlet.set_lights(smoothstep(0.25, 0.6, maxf(_night, 0.9 * smoothstep(0.75, 1.0, fx.precipitation) * 0.5)))
	sun.light_color = SUNLIGHT.lerp(MOONLIGHT, smoothstep(0.5, 0.9, _night))
	if _panel.visible:
		_readout.text = "%d fps, GPU %.1f ms\n%s, %d °C, wind %.0f m/s\nWet %d%%, puddles %d%%, snow %.0f cm\nQuality %s, %s%s" % [
				Engine.get_frames_per_second(), RenderingServer.viewport_get_measured_render_time_gpu(get_viewport().get_viewport_rid()),
				str(WeatherState.Preset.keys()[_preset]).capitalize(), roundi(fx.temperature), fx.local_wind.length(),
				roundi(fx.wetness * 100.0), roundi(fx.water * 100.0), fx.snow_depth * 100.0,
				str(WeatherQuality.Tier.keys()[tier]).capitalize(), TIMES[time_of_day], ", fast ground" if fx.time_scale > 1.0 else ""]


func _move(delta: float) -> void:
	camera.rotation = Vector3(_pitch, _yaw, 0.0)
	var wish := Vector3(
			float(Input.is_key_pressed(KEY_D)) - float(Input.is_key_pressed(KEY_A)),
			float(Input.is_key_pressed(KEY_E)) - float(Input.is_key_pressed(KEY_Q)),
			float(Input.is_key_pressed(KEY_S)) - float(Input.is_key_pressed(KEY_W)))
	var fast := Input.is_key_pressed(KEY_SHIFT)
	if _flying:
		camera.global_position += camera.global_basis * wish.limit_length() * (16.0 if fast else 5.0) * delta
		return
	wish.y = 0.0
	if wish.length() > 0.0:
		walk(wish.rotated(Vector3.UP, _yaw).limit_length() * (4.2 if fast else 1.9) * delta)


## Walks along the ground, stops at walls and leaves prints in snow.
func walk(by: Vector3) -> void:
	var from := camera.global_position
	var space := get_world_3d().direct_space_state
	var blocked := space.intersect_ray(PhysicsRayQueryParameters3D.create(from + Vector3.DOWN * 0.6, from + Vector3.DOWN * 0.6 + by.normalized() * 0.4))
	if not blocked.is_empty():
		by = by.slide(blocked["normal"])
		by.y = 0.0
	var next := from + by
	var ground := space.intersect_ray(PhysicsRayQueryParameters3D.create(next + Vector3.DOWN * 0.9, next + Vector3.DOWN * 4.0))
	var floor_y := maxf(Hamlet.height(next.x, next.z) + 0.05, ground["position"].y if not ground.is_empty() else -INF)
	next.y = lerpf(from.y, floor_y + 1.72 + maxf(fx.snow_depth * 0.25, 0.0), 0.2)
	camera.global_position = next
	_since_step += by.length()
	if _since_step > 0.68 and by.length() > 0.0:
		_since_step = 0.0
		_left = not _left
		var ahead := by.normalized()
		var side := ahead.cross(Vector3.UP) * (-0.15 if _left else 0.15)
		var foot := Vector3(next.x, floor_y, next.z) + side
		fx.press_snow(foot - ahead * 0.10, foot + ahead * 0.10, 0.12)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		var moved := (event as InputEventMouseMotion).relative * 0.0028
		turn(_yaw - moved.x, clampf(_pitch - moved.y, -1.5, 1.5))
	elif event is InputEventKey and event.is_pressed() and not event.is_echo():
		var key := (event as InputEventKey).keycode
		if key >= KEY_0 and key <= KEY_9:
			set_weather(posmod(key - KEY_1, 10))
		elif key >= KEY_F1 and key <= KEY_F6:
			set_view(key - KEY_F1)
		else:
			match key:
				KEY_N: next_time()
				KEY_L: storm.strike()
				KEY_B: roll_ball()
				KEY_F: _flying = not _flying
				KEY_T: toggle_fast_ground()
				KEY_G: next_quality()
				KEY_M: toggle_sound()
				KEY_H: _panel.visible = not _panel.visible


func _build_panel() -> void:
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	var layer := CanvasLayer.new()
	add_child(layer)
	_panel = PanelContainer.new()
	_panel.position = Vector2(16.0, 16.0)
	var back := StyleBoxFlat.new()
	back.bg_color = Color(0.04, 0.05, 0.07, 0.74)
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
	for i: int in WeatherState.Preset.size():
		_button(grid, "%d  %s" % [(i + 1) % 10, str(WeatherState.Preset.keys()[i]).capitalize()], set_weather.bind(i))
	_button(grid, "N  Time of day", next_time)
	_button(grid, "L  Lightning", storm.strike)
	_button(grid, "B  Roll a ball", roll_ball)
	_button(grid, "T  Fast ground", toggle_fast_ground)
	_button(grid, "G  Quality", next_quality)
	_button(grid, "M  Sound", toggle_sound)
	var help := Label.new()
	help.text = "Right mouse look, WASD walk, Shift faster,\nF fly, F1-F6 views, H hide"
	help.add_theme_font_size_override("font_size", 13)
	column.add_child(help)


func _button(parent: Control, text: String, action: Callable) -> void:
	var button := Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_NONE
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.pressed.connect(action)
	parent.add_child(button)


func hide_panel() -> void:
	_panel.visible = false
