class_name ActiveRagdoll
extends Node3D
## A physically simulated, self-balancing character driven by muscles.
##
## Point it at a humanoid Skeleton3D. It builds 16 rigid bodies joined by torque-limited joint drives, reads the
## animated pose as the pose to aim for, and writes the simulated pose back to the skeleton. While standing,
## stumbling, falling or lying no outside force acts on the body; only guided movement and getting up use a helper
## force, which is capped by the profile and reported in `helper_force`.

enum State { STANDING, GUIDED, FALLING, DOWN, RISING, LIMP }
signal state_changed(state: State)
@warning_ignore("unused_signal") # emitted by ActiveRagdollBalance
signal stepped(side: int, position: Vector3)
signal was_hit(segment: int, impulse: Vector3)

const Rig := preload("active_ragdoll_rig.gd")
## Largest joint gap in metres that is shown on the skeleton.
const MAX_DRAWN_GAP: float = 0.015
const GRAVITY: float = 9.81
const SOLVER_STEPS: String = "physics/jolt_physics_3d/simulation/velocity_steps"
const LEG: PackedInt32Array = [Rig.THIGH_L, Rig.THIGH_R]
const ARM: PackedInt32Array = [Rig.UARM_L, Rig.UARM_R]

@export var skeleton_path: NodePath
@export var profile: ActiveRagdollProfile
## Kept under the character while it moves, for cameras and game logic. Must not be a parent of physics bodies.
@export var follow_root: NodePath

var state: State = State.STANDING
var rig: ActiveRagdollRig
var skeleton: Skeleton3D
var bodies: Array[RigidBody3D] = []
var rids: Array[RID] = []
## Animated pose, model space: rotation from rest for each segment, and pelvis position.
var pose_rot: Array[Basis] = []
var pose_pelvis: Vector3
var pose_feet: PackedVector3Array = [Vector3.ZERO, Vector3.ZERO]
var heading: float = 0.0
var time: float = 0.0
# Measured every tick
var xf: Array[Transform3D] = []
var seg_com: PackedVector3Array = []
var seg_vel: PackedVector3Array = []
var seg_mass: PackedFloat32Array = []
var mass: float = 0.0
var com: Vector3
var com_vel: Vector3
var foot_contact: PackedInt32Array = [0, 0]
## Newtons of outside help applied this tick. Zero whenever the body is on its own.
var helper_force: float = 0.0
## 1 is healthy; a hit lowers it and it recovers over time.
var vigor: PackedFloat32Array = []
## Seconds before a weakened joint starts to recover.
var stunned: PackedFloat32Array = []
var balance: ActiveRagdollBalance
var reactions: ActiveRagdollReactions
var guide: ActiveRagdollGuide
var built: bool = false

var _joints: Array[RID] = []
var _k: PackedFloat32Array = []
var _limit_now: PackedFloat32Array = []
var _damp_now: PackedFloat32Array = []
var _effort: PackedFloat32Array = []
var _damp_scale: PackedFloat32Array = []
var _com_local: PackedVector3Array = []
var _modifier: ActiveRagdollPoseModifier
var _state_time: float = 0.0

func _ready() -> void:
	process_physics_priority = -50
	if profile == null: profile = ActiveRagdollProfile.new()
	if Engine.physics_ticks_per_second < 100 and int(ProjectSettings.get_setting(SOLVER_STEPS, 10)) < 30:
		push_warning("ActiveRagdoll cannot balance at %d physics ticks per second with so few solver steps. Set %s to 40 in the project settings, or use 120 ticks." % [Engine.physics_ticks_per_second, SOLVER_STEPS])
	if skeleton_path.is_empty(): return
	skeleton = get_node(skeleton_path) as Skeleton3D
	setup()

func setup() -> void:
	if built: return
	rig = Rig.from_skeleton(skeleton)
	if rig.error != "":
		push_error("ActiveRagdoll: " + rig.error)
		return
	for i: int in Rig.COUNT: pose_rot.append(Basis.IDENTITY)
	read_pose()
	_build()
	balance = ActiveRagdollBalance.new(self)
	reactions = ActiveRagdollReactions.new(self)
	guide = ActiveRagdollGuide.new(self)
	_modifier = ActiveRagdollPoseModifier.new(); _modifier.ragdoll = self
	skeleton.modifier_callback_mode_process = Skeleton3D.MODIFIER_CALLBACK_MODE_PROCESS_PHYSICS
	skeleton.add_child(_modifier)
	built = true
	_sense()

func _exit_tree() -> void:
	for j: RID in _joints:
		if j.is_valid(): PhysicsServer3D.free_rid(j)
	_joints.clear()
	if reactions: reactions.release_all()

## Distance between the two halves of joint `i`. Zero when the solver keeps up.
func joint_gap(i: int) -> float: return (xf[Rig.PARENT[i]] * rig.anchor[i]).distance_to(xf[i].origin)

## Reads the animated pose of the skeleton. Called by the pose modifier, before it writes the simulated pose.
func read_pose() -> void:
	for i: int in Rig.COUNT:
		var g: Transform3D = skeleton.get_bone_global_pose(rig.bone[i])
		pose_rot[i] = g.basis.orthonormalized() * rig.rest_basis[i].inverse()
		if i == Rig.PELVIS: pose_pelvis = g.origin
		elif i == Rig.FOOT_L: pose_feet[0] = g.origin
		elif i == Rig.FOOT_R: pose_feet[1] = g.origin
	for i: int in ARM: pose_rot[i] = rig.roll_to_hinge(i, pose_rot[i], pose_rot[i + 1])

## Writes the simulated pose. Only valid inside the skeleton's modification step.
func write_pose() -> void:
	var inv: Transform3D = skeleton.global_transform.affine_inverse()
	var drawn: Array[Transform3D] = []
	for i: int in Rig.COUNT:
		var at: Transform3D = bodies[i].global_transform
		if i > 0: # a violent hit can open a joint for a few ticks; do not stretch the skin with it
			var socket: Vector3 = drawn[Rig.PARENT[i]] * rig.anchor[i]
			at.origin = socket + (at.origin - socket).limit_length(MAX_DRAWN_GAP)
		drawn.append(at)
		var x: Transform3D = inv * at
		skeleton.set_bone_global_pose(rig.bone[i], Transform3D(x.basis.orthonormalized() * rig.rest_basis[i], x.origin))

func _build() -> void:
	var base: Transform3D = skeleton.global_transform.orthonormalized()
	heading = atan2(base.basis.z.x, base.basis.z.z)
	var placed: Array[Transform3D] = []
	var lowest: float = INF
	for i: int in Rig.COUNT:
		if i == 0: placed.append(Transform3D(pose_rot[0], pose_pelvis))
		else: placed.append(Transform3D(pose_rot[i], placed[Rig.PARENT[i]] * rig.anchor[i]))
		if i == Rig.FOOT_L or i == Rig.FOOT_R:
			for k: int in 4: lowest = minf(lowest, (placed[i] * rig.sole_corner(k)).y)
	for i: int in Rig.COUNT:
		var part: Array = rig.make_shape(i)
		var body := RigidBody3D.new(); body.name = Rig.NAMES[i]; body.top_level = true
		var shape := CollisionShape3D.new(); shape.shape = part[0]; shape.transform = Transform3D(part[2] as Basis, part[1] as Vector3)
		body.add_child(shape)
		body.mass = Rig.MASS[i] * profile.mass
		body.can_sleep = false
		body.collision_layer = profile.collision_layer; body.collision_mask = profile.collision_mask
		body.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE; body.angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
		body.linear_damp = 0.0; body.angular_damp = 0.05
		var foot: bool = i == Rig.FOOT_L or i == Rig.FOOT_R
		var mat := PhysicsMaterial.new(); mat.friction = profile.foot_friction if foot else profile.body_friction
		body.physics_material_override = mat
		body.contact_monitor = true; body.max_contacts_reported = 6
		body.set_meta(&"active_ragdoll", self); body.set_meta(&"segment", i)
		var at: Transform3D = placed[i]; at.origin.y += 0.002 - lowest
		body.transform = base * at
		add_child(body)
		body.body_entered.connect(_on_contact.bind(i))
		bodies.append(body); rids.append(body.get_rid()); _com_local.append(part[1]); seg_mass.append(body.mass); mass += body.mass
		xf.append(body.global_transform); seg_com.append(Vector3.ZERO); seg_vel.append(Vector3.ZERO)
		vigor.append(1.0); stunned.append(0.0); _effort.append(1.0); _damp_scale.append(profile.damping); _limit_now.append(-1.0); _damp_now.append(-1.0)
		_k.append(Rig.STIFFNESS[i] * profile.stiffness * profile.mass / 75.0); _joints.append(RID())
	for i: int in range(1, Rig.COUNT): _make_joint(i)
	for i: int in Rig.COUNT: # neighbours two joints apart overlap in normal poses
		var grand: int = Rig.PARENT[Rig.PARENT[i]] if i > 0 and Rig.PARENT[i] >= 0 else -1
		if grand >= 0: bodies[i].add_collision_exception_with(bodies[grand])
	bodies[Rig.THIGH_L].add_collision_exception_with(bodies[Rig.THIGH_R])
	for i: int in [Rig.THIGH_L, Rig.THIGH_R]: bodies[i].add_collision_exception_with(bodies[Rig.ABDOMEN])

func _make_joint(i: int) -> void:
	var p: int = Rig.PARENT[i]
	var lim: Array = rig.limits(i)
	var joint: RID = PhysicsServer3D.joint_create()
	_joints[i] = joint
	PhysicsServer3D.joint_make_generic_6dof(joint, rids[p], Transform3D(lim[0] as Basis, rig.anchor[i]), rids[i], Transform3D(lim[1] as Basis, Vector3.ZERO))
	PhysicsServer3D.joint_disable_collisions_between_bodies(joint, true)
	for a: int in 3:
		var axis: Vector3.Axis = a as Vector3.Axis
		# Joints made on the server leave the position free unless it is locked explicitly.
		PhysicsServer3D.generic_6dof_joint_set_flag(joint, axis, PhysicsServer3D.G6DOF_JOINT_FLAG_ENABLE_LINEAR_LIMIT, true)
		PhysicsServer3D.generic_6dof_joint_set_param(joint, axis, PhysicsServer3D.G6DOF_JOINT_LINEAR_LOWER_LIMIT, 0.0)
		PhysicsServer3D.generic_6dof_joint_set_param(joint, axis, PhysicsServer3D.G6DOF_JOINT_LINEAR_UPPER_LIMIT, 0.0)
		PhysicsServer3D.generic_6dof_joint_set_flag(joint, axis, PhysicsServer3D.G6DOF_JOINT_FLAG_ENABLE_ANGULAR_LIMIT, true)
		# The engine measures limits with the opposite sign to rotations.
		PhysicsServer3D.generic_6dof_joint_set_param(joint, axis, PhysicsServer3D.G6DOF_JOINT_ANGULAR_LOWER_LIMIT, -(lim[3] as Vector3)[a])
		PhysicsServer3D.generic_6dof_joint_set_param(joint, axis, PhysicsServer3D.G6DOF_JOINT_ANGULAR_UPPER_LIMIT, -(lim[2] as Vector3)[a])
		PhysicsServer3D.generic_6dof_joint_set_flag(joint, axis, PhysicsServer3D.G6DOF_JOINT_FLAG_ENABLE_ANGULAR_SPRING, true)
		PhysicsServer3D.generic_6dof_joint_set_param(joint, axis, PhysicsServer3D.G6DOF_JOINT_ANGULAR_SPRING_STIFFNESS, _k[i])
	_drive_params(i)
	aim(i, xf[p].basis.inverse() * xf[i].basis)

func _drive_params(i: int) -> void:
	var limit: float = maxf(Rig.STRENGTH[i] * profile.strength * profile.mass / 75.0 * vigor[i] * _effort[i], 0.5)
	var damp: float = _k[i] * _damp_scale[i]
	if absf(limit - _limit_now[i]) > 0.25:
		_limit_now[i] = limit
		for a: int in 3: PhysicsServer3D.generic_6dof_joint_set_param(_joints[i], a as Vector3.Axis, PhysicsServer3D.G6DOF_JOINT_ANGULAR_DRIVE_TORQUE_LIMIT, limit)
	if damp != _damp_now[i]:
		_damp_now[i] = damp
		for a: int in 3: PhysicsServer3D.generic_6dof_joint_set_param(_joints[i], a as Vector3.Axis, PhysicsServer3D.G6DOF_JOINT_ANGULAR_SPRING_DAMPING, damp)

# --- muscles ---------------------------------------------------------------------------------------------------

## Aims joint `i` at a rotation relative to its parent. `torque` (world, on the child) is added by moving the target,
## so pose and torque share one strength limit.
func aim(i: int, relative: Basis, torque: Vector3 = Vector3.ZERO) -> void:
	var q: Quaternion = relative.get_rotation_quaternion()
	if torque != Vector3.ZERO:
		var lead: Vector3 = xf[Rig.PARENT[i]].basis.inverse() * torque / _k[i]
		var angle: float = minf(lead.length(), 1.5)
		if angle > 0.00001: q = Quaternion(lead.normalized(), angle) * q
	PhysicsServer3D.generic_6dof_joint_set_angular_target_rotation(_joints[i], q.normalized())

## Share of its strength that joint `i` may use, and its damping in seconds.
func set_effort(i: int, effort: float, damping: float = -1.0) -> void:
	_effort[i] = effort
	_damp_scale[i] = profile.damping if damping < 0.0 else damping

func set_all_effort(effort: float) -> void:
	for i: int in range(1, Rig.COUNT): set_effort(i, effort)

func pose_relative(i: int) -> Basis: return pose_rot[Rig.PARENT[i]].inverse() * pose_rot[i]

## Mass and centre of mass of segment `i` with everything further from the pelvis.
func subtree(i: int) -> Vector4:
	var m: float = seg_mass[i]; var c: Vector3 = seg_com[i] * m
	for k: int in rig.children[i]:
		var s: Vector4 = subtree(k); m += s.w; c += Vector3(s.x, s.y, s.z) * s.w
	c /= m
	return Vector4(c.x, c.y, c.z, m)

## Torque on segment `i` that carries the weight of its subtree.
func hold_up(i: int) -> Vector3:
	var s: Vector4 = subtree(i)
	return (Vector3(s.x, s.y, s.z) - xf[i].origin).cross(Vector3(0, s.w * GRAVITY, 0))

## Rotation from rest that points a limb along `dir` with its hinge axis along `hinge`.
static func limb_basis(rest_dir: Vector3, rest_hinge: Vector3, dir: Vector3, hinge: Vector3) -> Basis:
	var h: Vector3 = hinge.slide(dir).normalized(); var rh: Vector3 = rest_hinge.slide(rest_dir).normalized()
	return Basis(h, dir, h.cross(dir)) * Basis(rh, rest_dir, rh.cross(rest_dir)).inverse()

## World rotations of thigh and shin that put the ankle at `ankle` with the knee toward `forward`.
func solve_leg(side: int, hip: Vector3, ankle: Vector3, forward: Vector3) -> Array[Basis]:
	var a: float = rig.thigh_len; var b: float = rig.shin_len
	var to: Vector3 = ankle - hip; var l: float = clampf(to.length(), (a + b) * 0.28, (a + b) * 0.997); var dir: Vector3 = to.normalized()
	var x: Vector3 = forward.cross(dir).normalized()
	var ca: float = clampf((a * a + l * l - b * b) / (2.0 * a * l), -1.0, 1.0)
	var knee: Vector3 = hip + (dir * ca + dir.cross(x) * sqrt(1.0 - ca * ca)) * a
	var i: int = LEG[side]
	return [limb_basis(rig.anchor[i + 1].normalized(), Vector3.RIGHT, (knee - hip).normalized(), x), limb_basis(rig.anchor[i + 2].normalized(), Vector3.RIGHT, (hip + dir * l - knee).normalized(), x)]

## World rotations of upper arm and forearm that put the wrist at `wrist` with the elbow toward `elbow_hint`.
func solve_arm(side: int, socket: Vector3, wrist: Vector3, elbow_hint: Vector3) -> Array[Basis]:
	var a: float = rig.uarm_len; var b: float = rig.farm_len
	var to: Vector3 = wrist - socket; var l: float = clampf(to.length(), (a + b) * 0.3, (a + b) * 0.995); var dir: Vector3 = to.normalized()
	var bend: Vector3 = elbow_hint.slide(dir).normalized()
	if not bend.is_normalized(): bend = Vector3.DOWN.slide(dir).normalized()
	var ca: float = clampf((a * a + l * l - b * b) / (2.0 * a * l), -1.0, 1.0)
	var elbow: Vector3 = socket + (dir * ca + bend * sqrt(1.0 - ca * ca)) * a
	var u: Vector3 = (elbow - socket).normalized(); var f: Vector3 = (socket + dir * l - elbow).normalized()
	var hinge: Vector3 = u.cross(f)
	if hinge.length() < 0.02: hinge = dir.cross(bend) * -1.0
	hinge = hinge.normalized()
	var i: int = ARM[side]; var rest_hinge := Vector3(0, -1.0 if side == 0 else 1.0, 0)
	return [limb_basis(rig.anchor[i + 1].normalized(), rest_hinge, u, hinge), limb_basis(rig.anchor[i + 2].normalized(), rest_hinge, f, hinge)]

## Aims a whole arm so the wrist reaches a world position.
func reach(side: int, wrist: Vector3, elbow_hint: Vector3, extra_force: Vector3 = Vector3.ZERO) -> void:
	var i: int = ARM[side]
	var s: Array[Basis] = solve_arm(side, xf[i].origin, wrist, elbow_hint)
	aim(i, xf[Rig.CHEST].basis.inverse() * s[0], hold_up(i) + (xf[i + 2].origin - xf[i].origin).cross(extra_force))
	aim(i + 1, s[0].inverse() * s[1], hold_up(i + 1) + (xf[i + 2].origin - xf[i + 1].origin).cross(extra_force))
	aim(i + 2, Basis.IDENTITY)

func shoulder(side: int) -> Vector3: return xf[ARM[side]].origin

# --- senses ----------------------------------------------------------------------------------------------------

func _sense() -> void:
	com = Vector3.ZERO; com_vel = Vector3.ZERO
	for i: int in Rig.COUNT:
		var body: RigidBody3D = bodies[i]
		xf[i] = body.global_transform
		seg_com[i] = xf[i] * _com_local[i]
		seg_vel[i] = body.linear_velocity + body.angular_velocity.cross(seg_com[i] - xf[i].origin)
		com += seg_com[i] * seg_mass[i]; com_vel += seg_vel[i] * seg_mass[i]
	com /= mass; com_vel /= mass
	for s: int in 2: foot_contact[s] = PhysicsServer3D.body_get_direct_state(rids[LEG[s] + 2]).get_contact_count()

## First thing below `from` that is not this character. Empty when there is nothing within `depth`.
func ground_below(from: Vector3, depth: float) -> Dictionary: return cast(from, from + Vector3.DOWN * depth)

func cast(from: Vector3, to: Vector3) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from, to, profile.collision_mask, rids)
	return get_world_3d().direct_space_state.intersect_ray(q)

static func flat(v: Vector3) -> Vector3: return Vector3(v.x, 0.0, v.z)
func facing() -> Vector3: return Vector3(sin(heading), 0.0, cos(heading))
func leftward() -> Vector3: return Vector3(cos(heading), 0.0, -sin(heading))
func tilt() -> float: return xf[Rig.CHEST].basis.y.angle_to(Vector3.UP)

# --- control ---------------------------------------------------------------------------------------------------

func set_state(next: State) -> void:
	if next == state: return
	state = next; _state_time = 0.0
	state_changed.emit(next)

func time_in_state() -> float: return _state_time

## Applies an impulse in N s at a world position on one segment and lets the character react to it.
func hit(segment: int, impulse: Vector3, at: Vector3, wound: bool = false) -> void:
	bodies[segment].apply_impulse(impulse, at - bodies[segment].global_position)
	reactions.on_hit(segment, impulse, at, wound)
	if state == State.GUIDED and impulse.length() > 6.0: guide.release()
	was_hit.emit(segment, impulse)

## Switches the muscles off for good, or back on.
func set_limp(limp: bool) -> void:
	if limp:
		reactions.release_all(); set_state(State.LIMP)
	elif state == State.LIMP: set_state(State.DOWN)

func _on_contact(other: Node, segment: int) -> void:
	if other.has_meta(&"active_ragdoll") and other.get_meta(&"active_ragdoll") == self: return
	var v: Vector3 = Vector3.ZERO
	if other is RigidBody3D: v = (other as RigidBody3D).linear_velocity
	elif other is AnimatableBody3D: v = PhysicsServer3D.body_get_direct_state((other as AnimatableBody3D).get_rid()).linear_velocity
	var speed: float = (seg_vel[segment] - v).length()
	if state == State.GUIDED and segment < Rig.THIGH_L and speed > profile.release_speed: guide.release()
	reactions.on_contact(segment, other, speed)

func _physics_process(delta: float) -> void:
	if not built: return
	time += delta; _state_time += delta; helper_force = 0.0
	_sense()
	for i: int in Rig.COUNT:
		if stunned[i] > 0.0: stunned[i] -= delta
		else: vigor[i] = move_toward(vigor[i], 1.0, delta / maxf(profile.stun_recovery, 0.05))
	match state:
		State.STANDING: balance.process(delta)
		State.GUIDED: guide.process(delta)
		State.FALLING, State.DOWN, State.RISING: reactions.process(delta)
		State.LIMP: set_all_effort(0.03)
	for i: int in range(1, Rig.COUNT): _drive_params(i)
	if not follow_root.is_empty():
		var root: Node3D = get_node(follow_root) as Node3D
		var y: float = minf(xf[Rig.FOOT_L].origin.y, xf[Rig.FOOT_R].origin.y)
		root.global_position = Vector3(xf[0].origin.x, y, xf[0].origin.z)
