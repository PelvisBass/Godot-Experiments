class_name ActiveRagdollSupport
extends Node3D
## A line that a character losing its balance may hold on to: a railing, a ledge, a rope, a table edge.
## Put it under a RigidBody3D to make the held thing movable, or anywhere else for a fixed one.

const GROUP: StringName = &"active_ragdoll_support"

@export var from: Vector3 = Vector3(-0.5, 0, 0)
@export var to: Vector3 = Vector3(0.5, 0, 0)

var _anchor: PhysicsBody3D

func _ready() -> void:
	add_to_group(GROUP)
	if get_parent() is RigidBody3D: _anchor = get_parent() as RigidBody3D
	else:
		_anchor = StaticBody3D.new(); _anchor.collision_layer = 0; _anchor.collision_mask = 0
		add_child(_anchor)

func body() -> PhysicsBody3D: return _anchor

func closest(point: Vector3) -> Vector3:
	return Geometry3D.get_closest_point_to_segment(point, global_transform * from, global_transform * to)
