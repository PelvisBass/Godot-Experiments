extends Node3D

## Stepped Waterfall & Folding Wave-Breaker Flume Controller.
## Demonstrates true two-way SWE <-> 3D liquid coupling (Chentanez & Muller 2010,
## Thurey et al. 2007) rendered via Narrow-Range SSFR (Truong & Yuksel 2018).

@export var domain_path: NodePath = NodePath("FluidWaterDomain")
@export var flume_root_path: NodePath = NodePath("WaterfallFlume")
@export var camera_path: NodePath = NodePath("Camera3D")

var _domain: FluidWaterDomain
var _camera: Camera3D
var _flume_root: Node3D
var _hud_layer: CanvasLayer
var _hud_panel: PanelContainer
var _stats_label: Label

var _cam_target: Vector3 = Vector3(-0.35, 1.05, 0.0)
var _cam_yaw: float = 0.62
var _cam_pitch: float = -0.44
var _cam_dist: float = 9.8
var _orbiting: bool = false
var _brushing: bool = false
var _last_brush_pos: Vector3 = Vector3.ZERO
var _has_last_brush: bool = false

var _waterfall_on: bool = true
var _spawned_bodies: Array[RigidBody3D] = []
var _spawn_toggle: int = 0
var _hud_accum: float = 0.0

var _debug_names: PackedStringArray = PackedStringArray([
	"Shaded + 3D SSFR",
	"Depth (h)",
	"Velocity (u,v)",
	"Surface Normals",
	"Opaque Depth (POST_OPAQUE)",
	"Rasterized Bed (B)",
])


func _ready() -> void:
	_domain = get_node_or_null(domain_path) as FluidWaterDomain
	_camera = get_node_or_null(camera_path) as Camera3D
	_flume_root = get_node_or_null(flume_root_path) as Node3D

	_build_flume_colliders()
	_configure_sources()
	_build_hud()
	_update_camera_transform()


func _configure_sources() -> void:
	if _domain == null:
		return
	_domain.clear_fluid_sources()
	if _waterfall_on:
		# Upper spillway headwater inflow (fills upper channel y=2.05m and flows cleanly over brink at x=-2.4m)
		_domain.add_fluid_source(Vector2(-4.15, 0.0), 1.25, 0.28, Vector2(2.35, 0.0), 0.35, 0)
		_domain.add_fluid_source(Vector2(-3.40, -0.55), 0.72, 0.24, Vector2(2.25, 0.0), 0.25, 0)
		_domain.add_fluid_source(Vector2(-3.40, 0.55), 0.72, 0.24, Vector2(2.25, 0.0), 0.25, 0)
	# Gentle recirculation level regulator in deep lower basin (keeps equilibrium at y=0.62m)
	_domain.add_fluid_source(Vector2(0.0, 0.0), 2.8, 0.62, Vector2.ZERO, 0.0, 1)


func _build_flume_colliders() -> void:
	if _flume_root == null:
		return
	var meshes: Array[MeshInstance3D] = FluidBedRasterizer.collect_meshes_under(_flume_root)
	for mi in meshes:
		if mi.mesh == null:
			continue
		var sb := StaticBody3D.new()
		sb.name = "%s_Collider" % mi.name
		var col := CollisionShape3D.new()
		col.shape = mi.mesh.create_trimesh_shape()
		sb.add_child(col)
		mi.add_child(sb)


func _build_hud() -> void:
	_hud_layer = CanvasLayer.new()
	_hud_layer.name = "FlumeHUD"
	add_child(_hud_layer)

	_hud_panel = PanelContainer.new()
	_hud_panel.position = Vector2(14, 14)
	_hud_panel.custom_minimum_size = Vector2(330, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.06, 0.08, 0.11, 0.80)
	style.border_color = Color(0.28, 0.48, 0.64, 0.55)
	style.set_border_width_all(1)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(10)
	_hud_panel.add_theme_stylebox_override("panel", style)
	_hud_layer.add_child(_hud_panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	_hud_panel.add_child(vbox)

	var title := Label.new()
	title.text = "Waterfall Flume"
	title.add_theme_font_size_override("font_size", 14)
	vbox.add_child(title)

	_stats_label = Label.new()
	_stats_label.text = "Initializing..."
	_stats_label.add_theme_font_size_override("font_size", 12)
	vbox.add_child(_stats_label)

	var r1 := HBoxContainer.new()
	r1.add_theme_constant_override("separation", 6)
	vbox.add_child(r1)
	r1.add_child(_make_btn("Waterfall [V]", _toggle_waterfall))
	r1.add_child(_make_btn("Breaker Waves [P]", _toggle_paddle))

	var r2 := HBoxContainer.new()
	r2.add_theme_constant_override("separation", 6)
	vbox.add_child(r2)
	r2.add_child(_make_btn("Wave Surge [Space]", func() -> void:
		if _domain != null:
			_domain.trigger_solitary_wave(1.95)
	))
	r2.add_child(_make_btn("Drop Buoy [B]", _spawn_buoy))
	r2.add_child(_make_btn("Reset [R]", _reset_flume))

	var hint := Label.new()
	hint.text = "1: Overview | 2: Waterfall Side | 3: Plunge Rock\n4: Breaking Wave Curl | 5: Beach Swash | F1-F6: Debug"
	hint.add_theme_font_size_override("font_size", 11)
	hint.modulate = Color(0.76, 0.85, 0.94)
	vbox.add_child(hint)


func _make_btn(txt: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = txt
	b.focus_mode = Control.FOCUS_NONE
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.pressed.connect(cb)
	return b


func _toggle_waterfall() -> void:
	_waterfall_on = not _waterfall_on
	_configure_sources()


func _toggle_paddle() -> void:
	if _domain != null:
		_domain.paddle_enabled = not _domain.paddle_enabled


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
			_cam_dist = clampf(_cam_dist * 0.88, 1.4, 20.0)
			_update_camera_transform()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_cam_dist = clampf(_cam_dist * 1.14, 1.4, 20.0)
			_update_camera_transform()

	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _orbiting:
			_cam_yaw -= mm.relative.x * 0.0055
			_cam_pitch = clampf(_cam_pitch - mm.relative.y * 0.0055, -1.48, -0.04)
			_update_camera_transform()
		elif _brushing:
			_apply_mouse_brush(mm.position, false)

	elif event is InputEventKey and event.pressed and not event.echo:
		var ke := event as InputEventKey
		match ke.keycode:
			KEY_SPACE:
				if _domain != null:
					_domain.trigger_solitary_wave(1.95)
			KEY_V:
				_toggle_waterfall()
			KEY_P:
				_toggle_paddle()
			KEY_B:
				_spawn_buoy()
			KEY_R:
				_reset_flume()
			KEY_H:
				if _hud_panel != null:
					_hud_panel.visible = not _hud_panel.visible
			KEY_1:
				set_camera_bookmark(1)
			KEY_2:
				set_camera_bookmark(2)
			KEY_3:
				set_camera_bookmark(3)
			KEY_4:
				set_camera_bookmark(4)
			KEY_5:
				set_camera_bookmark(5)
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
		1: # Full Flume Overview (Unobstructed 3/4 view of Waterfall + Plunge Pool + Breaking Beach)
			_cam_target = Vector3(-0.35, 1.05, 0.0)
			_cam_yaw = 0.62
			_cam_pitch = -0.44
			_cam_dist = 9.8
		2: # Close-Up Waterfall 3D Side Profile (Inside flume corridor looking at parabolic liquid arc!)
			_cam_target = Vector3(-1.85, 1.25, -0.1)
			_cam_yaw = 0.25
			_cam_pitch = -0.22
			_cam_dist = 3.6
		3: # Waterfall Plunge & Boulder Splash Close-Up (Looking straight into the cascade!)
			_cam_target = Vector3(-1.45, 0.95, -0.25)
			_cam_yaw = 1.15
			_cam_pitch = -0.24
			_cam_dist = 4.2
		4: # Breaking / Folding Wave Curl Side-Angle Close-Up (Inside flume looking across shoaling ramp)
			_cam_target = Vector3(1.65, 0.72, -0.2)
			_cam_yaw = 0.12
			_cam_pitch = -0.22
			_cam_dist = 3.5
		5: # High Beach Swash Close-Up
			_cam_target = Vector3(2.4, 0.70, 0.0)
			_cam_yaw = 0.78
			_cam_pitch = -0.42
			_cam_dist = 4.2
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
	if t <= 0.0 or t > 45.0:
		return
	var hit: Vector3 = ro + rd * t
	var drag_v := Vector2.ZERO
	if _has_last_brush:
		var dp: Vector3 = hit - _last_brush_pos
		drag_v = Vector2(dp.x, dp.z).limit_length(1.0) * 6.5
	_last_brush_pos = hit
	_has_last_brush = true
	_domain.queue_impulse(hit, 0.52, 2.5 if is_click else 0.8, drag_v, 0.65, 0.0)


func _spawn_buoy() -> void:
	if _domain == null:
		return
	if _spawned_bodies.size() >= 8:
		var old: RigidBody3D = _spawned_bodies.pop_front()
		if is_instance_valid(old):
			old.queue_free()

	var rb := RigidBody3D.new()
	rb.position = Vector3(randf_range(-0.4, 1.0), 2.1, randf_range(-1.8, 1.8))
	var mi := MeshInstance3D.new()
	var col := CollisionShape3D.new()
	var mat := StandardMaterial3D.new()
	var buoy := FluidBuoyancyBody.new()
	buoy.domain_path = _domain.get_path()

	if _spawn_toggle % 2 == 0:
		var sm := SphereMesh.new()
		sm.radius = 0.24
		sm.height = 0.48
		mi.mesh = sm
		var ss := SphereShape3D.new()
		ss.radius = 0.24
		col.shape = ss
		rb.mass = 22.0
		buoy.half_extents = Vector3(0.22, 0.22, 0.22)
		buoy.displaced_volume = 0.056
		mat.albedo_color = Color(0.90, 0.34, 0.16)
		mat.roughness = 0.32
	else:
		var bm := BoxMesh.new()
		bm.size = Vector3(0.55, 0.36, 0.55)
		mi.mesh = bm
		var bs := BoxShape3D.new()
		bs.size = Vector3(0.55, 0.36, 0.55)
		col.shape = bs
		rb.mass = 45.0
		buoy.half_extents = Vector3(0.27, 0.18, 0.27)
		buoy.displaced_volume = 0.115
		mat.albedo_color = Color(0.76, 0.56, 0.30)
		mat.roughness = 0.60
	_spawn_toggle += 1

	mi.material_override = mat
	rb.add_child(mi)
	rb.add_child(col)
	rb.add_child(buoy)
	add_child(rb)
	_spawned_bodies.append(rb)


func _reset_flume() -> void:
	for b in _spawned_bodies:
		if is_instance_valid(b):
			b.queue_free()
	_spawned_bodies.clear()
	if _domain != null:
		_domain.paddle_enabled = false
		_domain.reset_water()
		_configure_sources()


func _process(delta: float) -> void:
	_hud_accum += delta
	if _hud_accum >= 0.15 and _domain != null and _stats_label != null:
		_hud_accum = 0.0
		var diag: Dictionary = _domain.get_diagnostics()
		_stats_label.text = (
			"FPS: %d | Waterfall: %s | Breakers: %s\n"
			+ "Mode: %s | Bodies: %d\n"
			+ "MaxSpd: %.2f m/s | Eta: [%.2f .. %.2f] m"
		) % [
			Engine.get_frames_per_second(),
			"ON" if _waterfall_on else "OFF",
			"ON" if _domain.paddle_enabled else "OFF",
			_debug_names[_domain.debug_mode],
			_spawned_bodies.size(),
			diag["max_speed_mps"] as float,
			diag["min_wet_eta_m"] as float,
			diag["max_eta_m"] as float,
		]
