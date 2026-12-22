class_name VolumetricClouds
extends Node
## Ray-marched volumetric cloud layer on a curved planet shell, reachable by the player.
##
## Drop one in a scene that has a WorldEnvironment and a DirectionalLight3D. It attaches a
## VolumetricCloudsEffect to the environment's compositor and feeds it every frame.
##
## Soft links (this folder never references another module's classes):
##  - "weather_provider" group, get_weather() -> Dictionary: coverage, genus, density, altitudes,
##    erosion, precipitation, haze. Without one, the exported Weather values below are used.
##  - "wind_provider" group, get_mean_wind(altitude) -> Vector3: advects the clouds and shears the
##    tops downwind. Without one, fallback_wind is used.
##  - "lightning_provider" group, get_cloud_flash() -> Vector4: a flash that lights the clouds from
##    inside (xyz world position, w strength). Without one there is none.


@export var style: CloudStyleProfile:
	set(v):
		style = v
		if style == null:
			style = CloudStyleProfile.new()

@export_group("Weather (used when no weather_provider exists)")
@export_range(0.0, 1.0, 0.01) var coverage: float = 0.4
## Dominant low-cloud type: 0 stratus, 0.25 stratocumulus, 0.5 cumulus, 0.75 congestus, 1 cumulonimbus.
@export_range(0.0, 1.0, 0.01) var genus: float = 0.52
@export_range(0.0, 3.0, 0.01) var density: float = 1.0
@export_range(200.0, 6000.0, 10.0) var base_altitude: float = 1300.0
## Ceiling for the tallest clouds; most types stop well below it (see CloudStyleProfile heights).
@export_range(300.0, 14000.0, 10.0) var top_altitude: float = 6500.0
@export_range(0.0, 1.0, 0.01) var erosion: float = 0.55
@export_range(0.0, 1.0, 0.01) var alto_coverage: float = 0.12
@export_range(0.0, 1.0, 0.01) var cirrus_coverage: float = 0.4
@export_range(0.0, 1.0, 0.01) var precipitation: float = 0.0
@export_range(0.0, 4.0, 0.01) var haze: float = 1.0
@export var use_weather_provider: bool = true

@export_group("Wind (used when no wind_provider exists)")
@export var fallback_wind: Vector3 = Vector3(6.0, 0.0, 2.0)
@export var use_wind_provider: bool = true
## Extra multiplier on cloud drift, e.g. to speed up time-lapses.
@export_range(0.0, 200.0, 0.1) var drift_scale: float = 1.0

@export_group("World")
@export var planet_radius: float = 6360000.0
## World Y of sea level / the ground the altitudes are measured from.
@export var ground_height: float = 0.0
@export var sun_path: NodePath
## Ambient sky colours. Auto derives them from the sun elevation each frame.
@export var auto_ambient: bool = true
@export var ambient_top: Color = Color(0.32, 0.5, 0.85)
@export var ambient_bottom: Color = Color(0.32, 0.3, 0.26)
@export var haze_color: Color = Color(0.62, 0.72, 0.85)
@export var auto_haze_color: bool = true

@export_group("Sunset")
## Colour of the sunlight on the clouds. 0 takes colour and energy of the DirectionalLight3D everywhere. 1 works
## them out from the air between each cloud and the sun: low clouds redden first, high ones stay lit after sunset.
@export_range(0.0, 1.0, 0.01) var atmosphere_sunlight: float = 0.0
## Energy the sun light would have at noon. Replaces the light's own energy as far as `atmosphere_sunlight` is on.
@export_range(0.0, 16.0, 0.01) var noon_sun_energy: float = 1.0

@export_group("Debug")
## 0 off, 1 step count, 2 weather map, 3 distance / altitude bands, 4 direct only, 5 ambient only,
## 6 cloud-surface altitude (blue 0 km, green 5 km, red 10 km).
@export_range(0, 6) var debug_view: int = 0

var effect: VolumetricCloudsEffect
var _sun: DirectionalLight3D
var _bulk_x: float = 0.0
var _bulk_z: float = 0.0
var _detail_x: float = 0.0
var _detail_z: float = 0.0
# Upper-layer advection, accumulated like the bulk offsets. The cirrus offset lives in the streak
# frame (along, across) so it can wrap at that frame's own texture periods.
var _alto_x: float = 0.0
var _alto_z: float = 0.0
var _cirrus_along: float = 0.0
var _cirrus_across: float = 0.0
var _cirrus_angle: float = 0.0
var _cirrus_angle_init := false
## Wrap periods (m) that are common multiples of every noise period each upper layer samples.
const ALTO_WRAP := 720000.0
const CIRRUS_ALONG_WRAP := 180000.0
const CIRRUS_ACROSS_WRAP := 8190000.0
var _weather: Dictionary = {}
var _mean_wind := Vector3.ZERO


func _init() -> void:
	process_priority = -90 # after weather (-130) and wind (-120)


func _ready() -> void:
	if style == null:
		style = CloudStyleProfile.new()
	_attach_effect.call_deferred()


func _exit_tree() -> void:
	if effect != null:
		effect.enabled_effect = false


func _attach_effect() -> void:
	var env := _find_world_env(get_tree().root)
	if env == null:
		push_warning("VolumetricClouds: no WorldEnvironment in the scene; clouds disabled.")
		return
	if env.compositor == null:
		env.compositor = Compositor.new()
	for e in env.compositor.compositor_effects:
		if e is VolumetricCloudsEffect:
			effect = e
	if effect == null:
		effect = VolumetricCloudsEffect.new()
		var list: Array[CompositorEffect] = env.compositor.compositor_effects.duplicate()
		list.append(effect)
		env.compositor.compositor_effects = list
	effect.enabled_effect = true


static func _find_world_env(n: Node) -> WorldEnvironment:
	if n is WorldEnvironment:
		return n
	for c in n.get_children():
		var f := _find_world_env(c)
		if f != null:
			return f
	return null


static func _find_light(n: Node) -> DirectionalLight3D:
	if n is DirectionalLight3D and (n as DirectionalLight3D).visible:
		return n
	for c in n.get_children():
		var f := _find_light(c)
		if f != null:
			return f
	return null


## Current blended weather values the clouds are using.
func get_weather_values() -> Dictionary:
	return _weather


## Clears temporal history, e.g. after teleporting the camera.
func reset_history() -> void:
	if effect != null:
		effect.reset_requested = true


func _first_in_group(group: String, method: String) -> Node:
	var nodes := get_tree().get_nodes_in_group(group)
	if nodes.is_empty() or not is_instance_valid(nodes[0]) or not nodes[0].has_method(method):
		return null
	return nodes[0]


func _gather_weather() -> void:
	var w := {
		"cloud_coverage": coverage, "cloud_type": genus, "cloud_density": density,
		"cloud_base_altitude": base_altitude, "cloud_top_altitude": top_altitude,
		"cloud_erosion": erosion, "precipitation": precipitation, "haze": haze,
		"alto_coverage": alto_coverage, "cirrus_coverage": cirrus_coverage,
	}
	if use_weather_provider:
		var wp := _first_in_group("weather_provider", "get_weather")
		if wp != null:
			var d: Dictionary = wp.call("get_weather")
			for k in w:
				if d.has(k):
					w[k] = float(d[k])
	w["cloud_top_altitude"] = maxf(w["cloud_top_altitude"], w["cloud_base_altitude"] + 200.0)
	_weather = w


## cos of a cone half-angle measured from the vertical; > 1 (never reached) when disabled.
static func _cone_cos(deg: float) -> float:
	return cos(deg_to_rad(deg)) if deg > 0.0 else 2.0


func _process(delta: float) -> void:
	if effect == null:
		return
	if _sun == null or not is_instance_valid(_sun):
		_sun = get_node_or_null(sun_path) as DirectionalLight3D if not sun_path.is_empty() else null
		if _sun == null:
			_sun = _find_light(get_tree().root)
	_gather_weather()
	var base: float = _weather["cloud_base_altitude"]
	var top: float = _weather["cloud_top_altitude"]
	var mid := (base + top) * 0.5

	# Wind: advect with the mean wind at mid-layer, lean tops by the shear between base and top.
	var w_mid := fallback_wind
	var w_base := fallback_wind
	var w_top := fallback_wind * 1.3
	var wind := _first_in_group("wind_provider", "get_mean_wind") if use_wind_provider else null
	if wind != null:
		w_mid = wind.call("get_mean_wind", ground_height + mid)
		w_base = wind.call("get_mean_wind", ground_height + base)
		w_top = wind.call("get_mean_wind", ground_height + top)
	var w_alto := w_mid * 1.4
	var w_cirrus := w_top * 1.6
	if wind != null:
		w_alto = wind.call("get_mean_wind", ground_height + style.altocumulus_altitude)
		w_cirrus = wind.call("get_mean_wind", ground_height + style.cirrus_altitude)
	_mean_wind = w_mid
	var dt := delta * drift_scale
	var ext := style.weather_extent
	var s_scale := style.shape_scale
	var d_scale := style.detail_scale
	# Offsets accumulate unwrapped in 64-bit floats and are wrapped per texture at its
	# own tile size, so nothing pops when an offset wraps.
	_bulk_x -= w_mid.x * dt
	_bulk_z -= w_mid.z * dt
	_detail_x -= w_mid.x * dt * style.detail_drift
	_detail_z -= w_mid.z * dt * style.detail_drift
	var weather_off := Vector2(fposmod(_bulk_x, ext), fposmod(_bulk_z, ext))
	var shape_off := Vector2(fposmod(_bulk_x, s_scale), fposmod(_bulk_z, s_scale))
	var detail_off := Vector2(fposmod(_detail_x, d_scale), fposmod(_detail_z, d_scale))
	_alto_x = fposmod(_alto_x - w_alto.x * dt, ALTO_WRAP)
	_alto_z = fposmod(_alto_z - w_alto.z * dt, ALTO_WRAP)
	# Cirrus streaks line up with the upper wind; the angle eases (about 90 s) so a wind change
	# swings the deck slowly instead of snapping it.
	var cw := Vector2(w_cirrus.x, w_cirrus.z)
	if cw.length() > 0.2:
		var target := cw.angle()
		if not _cirrus_angle_init:
			_cirrus_angle = target
			_cirrus_angle_init = true
		else:
			_cirrus_angle += angle_difference(_cirrus_angle, target) * (1.0 - exp(-delta / 90.0))
	var c_dir := Vector2.from_angle(_cirrus_angle)
	_cirrus_along = fposmod(_cirrus_along - cw.dot(c_dir) * dt, CIRRUS_ALONG_WRAP)
	_cirrus_across = fposmod(_cirrus_across - cw.dot(Vector2(-c_dir.y, c_dir.x)) * dt, CIRRUS_ACROSS_WRAP)
	var shear := Vector2(w_top.x - w_base.x, w_top.z - w_base.z) * (-style.shear_lean_seconds / maxf(top - base, 1.0))

	# Sun and ambient.
	var sun_dir := Vector3(0.3, 0.8, 0.2).normalized()
	var sun_col := Color(1, 0.97, 0.92)
	var sun_e := 1.0
	if _sun != null:
		sun_dir = _sun.global_transform.basis.z.normalized()
		sun_col = _sun.light_color
		sun_e = _sun.light_energy
	var amb_t := ambient_top
	var amb_b := ambient_bottom
	var hz := haze_color
	if auto_ambient or auto_haze_color:
		var elev := sun_dir.y
		var day := smoothstep(-0.12, 0.25, elev)
		var dusk := smoothstep(0.35, 0.0, absf(elev)) * smoothstep(-0.2, 0.0, elev)
		var sky := Color(0.03, 0.04, 0.08).lerp(Color(0.30, 0.48, 0.85), day)
		sky = sky.lerp(Color(0.55, 0.42, 0.45), dusk * 0.5)
		var overcast: float = _weather["cloud_coverage"]
		sky = sky.lerp(Color(0.55, 0.58, 0.62) * maxf(day, 0.08), overcast * 0.6)
		if auto_ambient:
			amb_t = sky * 1.1
			amb_b = Color(0.30, 0.28, 0.24) * (maxf(elev, 0.0) * sun_e * 0.6 + 0.05)
		if auto_haze_color:
			hz = sky.lerp(Color(0.85, 0.82, 0.78) * day, 0.45).lerp(Color(1.0, 0.6, 0.4) * day, dusk * 0.35)

	var flash := Vector4.ZERO
	var storm := _first_in_group("lightning_provider", "get_cloud_flash")
	if storm != null:
		flash = storm.call("get_cloud_flash")

	var s := style
	var f := PackedFloat32Array()
	f.append_array([0.0, 0.0, 0.0, planet_radius])
	f.append_array([base, top, ground_height, s.max_distance])
	f.append_array([sun_dir.x, sun_dir.y, sun_dir.z, sun_e * s.sun_intensity])
	f.append_array([sun_col.r, sun_col.g, sun_col.b, Time.get_ticks_msec() * 0.001])
	f.append_array([amb_t.r, amb_t.g, amb_t.b, s.ambient_strength])
	f.append_array([amb_b.r, amb_b.g, amb_b.b, flash.x])
	f.append_array([_weather["cloud_coverage"], _weather["cloud_type"], _weather["cloud_density"], _weather["cloud_erosion"]])
	f.append_array([_weather["precipitation"], ext, s.shape_scale, s.detail_scale])
	f.append_array([weather_off.x, weather_off.y, detail_off.x, detail_off.y])
	f.append_array([shear.x, shear.y, s.curl_strength, flash.y])
	f.append_array([s.extinction, s.albedo, s.phase_forward_g, s.phase_back_g])
	f.append_array([s.phase_back_blend, s.powder, s.octave_extinction, s.octave_contribution])
	f.append_array([s.octave_eccentricity, float(s.scattering_octaves), s.silver_lining, s.edge_darkening])
	f.append_array([hz.r, hz.g, hz.b, s.haze_density * float(_weather["haze"])])
	f.append_array([s.stylize, s.light_bands, s.band_softness, s.edge_hardness])
	f.append_array([s.shadow_tint.r, s.shadow_tint.g, s.shadow_tint.b, s.stylized_ambient])
	f.append_array([s.lit_tint.r, s.lit_tint.g, s.lit_tint.b, flash.z])
	f.append_array([s.rim_color.r, s.rim_color.g, s.rim_color.b, s.rim_strength])
	f.append_array([s.outline_color.r, s.outline_color.g, s.outline_color.b, s.outline_strength])

	# Shadow map centred on the camera, snapped to texels so it does not swim.
	var cam := get_viewport().get_camera_3d()
	var cpos := cam.global_position if cam != null else Vector3.ZERO
	var sm_extent := 40000.0
	var texel := sm_extent / float(VolumetricCloudsEffect.SHADOW_SIZE)
	var sm_origin := Vector2(floorf(cpos.x / texel) * texel - sm_extent * 0.5, floorf(cpos.z / texel) * texel - sm_extent * 0.5)
	# Shift the map toward the sun so geometry near the camera samples its middle.
	if sun_dir.y > 0.05:
		var shift := Vector2(sun_dir.x, sun_dir.z) * ((base - (cpos.y - ground_height)) / sun_dir.y)
		sm_origin += Vector2(floorf(shift.x / texel) * texel, floorf(shift.y / texel) * texel)

	effect.frame_floats = f
	effect.extra_floats = PackedFloat32Array([sm_origin.x, sm_origin.y, sm_extent, s.ground_shadow_strength,
		s.min_step, s.max_step, s.step_growth, s.upper_layer_brightness, shape_off.x, shape_off.y, c_dir.x, c_dir.y,
		s.stratus_height, s.stratocumulus_height, s.cumulus_height, s.congestus_height,
		s.back_scatter_floor, s.crease_darkening, s.surface_sharpness, s.anvil_spread,
		s.altocumulus_altitude + ground_height, _weather["alto_coverage"], s.cirrus_altitude + ground_height, _weather["cirrus_coverage"],
		_alto_x, _alto_z, _cirrus_along, _cirrus_across,
		_cone_cos(s.reduced_rate_cone_up_deg), _cone_cos(s.reduced_rate_cone_down_deg), s.light_lod_distance, flash.w,
		atmosphere_sunlight, float(_weather["haze"]), noon_sun_energy * s.sun_intensity, 0.0])
	effect.max_view_steps = s.max_view_steps
	effect.full_res_trace = s.full_resolution
	effect.light_steps = s.light_steps
	effect.temporal_blend = s.temporal_blend
	effect.debug_mode = debug_view
	effect.weather_extent = s.weather_extent
	effect.weather_push = PackedFloat32Array([_weather["cloud_coverage"], _weather["cloud_type"], 0.0,
		_weather["precipitation"], float(s.weather_cell_count), s.type_variety])
