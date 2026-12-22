class_name MenuSpring
extends RefCounted
## A damped spring. Everything in the menu that moves is pulled by one, so it can change its mind halfway.

var value: float = 0.0
var velocity: float = 0.0
var target: float = 0.0
var _frequency: float
var _damping: float


## frequency: swings per second. damping: 1 arrives without overshoot, less swings past.
func _init(start: float = 0.0, frequency: float = 3.0, damping: float = 0.7) -> void:
	value = start
	target = start
	_frequency = frequency
	_damping = damping


func step(delta: float) -> float:
	var omega: float = TAU * _frequency
	var left: float = minf(delta, 0.1)
	while left > 0.0:
		var dt: float = minf(left, 1.0 / 240.0)
		velocity += (omega * omega * (target - value) - 2.0 * _damping * omega * velocity) * dt
		value += velocity * dt
		left -= dt
	return value


func jump(to: float) -> void:
	value = to
	target = to
	velocity = 0.0
