extends Node3D
## Hair demo: one head to inspect, or a crowd of up to 50, with style, colour, physics and light controls.

## One crowd character whose grooms are generated ahead of time.
class CrowdJob:
	var profile: StrandHairProfile
	var facial_profile: StrandHairProfile
	var head: String
	var data: StrandHairGenerator.GroomData
	var facial_data: StrandHairGenerator.GroomData

	func generate() -> void:
		data = StrandHairGenerator.generate_from_profile(profile)
		if facial_profile != null:
			facial_data = StrandHairGenerator.generate_from_profile(facial_profile)


enum LightingPreset {
	SUNSET,
	MIDDAY,
	STUDIO,
}

const COLOR_PRESETS := [
	{"name": "Honey Blonde", "melanin": 0.24, "redness": 0.34, "dye": Color(1, 1, 1), "dye_blend": 0.0},
	{"name": "Chestnut Brown", "melanin": 0.50, "redness": 0.28, "dye": Color(1, 1, 1), "dye_blend": 0.0},
	{"name": "Copper Auburn", "melanin": 0.38, "redness": 0.88, "dye": Color(1, 1, 1), "dye_blend": 0.0},
	{"name": "Espresso Dark", "melanin": 0.78, "redness": 0.14, "dye": Color(1, 1, 1), "dye_blend": 0.0},
	{"name": "Jet Black", "melanin": 0.96, "redness": 0.06, "dye": Color(1, 1, 1), "dye_blend": 0.0},
	{"name": "Platinum Silver", "melanin": 0.06, "redness": 0.08, "dye": Color(1, 1, 1), "dye_blend": 0.0},
	{"name": "Neon Pink", "melanin": 0.18, "redness": 0.20, "dye": Color(0.95, 0.22, 0.58), "dye_blend": 0.85},
	{"name": "Anime Gold", "melanin": 0.10, "redness": 0.30, "dye": Color(1.0, 0.84, 0.16), "dye_blend": 1.0, "shadow": Color(0.72, 0.44, 0.22), "deep": Color(0.42, 0.20, 0.14), "tip": Color(1.0, 0.98, 0.72), "ink": Color(0.16, 0.08, 0.05)},
	{"name": "Anime Cyan", "melanin": 0.10, "redness": 0.10, "dye": Color(0.16, 0.86, 0.84), "dye_blend": 1.0, "shadow": Color(0.28, 0.56, 0.78), "deep": Color(0.14, 0.28, 0.52), "tip": Color(0.45, 0.98, 1.0), "ink": Color(0.06, 0.14, 0.22)},
	{"name": "Anime Pink", "melanin": 0.10, "redness": 0.20, "dye": Color(0.98, 0.56, 0.74), "dye_blend": 1.0, "shadow": Color(0.68, 0.42, 0.66), "deep": Color(0.38, 0.20, 0.44), "tip": Color(0.86, 0.68, 1.0), "ink": Color(0.22, 0.09, 0.18)},
	{"name": "Anime Shonen Crimson", "melanin": 0.20, "redness": 0.80, "dye": Color(0.88, 0.16, 0.28), "dye_blend": 1.0, "shadow": Color(0.44, 0.18, 0.34), "deep": Color(0.20, 0.08, 0.18), "tip": Color(0.14, 0.10, 0.18), "ink": Color(0.10, 0.04, 0.08)},
	{"name": "Anime Royal Violet", "melanin": 0.15, "redness": 0.20, "dye": Color(0.76, 0.34, 0.96), "dye_blend": 1.0, "shadow": Color(0.56, 0.34, 0.76), "deep": Color(0.28, 0.14, 0.46), "tip": Color(1.0, 0.86, 0.96), "ink": Color(0.14, 0.06, 0.22)},
	{"name": "Anime Silver Hero", "melanin": 0.05, "redness": 0.05, "dye": Color(0.88, 0.92, 0.98), "dye_blend": 1.0, "shadow": Color(0.48, 0.58, 0.78), "deep": Color(0.24, 0.30, 0.50), "tip": Color(0.72, 0.86, 1.0), "ink": Color(0.10, 0.13, 0.22)},
]

const STYLE_NAMES := [
	"Long Wavy Layered",
	"Long Silky Straight",
	"High Ponytail",
	"Half-Up Half-Down",
	"Curly Volume",
	"Natural Afro",
	"Dreadlocks / Locs",
	"Twin Pigtails",
	"Chin-Length Bob",
	"Layered Pixie Cut",
	"Swept Pompadour Fade",
	"Classic Crew Cut",
	"High & Tight Skin Fade",
	"Buzz Cut (#2 Guard)",
	"Anime Shonen Spikes",
	"Anime Mega Twin-Tails",
	"Anime Heroine Hime + Ahoge",
	"Anime Rival Wolf-Cut",
	"Anime Twin Drill Curls",
]

const FACIAL_STYLE_NAMES := [
	"None",
	"5 O'Clock Stubble",
	"Chevron Mustache",
	"Handlebar Mustache",
	"Goatee / Van Dyke",
	"Short Boxed Beard",
	"Mutton Chops",
	"Full Lumberjack Beard",
	"Long Viking Beard",
]

const ANIME_STYLE_DEFAULT_COLOR := {
	14: 7,  # Shonen Spikes -> Anime Gold
	15: 8,  # Mega Twin-Tails -> Anime Cyan
	16: 9,  # Heroine Hime -> Anime Pink
	17: 10, # Rival Wolf-Cut -> Shonen Crimson
	18: 11, # Twin Drill Curls -> Royal Violet
}

const MOTION_NAMES := [
	"Idle Breathe",
	"Look Around",
	"Head Whip (VSP Test)",
	"Jog Bounce",
	"Spin 360",
	"Still Pose",
]

const CROWD_TIER_LABELS := [
	"Hero Only (1 Actor)",
	"Small Crowd (15 NPCs)",
	"Busy Street (32 NPCs)",
	"Extreme Stress (50 NPCs)",
]

const CROWD_TIER_COUNTS := [1, 15, 32, 50]

const DEBUG_VIEW_NAMES := [
	"Physically Based Hair",
	"LOD Tier Colors",
	"Strand Tangents",
	"Eulerian Density AO",
	"Macro-Clump Locks",
	"Velocity Heatmap",
	"Sub-Pixel Coverage AA",
]

const SKIN_TONES := [
	Color(0.84, 0.67, 0.55),
	Color(0.75, 0.54, 0.42),
	Color(0.62, 0.42, 0.31),
	Color(0.45, 0.29, 0.20),
	Color(0.89, 0.74, 0.64),
]

const SHIRT_COLORS := [
	Color(0.14, 0.18, 0.26),
	Color(0.65, 0.22, 0.32),
	Color(0.16, 0.44, 0.46),
	Color(0.78, 0.58, 0.24),
	Color(0.22, 0.20, 0.26),
	Color(0.86, 0.84, 0.80),
]

var _hair_manager: StrandHairManager
var _characters_root: Node3D
var _hero: HairDemoCharacter
var _demo_hand: HairDemoHand
var _crowd_npcs: Array[HairDemoCharacter] = []
var _crowd_request: int = 0 # a newer request stops one that is still spawning
var _crowd_tier_idx: int = 0
var _hand_mode_idx: int = 0
var _dragging_hand: bool = false

var _wind_zone: StrandHairWindZone
var _wind_fan_visual: MeshInstance3D

# Environment & Lights
var _world_env: WorldEnvironment
var _sky_mat: ProceduralSkyMaterial
var _key_light: DirectionalLight3D
var _rim_light: DirectionalLight3D
var _fill_light: OmniLight3D

# Orbit Camera
var _camera: Camera3D
var _cam_pivot: Vector3 = Vector3(0.0, 1.50, 0.0)
var _cam_yaw: float = 0.42
var _cam_pitch: float = -0.06
var _cam_dist: float = 0.92
var _dragging_orbit: bool = false
var _dragging_pan: bool = false

# Active state
var _current_head_idx: int = 0
var _current_style_idx: int = 0
var _current_facial_idx: int = 0
var _current_headwear_idx: int = 0
var _crowd_task: int = -1
var _current_color_idx: int = 1
var _current_motion_idx: int = 0
var _current_light_preset: int = LightingPreset.STUDIO
var _current_debug_mode: int = 0
var _colliders_visible: bool = false
var _guides_visible: bool = false
var _grid_visible: bool = false
var _lod_enabled: bool = true
var _cam_preset_idx: int = 0

# UI references
var _hud_layer: CanvasLayer
var _stats_label: Label
var _panel: PanelContainer
var _head_btn: OptionButton
var _style_btn: OptionButton
var _facial_btn: OptionButton
var _headwear_btn: OptionButton
var _color_btn: OptionButton
var _motion_btn: OptionButton
var _hand_btn: OptionButton
var _crowd_btn: OptionButton
var _light_btn: OptionButton
var _debug_btn: OptionButton
var _fan_check: CheckButton
var _stylized_check: CheckButton
var _lod_check: CheckButton
var _col_check: CheckButton
var _guides_check: CheckButton
var _grid_check: CheckButton
var _wind_slider: HSlider
var _wind_val_label: Label
var _stiff_slider: HSlider
var _stiff_val_label: Label
var _vol_slider: HSlider
var _vol_val_label: Label
var _melanin_slider: HSlider
var _melanin_val_label: Label
var _rough_slider: HSlider
var _rough_val_label: Label


func _ready() -> void:
	_setup_environment()
	_setup_stage()
	_setup_camera()
	_setup_hair_manager()
	_setup_wind_zone()

	_characters_root = Node3D.new()
	_characters_root.name = "Characters"
	add_child(_characters_root)

	_spawn_hero()
	_setup_demo_hand()
	_build_hud()
	_apply_lighting_preset(_current_light_preset)
	_update_camera_transform()


func _process(delta: float) -> void:
	if _wind_zone and _wind_zone.enabled and _wind_fan_visual:
		_wind_fan_visual.rotate_z(delta * 9.0)
	_update_stats_hud()


func _unhandled_input(event: InputEvent) -> void:
	var manual_hand := (_hand_mode_idx == HairDemoHand.InteractionMode.MANUAL_MOUSE)
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if manual_hand:
				_dragging_hand = mb.pressed
				if mb.pressed and _demo_hand:
					_demo_hand.move_manual_from_screen_ray(_camera, mb.position)
			else:
				_dragging_orbit = mb.pressed
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			if manual_hand:
				_dragging_orbit = mb.pressed
			else:
				_dragging_pan = mb.pressed
		elif mb.button_index == MOUSE_BUTTON_MIDDLE:
			_dragging_pan = mb.pressed
		elif mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			if manual_hand and mb.shift_pressed and _demo_hand:
				_demo_hand.adjust_manual_depth(-0.015)
			else:
				_cam_dist = clampf(_cam_dist * 0.88, 0.42, 34.0)
				_update_camera_transform()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			if manual_hand and mb.shift_pressed and _demo_hand:
				_demo_hand.adjust_manual_depth(0.015)
			else:
				_cam_dist = clampf(_cam_dist * 1.14, 0.42, 34.0)
				_update_camera_transform()
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _dragging_hand and manual_hand and _demo_hand:
			_demo_hand.move_manual_from_screen_ray(_camera, mm.position)
		elif _dragging_orbit:
			_cam_yaw -= mm.relative.x * 0.0065
			_cam_pitch = clampf(_cam_pitch - mm.relative.y * 0.0055, -1.25, 0.85)
			_update_camera_transform()
		elif _dragging_pan:
			var right := _camera.global_transform.basis.x
			var up := _camera.global_transform.basis.y
			var pan_scale := _cam_dist * 0.0016
			_cam_pivot += (-right * mm.relative.x + up * mm.relative.y) * pan_scale
			_update_camera_transform()
	elif event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_1: _select_style(0)
			KEY_2: _select_style(1)
			KEY_3: _select_style(2)
			KEY_4: _select_style(3)
			KEY_5: _select_style(4)
			KEY_6: _select_style(5)
			KEY_7: _select_style(6)
			KEY_8: _select_style(7)
			KEY_9: _select_style(8)
			KEY_0: _select_style(13) # Quick jump to Buzz Cut!
			KEY_BRACKETLEFT, KEY_LEFT: _select_style((_current_style_idx - 1 + STYLE_NAMES.size()) % STYLE_NAMES.size())
			KEY_BRACKETRIGHT, KEY_RIGHT: _select_style((_current_style_idx + 1) % STYLE_NAMES.size())
			KEY_M: _select_motion((_current_motion_idx + 1) % MOTION_NAMES.size())
			KEY_B: _select_head((_current_head_idx + 1) % HairDemoCharacter.HEAD_IDS.size())
			KEY_N: _select_facial_style((_current_facial_idx + 1) % FACIAL_STYLE_NAMES.size())
			KEY_E: _select_headwear((_current_headwear_idx + 1) % HairDemoHeadwear.NAMES.size())
			KEY_Y:
				var next_ani := 14 if _current_style_idx < 14 else (14 + ((_current_style_idx - 14 + 1) % 5))
				_select_style(next_ani)
			KEY_T:
				if _stylized_check: _stylized_check.button_pressed = not _stylized_check.button_pressed
			KEY_G: _select_hand_mode((_hand_mode_idx + 1) % HairDemoHand.MODE_LABELS.size())
			KEY_O: _select_debug_mode((_current_debug_mode + 1) % DEBUG_VIEW_NAMES.size())
			KEY_K:
				if _col_check: _col_check.button_pressed = not _col_check.button_pressed
			KEY_U:
				if _guides_check: _guides_check.button_pressed = not _guides_check.button_pressed
			KEY_I:
				if _grid_check: _grid_check.button_pressed = not _grid_check.button_pressed
			KEY_V: _cycle_camera_view()
			KEY_F:
				if _fan_check:
					_fan_check.button_pressed = not _fan_check.button_pressed
			KEY_C: _set_crowd_tier((_crowd_tier_idx + 1) % CROWD_TIER_COUNTS.size())
			KEY_H:
				if _panel:
					_panel.visible = not _panel.visible
			KEY_J:
				# Godot's motion-vector debug view: hair should show its own motion (not just the head's)
				var vp := get_viewport()
				vp.debug_draw = Viewport.DEBUG_DRAW_DISABLED if vp.debug_draw == Viewport.DEBUG_DRAW_MOTION_VECTORS else Viewport.DEBUG_DRAW_MOTION_VECTORS
			KEY_P:
				if _hair_manager:
					_hair_manager.simulation_paused = not _hair_manager.simulation_paused


# ==============================================================================
# SCENE & LIGHTING SETUP
# ==============================================================================
func _setup_environment() -> void:
	_world_env = WorldEnvironment.new()
	_world_env.name = "WorldEnvironment"
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	_sky_mat = ProceduralSkyMaterial.new()
	sky.sky_material = _sky_mat
	env.sky = sky
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.05
	env.glow_enabled = true
	env.glow_intensity = 0.35
	env.glow_bloom = 0.03
	env.glow_hdr_threshold = 1.65
	env.ssao_enabled = true
	env.ssao_radius = 0.35
	env.ssao_intensity = 0.8
	_world_env.environment = env
	add_child(_world_env)

	_key_light = DirectionalLight3D.new()
	_key_light.name = "KeySunLight"
	_key_light.shadow_enabled = true
	_key_light.directional_shadow_max_distance = 35.0
	_key_light.shadow_bias = 0.015
	_key_light.shadow_normal_bias = 0.6
	add_child(_key_light)

	_rim_light = DirectionalLight3D.new()
	_rim_light.name = "BackRimLight"
	_rim_light.shadow_enabled = true # otherwise it shines through the head onto the face
	_rim_light.directional_shadow_max_distance = 12.0
	_rim_light.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	add_child(_rim_light)

	_fill_light = OmniLight3D.new()
	_fill_light.name = "FrontFillLight"
	_fill_light.position = Vector3(1.6, 2.0, 2.2)
	_fill_light.omni_range = 12.0
	_fill_light.light_specular = 0.2
	add_child(_fill_light)


func _setup_stage() -> void:
	# Clean boardwalk / architectural plaza floor with subtle grid texture
	var floor_mi := MeshInstance3D.new()
	floor_mi.name = "StageFloor"
	var plane := PlaneMesh.new()
	plane.size = Vector2(56.0, 56.0)
	floor_mi.mesh = plane
	var fmat := StandardMaterial3D.new()
	fmat.albedo_color = Color(0.24, 0.23, 0.25)
	fmat.roughness = 0.9
	floor_mi.material_override = fmat
	add_child(floor_mi)

	# Subtle pedestal under Hero character
	var ped := MeshInstance3D.new()
	ped.name = "HeroPedestal"
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.42
	cyl.bottom_radius = 0.48
	cyl.height = 0.04
	ped.mesh = cyl
	ped.position = Vector3(0.0, 0.02, 0.0)
	var pmat := StandardMaterial3D.new()
	pmat.albedo_color = Color(0.16, 0.17, 0.20)
	pmat.roughness = 0.48
	pmat.metallic = 0.25
	ped.material_override = pmat
	add_child(ped)

	# Architectural backdrop pillars for scale & coastal skyline silhouette
	var pillar_mat := StandardMaterial3D.new()
	pillar_mat.albedo_color = Color(0.86, 0.80, 0.76)
	pillar_mat.roughness = 0.75
	for i in range(-4, 5):
		if i == 0:
			continue
		var box := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.45, 4.2, 0.45)
		box.mesh = bm
		box.position = Vector3(float(i) * 3.4, 2.1, -14.5)
		box.material_override = pillar_mat
		add_child(box)


func _setup_camera() -> void:
	_camera = Camera3D.new()
	_camera.name = "OrbitCamera"
	_camera.fov = 38.0
	_camera.near = 0.05
	_camera.far = 120.0
	_camera.current = true
	add_child(_camera)


func _setup_hair_manager() -> void:
	_hair_manager = StrandHairManager.new()
	_hair_manager.name = "StrandHairManager"
	_hair_manager.wind_direction = Vector3(1.0, 0.08, 0.22)
	_hair_manager.wind_speed = 0.8
	_hair_manager.turbulence_strength = 0.8
	_hair_manager.gust_strength = 0.65
	add_child(_hair_manager)


func _setup_wind_zone() -> void:
	_wind_zone = StrandHairWindZone.new()
	_wind_zone.name = "InteractiveFanZone"
	_wind_zone.position = Vector3(-0.95, 1.52, 0.35)
	_wind_zone.look_at_from_position(_wind_zone.position, Vector3(0.0, 1.48, 0.0), Vector3.UP)
	_wind_zone.mode = StrandHairWindZone.ZoneMode.DIRECTIONAL_FAN
	_wind_zone.radius = 2.6
	_wind_zone.strength = 13.5
	_wind_zone.pulse_amplitude = 0.28
	_wind_zone.enabled = false
	add_child(_wind_zone)

	# Visual wind blower ring so user can see where the localized fan force comes from
	_wind_fan_visual = MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 0.14
	tm.outer_radius = 0.175
	_wind_fan_visual.mesh = tm
	_wind_fan_visual.rotation.x = PI * 0.5
	var fmat := StandardMaterial3D.new()
	fmat.albedo_color = Color(0.2, 0.85, 0.95)
	fmat.emission_enabled = true
	fmat.emission = Color(0.15, 0.75, 0.95)
	fmat.emission_energy_multiplier = 1.6
	_wind_fan_visual.material_override = fmat
	_wind_fan_visual.visible = false
	_wind_zone.add_child(_wind_fan_visual)


func _apply_lighting_preset(preset: int) -> void:
	_current_light_preset = preset
	_key_light.sky_mode = (DirectionalLight3D.SKY_MODE_LIGHT_ONLY if preset == LightingPreset.STUDIO
			else DirectionalLight3D.SKY_MODE_LIGHT_AND_SKY)
	match preset:
		LightingPreset.SUNSET:
			_sky_mat.sky_top_color = Color(0.14, 0.24, 0.48)
			_sky_mat.sky_horizon_color = Color(0.95, 0.48, 0.36)
			_sky_mat.ground_bottom_color = Color(0.12, 0.10, 0.14)
			_sky_mat.ground_horizon_color = Color(0.55, 0.32, 0.30)
			_sky_mat.sun_angle_max = 18.0
			# Low golden side-back sun to light up Marschner TT halo + R/TRT split!
			_key_light.rotation_degrees = Vector3(-19.0, 138.0, 0.0)
			_key_light.light_color = Color(1.0, 0.78, 0.56)
			_key_light.light_energy = 1.7
			# Cool turquoise/violet front-side rim & fill
			_rim_light.rotation_degrees = Vector3(-28.0, -32.0, 0.0)
			_rim_light.light_color = Color(0.62, 0.80, 1.0)
			_rim_light.light_energy = 0.35
			_fill_light.light_color = Color(1.0, 0.72, 0.82)
			_fill_light.light_energy = 0.3

		LightingPreset.MIDDAY:
			_sky_mat.sky_top_color = Color(0.18, 0.48, 0.88)
			_sky_mat.sky_horizon_color = Color(0.72, 0.84, 0.95)
			_sky_mat.ground_bottom_color = Color(0.22, 0.24, 0.26)
			_sky_mat.ground_horizon_color = Color(0.55, 0.60, 0.65)
			_key_light.rotation_degrees = Vector3(-54.0, 35.0, 0.0)
			_key_light.light_color = Color(1.0, 0.97, 0.91)
			_key_light.light_energy = 1.5
			_rim_light.rotation_degrees = Vector3(-22.0, -145.0, 0.0)
			_rim_light.light_color = Color(0.75, 0.88, 1.0)
			_rim_light.light_energy = 0.25
			_fill_light.light_color = Color(0.95, 0.96, 1.0)
			_fill_light.light_energy = 0.15

		LightingPreset.STUDIO:
			_sky_mat.sky_top_color = Color(0.16, 0.17, 0.20)
			_sky_mat.sky_horizon_color = Color(0.28, 0.29, 0.33)
			_sky_mat.ground_bottom_color = Color(0.10, 0.10, 0.12)
			_sky_mat.ground_horizon_color = Color(0.22, 0.22, 0.25)
			_key_light.rotation_degrees = Vector3(-34.0, 42.0, 0.0)
			_key_light.light_color = Color(1.0, 0.96, 0.92)
			_key_light.light_energy = 1.05
			_rim_light.rotation_degrees = Vector3(-16.0, -150.0, 0.0)
			_rim_light.light_color = Color(0.92, 0.95, 1.0)
			_rim_light.light_energy = 0.8
			_fill_light.light_color = Color(0.86, 0.90, 1.0)
			_fill_light.light_energy = 0.25


# ==============================================================================
# HERO & CROWD MANAGEMENT
# ==============================================================================
func _spawn_hero() -> void:
	if _hero != null and is_instance_valid(_hero):
		_hero.queue_free()

	var profile := _create_current_hero_profile()
	_hero = HairDemoCharacter.new()
	_hero.name = "HeroCharacter"
	_characters_root.add_child(_hero)
	_hero.setup(
		profile,
		HairDemoCharacter.HEAD_IDS[_current_head_idx],
		SHIRT_COLORS[0],
		_current_motion_idx as HairDemoCharacter.MotionMode,
		0.0
	)
	_hero.hair_groom.rebuilt.connect(_sync_hero_sliders)
	_hero.hair_groom.enable_lod = _lod_enabled
	_hero.hair_groom.debug_shader_mode = _current_debug_mode
	_hero.hair_groom.show_guide_strands = _guides_visible
	_hero.hair_groom.show_eulerian_grid = _grid_visible
	_hero.set_colliders_visible(_colliders_visible)
	if _current_facial_idx > 0:
		_hero.set_facial_hair(_create_current_facial_profile())
	if _demo_hand != null and is_instance_valid(_demo_hand):
		_demo_hand.target_head_node = _hero.head_pivot


func _setup_demo_hand() -> void:
	_demo_hand = HairDemoHand.new()
	_demo_hand.name = "InteractiveDemoHand"
	_demo_hand.target_head_node = _hero.head_pivot if _hero else null
	add_child(_demo_hand)
	_demo_hand.set_colliders_visible(_colliders_visible)


func _select_hand_mode(idx: int) -> void:
	_hand_mode_idx = clampi(idx, 0, HairDemoHand.MODE_LABELS.size() - 1)
	if _hand_btn and _hand_btn.selected != _hand_mode_idx:
		_hand_btn.select(_hand_mode_idx)
	if _demo_hand:
		_demo_hand.target_head_node = _hero.head_pivot if _hero else null
		_demo_hand.mode = _hand_mode_idx as HairDemoHand.InteractionMode
	if _hand_mode_idx != HairDemoHand.InteractionMode.OFF and _crowd_tier_idx == 0:
		# Frame character's right-front 3/4 view so hand-through-hair interaction is crystal clear!
		_set_camera_view(Vector3(-0.04, 1.50, 0.0), -0.58, -0.05, 0.86)


func _create_current_hero_profile() -> StrandHairProfile:
	var cdef: Dictionary = COLOR_PRESETS[_current_color_idx]
	var p := StrandHairProfile.create_preset(
		_current_style_idx as StrandHairProfile.StylePreset,
		cdef.melanin,
		cdef.redness
	)
	p.dye_color = cdef.dye
	p.dye_blend = cdef.dye_blend
	if cdef.has("shadow"):
		p.stylized_shadow_tint = cdef.shadow
		p.stylized_deep_shadow_tint = cdef.deep
		p.stylized_tip_color = cdef.tip
		p.stylized_outline_color = cdef.ink
	return p


func _create_current_facial_profile() -> StrandHairProfile:
	if _current_facial_idx <= 0:
		return null
	var cdef: Dictionary = COLOR_PRESETS[_current_color_idx]
	var fp := StrandHairProfile.create_facial_preset(
		_current_facial_idx as StrandHairProfile.FacialStyle,
		cdef.melanin,
		cdef.redness
	)
	fp.dye_color = cdef.dye
	fp.dye_blend = cdef.dye_blend
	if cdef.has("shadow"):
		fp.stylized_shadow_tint = cdef.shadow
		fp.stylized_deep_shadow_tint = cdef.deep
		fp.stylized_tip_color = cdef.tip
		fp.stylized_outline_color = cdef.ink
	if _stylized_check and _stylized_check.button_pressed:
		fp.stylized_enabled = true
	return fp


func _exit_tree() -> void:
	if _crowd_task != -1:
		_crowd_request += 1
		WorkerThreadPool.wait_for_group_task_completion(_crowd_task)


func _set_crowd_tier(tier_idx: int) -> void:
	_crowd_tier_idx = clampi(tier_idx, 0, CROWD_TIER_COUNTS.size() - 1)
	if _crowd_btn and _crowd_btn.selected != _crowd_tier_idx:
		_crowd_btn.select(_crowd_tier_idx)

	_crowd_request += 1
	var request := _crowd_request
	for npc in _crowd_npcs:
		if is_instance_valid(npc):
			npc.queue_free()
	_crowd_npcs.clear()

	var total_target: int = CROWD_TIER_COUNTS[_crowd_tier_idx]
	if total_target <= 1:
		# Snap back to crisp hero close-up view
		_set_camera_view(Vector3(0.0, 1.50, 0.0), 0.42, -0.06, 0.92)
		return

	var extra_count := total_target - 1
	var crowd_layout: Array[Vector3] = []

	# Tiered plaza/street rows spanning LOD 0 (near) -> LOD 1 (mid) -> LOD 2 (far) -> LOD 3 (deep crowd)
	var row_specs := [
		{"z": -1.05, "cols": 4, "span": 4.8},
		{"z": -2.75, "cols": 5, "span": 6.8},
		{"z": -5.10, "cols": 6, "span": 9.4},
		{"z": -8.20, "cols": 7, "span": 12.2},
		{"z": -11.80, "cols": 8, "span": 15.0},
		{"z": -15.80, "cols": 9, "span": 17.8},
		{"z": -20.20, "cols": 10, "span": 20.5},
	]
	var rng := RandomNumberGenerator.new()
	rng.seed = 202606
	for r_i in range(row_specs.size()):
		if crowd_layout.size() >= extra_count:
			break
		var spec: Dictionary = row_specs[r_i]
		var cols: int = spec.cols
		var span: float = spec.span
		var z_base: float = spec.z
		for c_i in range(cols):
			if crowd_layout.size() >= extra_count:
				break
			var frac := 0.5 if cols == 1 else float(c_i) / float(cols - 1)
			var x := (frac - 0.5) * span + rng.randf_range(-0.28, 0.28)
			# Keep clear corridor straight behind Hero in row 0
			if r_i == 0 and absf(x) < 0.72:
				x += 0.95 if x >= 0.0 else -0.95
			var z := z_base + rng.randf_range(-0.42, 0.42)
			crowd_layout.append(Vector3(x, 0.0, z))

	var anime_crowd := (_current_style_idx >= 14)
	var jobs: Array[CrowdJob] = []
	for i in range(crowd_layout.size()):
		var head_idx := (i + 1) % HairDemoCharacter.HEAD_IDS.size()
		var npc_head_id := HairDemoCharacter.HEAD_IDS[head_idx]
		var style_idx := (14 + (i % 5)) if anime_crowd else ((i + 1) % 14)
		var col_idx := (7 + (i % 6)) if anime_crowd else (5 if npc_head_id == "senior_woman" and i % 2 == 0 else (i * 2 + 1) % 7)
		var cdef: Dictionary = COLOR_PRESETS[col_idx]
		var prof := StrandHairProfile.create_preset(
			style_idx as StrandHairProfile.StylePreset,
			cdef.melanin,
			cdef.redness
		)
		prof.dye_color = cdef.dye
		prof.dye_blend = cdef.dye_blend
		if cdef.has("shadow"):
			prof.stylized_shadow_tint = cdef.shadow
			prof.stylized_deep_shadow_tint = cdef.deep
			prof.stylized_tip_color = cdef.tip
			prof.stylized_outline_color = cdef.ink
		prof.groom_seed = 5000 + i * 137
		if not prof.stylized_chunk_mode:
			# Scale base guide/strand budgets sensibly for dense 32/50-NPC realistic crowds
			prof.guide_count = 96 if extra_count >= 30 else 128
			prof.limit_strands(8192 if extra_count >= 30 else 12288)

		HairDemoCharacter.apply_head_fit_to_profile(prof, npc_head_id)
		var job := CrowdJob.new()
		job.profile = prof
		job.head = npc_head_id
		# Give ~65% of male realistic crowd NPCs diverse facial hair (stubble, mustache, goatee, boxed, lumberjack!)
		if not anime_crowd and (npc_head_id == "male_young_adult" or npc_head_id == "male_mature_scan") and (i % 3 != 0):
			var f_choices := [1, 2, 4, 5, 7]
			var f_style: int = f_choices[i % f_choices.size()]
			var f_prof := StrandHairProfile.create_facial_preset(
				f_style as StrandHairProfile.FacialStyle,
				cdef.melanin,
				cdef.redness
			)
			f_prof.dye_color = cdef.dye
			f_prof.dye_blend = cdef.dye_blend
			f_prof.groom_seed = 8000 + i * 193
			if extra_count >= 30:
				f_prof.guide_count = mini(f_prof.guide_count, 96)
				f_prof.limit_strands(6144)
			HairDemoCharacter.apply_head_fit_to_profile(f_prof, npc_head_id)
			job.facial_profile = f_prof
		jobs.append(job)

	# Frame the Hero + Crowd cleanly based on crowd size
	if total_target >= 45:
		_set_camera_view(Vector3(0.0, 1.45, -7.2), 0.24, -0.24, 14.5)
	elif total_target >= 30:
		_set_camera_view(Vector3(0.0, 1.45, -5.0), 0.26, -0.22, 10.6)
	else:
		_set_camera_view(Vector3(0.0, 1.45, -2.5), 0.28, -0.18, 6.2)

	# Grooms are generated on worker threads, then one character is added per frame.
	_crowd_task = WorkerThreadPool.add_group_task(func(index: int) -> void:
		if request == _crowd_request: # skip the rest once another tier was chosen
			jobs[index].generate(), jobs.size())
	var task := _crowd_task
	while not WorkerThreadPool.is_group_task_completed(task):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_group_task_completion(task)
	if _crowd_task == task:
		_crowd_task = -1
	for i in range(jobs.size()):
		await get_tree().process_frame
		if request != _crowd_request:
			return
		var job := jobs[i]
		var npc := HairDemoCharacter.new()
		npc.name = "CrowdNPC_%02d" % (i + 1)
		npc.position = crowd_layout[i]
		npc.rotation.y = rng.randf_range(-0.55, 0.55)
		npc.is_crowd_npc = true
		npc.walk_origin = crowd_layout[i]
		npc.walk_radius = 0.42 if i >= 5 else 0.18
		npc.walk_speed = rng.randf_range(0.55, 1.05) * (1.0 if i % 2 == 0 else -1.0)
		_characters_root.add_child(npc)

		var mot := HairDemoCharacter.MotionMode.LOOK_AROUND if i % 3 == 0 else (
			HairDemoCharacter.MotionMode.JOG_BOUNCE if i % 4 == 0 else HairDemoCharacter.MotionMode.IDLE_BREATHE
		)
		npc.setup(
			job.profile,
			job.head,
			SHIRT_COLORS[i % SHIRT_COLORS.size()],
			mot,
			rng.randf() * TAU,
			job.data
		)
		npc.hair_groom.enable_lod = _lod_enabled
		npc.hair_groom.debug_shader_mode = _current_debug_mode
		npc.hair_groom.show_guide_strands = _guides_visible
		npc.hair_groom.show_eulerian_grid = _grid_visible
		npc.set_colliders_visible(_colliders_visible)
		if job.facial_profile != null:
			npc.set_facial_hair(job.facial_profile, job.facial_data)
		if i % 3 == 1:
			npc.set_headwear((1 + floori(i / 3.0) % (HairDemoHeadwear.NAMES.size() - 1)) as HairDemoHeadwear.Kind)
		_crowd_npcs.append(npc)


func _cycle_camera_view() -> void:
	_cam_preset_idx = (_cam_preset_idx + 1) % 4
	match _cam_preset_idx:
		0: _set_camera_view(Vector3(0.0, 1.50, 0.0), 0.42, -0.06, 0.92)  # 3/4 Front Hero
		1: _set_camera_view(Vector3(0.0, 1.46, -0.04), 1.45, -0.05, 0.96) # Profile Side (ideal for Ponytail!)
		2: _set_camera_view(Vector3(0.0, 1.46, -0.04), 2.75, -0.08, 0.98) # 3/4 Back View
		3: _set_camera_view(Vector3(0.0, 1.50, 0.0), -0.45, -0.04, 0.88) # Backlit Halo


func _set_camera_view(pivot: Vector3, yaw: float, pitch: float, dist: float) -> void:
	_cam_pivot = pivot
	_cam_yaw = yaw
	_cam_pitch = pitch
	_cam_dist = dist
	_update_camera_transform()


func _update_camera_transform() -> void:
	if _camera == null:
		return
	var offset := Vector3(
		sin(_cam_yaw) * cos(_cam_pitch),
		-sin(_cam_pitch),
		cos(_cam_yaw) * cos(_cam_pitch)
	) * _cam_dist
	_camera.global_position = _cam_pivot + offset
	_camera.look_at(_cam_pivot, Vector3.UP)


# ==============================================================================
# INTERACTIVE HUD & DIAGNOSTIC CONTROLS
# ==============================================================================
func _build_hud() -> void:
	_hud_layer = CanvasLayer.new()
	_hud_layer.name = "DemoHUD"
	add_child(_hud_layer)

	# Top-right compact telemetry card
	var stats_panel := PanelContainer.new()
	stats_panel.anchor_left = 1.0
	stats_panel.anchor_right = 1.0
	stats_panel.offset_left = -330
	stats_panel.offset_right = -14
	stats_panel.offset_top = 14
	stats_panel.offset_bottom = 175
	_style_panel(stats_panel)
	_hud_layer.add_child(stats_panel)

	var stats_margin := MarginContainer.new()
	stats_margin.add_theme_constant_override("margin_left", 12)
	stats_margin.add_theme_constant_override("margin_right", 12)
	stats_margin.add_theme_constant_override("margin_top", 10)
	stats_margin.add_theme_constant_override("margin_bottom", 10)
	stats_panel.add_child(stats_margin)

	_stats_label = Label.new()
	_stats_label.add_theme_font_size_override("font_size", 13)
	_stats_label.text = "Initializing GPU Hair..."
	stats_margin.add_child(_stats_label)

	# Left control drawer (compact & scrollable if window is short)
	_panel = PanelContainer.new()
	_panel.offset_left = 14
	_panel.offset_top = 14
	_panel.offset_right = 338
	_panel.anchor_bottom = 1.0
	_panel.offset_bottom = -14
	_style_panel(_panel)
	_hud_layer.add_child(_panel)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_panel.add_child(scroll)

	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.add_theme_constant_override("margin_left", 10)
	margin.add_theme_constant_override("margin_right", 10)
	margin.add_theme_constant_override("margin_top", 8)
	margin.add_theme_constant_override("margin_bottom", 8)
	scroll.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 4)
	margin.add_child(vbox)

	var title := Label.new()
	title.text = "Strand Hair"
	title.add_theme_font_size_override("font_size", 12)
	title.add_theme_color_override("font_color", Color(1.0, 0.78, 0.52))
	vbox.add_child(title)

	# Base Head, Hairstyle, Facial Hair, Hand Interactor & Crowd selectors
	_head_btn = _add_option_row(vbox, "Base Head [B]", HairDemoCharacter.HEAD_LABELS, _current_head_idx, _select_head)
	_style_btn = _add_option_row(vbox, "Hairstyle (←/→)", STYLE_NAMES, _current_style_idx, _select_style)
	_facial_btn = _add_option_row(vbox, "Facial Hair [N]", FACIAL_STYLE_NAMES, _current_facial_idx, _select_facial_style)
	_headwear_btn = _add_option_row(vbox, "Headwear [E]", HairDemoHeadwear.NAMES, _current_headwear_idx, _select_headwear)
	_color_btn = _add_option_row(vbox, "Hair Pigment", _get_color_names(), _current_color_idx, _select_color)
	_motion_btn = _add_option_row(vbox, "Motion [M]", MOTION_NAMES, _current_motion_idx, _select_motion)
	_hand_btn = _add_option_row(vbox, "Hand Brush [G]", HairDemoHand.MODE_LABELS, _hand_mode_idx, _select_hand_mode)
	_crowd_btn = _add_option_row(vbox, "Stress Tier [C]", CROWD_TIER_LABELS, _crowd_tier_idx, _set_crowd_tier)
	_light_btn = _add_option_row(vbox, "Lighting", ["Sunset, backlit", "Midday", "Studio"], _current_light_preset, _apply_lighting_preset)
	_debug_btn = _add_option_row(vbox, "Shader View [O]", DEBUG_VIEW_NAMES, 0, _select_debug_mode)

	# Wind slider
	var wind_res := _add_slider_row(vbox, "Wind Speed", 0.0, 14.0, 0.2, _hair_manager.wind_speed, func(v: float):
		_hair_manager.wind_speed = v
		_wind_val_label.text = "%.1f m/s" % v
	)
	_wind_slider = wind_res[0]
	_wind_val_label = wind_res[1]
	_wind_val_label.text = "%.1f m/s" % _hair_manager.wind_speed

	# Physics sliders
	var stiff_res := _add_slider_row(vbox, "Local Curl Stiff", 0.0, 0.95, 0.02, _hero.hair_groom.profile.local_shape_stiffness, func(v: float):
		if _hero and _hero.hair_groom and _hero.hair_groom.profile:
			_hero.hair_groom.profile.local_shape_stiffness = v
	)
	_stiff_slider = stiff_res[0]
	_stiff_val_label = stiff_res[1]

	var vol_res := _add_slider_row(vbox, "Volume Preserve", 0.0, 1.5, 0.05, _hero.hair_groom.profile.volume_preservation, func(v: float):
		if _hero and _hero.hair_groom and _hero.hair_groom.profile:
			_hero.hair_groom.profile.volume_preservation = v
	)
	_vol_slider = vol_res[0]
	_vol_val_label = vol_res[1]

	var mel_res := _add_slider_row(vbox, "Melanin", 0.0, 1.0, 0.01, _hero.hair_groom.profile.melanin, func(v: float):
		if _hero and _hero.hair_groom and _hero.hair_groom.profile:
			_hero.hair_groom.profile.melanin = v
			_hero.hair_groom.apply_shading_params()
		if _hero and _hero.facial_groom and is_instance_valid(_hero.facial_groom) and _hero.facial_groom.profile:
			_hero.facial_groom.profile.melanin = v
			_hero.facial_groom.apply_shading_params()
	)
	_melanin_slider = mel_res[0]
	_melanin_val_label = mel_res[1]

	var rough_res := _add_slider_row(vbox, "Fiber Roughness", 0.10, 0.75, 0.01, _hero.hair_groom.profile.roughness, func(v: float):
		if _hero and _hero.hair_groom and _hero.hair_groom.profile:
			_hero.hair_groom.profile.roughness = v
			_hero.hair_groom.apply_shading_params()
		if _hero and _hero.facial_groom and is_instance_valid(_hero.facial_groom) and _hero.facial_groom.profile:
			_hero.facial_groom.profile.roughness = clampf(v + 0.12, 0.10, 0.85)
			_hero.facial_groom.apply_shading_params()
	)
	_rough_slider = rough_res[0]
	_rough_val_label = rough_res[1]

	# Toggles
	_stylized_check = _add_check(vbox, "Stylized Cel + Angel Ring [T]", false, func(on: bool):
		if _hero and _hero.hair_groom and _hero.hair_groom.profile:
			_hero.hair_groom.profile.stylized_enabled = on
			_hero.hair_groom.apply_shading_params()
		if _hero and _hero.facial_groom and is_instance_valid(_hero.facial_groom) and _hero.facial_groom.profile:
			_hero.facial_groom.profile.stylized_enabled = on
			_hero.facial_groom.apply_shading_params()
	)
	_fan_check = _add_check(vbox, "Fan Blower [F]", false, func(on: bool):
		_wind_zone.enabled = on
		_wind_fan_visual.visible = on
	)
	_lod_check = _add_check(vbox, "Continuous Distance LOD", true, func(on: bool):
		_lod_enabled = on
		_apply_to_all_grooms(func(g: StrandHairGroom): g.enable_lod = on)
	)
	_col_check = _add_check(vbox, "Show Colliders [K]", false, func(on: bool):
		_colliders_visible = on
		if _hero: _hero.set_colliders_visible(on)
		if _demo_hand: _demo_hand.set_colliders_visible(on)
		for n in _crowd_npcs:
			if is_instance_valid(n): n.set_colliders_visible(on)
	)
	_guides_check = _add_check(vbox, "Show GPU Guides [U]", false, func(on: bool):
		_guides_visible = on
		_apply_to_all_grooms(func(g: StrandHairGroom): g.show_guide_strands = on)
	)
	_grid_check = _add_check(vbox, "Show Density Grid [I]", false, func(on: bool):
		_grid_visible = on
		_apply_to_all_grooms(func(g: StrandHairGroom): g.show_eulerian_grid = on)
	)

	# Quick camera buttons
	var cam_row := HBoxContainer.new()
	cam_row.add_theme_constant_override("separation", 6)
	vbox.add_child(cam_row)

	_add_view_button(cam_row, "Front", Vector3(0.0, 1.50, 0.0), 0.42, -0.06, 0.92)
	_add_view_button(cam_row, "Profile", Vector3(0.0, 1.46, -0.04), 1.45, -0.05, 0.96)
	_add_view_button(cam_row, "Back", Vector3(0.0, 1.46, -0.04), 2.75, -0.08, 0.98)
	_add_view_button(cam_row, "Wide", Vector3(0.0, 1.45, -2.5), 0.28, -0.18, 6.2)

	var hint := Label.new()
	hint.text = "←/→: Style | N: Beard | E: Headwear | Y: Anime | G: Hand | C: Crowd | P: Pause | H: UI"
	hint.add_theme_font_size_override("font_size", 10)
	hint.add_theme_color_override("font_color", Color(0.72, 0.74, 0.78))
	vbox.add_child(hint)


func _add_view_button(parent: Control, text: String, pivot: Vector3, yaw: float, pitch: float, dist: float) -> void:
	var button := Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_NONE
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.pressed.connect(_set_camera_view.bind(pivot, yaw, pitch, dist))
	parent.add_child(button)


func _select_head(idx: int) -> void:
	_current_head_idx = clampi(idx, 0, HairDemoCharacter.HEAD_IDS.size() - 1)
	if _head_btn and _head_btn.selected != _current_head_idx:
		_head_btn.select(_current_head_idx)
	if _hero:
		_hero.set_base_head(HairDemoCharacter.HEAD_IDS[_current_head_idx])


func _select_style(idx: int) -> void:
	_current_style_idx = clampi(idx, 0, STYLE_NAMES.size() - 1)
	if _style_btn and _style_btn.selected != _current_style_idx:
		_style_btn.select(_current_style_idx)
	if ANIME_STYLE_DEFAULT_COLOR.has(_current_style_idx):
		_current_color_idx = ANIME_STYLE_DEFAULT_COLOR[_current_style_idx]
		if _color_btn:
			_color_btn.select(_current_color_idx)
	elif _current_color_idx >= 7:
		# Returning to a realistic style -> switch back from anime neon to natural Chestnut Brown
		_current_color_idx = 1
		if _color_btn:
			_color_btn.select(_current_color_idx)
	if _hero and _hero.hair_groom:
		var prof := _create_current_hero_profile()
		HairDemoCharacter.apply_head_fit_to_profile(prof, _hero.head_id)
		_hero.hair_groom.set_profile(prof, true)
		if _stylized_check:
			_stylized_check.set_pressed_no_signal(prof.stylized_enabled)
		if prof.is_anime_preset() and _crowd_tier_idx == 0:
			# Step camera back slightly so giant spikes & floor-length twin-tails frame cleanly!
			var dist := 1.28 if prof.style_preset == StrandHairProfile.StylePreset.ANIME_TWIN_TAILS else 1.12
			_set_camera_view(Vector3(0.0, 1.48, 0.0), 0.36, -0.05, dist)


func _select_facial_style(idx: int) -> void:
	_current_facial_idx = clampi(idx, 0, FACIAL_STYLE_NAMES.size() - 1)
	if _facial_btn and _facial_btn.selected != _current_facial_idx:
		_facial_btn.select(_current_facial_idx)
	if _hero:
		_hero.set_facial_hair(_create_current_facial_profile())


func _select_headwear(idx: int) -> void:
	_current_headwear_idx = clampi(idx, 0, HairDemoHeadwear.NAMES.size() - 1)
	if _headwear_btn and _headwear_btn.selected != _current_headwear_idx:
		_headwear_btn.select(_current_headwear_idx)
	if _hero:
		_hero.set_headwear(_current_headwear_idx as HairDemoHeadwear.Kind)


func _select_color(idx: int) -> void:
	_current_color_idx = clampi(idx, 0, COLOR_PRESETS.size() - 1)
	if _color_btn and _color_btn.selected != _current_color_idx:
		_color_btn.select(_current_color_idx)
	var cdef: Dictionary = COLOR_PRESETS[_current_color_idx]
	for g in [_hero.hair_groom if _hero else null, _hero.facial_groom if _hero else null]:
		if g != null and is_instance_valid(g) and g.profile != null:
			var p: StrandHairProfile = g.profile
			p.melanin = cdef.melanin
			p.melanin_redness = cdef.redness
			p.dye_color = cdef.dye
			p.dye_blend = cdef.dye_blend
			if cdef.has("shadow"):
				p.stylized_shadow_tint = cdef.shadow
				p.stylized_deep_shadow_tint = cdef.deep
				p.stylized_tip_color = cdef.tip
				p.stylized_outline_color = cdef.ink
			g.apply_shading_params()
	_sync_hero_sliders()


func _select_motion(idx: int) -> void:
	_current_motion_idx = clampi(idx, 0, MOTION_NAMES.size() - 1)
	if _motion_btn and _motion_btn.selected != _current_motion_idx:
		_motion_btn.select(_current_motion_idx)
	if _hero:
		_hero.motion_mode = _current_motion_idx as HairDemoCharacter.MotionMode


func _select_debug_mode(mode: int) -> void:
	_current_debug_mode = clampi(mode, 0, DEBUG_VIEW_NAMES.size() - 1)
	if _debug_btn and _debug_btn.selected != _current_debug_mode:
		_debug_btn.select(_current_debug_mode)
	_apply_to_all_grooms(func(g: StrandHairGroom): g.debug_shader_mode = _current_debug_mode)


func _sync_hero_sliders() -> void:
	if _hero == null or _hero.hair_groom == null or _hero.hair_groom.profile == null:
		return
	var p := _hero.hair_groom.profile
	if _stiff_slider: _stiff_slider.set_value_no_signal(p.local_shape_stiffness)
	if _stiff_val_label: _stiff_val_label.text = "%.2f" % p.local_shape_stiffness
	if _vol_slider: _vol_slider.set_value_no_signal(p.volume_preservation)
	if _vol_val_label: _vol_val_label.text = "%.2f" % p.volume_preservation
	if _melanin_slider: _melanin_slider.set_value_no_signal(p.melanin)
	if _melanin_val_label: _melanin_val_label.text = "%.2f" % p.melanin
	if _rough_slider: _rough_slider.set_value_no_signal(p.roughness)
	if _rough_val_label: _rough_val_label.text = "%.2f" % p.roughness


func _apply_to_all_grooms(cb: Callable) -> void:
	if _hero and is_instance_valid(_hero):
		if _hero.hair_groom and is_instance_valid(_hero.hair_groom):
			cb.call(_hero.hair_groom)
		if _hero.facial_groom and is_instance_valid(_hero.facial_groom):
			cb.call(_hero.facial_groom)
	for n in _crowd_npcs:
		if is_instance_valid(n):
			if n.hair_groom and is_instance_valid(n.hair_groom):
				cb.call(n.hair_groom)
			if n.facial_groom and is_instance_valid(n.facial_groom):
				cb.call(n.facial_groom)


func _update_stats_hud() -> void:
	if _stats_label == null or _hair_manager == null:
		return
	var fps := Engine.get_frames_per_second()
	var frame_ms := 1000.0 / maxf(float(fps), 1.0)
	var st := _hair_manager.get_aggregate_stats()
	var lc: Array = st.lod_counts
	_stats_label.text = (
		"FPS: %d  (%.2f ms)\n" % [fps, frame_ms]
		+ "Active Actors: %d  (1 GPU Batch)\n" % st.actors
		+ "Simulated Guides: %d  (16 CVs each)\n" % st.guide_strands
		+ "Rendered Strands: %d\n" % st.render_strands
		+ "Hair Triangles: %s\n" % _fmt_int(st.triangles)
		+ "Eulerian Grids: %d / %d\n" % [st.active_grids, StrandHairManager.MAX_GRID_SLOTS]
		+ "LOD Tiers [L0/L1/L2/L3]: %d / %d / %d / %d" % [lc[0], lc[1], lc[2], lc[3]]
	)


static func _fmt_int(v: int) -> String:
	var s := str(v)
	var out := ""
	var n := s.length()
	for i in range(n):
		if i > 0 and (n - i) % 3 == 0:
			out += ","
		out += s[i]
	return out


static func _get_color_names() -> Array[String]:
	var names: Array[String] = []
	for c in COLOR_PRESETS:
		names.append(c.name)
	return names


static func _style_panel(p: PanelContainer) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.07, 0.08, 0.11, 0.80)
	sb.border_color = Color(1.0, 1.0, 1.0, 0.12)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(8)
	p.add_theme_stylebox_override("panel", sb)


static func _add_option_row(parent: VBoxContainer, label_txt: String, items: Array, initial: int, on_sel: Callable) -> OptionButton:
	var hbox := HBoxContainer.new()
	parent.add_child(hbox)
	var lbl := Label.new()
	lbl.text = label_txt
	lbl.custom_minimum_size.x = 112
	lbl.add_theme_font_size_override("font_size", 12)
	hbox.add_child(lbl)
	var opt := OptionButton.new()
	opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for it in items:
		opt.add_item(str(it))
	opt.select(initial)
	opt.item_selected.connect(on_sel)
	opt.focus_mode = Control.FOCUS_NONE
	hbox.add_child(opt)
	return opt


static func _add_slider_row(parent: VBoxContainer, label_txt: String, min_v: float, max_v: float, step_v: float, init_v: float, on_chg: Callable) -> Array:
	var hbox := HBoxContainer.new()
	parent.add_child(hbox)
	var lbl := Label.new()
	lbl.text = label_txt
	lbl.custom_minimum_size.x = 104
	lbl.add_theme_font_size_override("font_size", 12)
	hbox.add_child(lbl)
	var sld := HSlider.new()
	sld.min_value = min_v
	sld.max_value = max_v
	sld.step = step_v
	sld.value = init_v
	sld.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sld.focus_mode = Control.FOCUS_NONE
	hbox.add_child(sld)
	var vlbl := Label.new()
	vlbl.custom_minimum_size.x = 46
	vlbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	vlbl.add_theme_font_size_override("font_size", 11)
	vlbl.text = "%.2f" % init_v
	hbox.add_child(vlbl)
	sld.value_changed.connect(func(v: float):
		vlbl.text = "%.2f" % v
		on_chg.call(v)
	)
	return [sld, vlbl]


static func _add_check(parent: VBoxContainer, txt: String, init_v: bool, on_tog: Callable) -> CheckButton:
	var cb := CheckButton.new()
	cb.text = txt
	cb.button_pressed = init_v
	cb.add_theme_font_size_override("font_size", 12)
	cb.focus_mode = Control.FOCUS_NONE
	cb.toggled.connect(on_tog)
	parent.add_child(cb)
	return cb
