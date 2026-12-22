class_name ActiveRagdollBalance
extends RefCounted
## Keeps a standing body up using only its own joints.
##
## The capture point (where the body would come to rest if it could put a foot there at once) is compared with the
## area under the feet. Inside it, the legs shift the centre of pressure. Outside it, a foot is thrown to where the
## capture point will be. When that cannot work any more the body is handed over to falling.

const Rig := preload("active_ragdoll_rig.gd")

var r: ActiveRagdoll
var capture: Vector3 ## capture point on the ground plane
var capture_out: float = 0.0 ## distance outside the support area, negative inside
var support: PackedVector2Array = []
var pressure: Vector3 ## wanted centre of pressure
var swing: int = -1 ## foot in the air: 0 left, 1 right, -1 none
var step_target: Vector3
var steps: int = 0
## 0 calm, 1 about to go over. Drives the arms and grabbing.
var alarm: float = 0.0
## Standing height factor: lower for a crouch, raised slowly after getting up.
var height: float = 1.0
var height_goal: float = 1.0
## World offsets that a supporting hand adds to where the shoulders want to be.
var arm_busy: PackedInt32Array = [0, 0]

var _swing_t: float = 0.0
var _swing_len: float = 0.26
var _from: Vector3
var _from_yaw: float = 0.0
var _lifted: bool = false
var _stance_t: float = 0.0
var _calm_t: float = 0.0
var _lost_t: float = 0.0
var _tidy: int = -1
var _middle: Vector3 = Vector3.INF
var _windmill: float = 0.0
var _normal: PackedVector3Array = [Vector3.UP, Vector3.UP]

func _init(owner: ActiveRagdoll) -> void: r = owner

func reset(start_height: float = 1.0) -> void:
	swing = -1; _tidy = -1; _stance_t = 0.0; _calm_t = 0.0; _lost_t = 0.0; height = start_height; height_goal = 1.0; alarm = 0.0; _middle = Vector3.INF

func foot(s: int) -> int: return ActiveRagdoll.LEG[s] + 2
func sole(s: int) -> Vector3: return r.xf[foot(s)] * (r.rig.sole_center - Vector3(0, r.rig.sole_half.y, 0))
func foot_yaw(s: int) -> float:
	var f: Vector3 = r.xf[foot(s)].basis.z
	return atan2(f.x, f.z)

func sole_points(s: int, into: PackedVector2Array) -> void:
	var c: Vector3 = sole(s)
	for k: int in 4:
		var q: Vector3 = c + (r.xf[foot(s)] * r.rig.sole_corner(k) - c) * 0.85
		into.append(Vector2(q.x, q.z))

func sole_area(s: int) -> PackedVector2Array:
	var a: PackedVector2Array = []; sole_points(s, a)
	return Geometry2D.convex_hull(a)

static func closest(p: Vector3, area: PackedVector2Array) -> Vector3:
	var p2 := Vector2(p.x, p.z); var best: Vector2 = p2; var d: float = INF
	for i: int in area.size() - 1:
		var q: Vector2 = Geometry2D.get_closest_point_to_segment(p2, area[i], area[i + 1])
		if q.distance_squared_to(p2) < d: d = q.distance_squared_to(p2); best = q
	return Vector3(best.x, p.y, best.y)

static func outside(p: Vector3, area: PackedVector2Array) -> float:
	var d: float = p.distance_to(closest(p, area))
	return -d if Geometry2D.is_point_in_polygon(Vector2(p.x, p.z), area) else d

static func into_area(p: Vector3, area: PackedVector2Array) -> Vector3:
	return p if Geometry2D.is_point_in_polygon(Vector2(p.x, p.z), area) else closest(p, area)

func process(delta: float) -> void:
	var p: ActiveRagdollProfile = r.profile
	var pelvis: Transform3D = r.xf[Rig.PELVIS]
	var floor_y: float = _floor_height()
	var w: float = sqrt(ActiveRagdoll.GRAVITY / maxf(r.com.y - floor_y, 0.35))
	capture = ActiveRagdoll.flat(r.com + r.com_vel / w)
	height = move_toward(height, height_goal * (1.0 - 0.10 * r.reactions.pain), delta * 0.9)
	_stance_t += delta

	# support area
	var points: PackedVector2Array = []
	for s: int in 2:
		if s != swing: sole_points(s, points)
	support = Geometry2D.convex_hull(points)
	capture_out = outside(capture, support)

	# --- where to put the feet
	var tolerance: float = 0.035 * r.rig.scale if ActiveRagdoll.flat(r.com_vel).length() < 0.3 else 0.0
	if swing < 0 and _stance_t > 0.06 and capture_out > tolerance and height > 0.62: _start_step(_choose_foot(w), p.step_time)
	elif swing < 0: _tidy_stance(delta)
	if swing >= 0: _update_step(delta, w)

	# --- give up?
	var bad: bool = capture_out > p.step_reach * 1.15 * r.rig.scale or r.tilt() > p.give_up_tilt * 0.8
	_lost_t = _lost_t + delta if bad else maxf(0.0, _lost_t - delta * 2.0)
	var hip_height: float = (pelvis.origin.y - floor_y) / r.rig.rest_pos[0].y
	if r.tilt() > p.give_up_tilt or hip_height < minf(0.52, height * 0.8) or _lost_t > 0.35:
		r.reactions.fall()
		return
	var alarm_now: float = clampf(capture_out * 2.8, 0.0, 1.0)
	alarm = maxf(alarm_now, move_toward(alarm, alarm_now, delta * 1.4))

	# --- centre of pressure and the ground force it asks for
	var planted: PackedInt32Array = []
	for s: int in 2:
		if s != swing: planted.append(s)
	var middle: Vector3 = Vector3.ZERO
	for s: int in planted: middle += ActiveRagdoll.flat(sole(s)) / planted.size()
	if _tidy >= 0 and swing < 0: middle = ActiveRagdoll.flat(sole(1 - _tidy)).lerp(ActiveRagdoll.flat(sole(_tidy)), 0.07)
	# calm weight shifts are eased, catching ones are immediate
	var follow: float = 1.0 if alarm > 0.12 or _middle == Vector3.INF else 1.0 - exp(-delta * 5.0)
	_middle = middle if follow == 1.0 else _middle.lerp(middle, follow)
	middle = _middle
	pressure = into_area(capture + (capture - middle) * p.capture_gain, support)
	var force: Vector3 = Vector3(0, r.mass * ActiveRagdoll.GRAVITY, 0) + ActiveRagdoll.flat(r.com - pressure) * w * w * r.mass
	var share: PackedFloat32Array = [0.0, 0.0]; var at: PackedVector3Array = [Vector3.ZERO, Vector3.ZERO]
	if planted.size() == 2:
		var a: Vector3 = ActiveRagdoll.flat(sole(0)); var ab: Vector3 = ActiveRagdoll.flat(sole(1)) - a
		var u: float = clampf((pressure - a).dot(ab) / maxf(ab.length_squared(), 0.0001), 0.0, 1.0)
		var off: Vector3 = pressure - (a + ab * u)
		share = [1.0 - u, u]; at = [a + off, a + ab + off]
	else: share[planted[0]] = 1.0; at[planted[0]] = pressure
	for s: int in 2: at[s].y = sole(s).y

	# --- legs
	var turn := Basis(Vector3.UP, r.heading)
	var goal: Basis = turn * r.pose_rot[Rig.PELVIS]
	var err: Quaternion = (goal * pelvis.basis.inverse()).get_rotation_quaternion()
	if err.w < 0.0: err = -err
	var trunk: Vector3 = Vector3.ZERO
	if err.get_angle() > 0.0001: trunk = err.get_axis() * err.get_angle() * p.trunk_stiffness * p.mass / 75.0
	trunk -= r.bodies[Rig.PELVIS].angular_velocity * p.trunk_damping * p.mass / 75.0
	var want_y: float = floor_y + _standing_height() * height
	for s: int in 2:
		var leg: int = ActiveRagdoll.LEG[s]; var down: bool = s != swing
		var base: Basis = goal if down else pelvis.basis
		var origin: Vector3 = pelvis.origin
		if down:
			origin = ActiveRagdoll.flat(pelvis.origin).lerp(middle + ActiveRagdoll.flat(pelvis.origin - r.com), 0.15)
			origin.y = minf(want_y, pelvis.origin.y + 0.06)
		var hip: Vector3 = origin + base * r.rig.anchor[leg]
		var yaw: float = foot_yaw(s); var foot_basis: Basis; var ankle: Vector3; var knee_yaw: float = yaw
		if down:
			foot_basis = _on_ground(yaw, _normal[s]); ankle = r.xf[leg + 2].origin
		else:
			# Joint damping delays a moving target by damping seconds, so aim that far ahead on the path.
			var ph: float = clampf((_swing_t + p.swing_damping) / _swing_len, 0.0, 1.0); var e: float = ph * ph * (3.0 - 2.0 * ph)
			var c: Vector3 = _from.lerp(step_target, e)
			var climb: float = maxf(0.0, step_target.y - _from.y)
			c.y = lerpf(_from.y, step_target.y, smoothstep(0.0, 0.7, ph)) + (smoothstep(0.0, 0.35, ph) - smoothstep(0.65, 1.0, ph)) * (p.step_lift * r.rig.scale + climb * 0.3) - maxf(0.0, _swing_t - _swing_len) * 0.5
			foot_basis = _on_ground(lerp_angle(_from_yaw, r.heading, e), _normal[s])
			ankle = c - foot_basis * (r.rig.sole_center - Vector3(0, r.rig.sole_half.y, 0)); knee_yaw = r.heading
		var forward: Vector3 = (Vector3(sin(knee_yaw), 0, cos(knee_yaw)) + r.facing()).normalized()
		var ik: Array[Basis] = r.solve_leg(s, hip, ankle, forward)
		var rel: Array[Basis] = [base.inverse() * ik[0], ik[0].inverse() * ik[1], ik[1].inverse() * foot_basis]
		for k: int in 3:
			var torque: Vector3
			if down:
				torque = -(at[s] - r.xf[leg + k].origin).cross(force * share[s])
				if k == 0: torque -= trunk * share[s]
			else: torque = r.hold_up(leg + k)
			r.set_effort(leg + k, 1.0, p.damping if down else p.swing_damping)
			r.aim(leg + k, rel[k], torque)

	# --- trunk and head
	for i: int in [Rig.ABDOMEN, Rig.CHEST]:
		var upright: Basis = r.xf[Rig.PARENT[i]].basis.inverse() * turn * r.pose_rot[i]
		r.set_effort(i, 1.0)
		var bent := Basis(Vector3.RIGHT, 0.30 * r.reactions.pain) * Basis(Vector3.BACK, 0.12 * r.reactions.pain * (1.0 if r.reactions.wound_hand == 1 else -1.0))
		r.aim(i, Basis(r.pose_relative(i).get_rotation_quaternion().slerp(upright.get_rotation_quaternion(), p.spine_upright)) * bent, r.hold_up(i))
	r.reactions.aim_head(0.35 + 0.4 * alarm)
	r.reactions.hands(delta)
	_arms(delta)
	if swing < 0 and alarm < 0.1: r.heading = lerp_angle(r.heading, atan2(pelvis.basis.z.x, pelvis.basis.z.z) - atan2(r.pose_rot[0].z.x, r.pose_rot[0].z.z), delta * 0.5)

## The animation's own pelvis height above its feet, never more than the legs can reach.
func _standing_height() -> float:
	var lowest: float = minf(r.pose_feet[0].y, r.pose_feet[1].y)
	return minf(r.pose_pelvis.y - lowest + r.rig.rest_pos[Rig.FOOT_L].y, r.rig.rest_pos[0].y) - 0.008

func _floor_height() -> float:
	var a: float = sole(0).y; var b: float = sole(1).y
	if swing == 0: return b
	if swing == 1: return a
	return lerpf(minf(a, b), maxf(a, b), 0.35)

func _on_ground(yaw: float, normal: Vector3) -> Basis:
	return Basis(Quaternion(Vector3.UP, normal)) * Basis(Vector3.UP, yaw) if normal.y < 0.9999 else Basis(Vector3.UP, yaw)

# --- stepping --------------------------------------------------------------------------------------------------

## Compares both feet by where the body would end up after stepping with them.
func _choose_foot(w: float) -> int:
	var p: ActiveRagdollProfile = r.profile
	var best: float = INF; var pick: int = 0; var hips: Vector3 = ActiveRagdoll.flat(r.xf[0].origin)
	for s: int in 2:
		var other: int = 1 - s; var side: Vector3 = r.leftward() * (1.0 if s == 0 else -1.0)
		var pivot: Vector3 = into_area(capture, sole_area(other)); var oc: Vector3 = ActiveRagdoll.flat(sole(other))
		var there: Vector3 = pivot + (capture - pivot) * exp(w * p.step_time)
		var land: Vector3 = there; var apart: float = (land - oc).dot(side); var least: float = 0.13 * r.rig.scale
		if apart < least: land += side * (least - apart)
		land = hips + (land - hips).limit_length(p.step_reach * r.rig.scale)
		var miss: float = there.distance_to(Geometry3D.get_closest_point_to_segment(there, oc, land))
		var cost: float = miss * p.cost_residual + there.distance_to(capture) * p.cost_growth + ActiveRagdoll.flat(sole(s)).distance_to(land) * p.cost_travel
		cost += (1.0 - r.vigor[ActiveRagdoll.LEG[other] + 1]) * 0.35 # do not trust an injured leg with all the weight
		if cost < best: best = cost; pick = s
	return pick

func _start_step(s: int, duration: float) -> void:
	swing = s; _swing_t = 0.0; _swing_len = duration; _from = sole(s); _from_yaw = foot_yaw(s); _lifted = false; step_target = _from
	steps += 1

func _update_step(delta: float, w: float) -> void:
	var p: ActiveRagdollProfile = r.profile
	_swing_t += delta
	var other: int = 1 - swing; var side: Vector3 = r.leftward() * (1.0 if swing == 0 else -1.0)
	var oc: Vector3 = ActiveRagdoll.flat(sole(other)); var hips: Vector3 = ActiveRagdoll.flat(r.xf[0].origin)
	var land: Vector3
	if _tidy >= 0 and capture_out < 0.05: land = _tidy_place(swing)
	else:
		_tidy = -1
		var pivot: Vector3 = into_area(capture, sole_area(other))
		land = pivot + (capture - pivot) * exp(w * maxf(0.0, _swing_len - _swing_t))
		var v: Vector3 = ActiveRagdoll.flat(r.com_vel)
		land += v.normalized() * p.step_overshoot * clampf(v.length() * 3.0, 0.0, 1.0) + side * 0.06 * r.rig.scale
		var apart: float = (land - oc).dot(side); var least: float = 0.13 * r.rig.scale
		if apart < least: land += side * (least - apart)
		land = hips + (land - hips).limit_length(p.step_reach * r.rig.scale)
	var ground: Dictionary = r.ground_below(Vector3(land.x, r.xf[0].origin.y, land.z), 1.7 * r.rig.scale)
	land.y = sole(other).y
	if not ground.is_empty() and (ground.normal as Vector3).y > 0.6:
		land.y = (ground.position as Vector3).y; _normal[swing] = ground.normal
	step_target = land if _swing_t <= delta * 1.5 else step_target.lerp(land, 0.35)
	var touching: bool = r.foot_contact[swing] > 0
	if not touching: _lifted = true
	if (_lifted and touching and _swing_t > _swing_len * 0.5) or _swing_t > _swing_len * 1.8:
		r.stepped.emit(swing, sole(swing))
		swing = -1; _stance_t = 0.0; _tidy = -1

## Where the animation has this foot, relative to the body.
func _rest_place(s: int) -> Vector3:
	var a: Vector3 = Basis(Vector3.UP, r.heading) * (r.pose_feet[s] - r.pose_pelvis)
	var other: Vector3 = Basis(Vector3.UP, r.heading) * (r.pose_feet[1 - s] - r.pose_pelvis)
	return ActiveRagdoll.flat(sole(1 - s) + a - other)

## A short step toward the resting place that the leg can reach without lowering the hips.
func _tidy_place(s: int) -> Vector3:
	var hip: Vector3 = r.xf[0] * r.rig.anchor[ActiveRagdoll.LEG[s]]
	var tall: float = hip.y - sole(1 - s).y - r.rig.rest_pos[Rig.FOOT_L].y; var span: float = (r.rig.thigh_len + r.rig.shin_len) * 0.985
	var reachable: float = sqrt(maxf(span * span - tall * tall, 0.01))
	var land: Vector3 = _from + (_rest_place(s) - ActiveRagdoll.flat(_from)).limit_length(0.32 * r.rig.scale)
	var at: Vector3 = ActiveRagdoll.flat(hip)
	return at + (ActiveRagdoll.flat(land) - at).limit_length(reachable)

## Once calm, brings an awkward foot back under the body: weight onto the other leg first, then a slow step.
func _tidy_stance(delta: float) -> void:
	_calm_t = _calm_t + delta if capture_out < -0.02 and ActiveRagdoll.flat(r.com_vel).length() < 0.25 and height > 0.88 else 0.0
	if _tidy < 0:
		if _calm_t < 0.45: return
		if ActiveRagdoll.flat(sole(0)).distance_to(_rest_place(0)) < 0.17 * r.rig.scale: return
		var a: Vector3 = ActiveRagdoll.flat(r.com)
		_tidy = 0 if ActiveRagdoll.flat(sole(0)).distance_to(a) > ActiveRagdoll.flat(sole(1)).distance_to(a) else 1
		_calm_t = 0.0
	elif outside(capture, sole_area(1 - _tidy)) < -0.012 and outside(ActiveRagdoll.flat(r.com), sole_area(1 - _tidy)) < 0.0: _start_step(_tidy, r.profile.step_time * 1.7)
	elif _calm_t == 0.0 and capture_out > -0.01: _tidy = -1

# --- arms ------------------------------------------------------------------------------------------------------

## Calm arms follow the animation. In trouble they spread, swing against the fall and windmill.
func _arms(delta: float) -> void:
	var fall: Vector3 = ActiveRagdoll.flat(r.com_vel).limit_length(1.0)
	var use: float = alarm if r.profile.arms_help_balance else 0.0
	_windmill += delta * lerpf(4.0, 12.0, alarm)
	for s: int in 2:
		if arm_busy[s] != 0: continue
		var i: int = ActiveRagdoll.ARM[s]; var side: Vector3 = r.leftward() * (1.0 if s == 0 else -1.0)
		var chest: Basis = r.xf[Rig.CHEST].basis.inverse()
		for k: int in 3: r.set_effort(i + k, lerpf(0.5, 0.8, use), 0.06 if use > 0.1 else -1.0)
		var calm: Basis = r.pose_relative(i)
		if use < 0.02: r.aim(i, calm, r.hold_up(i)); r.aim(i + 1, r.pose_relative(i + 1), r.hold_up(i + 1)); r.aim(i + 2, r.pose_relative(i + 2)); continue
		var phase: float = _windmill + (0.0 if s == 0 else PI * 0.8); var back: float = clampf(-fall.dot(r.facing()), 0.0, 1.0)
		var away: Vector3 = (side * 0.9 - fall * 0.55 + Vector3(0, 0.05 + 0.35 * maxf(0.0, -fall.dot(side)), 0) + r.facing() * 0.15).normalized()
		away = (away + (Vector3.UP * sin(phase) + r.facing() * cos(phase)) * (0.25 + 0.6 * back) * use).normalized()
		var hinge: Vector3 = away.cross((r.facing() + Vector3.UP * 0.4).normalized())
		var ub: Basis = ActiveRagdoll.limb_basis(r.rig.anchor[i + 1].normalized(), Vector3(0, -1.0 if s == 0 else 1.0, 0), away, hinge)
		var bend: float = 0.55 + 0.25 * sin(phase * 0.7)
		var blend: float = smoothstep(0.05, 0.55, use)
		r.aim(i, Basis(calm.get_rotation_quaternion().slerp((chest * ub).get_rotation_quaternion(), blend)), r.hold_up(i))
		var elbow := Basis(Vector3(0, -1.0 if s == 0 else 1.0, 0), bend)
		r.aim(i + 1, Basis(r.pose_relative(i + 1).get_rotation_quaternion().slerp(elbow.get_rotation_quaternion(), blend)), r.hold_up(i + 1))
		r.aim(i + 2, r.pose_relative(i + 2))
