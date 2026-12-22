extends WeatherInteractor
## Keeps the interactor at the lowest point of a rolling ball.


func _process(_delta: float) -> void:
	global_position = (get_parent() as Node3D).global_position + Vector3.DOWN * 0.27
