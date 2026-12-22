class_name FluidBuoyancyBody
extends Node3D

## Drop-in multi-point buoyancy & two-way splash coupling component.
## Attach as a child of any RigidBody3D to float, drift with SWE currents,
## and displace waves/wakes back into a FluidWaterDomain.

@export var domain_path: NodePath
@export var half_extents: Vector3 = Vector3(0.24, 0.24, 0.24)
@export var fluid_density: float = 1000.0
@export var displaced_volume: float = 0.095
@export var linear_drag: float = 2.8
@export var angular_drag: float = 2.2
@export var splash_strength: float = 1.15

var _body: RigidBody3D
var _domain: FluidWaterDomain
var _sample_offsets: Array[Vector3] = []
var _was_submerged: bool = false


func _ready() -> void:
	_body = get_parent() as RigidBody3D
	_rebuild_sample_points()
	call_deferred("_resolve_domain")


func _resolve_domain() -> void:
	if not domain_path.is_empty():
		_domain = get_node_or_null(domain_path) as FluidWaterDomain
	if _domain == null and is_inside_tree():
		_domain = _find_domain(get_tree().root)


func _find_domain(node: Node) -> FluidWaterDomain:
	if node is FluidWaterDomain:
		return node as FluidWaterDomain
	for c in node.get_children():
		var found := _find_domain(c)
		if found != null:
			return found
	return null


func _rebuild_sample_points() -> void:
	_sample_offsets.clear()
	var hx: float = half_extents.x * 0.85
	var hy: float = half_extents.y * 0.85
	var hz: float = half_extents.z * 0.85
	for sx in [-1.0, 1.0]:
		for sy in [-1.0, 1.0]:
			for sz in [-1.0, 1.0]:
				_sample_offsets.append(Vector3(sx * hx, sy * hy, sz * hz))


func _physics_process(_delta: float) -> void:
	if not is_instance_valid(_body) or not is_instance_valid(_domain):
		return
	if not _body.is_inside_tree() or not _domain.is_inside_tree():
		return

	var n_pts: int = _sample_offsets.size()
	if n_pts == 0:
		return

	var point_vol: float = displaced_volume / float(n_pts)
	var point_height: float = maxf(half_extents.y, 0.08)
	var submerged_count: int = 0
	var avg_water_vel := Vector2.ZERO
	var total_sub_ratio: float = 0.0

	var xform: Transform3D = _body.global_transform
	var g: float = _domain.gravity

	for local_off in _sample_offsets:
		var wp: Vector3 = xform * local_off
		var sample: Dictionary = _domain.sample_water_at(wp)
		if not (sample["inside"] as bool):
			continue
		var h: float = sample["depth"] as float
		if h <= 0.004:
			continue
		var eta: float = sample["eta"] as float
		var sub_depth: float = eta - wp.y
		if sub_depth <= 0.0:
			continue

		submerged_count += 1
		var sub_frac: float = clampf(sub_depth / point_height, 0.0, 1.0)
		total_sub_ratio += sub_frac / float(n_pts)
		var water_vel: Vector2 = sample["velocity"] as Vector2
		avg_water_vel += water_vel

		# Archimedes upward buoyant force at offset
		var buoy_f := Vector3(0.0, fluid_density * g * point_vol * sub_frac, 0.0)
		var rel_pos: Vector3 = wp - _body.global_position
		_body.apply_force(buoy_f, rel_pos)

		# Point hydrodynamic drag relative to moving SWE current
		var pt_vel: Vector3 = _body.linear_velocity + _body.angular_velocity.cross(rel_pos)
		var rel_vel: Vector3 = pt_vel - Vector3(water_vel.x, 0.0, water_vel.y)
		var drag_f: Vector3 = -rel_vel * (linear_drag * sub_frac * _body.mass / float(n_pts))
		_body.apply_force(drag_f, rel_pos)

	if submerged_count > 0:
		# Angular water damping
		_body.apply_torque(-_body.angular_velocity * (angular_drag * total_sub_ratio * _body.mass * 0.25))

		# Two-way fluid coupling: splash on entry / bobbing + wake when moving laterally
		var lin_v: Vector3 = _body.linear_velocity
		var water_v: Vector2 = avg_water_vel / float(submerged_count)
		var rel_xz := Vector2(lin_v.x - water_v.x, lin_v.z - water_v.y)
		var impact_v: float = maxf(0.0, -lin_v.y)
		var rad: float = maxf(half_extents.x, half_extents.z) * 1.35

		var entry_boost: float = 1.6 if (not _was_submerged and impact_v > 0.35) else 1.0
		var radial_push: float = impact_v * splash_strength * entry_boost
		var wake_push: Vector2 = rel_xz * (0.45 * splash_strength * total_sub_ratio)

		if radial_push > 0.06 or wake_push.length() > 0.06:
			var foam_in: float = clampf(radial_push * 0.45 + wake_push.length() * 0.25, 0.0, 1.2)
			_domain.queue_impulse(_body.global_position, rad, radial_push, wake_push, foam_in, 0.0)
		_was_submerged = true
	else:
		_was_submerged = false
