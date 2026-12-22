class_name FluidOpenOceanMesh
extends MeshInstance3D

## Open sea around a FluidWaterDomain, out to the horizon.
##
## The surface is a sum of waves sampled from the JONSWAP wind-sea spectrum, plus the swell that drives
## the domain's open boundary. It leaves out the domain's own square and joins it at the simulated edge
## height. `sample()` gives the same surface on the CPU, for floating bodies outside the domain.

const WAVE_COUNT: int = 48
const GRAVITY: float = 9.81
## Swell driving the +X boundary: angular frequency, wavenumber along Z, share, phase.
## swe_fvm_rk2.glsl uses the same numbers.
const SWELL: Array[Vector4] = [Vector4(1.65, 0.14, 0.72, 0.0), Vector4(2.45, -0.22, 0.28, 1.3)]

@export var domain_path: NodePath
@export var outer_radius: float = 3000.0
@export_range(16, 160) var radial_rings: int = 80
@export_range(16, 160) var edge_subdivisions: int = 72

@export_group("Sea")
## Wind (m/s, XZ) used when the scene has none.
@export var fallback_wind: Vector2 = Vector2(-5.0, 1.2)
## Distance (km) the wind has blown over water. Longer means bigger, longer waves.
@export_range(1.0, 1000.0) var fetch_km: float = 60.0
@export_range(0.0, 3.0) var wave_scale: float = 1.0
## Horizontal pull towards the crests. 0 = round waves, 1 = sharp.
@export_range(0.0, 1.2) var choppiness: float = 0.8
@export_range(0.0, 1.0) var whitecaps: float = 0.5
@export var random_seed: int = 7

var _domain: FluidWaterDomain
var _mat: ShaderMaterial
var _waves: PackedVector4Array = PackedVector4Array()
var _phases: PackedFloat32Array = PackedFloat32Array()
var _built_wind: Vector2 = Vector2.INF
var _built_swell: float = -1.0


func _ready() -> void:
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_setup_ocean.call_deferred()


func _setup_ocean() -> void:
	if not is_inside_tree():
		return
	if not domain_path.is_empty():
		_domain = get_node_or_null(domain_path) as FluidWaterDomain
	if _domain == null:
		_domain = _find_domain(get_tree().root)
	if _domain == null:
		push_warning("FluidOpenOceanMesh: no FluidWaterDomain found; the ocean stays hidden.")
		return
	global_transform = Transform3D(Basis.IDENTITY, Vector3(_domain.global_position.x, 0.0, _domain.global_position.z))
	mesh = _build_mesh(_domain.domain_size)

	var base_dir: String = (get_script() as Script).resource_path.get_base_dir()
	_mat = ShaderMaterial.new()
	_mat.shader = load(base_dir.path_join("shaders/water_open_ocean.gdshader")) as Shader
	_mat.set_shader_parameter("render_state_tex", _domain.render_state_texture)
	_mat.set_shader_parameter("domain_origin_xz", Vector2(_domain.global_position.x, _domain.global_position.z))
	_mat.set_shader_parameter("domain_size", _domain.domain_size)
	_mat.set_shader_parameter("grid_size", Vector2(_domain.grid_resolution))
	_mat.set_shader_parameter("scatter_color", _domain.scatter_color)
	_mat.set_shader_parameter("foam_color", _domain.foam_color)
	material_override = _mat
	_domain.set_open_ocean(self)
	_update()


func _find_domain(n: Node) -> FluidWaterDomain:
	if n is FluidWaterDomain:
		return n as FluidWaterDomain
	for c: Node in n.get_children():
		var found: FluidWaterDomain = _find_domain(c)
		if found != null:
			return found
	return null


func _process(_delta: float) -> void:
	if _mat != null and is_instance_valid(_domain):
		_update()


func _update() -> void:
	var wind: Vector2 = _domain.get_wind_xz()
	if wind.length() < 0.5:
		wind = fallback_wind
	# The spectrum is cheap but changes every phase speed, so gusts must not touch it.
	if wind.distance_to(_built_wind) > 1.5 or not is_equal_approx(_built_swell, _domain.ocean_swell_amp):
		_build_waves(wind, _domain.ocean_swell_amp)
	for target: ShaderMaterial in [_mat, _domain.get_surface_material()]:
		if target != null:
			target.set_shader_parameter("ocean_time", _domain.get_sim_time())
	_mat.set_shader_parameter("ocean_level", _domain.initial_water_level)
	_mat.set_shader_parameter("whitecaps", whitecaps)
	_mat.set_shader_parameter("stylized_mode", 1.0 if _domain.stylized_mode else 0.0)


## Samples the JONSWAP spectrum (Hasselmann et al. 1973) at log-spaced wavelengths, spread around the
## wind direction as cos^2.
func _build_waves(wind: Vector2, swell_amp: float) -> void:
	# Keep directions and phases while only the wind strength changes, so the sea does not jump.
	var rng := RandomNumberGenerator.new()
	rng.seed = random_seed
	_built_wind = wind
	_built_swell = swell_amp
	_waves.resize(WAVE_COUNT)
	_phases.resize(WAVE_COUNT)

	for i: int in SWELL.size():
		var s: Vector4 = SWELL[i]
		# Deep water: |k| = w^2 / g. Travels towards -X, into the open boundary, with crest height
		# sin(w t + kz z + phase) at the boundary as in the solver.
		var kx: float = sqrt(maxf(pow(s.x * s.x / GRAVITY, 2.0) - s.y * s.y, 0.01))
		var edge_x: float = _domain.global_position.x + _domain.domain_size.x * 0.5
		_waves[i] = Vector4(-kx, -s.y, swell_amp * s.z, s.x)
		_phases[i] = kx * edge_x + s.y * _domain.global_position.z - s.w + PI * 0.5

	var speed: float = maxf(wind.length(), 0.5)
	var heading: float = wind.angle()
	var fetch: float = GRAVITY * fetch_km * 1000.0 / (speed * speed)
	var peak: float = 22.0 * (GRAVITY / speed) * pow(fetch, -0.33)
	var energy: float = 0.076 * pow(fetch, -0.22)
	var count: int = WAVE_COUNT - SWELL.size()
	var longest: float = 90.0
	var shortest: float = 0.45
	var ratio: float = pow(shortest / longest, 1.0 / count)
	for i: int in count:
		var length_m: float = longest * pow(ratio, i + rng.randf())
		var k: float = TAU / length_m
		var w: float = sqrt(GRAVITY * k)
		var sigma: float = 0.07 if w <= peak else 0.09
		var sharp: float = pow(3.3, exp(-0.5 * pow((w - peak) / (sigma * peak), 2.0)))
		var density: float = energy * GRAVITY * GRAVITY / pow(w, 5.0) * exp(-1.25 * pow(peak / w, 4.0)) * sharp
		# Width of this sample in frequency: w goes as wavelength^-1/2.
		var band: float = 0.5 * w * absf(log(ratio))
		var amp: float = sqrt(2.0 * density * band) * wave_scale
		# asin of a uniform number gives a cos-like spread; short waves spread wider.
		var spread: float = lerpf(0.55, 1.15, smoothstep(20.0, 1.0, length_m))
		var angle: float = heading + asin(rng.randf_range(-1.0, 1.0)) * spread
		_waves[SWELL.size() + i] = Vector4(cos(angle) * k, sin(angle) * k, amp, w)
		_phases[SWELL.size() + i] = rng.randf() * TAU

	for target: ShaderMaterial in [_mat, _domain.get_surface_material()]:
		if target != null:
			target.set_shader_parameter("ocean_waves", _waves)
			target.set_shader_parameter("ocean_phases", _phases)
			target.set_shader_parameter("ocean_choppiness", choppiness)


## Water height (x) and surface slope along X and Z (y, z) at a world position outside the domain.
## Leaves out the horizontal displacement, so it is slightly rounder than the drawn surface.
func sample(world_xz: Vector2) -> Vector3:
	if _domain == null:
		return Vector3.ZERO
	var t: float = _domain.get_sim_time()
	var result := Vector3(_domain.initial_water_level, 0.0, 0.0)
	for i: int in _waves.size():
		var w: Vector4 = _waves[i]
		var phase: float = world_xz.x * w.x + world_xz.y * w.y - w.w * t + _phases[i]
		result.x += w.z * cos(phase)
		var slope: float = -w.z * sin(phase)
		result.y += slope * w.x
		result.z += slope * w.y
	return result


## Rings growing from the domain's square outline to a circle at the horizon.
## UV2.x holds the vertex spacing, so the shader can leave out waves the mesh cannot carry.
func _build_mesh(size: Vector2) -> ArrayMesh:
	var half: Vector2 = size * 0.5
	var corners: Array[Vector2] = [Vector2(-half.x, -half.y), Vector2(half.x, -half.y), half, Vector2(-half.x, half.y)]
	var outline := PackedVector2Array()
	for side: int in 4:
		for i: int in edge_subdivisions:
			outline.append(corners[side].lerp(corners[(side + 1) % 4], float(i) / edge_subdivisions))
	var per_ring: int = outline.size()

	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var spacing := PackedVector2Array()
	verts.resize((radial_rings + 1) * per_ring)
	normals.resize(verts.size())
	normals.fill(Vector3.UP)
	spacing.resize(verts.size())
	# Geometric growth: rings start as far apart as the outline's points.
	var first: float = maxf(size.x, size.y) / edge_subdivisions
	var growth: float = _solve_growth(first, outer_radius, radial_rings)
	var reach: float = 0.0
	var step: float = first
	for r: int in radial_rings + 1:
		for i: int in per_ring:
			var from: Vector2 = outline[i]
			# Straight out near the domain, turning into a circle further away.
			var far: Vector2 = from.normalized() * (from.length() + reach)
			var idx: int = r * per_ring + i
			verts[idx] = Vector3(far.x, 0.0, far.y)
			spacing[idx] = Vector2(maxf(step, first * far.length() / half.length()), 0.0)
		reach += step
		step *= growth

	var indices := PackedInt32Array()
	indices.resize(radial_rings * per_ring * 6)
	var n: int = 0
	for r: int in radial_rings:
		for i: int in per_ring:
			var a: int = r * per_ring + i
			var b: int = r * per_ring + (i + 1) % per_ring
			for v: int in [a, a + per_ring, b + per_ring, a, b + per_ring, b]:
				indices[n] = v
				n += 1

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV2] = spacing
	arrays[Mesh.ARRAY_INDEX] = indices
	var out := ArrayMesh.new()
	out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	out.custom_aabb = AABB(Vector3(-outer_radius, -10.0, -outer_radius), Vector3(outer_radius * 2.0, 20.0, outer_radius * 2.0))
	return out


## Growth factor for which `count` steps starting at `first` add up to `total`.
static func _solve_growth(first: float, total: float, count: int) -> float:
	var low: float = 1.0001
	var high: float = 2.0
	for i: int in 40:
		var mid: float = (low + high) * 0.5
		if first * (pow(mid, count) - 1.0) / (mid - 1.0) < total:
			low = mid
		else:
			high = mid
	return low
