class_name Precipitation
extends Node3D
## Everything in the air: drops, tufts and curtains of rain, flakes, hail, blowing snow, splashes and roof
## drips. Each layer is one MultiMesh whose instances place themselves in the vertex shader, so the CPU
## only sets how many are drawn. WeatherFX creates and updates this node.

const FX_LAYER: int = 1 << 19
## Instances fall at four speeds, so that they do not move as one. As in falling_water.gdshader.
const FALL_CLASSES: Array[float] = [0.82, 0.94, 1.06, 1.18]
const DRIFT_CLASSES: Array[float] = [0.40, 0.52, 0.64, 0.76]
## Roof edges are drawn in a square of this many blocks around the camera.
const EDGE_WINDOW: int = 64


class Layer extends MultiMeshInstance3D:
	var full: int
	var box: Vector3
	var paint: ShaderMaterial

	func _init(shader: Shader, count: int, p_box: Vector3, settings: Dictionary[String, Variant], shape: PrimitiveMesh) -> void:
		full = count
		box = p_box
		paint = ShaderMaterial.new()
		paint.shader = shader
		paint.set_shader_parameter("box", box)
		for key: String in settings:
			paint.set_shader_parameter(key, settings[key])
		shape.material = paint
		multimesh = MultiMesh.new()
		multimesh.transform_format = MultiMesh.TRANSFORM_3D
		multimesh.mesh = shape
		multimesh.instance_count = count
		multimesh.visible_instance_count = 0
		multimesh.custom_aabb = AABB(Vector3.ONE * -90.0, Vector3.ONE * 180.0)
		layers = FX_LAYER
		cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		visible = false

	func show_part(amount: float) -> void:
		var count := int(full * clampf(amount, 0.0, 1.0))
		visible = count > 0
		if multimesh.visible_instance_count != count:
			multimesh.visible_instance_count = count


var _layers: Dictionary[StringName, Layer] = {}
# How far rain or snow has fallen and loose snow has drifted (m). 64 bits, and only wrapped when used.
var _fallen: PackedFloat64Array = [0.0, 0.0, 0.0]
var _drifted: PackedFloat64Array = [0.0, 0.0, 0.0]
var _steady_wind: Vector2 = Vector2.INF
var _edge_window: int = EDGE_WINDOW


func build(quality: WeatherQuality, edges: Texture2D) -> void:
	_add(&"drops", "falling_water", quality.drops, Vector3(13.0, 9.0, 13.0), {"kind": 0, "opacity": 0.75, "width": 0.0026})
	_add(&"tufts", "falling_water", quality.tufts, Vector3(38.0, 18.0, 38.0), {"kind": 1, "opacity": 0.32, "card": Vector2(1.3, 1.7)})
	_add(&"curtains", "falling_water", quality.curtains, Vector3(120.0, 34.0, 120.0), {"kind": 2, "opacity": 0.2, "card": Vector2(9.0, 13.0)})
	_add(&"hail", "falling_water", quality.hailstones, Vector3(18.0, 12.0, 18.0), {"kind": 3, "opacity": 1.0, "width": 0.011})
	_add(&"flakes", "falling_snow", quality.flakes, Vector3(18.0, 10.0, 18.0), {})
	_add(&"flake_cards", "falling_snow", quality.flake_cards, Vector3(70.0, 26.0, 70.0), {"cards": true, "opacity": 0.75})
	_add(&"grains", "blowing_snow", quality.grains, Vector3(22.0, 1.0, 22.0), {"kind": 0, "opacity": 0.95})
	_add(&"ribbons", "blowing_snow", quality.ribbons, Vector3(44.0, 1.0, 44.0), {"kind": 1, "opacity": 0.30}, _strip(12))
	_add(&"veils", "blowing_snow", quality.veils, Vector3(64.0, 16.0, 64.0), {"kind": 2, "opacity": 0.22}, _strip(8))
	_add(&"splashes", "splashes", quality.splashes, Vector3.ONE, {})
	@warning_ignore("integer_division")
	_add(&"hail_bounces", "splashes", quality.splashes / 4, Vector3.ONE, {"hail": true, "opacity": 1.0, "radius": 11.0})
	@warning_ignore("integer_division")
	_edge_window = mini(EDGE_WINDOW, quality.map_size / GroundMemory.BLOCK_TEXELS)
	var blocks := _edge_window * _edge_window
	_add(&"drips", "drips", blocks * quality.drips_per_block, Vector3.ONE,
			{"edges_tex": edges, "window": _edge_window, "per_block": quality.drips_per_block})
	_add(&"icicles", "icicles", blocks * quality.icicles_per_block, Vector3.ONE,
			{"edges_tex": edges, "window": _edge_window, "per_block": quality.icicles_per_block}, _cone())


func _add(id: StringName, shader: String, count: int, box: Vector3, settings: Dictionary[String, Variant], shape: PrimitiveMesh = QuadMesh.new()) -> void:
	var layer := Layer.new(WeatherFX.load_shader(shader), count, box, settings, shape)
	layer.name = String(id).to_pascal_case()
	add_child(layer)
	_layers[id] = layer


## A quad that can bend along its length.
static func _strip(parts: int) -> QuadMesh:
	var mesh := QuadMesh.new()
	mesh.subdivide_width = parts - 1
	return mesh


static func _cone() -> CylinderMesh:
	var mesh := CylinderMesh.new()
	mesh.top_radius = 1.0
	mesh.bottom_radius = 0.04
	mesh.height = 1.0
	mesh.radial_segments = 5
	mesh.rings = 2
	mesh.cap_top = false
	mesh.cap_bottom = false
	return mesh


func material_of(id: StringName) -> ShaderMaterial:
	return _layers[id].paint


func update(fx: WeatherFX, delta: float, eye: Vector3, eye_velocity: Vector3) -> void:
	global_position = eye
	var wind := Vector2(fx.local_wind.x, fx.local_wind.z)
	for axis: int in 3:
		_fallen[axis] += fx.fall[axis] * delta
	_drifted[0] += wind.x * delta
	_drifted[2] += wind.y * delta
	if not _steady_wind.is_finite():
		_steady_wind = wind
	_steady_wind = _steady_wind.lerp(wind, 1.0 - exp(-delta / 4.0))
	_choose_amounts(fx, wind.length())

	for id: StringName in [&"drops", &"tufts", &"curtains", &"hail", &"flakes", &"flake_cards"]:
		var layer := _layers[id]
		if layer.visible:
			layer.paint.set_shader_parameter("focus", eye)
			layer.paint.set_shader_parameter("phase", _phases(_fallen, FALL_CLASSES, layer.box, eye))
			layer.paint.set_shader_parameter("camera_velocity", eye_velocity)
	for id: StringName in [&"grains", &"ribbons", &"veils"]:
		var layer := _layers[id]
		if layer.visible:
			layer.paint.set_shader_parameter("focus", eye)
			layer.paint.set_shader_parameter("carried", Vector2(fposmod(_drifted[0] * DRIFT_CLASSES[2], 4096.0), fposmod(_drifted[2] * DRIFT_CLASSES[2], 4096.0)))
			layer.paint.set_shader_parameter("steady", _steady_wind)
			layer.paint.set_shader_parameter("strength", smoothstep(1.5, 11.0, wind.length()))
	if _layers[&"veils"].visible:
		material_of(&"veils").set_shader_parameter("phase", _phases(_drifted, DRIFT_CLASSES, _layers[&"veils"].box, eye))
	for id: StringName in [&"splashes", &"hail_bounces"]:
		if _layers[id].visible:
			_layers[id].paint.set_shader_parameter("focus", eye)
	if fx.maps != null:
		_follow_edges(&"drips", "flow", fx.roof_water, fx.maps, eye)
		_follow_edges(&"icicles", "growth", fx.icicle_growth, fx.maps, eye)


func _choose_amounts(fx: WeatherFX, wind: float) -> void:
	# Light rain is few drops. The far layers come in later and make heavy rain look thick.
	_layers[&"drops"].show_part(fx.rain_rate * 1.25)
	_layers[&"tufts"].show_part(fx.rain_rate * 1.15 - 0.08)
	_layers[&"curtains"].show_part(fx.rain_rate * 1.2 - 0.2)
	_layers[&"splashes"].show_part(fx.rain_rate * 1.1)
	_layers[&"flakes"].show_part(fx.snow_rate * 1.2)
	_layers[&"flake_cards"].show_part(fx.snow_rate * 1.15 - 0.05)
	_layers[&"hail"].show_part(fx.hail_rate)
	_layers[&"hail_bounces"].show_part(fx.hail_rate)
	# A light breeze already moves powder about. Ribbons and veils need a real wind.
	var loose := fx.loose_snow * fx.blowing_snow
	_layers[&"grains"].show_part(minf(loose, 1.0) * smoothstep(1.0, 3.0, wind) * lerpf(0.35, 1.0, smoothstep(2.0, 9.0, wind)))
	_layers[&"ribbons"].show_part(minf(loose, 1.0) * smoothstep(3.0, 10.0, wind))
	_layers[&"veils"].show_part(maxf(loose * smoothstep(4.0, 11.0, wind), fx.snow_rate * lerpf(0.25, 1.0, smoothstep(3.0, 11.0, wind))))
	_layers[&"drips"].show_part(1.0 if fx.roof_water > 0.02 else 0.0)
	_layers[&"icicles"].show_part(1.0 if fx.icicle_growth > 0.02 else 0.0)


## How far each speed class has come, in boxes around the camera, 0..1.
static func _phases(path: PackedFloat64Array, classes: Array[float], box: Vector3, eye: Vector3) -> PackedVector3Array:
	var phases := PackedVector3Array()
	for speed: float in classes:
		phases.append(Vector3(
				fposmod((path[0] * speed - eye.x) / box.x, 1.0),
				fposmod((path[1] * speed - eye.y) / box.y, 1.0),
				fposmod((path[2] * speed - eye.z) / box.z, 1.0)))
	return phases


func _follow_edges(id: StringName, setting: String, amount: float, maps: WeatherMaps, eye: Vector3) -> void:
	var layer := _layers[id]
	if not layer.visible:
		return
	var block := maps.texel_size() * GroundMemory.BLOCK_TEXELS
	@warning_ignore("integer_division")
	var start := (Vector2(eye.x, eye.z) / block).floor() - Vector2.ONE * (_edge_window / 2)
	layer.paint.set_shader_parameter("first_block", (Vector2(maps.first) / GroundMemory.BLOCK_TEXELS).round())
	layer.paint.set_shader_parameter("window_block", start)
	layer.paint.set_shader_parameter(setting, amount)
