class_name BottleLiquidController
extends Node3D
## A sealed bottle of liquid. Attach to any Node3D or RigidBody3D and move it; the liquid follows.
##
## Simulated: the liquid volume (conserved at every orientation), the first sloshing mode of the surface
## as a damped oscillator driven by the bottle's real acceleration, spin-up of the liquid, and how
## shaking builds and settles foam.
## Not simulated: splashing, pouring, or the surface breaking up. The surface is one height field.
##
## Rendering is a single ray-traced shader on the glass hull (see bottle_trace.gdshader). Bottles are
## expected to be scaled uniformly.

@export var bottle_shape: BottleMeshGenerator.BottleShape = BottleMeshGenerator.BottleShape.BEER_BOTTLE
@export var profile: BottleLiquidProfile = null
@export_range(0.0, 1.0, 0.01) var fill_ratio: float = 0.65
@export_range(16, 128, 8) var radial_segments: int = 64
@export var has_stopper: bool = true:
	set(value):
		has_stopper = value
		if stopper_mesh_instance != null:
			stopper_mesh_instance.visible = value

@export_group("Light Through The Bottle")
## Tinted, focused light on the surfaces behind the bottle. 0 switches it off and leaves a grey shadow.
@export_range(0.0, 2.0, 0.05) var light_pool_strength: float = 1.0
## The light that shines through. Left empty, the first shadow-casting DirectionalLight3D of the scene.
@export var light_source: DirectionalLight3D = null
## Indirect light on the surfaces around the bottle, as a fraction of the direct light.
@export_range(0.05, 2.0, 0.05) var ambient_ratio: float = 0.3
## How far behind the bottle the light is drawn (m, before scaling).
@export_range(0.1, 2.0, 0.05) var light_pool_reach: float = 0.6

const GRAVITY: float = 9.81
const SUBSTEPS: int = 4
## Smoothing (s) of the measured acceleration; hides the stair-steps of hand- or script-moved bottles.
const ACCEL_SMOOTHING: float = 0.025
const MAX_TILT: float = 1.3
## Thinnest foam (m) that a tilt can spread it to. The renderer draws bare liquid below 0.0002.
const FOAM_FILM: float = 0.0004
## Depth (m) of the hollows in the top of the foam, as in bottle_trace.gdshader.
const FOAM_LUMPS: float = 0.0022
const GLASS_SHADOW: float = 0.28
## With coloured light added on top, the shadow map only has to hold back the light the liquid bends away.
const POOLED_SHADOW: float = 0.88

var hull_mesh_instance: MeshInstance3D = null
var stopper_mesh_instance: MeshInstance3D = null
var shadow_mesh_instance: MeshInstance3D = null
var light_pool_instance: MeshInstance3D = null
var hull_material: ShaderMaterial = null
var light_pool_material: ShaderMaterial = null
var shadow_material: ShaderMaterial = null

## Horizontal slope of the liquid surface in world space (normal is (x, 1, y) normalised).
var slosh_tilt: Vector2 = Vector2.ZERO
var slosh_velocity: Vector2 = Vector2.ZERO
## 0 calm .. 1 violently shaken.
var agitation: float = 0.0
## 0 settled .. 1 fully shaken-up head.
var foam_head_level: float = 0.0
## Short-wave energy on the surface, 0..1.
var ripple_energy: float = 0.0
## Rotation speed of the liquid about the bottle's axis (rad/s).
var liquid_spin: float = 0.0

var _geometry: BottleMeshGenerator.BottleGeometry = null
var _time: float = 0.0
var _prev_tilt: Vector2 = Vector2.ZERO
var _prev_point: Vector3 = Vector3.ZERO
var _prev_velocity: Vector3 = Vector3.ZERO
var _prev_basis: Basis = Basis.IDENTITY
var _acceleration: Vector3 = Vector3.ZERO
var _motion_ready: bool = false
var _since_moved: float = 0.0
var _solved_normal: Vector3 = Vector3.ZERO
var _solved_fill: float = -1.0
var _plane_offset: float = 0.0
var _solved_foam: float = -1.0
var _foam_depth: float = 0.0
var _level_fill: float = -1.0
var _level_offset: float = 0.0
var _pooled: bool = false
var _next_light_search: float = 0.0


func _ready() -> void:
	if profile == null:
		profile = BottleLiquidProfile.create_preset(BottleLiquidProfile.FluidPreset.CRAFT_BEER)
	rebuild_bottle(bottle_shape)


func rebuild_bottle(shape: BottleMeshGenerator.BottleShape) -> void:
	bottle_shape = shape
	_geometry = BottleMeshGenerator.generate(shape, radial_segments)
	_solved_fill = -1.0
	_level_fill = -1.0
	_motion_ready = false

	if hull_mesh_instance == null:
		hull_material = ShaderMaterial.new()
		hull_material.shader = _load_shader("bottle_trace.gdshader")
		hull_mesh_instance = _add_mesh("Hull", hull_material)
		hull_mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		shadow_material = ShaderMaterial.new()
		shadow_material.shader = _load_shader("bottle_shadow.gdshader")
		shadow_mesh_instance = _add_mesh("ShadowCaster", shadow_material)
		shadow_mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		stopper_mesh_instance = _add_mesh("Stopper", null)
		light_pool_material = ShaderMaterial.new()
		light_pool_material.shader = _load_shader("bottle_light_pool.gdshader")
		light_pool_material.render_priority = -1
		light_pool_instance = _add_mesh("LightPool", light_pool_material)
		light_pool_instance.mesh = BoxMesh.new()
		light_pool_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		light_pool_instance.top_level = true
	hull_mesh_instance.mesh = _geometry.hull_mesh
	shadow_mesh_instance.mesh = _geometry.shadow_mesh
	stopper_mesh_instance.mesh = _geometry.stopper_mesh
	stopper_mesh_instance.material_override = _make_stopper_material(_geometry.stopper_style)
	stopper_mesh_instance.visible = has_stopper

	for material: ShaderMaterial in [hull_material, light_pool_material]:
		material.set_shader_parameter("shape_sdf", _geometry.sdf_texture)
		material.set_shader_parameter("shape_rect", _geometry.sdf_rect)
		material.set_shader_parameter("shape_y_range", Vector2(_geometry.hull_min_y, _geometry.hull_max_y))
	hull_material.set_shader_parameter("shape_texel", _geometry.sdf_texel)
	hull_material.set_shader_parameter("max_radius", _geometry.max_radius)
	apply_profile(profile)


func apply_profile(new_profile: BottleLiquidProfile) -> void:
	if new_profile == null:
		return
	profile = new_profile
	if hull_material == null:
		return
	var m: ShaderMaterial = hull_material
	for material: ShaderMaterial in [hull_material, light_pool_material]:
		material.set_shader_parameter("liquid_extinction", _extinction(profile.transmission_color, profile.transmission_depth))
		material.set_shader_parameter("liquid_ior", profile.ior)
		material.set_shader_parameter("turbidity", profile.turbidity)
		material.set_shader_parameter("glass_extinction", _extinction(profile.glass_color, 0.01))
	m.set_shader_parameter("scatter_color", profile.scatter_color)
	m.set_shader_parameter("emission_color", profile.emission_color)
	m.set_shader_parameter("emission_strength", profile.emission_strength)
	m.set_shader_parameter("glass_ior", profile.glass_ior)
	m.set_shader_parameter("condensation", profile.condensation)
	m.set_shader_parameter("meniscus_height", profile.meniscus_height)
	m.set_shader_parameter("foam_color", profile.foam_color)
	m.set_shader_parameter("bubble_rise_speed", profile.bubble_rise_speed)
	m.set_shader_parameter("bubble_scale", profile.bubble_scale)
	shadow_material.set_shader_parameter("glass_opacity", GLASS_SHADOW)
	light_pool_material.set_shader_parameter("glass_opacity", GLASS_SHADOW)
	light_pool_material.set_shader_parameter("liquid_opacity", POOLED_SHADOW)
	_pooled = false
	_update_shadow_opacity()


## The shadow alone stands for all light that gets through, unless the light pool adds it in colour.
func _update_shadow_opacity() -> void:
	var opacity: float = clampf(1.0 - 0.75 * _luminance_after(profile, _geometry.cavity_max_radius * 1.6), 0.3, 0.95)
	shadow_material.set_shader_parameter("liquid_opacity", POOLED_SHADOW if _pooled else opacity)


func set_fill_ratio(value: float) -> void:
	fill_ratio = clampf(value, 0.0, 1.0)


## (radius, height) of the glass, for fitting a collision shape.
func get_outer_dimensions() -> Vector2:
	if _geometry == null:
		_geometry = BottleMeshGenerator.generate(bottle_shape, radial_segments)
	return Vector2(_geometry.max_radius, _geometry.hull_max_y - _geometry.hull_min_y)


## Distance from the node's origin down to the foot of the bottle.
func get_foot_offset() -> float:
	if _geometry == null:
		_geometry = BottleMeshGenerator.generate(bottle_shape, radial_segments)
	return -_geometry.hull_min_y


## Thickness of the foam (m) while the bottle stands upright. Tilted, the same foam spreads over a larger
## surface and gets thinner.
func get_foam_thickness() -> float:
	if profile == null or fill_ratio <= 0.001:
		return 0.0
	return (profile.base_foam_thickness + profile.shake_foam_boost * foam_head_level) * clampf(fill_ratio * 6.0, 0.0, 1.0)


## A sudden jolt. `dir_xz` is the direction the liquid is thrown (random when zero).
func trigger_shake_impulse(strength: float = 1.0, dir_xz: Vector2 = Vector2.ZERO) -> void:
	var dir: Vector2 = dir_xz.normalized() if dir_xz.length_squared() > 1e-4 else Vector2.from_angle(randf() * TAU)
	slosh_velocity += dir * strength * 9.0 * lerpf(1.0, 0.25, profile.viscosity) * profile.slosh_sensitivity
	agitation = minf(agitation + strength * 0.22, 1.0)
	ripple_energy = minf(ripple_energy + strength * 0.5, 1.0)
	foam_head_level = minf(foam_head_level + strength * 0.16, 1.0)


# --- Simulation (fixed step, so it behaves the same at any frame rate) ---------------------------

func _physics_process(delta: float) -> void:
	if _geometry == null or profile == null:
		return
	_measure_motion(delta)
	var visc: float = profile.viscosity

	# First sloshing mode of a round tank: w^2 = g k tanh(k h) with k = 1.841 / R. A bottle on its side
	# has a long, shallow surface instead, so the length that matters moves towards half its height.
	var up_y: float = absf(global_basis.y.normalized().y)
	var half_length: float = (_geometry.cavity_max_y - _geometry.cavity_min_y) * 0.5
	var radius: float = lerpf(half_length, _geometry.cavity_max_radius, up_y) * global_basis.x.length()
	var depth: float = maxf(fill_ratio, 0.05) * lerpf(_geometry.cavity_max_radius, half_length, up_y) * 2.0
	var k: float = 1.841 / radius
	var g_eff: float = maxf(GRAVITY + _acceleration.y, 0.4)
	var omega: float = sqrt(g_eff * k * tanh(k * depth))
	# About 4 % of critical for water in a small bottle, overdamped for honey.
	var zeta: float = 0.04 + 1.6 * visc * visc
	# At rest in the bottle's accelerating frame the surface is perpendicular to (gravity - acceleration).
	var target: Vector2 = Vector2(_acceleration.x, _acceleration.z) / g_eff * profile.slosh_sensitivity
	target = target.limit_length(MAX_TILT)
	_prev_tilt = slosh_tilt
	var h: float = delta / float(SUBSTEPS)
	for i: int in range(SUBSTEPS):
		slosh_velocity += (target - slosh_tilt) * (omega * omega * h)
		slosh_velocity /= 1.0 + 2.0 * zeta * omega * h
		slosh_tilt += slosh_velocity * h
	if slosh_tilt.length() > MAX_TILT:
		# The wave has hit the shoulder of the bottle and breaks: energy goes into ripples and foam.
		slosh_tilt = slosh_tilt.limit_length(MAX_TILT)
		slosh_velocity *= 0.5
		ripple_energy = minf(ripple_energy + 0.2, 1.0)

	var shake: float = maxf(_acceleration.length() - 6.0, 0.0) * 0.045 * profile.slosh_sensitivity
	agitation = minf(agitation + shake * delta, 1.0)
	foam_head_level = minf(foam_head_level + shake * delta * (0.4 + 0.6 * agitation), 1.0)
	agitation *= exp(-lerpf(0.30, 0.70, visc) * delta)
	foam_head_level = maxf(foam_head_level - profile.foam_settle_rate * delta * (0.2 + 0.8 * foam_head_level), 0.0)
	var ripple_drive: float = clampf(slosh_velocity.length() * 0.10 + agitation * 0.6, 0.0, 1.0) * (1.0 - visc)
	ripple_energy = lerpf(ripple_energy, ripple_drive, 1.0 - exp(-(3.0 + 6.0 * visc) * delta))


func _measure_motion(delta: float) -> void:
	# Measured at the middle of the cavity, so swinging a bottle by its neck throws the liquid too.
	var middle: float = (_geometry.cavity_min_y + _geometry.cavity_max_y) * 0.5
	var point: Vector3 = global_transform * Vector3(0.0, middle, 0.0)
	var frame: Basis = global_basis.orthonormalized()
	if not _motion_ready or point.distance_to(_prev_point) > 1.5:
		_prev_point = point
		_prev_velocity = Vector3.ZERO
		_prev_basis = frame
		_acceleration = Vector3.ZERO
		_motion_ready = true
		return
	# Something moved by a slower loop than physics (a script at 30 fps) stands still on some ticks. Those
	# are not stops: wait for the next change and measure over the whole gap.
	_since_moved += delta
	if point.is_equal_approx(_prev_point) and frame.is_equal_approx(_prev_basis) and _since_moved < 0.06:
		return
	delta = _since_moved
	_since_moved = 0.0
	var velocity: Vector3 = (point - _prev_point) / delta
	var raw: Vector3 = ((velocity - _prev_velocity) / delta).limit_length(80.0)
	_acceleration = _acceleration.lerp(raw, 1.0 - exp(-delta / ACCEL_SMOOTHING))
	# The glass drags the liquid round with it; water takes a few seconds to catch up, honey does not.
	var turn: Quaternion = (frame * _prev_basis.inverse()).get_rotation_quaternion()
	var spin: float = (turn.get_axis() * wrapf(turn.get_angle(), -PI, PI)).dot(frame.y) / delta if turn.get_angle() > 1e-5 else 0.0
	liquid_spin = lerpf(liquid_spin, clampf(spin, -40.0, 40.0), 1.0 - exp(-delta * lerpf(0.5, 12.0, profile.viscosity)))
	_prev_point = point
	_prev_velocity = velocity
	_prev_basis = frame


# --- Rendering state -----------------------------------------------------------------------------

func _process(delta: float) -> void:
	if hull_material == null or not is_visible_in_tree():
		return
	_time += delta
	var tilt: Vector2 = _prev_tilt.lerp(slosh_tilt, Engine.get_physics_interpolation_fraction())
	var to_local_dir: Basis = global_basis.orthonormalized().inverse()
	var up: Vector3 = (to_local_dir * Vector3.UP).normalized()
	var normal: Vector3 = (to_local_dir * Vector3(tilt.x, 1.0, tilt.y)).normalized()
	if fill_ratio != _solved_fill or normal.distance_squared_to(_solved_normal) > 1e-9:
		_plane_offset = _solve_plane_offset(normal, fill_ratio)
		_solved_fill = fill_ratio
		_solved_normal = normal
		_solved_foam = -1.0
	var foam: float = get_foam_thickness()
	if foam != _solved_foam:
		_foam_depth = _solve_foam_depth(normal, foam)
		_solved_foam = foam

	# A spinning liquid takes the shape of a paraboloid, w^2 r^2 / 2g; only while the bottle stands up.
	var standing: float = clampf(up.y, 0.0, 1.0)
	var bowl: float = minf(liquid_spin * liquid_spin / (2.0 * GRAVITY), 25.0) * standing * standing

	var m: ShaderMaterial = hull_material
	m.set_shader_parameter("time", _time)
	m.set_shader_parameter("surface_plane", Vector4(normal.x, normal.y, normal.z, _plane_offset))
	m.set_shader_parameter("surface_bowl", bowl)
	m.set_shader_parameter("up_local", up)
	m.set_shader_parameter("ripple_amplitude", 0.0022 * ripple_energy)
	m.set_shader_parameter("foam_thickness", _foam_depth)
	m.set_shader_parameter("bubble_density", clampf(profile.bubble_density + profile.shake_bubble_boost * agitation, 0.0, 1.0))
	m.set_shader_parameter("agitation", agitation)
	m.set_shader_parameter("stopper_y", _geometry.cavity_max_y if has_stopper else 10.0)
	shadow_material.set_shader_parameter("surface_plane", Vector4(normal.x, normal.y, normal.z, _plane_offset))
	light_pool_material.set_shader_parameter("surface_plane", Vector4(normal.x, normal.y, normal.z, _plane_offset))
	_update_light_pool()


## Fits the box of the light pool around the bottle's shadow.
func _update_light_pool() -> void:
	if light_source == null or not is_instance_valid(light_source):
		light_source = _find_light()
	var lit: bool = light_pool_strength > 0.0 and light_source != null and light_source.is_visible_in_tree()
	if lit != _pooled:
		_pooled = lit
		_update_shadow_opacity()
	light_pool_instance.visible = lit
	if not lit:
		return
	var scale_factor: float = global_basis.x.length()
	var axis: Vector3 = global_basis.y.normalized()
	var to_light: Vector3 = light_source.global_basis.z.normalized()
	var across: Vector3 = axis.cross(to_light)
	across = across.normalized() if across.length() > 0.01 else global_basis.x.normalized()
	var box := Basis(across, to_light.cross(across), to_light)
	var half_height: float = (_geometry.hull_max_y - _geometry.hull_min_y) * 0.5
	var half := Vector3.ZERO
	for i: int in range(3):
		var along: float = absf(axis.dot(box[i]))
		half[i] = half_height * along + _geometry.max_radius * sqrt(maxf(1.0 - along * along, 0.0))
	var middle: Vector3 = global_transform * Vector3(0.0, (_geometry.hull_max_y + _geometry.hull_min_y) * 0.5, 0.0)
	var length: float = half.z + light_pool_reach
	# Light bent outwards lands a little beside the shadow.
	var size := Vector3((half.x + 0.03) * 2.0, half.y * 2.0, length) * scale_factor
	light_pool_instance.global_transform = Transform3D(box * Basis.from_scale(size), middle - to_light * length * 0.5 * scale_factor)
	var m: ShaderMaterial = light_pool_material
	m.set_shader_parameter("world_to_bottle", global_transform.affine_inverse())
	m.set_shader_parameter("to_light", (global_basis.orthonormalized().inverse() * to_light).normalized())
	m.set_shader_parameter("unit", scale_factor)
	m.set_shader_parameter("strength", light_pool_strength)
	m.set_shader_parameter("ambient_ratio", ambient_ratio)
	m.set_shader_parameter("reach", light_pool_reach)


func _find_light() -> DirectionalLight3D:
	# Searching the whole scene is slow, so a scene without a light is only searched once a second.
	if _time < _next_light_search:
		return null
	_next_light_search = _time + 1.0
	for node: Node in get_tree().root.find_children("*", "DirectionalLight3D", true, false):
		var light := node as DirectionalLight3D
		if light.shadow_enabled and light.is_visible_in_tree():
			return light
	return null


# --- Volume solver -------------------------------------------------------------------------------

## Height of the plane dot(p, normal) = d below which exactly `fill` of the cavity lies.
func _solve_plane_offset(normal: Vector3, fill: float) -> float:
	var ny: float = normal.y
	var nr: float = sqrt(normal.x * normal.x + normal.z * normal.z)
	var span: Vector2 = _cavity_span(ny, nr)
	if fill <= 0.001:
		return span.x - 0.05
	if fill >= 0.999:
		return span.y + 0.05
	return _solve_height(ny, nr, fill * _geometry.cavity_volume, span.x, span.y)


## Thickness of the foam on the tilted surface: as much foam as `upright` metres of it on a level bottle.
func _solve_foam_depth(normal: Vector3, upright: float) -> float:
	if upright < FOAM_FILM:
		return upright
	if fill_ratio != _level_fill:
		_level_offset = _solve_plane_offset(Vector3.UP, fill_ratio)
		_level_fill = fill_ratio
	var foam_volume: float = _volume_below(1.0, 0.0, _level_offset + upright) - _volume_below(1.0, 0.0, _level_offset)
	var ny: float = normal.y
	var nr: float = sqrt(normal.x * normal.x + normal.z * normal.z)
	var top: float = _cavity_span(ny, nr).y
	var target: float = _volume_below(ny, nr, _plane_offset) + foam_volume
	if target >= 0.999 * _geometry.cavity_volume:
		return maxf(top - _plane_offset, 0.0) + FOAM_LUMPS # no gas left
	return maxf(_solve_height(ny, nr, target, _plane_offset, top) - _plane_offset, FOAM_FILM)


## Lowest and highest point of the cavity along the normal.
func _cavity_span(ny: float, nr: float) -> Vector2:
	var span := Vector2(INF, -INF)
	for s: Vector3 in _geometry.slabs:
		var reach: float = nr * s.y + absf(ny) * s.z * 0.5
		span.x = minf(span.x, ny * s.x - reach)
		span.y = maxf(span.y, ny * s.x + reach)
	return span


func _solve_height(ny: float, nr: float, target: float, lo: float, hi: float) -> float:
	for i: int in range(12):
		var mid: float = 0.5 * (lo + hi)
		if _volume_below(ny, nr, mid) < target:
			lo = mid
		else:
			hi = mid
	return 0.5 * (lo + hi)


## Volume of the cavity below a plane. Every slab is a disc; the part of it below is exact.
func _volume_below(ny: float, nr: float, d: float) -> float:
	var sum: float = 0.0
	for i: int in range(_geometry.slabs.size()):
		var s: Vector3 = _geometry.slabs[i]
		var half: float = absf(ny) * s.z * 0.5
		var across: float = nr * s.y
		var x: float = d - ny * s.x
		if x >= across + half:
			sum += _geometry.slab_volumes[i]
		elif x > -across - half:
			var fraction: float
			if across < half * 1e-4:
				fraction = 0.5 + 0.5 * x / half
			elif half < across * 1e-4:
				var u: float = clampf(x / across, -1.0, 1.0)
				fraction = (acos(-u) + u * sqrt(1.0 - u * u)) / PI
			else:
				fraction = (_chord_integral((x + half) / across) - _chord_integral((x - half) / across)) * across / (2.0 * half)
			sum += _geometry.slab_volumes[i] * fraction
	return sum


## Integral from -1 to u of the share of a unit disc that lies below a chord at that height.
static func _chord_integral(u: float) -> float:
	if u <= -1.0:
		return 0.0
	if u >= 1.0:
		return u
	var w: float = 1.0 - u * u
	return (u * acos(-u) + sqrt(w) * (1.0 - w / 3.0)) / PI


# --- Helpers -------------------------------------------------------------------------------------

func _add_mesh(mesh_name: String, material: Material) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	instance.name = mesh_name
	instance.material_override = material
	add_child(instance)
	return instance


static func _load_shader(file: String) -> Shader:
	var script: Script = BottleLiquidController as Script
	return load(script.resource_path.get_base_dir().path_join("shaders").path_join(file)) as Shader


## Beer-Lambert extinction (1/m) that turns white into `color` after `distance`.
static func _extinction(color: Color, distance: float) -> Vector3:
	var c: Color = color.srgb_to_linear()
	return -Vector3(log(maxf(c.r, 1e-4)), log(maxf(c.g, 1e-4)), log(maxf(c.b, 1e-4))) / maxf(distance, 1e-4)


static func _luminance_after(p: BottleLiquidProfile, distance: float) -> float:
	var e: Vector3 = _extinction(p.transmission_color, p.transmission_depth) * distance
	return 0.2126 * exp(-e.x) + 0.7152 * exp(-e.y) + 0.0722 * exp(-e.z)


static func _make_stopper_material(style: BottleMeshGenerator.StopperStyle) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	match style:
		BottleMeshGenerator.StopperStyle.CROWN_CAP:
			m.albedo_color = Color(0.72, 0.56, 0.26)
			m.metallic = 1.0
			m.roughness = 0.32
		BottleMeshGenerator.StopperStyle.BAR_TOP:
			m.albedo_color = Color(0.10, 0.055, 0.03)
			m.roughness = 0.30
			m.clearcoat_enabled = true
		_:
			m.albedo_color = Color(0.56, 0.39, 0.24)
			m.roughness = 0.92
	return m
