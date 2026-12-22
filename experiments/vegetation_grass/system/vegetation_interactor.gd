@tool
class_name VegetationInteractor
extends Node3D
## Drop-in interactive foliage disturber (attach to characters, animals, vehicles, or rolling boulders).
## Automatically discovered by VegetationInteractionField (up to 32 active interactors).

@export var enabled: bool = true
@export_range(0.15, 6.0, 0.05) var radius: float = 0.95
@export_range(0.0, 4.0, 0.05) var push_strength: float = 1.65
@export_range(0.0, 1.0, 0.02) var flatten_strength: float = 0.85
## Higher above the ground than this, the node does not touch the grass. Needs the field's `terrain_map`.
@export_range(0.0, 4.0, 0.05) var ground_clearance_max: float = 1.6

var _prev_pos: Vector3 = Vector3.ZERO
var _has_prev: bool = false
var current_velocity: Vector3 = Vector3.ZERO


func _enter_tree() -> void:
	add_to_group("vegetation_interactors")
	_has_prev = false


func _exit_tree() -> void:
	remove_from_group("vegetation_interactors")


func _process(delta: float) -> void:
	if Engine.is_editor_hint() or not is_inside_tree():
		return
	var pos: Vector3 = global_position
	if _has_prev and delta > 0.0001:
		var raw_vel: Vector3 = (pos - _prev_pos) / delta
		current_velocity = current_velocity.lerp(raw_vel, clampf(delta * 14.0, 0.0, 1.0))
	else:
		current_velocity = Vector3.ZERO
	_prev_pos = pos
	_has_prev = true
