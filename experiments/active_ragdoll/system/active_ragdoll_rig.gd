class_name ActiveRagdollRig
extends RefCounted
## Describes the 16 physical segments of a humanoid and measures them from a Skeleton3D.
##
## Every physical body uses the model's own axes at rest (+Y up, +Z forward, +X the character's left). A body's
## basis is therefore "rotation away from the rest pose", whatever the bone axes of the imported rig are.

enum { PELVIS, ABDOMEN, CHEST, HEAD, UARM_L, FARM_L, HAND_L, UARM_R, FARM_R, HAND_R, THIGH_L, SHIN_L, FOOT_L, THIGH_R, SHIN_R, FOOT_R }
const COUNT: int = 16
const NAMES: PackedStringArray = ["pelvis", "abdomen", "chest", "head", "upper_arm_l", "forearm_l", "hand_l", "upper_arm_r", "forearm_r", "hand_r", "thigh_l", "shin_l", "foot_l", "thigh_r", "shin_r", "foot_r"]
const PARENT: PackedInt32Array = [-1, 0, 1, 2, 2, 4, 5, 2, 7, 8, 0, 10, 11, 0, 13, 14]
## Share of body mass, close to published cadaver tables (trunk split over three segments).
const MASS: PackedFloat32Array = [0.146, 0.133, 0.226, 0.073, 0.027, 0.016, 0.0066, 0.027, 0.016, 0.0066, 0.106, 0.044, 0.0146, 0.106, 0.044, 0.0146]
## Joint stiffness in N m/rad for a 75 kg body.
const STIFFNESS: PackedFloat32Array = [0, 1290, 1030, 155, 155, 103, 19, 155, 103, 19, 900, 775, 517, 900, 775, 517]
## Joint strength in N m for a 75 kg body.
const STRENGTH: PackedFloat32Array = [0, 300, 250, 50, 80, 60, 12, 80, 60, 12, 260, 260, 170, 260, 260, 170]
## Bone name candidates per segment, tried in order. Left names; the right side is derived.
## A prefix ending in ":" or "_" is ignored, so "rig:Hips" matches Hips. Comma-separated text: iterating nested constant string arrays crashes Godot 4.8.
const BONES: Dictionary = {
	0: "Hips,DEF-hips,pelvis",
	1: "Spine,DEF-spine.001,spine_01",
	2: "UpperChest,Chest,DEF-spine.003,Spine2,spine_03",
	3: "Neck,DEF-neck,neck_01",
	4: "LeftUpperArm,DEF-upper_arm.L,LeftArm,upperarm_l",
	5: "LeftLowerArm,DEF-forearm.L,LeftForeArm,lowerarm_l",
	6: "LeftHand,DEF-hand.L,hand_l",
	10: "LeftUpperLeg,DEF-thigh.L,LeftUpLeg,thigh_l",
	11: "LeftLowerLeg,DEF-shin.L,LeftLeg,calf_l",
	12: "LeftFoot,DEF-foot.L,foot_l",
}

var bone: PackedInt32Array = []
var rest_basis: Array[Basis] = []
## Joint position of each segment in model space at rest.
var rest_pos: PackedVector3Array = []
## Joint position in the parent segment's space.
var anchor: PackedVector3Array = []
var children: Array[PackedInt32Array] = []
var thigh_len: float; var shin_len: float; var uarm_len: float; var farm_len: float
## Body height relative to the 1.83 m reference that the shapes were sized for.
var scale: float = 1.0
var sole_center: Vector3 ## of the left foot, relative to the ankle
var sole_half: Vector3
var error: String = ""

static func right_name(left: String) -> String:
	if left.begins_with("Left"): return "Right" + left.substr(4)
	if left.ends_with(".L"): return left.left(-2) + ".R"
	if left.ends_with("_l"): return left.left(-2) + "_r"
	return left.replace("Left", "Right")

static func _find(sk: Skeleton3D, wanted: String) -> int:
	var exact: int = sk.find_bone(wanted)
	if exact >= 0: return exact
	for b: int in sk.get_bone_count():
		var n: String = sk.get_bone_name(b)
		if n.ends_with(":" + wanted) or n.ends_with("_" + wanted): return b
	return -1

static func from_skeleton(sk: Skeleton3D) -> ActiveRagdollRig:
	var r := ActiveRagdollRig.new()
	for i: int in COUNT:
		var right: bool = (i >= UARM_R and i <= HAND_R) or i >= THIGH_R
		var found: int = -1
		var candidates: PackedStringArray = str(BONES[i - 3 if right else i]).split(",")
		for candidate: String in candidates:
			found = _find(sk, right_name(candidate) if right else candidate)
			if found >= 0: break
		if found < 0:
			r.error = "no bone found for segment '%s'" % NAMES[i]
			return r
		var rest: Transform3D = sk.get_bone_global_rest(found)
		r.bone.append(found); r.rest_basis.append(rest.basis.orthonormalized()); r.rest_pos.append(rest.origin)
		r.children.append(PackedInt32Array())
	for i: int in COUNT:
		r.anchor.append(r.rest_pos[i] - r.rest_pos[PARENT[i]] if i > 0 else Vector3.ZERO)
		if i > 0: r.children[PARENT[i]].append(i)
	r.thigh_len = r.anchor[SHIN_L].length(); r.shin_len = r.anchor[FOOT_L].length()
	r.uarm_len = r.anchor[FARM_L].length(); r.farm_len = r.anchor[HAND_L].length()
	r.scale = r.rest_pos[HEAD].y / 1.488
	var ankle: float = r.rest_pos[FOOT_L].y
	r.sole_half = Vector3(0.05, 0.035, 0.15) * r.scale
	r.sole_center = Vector3(0.0, r.sole_half.y - ankle, 0.081 * r.scale)
	return r

## [Shape3D, centre, basis] of a segment in its body space.
func make_shape(i: int) -> Array:
	var s: float = scale
	match i:
		PELVIS: return _box(Vector3(0.27, 0.19, 0.20) * s, Vector3(0, 0.05, 0.03) * s)
		ABDOMEN: return _box(Vector3(0.26, 0.22, 0.20) * s, Vector3(0, 0.13, 0.02) * s)
		CHEST: return _box(Vector3(0.33, 0.22, 0.24) * s, Vector3(0, 0.10, -0.01) * s)
		HEAD: return _capsule(Vector3(0, 0.07, 0.01) * s, Vector3(0, 0.31, 0.03) * s, 0.095 * s)
		UARM_L, UARM_R: return _capsule(Vector3.ZERO, anchor[i + 1], 0.048 * s)
		FARM_L, FARM_R: return _capsule(Vector3.ZERO, anchor[i + 1], 0.042 * s)
		HAND_L, HAND_R:
			var d: Vector3 = anchor[i].normalized()
			return _capsule(d * 0.03 * s, d * 0.15 * s, 0.032 * s)
		THIGH_L, THIGH_R: return _capsule(Vector3.ZERO, anchor[i + 1], 0.078 * s)
		SHIN_L, SHIN_R: return _capsule(Vector3.ZERO, anchor[i + 1] * 0.94, 0.054 * s)
	return _box(sole_half * 2.0, sole_center)

func sole_corner(k: int) -> Vector3:
	return sole_center + Vector3(sole_half.x * (1.0 if k == 1 or k == 2 else -1.0), -sole_half.y, sole_half.z * (1.0 if k >= 2 else -1.0))

## Rolls an upper arm about its own length until the forearm bends about the hinge of the elbow. Animations often turn
## the arm bones another way and bend the elbow sideways, which no elbow can do. Both limbs keep their direction.
func roll_to_hinge(i: int, upper: Basis, lower: Basis) -> Basis:
	var along: Vector3 = anchor[i + 1].normalized()
	var bent: Vector3 = (upper.inverse() * lower * anchor[i + 2].normalized()).slide(along)
	var forward: Vector3 = Vector3.BACK.slide(along).normalized() # +Z, where the elbow closes to
	# A straight arm has no plane to bend in, so the roll fades out there.
	var roll: float = forward.signed_angle_to(bent, along) * smoothstep(0.1, 0.45, bent.length()) if bent.length() > 0.001 else 0.0
	return upper * Basis(along, clampf(roll, -1.6, 1.6))

## Joint limit frame and ranges: [frame basis in parent, frame basis in child, lower, upper].
## X is the twist axis along the limb, Y and Z are swing. Angles are measured from the frame's centre.
func limits(i: int) -> Array:
	var left: float = 1.0 if i < UARM_R or (i >= THIGH_L and i < THIGH_R) else -1.0
	match i:
		ABDOMEN: return _limit(Vector3.UP, Vector3.UP, Vector3.RIGHT, Vector3(-0.35, -0.35, -0.35), Vector3(0.35, 0.65, 0.35))
		CHEST: return _limit(Vector3.UP, Vector3.UP, Vector3.RIGHT, Vector3(-0.75, -0.30, -0.42), Vector3(0.75, 0.80, 0.42))
		HEAD: return _limit(Vector3.UP, Vector3.UP, Vector3.RIGHT, Vector3(-1.0, -0.80, -0.55), Vector3(1.0, 0.80, 0.55))
		UARM_L, UARM_R: # cone centred out to the side, forward and below the shoulder
			var along: Vector3 = anchor[i + 1].normalized()
			var centre: Vector3 = Vector3(left * 0.62, -0.45, 0.60).normalized()
			var hinge: Vector3 = Vector3.UP.slide(along).normalized()
			var turn := Quaternion(along, centre)
			return _limit(centre, along, hinge, Vector3(-1.5, -1.75, -1.75), Vector3(1.5, 1.75, 1.75), Basis(turn) * hinge)
		FARM_L, FARM_R: # hinge about the vertical at rest: closes toward the front
			var d: Vector3 = anchor[i + 1].normalized()
			return _limit(d, d, Vector3(0, -left, 0), Vector3(-1.7, -0.05, -0.35), Vector3(1.7, 2.5, 0.35))
		HAND_L, HAND_R:
			var h: Vector3 = anchor[i].normalized()
			return _limit(h, h, Vector3.UP, Vector3(-0.45, -0.7, -1.1), Vector3(0.45, 0.7, 1.1))
		THIGH_L, THIGH_R: # centred 0.75 rad into flexion
			var c: Vector3 = Vector3(0.10 * left, -cos(0.75), sin(0.75)).normalized()
			return _limit(c, Vector3.DOWN, Vector3.RIGHT, Vector3(-0.8, -1.40, -0.75), Vector3(0.8, 1.35, 0.75), Vector3.RIGHT.slide(c).normalized())
		SHIN_L, SHIN_R: return _limit(Vector3.DOWN, Vector3.DOWN, Vector3.LEFT, Vector3(-0.75, -2.5, -0.25), Vector3(0.75, 0.08, 0.25))
	return _limit(Vector3.DOWN, Vector3.DOWN, Vector3.RIGHT, Vector3(-0.35, -0.85, -0.48), Vector3(0.35, 0.65, 0.48))

func _limit(parent_x: Vector3, child_x: Vector3, child_y: Vector3, lo: Vector3, hi: Vector3, parent_y: Vector3 = Vector3.ZERO) -> Array:
	var py: Vector3 = child_y if parent_y == Vector3.ZERO else parent_y
	return [Basis(parent_x, py, parent_x.cross(py)), Basis(child_x, child_y, child_x.cross(child_y)), lo, hi]

func _box(size: Vector3, centre: Vector3) -> Array:
	var b := BoxShape3D.new(); b.size = size
	return [b, centre, Basis.IDENTITY]

func _capsule(a: Vector3, b: Vector3, radius: float) -> Array:
	var c := CapsuleShape3D.new(); c.radius = radius; c.height = a.distance_to(b) + radius * 1.2
	var d: Vector3 = (b - a).normalized()
	var q := Quaternion(Vector3.UP, d) if absf(d.y) < 0.9999 else Quaternion.IDENTITY
	return [c, (a + b) * 0.5, Basis(q)]
