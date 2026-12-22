@tool
class_name StrandHairWindZone
extends Node3D
## Reusable localized aerodynamic force / wind blower / radial impulse volume.
## Automatically discovered by StrandHairManager (up to 8 active zones).

enum ZoneMode {
	RADIAL_BLAST = 0,     ## Pushes hair outward from center (explosion, fan blast)
	DIRECTIONAL_FAN = 1,  ## Pushes along this node's -Z forward axis inside radius
	VORTEX_SWIRL = 2,     ## Tangential swirl around this node's +Y axis (rotor wash / slipstream)
}

@export var enabled: bool = true
@export var mode: ZoneMode = ZoneMode.DIRECTIONAL_FAN
@export_range(0.1, 25.0, 0.1) var radius: float = 3.0
@export_range(-30.0, 30.0, 0.2) var strength: float = 8.0
@export_range(0.0, 1.0, 0.05) var pulse_amplitude: float = 0.25
@export_range(0.1, 10.0, 0.1) var pulse_frequency: float = 1.8


func _enter_tree() -> void:
	add_to_group("strand_hair_wind_zones")


func _exit_tree() -> void:
	remove_from_group("strand_hair_wind_zones")


## Packs into 8 floats (2 x vec4) matching GLSL GlobalSimParams.wind_zones.
func pack_gpu_floats(sim_time: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(8)
	var pos := global_position
	var dir := -global_transform.basis.z.normalized()
	if mode == ZoneMode.VORTEX_SWIRL:
		dir = global_transform.basis.y.normalized()
	var mod_strength := strength * (1.0 + pulse_amplitude * sin(sim_time * pulse_frequency * TAU))
	if not enabled:
		mod_strength = 0.0

	out[0] = pos.x
	out[1] = pos.y
	out[2] = pos.z
	out[3] = maxf(radius, 0.05)
	out[4] = dir.x
	out[5] = dir.y
	out[6] = dir.z
	# Encode mode cleanly in fractional sign/offset or pass integer mode + strength:
	# We encode strength in w, and pack mode via small bias? Better: use separate packing
	# Actually: strength is float; let's encode mode in radius sign? No, keep clean:
	# radial = mode 0 -> dir = (0,0,0), w = strength
	# directional = mode 1 -> dir = forward unit vec, w = strength
	# vortex = mode 2 -> dir = up unit vec * 2.0 (length ~ 2.0 signals vortex!), w = strength
	if mode == ZoneMode.RADIAL_BLAST:
		out[4] = 0.0
		out[5] = 0.0
		out[6] = 0.0
	elif mode == ZoneMode.VORTEX_SWIRL:
		out[4] = dir.x * 2.0
		out[5] = dir.y * 2.0
		out[6] = dir.z * 2.0
	out[7] = mod_strength
	return out
