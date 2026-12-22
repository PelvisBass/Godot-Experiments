@tool
class_name WindForceZone
extends Node3D
## A local wind: fan, outward blast or whirlwind. GlobalWindField finds it by itself and uses the
## eight zones nearest to the camera. Without GlobalWindField.set_ground() a zone moves grass at every height.

enum ZoneMode {
	RADIAL_BLAST = 0,     ## Pushes outward from center (fan burst, pressure dome)
	DIRECTIONAL_FAN = 1,  ## Pushes along this node's -Z forward axis inside radius
	VORTEX_SWIRL = 2,     ## Tangential swirl around this node's +Y axis (whirlwind / rotor wash)
}

@export var enabled: bool = true
@export var mode: ZoneMode = ZoneMode.VORTEX_SWIRL
@export_range(0.5, 40.0, 0.25) var radius: float = 8.0
@export_range(-40.0, 40.0, 0.25) var strength: float = 12.0
@export_range(0.0, 1.0, 0.05) var pulse_amplitude: float = 0.2
@export_range(0.1, 10.0, 0.1) var pulse_frequency: float = 1.4


func _enter_tree() -> void:
	add_to_group("global_wind_zones")


func _exit_tree() -> void:
	remove_from_group("global_wind_zones")


func get_effective_strength(sim_time: float) -> float:
	if not enabled:
		return 0.0
	return strength * (1.0 + pulse_amplitude * sin(sim_time * pulse_frequency * TAU))


## Wind this zone adds at a point. Matches the zone loop in wind_field_compute.glsl, and also fades with height.
func get_wind_at(world_pos: Vector3, sim_time: float) -> Vector3:
	var offset := world_pos - global_position
	var flat := Vector2(offset.x, offset.z)
	var dist := flat.length()
	var push := get_effective_strength(sim_time) * (1.0 - smoothstep(0.0, radius, dist))
	push *= 1.0 - smoothstep(0.5 * radius, 1.5 * radius, absf(offset.y))
	var outward := flat / dist if dist > 0.01 else Vector2.ZERO
	var wind := outward * push
	match mode:
		ZoneMode.DIRECTIONAL_FAN:
			wind = _flat_forward() * push
		ZoneMode.VORTEX_SWIRL:
			push *= clampf(dist / (radius * 0.22), 0.0, 1.0)
			wind = (Vector2(-outward.y, outward.x) * 0.92 + outward * 0.28) * push
	return Vector3(wind.x, 0.0, wind.y)


## Two vec4 for the compute shader: position and radius, then direction in XZ, mode and strength.
func pack_gpu_floats(sim_time: float) -> PackedFloat32Array:
	var pos := global_position
	var forward := _flat_forward()
	return PackedFloat32Array([pos.x, pos.y, pos.z, radius,
			forward.x, forward.y, float(mode), get_effective_strength(sim_time)])


func _flat_forward() -> Vector2:
	var forward := -global_transform.basis.z
	return Vector2(forward.x, forward.z).normalized()
