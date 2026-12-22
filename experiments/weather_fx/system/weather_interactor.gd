class_name WeatherInteractor
extends Node3D
## Presses into lying snow. Put one under each foot, wheel or anything that rolls or slides.
## Its origin is the lowest point.

const GROUP: StringName = &"weather_interactors"

@export_range(0.02, 3.0, 0.01) var radius: float = 0.14
## 1 presses the snow down as far as it goes.
@export_range(0.0, 1.0, 0.05) var pressure: float = 1.0
@export var enabled: bool = true

var _last: Vector3 = Vector3.INF


func _enter_tree() -> void:
	add_to_group(GROUP)
	_last = Vector3.INF


## Segment covered since the last call, as [start, end]. WeatherFX calls this when it updates the ground.
func take_segment() -> Array[Vector3]:
	var here := global_position
	var from := here if _last == Vector3.INF or _last.distance_to(here) > 3.0 else _last
	_last = here
	return [from, here]
