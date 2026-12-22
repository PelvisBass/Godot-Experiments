class_name StreetVehicle
extends RigidBody3D
## Demo vehicle that drives along the X axis and starts over. A real 1100 kg body held on course by force.

var from: Vector3
var to: Vector3
var speed: float = 7.0
var color: Color = Color(0.2, 0.35, 0.6)
var _wait: float = 0.0
var _brake: float = 0.0

func _ready() -> void:
	mass = 1100.0; can_sleep = false; contact_monitor = true; max_contacts_reported = 8
	body_entered.connect(_on_body)
	axis_lock_angular_x = true; axis_lock_angular_y = true; axis_lock_angular_z = true; axis_lock_linear_y = true; axis_lock_linear_z = true
	gravity_scale = 0.0
	var paint := StandardMaterial3D.new(); paint.albedo_color = color; paint.metallic = 0.3; paint.roughness = 0.35
	var glass := StandardMaterial3D.new(); glass.albedo_color = Color(0.05, 0.07, 0.09); glass.roughness = 0.1
	var rubber := StandardMaterial3D.new(); rubber.albedo_color = Color(0.04, 0.04, 0.04)
	var dir: float = signf(to.x - from.x)
	_part(Vector3(4.2, 0.55, 1.75), Vector3(0, 0.62, 0), paint, true)
	_part(Vector3(1.9, 0.55, 1.5), Vector3(-0.35 * dir, 1.17, 0), glass, true)
	_part(Vector3(1.7, 0.06, 1.45), Vector3(-0.35 * dir, 1.47, 0), paint, false)
	# sloped bonnet and windscreen decide whether a body goes over or under
	_part(Vector3(1.1, 0.06, 1.6), Vector3(1.25 * dir, 0.93, 0), paint, true, -0.12 * dir)
	_part(Vector3(0.9, 0.05, 1.4), Vector3(0.85 * dir, 1.12, 0), glass, true, -0.65 * dir)
	for x: float in [-1.3, 1.3]:
		for z: float in [-0.8, 0.8]:
			var wheel := MeshInstance3D.new(); var c := CylinderMesh.new(); c.top_radius = 0.34; c.bottom_radius = 0.34; c.height = 0.22; wheel.mesh = c
			wheel.rotation.x = PI / 2.0; wheel.position = Vector3(x, 0.34, z); wheel.material_override = rubber; add_child(wheel)
	position = from

func _part(size: Vector3, at: Vector3, material: Material, solid: bool, pitch: float = 0.0) -> void:
	var m := MeshInstance3D.new(); var b := BoxMesh.new(); b.size = size; m.mesh = b; m.position = at; m.rotation.z = pitch; m.material_override = material; add_child(m)
	if not solid: return
	var c := CollisionShape3D.new(); var s := BoxShape3D.new(); s.size = size; c.shape = s; c.position = at; c.rotation.z = pitch; add_child(c)

func _physics_process(delta: float) -> void:
	if _wait > 0.0:
		_wait -= delta; linear_velocity = Vector3.ZERO
		return
	var dir: float = signf(to.x - from.x)
	_brake = maxf(0.0, _brake - delta)
	var goal: float = speed * dir if _brake == 0.0 else 0.0
	apply_central_force(Vector3(clampf((goal - linear_velocity.x) * mass * 4.0, -9000.0, 9000.0), 0, 0))
	if (to.x - global_position.x) * dir < 0.0: global_position = from; linear_velocity = Vector3.ZERO; _wait = 2.5

## The driver stops for whoever was hit.
func _on_body(other: Node) -> void:
	if other.has_meta(&"active_ragdoll"): _brake = 5.0
