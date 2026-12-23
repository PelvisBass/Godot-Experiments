class_name BottleDemoController
extends Node3D
## Interactive Studio Testbench for the Volumetric Bottle Liquid System.
## Features:
##   - Hero bottle with interactive LMB Grab/Move/Shake, Q/E or slider Tilt (-180..+180 deg),
##     live Fill/Foam/Bubble/Viscosity sliders, Auto-Rock demo, and Jolt RigidBody3D Drop/Roll!
##   - 5 companion preset bottles across all 4 procedural shapes (Beer, Wine, Potion Flask, Decanter)
##     on a backlit wooden bar & refraction-test backdrop so Beer-Lambert absorption, meniscus,
##     rising bubbles, foam head & exact volume conservation are immediately verifiable.

const PRESET_NAMES: Array[String] = [
	"Craft beer",
	"Red wine",
	"Aged whiskey",
	"Lime soda",
	"Glowing elixir",
	"Thick honey",
]

const SHAPE_NAMES: Array[String] = [
	"Wine bottle",
	"Beer bottle",
	"Potion flask",
	"Whiskey decanter",
]

var camera: Camera3D = null
var hero_holder: Node3D = null
var hero_bottle: BottleLiquidController = null
var _companion_bottles: Array[BottleLiquidController] = []
var _physics_bottles: Array[RigidBody3D] = []

# Orbit camera state
var _cam_target: Vector3 = Vector3(0.0, 0.145, 0.10)
var _cam_yaw: float = 0.0
var _cam_pitch: float = -0.20
var _cam_dist: float = 0.62
var _rmb_dragging: bool = false

# Interactive grab & tilt state for the hero bottle
var _lmb_grabbing: bool = false
var _hero_rest_pos: Vector3 = Vector3(0.0, 0.16, 0.10)
var _hero_target_pos: Vector3 = Vector3(0.0, 0.16, 0.10)
var _hero_tilt_deg: float = 0.0
var _hero_spin_deg: float = 0.0
var _auto_rock: bool = false
var _auto_rock_time: float = 0.0
var _lineup_view: bool = false

var _active_preset_idx: int = int(BottleLiquidProfile.FluidPreset.CRAFT_BEER)
var _active_shape_idx: int = int(BottleMeshGenerator.BottleShape.BEER_BOTTLE)

# HUD references
var _slab: DemoSlab = null
var _preset_btn: DemoChoice = null
var _shape_btn: DemoChoice = null
var _fill_slider: DemoSlider = null
var _tilt_slider: DemoSlider = null
var _foam_slider: DemoSlider = null
var _bubble_slider: DemoSlider = null
var _visc_slider: DemoSlider = null
var _rock_check: DemoSwitch = null
var _lineup_button: DemoButton = null


func _ready() -> void:
	_setup_studio_environment()
	_setup_bar_and_backdrop()
	_setup_hero_and_companions()
	_setup_camera()
	_setup_hud()
	_apply_hero_preset(BottleLiquidProfile.FluidPreset.CRAFT_BEER)


func _setup_studio_environment() -> void:
	var world_env := WorldEnvironment.new()
	world_env.name = "StudioEnvironment"
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY

	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.14, 0.19, 0.28)
	sky_mat.sky_horizon_color = Color(0.36, 0.32, 0.28)
	sky_mat.ground_bottom_color = Color(0.08, 0.06, 0.05)
	sky_mat.ground_horizon_color = Color(0.24, 0.20, 0.16)
	sky_mat.energy_multiplier = 1.15
	sky.sky_material = sky_mat
	env.sky = sky

	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 0.72
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.02
	env.ssao_enabled = true
	env.ssao_radius = 0.18
	env.ssao_intensity = 0.65
	env.glow_enabled = true
	env.glow_intensity = 0.25
	env.glow_bloom = 0.04
	env.glow_hdr_threshold = 1.85
	world_env.environment = env
	add_child(world_env)

	# Warm studio key light (front-right-above)
	var key_light := DirectionalLight3D.new()
	key_light.name = "StudioKeyLight"
	key_light.light_color = Color(1.0, 0.94, 0.86)
	key_light.light_energy = 1.45
	key_light.shadow_enabled = true
	key_light.directional_shadow_max_distance = 6.0
	add_child(key_light)
	key_light.look_at_from_position(Vector3(1.6, 2.2, 1.4), Vector3.ZERO, Vector3.UP)

	# Soft elevated warm fill light (no point-blank wall hotspot!)
	var back_light := OmniLight3D.new()
	back_light.name = "WarmFillLight"
	back_light.position = Vector3(0.35, 0.72, 0.35)
	back_light.light_color = Color(1.0, 0.88, 0.70)
	back_light.light_energy = 0.75
	back_light.omni_range = 3.5
	add_child(back_light)

	# Cool studio rim light on left for crisp glass Fresnel specular streaks
	var rim_light := OmniLight3D.new()
	rim_light.name = "CoolRimLight"
	rim_light.position = Vector3(-0.85, 0.52, 0.28)
	rim_light.light_color = Color(0.72, 0.88, 1.0)
	rim_light.light_energy = 0.85
	rim_light.omni_range = 3.5
	add_child(rim_light)


func _setup_bar_and_backdrop() -> void:
	# 1. Warm polished dark oak bar counter with Jolt static collision
	var bar_body := StaticBody3D.new()
	bar_body.name = "OakBarTable"
	add_child(bar_body)

	var bar_mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(2.4, 0.08, 1.2)
	bar_mesh.mesh = box
	bar_mesh.position = Vector3(0.0, -0.04, 0.0)

	var wood_mat := StandardMaterial3D.new()
	wood_mat.albedo_texture = _make_wood_texture()
	wood_mat.uv1_scale = Vector3(3.0, 2.0, 1.0)
	wood_mat.roughness = 0.36
	wood_mat.metallic = 0.02
	bar_mesh.material_override = wood_mat
	bar_body.add_child(bar_mesh)

	var col := CollisionShape3D.new()
	var col_box := BoxShape3D.new()
	col_box.size = box.size
	col.shape = col_box
	col.position = bar_mesh.position
	bar_body.add_child(col)

	# Invisible rear & side safety bumpers so tossed physics bottles stay on the bar
	for wall_cfg in [
		{"pos": Vector3(0.0, 0.45, -0.52), "size": Vector3(2.4, 0.9, 0.06)},
		{"pos": Vector3(-1.15, 0.45, 0.0), "size": Vector3(0.06, 0.9, 1.2)},
		{"pos": Vector3(1.15, 0.45, 0.0), "size": Vector3(0.06, 0.9, 1.2)},
	]:
		var wc := CollisionShape3D.new()
		var ws := BoxShape3D.new()
		ws.size = wall_cfg["size"]
		wc.shape = ws
		wc.position = wall_cfg["pos"]
		bar_body.add_child(wc)

	# 2. High-contrast warm brick/tile refraction backdrop behind the bar!
	#    (Makes screen-space liquid refraction & curved bottle magnification unmistakably visible!)
	var back_wall := MeshInstance3D.new()
	back_wall.name = "RefractionBackdropWall"
	var wall_m := BoxMesh.new()
	wall_m.size = Vector3(2.8, 1.4, 0.06)
	back_wall.mesh = wall_m
	back_wall.position = Vector3(0.0, 0.62, -0.58)

	var wall_mat := StandardMaterial3D.new()
	wall_mat.albedo_texture = _make_refraction_tile_texture()
	wall_mat.uv1_scale = Vector3(7.0, 3.5, 1.0)
	wall_mat.roughness = 0.68
	back_wall.material_override = wall_mat
	add_child(back_wall)

	# 3. Frosted light panel behind the shelf, as in a real bar: it shows the liquids' true colour,
	#    because what you see through a bottle is mostly what is behind it.
	var panel := MeshInstance3D.new()
	panel.name = "BackLightPanel"
	var quad := QuadMesh.new()
	quad.size = Vector2(1.9, 0.30)
	panel.mesh = quad
	panel.position = Vector3(0.09, 0.17, -0.545)
	var panel_mat := StandardMaterial3D.new()
	panel_mat.albedo_color = Color(0.05, 0.05, 0.05)
	panel_mat.emission_enabled = true
	panel_mat.emission = Color(1.0, 0.90, 0.74)
	panel_mat.emission_energy_multiplier = 0.42
	panel.material_override = panel_mat
	add_child(panel)
	var panel_light := OmniLight3D.new()
	panel_light.position = Vector3(0.09, 0.20, -0.42)
	panel_light.light_color = Color(1.0, 0.90, 0.74)
	panel_light.light_energy = 0.30
	panel_light.light_specular = 0.0
	panel_light.omni_range = 1.2
	add_child(panel_light)


func _setup_hero_and_companions() -> void:
	# Center Interactive Hero Bottle (elevated slightly on hold or resting cleanly on bar)
	hero_holder = Node3D.new()
	hero_holder.name = "HeroBottleHolder"
	add_child(hero_holder)

	hero_bottle = BottleLiquidController.new()
	hero_bottle.name = "HeroBottle"
	hero_bottle.bottle_shape = BottleMeshGenerator.BottleShape.BEER_BOTTLE
	hero_bottle.profile = BottleLiquidProfile.create_preset(BottleLiquidProfile.FluidPreset.CRAFT_BEER)
	hero_bottle.fill_ratio = 0.65
	hero_holder.add_child(hero_bottle)

	_hero_rest_pos = Vector3(0.0, hero_bottle.get_foot_offset(), 0.14)
	_hero_target_pos = _hero_rest_pos
	hero_holder.position = _hero_rest_pos

	# 5 Companion Bottles lined up on the rear shelf showing all fluid types & bottle shapes!
	var lineup: Array[Dictionary] = [
		{
			"name": "WineBottleCompanion",
			"pos": Vector3(-0.36, 0.0, -0.18),
			"shape": BottleMeshGenerator.BottleShape.WINE_BOTTLE,
			"preset": BottleLiquidProfile.FluidPreset.RED_WINE,
			"fill": 0.62,
		},
		{
			"name": "WhiskeyCompanion",
			"pos": Vector3(-0.18, 0.0, -0.22),
			"shape": BottleMeshGenerator.BottleShape.WHISKEY_DECANTER,
			"preset": BottleLiquidProfile.FluidPreset.AGED_WHISKEY,
			"fill": 0.54,
		},
		{
			"name": "SodaCompanion",
			"pos": Vector3(0.18, 0.0, -0.22),
			"shape": BottleMeshGenerator.BottleShape.BEER_BOTTLE,
			"preset": BottleLiquidProfile.FluidPreset.SPARKLING_SODA,
			"fill": 0.74,
		},
		{
			"name": "ElixirCompanion",
			"pos": Vector3(0.36, 0.0, -0.18),
			"shape": BottleMeshGenerator.BottleShape.POTION_FLASK,
			"preset": BottleLiquidProfile.FluidPreset.MANA_POTION,
			"fill": 0.68,
		},
		{
			"name": "HoneyCompanion",
			"pos": Vector3(0.54, 0.0, -0.12),
			"shape": BottleMeshGenerator.BottleShape.WHISKEY_DECANTER,
			"preset": BottleLiquidProfile.FluidPreset.GOLDEN_HONEY,
			"fill": 0.58,
		},
	]

	for cfg in lineup:
		var b := BottleLiquidController.new()
		b.name = str(cfg["name"])
		b.bottle_shape = cfg["shape"] as BottleMeshGenerator.BottleShape
		b.profile = BottleLiquidProfile.create_preset(cfg["preset"] as BottleLiquidProfile.FluidPreset)
		b.fill_ratio = float(cfg["fill"])
		add_child(b)
		var p: Vector3 = cfg["pos"]
		b.position = Vector3(p.x, b.get_foot_offset(), p.z)
		_companion_bottles.append(b)


func _setup_camera() -> void:
	camera = Camera3D.new()
	camera.name = "StudioCamera"
	camera.fov = 42.0
	camera.near = 0.02
	camera.far = 40.0
	add_child(camera)
	camera.make_current()
	_update_camera_transform()


func _update_camera_transform() -> void:
	if camera == null:
		return
	var offset := Vector3(
		sin(_cam_yaw) * cos(_cam_pitch),
		-sin(_cam_pitch),
		cos(_cam_yaw) * cos(_cam_pitch)
	) * _cam_dist
	camera.global_position = _cam_target + offset
	camera.look_at(_cam_target, Vector3.UP)


func _apply_hero_preset(preset: BottleLiquidProfile.FluidPreset) -> void:
	_active_preset_idx = int(preset)
	var prof := BottleLiquidProfile.create_preset(preset)
	if hero_bottle != null:
		hero_bottle.apply_profile(prof)
	if _preset_btn != null:
		_preset_btn.selected = _active_preset_idx
	_sync_sliders_from_profile(prof)


func _apply_hero_shape(shape: BottleMeshGenerator.BottleShape) -> void:
	_active_shape_idx = int(shape)
	if hero_bottle != null:
		hero_bottle.rebuild_bottle(shape)
		_hero_rest_pos.y = hero_bottle.get_foot_offset()
		if not _lmb_grabbing:
			_hero_target_pos = _hero_rest_pos
	if _shape_btn != null:
		_shape_btn.selected = _active_shape_idx


func _sync_sliders_from_profile(prof: BottleLiquidProfile) -> void:
	if prof == null:
		return
	if _foam_slider != null:
		_foam_slider.show_value(prof.base_foam_thickness * 1000.0)
	if _bubble_slider != null:
		_bubble_slider.show_value(prof.bubble_density)
	if _visc_slider != null:
		_visc_slider.show_value(prof.viscosity)


func _spawn_physics_drop_bottle() -> void:
	# Spawns a full Jolt RigidBody3D bottle that tumbles, bounces, and rolls across the oak bar!
	var rb := RigidBody3D.new()
	rb.name = "PhysicsDropBottle"
	rb.mass = 0.85
	rb.linear_damp = 0.25
	rb.angular_damp = 0.35
	rb.position = Vector3(randf_range(-0.22, 0.22), 0.62, randf_range(0.02, 0.24))
	rb.rotation = Vector3(randf_range(-0.6, 0.6), randf_range(0.0, TAU), randf_range(-0.6, 0.6))

	var b := BottleLiquidController.new()
	b.bottle_shape = _active_shape_idx as BottleMeshGenerator.BottleShape
	b.profile = hero_bottle.profile.duplicate() if (hero_bottle != null and hero_bottle.profile != null) else BottleLiquidProfile.create_preset(BottleLiquidProfile.FluidPreset.CRAFT_BEER)
	b.fill_ratio = hero_bottle.fill_ratio if hero_bottle != null else 0.65
	rb.add_child(b)

	var dims := b.get_outer_dimensions()
	var col := CollisionShape3D.new()
	var cyl := CylinderShape3D.new()
	cyl.radius = dims.x * 0.92
	cyl.height = dims.y
	col.shape = cyl
	rb.add_child(col)

	add_child(rb)
	rb.apply_central_impulse(Vector3(randf_range(-0.5, 0.5), 0.15, randf_range(-0.2, 0.2)))
	rb.apply_torque_impulse(Vector3(randf_range(-0.08, 0.08), randf_range(-0.06, 0.06), randf_range(-0.08, 0.08)))
	_physics_bottles.append(rb)
	while _physics_bottles.size() > 5:
		var old: RigidBody3D = _physics_bottles.pop_front()
		if is_instance_valid(old):
			old.queue_free()


func _reset_hero_and_clear() -> void:
	_auto_rock = false
	if _rock_check != null:
		_rock_check.set_pressed_no_signal(false)
	_hero_tilt_deg = 0.0
	_hero_spin_deg = 0.0
	_hero_target_pos = _hero_rest_pos
	if _tilt_slider != null:
		_tilt_slider.show_value(0.0)
	for rb in _physics_bottles:
		if is_instance_valid(rb):
			rb.queue_free()
	_physics_bottles.clear()


func _set_lineup_camera(lineup: bool) -> void:
	_lineup_view = lineup
	if lineup:
		_cam_target = Vector3(0.08, 0.17, -0.08)
		_cam_yaw = 0.06
		_cam_pitch = -0.22
		_cam_dist = 1.18
	else:
		_cam_target = Vector3(0.0, 0.18, 0.12)
		_cam_yaw = 0.0
		_cam_pitch = -0.22
		_cam_dist = 0.52
	_update_camera_transform()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			_rmb_dragging = mb.pressed
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			_lmb_grabbing = mb.pressed
			if _lmb_grabbing:
				_auto_rock = false
				if _rock_check != null:
					_rock_check.set_pressed_no_signal(false)
				_update_grab_target(mb.position)
			else:
				_hero_target_pos = _hero_rest_pos
		elif mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_cam_dist = maxf(0.28, _cam_dist * 0.88)
			_update_camera_transform()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_cam_dist = minf(1.85, _cam_dist * 1.12)
			_update_camera_transform()

	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _rmb_dragging:
			_cam_yaw -= mm.relative.x * 0.006
			_cam_pitch = clampf(_cam_pitch - mm.relative.y * 0.006, -1.25, 0.35)
			_update_camera_transform()
		elif _lmb_grabbing:
			_update_grab_target(mm.position)

	elif event is InputEventKey and event.pressed and not event.echo:
		var key := (event as InputEventKey).keycode
		match key:
			KEY_1: _apply_hero_preset(BottleLiquidProfile.FluidPreset.CRAFT_BEER)
			KEY_2: _apply_hero_preset(BottleLiquidProfile.FluidPreset.RED_WINE)
			KEY_3: _apply_hero_preset(BottleLiquidProfile.FluidPreset.AGED_WHISKEY)
			KEY_4: _apply_hero_preset(BottleLiquidProfile.FluidPreset.SPARKLING_SODA)
			KEY_5: _apply_hero_preset(BottleLiquidProfile.FluidPreset.MANA_POTION)
			KEY_6: _apply_hero_preset(BottleLiquidProfile.FluidPreset.GOLDEN_HONEY)
			KEY_SPACE:
				_shake()
			KEY_F:
				_spawn_physics_drop_bottle()
			KEY_R:
				_reset_hero_and_clear()
			KEY_V:
				_set_lineup_camera(not _lineup_view)
			KEY_B:
				_auto_rock = not _auto_rock
				if _rock_check != null:
					_rock_check.set_pressed_no_signal(_auto_rock)


func _update_grab_target(screen_pos: Vector2) -> void:
	if camera == null:
		return
	var ray_o := camera.project_ray_origin(screen_pos)
	var ray_d := camera.project_ray_normal(screen_pos)
	# Intersect a camera-facing plane passing through the hero bottle's rest position
	var plane_n := -camera.global_transform.basis.z
	var denom := ray_d.dot(plane_n)
	if absf(denom) < 1e-4:
		return
	var t := (_hero_rest_pos - ray_o).dot(plane_n) / denom
	if t > 0.05 and t < 3.0:
		var hit := ray_o + ray_d * t
		hit.x = clampf(hit.x, -0.45, 0.45)
		hit.y = clampf(hit.y, _hero_rest_pos.y + 0.02, 0.52)
		hit.z = clampf(hit.z, -0.05, 0.34)
		_hero_target_pos = hit


func _process(delta: float) -> void:
	# Smooth keyboard tilting (Q / E) & spinning (A / D)
	var tilt_input := 0.0
	if Input.is_key_pressed(KEY_Q):
		tilt_input += 1.0
	if Input.is_key_pressed(KEY_E):
		tilt_input -= 1.0
	if absf(tilt_input) > 0.01:
		_auto_rock = false
		if _rock_check != null:
			_rock_check.set_pressed_no_signal(false)
		_hero_tilt_deg = clampf(_hero_tilt_deg + tilt_input * 95.0 * delta, -180.0, 180.0)
		if _tilt_slider != null:
			_tilt_slider.show_value(_hero_tilt_deg)

	if Input.is_key_pressed(KEY_A):
		_hero_spin_deg += 180.0 * delta
	if Input.is_key_pressed(KEY_D):
		_hero_spin_deg -= 180.0 * delta

	if _auto_rock:
		_auto_rock_time += delta
		_hero_tilt_deg = sin(_auto_rock_time * 1.9) * 78.0
		_hero_target_pos = _hero_rest_pos + Vector3(sin(_auto_rock_time * 1.9) * 0.11, 0.08 + absf(sin(_auto_rock_time * 1.9)) * 0.05, 0.0)
		if _tilt_slider != null:
			_tilt_slider.show_value(_hero_tilt_deg)

	# Elevate bottle slightly when tilted past 20 deg so it never clips through the oak tabletop!
	var eff_target := _hero_target_pos
	var tilt_rad := deg_to_rad(_hero_tilt_deg)
	if not _lmb_grabbing and not _auto_rock:
		var lift := absf(sin(tilt_rad)) * 0.08 + maxf(0.0, -cos(tilt_rad)) * 0.04
		eff_target.y = _hero_rest_pos.y + lift

	if hero_holder != null:
		var follow_spd := 22.0 if _lmb_grabbing else 12.0
		hero_holder.position = hero_holder.position.lerp(eff_target, clampf(delta * follow_spd, 0.0, 1.0))
		var target_basis := Basis(Vector3.FORWARD, tilt_rad) * Basis(Vector3.UP, deg_to_rad(_hero_spin_deg))
		hero_holder.transform.basis = hero_holder.transform.basis.slerp(target_basis, clampf(delta * 14.0, 0.0, 1.0))


func _update_hud() -> void:
	if hero_bottle == null:
		return
	_slab.stat("Surface tilt", "%.1f°" % rad_to_deg(atan(hero_bottle.slosh_tilt.length())))
	_slab.stat("Shaken up", "%.0f%%" % (hero_bottle.agitation * 100.0))
	_slab.stat("Foam", "%.0f mm" % (hero_bottle.get_foam_thickness() * 1000.0))
	_lineup_button.active = _lineup_view


# ==============================================================================
# PROCEDURAL BAR WOOD & REFRACTION-TEST BACKDROP TEXTURES
# ==============================================================================
func _make_wood_texture() -> ImageTexture:
	var img := Image.create(256, 256, false, Image.FORMAT_RGB8)
	for y in range(256):
		for x in range(256):
			var u := float(x) / 256.0
			var v := float(y) / 256.0
			var grain := sin(v * 64.0 + sin(u * 12.0) * 2.5) * 0.5 + 0.5
			var fine := sin(v * 210.0 + u * 8.0) * 0.5 + 0.5
			var plank := 0.85 + 0.15 * float((y >> 6) % 2)
			var seam := 0.45 if (y % 64 == 0) else 1.0
			var shade := (0.68 + 0.24 * grain + 0.08 * fine) * plank * seam
			img.set_pixel(x, y, Color(0.24 * shade, 0.15 * shade, 0.09 * shade))
	return ImageTexture.create_from_image(img)


func _make_refraction_tile_texture() -> ImageTexture:
	# Warm pub subway tile / geometric brass-grid wall makes liquid refraction super readable!
	var img := Image.create(256, 256, false, Image.FORMAT_RGB8)
	for y in range(256):
		for x in range(256):
			var row := y >> 5
			var shift := (row % 2) * 32
			var bx := (x + shift) % 64
			var by := y % 32
			var is_grout := (bx < 3 or by < 3)
			if is_grout:
				img.set_pixel(x, y, Color(0.11, 0.09, 0.08))
			else:
				var tone := 0.88 + 0.12 * sin(float(row * 7 + ((x + shift) >> 6) * 13))
				var bevel := 1.0
				if bx < 6 or by < 6:
					bevel = 1.08
				elif bx > 60 or by > 28:
					bevel = 0.88
				var col := Color(0.42 * tone * bevel, 0.34 * tone * bevel, 0.27 * tone * bevel)
				# Subtle warm gold horizontal accent band every 4th row
				if row % 4 == 2:
					col = Color(0.56 * tone * bevel, 0.42 * tone * bevel, 0.22 * tone * bevel)
				img.set_pixel(x, y, col)
	return ImageTexture.create_from_image(img)


# ==============================================================================
# SLEEK NON-BLOCKING HUD (ALL CONTROLS FOCUS_NONE!)
# ==============================================================================
func _setup_hud() -> void:
	var panel := DemoPanel.new()
	add_child(panel)
	_slab = panel.add_slab("Bottle liquid")
	_slab.stats(["Surface tilt", "Shaken up", "Foam"])
	_preset_btn = _slab.choice("1 – 6", "Drink", PRESET_NAMES, _active_preset_idx,
		func(idx: int) -> void: _apply_hero_preset(idx as BottleLiquidProfile.FluidPreset))
	_shape_btn = _slab.choice("", "Bottle", SHAPE_NAMES, _active_shape_idx,
		func(idx: int) -> void: _apply_hero_shape(idx as BottleMeshGenerator.BottleShape))
	_fill_slider = _slab.slider("Fill", DemoSlider.new(0.0, 1.0, 0.01, 0.65, "%.0f%%", 100.0), func(v: float) -> void:
		if hero_bottle != null:
			hero_bottle.set_fill_ratio(v)
	)
	_tilt_slider = _slab.slider("Tilt", DemoSlider.new(-180.0, 180.0, 1.0, 0.0, "%.0f°"), func(v: float) -> void:
		_auto_rock = false
		_rock_check.set_pressed_no_signal(false)
		_hero_tilt_deg = v
	)
	_foam_slider = _slab.slider("Foam", DemoSlider.new(0.0, 80.0, 1.0, 24.0, "%.0f mm"), func(v: float) -> void:
		if hero_bottle != null and hero_bottle.profile != null:
			hero_bottle.profile.base_foam_thickness = v * 0.001
			hero_bottle.apply_profile(hero_bottle.profile)
	)
	_bubble_slider = _slab.slider("Bubbles", DemoSlider.new(0.0, 1.2, 0.02, 0.88, "%.0f%%", 100.0), func(v: float) -> void:
		if hero_bottle != null and hero_bottle.profile != null:
			hero_bottle.profile.bubble_density = v
			hero_bottle.apply_profile(hero_bottle.profile)
	)
	_visc_slider = _slab.slider("Thickness", DemoSlider.new(0.05, 0.95, 0.01, 0.22), func(v: float) -> void:
		if hero_bottle != null and hero_bottle.profile != null:
			hero_bottle.profile.viscosity = v
	)
	_rock_check = _slab.switches(1, [["B", "Rock by itself", false, func(on: bool) -> void: _auto_rock = on]])[0]
	_lineup_button = _slab.buttons(2, [
		["V", "All bottles", func() -> void: _set_lineup_camera(not _lineup_view)], ["Space", "Shake", _shake],
		["F", "Drop a bottle", _spawn_physics_drop_bottle], ["R", "Reset", _reset_hero_and_clear],
	])[0]
	_slab.keys([["Left drag", "Hold and shake"], ["Right drag", "Orbit"], ["Q  E", "Tilt"], ["A  D", "Spin"], ["Wheel", "Zoom"]])
	panel.refresh.connect(_update_hud)


func _shake() -> void:
	if hero_bottle != null:
		hero_bottle.trigger_shake_impulse(1.15)
	for bottle: BottleLiquidController in _companion_bottles:
		if is_instance_valid(bottle):
			bottle.trigger_shake_impulse(0.85)
