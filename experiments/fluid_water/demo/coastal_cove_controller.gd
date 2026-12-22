extends Node3D

## Coastal cove, Mountain River, Waterfall & Sandy/Rocky Beach.
## One 384 x 384 shallow-water domain (40 x 40 m) with airborne water and an open sea around it,
## with Flather open-sea radiation boundary, dynamic shore wetness memory,
## soft refracted underwater caustics, rain ripples, and buoyant Jolt rigid bodies.

@export var domain_path: NodePath = NodePath("FluidWaterDomain")
@export var cove_root_path: NodePath = NodePath("CoastalCove")
@export var camera_path: NodePath = NodePath("Camera3D")
@export var sun_path: NodePath = NodePath("DirectionalLight3D")

var _domain: FluidWaterDomain
var _camera: Camera3D
var _cove_root: Node3D
var _sun: DirectionalLight3D
var _terrain_mat: ShaderMaterial

var _hud_layer: CanvasLayer
var _hud_panel: PanelContainer
var _stats_label: Label

var _cam_target: Vector3 = Vector3(-1.5, 0.8, 0.5)
var _cam_yaw: float = 0.92
var _cam_pitch: float = -0.38
var _cam_dist: float = 28.0
var _orbiting: bool = false
var _brushing: bool = false
var _last_brush_pos: Vector3 = Vector3.ZERO
var _has_last_brush: bool = false

var _river_on: bool = true
var _sea_state_idx: int = 1 # 0=Calm, 1=Coastal Swell, 2=Storm Surf
var _rain_on: bool = false
var _quality_idx: int = 2 # 0=Low, 1=Med, 2=High, 3=Ultra
var _rain_particles: GPUParticles3D
var _spawned_bodies: Array[RigidBody3D] = []
var _hud_accum: float = 0.0

var _sea_state_names: PackedStringArray = PackedStringArray(["Calm", "Coastal Swell", "Storm Surf"])
var _quality_names: PackedStringArray = PackedStringArray(["Low", "Medium", "High", "Ultra"])
var _debug_names: PackedStringArray = PackedStringArray([
	"Shaded + 3D SSFR",
	"Depth (h)",
	"Velocity (u,v)",
	"Surface Normals",
	"Opaque Depth",
	"Bed Elevation (B)",
])


func _ready() -> void:
	_domain = get_node_or_null(domain_path) as FluidWaterDomain
	_camera = get_node_or_null(camera_path) as Camera3D
	_cove_root = get_node_or_null(cove_root_path) as Node3D
	_sun = get_node_or_null(sun_path) as DirectionalLight3D

	_setup_cove_materials_and_colliders()
	_configure_river_sources()
	_build_rain_system()
	_apply_sea_state(1)
	_build_hud()
	_update_camera_transform()


func _build_rain_system() -> void:
	_rain_particles = GPUParticles3D.new()
	_rain_particles.name = "RainStreaks"
	_rain_particles.amount = 1400
	_rain_particles.lifetime = 0.95
	_rain_particles.emitting = false
	_rain_particles.position = Vector3(0.0, 14.0, 0.0)
	_rain_particles.visibility_aabb = AABB(Vector3(-25, -18, -25), Vector3(50, 24, 50))

	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(22.0, 1.0, 22.0)
	pm.direction = Vector3(-0.18, -1.0, 0.08)
	pm.spread = 3.0
	pm.initial_velocity_min = 16.0
	pm.initial_velocity_max = 22.0
	pm.gravity = Vector3(0.0, -9.8, 0.0)
	_rain_particles.process_material = pm

	var rm := BoxMesh.new()
	rm.size = Vector3(0.016, 0.65, 0.016)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(0.76, 0.86, 0.96, 0.34)
	rm.material = mat
	_rain_particles.draw_pass_1 = rm
	add_child(_rain_particles)


func _setup_cove_materials_and_colliders() -> void:
	if _cove_root == null or _domain == null:
		return
	var base_dir: String = (_domain.get_script() as Script).resource_path.get_base_dir()
	var sh: Shader = load(base_dir.path_join("shaders/terrain_coastal_wet.gdshader")) as Shader
	_terrain_mat = ShaderMaterial.new()
	_terrain_mat.shader = sh
	_terrain_mat.set_shader_parameter("domain_origin_xz", Vector2(_domain.global_position.x, _domain.global_position.z))
	_terrain_mat.set_shader_parameter("domain_size", _domain.domain_size)
	_terrain_mat.set_shader_parameter("grid_size", _domain.grid_resolution)
	if _sun != null:
		_terrain_mat.set_shader_parameter("sun_dir", _sun.global_transform.basis.z.normalized())

	var meshes: Array[MeshInstance3D] = FluidBedRasterizer.collect_meshes_under(_cove_root)
	for mi in meshes:
		if mi.mesh == null:
			continue
		var sb := StaticBody3D.new()
		sb.name = "%s_Collider" % mi.name
		var col := CollisionShape3D.new()
		col.shape = mi.mesh.create_trimesh_shape()
		sb.add_child(col)
		mi.add_child(sb)

	_domain.gpu_ready.connect(func() -> void:
		_terrain_mat.set_shader_parameter("render_state_tex", _domain.render_state_texture)
		_terrain_mat.set_shader_parameter("wetness_tex", _domain.wetness_texture)
		var rock_mat: ShaderMaterial = _terrain_mat.duplicate() as ShaderMaterial
		rock_mat.set_shader_parameter("force_rock", 1.0)
		for mi in meshes:
			if is_instance_valid(mi):
				mi.material_override = rock_mat if mi.name.begins_with("CoveRocks") else _terrain_mat
	)


func _configure_river_sources() -> void:
	if _domain == null:
		return
	_domain.clear_fluid_sources()
	if _river_on:
		# Upper mountain stream headwater (Blender y=-6.5 -> Godot z=+6.5, flowing +X toward waterfall brink x=-11.2)
		_domain.add_fluid_source(Vector2(-17.8, 6.4), 2.1, 0.38, Vector2(2.6, -0.35), 0.35, 0)
		_domain.add_fluid_source(Vector2(-14.6, 5.7), 1.8, 0.34, Vector2(2.8, -0.35), 0.30, 0)


func _apply_sea_state(idx: int) -> void:
	_sea_state_idx = idx % 3
	if _domain == null:
		return
	match _sea_state_idx:
		0: # Calm cove
			_domain.ocean_swell_amp = 0.08
			_domain.breaker_slope_threshold = 0.32
		1: # Coastal swell (clean curling beach waves)
			_domain.ocean_swell_amp = 0.36
			_domain.breaker_slope_threshold = 0.22
		2: # Energetic storm surf
			_domain.ocean_swell_amp = 0.62
			_domain.breaker_slope_threshold = 0.18


func _build_hud() -> void:
	_hud_layer = CanvasLayer.new()
	_hud_layer.name = "CoveHUD"
	add_child(_hud_layer)

	_hud_panel = PanelContainer.new()
	_hud_panel.position = Vector2(14, 14)
	_hud_panel.custom_minimum_size = Vector2(340, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.05, 0.08, 0.11, 0.80)
	style.border_color = Color(0.28, 0.50, 0.68, 0.55)
	style.set_border_width_all(1)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(10)
	_hud_panel.add_theme_stylebox_override("panel", style)
	_hud_layer.add_child(_hud_panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	_hud_panel.add_child(vbox)

	var title := Label.new()
	title.text = "Coastal Cove"
	title.add_theme_font_size_override("font_size", 14)
	vbox.add_child(title)

	_stats_label = Label.new()
	_stats_label.text = "Initializing..."
	_stats_label.add_theme_font_size_override("font_size", 12)
	vbox.add_child(_stats_label)

	var r1 := HBoxContainer.new()
	r1.add_theme_constant_override("separation", 6)
	vbox.add_child(r1)
	r1.add_child(_make_btn("Sea State [G]", func() -> void: _apply_sea_state(_sea_state_idx + 1)))
	r1.add_child(_make_btn("River [V]", _toggle_river))
	r1.add_child(_make_btn("Rain [N]", _toggle_rain))

	var r2 := HBoxContainer.new()
	r2.add_theme_constant_override("separation", 6)
	vbox.add_child(r2)
	r2.add_child(_make_btn("Drop Raft [B]", _spawn_raft))
	r2.add_child(_make_btn("Stylized [Y]", _toggle_stylized))
	r2.add_child(_make_btn("Tier [Q]", _cycle_quality))

	var hint := Label.new()
	hint.text = "1: Overview | 2: Waterfall | 3: Estuary | 4: Beach\n5: Headland | 6: Grazing | 7: Underwater | 8: Waterline\nLMB: Splash | RMB: Orbit | Arrows: Pan | F1-F6: Debug"
	hint.add_theme_font_size_override("font_size", 11)
	hint.modulate = Color(0.76, 0.86, 0.94)
	vbox.add_child(hint)


func _make_btn(txt: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = txt
	b.focus_mode = Control.FOCUS_NONE
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.pressed.connect(cb)
	return b


func _toggle_river() -> void:
	_river_on = not _river_on
	_configure_river_sources()


func _toggle_rain() -> void:
	_rain_on = not _rain_on
	if _domain != null:
		_domain.rain_intensity = 0.85 if _rain_on else 0.0
	if _rain_particles != null:
		_rain_particles.emitting = _rain_on


func _toggle_stylized() -> void:
	if _domain != null:
		_domain.stylized_mode = not _domain.stylized_mode


func _cycle_quality() -> void:
	_quality_idx = (_quality_idx + 1) % 4
	if _domain != null:
		_domain.set_quality_tier(_quality_idx)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			_orbiting = mb.pressed
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			_brushing = mb.pressed
			if not mb.pressed:
				_has_last_brush = false
			else:
				_apply_mouse_brush(mb.position, true)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_cam_dist = clampf(_cam_dist * 0.88, 2.0, 52.0)
			_update_camera_transform()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_cam_dist = clampf(_cam_dist * 1.14, 2.0, 52.0)
			_update_camera_transform()

	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _orbiting:
			_cam_yaw -= mm.relative.x * 0.0055
			_cam_pitch = clampf(_cam_pitch - mm.relative.y * 0.0055, -1.48, 0.85)
			_update_camera_transform()
		elif _brushing:
			_apply_mouse_brush(mm.position, false)

	elif event is InputEventKey and event.pressed and not event.echo:
		var ke := event as InputEventKey
		match ke.keycode:
			KEY_G: _apply_sea_state(_sea_state_idx + 1)
			KEY_V: _toggle_river()
			KEY_N: _toggle_rain()
			KEY_Y: _toggle_stylized()
			KEY_Q: _cycle_quality()
			KEY_B: _spawn_raft()
			KEY_R: _reset_cove()
			KEY_H:
				if _hud_panel != null:
					_hud_panel.visible = not _hud_panel.visible
			KEY_1: set_camera_bookmark(1)
			KEY_2: set_camera_bookmark(2)
			KEY_3: set_camera_bookmark(3)
			KEY_4: set_camera_bookmark(4)
			KEY_5: set_camera_bookmark(5)
			KEY_6: set_camera_bookmark(6)
			KEY_7: set_camera_bookmark(7)
			KEY_8: set_camera_bookmark(8)
			KEY_F1:
				if _domain != null: _domain.debug_mode = 0
			KEY_F2:
				if _domain != null: _domain.debug_mode = 1
			KEY_F3:
				if _domain != null: _domain.debug_mode = 2
			KEY_F4:
				if _domain != null: _domain.debug_mode = 3
			KEY_F5:
				if _domain != null: _domain.debug_mode = 4
			KEY_F6:
				if _domain != null: _domain.debug_mode = 5


func set_camera_bookmark(idx: int) -> void:
	match idx:
		1: # Full Coastal Cove Overview (Waterfall, River, Sandy Beach & Rocky Headland)
			_cam_target = Vector3(-1.5, 0.8, 0.5)
			_cam_yaw = 0.92
			_cam_pitch = -0.38
			_cam_dist = 28.0
		2: # Close-Up Waterfall & Plunge Pool Boulder
			_cam_target = Vector3(-9.8, 1.35, 5.4)
			_cam_yaw = 0.88
			_cam_pitch = -0.22
			_cam_dist = 7.8
		3: # Seamless River-to-Ocean Estuary (ZERO domain seam!)
			_cam_target = Vector3(-3.2, 0.25, 3.8)
			_cam_yaw = 0.65
			_cam_pitch = -0.32
			_cam_dist = 11.5
		4: # Sandy Beach Surf, Curling Breakers & Wet Sand Run-Up
			_cam_target = Vector3(1.0, 0.15, -1.5)
			_cam_yaw = 0.42
			_cam_pitch = -0.22
			_cam_dist = 10.5
		5: # Rocky Headland & Sea Stack Wave Diffraction
			_cam_target = Vector3(6.2, 0.35, -6.2)
			_cam_yaw = 1.35
			_cam_pitch = -0.28
			_cam_dist = 12.0
		6: # Low Grazing Grid-Artifact & Self-Occlusion Stress Angle
			_cam_target = Vector3(4.5, 0.12, 0.0)
			_cam_yaw = 1.55
			_cam_pitch = -0.10
			_cam_dist = 10.0
		7: # True Underwater Dive (Looking upward through Snell's Window & God-Rays!)
			_cam_target = Vector3(6.5, 0.65, -2.5)
			_cam_yaw = 1.10
			_cam_pitch = 0.24
			_cam_dist = 7.5
		8: # Half-Submerged Waterline Lens Split (Waves slosh across camera sensor!)
			_cam_target = Vector3(2.0, -0.04, 0.0)
			_cam_yaw = 1.35
			_cam_pitch = 0.0
			_cam_dist = 7.2
	_update_camera_transform()


func _update_camera_transform() -> void:
	if _camera == null:
		return
	var dir := Vector3(
		cos(_cam_pitch) * sin(_cam_yaw),
		-sin(_cam_pitch),
		cos(_cam_pitch) * cos(_cam_yaw)
	)
	_camera.global_position = _cam_target + dir * _cam_dist
	_camera.look_at(_cam_target, Vector3.UP)


func _apply_mouse_brush(screen_pos: Vector2, is_click: bool) -> void:
	if _camera == null or _domain == null:
		return
	var ro: Vector3 = _camera.project_ray_origin(screen_pos)
	var rd: Vector3 = _camera.project_ray_normal(screen_pos)
	if absf(rd.y) < 1e-4:
		return
	var t: float = (_domain.initial_water_level - ro.y) / rd.y
	if t <= 0.0 or t > 120.0:
		return
	var hit: Vector3 = ro + rd * t
	var drag_v := Vector2.ZERO
	if _has_last_brush:
		var dp: Vector3 = hit - _last_brush_pos
		drag_v = Vector2(dp.x, dp.z).limit_length(1.5) * 6.0
	_last_brush_pos = hit
	_has_last_brush = true
	_domain.queue_impulse(hit, 1.15, 2.8 if is_click else 0.9, drag_v, 0.7, 0.0)


func _spawn_raft() -> void:
	if _domain == null:
		return
	if _spawned_bodies.size() >= 8:
		var old: RigidBody3D = _spawned_bodies.pop_front()
		if is_instance_valid(old):
			old.queue_free()

	var rb := RigidBody3D.new()
	rb.position = Vector3(randf_range(3.5, 8.5), 1.6, randf_range(-3.0, 4.5))
	var mi := MeshInstance3D.new()
	var col := CollisionShape3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(1.5, 0.34, 0.95)
	mi.mesh = bm
	var bs := BoxShape3D.new()
	bs.size = Vector3(1.5, 0.34, 0.95)
	col.shape = bs
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.62, 0.42, 0.24)
	mat.roughness = 0.65
	mi.material_override = mat

	rb.mass = 140.0
	var buoy := FluidBuoyancyBody.new()
	buoy.domain_path = _domain.get_path()
	buoy.half_extents = Vector3(0.75, 0.17, 0.48)
	buoy.displaced_volume = 0.34
	buoy.splash_strength = 1.4

	rb.add_child(mi)
	rb.add_child(col)
	rb.add_child(buoy)
	add_child(rb)
	_spawned_bodies.append(rb)


func _reset_cove() -> void:
	for b in _spawned_bodies:
		if is_instance_valid(b):
			b.queue_free()
	_spawned_bodies.clear()
	if _domain != null:
		_domain.reset_water()
		_configure_river_sources()


func _process(delta: float) -> void:
	var pan := Vector3.ZERO
	if Input.is_key_pressed(KEY_UP): pan.z -= 1.0
	if Input.is_key_pressed(KEY_DOWN): pan.z += 1.0
	if Input.is_key_pressed(KEY_LEFT): pan.x -= 1.0
	if Input.is_key_pressed(KEY_RIGHT): pan.x += 1.0
	if pan.length_squared() > 0.01 and _camera != null:
		var fwd: Vector3 = -_camera.global_transform.basis.z
		fwd.y = 0.0
		fwd = fwd.normalized()
		var right: Vector3 = _camera.global_transform.basis.x
		right.y = 0.0
		right = right.normalized()
		_cam_target += (right * pan.x - fwd * pan.z) * (10.0 * delta)
		_update_camera_transform()

	_hud_accum += delta
	if _hud_accum >= 0.15 and _domain != null and _stats_label != null:
		_hud_accum = 0.0
		var diag: Dictionary = _domain.get_diagnostics()
		var sfx: Dictionary = _domain.get_sfx_metrics(_camera.global_position if _camera != null else Vector3.ZERO)
		_stats_label.text = (
			"FPS: %d | Tier: %s | Sea: %s | Rain: %s\n"
			+ "Style: %s | Subm: %.0f%% | FlowSFX: %.2f\n"
			+ "MaxSpd: %.2f m/s | Eta: [%.2f .. %.2f] m"
		) % [
			Engine.get_frames_per_second(),
			_quality_names[_quality_idx],
			_sea_state_names[_sea_state_idx],
			"ON" if _rain_on else "OFF",
			"Stylized" if _domain.stylized_mode else _debug_names[_domain.debug_mode],
			(sfx["submerged_ratio"] as float) * 100.0,
			sfx["flow_energy"] as float,
			diag["max_speed_mps"] as float,
			diag["min_wet_eta_m"] as float,
			diag["max_eta_m"] as float,
		]
