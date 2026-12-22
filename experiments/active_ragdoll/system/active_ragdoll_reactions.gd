class_name ActiveRagdollReactions
extends RefCounted
## What the body does about being hit, losing its balance, lying on the ground and getting up again.

const Rig := preload("active_ragdoll_rig.gd")

var r: ActiveRagdoll
## Direction of the current fall on the ground plane.
var fall_dir: Vector3 = Vector3.FORWARD
## Wound: segment, position in its space, seconds left, hand used.
var wound_segment: int = -1
var wound_local: Vector3
var wound_left: float = 0.0
var wound_hand: int = -1
var grips: Array[RID] = [RID(), RID()]
var grip_support: Array[ActiveRagdollSupport] = [null, null]
var grip_local: PackedVector3Array = [Vector3.ZERO, Vector3.ZERO]
var _grip_t: PackedFloat32Array = [0.0, 0.0]
var _grip_rest: PackedFloat32Array = [0.0, 0.0]
var _still: float = 0.0
## How far the body folds over a fresh wound, 0 to 1, and which way it turns.
var pain: float = 0.0
var _pain_goal: float = 0.0
## Failed attempts to get up since last standing.
var _tries: int = 0
var _rise_heading: float = 0.0
var _rise_from_back: bool = false

func _init(owner: ActiveRagdoll) -> void: r = owner

# --- hits ------------------------------------------------------------------------------------------------------

func on_hit(segment: int, impulse: Vector3, position: Vector3, wound: bool) -> void:
	_stun(segment, impulse.length() / r.profile.stun_impulse)
	if wound and r.profile.clutch_wounds:
		wound_segment = segment; wound_local = r.bodies[segment].global_transform.affine_inverse() * position
		wound_left = r.profile.clutch_time; wound_hand = _hand_for(segment)
		_pain_goal = clampf(impulse.length() / r.profile.stun_impulse, 0.4, 1.0)

func on_contact(segment: int, other: Node, speed: float) -> void:
	if r.state == ActiveRagdoll.State.STANDING and other is RigidBody3D and speed > 2.0:
		_stun(segment, speed * minf((other as RigidBody3D).mass, 12.0) * 0.5 / r.profile.stun_impulse)

func _stun(segment: int, amount: float) -> void:
	if segment == Rig.PELVIS:
		for leg: int in ActiveRagdoll.LEG: r.vigor[leg] = maxf(0.3, r.vigor[leg] - amount * 0.4)
		return
	_weaken(segment, amount)
	for near: int in r.rig.children[segment]: _weaken(near, amount * 0.6)
	# a leg that is hit gives way at the knee, whichever part of it was struck
	for leg: int in ActiveRagdoll.LEG:
		if segment >= leg and segment <= leg + 2: _weaken(leg + 1, amount * 1.2); _weaken(leg, amount * 0.7)

func _weaken(segment: int, amount: float) -> void:
	r.vigor[segment] = maxf(0.05, r.vigor[segment] - amount)
	r.stunned[segment] = maxf(r.stunned[segment], minf(amount, 1.5) * 0.22)

func _hand_for(segment: int) -> int:
	match segment:
		Rig.UARM_L, Rig.FARM_L, Rig.HAND_L: return 1
		Rig.UARM_R, Rig.FARM_R, Rig.HAND_R: return 0
	var at: Vector3 = r.bodies[segment].global_transform * wound_local
	return 0 if r.shoulder(0).distance_to(at) < r.shoulder(1).distance_to(at) else 1

## Hands that are not free for balancing: holding a support or a wound. Runs in every living state.
func hands(delta: float) -> void:
	r.balance.arm_busy = [0, 0]
	pain = move_toward(pain, _pain_goal if wound_left > 0.0 else 0.0, delta * (6.0 if wound_left > 0.0 else 0.8))
	_pain_goal = move_toward(_pain_goal, 0.35, delta * 0.3)
	for s: int in 2: _grip_rest[s] = maxf(0.0, _grip_rest[s] - delta)
	for s: int in 2:
		if grips[s].is_valid(): _hold(s, delta)
	if r.profile.grab_supports and r.state in [ActiveRagdoll.State.STANDING, ActiveRagdoll.State.FALLING]: _look_for_support()
	if wound_left > 0.0:
		wound_left -= delta
		var s: int = wound_hand
		if r.balance.arm_busy[s] == 0 and r.balance.alarm < 0.75 and r.state != ActiveRagdoll.State.FALLING:
			var x: Transform3D = r.xf[wound_segment]; var at: Vector3 = x * wound_local
			var out: Vector3 = (at - r.seg_com[wound_segment]).normalized()
			var target: Vector3 = at + out * 0.03
			if r.shoulder(s).distance_to(target) < (r.rig.uarm_len + r.rig.farm_len) * 1.35:
				r.balance.arm_busy[s] = 1
				_arm_effort(s, 0.7, 0.07)
				# the wrist stays one hand length short of the wound
				var from: Vector3 = (target - r.xf[ActiveRagdoll.ARM[s] + 1].origin).normalized()
				r.reach(s, target - from * 0.08 * r.rig.scale, _elbow_out(s))

func _elbow_out(s: int) -> Vector3:
	var x: Basis = r.xf[Rig.CHEST].basis
	return (x.x * (1.0 if s == 0 else -1.0) - x.y * 0.6 - x.z * 0.3).normalized()

func _arm_effort(s: int, effort: float, damping: float) -> void:
	for k: int in 3: r.set_effort(ActiveRagdoll.ARM[s] + k, effort, damping)

# --- holding on ------------------------------------------------------------------------------------------------

func _look_for_support() -> void:
	if r.balance.alarm < 0.3 and r.state == ActiveRagdoll.State.STANDING: return
	for s: int in 2:
		if grips[s].is_valid() or _grip_rest[s] > 0.0: continue
		var best: ActiveRagdollSupport = null; var near: float = r.profile.grab_reach * r.rig.scale; var at: Vector3
		for node: Node in r.get_tree().get_nodes_in_group(ActiveRagdollSupport.GROUP):
			var support: ActiveRagdollSupport = node as ActiveRagdollSupport
			var ahead: Vector3 = r.shoulder(s) + r.seg_vel[Rig.CHEST] * 0.12
			var q: Vector3 = support.closest(ahead + Vector3.DOWN * 0.3)
			var d: float = q.distance_to(ahead)
			if d < near: near = d; best = support; at = q
		if best == null: continue
		r.balance.arm_busy[s] = 1
		_arm_effort(s, 1.0, 0.04)
		var hand: Vector3 = r.seg_com[ActiveRagdoll.ARM[s] + 2]
		r.reach(s, at - (at - r.xf[ActiveRagdoll.ARM[s] + 1].origin).normalized() * 0.09 * r.rig.scale, _elbow_out(s))
		if hand.distance_to(at) < 0.11 * r.rig.scale: _grip(s, best, at)

func _grip(s: int, support: ActiveRagdollSupport, at: Vector3) -> void:
	var hand: RigidBody3D = r.bodies[ActiveRagdoll.ARM[s] + 2]; var other: PhysicsBody3D = support.body()
	var j: RID = PhysicsServer3D.joint_create()
	var palm: Vector3 = hand.global_transform.affine_inverse() * r.seg_com[ActiveRagdoll.ARM[s] + 2]
	grip_local[s] = other.global_transform.affine_inverse() * at
	PhysicsServer3D.joint_make_generic_6dof(j, other.get_rid(), Transform3D(Basis(), grip_local[s]), hand.get_rid(), Transform3D(Basis(), palm))
	PhysicsServer3D.joint_disable_collisions_between_bodies(j, true)
	for a: int in 3:
		var axis: Vector3.Axis = a as Vector3.Axis
		PhysicsServer3D.generic_6dof_joint_set_flag(j, axis, PhysicsServer3D.G6DOF_JOINT_FLAG_ENABLE_LINEAR_LIMIT, false)
		PhysicsServer3D.generic_6dof_joint_set_flag(j, axis, PhysicsServer3D.G6DOF_JOINT_FLAG_ENABLE_ANGULAR_LIMIT, false)
		PhysicsServer3D.generic_6dof_joint_set_flag(j, axis, PhysicsServer3D.G6DOF_JOINT_FLAG_ENABLE_LINEAR_SPRING, true)
		PhysicsServer3D.generic_6dof_joint_set_param(j, axis, PhysicsServer3D.G6DOF_JOINT_LINEAR_SPRING_STIFFNESS, 20000.0)
		PhysicsServer3D.generic_6dof_joint_set_param(j, axis, PhysicsServer3D.G6DOF_JOINT_LINEAR_SPRING_DAMPING, 400.0)
		# grip strength: beyond this the hand slides off
		PhysicsServer3D.generic_6dof_joint_set_param(j, axis, PhysicsServer3D.G6DOF_JOINT_LINEAR_DRIVE_FORCE_LIMIT, r.profile.grip_force)
	grips[s] = j; grip_support[s] = support; _grip_t[s] = 0.0

func _hold(s: int, delta: float) -> void:
	if not is_instance_valid(grip_support[s]): release(s); return
	_grip_t[s] += delta
	var at: Vector3 = grip_support[s].body().global_transform * grip_local[s]
	var slip: float = r.seg_com[ActiveRagdoll.ARM[s] + 2].distance_to(at)
	var safe: bool = r.state == ActiveRagdoll.State.STANDING and r.balance.alarm < 0.05 and _grip_t[s] > 1.2
	if slip > 0.13 or safe or r.state in [ActiveRagdoll.State.RISING, ActiveRagdoll.State.GUIDED, ActiveRagdoll.State.LIMP] or _grip_t[s] > 6.0:
		release(s); return
	r.balance.arm_busy[s] = 1
	_arm_effort(s, 1.0, 0.09)
	# pull the shoulder back over the feet: the arm aims for the pose it would have if the body were there
	var i: int = ActiveRagdoll.ARM[s]
	var back: Vector3 = (ActiveRagdoll.flat(r.balance.pressure - r.com) * 0.8).limit_length(0.25) + Vector3(0, 0.05, 0)
	var arm: Array[Basis] = r.solve_arm(s, r.xf[i].origin + back, r.xf[i + 2].origin, _elbow_out(s))
	var pull: Vector3 = -back * 900.0
	r.aim(i, r.xf[Rig.CHEST].basis.inverse() * arm[0], (r.xf[i + 2].origin - r.xf[i].origin).cross(pull)); r.aim(i + 1, arm[0].inverse() * arm[1], (r.xf[i + 2].origin - r.xf[i + 1].origin).cross(pull)); r.aim(i + 2, Basis.IDENTITY)

func release(s: int) -> void:
	if grips[s].is_valid(): PhysicsServer3D.free_rid(grips[s])
	grips[s] = RID(); grip_support[s] = null; _grip_rest[s] = 0.8

func release_all() -> void:
	for s: int in 2: release(s)

# --- falling ---------------------------------------------------------------------------------------------------

func fall() -> void:
	_still = 0.0; r.balance.swing = -1; r.balance.alarm = 1.0
	r.set_state(ActiveRagdoll.State.FALLING)

func process(delta: float) -> void:
	match r.state:
		ActiveRagdoll.State.FALLING: _falling(delta)
		ActiveRagdoll.State.DOWN: _lying(delta)
		ActiveRagdoll.State.RISING: _rising()

## Keeps the crown of the head up, whichever way the body is turned.
func aim_head(effort: float) -> void:
	r.set_effort(Rig.HEAD, effort)
	var level: Basis = Basis(Vector3.UP, r.heading) * r.pose_rot[Rig.HEAD]
	var up: Vector3 = r.xf[Rig.CHEST].basis.y
	if up.y < 0.5: # far over: lift the head away from the ground instead of levelling it
		var lift: Vector3 = (up + Vector3.UP * 0.9).normalized()
		level = Basis(Quaternion(up, lift)) * r.xf[Rig.CHEST].basis
	r.aim(Rig.HEAD, r.xf[Rig.CHEST].basis.inverse() * level, r.hold_up(Rig.HEAD))

func _falling(delta: float) -> void:
	var lean: Vector3 = ActiveRagdoll.flat(r.xf[Rig.CHEST].basis.y)
	var way: Vector3 = ActiveRagdoll.flat(r.com_vel) + lean * 1.5
	if way.length() > 0.2: fall_dir = way.normalized()
	var chest: Basis = r.xf[Rig.CHEST].basis
	var back: float = clampf(-fall_dir.dot(ActiveRagdoll.flat(chest.z).normalized()), -1.0, 1.0)
	# trunk curls when going backwards, stays long when going forwards
	for i: int in [Rig.ABDOMEN, Rig.CHEST]:
		r.set_effort(i, 0.55); r.aim(i, Basis(Vector3.RIGHT, 0.12 + 0.28 * maxf(back, 0.0)))
	aim_head(0.9)
	# legs give way at hip and knee
	for s: int in 2:
		var leg: int = ActiveRagdoll.LEG[s]
		var knee: float = 0.75 if s == 0 else 0.5
		for k: int in 3: r.set_effort(leg + k, 0.28, 0.12)
		r.aim(leg, Basis(Vector3.RIGHT, -0.35 - 0.45 * maxf(back, 0.0))); r.aim(leg + 1, Basis(Vector3.RIGHT, knee)); r.aim(leg + 2, Basis.IDENTITY)
	hands(delta)
	var lat: Vector3 = Vector3.UP.cross(fall_dir)
	for s: int in 2:
		if r.balance.arm_busy[s] != 0: continue
		if not r.profile.brace: _relax_arm(s, 0.1); continue
		_brace_arm(s, lat)
	var slow: bool = r.com_vel.length() < 0.4
	_still = _still + delta if slow else maxf(0.0, _still - delta)
	if (_still > 0.35 and _near_ground()) or _still > 2.5: # on the ground, or hanging over something
		release_all(); r.set_state(ActiveRagdoll.State.DOWN)

## Puts the hand where the shoulder is going to meet the ground, with a springy elbow.
func _brace_arm(s: int, lat: Vector3) -> void:
	var from: Vector3 = r.shoulder(s); var side: float = 1.0 if (from - r.seg_com[Rig.CHEST]).dot(lat) > 0.0 else -1.0
	var v: Vector3 = r.seg_vel[Rig.CHEST]
	var spot: Vector3 = from + fall_dir * 0.32 * r.rig.scale + lat * side * 0.10 + ActiveRagdoll.flat(v) * 0.08
	var ground: Dictionary = r.ground_below(spot + Vector3.UP * 0.2, 2.5)
	if ground.is_empty(): _relax_arm(s, 0.3); return
	spot = (ground.position as Vector3) + Vector3.UP * 0.05
	_arm_effort(s, 0.75, 0.10)
	r.reach(s, spot, (Vector3.UP * 0.3 + lat * side - fall_dir * 0.5).normalized())

func _relax_arm(s: int, effort: float) -> void:
	_arm_effort(s, effort, 0.1)
	var i: int = ActiveRagdoll.ARM[s]
	r.aim(i, r.pose_relative(i)); r.aim(i + 1, Basis(Vector3(0, -1.0 if s == 0 else 1.0, 0), 0.5)); r.aim(i + 2, Basis.IDENTITY)

func _near_ground() -> bool:
	return not r.ground_below(r.xf[0].origin, 0.55 * r.rig.scale).is_empty()

func _lying(delta: float) -> void:
	var t: float = r.time_in_state()
	r.set_all_effort(lerpf(0.25, 0.08, clampf(t * 2.0, 0.0, 1.0)))
	aim_head(0.35)
	for s: int in 2:
		var leg: int = ActiveRagdoll.LEG[s]
		r.aim(leg, Basis(Vector3.RIGHT, -0.3)); r.aim(leg + 1, Basis(Vector3.RIGHT, 0.5)); r.aim(leg + 2, Basis.IDENTITY)
	hands(delta)
	for s: int in 2:
		if r.balance.arm_busy[s] == 0: _relax_arm(s, 0.1)
	if not _near_ground() and r.com_vel.length() > 1.0: fall(); return
	if r.profile.get_up and t > (r.profile.down_time if _tries == 0 else 0.5) and wound_left < 1.0: _start_rise()

# --- getting up ------------------------------------------------------------------------------------------------

func _start_rise() -> void:
	var chest: Basis = r.xf[Rig.CHEST].basis
	_rise_from_back = chest.z.y > 0.0
	var ahead: Vector3 = ActiveRagdoll.flat(-chest.y if _rise_from_back else chest.y)
	if ahead.length() < 0.3: ahead = ActiveRagdoll.flat(r.xf[0].basis.z)
	_rise_heading = atan2(ahead.x, ahead.z)
	if _tries > 1: _rise_heading += 1.3 * _tries # something is in the way, so try facing elsewhere
	r.heading = _rise_heading
	release_all(); r.set_state(ActiveRagdoll.State.RISING)

## Gathers the legs under the body and lifts it to a crouch, helped by a capped force. From the crouch on the
## balance controller stands up by itself.
func _rising() -> void:
	var t: float = r.time_in_state(); var k: float = r.rig.scale
	var pelvis: Transform3D = r.xf[0]; var ground: Dictionary = r.ground_below(pelvis.origin + Vector3.UP * 0.1, 1.5)
	if ground.is_empty() or t > 3.6: _tries += 1; r.set_state(ActiveRagdoll.State.DOWN); return
	var floor_y: float = (ground.position as Vector3).y
	var turn := Basis(Vector3.UP, _rise_heading); var gather: float = smoothstep(0.0, 0.8, t); var lift: float = smoothstep(0.35, 1.5, t)
	r.set_all_effort(lerpf(0.35, 1.0, gather))
	# trunk leans over the feet
	for i: int in [Rig.ABDOMEN, Rig.CHEST]: r.aim(i, Basis(Vector3.RIGHT, 0.22), r.hold_up(i))
	aim_head(0.6)
	var goal: Basis = turn * Basis(Vector3.RIGHT, 0.55)
	var middle: Vector3 = ActiveRagdoll.flat(pelvis.origin) + turn * Vector3(0, 0, 0.10) * k
	for s: int in 2:
		var leg: int = ActiveRagdoll.LEG[s]; var side: float = 1.0 if s == 0 else -1.0
		var ankle: Vector3 = middle + turn * Vector3(0.13 * side, 0, 0.10 * side) * k
		# each foot looks for its own floor, so this works on steps too
		var under: Dictionary = r.ground_below(Vector3(ankle.x, pelvis.origin.y + 0.1, ankle.z), 1.2 * k)
		ankle.y = (floor_y if under.is_empty() else (under.position as Vector3).y) + r.rig.rest_pos[Rig.FOOT_L].y + 0.01
		var ik: Array[Basis] = r.solve_leg(s, r.xf[leg].origin, ankle, turn * Vector3(0.25 * side, 0, 1).normalized())
		r.aim(leg, pelvis.basis.inverse() * ik[0]); r.aim(leg + 1, ik[0].inverse() * ik[1]); r.aim(leg + 2, ik[1].inverse() * turn)
		# hands push against the ground in front, or behind when sitting up
		var palm: Vector3 = ActiveRagdoll.flat(r.shoulder(s)) + turn * Vector3(0.12 * side, 0, 0.18 if not _rise_from_back else -0.2) * k
		palm.y = floor_y + 0.05
		_arm_effort(s, lerpf(0.8, 0.4, lift), 0.09)
		r.reach(s, palm, turn * Vector3(side, 0.2, -0.5))
	# helper
	var weight: float = r.mass * ActiveRagdoll.GRAVITY
	# lifts the hips to a crouch, or the shoulders first while the trunk hangs down
	var hang: float = clampf((r.tilt() - 0.6) / 1.0, 0.0, 1.0); var chest: Vector3 = r.xf[Rig.CHEST].origin
	var want: float = floor_y + lerpf(0.2, 0.56, lift) * k + hang * (r.rig.rest_pos[Rig.CHEST].y - r.rig.rest_pos[0].y)
	var vy: float = lerpf(r.bodies[0].linear_velocity.y, r.bodies[Rig.CHEST].linear_velocity.y, hang)
	var force := Vector3(0, ((want - lerpf(pelvis.origin.y, chest.y, hang)) * 60.0 - vy * 10.0) * r.mass * 0.7 + weight * 0.55, 0)
	force -= ActiveRagdoll.flat(r.com_vel) * r.mass * 4.0
	var feet: Vector3 = ActiveRagdoll.flat(r.balance.sole(0) + r.balance.sole(1)) * 0.5
	force += (feet - ActiveRagdoll.flat(r.com)).limit_length(0.45) * r.mass * 16.0 * lift
	force = (force * gather).limit_length(weight * r.profile.rise_assist)
	var by_chest: float = lerpf(1.0 / 3.0, 0.85, hang)
	for i: int in 3: r.bodies[i].apply_central_force(force * (by_chest if i == Rig.CHEST else (1.0 - by_chest) * 0.5))
	r.helper_force = force.length()
	if r.profile.rise_assist > 0.0:
		var err: Quaternion = (goal * pelvis.basis.inverse()).get_rotation_quaternion()
		if err.w < 0.0: err = -err
		var turn_by: Vector3 = err.get_axis() * err.get_angle() * 320.0 if err.get_angle() > 0.0001 else Vector3.ZERO
		r.bodies[0].apply_torque(((turn_by - r.bodies[0].angular_velocity * 45.0) * gather).limit_length(220.0 * r.profile.rise_assist))
	var planted: bool = r.foot_contact[0] > 0 and r.foot_contact[1] > 0
	var h: float = (pelvis.origin.y - minf(r.balance.sole(0).y, r.balance.sole(1).y)) / r.rig.rest_pos[0].y
	if t > 1.2 and planted and h > 0.5 and r.tilt() < 0.95:
		var area: PackedVector2Array = []
		for s: int in 2: r.balance.sole_points(s, area)
		if ActiveRagdollBalance.outside(ActiveRagdoll.flat(r.com + r.com_vel * 0.3), Geometry2D.convex_hull(area)) < 0.06:
			_tries = 0; r.balance.reset(h * 1.02); r.set_state(ActiveRagdoll.State.STANDING)
