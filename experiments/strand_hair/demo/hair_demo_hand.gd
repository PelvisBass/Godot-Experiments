class_name HairDemoHand
extends Node3D
## Interactive 3D Hand Interactor for Real-Time Strand Hair.
##
## Uses a CC0 realistic hand mesh with one StrandHairCollider baked from it, so fingers part, lift, tuck and toss
## the hair exactly where they are drawn.

enum InteractionMode {
	OFF,
	TUCK_BEHIND_EAR,
	HAIR_TOSS_RAKE,
	SIDE_BRUSH_SWEEP,
	MANUAL_MOUSE,
}

const MODE_LABELS: Array[String] = [
	"Off",
	"Tuck Behind Ear (Auto)",
	"Rake & Hair Toss (Auto)",
	"Curly Curtain Sweep (Auto)",
	"Manual Hand Brush (Left-Drag)",
]

var mode: InteractionMode = InteractionMode.OFF:
	set(v):
		mode = v
		_apply_mode_state()

## Room left between hand and skin, so that hair fits in between.
const SKIN_CLEARANCE: float = 0.006

var target_head_node: Node3D = null
var _time: float = 0.0
var _skin_offset: Vector3 = Vector3.ZERO
var _mesh_root: Node3D
var _hand_mesh_inst: Node3D
var _collider: StrandHairCollider
var _surface_points: PackedVector3Array = PackedVector3Array() # on the hand, in the space of _mesh_root
var _colliders_debug_visible: bool = false

# Manual interactive brush target (in target_head local space)
var _manual_local_target: Vector3 = Vector3(-0.14, -0.06, 0.12)
var _manual_local_pos: Vector3 = Vector3(-0.14, -0.06, 0.12)
var _manual_depth: float = 0.135


func _ready() -> void:
	_build_hand_visual_and_colliders()
	_apply_mode_state()


func _build_hand_visual_and_colliders() -> void:
	# Orient the CC0 hand so local +Y = fingertips, -Y = wrist, -Z = palm, -X = thumb (anatomical Right Hand!)
	_mesh_root = Node3D.new()
	_mesh_root.name = "HandOrientRoot"
	_mesh_root.rotation = Vector3(0.0, 0.0, PI)
	add_child(_mesh_root)

	var glb_path := (get_script() as Script).resource_path.get_base_dir() + "/assets/heads/hand_realistic.glb"
	var packed := load(glb_path)
	if packed is PackedScene:
		_hand_mesh_inst = (packed as PackedScene).instantiate() as Node3D
		_hand_mesh_inst.name = "RealisticHandMesh"
		_mesh_root.add_child(_hand_mesh_inst)
		for node: Node in _hand_mesh_inst.find_children("*", "MeshInstance3D", true, false):
			var part := node as MeshInstance3D
			if part.mesh == null:
				continue
			var to_root := _mesh_root.global_transform.affine_inverse() * part.global_transform
			var corners := part.mesh.get_faces()
			@warning_ignore("integer_division")
			for i: int in range(0, corners.size(), maxi(corners.size() / 160, 1)):
				_surface_points.append(to_root * corners[i])

	_collider = StrandHairCollider.new()
	_collider.name = "HandCollider"
	_collider.shape_type = StrandHairCollider.ShapeType.FIELD
	_collider.field = load(glb_path.replace(".glb", "_field.res")) as StrandHairBodyField
	_collider.margin = 0.002
	_collider.surface_friction = 0.48
	_collider.interaction_drag = 0.85
	_collider.is_interactive_brush = true
	_collider.is_global_interactor = true
	_collider.enabled = false
	_mesh_root.add_child(_collider)


func _apply_mode_state() -> void:
	var active := (mode != InteractionMode.OFF)
	visible = active
	if _collider != null:
		_collider.enabled = active
		_collider.debug_visible = active and _colliders_debug_visible
	if active:
		_time = 0.0


func set_colliders_visible(vis: bool) -> void:
	_colliders_debug_visible = vis
	if _collider != null:
		_collider.debug_visible = mode != InteractionMode.OFF and vis


## Set gesture playback phase directly (useful for deterministic inspection/testing).
func set_gesture_time(t: float) -> void:
	_time = t


## Moves the manual brush hand smoothly around the character's head from screen-space drag input.
func move_manual_from_screen_ray(camera: Camera3D, screen_pos: Vector2) -> void:
	if mode != InteractionMode.MANUAL_MOUSE or camera == null or target_head_node == null:
		return
	var head_center := target_head_node.global_position + Vector3(0.0, -0.02, 0.0)
	var ray_origin := camera.project_ray_origin(screen_pos)
	var ray_dir := camera.project_ray_normal(screen_pos)
	# Intersect ray with camera-facing plane passing through head_center + slightly forward
	var cam_fwd := -camera.global_transform.basis.z
	var plane_point := head_center - cam_fwd * _manual_depth
	var denom := ray_dir.dot(cam_fwd)
	if absf(denom) < 1e-4:
		return
	var t_hit := (plane_point - ray_origin).dot(cam_fwd) / denom
	if t_hit <= 0.05:
		return
	var world_pt := ray_origin + ray_dir * t_hit
	var local_pt := target_head_node.to_local(world_pt)
	# Clamp cleanly around the head/hair envelope (avoiding punching straight through skull center)
	var rel := local_pt - Vector3(0.0, 0.01, -0.005)
	var d := rel.length()
	if d < 0.115 and d > 1e-4:
		local_pt = Vector3(0.0, 0.01, -0.005) + (rel / d) * 0.115
	elif d > 0.34:
		local_pt = Vector3(0.0, 0.01, -0.005) + (rel / d) * 0.34
	_manual_local_target = local_pt


func adjust_manual_depth(delta_d: float) -> void:
	_manual_depth = clampf(_manual_depth + delta_d, 0.02, 0.24)


func _process(delta: float) -> void:
	if mode == InteractionMode.OFF or target_head_node == null or not is_instance_valid(target_head_node):
		return

	_time += delta
	var local_pos := Vector3.ZERO
	var local_euler := Vector3.ZERO

	match mode:
		InteractionMode.TUCK_BEHIND_EAR:
			# 3.8s cinematic hair-brush gesture: fingers enter front-right curtain,
			# smoothly sweep lock backward behind the ear & shoulder, then lower as hair cascades back!
			var u := fmod(_time / 3.8, 1.0)
			if u < 0.20:
				var f := _smooth(u / 0.20)
				local_pos = Vector3(-0.22, -0.22, 0.14).lerp(Vector3(-0.098, -0.045, 0.078), f)
				local_euler = Vector3(0.22, -1.25, 0.18).lerp(Vector3(0.32, -1.52, -0.16), f)
			elif u < 0.56:
				var f := _smooth((u - 0.20) / 0.36)
				# Curved arc hugging the right temple -> over ear -> behind shoulder
				var p0 := Vector3(-0.098, -0.045, 0.078)
				var p1 := Vector3(-0.108, 0.005, -0.015)
				var p2 := Vector3(-0.100, -0.055, -0.115)
				local_pos = _quad_bezier(p0, p1, p2, f)
				local_euler = Vector3(0.32, -1.52, -0.16).lerp(Vector3(-0.28, -1.88, -0.42), f)
			elif u < 0.76:
				var f := _smooth((u - 0.56) / 0.20)
				local_pos = Vector3(-0.100, -0.055, -0.115).lerp(Vector3(-0.23, -0.18, -0.12), f)
				local_euler = Vector3(-0.28, -1.88, -0.42).lerp(Vector3(-0.15, -1.45, -0.05), f)
			else:
				var f := _smooth((u - 0.76) / 0.24)
				var p0 := Vector3(-0.23, -0.18, -0.12)
				var p1 := Vector3(-0.28, -0.22, 0.04)
				var p2 := Vector3(-0.22, -0.22, 0.14)
				local_pos = _quad_bezier(p0, p1, p2, f)
				local_euler = Vector3(-0.15, -1.45, -0.05).lerp(Vector3(0.22, -1.25, 0.18), f)

		InteractionMode.HAIR_TOSS_RAKE:
			# 3.4s vigorous hair rake: palm faces INWARD toward the scalp, fingers enter near right
			# forehead, rake UP and BACK across the crown tossing the hair upward, then pull clear!
			var u := fmod(_time / 3.4, 1.0)
			if u < 0.20:
				var f := _smooth(u / 0.20)
				local_pos = Vector3(-0.20, -0.14, 0.16).lerp(Vector3(-0.078, 0.035, 0.086), f)
				local_euler = Vector3(0.25, -1.25, 0.12).lerp(Vector3(-0.35, -1.55, -0.35), f)
			elif u < 0.50:
				var f := _smooth((u - 0.20) / 0.30)
				var p0 := Vector3(-0.078, 0.035, 0.086)
				var p1 := Vector3(-0.060, 0.125, -0.020)
				var p2 := Vector3(-0.108, 0.030, -0.145)
				local_pos = _quad_bezier(p0, p1, p2, f)
				local_euler = Vector3(-0.35, -1.55, -0.35).lerp(Vector3(-0.95, -1.85, -0.65), f)
			elif u < 0.76:
				var f := _smooth((u - 0.50) / 0.26)
				local_pos = Vector3(-0.108, 0.030, -0.145).lerp(Vector3(-0.25, -0.16, -0.10), f)
				local_euler = Vector3(-0.95, -1.85, -0.65).lerp(Vector3(-0.20, -1.45, -0.10), f)
			else:
				var f := _smooth((u - 0.76) / 0.24)
				local_pos = Vector3(-0.25, -0.16, -0.10).lerp(Vector3(-0.20, -0.14, 0.16), f)
				local_euler = Vector3(-0.20, -1.45, -0.10).lerp(Vector3(0.25, -1.25, 0.12), f)

		InteractionMode.SIDE_BRUSH_SWEEP:
			# 3.0s playful sweeping brush right through the hanging mid-lengths!
			var u := fmod(_time / 3.0, 1.0)
			var ang := u * TAU
			var sx := -0.140 + sin(ang) * 0.026
			var sy := -0.085 + cos(ang * 2.0) * 0.025
			var sz := 0.02 + cos(ang) * 0.115
			local_pos = Vector3(sx, sy, sz)
			local_euler = Vector3(0.18 * cos(ang), -1.55 - 0.25 * cos(ang), -0.22)

		InteractionMode.MANUAL_MOUSE:
			_manual_local_pos = _manual_local_pos.lerp(_manual_local_target, minf(delta * 16.0, 1.0))
			local_pos = _manual_local_pos
			# Orient palm gently toward the skull center so fingers always brush naturally!
			var to_head := (Vector3(0.0, 0.0, -0.01) - local_pos).normalized()
			var yaw := atan2(-to_head.x, -to_head.z)
			local_euler = Vector3(0.18, yaw, -0.12 if local_pos.x < 0.0 else 0.12)

	# Anchor smoothly in the target head's world frame so the hand tracks breathing/head motion!
	var head_xf := target_head_node.global_transform
	global_position = head_xf * local_pos
	global_basis = head_xf.basis * Basis.from_euler(local_euler)
	_stay_off_the_skin(delta)


## The gestures are fixed paths. Where one would lead through this head or its shoulders, the hand slides along the
## skin. Eased, because a hand that jumps flings the hair.
func _stay_off_the_skin(delta: float) -> void:
	var offset := Vector3.ZERO
	var body := target_head_node.get_node_or_null("BodyCollider") as StrandHairCollider
	if body != null and body.field != null:
		var to_body := body.global_transform.affine_inverse() * _mesh_root.global_transform
		for attempt: int in range(4):
			var nearest := SKIN_CLEARANCE
			var where := Vector3.ZERO
			for point: Vector3 in _surface_points:
				var placed := to_body * point + offset
				var distance := body.field.sample(placed)
				if distance < nearest:
					nearest = distance
					where = placed
			if nearest >= SKIN_CLEARANCE:
				break
			offset += body.field.normal(where) * (SKIN_CLEARANCE - nearest)
		offset = body.global_basis * offset
	_skin_offset = _skin_offset.lerp(offset, 1.0 - exp(-delta * 18.0))
	global_position += _skin_offset


static func _smooth(x: float) -> float:
	var c := clampf(x, 0.0, 1.0)
	return c * c * (3.0 - 2.0 * c)


static func _quad_bezier(p0: Vector3, p1: Vector3, p2: Vector3, t: float) -> Vector3:
	var omt := 1.0 - t
	return omt * omt * p0 + 2.0 * omt * t * p1 + t * t * p2
