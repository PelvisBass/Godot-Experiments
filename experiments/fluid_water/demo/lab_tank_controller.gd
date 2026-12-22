extends Node3D

## Hydraulics Laboratory Tank Showcase Controller.
## Provides orbit/bookmark inspection cameras, interactive fluid brush,
## wave-maker paddle controls, buoyant Jolt rigid body drops, debug views,
## and live conservation/lake-at-rest telemetry.

@export var domain_path: NodePath = NodePath("FluidWaterDomain")
@export var tank_root_path: NodePath = NodePath("LabTank")
@export var camera_path: NodePath = NodePath("Camera3D")

var _domain: FluidWaterDomain
var _camera: Camera3D
var _tank_root: Node3D
var _hud_layer: CanvasLayer
var _hud_panel: PanelContainer
var _stats_label: Label
var _status_label: Label

# Orbit camera state
var _cam_target: Vector3 = Vector3(0.15, 0.45, 0.0)
var _cam_yaw: float = -0.62
var _cam_pitch: float = -0.46
var _cam_dist: float = 8.4
var _orbiting: bool = false
var _brushing: bool = false
var _last_brush_pos: Vector3 = Vector3.ZERO
var _has_last_brush: bool = false

var _spawned_bodies: Array[RigidBody3D] = []
var _spawn_toggle: int = 0
var _hud_update_accum: float = 0.0
var _debug_names: PackedStringArray = PackedStringArray([
	"Shaded",
	"Depth (h)",
	"Velocity (u,v)",
	"Surface Normals",
	"Opaque Depth (POST_OPAQUE)",
	"Rasterized Bed (B)",
])


func _ready() -> void:
	_domain = get_node_or_null(domain_path) as FluidWaterDomain
	_camera = get_node_or_null(camera_path) as Camera3D
	_tank_root = get_node_or_null(tank_root_path) as Node3D

	_build_tank_colliders()
	_build_hud()
	_update_camera_transform()


func _build_tank_colliders() -> void:
	if _tank_root == null:
		return
	var meshes: Array[MeshInstance3D] = FluidBedRasterizer.collect_meshes_under(_tank_root)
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
	_hud_layer.name = "LabHUD"
	add_child(_hud_layer)

	_hud_panel = PanelContainer.new()
	_hud_panel.position = Vector2(14, 14)
	_hud_panel.custom_minimum_size = Vector2(310, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.06, 0.08, 0.11, 0.78)
	style.border_color = Color(0.28, 0.42, 0.56, 0.55)
	style.set_border_width_all(1)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(10)
	_hud_panel.add_theme_stylebox_override("panel", style)
	_hud_layer.add_child(_hud_panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	_hud_panel.add_child(vbox)

	var title := Label.new()
	title.text = "Hydraulics Tank"
	title.add_theme_font_size_override("font_size", 15)
	vbox.add_child(title)

	_stats_label = Label.new()
	_stats_label.text = "Initializing..."
	_stats_label.add_theme_font_size_override("font_size", 12)
	vbox.add_child(_stats_label)

	var btn_row1 := HBoxContainer.new()
	btn_row1.add_theme_constant_override("separation", 6)
	vbox.add_child(btn_row1)

	btn_row1.add_child(_make_button("Wave Pulse [Space]", func() -> void:
		if _domain != null:
			_domain.trigger_solitary_wave(1.15)
	))
	btn_row1.add_child(_make_button("Paddle [P]", func() -> void:
		if _domain != null:
			_domain.paddle_enabled = not _domain.paddle_enabled
	))

	var btn_row2 := HBoxContainer.new()
	btn_row2.add_theme_constant_override("separation", 6)
	vbox.add_child(btn_row2)

	btn_row2.add_child(_make_button("Drop Box [B]", _spawn_buoyant_body))
	btn_row2.add_child(_make_button("Reset Still [R]", _reset_tank))

	_status_label = Label.new()
	_status_label.text = "LMB: Splash/Drag | RMB: Orbit | Wheel: Zoom\n1-6: Views | F1-F6: Debug | H: Hide HUD"
	_status_label.add_theme_font_size_override("font_size", 11)
	_status_label.modulate = Color(0.76, 0.84, 0.92)
	vbox.add_child(_status_label)


func _make_button(label_text: String, cb: Callable) -> Button:
	var btn := Button.new()
	btn.text = label_text
	btn.focus_mode = Control.FOCUS_NONE
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.pressed.connect(cb)
	return btn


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
			_cam_dist = clampf(_cam_dist * 0.88, 1.2, 18.0)
			_update_camera_transform()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_cam_dist = clampf(_cam_dist * 1.14, 1.2, 18.0)
			_update_camera_transform()

	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _orbiting:
			_cam_yaw -= mm.relative.x * 0.0055
			_cam_pitch = clampf(_cam_pitch - mm.relative.y * 0.0055, -1.48, -0.06)
			_update_camera_transform()
		elif _brushing:
			_apply_mouse_brush(mm.position, false)

	elif event is InputEventKey and event.pressed and not event.echo:
		var ke := event as InputEventKey
		match ke.keycode:
			KEY_SPACE:
				if _domain != null:
					_domain.trigger_solitary_wave(1.15)
			KEY_P:
				if _domain != null:
					_domain.paddle_enabled = not _domain.paddle_enabled
			KEY_B:
				_spawn_buoyant_body()
			KEY_R:
				_reset_tank()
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
			KEY_6:
				set_camera_bookmark(6)
			KEY_F1:
				_set_debug_mode(0)
			KEY_F2:
				_set_debug_mode(1)
			KEY_F3:
				_set_debug_mode(2)
			KEY_F4:
				_set_debug_mode(3)
			KEY_F5:
				_set_debug_mode(4)
			KEY_F6:
				_set_debug_mode(5)


func _set_debug_mode(m: int) -> void:
	if _domain != null:
		_domain.debug_mode = m


func set_camera_bookmark(idx: int) -> void:
	match idx:
		1: # Overview 3/4 looking across deep basin toward piers & beach
			_cam_target = Vector3(0.15, 0.45, 0.0)
			_cam_yaw = -0.62
			_cam_pitch = -0.46
			_cam_dist = 8.4
		2: # Close-up Beach Shoreline wet-dry run-up
			_cam_target = Vector3(2.25, 0.56, 0.0)
			_cam_yaw = -0.82
			_cam_pitch = -0.34
			_cam_dist = 3.2
		3: # Close-up Pier Wakes & Obstacle Refraction
			_cam_target = Vector3(-0.65, 0.52, -0.3)
			_cam_yaw = -0.42
			_cam_pitch = -0.42
			_cam_dist = 3.8
		4: # Low Grazing Fresnel Reflection & Grid-Artifact Stress Angle
			_cam_target = Vector3(0.6, 0.55, 0.0)
			_cam_yaw = -1.35
			_cam_pitch = -0.14
			_cam_dist = 4.6
		5: # High Top-Down Hydraulics View
			_cam_target = Vector3(0.0, 0.45, 0.0)
			_cam_yaw = 0.0
			_cam_pitch = -1.42
			_cam_dist = 10.8
		6: # Steep Wave Self-Occlusion Check looking along -X toward paddle
			_cam_target = Vector3(-1.4, 0.62, 0.0)
			_cam_yaw = 1.28
			_cam_pitch = -0.16
			_cam_dist = 4.4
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
	var ray_orig: Vector3 = _camera.project_ray_origin(screen_pos)
	var ray_dir: Vector3 = _camera.project_ray_normal(screen_pos)
	if absf(ray_dir.y) < 1e-4:
		return
	var plane_y: float = _domain.initial_water_level
	var t: float = (plane_y - ray_orig.y) / ray_dir.y
	if t <= 0.0 or t > 40.0:
		return
	var hit: Vector3 = ray_orig + ray_dir * t

	var drag_vel := Vector2.ZERO
	if _has_last_brush:
		var delta_p: Vector3 = hit - _last_brush_pos
		drag_vel = Vector2(delta_p.x, delta_p.z).limit_length(1.0) * 6.0
	_last_brush_pos = hit
	_has_last_brush = true

	var radial: float = 2.6 if is_click else 0.75
	_domain.queue_impulse(hit, 0.48, radial, drag_vel, 0.55, 0.0)


func _spawn_buoyant_body() -> void:
	if _domain == null:
		return
	if _spawned_bodies.size() >= 10:
		var oldest: RigidBody3D = _spawned_bodies.pop_front()
		if is_instance_valid(oldest):
			oldest.queue_free()

	var rb := RigidBody3D.new()
	rb.name = "FloatingBody_%d" % _spawn_toggle
	var is_sphere: bool = (_spawn_toggle % 2 == 1)
	_spawn_toggle += 1

	var drop_x: float = randf_range(-2.7, -1.6)
	var drop_z: float = randf_range(-1.9, 1.9)
	rb.position = Vector3(drop_x, 1.85, drop_z)

	var mi := MeshInstance3D.new()
	var col := CollisionShape3D.new()
	var mat := StandardMaterial3D.new()

	var buoy := FluidBuoyancyBody.new()
	buoy.domain_path = _domain.get_path()

	if is_sphere:
		var sm := SphereMesh.new()
		sm.radius = 0.24
		sm.height = 0.48
		mi.mesh = sm
		var ss := SphereShape3D.new()
		ss.radius = 0.24
		col.shape = ss
		rb.mass = 24.0
		buoy.half_extents = Vector3(0.22, 0.22, 0.22)
		buoy.displaced_volume = 0.056
		mat.albedo_color = Color(0.86, 0.32, 0.18)
		mat.roughness = 0.35
	else:
		var bm := BoxMesh.new()
		bm.size = Vector3(0.56, 0.38, 0.56)
		mi.mesh = bm
		var bs := BoxShape3D.new()
		bs.size = Vector3(0.56, 0.38, 0.56)
		col.shape = bs
		rb.mass = 48.0
		buoy.half_extents = Vector3(0.28, 0.19, 0.28)
		buoy.displaced_volume = 0.118
		mat.albedo_color = Color(0.76, 0.56, 0.30)
		mat.roughness = 0.62

	mi.material_override = mat
	rb.add_child(mi)
	rb.add_child(col)
	rb.add_child(buoy)
	add_child(rb)
	_spawned_bodies.append(rb)


func _reset_tank() -> void:
	for b in _spawned_bodies:
		if is_instance_valid(b):
			b.queue_free()
	_spawned_bodies.clear()
	if _domain != null:
		_domain.paddle_enabled = false
		_domain.reset_water()


func _process(delta: float) -> void:
	# Smooth WASD panning if user wants free inspection
	var pan := Vector3.ZERO
	if Input.is_key_pressed(KEY_W):
		pan.z -= 1.0
	if Input.is_key_pressed(KEY_S):
		pan.z += 1.0
	if Input.is_key_pressed(KEY_A):
		pan.x -= 1.0
	if Input.is_key_pressed(KEY_D):
		pan.x += 1.0
	if pan.length_squared() > 0.01 and _camera != null:
		var fwd: Vector3 = -_camera.global_transform.basis.z
		fwd.y = 0.0
		fwd = fwd.normalized()
		var right: Vector3 = _camera.global_transform.basis.x
		right.y = 0.0
		right = right.normalized()
		_cam_target += (right * pan.x - fwd * pan.z) * (4.0 * delta)
		_update_camera_transform()

	_hud_update_accum += delta
	if _hud_update_accum >= 0.15 and _domain != null and _stats_label != null:
		_hud_update_accum = 0.0
		var diag: Dictionary = _domain.get_diagnostics()
		var dbg_name: String = _debug_names[_domain.debug_mode]
		var paddle_str: String = "ON" if _domain.paddle_enabled else "OFF"
		_stats_label.text = (
			"FPS: %d | Substeps: %d | Paddle: %s\n"
			+ "Mode: %s | Bodies: %d\n"
			+ "Vol: %.3f m3 | MaxSpd: %.3f m/s\n"
			+ "Eta: [%.4f .. %.4f] m"
		) % [
			Engine.get_frames_per_second(),
			diag["substeps"] as int,
			paddle_str,
			dbg_name,
			_spawned_bodies.size(),
			diag["total_volume_m3"] as float,
			diag["max_speed_mps"] as float,
			diag["min_wet_eta_m"] as float,
			diag["max_eta_m"] as float,
		]
