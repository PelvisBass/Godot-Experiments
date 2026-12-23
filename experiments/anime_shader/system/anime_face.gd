@tool
class_name AnimeFace
extends BoneAttachment3D
## Tells the shader where the head is and where it looks, for materials with `face_round`, a painted face shadow or eyes
## that show through hair. Add it below the Skeleton3D and pick the head
## bone. The position is stored per mesh, so characters can share their materials.

const LAMPS: Array[StringName] = [&"face_lamp_1", &"face_lamp_2", &"face_lamp_3", &"face_lamp_4", &"face_lamp_5", &"face_lamp_6"]

## Middle of the head, measured from the head bone.
@export var offset: Vector3 = Vector3(0.0, 0.08, 0.0)

## Where the face looks when the character stands in its rest pose, in the space of the skeleton. Zero finds out by the
## eye or toe bones, and takes +Z if there are none.
@export var front: Vector3 = Vector3.ZERO:
	set(value):
		front = value
		_left = 0.0

var _front_in_bone: Vector3 = Vector3.BACK
var _up_in_bone: Vector3 = Vector3.UP
var _parts: Array[MeshInstance3D] = []
var _left: float = 0.0
var _sun: Vector3 = Vector3.ZERO
var _lights: AnimeLightMeter = null # in the editor: a list of lights that is not in the tree


func _ready() -> void:
	process_priority = 90 # after whatever moves the character


func _exit_tree() -> void:
	if _lights != null:
		_lights.free()
		_lights = null


func _process(delta: float) -> void:
	_left -= delta
	if _left <= 0.0:
		_left = 0.5
		_find_parts()
	var place: Transform3D = _place()
	var center: Vector3 = place * offset
	var up: Vector3 = (place.basis * _up_in_bone).normalized()
	var ahead: Vector3 = (place.basis * _front_in_bone).normalized()
	var meter: AnimeLightMeter = _lights if Engine.is_editor_hint() else AnimeLightMeter.get_or_create(get_tree())
	var world: World3D = get_world_3d()
	var sun: Vector3 = meter.sun_direction(world) if meter != null else Vector3.ZERO
	_sun = sun if _sun == Vector3.ZERO else _sun.lerp(sun, 1.0 - exp(-8.0 * delta)) # one sun may replace another
	var lamps: PackedVector3Array = meter.lamps_near(world, center, LAMPS.size()) if meter != null else PackedVector3Array()
	for part: Variant in _parts: # may be freed already
		if is_instance_valid(part):
			(part as MeshInstance3D).set_instance_shader_parameter(&"face_center", center)
			(part as MeshInstance3D).set_instance_shader_parameter(&"face_up", up)
			(part as MeshInstance3D).set_instance_shader_parameter(&"face_front", ahead)
			(part as MeshInstance3D).set_instance_shader_parameter(&"face_sun", _sun)
			for i: int in LAMPS.size():
				var lamp := Vector4(lamps[i].x, lamps[i].y, lamps[i].z, 1.0) if i < lamps.size() else Vector4.ZERO
				(part as MeshInstance3D).set_instance_shader_parameter(LAMPS[i], lamp)


## Where the head is drawn in this frame. The bone is read directly, since this node follows it a frame later.
func _place() -> Transform3D:
	var bones: Skeleton3D = get_parent() as Skeleton3D
	if bones == null or bone_idx < 0 or bone_idx >= bones.get_bone_count():
		return get_global_transform_interpolated()
	return bones.get_global_transform_interpolated() * bones.get_bone_global_pose(bone_idx)


## The meshes that hang on the same skeleton.
func _find_parts() -> void:
	if Engine.is_editor_hint():
		if _lights != null:
			_lights.free()
		_lights = AnimeLightMeter.new()
		_lights.note_lights(get_viewport())
	_parts.clear()
	var bones: Skeleton3D = get_parent() as Skeleton3D
	if bones == null:
		return
	if bone_idx >= 0 and bone_idx < bones.get_bone_count():
		var to_bone: Basis = bones.get_bone_global_rest(bone_idx).basis.inverse()
		_front_in_bone = to_bone * (front if front != Vector3.ZERO else _find_front(bones))
		_up_in_bone = to_bone * Vector3.UP
	for node: Node in bones.get_parent().find_children("*", "MeshInstance3D", true, false):
		var part: MeshInstance3D = node as MeshInstance3D
		if part.get_node_or_null(part.skeleton) == bones:
			_parts.append(part)


func _find_front(bones: Skeleton3D) -> Vector3:
	var eyes := Vector3.ZERO
	var toes := Vector3.ZERO
	var eye_count: int = 0
	for i: int in bones.get_bone_count():
		var title: String = bones.get_bone_name(i).to_lower()
		var here: Vector3 = bones.get_bone_global_rest(i).origin
		var parent: int = bones.get_bone_parent(i)
		if title.contains("eye") and parent == bone_idx:
			eyes += here
			eye_count += 1
		elif title.contains("toe") and parent >= 0:
			toes += here - bones.get_bone_global_rest(parent).origin
	var found: Vector3 = toes
	if eye_count > 0:
		found = eyes / eye_count - bones.get_bone_global_rest(bone_idx).origin
	if Vector2(found.x, found.z).length() < 0.005:
		return Vector3.BACK
	# Characters are built looking along an axis. Taking the nearest one keeps small bone offsets out.
	return Vector3(signf(found.x), 0.0, 0.0) if absf(found.x) > absf(found.z) else Vector3(0.0, 0.0, signf(found.z))
