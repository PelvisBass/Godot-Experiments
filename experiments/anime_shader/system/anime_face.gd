@tool
class_name AnimeFace
extends BoneAttachment3D
## Tells the shader where the head is, for materials with `face_round`. Add it below the Skeleton3D and pick the head
## bone. The position is stored per mesh, so characters can share their materials.

## Middle of the head, measured from the head bone.
@export var offset: Vector3 = Vector3(0.0, 0.08, 0.0)

var _parts: Array[MeshInstance3D] = []
var _left: float = 0.0


func _process(delta: float) -> void:
	_left -= delta
	if _left <= 0.0:
		_left = 0.5
		_find_parts()
	var center: Vector3 = global_transform * offset
	var up: Vector3 = global_basis.y.normalized()
	for part: Variant in _parts: # may be freed already
		if is_instance_valid(part):
			(part as MeshInstance3D).set_instance_shader_parameter(&"face_center", center)
			(part as MeshInstance3D).set_instance_shader_parameter(&"face_up", up)


## The meshes that hang on the same skeleton.
func _find_parts() -> void:
	_parts.clear()
	var bones: Skeleton3D = get_parent() as Skeleton3D
	if bones == null:
		return
	for node: Node in bones.get_parent().find_children("*", "MeshInstance3D", true, false):
		var part: MeshInstance3D = node as MeshInstance3D
		if part.get_node_or_null(part.skeleton) == bones:
			_parts.append(part)
