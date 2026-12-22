class_name WeatherFX
extends Node3D
## Rain, snow, hail, wet ground, puddles and lying snow around the active camera.
##
## Add one node to a scene. It reads the weather from the first node in the group "weather_provider"
## (get_weather() -> Dictionary) and the wind from "wind_provider" (sample_wind(position) -> Vector3).
## Without them it uses the values below. Surfaces react if their material includes
## weather_surface.gdshaderinc; convert_materials() and add_overlay() do that for existing scenes.

signal quality_changed

const GROUP: StringName = &"weather_fx"
## Put trees, characters and anything thin or moving on this render layer (19). They still stop the
## rain, but the lying snow and the ground's memory look through them.
const NO_BLANKET_LAYER: int = 1 << 18
## The most that a full wind adds to the depth of a drift, see drifting() in ground_memory.glsl.
const DRIFT_GAIN: float = 2.25
const GLOBALS: Dictionary[StringName, int] = {
	&"wx_cover_tex": RenderingServer.GLOBAL_VAR_TYPE_SAMPLER2D,
	&"wx_snow_tex": RenderingServer.GLOBAL_VAR_TYPE_SAMPLER2D,
	&"wx_look_tex": RenderingServer.GLOBAL_VAR_TYPE_SAMPLER2D,
	&"wx_rain_tex": RenderingServer.GLOBAL_VAR_TYPE_SAMPLER2D,
	&"wx_ripple_tex": RenderingServer.GLOBAL_VAR_TYPE_SAMPLER2D,
	&"wx_rain_matrix": RenderingServer.GLOBAL_VAR_TYPE_MAT4,
	&"wx_rect": RenderingServer.GLOBAL_VAR_TYPE_VEC4,
	&"wx_ground": RenderingServer.GLOBAL_VAR_TYPE_VEC4,
	&"wx_rates": RenderingServer.GLOBAL_VAR_TYPE_VEC4,
	&"wx_fall": RenderingServer.GLOBAL_VAR_TYPE_VEC4,
	&"wx_wind": RenderingServer.GLOBAL_VAR_TYPE_VEC4,
	&"wx_sky": RenderingServer.GLOBAL_VAR_TYPE_VEC4,
	&"wx_settled": RenderingServer.GLOBAL_VAR_TYPE_VEC4,
}
static var _globals_registered: bool = false

@export var quality: WeatherQuality:
	set(value):
		quality = value
		if is_node_ready():
			_build()

@export_group("Weather (used when no weather_provider exists)")
@export var use_weather_provider: bool = true
@export_range(0.0, 1.0, 0.01) var precipitation: float = 0.0
## Below about 0 degrees it snows, above 2 it rains, in between both fall.
@export_range(-30.0, 45.0, 0.5) var temperature: float = 12.0
@export_range(0.0, 1.0, 0.01) var hail: float = 0.0
@export var wind: Vector3 = Vector3(2.0, 0.0, 1.0)
@export var use_wind_provider: bool = true

@export_group("Ground")
## Speeds up everything that builds up, dries or melts.
@export_range(0.0, 60.0, 0.1) var time_scale: float = 1.0
@export_range(1.0, 300.0, 1.0) var seconds_to_soak: float = 14.0
@export_range(5.0, 900.0, 1.0) var seconds_to_dry: float = 100.0
@export_range(5.0, 600.0, 1.0) var seconds_to_fill_puddles: float = 55.0
@export_range(10.0, 1800.0, 1.0) var seconds_to_drain_puddles: float = 240.0
## How much of level ground the puddles take when they are full.
@export_range(0.0, 1.0, 0.01) var puddle_amount: float = 0.55
@export_range(0.5, 12.0, 0.1) var puddle_scale: float = 3.4
## Centimetres of new snow in a minute of heavy snowfall. Real blizzards bring about 0.1.
@export_range(0.0, 60.0, 0.5) var snow_cm_per_minute: float = 7.0
@export_range(0.0, 1.5, 0.01) var deepest_snow: float = 0.38
## How long prints last. At 1 a print is gone once as much new snow has fallen as it is deep.
@export_range(0.25, 10.0, 0.05) var prints_last: float = 1.5
## Loose snow that the wind lifts off the ground and off roofs. 0 turns it off.
@export_range(0.0, 2.0, 0.05) var blowing_snow: float = 1.0
## Centimetres that melt in a minute for each degree above freezing.
@export_range(0.0, 10.0, 0.05) var melt_cm_per_minute: float = 0.35

@export_group("Light")
## Light that falling water and snow receive from the sky. WeatherLighting sets it when present.
@export var sky_light: Color = Color(0.42, 0.47, 0.54)

## Open-ground values: wetness 0..1, water 0..1, snow (m), ice 0..1.
var wetness: float = 0.0
var water: float = 0.0
var snow_depth: float = 0.0
var ice: float = 0.0
## The deepest that a drift anywhere on the map can still be (m). Drifts outlast the snow in the open.
var drift_depth: float = 0.0
## Current intensities, 0..1.
var rain_rate: float = 0.0
var snow_rate: float = 0.0
var hail_rate: float = 0.0
var roof_water: float = 0.0
var icicle_growth: float = 0.0
## Added to all light on the weather while lightning flashes. LightningStorm sets it.
var flash: float = 0.0
var clock: float = 0.0
## Velocity of falling water or snow (m/s).
var fall: Vector3 = Vector3(0.0, -8.0, 0.0)
var local_wind: Vector3 = Vector3.ZERO
## The same two without gusts. They decide what is sheltered, so that dry and snowy edges stay put.
var settled_fall: Vector3 = Vector3(0.0, -8.0, 0.0)
var settled_wind: Vector3 = Vector3.ZERO
## How much of the lying snow is still powder that wind can carry, 0..1.
var loose_snow: float = 0.0

## How much of the sky around the camera is covered, 0..1.
var shelter: float = 0.0
## Heights and puddles around the camera, a few frames old.
var probe: SkyProbe

var falling: Precipitation
var blanket: SnowBlanket
## The maps on screen. Null until the first ones are filled.
var maps: WeatherMaps

var _next_maps: WeatherMaps # differs from `maps` while a new quality is being filled
var _textures: Dictionary[StringName, Texture2DRD] = {}
var _edges: Texture2DRD = Texture2DRD.new()
var _forget: bool = true
var _last_eye: Vector3 = Vector3.INF
var _eye_velocity: Vector3 = Vector3.ZERO
var _stamps: Array[PackedFloat32Array] = []
var _overlays: Dictionary[float, ShaderMaterial] = {}
var _since_probe: float = 0.0
var _shelter_now: float = 0.0
var _started: bool = false
var _settle_time: float = 1.0
var _ripple_angle: float = 0.0


static func find(tree: SceneTree) -> WeatherFX:
	return tree.get_first_node_in_group(GROUP) as WeatherFX if tree != null else null


static func get_or_create(tree: SceneTree) -> WeatherFX:
	var existing := find(tree)
	if existing != null or tree == null:
		return existing
	var made := WeatherFX.new()
	made.name = "WeatherFX"
	(tree.current_scene if tree.current_scene != null else tree.root as Node).add_child(made)
	return made


## What the scene's weather says now, or an empty dictionary when there is none.
static func read_provider(tree: SceneTree) -> Dictionary:
	var provider := tree.get_first_node_in_group(&"weather_provider")
	return provider.call(&"get_weather") if provider != null and provider.has_method(&"get_weather") else {}


## Makes the shader globals exist. Runs by itself when the class is first used in a scene; call it
## earlier if a material with weather_surface.gdshaderinc is drawn before a WeatherFX node exists.
static func register_globals() -> void:
	if _globals_registered:
		return
	_globals_registered = true
	for id: StringName in GLOBALS:
		if ProjectSettings.has_setting("shader_globals/" + id):
			continue
		var start: Variant = null
		if GLOBALS[id] == RenderingServer.GLOBAL_VAR_TYPE_VEC4:
			start = Vector4.ZERO
		elif GLOBALS[id] == RenderingServer.GLOBAL_VAR_TYPE_MAT4:
			start = Projection.IDENTITY
		RenderingServer.global_shader_parameter_add(id, GLOBALS[id], start)


func _init() -> void:
	process_priority = -85 # after weather (-130), wind (-120) and clouds (-90)
	register_globals()
	for id: StringName in GLOBALS:
		if GLOBALS[id] == RenderingServer.GLOBAL_VAR_TYPE_SAMPLER2D:
			_textures[id] = Texture2DRD.new()


func _enter_tree() -> void:
	add_to_group(GROUP)


func _exit_tree() -> void:
	remove_from_group(GROUP)
	_hide_maps()


func _ready() -> void:
	probe = SkyProbe.new()
	probe.answered.connect(func() -> void: _shelter_now = probe.shelter(_last_eye))
	if quality == null:
		quality = WeatherQuality.from_tier(WeatherQuality.Tier.HIGH)
	else:
		_build()


func _build() -> void:
	for old: Node in [falling, blanket, _next_maps]:
		# The ground lives in the maps. The ones on screen stay until the new ones have copied it.
		if is_instance_valid(old) and old != maps:
			old.free()
	_next_maps = WeatherMaps.new(quality)
	add_child(_next_maps)
	falling = Precipitation.new()
	add_child(falling)
	falling.build(quality, _edges)
	blanket = SnowBlanket.new()
	add_child(blanket)
	blanket.build(quality)
	quality_changed.emit()


## Shows the new maps. Called right after their first update was queued, so they are filled when drawn.
func _show_maps() -> void:
	var previous := maps
	maps = _next_maps
	var memory := maps.memory
	_textures[&"wx_cover_tex"].texture_rd_rid = memory.cover_rid
	_textures[&"wx_snow_tex"].texture_rd_rid = memory.snow_rid
	_textures[&"wx_look_tex"].texture_rd_rid = memory.look_rid
	_textures[&"wx_ripple_tex"].texture_rd_rid = memory.ripple_rid
	_textures[&"wx_rain_tex"].texture_rd_rid = maps.rain.effect.texture_rid
	_edges.texture_rd_rid = memory.edges_rid
	for id: StringName in _textures:
		RenderingServer.global_shader_parameter_set(id, _textures[id])
	if previous != null:
		previous.queue_free()


func _hide_maps() -> void:
	for id: StringName in _textures:
		RenderingServer.global_shader_parameter_set(id, null)
		_textures[id].texture_rd_rid = RID()
	_edges.texture_rd_rid = RID()
	maps = null


func _process(delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var eye := camera.global_position
	var dt := minf(delta, 0.1)
	clock = fposmod(clock + dt, 3600.0)
	_follow_eye(eye, dt)
	_read_weather(eye, dt)
	_age_ground(dt)

	var before := maps if maps != _next_maps else null
	if _next_maps.advance(self, eye, dt, before, _forget, _settle_time > 0.0):
		_forget = false
		if maps != _next_maps:
			_show_maps()
	_since_probe += dt
	if maps != null and _since_probe > 0.12:
		_since_probe = 0.0
		probe.request(eye, maps.memory, maps.quality.map_extent)
	shelter = lerpf(shelter, _shelter_now, 1.0 - exp(-dt * 4.0))

	falling.update(self, dt, eye, _eye_velocity)
	blanket.update(eye, drift_depth)
	_publish()


func _follow_eye(eye: Vector3, dt: float) -> void:
	var velocity := Vector3.ZERO
	if _last_eye != Vector3.INF and dt > 0.0 and eye.distance_to(_last_eye) < 5.0:
		velocity = ((eye - _last_eye) / dt).limit_length(30.0)
	_eye_velocity = _eye_velocity.lerp(velocity, 1.0 - exp(-dt * 18.0))
	_last_eye = eye


func _read_weather(eye: Vector3, dt: float) -> void:
	var state := read_provider(get_tree()) if use_weather_provider else {}
	if not state.is_empty():
		precipitation = float(state.get("precipitation", 0.0))
		temperature = float(state.get("temperature", 12.0))
		hail = float(state.get("hail", 0.0))
	var air := get_tree().get_first_node_in_group(&"wind_provider") if use_wind_provider else null
	if air != null and air.has_method(&"sample_wind"):
		wind = air.call(&"sample_wind", eye)
	local_wind = local_wind.lerp(wind, 1.0 - exp(-dt / 1.2))
	_aim_precipitation(dt)


## From the weather to what falls, how fast and in which direction.
func _aim_precipitation(dt: float) -> void:
	var frozen := smoothstep(2.0, -0.5, temperature)
	rain_rate = precipitation * (1.0 - frozen)
	snow_rate = precipitation * frozen
	hail_rate = hail
	var down := lerpf(lerpf(5.5, 9.0, precipitation), 1.7, frozen)
	var side := Vector3(local_wind.x, 0.0, local_wind.z) * lerpf(0.75, 0.6, frozen)
	# Steeper than this and the camera would need a far larger map to know what is dry.
	side = side.limit_length(down * lerpf(1.0, 1.5, frozen))
	var target := side + Vector3.DOWN * down
	if not _started:
		_started = true
		fall = target
	fall = fall.lerp(target, 1.0 - exp(-dt / 1.5))
	_settle_time = maxf(_settle_time - dt, 0.0)
	var slowly := 1.0 - exp(-dt / (0.25 if _settle_time > 0.0 else lerpf(6.0, 40.0, frozen)))
	settled_fall = settled_fall.lerp(target, slowly)
	settled_wind = settled_wind.lerp(local_wind, slowly)
	if snow_depth < 0.005 and settled_wind.length() > 0.1:
		_ripple_angle = atan2(settled_wind.z, settled_wind.x)


## New snow on open ground (m/s).
func snow_speed() -> float:
	return snow_rate * snow_cm_per_minute * 0.01 / 60.0


## Snow that melts away (m/s).
func melt_speed() -> float:
	return maxf(temperature, 0.0) * melt_cm_per_minute * 0.01 / 60.0


## How strongly the wind heaps snow up, 0..1.
func drift_strength() -> float:
	return clampf(Vector2(settled_wind.x, settled_wind.z).length() / 9.0, 0.15, 1.0)


func _drift_factor() -> float:
	return 1.0 + DRIFT_GAIN * drift_strength()


## The same rules as ground_memory.glsl, for ground under an open sky.
func _age_ground(dt: float) -> void:
	var t := dt * time_scale
	var thaw := melt_speed() * t * (1.0 + 2.0 * rain_rate)
	var melt := minf(thaw, snow_depth)
	drift_depth = maxf(drift_depth - thaw, 0.0)
	if snow_rate > 0.0:
		drift_depth = maxf(drift_depth, minf(drift_depth + snow_speed() * t * _drift_factor(), deepest_snow * 1.6))
	snow_depth = clampf(snow_depth - melt + snow_speed() * t, 0.0, deepest_snow)
	# New snow is powder. It packs with time, and at once when it thaws.
	loose_snow = clampf(loose_snow + t * (snow_rate / 15.0 - 1.0 / 500.0 - 0.05 * maxf(temperature, 0.0)), 0.0, 1.0)
	loose_snow = minf(loose_snow, snow_depth * 60.0)
	wetness += rain_rate * t / seconds_to_soak + melt * 25.0
	if rain_rate <= 0.02:
		wetness -= t / seconds_to_dry * (1.0 - 0.6 * water)
	wetness = clampf(wetness, 0.0, 1.0)
	water += rain_rate * t / seconds_to_fill_puddles + melt * 4.0
	if rain_rate <= 0.05:
		water -= t / seconds_to_drain_puddles
	water = clampf(water, 0.0, 1.0)
	ice = clampf(ice + t * (0.02 if temperature < -0.5 else -0.05 * maxf(temperature, 0.0)), 0.0, 1.0)
	var pouring := maxf(rain_rate, clampf(melt / maxf(t, 1e-4) * 2500.0, 0.0, 0.6))
	roof_water = move_toward(roof_water, pouring, dt * (0.4 if pouring > roof_water else 0.035))
	var freezing := temperature < 0.0 and snow_depth > 0.02
	icicle_growth = clampf(icicle_growth + t * (0.012 if freezing else -0.01 * maxf(temperature, 0.0)), 0.0, 1.0)


## What presses into the snow since the last call, as WeatherMaps hands it to the GPU.
func take_stamps() -> Array[PackedFloat32Array]:
	if drift_depth > 0.001:
		for node: Node in get_tree().get_nodes_in_group(WeatherInteractor.GROUP):
			var foot := node as WeatherInteractor
			if foot != null and foot.enabled and foot.global_position.distance_to(_last_eye) < quality.map_extent * 0.5:
				var segment := foot.take_segment()
				press_snow(segment[0], segment[1], foot.radius, foot.pressure)
	var stamps := _stamps
	_stamps = []
	return stamps


## Presses a print or a track into the snow, for things without a WeatherInteractor.
func press_snow(from: Vector3, to: Vector3, radius: float, pressure: float = 1.0) -> void:
	if _stamps.size() < GroundMemory.MAX_STAMPS:
		_stamps.append(PackedFloat32Array([from.x, from.y, from.z, radius, to.x, to.y, to.z, pressure]))


## Jump to a state of the ground, for example when a level starts in deep winter.
func set_ground(p_wetness: float, p_water: float, p_snow: float, p_ice: float = 0.0, icicles: float = 0.0) -> void:
	wetness = p_wetness
	water = p_water
	snow_depth = p_snow
	drift_depth = p_snow * _drift_factor()
	ice = p_ice
	icicle_growth = icicles
	loose_snow = 1.0 if p_snow > 0.0 else 0.0
	_settle_time = 1.0
	_forget = true


func _publish() -> void:
	var direction := fall.normalized()
	var settled := settled_fall.normalized()
	var light := sky_light * (1.0 + flash * 5.0)
	var values: Dictionary[StringName, Variant] = {
		&"wx_ground": Vector4(wetness, water, snow_depth, ice),
		&"wx_rates": Vector4(rain_rate, snow_rate, hail_rate, clock),
		&"wx_fall": Vector4(direction.x, direction.y, direction.z, fall.length()),
		&"wx_settled": Vector4(settled.x, settled.y, settled.z, _ripple_angle),
		&"wx_wind": Vector4(local_wind.x, local_wind.y, local_wind.z, puddle_amount),
		&"wx_sky": Vector4(light.r, light.g, light.b, puddle_scale),
	}
	if maps != null:
		var corner := Vector2(maps.first) * maps.texel_size()
		var extent := maps.quality.map_extent
		values[&"wx_rect"] = Vector4(corner.x, corner.y, extent, 1.0 / extent)
		values[&"wx_rain_matrix"] = maps.rain.world_to_map
	for id: StringName in values:
		RenderingServer.global_shader_parameter_set(id, values[id])


## Replaces every StandardMaterial3D below `root` by weather_surface.gdshader with the same look.
## Cut-out materials get weather_foliage.gdshader. Blended and unshaded materials are left alone.
func convert_materials(root: Node) -> void:
	var made: Dictionary[Material, ShaderMaterial] = {}
	for part: MeshInstance3D in _meshes_below(root):
		if part.mesh == null:
			continue
		if part.material_override is StandardMaterial3D:
			part.material_override = _converted(part.material_override, made)
			continue
		for i: int in part.mesh.get_surface_count():
			var material := part.get_active_material(i)
			if material is StandardMaterial3D:
				part.set_surface_override_material(i, _converted(material, made))


## Lays wetness and snow over materials that must stay as they are, such as your own shaders.
## It draws these meshes a second time. Porosity 0 is glass or paint, 1 is cloth or soil.
func add_overlay(root: Node, porosity: float = 0.7) -> void:
	if not _overlays.has(porosity):
		var material := ShaderMaterial.new()
		material.shader = load_shader("weather_overlay")
		material.set_shader_parameter("porosity", porosity)
		_overlays[porosity] = material
	for part: MeshInstance3D in _meshes_below(root):
		part.material_overlay = _overlays[porosity]


## Loads shaders/<shader>.gdshader next to this script, wherever the folder lies in the project.
static func load_shader(shader: String) -> Shader:
	return load((WeatherFX as Script).resource_path.get_base_dir().path_join("shaders/%s.gdshader" % shader))


static func _meshes_below(root: Node) -> Array[MeshInstance3D]:
	var found: Array[MeshInstance3D] = []
	found.assign(root.find_children("*", "MeshInstance3D", true, false))
	if root is MeshInstance3D:
		found.append(root)
	return found


static func _converted(source: Material, made: Dictionary[Material, ShaderMaterial]) -> Material:
	if made.has(source):
		return made[source]
	var from := source as StandardMaterial3D
	var cut_out := from.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	if (from.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED and not cut_out) or from.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED:
		return source
	var to := ShaderMaterial.new()
	to.shader = load_shader("weather_foliage" if cut_out else "weather_surface")
	if cut_out:
		to.set_shader_parameter("cutoff", from.alpha_scissor_threshold)
	to.set_shader_parameter("albedo", from.albedo_color)
	to.set_shader_parameter("albedo_tex", from.albedo_texture)
	to.set_shader_parameter("roughness", from.roughness)
	to.set_shader_parameter("metallic", from.metallic)
	to.set_shader_parameter("specular", from.metallic_specular)
	to.set_shader_parameter("uv_scale", from.uv1_scale)
	to.set_shader_parameter("uv_offset", from.uv1_offset)
	if from.normal_enabled:
		to.set_shader_parameter("normal_tex", from.normal_texture)
		to.set_shader_parameter("normal_strength", from.normal_scale)
	# Separate roughness, metallic and occlusion maps are dropped unless they are one packed texture.
	if from.roughness_texture != null and from.roughness_texture_channel == BaseMaterial3D.TEXTURE_CHANNEL_GREEN:
		to.set_shader_parameter("orm_tex", from.roughness_texture)
	if from.emission_enabled:
		to.set_shader_parameter("emission", from.emission)
		to.set_shader_parameter("emission_energy", from.emission_energy_multiplier)
	made[source] = to
	return to
