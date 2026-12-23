class_name AnimeFace
extends BoneAttachment3D
## Tells the face materials where the head is, for their face_round setting. Add it below the Skeleton3D, pick the head
## bone and set `offset` to the middle of the head. Heads that share a material would share this position.

## Middle of the head, seen from the head bone.
@export var offset: Vector3 = Vector3(0.0, 0.08, 0.0)
@export var materials: Array[AnimeMaterial] = []


func _process(_delta: float) -> void:
	var center: Vector3 = global_transform * offset
	var up: Vector3 = global_basis.y.normalized()
	for material: AnimeMaterial in materials:
		material.set_shader_parameter(&"face_center", center)
		material.set_shader_parameter(&"face_up", up)
