class_name BusStop
extends Node3D
## The set: a country road with a bus shelter, a meadow and hills around it. The road runs along x, the shelter opens
## towards +z. Most of it is borrowed from the other experiments, by the systems they are meant to be used through.

const GRASS: String = "res://experiments/vegetation_grass/"
const HALF: float = 110.0
const PANE_HIGH: float = 1.55
const SIGN_AT: Vector3 = Vector3(-2.55, 0.0, 1.05)
const SIGN_TURN: float = -38.0 # towards the traffic, which keeps left
const POLES: Array[float] = [-61.0, -35.0, -9.0, 17.0, 43.0, 69.0]
const POLE_Z: float = -2.35
const CAR_LANE: float = 3.95

## Wires never get thinner than a pixel, or they would break into dots.
const WIRE_SHADER: String = "
shader_type spatial;
render_mode cull_disabled, specular_disabled;
void vertex() {
	float away = -(MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).z;
	float pixel = 2.0 * away / (abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y);
	VERTEX += NORMAL * max(pixel * 0.55 - 0.009, 0.0) * step(PROJECTION_MATRIX[3][3], 0.5);
}
void fragment() {
	ALBEDO = vec3(0.03, 0.03, 0.035);
}
"

var fx: WeatherFX = null
var sun: DirectionalLight3D = null
var car: Node3D = null
var umbrella: Node3D = null
var glass_rain: GlassRain = null

var _here: String = ""
var _props: Dictionary[String, MeshInstance3D] = {}
var _wetted: Node3D = Node3D.new() # everything the rain should make wet
var _special: Dictionary[String, Material] = {}
var _lamps: Array[Array] = [] # light, energy
var _glows: Array[Array] = [] # material, energy
var _head_lamps: Array[SpotLight3D] = []
var _car_x: float = 200.0


func build(weather_fx: WeatherFX, sunlight: DirectionalLight3D) -> void:
	fx = weather_fx
	sun = sunlight
	_here = (get_script() as Script).resource_path.get_base_dir().path_join("assets/bus_stop")
	add_child(_wetted)
	var kit: Node = (load(_here.path_join("bus_stop_props.glb")) as PackedScene).instantiate()
	for node: Node in kit.find_children("*", "MeshInstance3D", true, false):
		_props[String(node.name)] = node as MeshInstance3D
	_build_road()
	_build_meadow()
	_build_props()
	_build_glass()
	_build_lights()
	fx.convert_materials(_wetted)
	_add_heights()
	_apply_special()
	kit.free()


## 0 to 1: how far the lamps are on.
func set_lamps(amount: float) -> void:
	for entry: Array in _lamps:
		(entry[0] as Light3D).light_energy = float(entry[1]) * amount
		(entry[0] as Light3D).visible = amount > 0.01
	for entry: Array in _glows:
		(entry[0] as StandardMaterial3D).emission_energy_multiplier = float(entry[1]) * lerpf(0.12, 1.0, amount)


func send_car() -> void:
	_car_x = -85.0
	car.visible = true


func car_is_out() -> bool:
	return car.visible


func _process(delta: float) -> void:
	if not car.visible:
		return
	_car_x += 11.0 * delta
	car.position = Vector3(_car_x, -0.15, CAR_LANE)
	if _car_x > 95.0:
		car.visible = false


# --- Ground ----------------------------------------------------------------------------------------------------------

static func height(x: float, z: float) -> float:
	var behind: float = maxf(-z - 5.0, 0.0)
	var ahead: float = maxf(z - 13.0, 0.0)
	var hills: float = 1.0 + 0.45 * sin(x * 0.045 + 0.6) + 0.35 * sin(x * 0.021 - 1.0 + z * 0.03)
	var y: float = (smoothstep(4.0, 95.0, behind) * 10.0 + smoothstep(0.0, 90.0, ahead) * 7.0) * hills
	y += 0.10 * sin(x * 0.5 + z * 0.3) * smoothstep(0.0, 5.0, behind + ahead) - 0.05
	var under_road: float = smoothstep(-2.75, -2.35, z) * smoothstep(11.6, 10.9, z)
	return lerpf(y, -0.6, under_road)


func _build_road() -> void:
	# One road image is the full width, here 8 m. The curb image is a strip sheet, of which the plain part is used.
	_box(Vector3(HALF * 2.0, 0.3, 8.0), Vector3(0.0, -0.30, 5.85), _texture("road", 8.0), Vector3(0.0, 0.0, 1.85), true)
	_box(Vector3(HALF * 2.0, 0.3, 4.35), Vector3(0.0, -0.15, -0.475), _texture("sidewalk", 2.4))
	_box(Vector3(HALF * 2.0, 0.32, 0.15), Vector3(0.0, -0.155, 1.775), _texture("curb", 1.2), Vector3(0.0, 0.40, 1.2))
	_box(Vector3(HALF * 2.0, 0.3, 1.5), Vector3(0.0, -0.32, 10.6), _texture("soil", 2.0))
	_box(Vector3(9.0, 0.02, 0.3), Vector3(-0.6, -0.004, 1.25), _texture("tactile", 1.2))


func _build_meadow() -> void:
	const STEPS: int = 220
	var plane := PlaneMesh.new()
	plane.size = Vector2.ONE * HALF * 2.0
	plane.subdivide_width = STEPS - 1
	plane.subdivide_depth = STEPS - 1
	var arrays: Array = plane.get_mesh_arrays()
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var masks := PackedColorArray()
	for i: int in points.size():
		var p: Vector3 = points[i]
		points[i].y = height(p.x, p.z)
		normals[i] = Vector3(height(p.x - 0.5, p.z) - height(p.x + 0.5, p.z), 1.0,
				height(p.x, p.z - 0.5) - height(p.x, p.z + 0.5)).normalized()
		var open: float = 1.0 - smoothstep(-3.6, -3.0, p.z) * smoothstep(12.6, 12.0, p.z)
		masks.append(Color(open, 0.42 + 0.25 * sin(p.x * 0.09 + p.z * 0.05), 0.22 + 0.15 * sin(p.x * 0.05), 0.0))
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = masks
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var ground := MeshInstance3D.new()
	ground.mesh = mesh
	add_child(ground)
	var map := VegetationTerrainMap.new()
	map.bake_from_meshes([ground], Vector2.ONE * -HALF, Vector2.ONE * HALF * 2.0, 1024)
	var grass := GrassField.new()
	grass.style_profile = GrassStyleProfile.create_lush_meadow()
	add_child(grass)
	grass.set_terrain_map(map)
	_set_layers(grass, Precipitation.FX_LAYER)
	var material := ShaderMaterial.new()
	material.shader = load(GRASS + "system/shaders/meadow_terrain.gdshader")
	material.set_shader_parameter(&"terrain_biome_tex", map.biome_texture)
	material.set_shader_parameter(&"terrain_origin_xz", map.domain_origin_xz)
	material.set_shader_parameter(&"terrain_size_xz", map.domain_size_xz)
	grass.style_profile.apply_to_ground(material)
	ground.material_override = material
	fx.add_overlay(ground, 0.9)


## Loads or bakes the distant trees, which takes a few frames.
func plant_trees() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 21
	var places: Array[Array] = [[], []]
	while places[0].size() + places[1].size() < 520:
		var x: float = rng.randf_range(-HALF, HALF)
		var z: float = rng.randf_range(-HALF, HALF)
		var clear: float = 34.0 + 12.0 * sin(x * 0.07 + 1.0) + 45.0 * exp(-pow(x - 6.0, 2.0) / 700.0)
		if (z < 0.0 and z > -clear) or (z >= 0.0 and z < clear + 6.0):
			continue
		var turned: Basis = Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * rng.randf_range(0.75, 1.3))
		places[0 if rng.randf() < 0.35 else 1].append(Transform3D(turned, Vector3(x, height(x, z) - 0.15, z)))
	# A few on purpose, to frame the shelter.
	for at: Vector3 in [Vector3(7.8, 1.05, -8.5), Vector3(-9.5, 1.2, -11.0), Vector3(14.5, 0.9, -13.0), Vector3(-17.0, 1.0, -9.0)]:
		places[1].append(Transform3D(Basis(Vector3.UP, at.x).scaled(Vector3.ONE * at.y), Vector3(at.x, height(at.x, at.z) - 0.1, at.z)))
	var forest := TreeForestField.new()
	add_child(forest)
	var names: PackedStringArray = ["coastal_pine", "woodland_oak"]
	var trees: String = GRASS + "demo/assets/trees/"
	for i: int in names.size():
		var scene: PackedScene = load(trees + names[i] + ".glb")
		var data: OctahedralImpostorData = await OctahedralImpostorBaker.load_or_bake(self, scene, names[i] + "_ext", trees + "baked_impostors")
		var transforms: Array[Transform3D] = []
		transforms.assign(places[i])
		forest.add_species_forest(names[i], scene, data, transforms)
	_set_layers(forest, Precipitation.FX_LAYER)


# --- Things ----------------------------------------------------------------------------------------------------------

func _build_props() -> void:
	_place("Shelter", Vector3.ZERO)
	_place("DrinksMachine", Vector3(2.75, 0.0, -1.05), -8.0)
	_place("BusSign", SIGN_AT, SIGN_TURN)
	_place("RoadMirror", Vector3(-6.4, 0.0, -2.0), 24.0)
	for x: float in POLES:
		_place("UtilityPole", Vector3(x, -0.05, POLE_Z))
	_hang_wires()
	_guard_rail()
	car = Node3D.new()
	car.rotation_degrees.y = -90.0
	car.visible = false
	add_child(car)
	car.add_child(_prop("Car"))
	umbrella = Node3D.new()
	add_child(umbrella)
	umbrella.add_child(_prop("Umbrella"))
	umbrella.visible = false
	_set_layers(car, WeatherFX.NO_BLANKET_LAYER)
	_set_layers(umbrella, WeatherFX.NO_BLANKET_LAYER)
	# A cold soda somebody forgot on the bench.
	var soda := BottleLiquidController.new()
	soda.bottle_shape = BottleMeshGenerator.BottleShape.BEER_BOTTLE
	soda.profile = BottleLiquidProfile.create_preset(BottleLiquidProfile.FluidPreset.SPARKLING_SODA)
	soda.fill_ratio = 0.8
	soda.light_source = sun
	add_child(soda)
	soda.position = Vector3(-1.22, 0.4575 + soda.get_foot_offset(), -1.02)
	# The sign faces oncoming traffic and lights up only for whoever sits behind the headlights.
	for side: float in [SIGN_TURN, SIGN_TURN + 180.0]:
		var disc: MeshInstance3D = _mesh(_disc_mesh(0.2525), SIGN_AT + Vector3(0.0, 2.42, 0.0), null, self)
		disc.rotation_degrees.y = side
		disc.translate_object_local(Vector3(0.0, 0.0, 0.036))
		disc.material_override = _sheeting("sign_disc", Vector2.ONE * 0.505, true)
		var list := QuadMesh.new()
		list.size = Vector2(0.39, 0.56)
		var times: MeshInstance3D = _mesh(list, SIGN_AT + Vector3(0.0, 1.62, 0.0), null, self)
		times.rotation_degrees.y = side
		times.translate_object_local(Vector3(0.0, 0.0, 0.036))
		times.material_override = _picture("sign_timetable", 0.5)


func _sheeting(id: String, size: Vector2, round_: bool) -> Material:
	var made: RetroreflectiveMaterial = RetroreflectiveMaterial.create(RetroreflectiveMaterial.Grade.PRISMATIC_WIDE, Color.WHITE, size)
	made.set_shader_parameter(&"albedo_texture", _image(id))
	if round_:
		made.set_shader_parameter(&"glare_limit", 6.0)
	return made


## A round plate with the UVs of a square one.
static func _disc_mesh(radius: float) -> ArrayMesh:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	tool.set_normal(Vector3.BACK)
	for i: int in 48:
		for corner: Vector2 in [Vector2.ZERO, Vector2.from_angle(-TAU * float(i) / 48.0), Vector2.from_angle(-TAU * float(i + 1) / 48.0)]:
			tool.set_uv(Vector2(0.5 + corner.x * 0.5, 0.5 - corner.y * 0.5))
			tool.add_vertex(Vector3(corner.x, corner.y, 0.0) * radius)
	tool.generate_tangents()
	return tool.commit()


func _guard_rail() -> void:
	var white: StandardMaterial3D = _paint(Color(0.86, 0.87, 0.86), 0.45)
	for y: float in [0.42, 0.70]:
		_box(Vector3(56.0, 0.09, 0.05), Vector3(0.0, y - 0.15, 10.35), white)
	for i: int in 15:
		_box(Vector3(0.09, 1.0, 0.09), Vector3(-28.0 + float(i) * 4.0, 0.32, 10.41), white)
		var cat_eye := QuadMesh.new()
		cat_eye.size = Vector2.ONE * 0.07
		var eye: MeshInstance3D = _mesh(cat_eye, Vector3(-28.0 + float(i) * 4.0 - 0.05, 0.70, 10.40), RetroreflectiveMaterial.create(
				RetroreflectiveMaterial.Grade.MOULDED_REFLECTOR, Color(1.0, 0.45, 0.02), Vector2.ONE * 0.07), self)
		eye.rotation_degrees.y = -90.0


func _hang_wires() -> void:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i: int in POLES.size() - 1:
		for hook: Vector2 in [Vector2(8.74, -0.85), Vector2(8.74, -0.35), Vector2(8.74, 0.85), Vector2(7.94, -0.85), Vector2(7.94, 0.35), Vector2(6.3, 0.0), Vector2(6.1, 0.0)]:
			var a := Vector3(POLES[i], hook.x - 0.05, POLE_Z + hook.y)
			var b := Vector3(POLES[i + 1], hook.x - 0.05, POLE_Z + hook.y)
			_wire(tool, a, b, 0.55 if hook.x > 7.0 else 0.85, 0.009 if hook.x > 7.0 else 0.016)
	var paint := ShaderMaterial.new()
	paint.shader = Shader.new()
	paint.shader.code = WIRE_SHADER
	var wires: MeshInstance3D = _mesh(tool.commit(), Vector3.ZERO, paint, self)
	wires.layers = Precipitation.FX_LAYER # too thin for the rain maps


static func _wire(tool: SurfaceTool, a: Vector3, b: Vector3, sag: float, radius: float) -> void:
	const PIECES: int = 18
	var last: Vector3 = a
	for i: int in range(1, PIECES + 1):
		var t: float = float(i) / float(PIECES)
		var next: Vector3 = a.lerp(b, t) + Vector3.DOWN * sag * 4.0 * t * (1.0 - t)
		var rim: Array[Vector3] = [Vector3(0.0, radius, 0.0), Vector3(0.0, -radius, radius), Vector3(0.0, -radius, -radius)]
		for k: int in 3:
			var from: Vector3 = rim[k]
			var to: Vector3 = rim[(k + 1) % 3]
			for corner: Vector3 in [last + from, last + to, next + to, last + from, next + to, next + from]:
				var middle: Vector3 = last if (corner - last).length_squared() < (corner - next).length_squared() else next
				tool.set_normal((corner - middle).normalized())
				tool.add_vertex(corner)
		last = next


# --- Glass -----------------------------------------------------------------------------------------------------------

func _build_glass() -> void:
	glass_rain = GlassRain.new()
	glass_rain.use_weather_provider = true
	glass_rain.start_wet = 0.0
	add_child(glass_rain)
	for x: float in [-1.2, 0.0, 1.2]:
		_pane(Vector2(1.14, 1.17), Vector3(x, PANE_HIGH, -1.5), 180.0)
	for side: float in [-1.0, 1.0]:
		_pane(Vector2(1.41, 1.17), Vector3(1.8 * side, PANE_HIGH, -0.75), 90.0 * side)


func _pane(size: Vector2, at: Vector3, turn: float) -> void:
	var glass: GlassMaterial = GlassMaterial.create(GlassMaterial.Kind.CLEAR, size)
	var quad := QuadMesh.new()
	quad.size = size
	var pane: MeshInstance3D = _mesh(quad, at, glass, self)
	pane.rotation_degrees.y = turn
	pane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	pane.sorting_offset = 20.0 # after the falling rain
	glass_rain.wet(glass)


# --- Light -----------------------------------------------------------------------------------------------------------

func _build_lights() -> void:
	_lamp(Vector3(0.0, 2.25, -0.7), Color(1.0, 0.93, 0.80), 2.2, 5.5, true)
	_lamp(Vector3(2.68, 1.35, -0.35), Color(0.72, 0.88, 1.0), 1.1, 4.0, true)
	for x: float in [-9.0, 17.0]:
		var street := SpotLight3D.new()
		street.position = Vector3(x, 5.6, POLE_Z + 0.9)
		street.rotation_degrees = Vector3(-78.0, 180.0, 0.0)
		street.light_color = Color(1.0, 0.78, 0.50)
		street.spot_range = 13.0
		street.spot_angle = 58.0
		street.shadow_enabled = true
		add_child(street)
		_lamps.append([street, 16.0])
		var head: StandardMaterial3D = _glow(Color(1.0, 0.80, 0.52), 9.0)
		_box(Vector3(0.16, 0.10, 0.42), Vector3(x, 5.72, POLE_Z + 0.9), head, Vector3.ZERO, false, self)
		_box(Vector3(0.05, 0.05, 0.75), Vector3(x, 5.78, POLE_Z + 0.42), _paint(Color(0.4, 0.42, 0.44), 0.5), Vector3.ZERO, false, self)
	_far_lamp(Vector3(-4.6, 0.0, 10.75))
	var cookie: ImageTexture = _beam_cookie()
	for side: float in [-0.53, 0.53]:
		var beam := SpotLight3D.new()
		beam.position = Vector3(side, 0.70, -1.72)
		beam.rotation_degrees.x = -1.5
		beam.light_projector = cookie
		beam.light_color = Color(1.0, 0.95, 0.86)
		beam.light_energy = 600.0
		beam.spot_range = 70.0
		beam.spot_attenuation = 2.0
		beam.spot_angle = 38.0
		beam.spot_angle_attenuation = 1.6
		beam.shadow_enabled = side < 0.0
		car.add_child(beam)
		_head_lamps.append(beam)


## A lamp across the road. It is the one that lights faces turned to the road.
func _far_lamp(at: Vector3) -> void:
	var grey: StandardMaterial3D = _paint(Color(0.42, 0.45, 0.47), 0.45)
	_box(Vector3(0.09, 4.9, 0.09), at + Vector3(0.0, 2.15, 0.0), grey, Vector3.ZERO, false, self)
	_box(Vector3(0.06, 0.06, 0.9), at + Vector3(0.0, 4.58, -0.42), grey, Vector3.ZERO, false, self)
	_box(Vector3(0.18, 0.08, 0.40), at + Vector3(0.0, 4.53, -0.80), _glow(Color(1.0, 0.84, 0.62), 9.0), Vector3.ZERO, false, self)
	var light := SpotLight3D.new()
	light.position = at + Vector3(0.0, 4.45, -0.85)
	light.rotation_degrees = Vector3(-27.0, -28.0, 0.0)
	light.light_color = Color(1.0, 0.84, 0.64)
	light.spot_range = 24.0
	light.spot_angle = 62.0
	light.spot_attenuation = 1.0
	light.shadow_enabled = true
	add_child(light)
	_lamps.append([light, 5.0])


## Low beam: bright below the horizon, a few percent above it.
static func _beam_cookie() -> ImageTexture:
	const SIZE: int = 256
	var image := Image.create_empty(SIZE, SIZE, false, Image.FORMAT_RGB8)
	for y: int in SIZE:
		for x: int in SIZE:
			var p := Vector2(float(x), float(y)) / float(SIZE) * 2.0 - Vector2.ONE
			var below: float = p.y - 0.02 - maxf(-p.x, 0.0) * 0.10 # rises towards the kerb
			var beam: float = smoothstep(-0.03, 0.05, below) * exp(-maxf(below, 0.0) * 6.0) * exp(-p.x * p.x * 3.0)
			var value: float = clampf(beam + 0.16 * exp(-p.length_squared() * 2.0), 0.0, 1.0)
			image.set_pixel(x, y, Color(value, value, value).linear_to_srgb()) # projectors are read as sRGB
	return ImageTexture.create_from_image(image)


func _lamp(at: Vector3, colour: Color, energy: float, reach: float, shadow: bool) -> void:
	var light := OmniLight3D.new()
	light.position = at
	light.light_color = colour
	light.omni_range = reach
	light.shadow_enabled = shadow
	add_child(light)
	_lamps.append([light, energy])


func set_headlights(on: bool) -> void:
	for beam: SpotLight3D in _head_lamps:
		beam.visible = on


# --- Materials -------------------------------------------------------------------------------------------------------

## Dresses the parts of a prop by the material names given in Blender.
func _dress(part: MeshInstance3D) -> void:
	for i: int in part.mesh.get_surface_count():
		var id: String = part.mesh.surface_get_material(i).resource_name
		part.set_surface_override_material(i, _material_for(id))


var _made: Dictionary[String, Material] = {}

func _material_for(id: String) -> Material:
	if _made.has(id):
		return _made[id]
	var made: Material = null
	match id:
		"frame": made = _paint(Color(0.10, 0.36, 0.40), 0.42)
		"planks": made = _texture("planks", 1.0, Color(0.62, 0.86, 0.80))
		"roof": made = _texture("roof", 1.6, Color(0.55, 0.80, 0.84))
		"ceiling": made = _texture("planks", 1.0, Color(0.95, 0.93, 0.86))
		"bench": made = _texture("bench", 1.0)
		"iron": made = _texture("steel", 0.18)
		"white": made = _paint(Color(0.86, 0.87, 0.88), 0.4)
		"black": made = _paint(Color(0.025, 0.025, 0.03), 0.55)
		"concrete": made = _texture("sidewalk", 2.4, Color(0.95, 0.95, 0.95))
		"machine": made = _paint(Color(0.80, 0.09, 0.10), 0.28)
		"machine_grey": made = _paint(Color(0.45, 0.48, 0.50), 0.5)
		"orange": made = _paint(Color(0.93, 0.36, 0.04), 0.35)
		"hazard": made = _paint(Color(0.95, 0.72, 0.05), 0.5)
		"car": made = _paint(Color(0.55, 0.80, 0.78), 0.22)
		"handle": made = _paint(Color(0.85, 0.90, 0.95), 0.3)
		"drink_0": made = _paint(Color(0.85, 0.10, 0.12), 0.25)
		"drink_1": made = _paint(Color(0.12, 0.42, 0.85), 0.25)
		"drink_2": made = _paint(Color(0.20, 0.62, 0.28), 0.25)
		"drink_3": made = _paint(Color(0.96, 0.66, 0.10), 0.25)
		"drink_4": made = _paint(Color(0.90, 0.90, 0.86), 0.25)
		"car_glass": made = _paint(Color(0.02, 0.03, 0.035), 0.06)
		"lamp": made = _glow(Color(1.0, 0.95, 0.85), 5.0)
		"glow": made = _glow(Color(0.80, 0.92, 1.0), 1.6)
		"button": made = _glow(Color(0.35, 0.75, 1.0), 2.5)
		"headlight": made = _glow(Color(1.0, 0.95, 0.85), 9.0)
		"taillight": made = _glow(Color(1.0, 0.05, 0.03), 3.0)
		"machine_sign": made = _picture("sign_machine", 0.4, Vector2(0.96, 0.20), 0.9)
		"board": made = _picture("sign_board", 0.9, Vector2(0.87, 0.54))
		"plate": made = _picture("sign_plate", 0.5, Vector2(0.33, 0.165))
		"mirror":
			var mirror: StandardMaterial3D = _paint(Color(0.92, 0.94, 0.95), 0.02)
			mirror.metallic = 1.0
			made = mirror
		"vinyl":
			var vinyl: StandardMaterial3D = _paint(Color(0.86, 0.95, 1.0, 0.20), 0.05)
			vinyl.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			vinyl.cull_mode = BaseMaterial3D.CULL_DISABLED
			vinyl.rim_enabled = true
			vinyl.rim = 0.6
			made = vinyl
		_:
			made = _paint(Color.MAGENTA, 0.5)
			push_warning("No material for " + id)
	_made[id] = made
	if made is StandardMaterial3D and (id in ["lamp", "glow", "button", "headlight", "taillight", "machine_sign", "board", "plate", "mirror", "vinyl", "car_glass"]):
		_special[id] = made
	return made


## The wet materials know nothing of glow or pictures, so those parts get their own ones back.
func _apply_special() -> void:
	for node: Node in _wetted.find_children("*", "MeshInstance3D", true, false):
		var part: MeshInstance3D = node as MeshInstance3D
		for i: int in part.mesh.get_surface_count():
			var own: Material = part.mesh.surface_get_material(i)
			if own != null and _special.has(own.resource_name):
				part.set_surface_override_material(i, _special[own.resource_name])


func _add_heights() -> void:
	for node: Node in _wetted.find_children("*", "MeshInstance3D", true, false):
		var wet: ShaderMaterial = (node as MeshInstance3D).material_override as ShaderMaterial
		var albedo: Texture2D = wet.get_shader_parameter(&"albedo_tex") as Texture2D if wet != null else null
		if albedo != null:
			var path: String = albedo.resource_path.replace("_albedo.", "_height.")
			if ResourceLoader.exists(path):
				wet.set_shader_parameter(&"height_tex", load(path))


## `metres`: how much one image covers.
func _texture(id: String, metres: float, tint: Color = Color.WHITE) -> StandardMaterial3D:
	var made := StandardMaterial3D.new()
	var file: String = _here.path_join("textures").path_join(id)
	made.albedo_texture = load(file + "_albedo.jpg")
	made.albedo_color = tint
	made.normal_enabled = true
	made.normal_texture = load(file + "_normal.jpg")
	var packed: Texture2D = load(file + "_orm.jpg")
	made.ao_enabled = true
	made.ao_texture = packed
	made.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	made.roughness_texture = packed
	made.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
	made.metallic = 1.0
	made.metallic_texture = packed
	made.metallic_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_BLUE
	made.uv1_scale = Vector3(1.0 / metres, 1.0 / metres, 1.0)
	made.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return made


func _image(id: String) -> Texture2D:
	return load(_here.path_join("textures").path_join(id + ".png"))


## With `size`, the picture is centred on a part whose UVs are metres. Without, the UVs run from 0 to 1.
func _picture(id: String, roughness: float, size: Vector2 = Vector2.ZERO, glow: float = 0.0) -> StandardMaterial3D:
	var made: StandardMaterial3D = _paint(Color.WHITE, roughness)
	made.albedo_texture = _image(id)
	made.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	if glow > 0.0:
		made.emission_enabled = true
		made.emission_texture = made.albedo_texture
		made.emission = Color.BLACK
		_glows.append([made, glow])
	if size != Vector2.ZERO:
		made.uv1_scale = Vector3(1.0 / size.x, 1.0 / size.y, 1.0)
		made.uv1_offset = Vector3(0.5, 0.5 - 1.0 / size.y, 0.0) # the file format turns v around
	return made


func _paint(colour: Color, roughness: float) -> StandardMaterial3D:
	var made := StandardMaterial3D.new()
	made.albedo_color = colour
	made.roughness = roughness
	return made


func _glow(colour: Color, energy: float) -> StandardMaterial3D:
	var made: StandardMaterial3D = _paint(colour * 0.8, 0.4)
	made.emission_enabled = true
	made.emission = colour
	_glows.append([made, energy])
	return made


# --- Building blocks -------------------------------------------------------------------------------------------------

func _prop(id: String) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	part.mesh = _props[id].mesh
	part.name = id
	_dress(part)
	return part


func _place(id: String, at: Vector3, turn: float = 0.0) -> void:
	var part: MeshInstance3D = _prop(id)
	part.position = at
	part.rotation_degrees.y = turn
	_wetted.add_child(part)


func _mesh(mesh: Mesh, at: Vector3, material: Material, parent: Node3D) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	part.mesh = mesh
	part.position = at
	part.material_override = material
	parent.add_child(part)
	return part


## A box whose UVs are metres counted from `origin`. `turned` runs the image along x instead of z.
func _box(size: Vector3, at: Vector3, material: Material, origin: Vector3 = Vector3.ZERO, turned: bool = false, parent: Node3D = _wetted) -> void:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	for normal: Vector3 in [Vector3.RIGHT, Vector3.LEFT, Vector3.UP, Vector3.DOWN, Vector3.BACK, Vector3.FORWARD]:
		var u: Vector3 = Vector3.RIGHT if normal.y != 0.0 else Vector3.UP.cross(normal)
		var v: Vector3 = -normal.cross(u)
		if turned:
			u = -v
			v = -normal.cross(u)
		for corner: Vector2 in [Vector2(-0.5, -0.5), Vector2(0.5, -0.5), Vector2(0.5, 0.5), Vector2(-0.5, -0.5), Vector2(0.5, 0.5), Vector2(-0.5, 0.5)]:
			var point: Vector3 = (normal * 0.5 + u * corner.x + v * corner.y) * size
			tool.set_normal(normal)
			tool.set_uv(Vector2((point + at - origin).dot(u), (point + at - origin).dot(v)))
			tool.add_vertex(point)
	tool.generate_tangents()
	_mesh(tool.commit(), at, material, parent)


static func _set_layers(root: Node, layers: int) -> void:
	for node: Node in root.find_children("*", "VisualInstance3D", true, false):
		(node as VisualInstance3D).layers = layers
