extends Node3D
## Street showcase for ActiveRagdoll. Keys are listed on screen (H hides them).

const TICKS: int = 120
const PAVEMENT: float = 0.15
const STATIONS: PackedStringArray = ["Shove", "Stairs and railing", "Rooftop ledge", "Traffic", "Hit while jogging", "Shot in the leg"]

var people: Array[RagdollPerson] = []
var cars: Array[StreetVehicle] = []
var focus: RagdollPerson
var driven: RagdollPerson
var camera: Camera3D
var overlay: RagdollOverlay
var info: Label
var help: Label
var profile: ActiveRagdollProfile
var actors: Dictionary = {}
var _yaw: float = 0.0
var _pitch: float = -0.12
var _old_ticks: int = 60
var _held: RigidBody3D
var _held_at: Vector3
var _held_distance: float = 3.0
var _crates: Array[RigidBody3D] = []
var _materials: Dictionary = {}
## Offset from which a station's camera follows, or zero when the visitor flies.
var _follow: Vector3 = Vector3.ZERO
var _look_at: Vector3

func _enter_tree() -> void:
	_old_ticks = Engine.physics_ticks_per_second
	Engine.physics_ticks_per_second = TICKS
	Engine.max_physics_steps_per_frame = 16

func _exit_tree() -> void:
	Engine.physics_ticks_per_second = _old_ticks
	Engine.time_scale = 1.0
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func _ready() -> void:
	profile = ActiveRagdollProfile.new()
	_light(); _street(); _hud()
	camera = Camera3D.new(); camera.fov = 60.0; add_child(camera); camera.position = Vector3(0, 2.2, 8.5)
	overlay = RagdollOverlay.new(); add_child(overlay)
	_cast()
	if get_window().has_focus(): Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

# --- stage -----------------------------------------------------------------------------------------------------

func _light() -> void:
	var sun := DirectionalLight3D.new(); sun.rotation_degrees = Vector3(-48, 38, 0); sun.light_energy = 1.5; sun.light_color = Color(1.0, 0.95, 0.86); sun.shadow_enabled = true; sun.directional_shadow_max_distance = 60.0; add_child(sun)
	var sky_material := ProceduralSkyMaterial.new(); sky_material.sky_top_color = Color(0.30, 0.47, 0.72); sky_material.sky_horizon_color = Color(0.75, 0.80, 0.85); sky_material.ground_horizon_color = Color(0.6, 0.6, 0.6)
	var sky := Sky.new(); sky.sky_material = sky_material
	var env := Environment.new(); env.background_mode = Environment.BG_SKY; env.sky = sky; env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY; env.ambient_light_energy = 0.8
	env.tonemap_mode = Environment.TONE_MAPPER_AGX; env.ssao_enabled = true; env.ssao_radius = 0.7
	var world := WorldEnvironment.new(); world.environment = env; add_child(world)

func _material(color: Color, grid: float = 0.0) -> Material:
	var key: String = "%s%s" % [color, grid]
	if _materials.has(key): return _materials[key]
	var m: Material
	if grid > 0.0:
		var s := ShaderMaterial.new(); s.shader = Shader.new()
		s.shader.code = "shader_type spatial; uniform vec3 c : source_color; uniform float g; varying vec3 w; varying vec3 n; void vertex(){ w=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz; n=abs(MODEL_NORMAL_MATRIX*NORMAL);} void fragment(){ vec2 p = n.y>0.5 ? w.xz : (n.x>0.5 ? w.zy : w.xy); vec2 f=abs(fract(p/g)-0.5); float l=smoothstep(0.485,0.495,max(f.x,f.y)); ALBEDO=mix(c,c*0.72,l); ROUGHNESS=0.9; }"
		s.set_shader_parameter(&"c", color); s.set_shader_parameter(&"g", grid); m = s
	else:
		var b := StandardMaterial3D.new(); b.albedo_color = color; b.roughness = 0.8; m = b
	_materials[key] = m
	return m

func _solid(size: Vector3, at: Vector3, color: Color, grid: float = 0.0, parent: Node3D = self) -> StaticBody3D:
	var body := StaticBody3D.new(); var c := CollisionShape3D.new(); var s := BoxShape3D.new(); s.size = size; c.shape = s; body.add_child(c)
	var m := MeshInstance3D.new(); var b := BoxMesh.new(); b.size = size; m.mesh = b; m.material_override = _material(color, grid); body.add_child(m)
	body.physics_material_override = PhysicsMaterial.new(); body.physics_material_override.friction = 0.9
	body.position = at; parent.add_child(body)
	return body

## Railing from a to b (top line), with posts, collision and something to hold on to.
func _railing(a: Vector3, b: Vector3, height: float = 1.0) -> void:
	var steel: Material = _material(Color(0.16, 0.18, 0.20)); var along: Vector3 = b - a
	var body := StaticBody3D.new(); add_child(body)
	for bar: float in [0.0, 0.5]:
		var m := MeshInstance3D.new(); var c := CylinderMesh.new(); c.top_radius = 0.025; c.bottom_radius = 0.025; c.height = along.length(); m.mesh = c; m.material_override = steel
		var shape := CollisionShape3D.new(); var cap := CapsuleShape3D.new(); cap.radius = 0.028; cap.height = along.length(); shape.shape = cap
		var x := Transform3D(Basis(Quaternion(Vector3.UP, along.normalized())), (a + b) * 0.5 - Vector3(0, bar * height, 0))
		m.transform = x; shape.transform = x; body.add_child(m); body.add_child(shape)
	var posts: int = maxi(2, int(along.length() / 1.3) + 1)
	for i: int in posts:
		var p := MeshInstance3D.new(); var c := CylinderMesh.new(); c.top_radius = 0.022; c.bottom_radius = 0.022; c.height = height; p.mesh = c; p.material_override = steel
		p.position = a + along * i / (posts - 1.0) - Vector3(0, height * 0.5, 0); body.add_child(p)
	var hold := ActiveRagdollSupport.new(); hold.from = a; hold.to = b; add_child(hold)

func _street() -> void:
	_solid(Vector3(160, 1, 80), Vector3(0, -0.5, 0), Color(0.23, 0.24, 0.25), 4.0) # road level
	_solid(Vector3(80, PAVEMENT, 9), Vector3(0, PAVEMENT * 0.5, -2.5), Color(0.56, 0.55, 0.52), 1.0)
	_solid(Vector3(80, PAVEMENT, 6), Vector3(0, PAVEMENT * 0.5, 13), Color(0.56, 0.55, 0.52), 1.0)
	for i: int in 14: # lane marks
		var m := MeshInstance3D.new(); var q := BoxMesh.new(); q.size = Vector3(2.2, 0.01, 0.14); m.mesh = q; m.position = Vector3(-39 + i * 6, 0.006, 6.0); m.material_override = _material(Color(0.85, 0.85, 0.8)); add_child(m)
	var walls: PackedColorArray = [Color(0.55, 0.38, 0.32), Color(0.50, 0.52, 0.55), Color(0.62, 0.57, 0.46), Color(0.42, 0.47, 0.44), Color(0.58, 0.42, 0.34)]
	for i: int in 5: _solid(Vector3(12, 5.0 + (i * 7 % 4), 4), Vector3(-28 + i * 14, 2.5 + (i * 7 % 4) * 0.5, -9.2), walls[i], 0.8)
	_railing(Vector3(-3.5, PAVEMENT + 1.0, 1.7), Vector3(3.5, PAVEMENT + 1.0, 1.7))
	# stairs: a landing 1.6 m up, nine steps toward the street
	_solid(Vector3(3.2, 1.6, 2.4), Vector3(-14, PAVEMENT + 0.8, -5.8), Color(0.50, 0.48, 0.45), 0.8)
	for i: int in 9: _solid(Vector3(3.2, 1.6 * (9 - i) / 10.0, 0.30), Vector3(-14, PAVEMENT + 0.8 * (9 - i) / 10.0, -4.45 + i * 0.30), Color(0.52, 0.50, 0.47), 0.8)
	_railing(Vector3(-12.45, PAVEMENT + 2.55, -4.6), Vector3(-12.45, PAVEMENT + 1.05, -1.9))
	_railing(Vector3(-15.55, PAVEMENT + 2.55, -4.6), Vector3(-15.55, PAVEMENT + 1.05, -1.9))
	# low roof with an open edge and a stretch of railing
	_solid(Vector3(7, 3.0, 3.6), Vector3(15, PAVEMENT + 1.5, -5.2), Color(0.45, 0.42, 0.40), 0.8)
	_railing(Vector3(15.6, PAVEMENT + 4.0, -3.5), Vector3(18.4, PAVEMENT + 4.0, -3.5))

func _crate(at: Vector3, size: float = 0.45, weight: float = 14.0) -> RigidBody3D:
	var body := RigidBody3D.new(); var c := CollisionShape3D.new(); var s := BoxShape3D.new(); s.size = Vector3.ONE * size; c.shape = s; body.add_child(c)
	var m := MeshInstance3D.new(); var b := BoxMesh.new(); b.size = s.size; m.mesh = b; m.material_override = _material(Color(0.60, 0.44, 0.26)); body.add_child(m)
	body.mass = weight; body.position = at; add_child(body); _crates.append(body)
	return body

func _person(at: Vector3, yaw: float, color: Color, key: String = "", clip: String = "Idle") -> RagdollPerson:
	var p := RagdollPerson.new(); p.position = at; p.rotation.y = yaw; p.tint = color; p.profile = profile; p.idle_clip = clip
	add_child(p); people.append(p)
	if key != "": actors[key] = p
	return p

func _cast() -> void:
	for p: RagdollPerson in people: p.queue_free()
	for c: RigidBody3D in _crates: c.queue_free()
	for v: StreetVehicle in cars: v.queue_free()
	people.clear(); _crates.clear(); cars.clear(); actors.clear(); driven = null; _held = null
	var y: float = PAVEMENT
	_person(Vector3(-0.6, y, 0.6), 0.2, Color(0.92, 0.62, 0.18), "shove")
	_person(Vector3(1.6, y, 0.5), PI + 0.5, Color(0.30, 0.55, 0.62), "talker", "Idle_Talking")
	_person(Vector3(-14.7, y + 1.6, -5.25), 0.0, Color(0.70, 0.30, 0.26), "stairs")
	_person(Vector3(13.4, y + 3.0, -3.72), 0.0, Color(0.45, 0.58, 0.30), "ledge")
	_person(Vector3(17.0, y + 3.0, -4.0), 0.0, Color(0.72, 0.52, 0.65), "ledge_rail")
	_person(Vector3(6.5, y, -1.0), 0.3, Color(0.85, 0.80, 0.70), "leg")
	var jogger: RagdollPerson = _person(Vector3(-8, y, -3.0), PI / 2.0, Color(0.25, 0.45, 0.80), "jogger")
	jogger.route = [Vector3(-8, 0, -3.0), Vector3(9, 0, -3.0), Vector3(9, 0, -1.9), Vector3(-8, 0, -1.9)]; jogger.speed = 3.0
	var walker: RagdollPerson = _person(Vector3(-6, y, 0.4), PI / 2.0, Color(0.50, 0.50, 0.52), "walker")
	walker.route = [Vector3(-6, 0, 0.4), Vector3(-9.5, 0, 0.4), Vector3(-9.5, 0, -0.6), Vector3(-6, 0, -0.6)]; walker.speed = 1.05
	var crosser: RagdollPerson = _person(Vector3(9.0, y, 10.7), PI, Color(0.95, 0.85, 0.30), "crosser")
	crosser.route = [Vector3(9.0, 0, 10.7), Vector3(9.0, 0, -2.0)]
	for i: int in 6: _crate(Vector3(4.2 + (i % 3) * 0.5, y + 0.23 + floorf(i / 3.0) * 0.46, -4.6))
	for lane: int in 2:
		var car := StreetVehicle.new(); var way: float = 1.0 if lane == 0 else -1.0
		car.from = Vector3(-34 * way, 0, 4.4 + lane * 3.2); car.to = Vector3(34 * way, 0, 4.4 + lane * 3.2); car.speed = 7.5 - lane; car.color = [Color(0.55, 0.10, 0.09), Color(0.16, 0.30, 0.50)][lane]
		add_child(car); cars.append(car)
	focus = actors["shove"]

# --- stations --------------------------------------------------------------------------------------------------

func play_station(index: int) -> void:
	_leave_body()
	match index:
		0: _show("shove", Vector3(-2.7, 0.6, 0.7)); _later(0.8, func() -> void: _shove("shove", Vector3(-0.2, 0.0, -1.0), 60.0))
		1: _show("stairs", Vector3(2.8, 0.7, 4.3)); _later(0.8, func() -> void: _shove("stairs", Vector3(-0.25, 0.0, 1.0), 85.0))
		2: _show("ledge", Vector3(3.0, 0.4, 5.6)); _later(0.8, func() -> void: _shove("ledge", Vector3(0.0, 0.0, 1.0), 95.0); _shove("ledge_rail", Vector3(0, 0, 1.0), 70.0))
		3:
			_show("crosser", Vector3(-3.6, 1.0, 2.6))
			focus.speed = 1.3 # steps into the road just as the car arrives
			var car: StreetVehicle = cars[1]
			car.global_position = Vector3(focus.ragdoll.com.x + 2.1 + 6.5 * 2.75, 0, 7.6); car.linear_velocity = Vector3(-6.5, 0, 0)
		4: _show("jogger", Vector3(3.4, 0.5, 2.3)); _later(1.6, func() -> void: _throw_at("jogger"))
		5: _show("leg", Vector3(1.9, 0.5, 2.6)); _later(0.8, func() -> void: _shoot_segment("leg", ActiveRagdollRig.THIGH_R, Vector3(0.1, 0, -1), 17.0))

func _show(key: String, offset: Vector3) -> void:
	focus = actors[key]
	camera.global_position = focus.ragdoll.com + offset
	var to: Vector3 = (focus.ragdoll.com - camera.global_position).normalized()
	_yaw = atan2(-to.x, -to.z); _pitch = asin(to.y); _follow = offset; _look_at = focus.ragdoll.com
	_aim_camera()

func _later(seconds: float, what: Callable) -> void:
	get_tree().create_timer(seconds, false, true).timeout.connect(func() -> void:
		if is_inside_tree(): what.call())

func _shove(key: String, way: Vector3, impulse: float) -> void:
	var doll: ActiveRagdoll = (actors[key] as RagdollPerson).ragdoll
	doll.hit(ActiveRagdollRig.CHEST, way.normalized() * impulse, doll.seg_com[ActiveRagdollRig.CHEST] + Vector3.UP * 0.05)

func _shoot_segment(key: String, segment: int, way: Vector3, impulse: float) -> void:
	var doll: ActiveRagdoll = (actors[key] as RagdollPerson).ragdoll
	doll.hit(segment, way.normalized() * impulse, doll.seg_com[segment] - way.normalized() * 0.08, true)

func _throw_at(key: String) -> void:
	var doll: ActiveRagdoll = (actors[key] as RagdollPerson).ragdoll
	var start: Vector3 = doll.com + Vector3(0, 0.3, 3.0)
	var body: RigidBody3D = _crate(start, 0.45, 20.0); var flight: float = 3.0 / 11.0
	body.linear_velocity = (doll.com + doll.com_vel * flight - start) / flight + Vector3(0, 4.905 * flight, 0)
	_later(6.0, func() -> void: # clear the pavement for the next lap
		if is_instance_valid(body): _crates.erase(body); body.queue_free())

# --- visitor ---------------------------------------------------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var m: InputEventMouseMotion = event
		if m.relative.length() > 2.0: _follow = Vector3.ZERO
		_yaw -= m.relative.x * 0.0025; _pitch = clampf(_pitch - m.relative.y * 0.0025, -1.4, 1.3)
	elif event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED: Input.mouse_mode = Input.MOUSE_MODE_CAPTURED; return
		match (event as InputEventMouseButton).button_index:
			MOUSE_BUTTON_LEFT: _fire(16.0, true)
			MOUSE_BUTTON_RIGHT: _fire(85.0, false)
			MOUSE_BUTTON_WHEEL_UP: _held_distance = minf(_held_distance + 0.25, 8.0)
			MOUSE_BUTTON_WHEEL_DOWN: _held_distance = maxf(_held_distance - 0.25, 1.2)
	elif event is InputEventKey and not (event as InputEventKey).echo:
		var key: InputEventKey = event
		if key.physical_keycode == KEY_E: _grab(key.pressed)
		if not key.pressed: return
		if key.physical_keycode >= KEY_1 and key.physical_keycode <= KEY_6: play_station(key.physical_keycode - KEY_1)
		match key.physical_keycode:
			KEY_F: _throw_crate()
			KEY_TAB: _toggle_body()
			KEY_T: Engine.time_scale = 0.2 if Engine.time_scale > 0.5 else 1.0
			KEY_G: overlay.visible = not overlay.visible
			KEY_H: help.visible = not help.visible
			KEY_R: _leave_body(); _cast()
			KEY_J: profile.rise_assist = 0.0 if profile.rise_assist > 0.0 else 0.9
			KEY_K:
				if focus != null: focus.ragdoll.set_limp(focus.ragdoll.state != ActiveRagdoll.State.LIMP)
			KEY_SPACE:
				if driven != null: _dive()
			KEY_ESCAPE: Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func _look() -> Vector3: return -camera.global_basis.z

func _pick(reach: float) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(camera.global_position, camera.global_position + _look() * reach)
	if driven != null: q.exclude = driven.ragdoll.rids
	return get_world_3d().direct_space_state.intersect_ray(q)

func _fire(impulse: float, wound: bool) -> void:
	var hit: Dictionary = _pick(60.0)
	if hit.is_empty(): return
	var body: Object = hit.collider
	if body.has_meta(&"active_ragdoll"):
		var doll: ActiveRagdoll = body.get_meta(&"active_ragdoll"); focus = doll.get_parent() as RagdollPerson
		doll.hit(int(body.get_meta(&"segment")), _look() * impulse, hit.position, wound)
	elif body is RigidBody3D: (body as RigidBody3D).apply_impulse(_look() * impulse, (hit.position as Vector3) - (body as RigidBody3D).global_position)

func _throw_crate() -> void:
	var body: RigidBody3D = _crate(camera.global_position + _look() * 0.8, 0.4, 18.0)
	body.linear_velocity = _look() * 12.0

func _grab(start: bool) -> void:
	_held = null
	if not start: return
	var hit: Dictionary = _pick(8.0)
	if hit.is_empty() or not hit.collider is RigidBody3D: return
	_held = hit.collider as RigidBody3D; _held_at = _held.global_transform.affine_inverse() * (hit.position as Vector3)
	_held_distance = camera.global_position.distance_to(hit.position)
	if _held.has_meta(&"active_ragdoll"):
		var doll: ActiveRagdoll = _held.get_meta(&"active_ragdoll"); focus = doll.get_parent() as RagdollPerson; doll.guide.release()

func _toggle_body() -> void:
	if driven != null: _leave_body(); return
	if focus == null: return
	driven = focus; driven.steered = true; driven.steer = Vector3.ZERO

func _leave_body() -> void:
	if driven != null: driven.steered = false; driven.steer = Vector3.ZERO
	driven = null

## Throws the driven character forward: guidance ends and only its momentum and muscles are left.
func _dive() -> void:
	var doll: ActiveRagdoll = driven.ragdoll
	if not doll.state in [ActiveRagdoll.State.GUIDED, ActiveRagdoll.State.STANDING]: return
	doll.guide.release()
	var way: Vector3 = (doll.facing() + Vector3.UP * 0.45).normalized()
	for i: int in 3: doll.bodies[i].apply_central_impulse(way * doll.mass * 2.6 * doll.seg_mass[i] / (doll.seg_mass[0] + doll.seg_mass[1] + doll.seg_mass[2]))
	doll.reactions.fall()

func _aim_camera() -> void: camera.global_basis = Basis.from_euler(Vector3(_pitch, _yaw, 0))

func _process(delta: float) -> void:
	_aim_camera()
	var real: float = delta / maxf(Engine.time_scale, 0.01)
	var move := Vector3(float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A)), 0, float(Input.is_physical_key_pressed(KEY_S)) - float(Input.is_physical_key_pressed(KEY_W)))
	var fast: bool = Input.is_physical_key_pressed(KEY_SHIFT)
	if move != Vector3.ZERO or driven != null: _follow = Vector3.ZERO
	if _follow != Vector3.ZERO and is_instance_valid(focus):
		_look_at = _look_at.lerp(focus.ragdoll.com, 1.0 - exp(-real * 5.0))
		camera.global_position = camera.global_position.lerp(Vector3(_look_at.x, maxf(_look_at.y, 0.9), _look_at.z) + _follow, 1.0 - exp(-real * 3.0))
		var to: Vector3 = (_look_at - camera.global_position).normalized(); _yaw = atan2(-to.x, -to.z); _pitch = asin(to.y)
	elif driven != null:
		var way: Vector3 = Basis(Vector3.UP, _yaw) * move
		driven.steer = way.normalized() * (5.6 if fast else 3.0) if way.length() > 0.1 else Vector3.ZERO
		var at: Vector3 = driven.ragdoll.com + Vector3.UP * 0.45
		camera.global_position = camera.global_position.lerp(at + camera.global_basis.z * 3.6 + camera.global_basis.x * 0.45, 1.0 - exp(-real * 14.0))
	else: camera.global_position += camera.global_basis * move.limit_length(1.0) * real * (12.0 if fast else 5.0)
	overlay.target = focus.ragdoll if focus != null else null
	_report()

func _physics_process(_delta: float) -> void:
	if not is_instance_valid(_held): return
	var at: Vector3 = _held.global_transform * _held_at; var want: Vector3 = camera.global_position + _look() * _held_distance
	var arm: Vector3 = at - _held.global_position; var v: Vector3 = _held.linear_velocity + _held.angular_velocity.cross(arm)
	_held.apply_force(((want - at) * 1800.0 - v * 90.0).limit_length(1100.0), arm)

# --- text ------------------------------------------------------------------------------------------------------

func _hud() -> void:
	var layer := CanvasLayer.new(); add_child(layer)
	info = Label.new(); info.position = Vector2(20, 16); layer.add_child(info)
	help = Label.new(); help.position = Vector2(20, 150); layer.add_child(help)
	for label: Label in [info, help]:
		label.add_theme_font_size_override(&"font_size", 15); label.add_theme_color_override(&"font_shadow_color", Color(0, 0, 0, 0.8)); label.add_theme_constant_override(&"shadow_offset_x", 1); label.add_theme_constant_override(&"shadow_offset_y", 1); label.focus_mode = Control.FOCUS_NONE
	var lines: PackedStringArray = []
	for i: int in STATIONS.size(): lines.append("%d  %s" % [i + 1, STATIONS[i]])
	help.text = "\n".join(lines) + "\n\nLeft click  shoot\nRight click  shove\nE  hold and drag\nF  throw a crate\nTab  take over the last one touched\n     WASD run, Shift sprint, Space dive\n\nWASD + mouse  fly\nT  slow motion\nG  balance overlay\nJ  help while getting up on/off\nK  switch muscles off/on\nR  reset     H  hide keys"
	var dot := Label.new(); dot.text = "+"; dot.set_anchors_preset(Control.PRESET_CENTER); dot.focus_mode = Control.FOCUS_NONE; dot.mouse_filter = Control.MOUSE_FILTER_IGNORE; layer.add_child(dot)

func _report() -> void:
	if focus == null or not is_instance_valid(focus) or not focus.ragdoll.built: return
	var d: ActiveRagdoll = focus.ragdoll
	var names: PackedStringArray = ["balancing", "guided run", "falling", "on the ground", "getting up", "muscles off"]
	info.text = "%d fps\n%s\noutside help: %s" % [Engine.get_frames_per_second(), names[d.state], "none" if d.helper_force < 1.0 else "%d N" % int(d.helper_force)]
	if d.state == ActiveRagdoll.State.STANDING: info.text += "\ncapture point %.2f m %s the feet\nsteps %d" % [absf(d.balance.capture_out), "outside" if d.balance.capture_out > 0.0 else "inside", d.balance.steps]
	if Engine.time_scale < 0.5: info.text += "\nslow motion"
	if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED: info.text += "\nclick to look around"
