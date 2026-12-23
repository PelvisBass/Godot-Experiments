extends Node3D
## Volumetric clouds showcase: fly from the ground up through the cloud layer.
## Builds everything in code: sky/environment, sun, 30 km mountain terrain, sea, shared weather
## and wind (weather module), the cloud layer, a free-flight camera and the HUD.
##
## Controls: RMB + mouse look, WASD move, Q/E down/up, Shift boost (x10), Ctrl crawl,
## mouse wheel changes base speed. 1-6 camera bookmarks. F1-F7 weather presets.
## T time of day (hold), Y style preset, G quality, U debug view, P pause clouds drift, H HUD.

const WEATHER_NAMES := ["Clear", "Fair cumulus", "Partly cloudy", "Overcast", "Rain", "Storm", "Thunderheads"]
const STYLE_NAMES := ["Realistic", "Painterly", "Cel shaded", "Ink outline"]
const QUALITY_NAMES := ["Low", "Medium", "High", "Ultra"]
const DEBUG_NAMES := ["Finished picture", "Step count", "Weather map", "Distance bands", "Direct light", "Ambient light", "Height of the tops"]

const VIEW_NAMES := ["On the ground", "Cloud base", "Inside", "Above", "Mountain top", "Far and high"]

const TERRAIN_SIZE := 30000.0
const TERRAIN_RES := 600

var clouds: VolumetricClouds
var weather: WeatherSystem
var sun: DirectionalLight3D
var env: Environment
var sky_mat: ProceduralSkyMaterial
var cam: Camera3D
var terrain_noise := FastNoiseLite.new()

var time_of_day := 10.5 # hours
var weather_idx := 1
var style_idx := 0
var quality_idx := 2
var debug_idx := 0
var base_speed := 60.0
var yaw := 0.0
var pitch := 0.0
var _slab: DemoSlab
var _choices: Array[DemoChoice] = [] # weather, style, quality, debug view
var _time_slider: DemoSlider
var _drift_switch: DemoSwitch
var _paused_drift := false


func _ready() -> void:
	_build_environment()
	_build_terrain()
	_build_weather_and_clouds()
	_build_camera()
	_build_hud()
	set_bookmark(1)


func _build_environment() -> void:
	sky_mat = ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.22, 0.42, 0.78)
	sky_mat.sky_horizon_color = Color(0.62, 0.72, 0.85)
	sky_mat.sun_angle_max = 6.0
	var sky := Sky.new()
	sky.sky_material = sky_mat
	env = Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.0
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_density = 0.000035
	env.fog_sky_affect = 0.0
	env.fog_aerial_perspective = 0.6
	env.glow_enabled = true
	env.glow_intensity = 0.3
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	sun = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 4000.0
	sun.light_energy = 1.6
	add_child(sun)
	_apply_time_of_day()


func _terrain_height(x: float, z: float) -> float:
	var n := terrain_noise.get_noise_2d(x, z) * 0.5 + 0.5
	var ridge := 1.0 - absf(terrain_noise.get_noise_2d(x * 2.3 + 900.0, z * 2.3 - 400.0))
	# A mountain massif to the north-east whose peaks punch into the cloud base.
	var d := Vector2(x - 6000.0, z + 7000.0).length()
	var massif := clampf(1.0 - d / 9000.0, 0.0, 1.0)
	massif = massif * massif * (3.0 - 2.0 * massif)
	var h := n * 260.0 - 40.0 + massif * (1600.0 + ridge * ridge * 1100.0)
	# Keep the start area as gentle hills near sea level.
	var start := clampf(1.0 - Vector2(x, z).length() / 2500.0, 0.0, 1.0)
	return lerpf(h, 35.0 + n * 40.0, start * start)


func _build_terrain() -> void:
	terrain_noise.seed = 11
	terrain_noise.frequency = 0.00018
	terrain_noise.fractal_octaves = 6
	terrain_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	var n1 := TERRAIN_RES + 1
	var step := TERRAIN_SIZE / float(TERRAIN_RES)
	var half := TERRAIN_SIZE * 0.5
	var heights := PackedFloat32Array()
	heights.resize(n1 * n1)
	for j in range(n1):
		for i in range(n1):
			heights[j * n1 + i] = _terrain_height(-half + i * step, -half + j * step)
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	verts.resize(n1 * n1)
	normals.resize(n1 * n1)
	for j in range(n1):
		for i in range(n1):
			var k := j * n1 + i
			verts[k] = Vector3(-half + i * step, heights[k], -half + j * step)
			var hl := heights[j * n1 + maxi(i - 1, 0)]
			var hr := heights[j * n1 + mini(i + 1, TERRAIN_RES)]
			var hd := heights[maxi(j - 1, 0) * n1 + i]
			var hu := heights[mini(j + 1, TERRAIN_RES) * n1 + i]
			normals[k] = Vector3(hl - hr, 2.0 * step, hd - hu).normalized()
	var idx := PackedInt32Array()
	idx.resize(TERRAIN_RES * TERRAIN_RES * 6)
	var w := 0
	for j in range(TERRAIN_RES):
		for i in range(TERRAIN_RES):
			var a := j * n1 + i
			idx[w] = a; idx[w + 1] = a + 1; idx[w + 2] = a + n1
			idx[w + 3] = a + 1; idx[w + 4] = a + n1 + 1; idx[w + 5] = a + n1
			w += 6
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = idx
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mi := MeshInstance3D.new()
	mi.mesh = am
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
varying vec3 wpos;
varying vec3 wnrm;
void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; wnrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz); }
float h21(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vn(vec2 p) { vec2 i = floor(p); vec2 f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(h21(i), h21(i + vec2(1, 0)), f.x), mix(h21(i + vec2(0, 1)), h21(i + vec2(1, 1)), f.x), f.y); }
void fragment() {
	float slope = 1.0 - wnrm.y;
	float n = vn(wpos.xz * 0.02) * 0.6 + vn(wpos.xz * 0.15) * 0.4;
	vec3 grass = mix(vec3(0.16, 0.24, 0.08), vec3(0.28, 0.32, 0.12), n);
	vec3 rock = mix(vec3(0.30, 0.28, 0.26), vec3(0.45, 0.42, 0.38), n);
	vec3 snow = vec3(0.92, 0.94, 0.97);
	vec3 sand = vec3(0.62, 0.56, 0.42);
	vec3 c = mix(grass, rock, smoothstep(0.18, 0.42, slope + (wpos.y - 900.0) * 0.0004));
	c = mix(sand, c, smoothstep(4.0, 14.0, wpos.y));
	c = mix(c, snow, smoothstep(1900.0, 2300.0, wpos.y + n * 200.0) * (1.0 - smoothstep(0.55, 0.8, slope)));
	ALBEDO = c;
	ROUGHNESS = 0.9;
}
"""
	var mat := ShaderMaterial.new()
	mat.shader = sh
	mi.material_override = mat
	add_child(mi)

	var sea := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(240000, 240000)
	sea.mesh = pm
	var sm := StandardMaterial3D.new()
	sm.albedo_color = Color(0.03, 0.12, 0.18)
	sm.roughness = 0.08
	sm.metallic_specular = 0.6
	sea.material_override = sm
	add_child(sea)


func _build_weather_and_clouds() -> void:
	weather = WeatherSystem.new()
	weather.initial_preset = WeatherState.Preset.FAIR_CUMULUS
	add_child(weather)
	clouds = VolumetricClouds.new()
	clouds.style = CloudStyleProfile.from_preset(CloudStyleProfile.Preset.REALISTIC)
	clouds.atmosphere_sunlight = 1.0
	add_child(clouds)


func _build_camera() -> void:
	cam = Camera3D.new()
	cam.far = 150000.0
	cam.near = 0.5
	cam.fov = 70.0
	add_child(cam)
	cam.make_current()


func set_bookmark(i: int) -> void:
	match i:
		1: # On the ground, looking at the massif under fair cumulus.
			_place(Vector3(-400, 60, 1800), Vector3(6000, 1500, -7000))
		2: # Just under the cloud base.
			_place(Vector3(2000, 1100, -2000), Vector3(6000, 1500, -9000))
		3: # Inside the layer.
			_place(Vector3(3000, 1900, -4000), Vector3(9000, 2100, -9000))
		4: # Above the deck.
			_place(Vector3(0, 4300, 0), Vector3(15000, 3200, -15000))
		5: # Mountain top poking into the clouds.
			_place(Vector3(2500, 2400, -2500), Vector3(6000, 2300, -7000))
		6: # Wide high view for weather fronts.
			_place(Vector3(-12000, 7500, 12000), Vector3(10000, 1500, -10000))
	if clouds != null:
		clouds.reset_history()


func _place(pos: Vector3, look: Vector3) -> void:
	cam.global_position = pos
	cam.look_at(look, Vector3.UP)
	yaw = cam.rotation.y
	pitch = cam.rotation.x


func set_weather(i: int, seconds: float = 12.0) -> void:
	weather_idx = clampi(i, 0, WEATHER_NAMES.size() - 1)
	weather.transition_to_preset(weather_idx as WeatherState.Preset, seconds)


func set_style(i: int) -> void:
	style_idx = posmod(i, STYLE_NAMES.size())
	var s := CloudStyleProfile.from_preset(style_idx as CloudStyleProfile.Preset)
	s.quality = quality_idx as CloudStyleProfile.Quality
	clouds.style = s


func set_quality(i: int) -> void:
	quality_idx = posmod(i, QUALITY_NAMES.size())
	clouds.style.quality = quality_idx as CloudStyleProfile.Quality


func set_debug(i: int) -> void:
	debug_idx = posmod(i, DEBUG_NAMES.size())
	clouds.debug_view = debug_idx


func set_drifting(on: bool) -> void:
	_paused_drift = not on
	clouds.drift_scale = 1.0 if on else 0.0


func set_time_of_day(h: float) -> void:
	time_of_day = fposmod(h, 24.0)
	_apply_time_of_day()


func _apply_time_of_day() -> void:
	# Simple sun path: rises in the east (+X), peaks at ~60 degrees.
	var a := (time_of_day - 6.0) / 12.0 * PI
	var elev := sin(a) * deg_to_rad(62.0)
	var azim := deg_to_rad(-30.0) + a
	var dir_to_sun := Vector3(cos(azim) * cos(elev), sin(elev), sin(azim) * cos(elev) * 0.6).normalized()
	sun.look_at_from_position(Vector3.ZERO, -dir_to_sun, Vector3.UP if absf(dir_to_sun.y) < 0.99 else Vector3.FORWARD)
	var day := smoothstep(-0.05, 0.25, dir_to_sun.y)
	var dusk := smoothstep(0.3, 0.02, dir_to_sun.y) * smoothstep(-0.1, 0.02, dir_to_sun.y)
	sun.light_color = Color(1.0, 0.97, 0.92).lerp(Color(1.0, 0.55, 0.3), dusk)
	sun.visible = dir_to_sun.y > -0.08
	var w := weather.get_weather() if weather != null and weather.current != null else {}
	var sun_strength: float = w.get("sun_strength", 1.0)
	sun.light_energy = (0.15 + 1.6 * day) * sun_strength
	if clouds != null:
		clouds.noon_sun_energy = 1.75 * sun_strength
	if sky_mat != null:
		sky_mat.sky_top_color = Color(0.02, 0.03, 0.07).lerp(Color(0.22, 0.42, 0.78), day)
		sky_mat.sky_horizon_color = Color(0.05, 0.06, 0.1).lerp(Color(0.62, 0.72, 0.85), day).lerp(Color(0.95, 0.55, 0.35), dusk * 0.7)
		var overcast: float = w.get("cloud_coverage", 0.3)
		var grey := Color(0.55, 0.58, 0.62) * maxf(day, 0.05)
		sky_mat.sky_top_color = sky_mat.sky_top_color.lerp(grey, overcast * 0.5)
		sky_mat.sky_horizon_color = sky_mat.sky_horizon_color.lerp(grey * 1.1, overcast * 0.5)
		# From high up the sky below the horizon shows past the edge of the sea.
		sky_mat.ground_horizon_color = sky_mat.sky_horizon_color
		sky_mat.ground_bottom_color = sky_mat.sky_horizon_color
		sky_mat.sky_energy_multiplier = lerpf(1.0, 0.6, overcast * overcast)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		var mm := event as InputEventMouseMotion
		yaw -= mm.relative.x * 0.003
		pitch = clampf(pitch - mm.relative.y * 0.003, -1.5, 1.5)
		cam.rotation = Vector3(pitch, yaw, 0.0)
	elif event is InputEventMouseButton and event.pressed:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			base_speed = minf(base_speed * 1.25, 3000.0)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			base_speed = maxf(base_speed / 1.25, 2.0)
	elif event is InputEventKey and event.pressed and not event.echo:
		var k := (event as InputEventKey).keycode
		match k:
			KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6:
				set_bookmark(k - KEY_0)
			KEY_F1, KEY_F2, KEY_F3, KEY_F4, KEY_F5, KEY_F6, KEY_F7:
				set_weather(k - KEY_F1)
			KEY_Y:
				set_style(style_idx + 1)
			KEY_G:
				set_quality(quality_idx + 1)
			KEY_U:
				set_debug(debug_idx + 1)
			KEY_P:
				set_drifting(_paused_drift)


func _process(delta: float) -> void:
	if Input.is_key_pressed(KEY_T):
		set_time_of_day(time_of_day + delta * (3.0 if not Input.is_key_pressed(KEY_SHIFT) else -3.0))
	elif weather != null and weather.is_transitioning():
		_apply_time_of_day()
	var mv := Vector3.ZERO
	if Input.is_key_pressed(KEY_W): mv.z -= 1
	if Input.is_key_pressed(KEY_S): mv.z += 1
	if Input.is_key_pressed(KEY_A): mv.x -= 1
	if Input.is_key_pressed(KEY_D): mv.x += 1
	if Input.is_key_pressed(KEY_E): mv.y += 1
	if Input.is_key_pressed(KEY_Q): mv.y -= 1
	if mv != Vector3.ZERO:
		var sp := base_speed
		if Input.is_key_pressed(KEY_SHIFT): sp *= 10.0
		if Input.is_key_pressed(KEY_CTRL): sp *= 0.1
		var b := cam.global_transform.basis
		cam.global_position += (b.x * mv.x + Vector3.UP * mv.y + b.z * mv.z).normalized() * sp * delta
		var floor_y := _terrain_height(cam.global_position.x, cam.global_position.z) + 2.0
		cam.global_position.y = maxf(cam.global_position.y, maxf(floor_y, 1.0))


func _build_hud() -> void:
	var panel := DemoPanel.new()
	add_child(panel)
	_slab = panel.add_slab("Volumetric clouds")
	_slab.stats(["Height", "Cloud cover", "Flying speed"])
	_choices = [
		_slab.choice("F1 – F7", "Weather", WEATHER_NAMES, weather_idx, set_weather),
		_slab.choice("Y", "Style", STYLE_NAMES, style_idx, set_style),
		_slab.choice("G", "Quality", QUALITY_NAMES, quality_idx, set_quality),
		_slab.choice("U", "Show", DEBUG_NAMES, debug_idx, set_debug),
	]
	_time_slider = _slab.slider("Time of day", DemoSlider.new(0.0, 23.95, 0.05, time_of_day), set_time_of_day)
	_time_slider.wording = func(hours: float) -> String: return "%02d:%02d" % [int(hours), int(fmod(hours, 1.0) * 60.0)]
	_drift_switch = _slab.switches(1, [["P", "Clouds drift", true, set_drifting]])[0]
	_slab.section("Views")
	_slab.numbered(2, VIEW_NAMES, set_bookmark, "", 1)
	_slab.keys([
		["Right drag", "Look"], ["W A S D", "Fly"], ["Shift", "10× faster"], ["Wheel", "Speed"], ["T", "Later"], ["Shift T", "Earlier"],
	])
	panel.refresh.connect(_update_hud)


func _update_hud() -> void:
	var w: Dictionary = clouds.get_weather_values()
	var alt := cam.global_position.y
	var where := "below the clouds"
	if not w.is_empty():
		if alt > float(w["cloud_top_altitude"]):
			where = "above the clouds"
		elif alt > float(w["cloud_base_altitude"]):
			where = "among the clouds"
	_slab.stat("Height", "%d m, %s" % [int(alt), where])
	_slab.stat("Cloud cover", "%d%%%s" % [roundi(float(w.get("cloud_coverage", 0.0)) * 100.0), ", changing" if weather.is_transitioning() else ""])
	_slab.stat("Flying speed", "%d m/s" % int(base_speed))
	var chosen: Array[int] = [weather_idx, style_idx, quality_idx, debug_idx]
	for i: int in chosen.size():
		_choices[i].select(chosen[i])
	_time_slider.show_value(time_of_day)
	_drift_switch.set_pressed_no_signal(not _paused_drift)
