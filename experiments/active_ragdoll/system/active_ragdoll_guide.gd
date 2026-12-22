class_name ActiveRagdollGuide
extends RefCounted
## Moves a character along with its animation while nothing has touched it.
##
## The joints follow the clip and a capped helper force on the trunk keeps the pelvis on it. This is the one place
## where a moving body gets outside help. `release()` drops it to zero, leaving the momentum and the muscles.

const Rig := preload("active_ragdoll_rig.gd")

var r: ActiveRagdoll
## Wanted ground velocity. The caller also plays a matching clip.
var velocity: Vector3
var _blend: float = 0.0
var _airborne: float = 0.0

func _init(owner: ActiveRagdoll) -> void: r = owner

## Starts guided movement. Only possible while on the feet.
func start() -> bool:
	if r.state == ActiveRagdoll.State.GUIDED: return true
	if r.state != ActiveRagdoll.State.STANDING or r.balance.capture_out > 0.02 or r.balance.height < 0.95: return false
	_blend = 0.0; _airborne = 0.0
	r.set_state(ActiveRagdoll.State.GUIDED)
	return true

func release() -> void:
	if r.state != ActiveRagdoll.State.GUIDED: return
	r.balance.reset(); r.helper_force = 0.0
	r.set_state(ActiveRagdoll.State.STANDING)

func process(delta: float) -> void:
	var p: ActiveRagdollProfile = r.profile
	_blend = move_toward(_blend, 1.0, delta * 4.0)
	if velocity.length() > 0.1: r.heading = rotate_toward(r.heading, atan2(velocity.x, velocity.z), delta * 5.0)
	var pelvis: Transform3D = r.xf[Rig.PELVIS]; var body: RigidBody3D = r.bodies[Rig.PELVIS]
	var ground: Dictionary = r.ground_below(pelvis.origin, 1.7 * r.rig.scale)
	if ground.is_empty() or (ground.position as Vector3).y < pelvis.origin.y - 1.35 * r.rig.scale:
		_airborne += delta
		if _airborne > 0.08: release(); return
	else: _airborne = 0.0
	# a foot caught on something pulls its joint open: that is a trip
	for i: int in range(Rig.THIGH_L, Rig.COUNT):
		if r.joint_gap(i) > 0.045 * r.rig.scale: release(); return
	var turn := Basis(Vector3.UP, r.heading)
	for i: int in range(1, Rig.COUNT):
		r.set_effort(i, 1.0, 0.04)
		r.aim(i, r.pose_relative(i), r.hold_up(i) if i < Rig.THIGH_L else Vector3.ZERO)
	# helper
	var floor_y: float = (ground.position as Vector3).y if not ground.is_empty() else pelvis.origin.y - r.pose_pelvis.y
	var force: Vector3 = (ActiveRagdoll.flat(velocity) - ActiveRagdoll.flat(r.com_vel)) * r.mass * 9.0
	force.y = ((floor_y + r.pose_pelvis.y - pelvis.origin.y) * 90.0 - body.linear_velocity.y * 14.0) * r.mass * 0.6 + r.mass * ActiveRagdoll.GRAVITY * 0.55
	force = (force * _blend).limit_length(p.guide_force)
	for i: int in 3: r.bodies[i].apply_central_force(force * r.seg_mass[i] / (r.seg_mass[0] + r.seg_mass[1] + r.seg_mass[2]))
	var err: Quaternion = (turn * r.pose_rot[0] * pelvis.basis.inverse()).get_rotation_quaternion()
	if err.w < 0.0: err = -err
	if err.get_angle() > 0.0001:
		body.apply_torque(((err.get_axis() * err.get_angle() * 900.0 - body.angular_velocity * 70.0) * _blend).limit_length(p.guide_torque))
	r.helper_force = force.length()
	# standing still again: hand over to balance, which needs no help
	if velocity.length() < 0.05 and r.time_in_state() > 0.5 and ActiveRagdoll.flat(r.com_vel).length() < 0.25 and r.foot_contact[0] > 0 and r.foot_contact[1] > 0: release()
	if r.tilt() > p.give_up_tilt: release()
