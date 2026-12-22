class_name GlobalWindField
extends Node3D
## Shared wind for every experiment: macro wind with an altitude profile, rolling gusts,
## WindForceZones and radial shockwaves.
##
## Consumers bind SOFTLY so each experiment still works on its own: they look up the first node
## in the "wind_provider" group and duck-call the provider protocol below. Nothing outside this
## folder needs to reference the GlobalWindField class.
##
## Provider protocol (see docs/weather/overview.md):
##   sample_wind(world_pos: Vector3) -> Vector3      local wind incl. gusts/zones/shockwaves (m/s)
##   get_mean_wind(altitude: float) -> Vector3       steady wind at an altitude, no local detail
##   get_wind_time() -> float                        shared clock gusts/advection are keyed to
##   wind_texture / field_origin_xz / field_extent   near-ground GPU field (RGBA16F, see below)
##   get_active_shockwaves() -> Array[Dictionary]
##
## The GPU field is a camera-centred 256x256 texture of near-ground wind (R,G = XZ m/s,
## B = gust 0..1, A = flutter -1..1) for grass, trees and other dense ground consumers.

signal gpu_ready

const GRID_RES: int = 256
const MAX_ZONES: int = 8
const MAX_SHOCKWAVES: int = 8
const UBO_FLOAT_COUNT: int = 16 + MAX_ZONES * 8 + MAX_SHOCKWAVES * 8 + 4
## The texture holds the wind this far above the ground (m). As in the shader.
const SAMPLE_HEIGHT: float = 0.5

@export_group("Global Wind")
@export var wind_direction: Vector2 = Vector2(0.86, 0.51):
	set(v):
		wind_direction = v.normalized() if v.length_squared() > 0.0001 else Vector2(1.0, 0.0)
@export_range(0.0, 25.0, 0.1) var base_speed: float = 3.2
@export_range(0.0, 25.0, 0.1) var gust_strength: float = 5.8
@export_range(6.0, 80.0, 0.5) var gust_wavelength: float = 24.0
@export_range(0.5, 25.0, 0.25) var gust_speed: float = 7.5
@export_range(0.0, 3.0, 0.05) var turbulence: float = 1.0

@export_group("Altitude Profile")
## Height (m, above ground_height) up to which wind equals the near-surface wind above.
@export_range(1.0, 200.0, 1.0) var surface_layer_height: float = 10.0
## Power-law shear exponent above the surface layer (about 0.10 over water, 0.14 open land,
## 0.25+ over forest/towns): v(z) = v_surface * (z / surface_layer_height)^exponent.
@export_range(0.0, 0.5, 0.01) var shear_exponent: float = 0.14
## Clockwise turning of the wind with height, seen from above (Ekman veer), degrees per 1000 m, capped at 2 km.
@export_range(-60.0, 60.0, 1.0) var veer_degrees_per_km: float = 18.0
## World Y treated as ground for the altitude profile.
@export var ground_height: float = 0.0
## Mean wind never exceeds this at altitude (jet-level winds are out of scope here).
@export_range(5.0, 120.0, 1.0) var max_upper_wind: float = 45.0

@export_group("Field Domain")
@export_range(40.0, 320.0, 4.0) var field_extent: float = 160.0

@export_group("Shelter")
## How much hills and buildings hold back the wind behind them. Needs set_ground().
@export_range(0.0, 1.0, 0.05) var shelter_strength: float = 1.0

var wind_texture: Texture2DRD = null
var field_origin_xz: Vector2 = Vector2(-80.0, -80.0)
var sim_time: float = 0.0
var is_gpu_ready: bool = false

# Where the gust pattern has drifted to, in wavelengths. Added up frame by frame, so that a change of
# speed, direction or wavelength bends the pattern and never makes it jump.
var _pattern_offset: Vector2 = Vector2.ZERO
var _eddy_offset: float = 0.0
var _pattern_dir: Vector2 = Vector2.ZERO
var _pattern_wavelength: float = 0.0

# Active shockwaves: Array of Dictionaries {pos, current_radius, max_radius, ring_width, strength, speed}
var _shockwaves: Array[Dictionary] = []

# Heights of the ground and what stands on it, on the CPU and as a texture. Empty without a map.
var _ground: PackedFloat32Array = PackedFloat32Array()
var _ground_cells: Vector2i = Vector2i.ZERO
var _ground_origin: Vector2 = Vector2.ZERO
var _ground_scale: Vector2 = Vector2.ONE # texels per metre
var _ground_texture: ImageTexture = null
var _ground_dirty: bool = false

# Render-thread Vulkan resources
var _rd: RenderingDevice = null
var _shader_rid: RID = RID()
var _pipeline_rid: RID = RID()
var _tex_rid: RID = RID()
var _ubo_rid: RID = RID()
var _uniform_set_rid: RID = RID()
var _sampler_rid: RID = RID()
var _ubo_bytes: PackedByteArray = PackedByteArray()


static func get_or_create(tree: SceneTree) -> GlobalWindField:
	if tree == null:
		return null
	var existing: Array[Node] = tree.get_nodes_in_group("global_wind_field")
	for n: Node in existing:
		if is_instance_valid(n) and n is GlobalWindField:
			return n as GlobalWindField
	var instance := GlobalWindField.new()
	instance.name = "GlobalWindField"
	var root_parent: Node = tree.current_scene if tree.current_scene != null else tree.root
	root_parent.add_child(instance)
	return instance


func _init() -> void:
	process_priority = -120


func _enter_tree() -> void:
	add_to_group("global_wind_field")
	add_to_group("wind_provider")


func _exit_tree() -> void:
	remove_from_group("global_wind_field")
	remove_from_group("wind_provider")
	if wind_texture != null:
		wind_texture.texture_rd_rid = RID()
	var s_rid: RID = _shader_rid
	var p_rid: RID = _pipeline_rid
	var t_rid: RID = _tex_rid
	var u_rid: RID = _ubo_rid
	var us_rid: RID = _uniform_set_rid
	var sampler_rid: RID = _sampler_rid
	_shader_rid = RID()
	_pipeline_rid = RID()
	_tex_rid = RID()
	_ubo_rid = RID()
	_uniform_set_rid = RID()
	_sampler_rid = RID()
	is_gpu_ready = false
	RenderingServer.call_on_render_thread(_free_gpu_resources.bind([us_rid, sampler_rid, u_rid, t_rid, p_rid, s_rid] as Array[RID]))


func _ready() -> void:
	wind_texture = Texture2DRD.new()
	_ubo_bytes.resize(UBO_FLOAT_COUNT * 4)
	_update_origin_from_camera()
	_advance_pattern(0.0)

	var shader_path: String = (get_script() as Script).resource_path.get_base_dir().path_join("shaders/wind_field_compute.glsl")
	var shader_file: RDShaderFile = load(shader_path) as RDShaderFile
	if shader_file == null:
		push_error("GlobalWindField: failed to load compute shader at " + shader_path)
		return
	var spirv: RDShaderSPIRV = shader_file.get_spirv()
	if spirv == null or not spirv.compile_error_compute.is_empty():
		push_error("GlobalWindField: SPIR-V error: " + (spirv.compile_error_compute if spirv != null else "null"))
		return

	if _ground_texture == null:
		_ground_texture = ImageTexture.create_from_image(Image.create_empty(1, 1, false, Image.FORMAT_RF))
	_ground_dirty = false
	RenderingServer.call_on_render_thread(_init_gpu_resources.bind(spirv, _ground_texture.get_rid()))


func _process(delta: float) -> void:
	var dt: float = clampf(delta, 0.0, 0.05)
	sim_time += dt
	_step_shockwaves(dt)
	_update_origin_from_camera()
	_advance_pattern(dt)
	if not is_gpu_ready:
		return
	if _ground_dirty:
		_ground_dirty = false
		_upload_ground()
	var ubo_copy: PackedByteArray = _pack_ubo_bytes()
	RenderingServer.call_on_render_thread(_dispatch_compute.bind(ubo_copy))


## Tells the wind about the land: heights (m, world Y) over a rectangle in XZ, one float per texel, and
## anything tall that should break the wind already in it. Hills and buildings then shelter what is
## behind them, and zones and shockwaves act on the grass at its real height. A null image removes it.
func set_ground(heights: Image, origin_xz: Vector2, size_xz: Vector2) -> void:
	_ground_dirty = true
	if heights == null or heights.is_empty():
		_ground = PackedFloat32Array()
		_ground_cells = Vector2i.ZERO
		return
	var image := heights.duplicate() as Image
	if image.is_compressed():
		image.decompress()
	image.clear_mipmaps()
	image.convert(Image.FORMAT_RF)
	_ground = image.get_data().to_float32_array()
	_ground_cells = image.get_size()
	_ground_origin = origin_xz
	_ground_scale = Vector2(_ground_cells) / size_xz


## Adds a box, such as a house or a wall, to the heights given with set_ground().
func add_ground_box(box: Transform3D, size: Vector3) -> void:
	if _ground.is_empty():
		return
	var to_box := box.affine_inverse()
	var corners := AABB(size * -0.5, size)
	var bounds := box * corners
	var first := Vector2i(((Vector2(bounds.position.x, bounds.position.z) - _ground_origin) * _ground_scale).floor())
	var last := Vector2i(((Vector2(bounds.end.x, bounds.end.z) - _ground_origin) * _ground_scale).ceil())
	for z: int in range(maxi(first.y, 0), mini(last.y, _ground_cells.y)):
		for x: int in range(maxi(first.x, 0), mini(last.x, _ground_cells.x)):
			var place := _ground_origin + (Vector2(x, z) + Vector2(0.5, 0.5)) / _ground_scale
			var inside := to_box * Vector3(place.x, box.origin.y, place.y)
			if absf(inside.x) <= size.x * 0.5 and absf(inside.z) <= size.z * 0.5:
				var i := z * _ground_cells.x + x
				_ground[i] = maxf(_ground[i], bounds.end.y)
	_ground_dirty = true


## The height the wind knows at a place, or ground_height without a map.
func get_ground_height(xz: Vector2) -> float:
	if _ground.is_empty():
		return ground_height
	var last := _ground_cells - Vector2i.ONE
	var p := ((xz - _ground_origin) * _ground_scale - Vector2(0.5, 0.5)).clamp(Vector2.ZERO, Vector2(last))
	var x := int(p.x)
	var z := int(p.y)
	var next_x := mini(x + 1, last.x)
	var row := z * _ground_cells.x
	var next_row := mini(z + 1, last.y) * _ground_cells.x
	return lerpf(lerpf(_ground[row + x], _ground[row + next_x], p.x - x),
			lerpf(_ground[next_row + x], _ground[next_row + next_x], p.x - x), p.y - z)


## What is left of the wind at a point, 0..1: the steeper something rises upwind, the calmer it is.
## Fitted to solid windbreaks: about a third is left at 5 times their height, 60 % at 10, 85 % at 20.
func get_exposure(world_pos: Vector3) -> float:
	if _ground.is_empty() or shelter_strength <= 0.0:
		return 1.0
	var steepest := 0.0
	var reach := 1.0
	var here := Vector2(world_pos.x, world_pos.z)
	for i: int in 20:
		steepest = maxf(steepest, (get_ground_height(here - wind_direction * reach) - world_pos.y) / reach)
		reach *= 1.25
	var x := steepest * 10.0
	return 1.0 - shelter_strength * 0.8 * x * x / (x * x + 1.1)


## Triggers a propagating radial wind shockwave (shared across grass, hair, water, future trees).
func trigger_shockwave(
		world_pos: Vector3,
		max_radius: float = 14.0,
		strength: float = 28.0,
		wave_speed: float = 22.0,
		ring_width: float = 3.2
) -> void:
	if _shockwaves.size() >= MAX_SHOCKWAVES:
		_shockwaves.pop_front()
	_shockwaves.append({
		"pos": world_pos,
		"current_radius": 0.4,
		"max_radius": maxf(max_radius, 1.0),
		"ring_width": maxf(ring_width, 0.5),
		"strength": strength,
		"speed": maxf(wave_speed, 2.0),
	})


## Returns active shockwave list so paired systems (like VegetationInteractionField) stay in exact sync.
func get_active_shockwaves() -> Array[Dictionary]:
	return _shockwaves


func get_wind_time() -> float:
	return sim_time


## Multiplier and veer angle (radians) for the mean wind at a world altitude.
func get_altitude_profile(altitude: float) -> Vector2:
	var z := maxf(altitude - ground_height, 0.0)
	var k := 1.0
	if z > surface_layer_height:
		k = pow(z / surface_layer_height, shear_exponent)
	var veer := deg_to_rad(veer_degrees_per_km) * minf(z, 2000.0) / 1000.0
	return Vector2(k, veer)


## Steady (gust-free) wind at a world altitude: what clouds, smoke columns and distant weather use.
func get_mean_wind(altitude: float) -> Vector3:
	var prof := get_altitude_profile(altitude)
	var dir := wind_direction.normalized().rotated(prof.y)
	var speed := minf(base_speed * prof.x, max_upper_wind)
	return Vector3(dir.x * speed, 0.0, dir.y * speed)


## Local wind at a point, the same function as wind_field_compute.glsl. Above the surface layer the
## steady part follows the altitude profile. Zones and shockwaves also fade with height here.
func sample_wind(world_pos: Vector3) -> Vector3:
	var profile := get_altitude_profile(world_pos.y)
	var across := Vector2(-wind_direction.y, wind_direction.x)
	var active := smoothstep(0.01, 0.85, base_speed + gust_strength)
	var turb := turbulence * active

	var local := _to_pattern(Vector2(world_pos.x, world_pos.z), wind_direction, gust_wavelength)
	var front := local + _pattern_offset
	var eddy := local + Vector2(_eddy_offset, _pattern_offset.y)

	var warp := _fbm(eddy * Vector2(0.48, 0.62)) * 0.32
	var band := smoothstep(0.0, 1.0, 0.5 + 0.5 * sin((front.x + warp) * TAU))
	var patches := 0.5 + 0.5 * _fbm(eddy * Vector2(0.8, 1.18))
	var gust := clampf(band * 0.58 + patches * 0.5 - 0.1, 0.0, 1.0) * active

	var eddy_a := _noise(eddy * 2.04)
	var eddy_b := _noise(eddy * 3.72 + Vector2(19.3, 0.0))
	var swirl := clampf(eddy_a * 0.68 + eddy_b * 0.32, -1.0, 1.0)
	var meander := _fbm(eddy * 0.91 + Vector2(0.0, 7.1)) * 0.32 * turb

	var speed := maxf(base_speed + gust * gust_strength + swirl * turb * (0.2 + 0.5 * gust), 0.0)
	var wind := (wind_direction + across * meander).normalized() * speed + across * (eddy_a * turb * 0.55)
	wind = (wind * profile.x).limit_length(max_upper_wind).rotated(profile.y)

	wind *= get_exposure(world_pos)

	var result := Vector3(wind.x, 0.0, wind.y)
	for zone: WindForceZone in _get_active_zones():
		result += zone.get_wind_at(world_pos, sim_time)
	for shock: Dictionary in _shockwaves:
		var origin: Vector3 = shock["pos"]
		var radius: float = shock["current_radius"]
		var width: float = shock["ring_width"]
		var strength: float = shock["strength"]
		var x := (world_pos.distance_to(origin) - radius) / width
		result += origin.direction_to(world_pos) * strength * _shock_fade(shock) * exp(-x * x / 0.45)
	return result


func _advance_pattern(dt: float) -> void:
	# Turning and rescaling happen around the middle of the field, where the camera is.
	var centre := field_origin_xz + Vector2.ONE * field_extent * 0.5
	if _pattern_dir != Vector2.ZERO and (_pattern_dir != wind_direction or _pattern_wavelength != gust_wavelength):
		var before := _to_pattern(centre, _pattern_dir, _pattern_wavelength)
		var after := _to_pattern(centre, wind_direction, gust_wavelength)
		_pattern_offset += before - after
		_eddy_offset += before.x - after.x
	_pattern_dir = wind_direction
	_pattern_wavelength = gust_wavelength
	_pattern_offset.x -= gust_speed * dt / gust_wavelength
	_eddy_offset -= (0.55 * gust_speed + 0.4) * dt / gust_wavelength


## A position along and across the wind, in wavelengths.
static func _to_pattern(point: Vector2, dir: Vector2, wavelength: float) -> Vector2:
	return Vector2(point.dot(dir), point.dot(Vector2(-dir.y, dir.x))) / wavelength


## PCG2D (Jarzynski and Olano 2020) in 32-bit arithmetic, as in the shader.
static func _gradient(x: int, y: int) -> Vector2:
	x = ((x & 0xFFFFFFFF) * 1664525 + 1013904223) & 0xFFFFFFFF
	y = ((y & 0xFFFFFFFF) * 1664525 + 1013904223) & 0xFFFFFFFF
	for i: int in 2:
		x = (x + y * 1664525) & 0xFFFFFFFF
		y = (y + x * 1664525) & 0xFFFFFFFF
		x ^= x >> 16
		y ^= y >> 16
	return Vector2(float(x & 0xFFFF), float(y & 0xFFFF)) / 32767.5 - Vector2.ONE


static func _noise(p: Vector2) -> float:
	var x := floori(p.x)
	var y := floori(p.y)
	var f := Vector2(p.x - float(x), p.y - float(y))
	var w := f * f * f * (f * (f * 6.0 - Vector2.ONE * 15.0) + Vector2.ONE * 10.0)
	var a := _gradient(x, y).dot(f)
	var b := _gradient(x + 1, y).dot(f - Vector2(1.0, 0.0))
	var c := _gradient(x, y + 1).dot(f - Vector2(0.0, 1.0))
	var d := _gradient(x + 1, y + 1).dot(f - Vector2.ONE)
	return lerpf(lerpf(a, b, w.x), lerpf(c, d, w.x), w.y)


static func _fbm(p: Vector2) -> float:
	return (0.55 * _noise(p) + 0.264 * _noise(p * 2.04 + Vector2(13.7, 29.3))
			+ 0.127 * _noise(p * 4.16 + Vector2(41.3, 7.9)))


static func _shock_fade(shock: Dictionary) -> float:
	var fade := clampf(1.0 - float(shock["current_radius"]) / float(shock["max_radius"]), 0.0, 1.0)
	return fade * fade


## The zones the shader has room for: the nearest ones if there are too many.
func _get_active_zones() -> Array[WindForceZone]:
	var zones: Array[WindForceZone] = []
	for node: Node in get_tree().get_nodes_in_group("global_wind_zones"):
		if node is WindForceZone and (node as WindForceZone).enabled:
			zones.append(node as WindForceZone)
	if zones.size() > MAX_ZONES:
		var half := field_extent * 0.5
		var centre := Vector3(field_origin_xz.x + half, 0.0, field_origin_xz.y + half)
		zones.sort_custom(func(a: WindForceZone, b: WindForceZone) -> bool:
			return a.global_position.distance_squared_to(centre) < b.global_position.distance_squared_to(centre))
		zones.resize(MAX_ZONES)
	return zones


func _step_shockwaves(dt: float) -> void:
	var i: int = _shockwaves.size() - 1
	while i >= 0:
		var sw: Dictionary = _shockwaves[i]
		var cur_r: float = float(sw["current_radius"]) + float(sw["speed"]) * dt
		sw["current_radius"] = cur_r
		if cur_r > float(sw["max_radius"]) + float(sw["ring_width"]) * 1.5:
			_shockwaves.remove_at(i)
		i -= 1


func _update_origin_from_camera() -> void:
	var cam: Camera3D = get_viewport().get_camera_3d() if get_viewport() != null else null
	var center_xz: Vector2 = Vector2.ZERO
	if cam != null and cam.is_inside_tree():
		center_xz = Vector2(cam.global_position.x, cam.global_position.z)
	var texel_size: float = field_extent / float(GRID_RES)
	var snapped_center := Vector2(
		floorf(center_xz.x / texel_size) * texel_size,
		floorf(center_xz.y / texel_size) * texel_size
	)
	field_origin_xz = snapped_center - Vector2(field_extent * 0.5, field_extent * 0.5)


func _pack_ubo_bytes() -> PackedByteArray:
	var zones := _get_active_zones()
	var floats := PackedFloat32Array([
		field_origin_xz.x, field_origin_xz.y, field_extent, float(GRID_RES),
		wind_direction.x, wind_direction.y, base_speed, gust_strength,
		_pattern_offset.x, _pattern_offset.y, _eddy_offset, gust_wavelength,
		float(zones.size()), float(_shockwaves.size()), turbulence, -1.0 if _ground.is_empty() else shelter_strength,
	])
	floats.resize(UBO_FLOAT_COUNT)
	for i: int in zones.size():
		var packed := zones[i].pack_gpu_floats(sim_time)
		for k: int in 4:
			floats[16 + i * 4 + k] = packed[k]
			floats[16 + (MAX_ZONES + i) * 4 + k] = packed[4 + k]
	var shock_base := 16 + MAX_ZONES * 8
	for i: int in _shockwaves.size():
		var shock: Dictionary = _shockwaves[i]
		var origin: Vector3 = shock["pos"]
		var a := shock_base + i * 4
		var b := shock_base + (MAX_SHOCKWAVES + i) * 4
		floats[a] = origin.x
		floats[a + 1] = origin.y
		floats[a + 2] = origin.z
		floats[a + 3] = float(shock["current_radius"])
		floats[b] = float(shock["ring_width"])
		floats[b + 1] = float(shock["strength"]) * _shock_fade(shock)
		floats[b + 2] = _shock_fade(shock)
	var land := UBO_FLOAT_COUNT - 4
	floats[land] = _ground_origin.x
	floats[land + 1] = _ground_origin.y
	floats[land + 2] = _ground_scale.x
	floats[land + 3] = _ground_scale.y
	return floats.to_byte_array()


func _init_gpu_resources(spirv: RDShaderSPIRV, ground: RID) -> void:
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		return

	_shader_rid = _rd.shader_create_from_spirv(spirv)
	if not _shader_rid.is_valid():
		return
	_pipeline_rid = _rd.compute_pipeline_create(_shader_rid)

	var tf := RDTextureFormat.new()
	tf.width = GRID_RES
	tf.height = GRID_RES
	tf.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
	tf.texture_type = RenderingDevice.TEXTURE_TYPE_2D
	tf.usage_bits = (
		RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
		| RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
		| RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
		| RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT # so that tests can compare it with sample_wind()
	)
	_tex_rid = _rd.texture_create(tf, RDTextureView.new())
	_rd.texture_clear(_tex_rid, Color(0.0, 0.0, 0.0, 0.0), 0, 1, 0, 1)

	var init_bytes := PackedByteArray()
	init_bytes.resize(UBO_FLOAT_COUNT * 4)
	_ubo_rid = _rd.uniform_buffer_create(init_bytes.size(), init_bytes)

	_sampler_rid = _rd.sampler_create(RDSamplerState.new())
	_bind_uniforms(ground)
	call_deferred("_on_gpu_ready", _tex_rid)


## Runs on the render thread.
func _bind_uniforms(ground: RID) -> void:
	if _rd == null or not _shader_rid.is_valid():
		return
	if _uniform_set_rid.is_valid() and _rd.uniform_set_is_valid(_uniform_set_rid):
		_rd.free_rid(_uniform_set_rid)
	var u_img := RDUniform.new()
	u_img.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	u_img.binding = 0
	u_img.add_id(_tex_rid)

	var u_ubo := RDUniform.new()
	u_ubo.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
	u_ubo.binding = 1
	u_ubo.add_id(_ubo_rid)

	var u_ground := RDUniform.new()
	u_ground.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	u_ground.binding = 2
	u_ground.add_id(_sampler_rid)
	u_ground.add_id(RenderingServer.texture_get_rd_texture(ground))

	_uniform_set_rid = _rd.uniform_set_create([u_img, u_ubo, u_ground], _shader_rid, 0)


func _upload_ground() -> void:
	var image := Image.create_empty(1, 1, false, Image.FORMAT_RF)
	if not _ground.is_empty():
		image = Image.create_from_data(_ground_cells.x, _ground_cells.y, false, Image.FORMAT_RF, _ground.to_byte_array())
	var texture := ImageTexture.create_from_image(image)
	RenderingServer.call_on_render_thread(_bind_uniforms.bind(texture.get_rid()))
	_ground_texture = texture # frees the one before, which nothing is bound to any more


func _on_gpu_ready(tex_rid: RID) -> void:
	if not is_inside_tree() or not tex_rid.is_valid():
		return
	if wind_texture != null:
		wind_texture.texture_rd_rid = tex_rid
	is_gpu_ready = true
	gpu_ready.emit()


@warning_ignore("integer_division")
func _dispatch_compute(ubo_bytes: PackedByteArray) -> void:
	if _rd == null or not _pipeline_rid.is_valid() or not _uniform_set_rid.is_valid():
		return
	_rd.buffer_update(_ubo_rid, 0, ubo_bytes.size(), ubo_bytes)
	var cl: int = _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipeline_rid)
	_rd.compute_list_bind_uniform_set(cl, _uniform_set_rid, 0)
	var groups: int = int(ceil(float(GRID_RES) / 8.0))
	_rd.compute_list_dispatch(cl, groups, groups, 1)
	_rd.compute_list_end()


func _free_gpu_resources(rids: Array[RID]) -> void:
	var rd: RenderingDevice = RenderingServer.get_rendering_device()
	if rd == null:
		return
	for rid: RID in rids:
		if rid.is_valid():
			rd.free_rid(rid)
