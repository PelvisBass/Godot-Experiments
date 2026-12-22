class_name GlassDemo
extends Node3D
## A room with a window onto a street in the rain, and a rack with every kind of glass in the garden.

enum Daytime { DAY, DUSK, NIGHT }

const Kind := GlassMaterial.Kind
const PANE: Vector2 = Vector2(0.95, 1.5)
const WINDOW_Y: float = 1.6
const WINDS: Dictionary[String, Vector2] = {
	"Calm": Vector2.ZERO,
	"Side wind, 9 m/s": Vector2(9.0, 0.0),
	"Driving, 25 m/s": Vector2(3.0, -25.0),
}
## Any colour works as a tint. These are far stronger than window glass.
const STAINED: Array[Color] = [Color(0.75, 0.03, 0.03), Color(0.95, 0.55, 0.04), Color(0.05, 0.12, 0.75)]
const VIEWS: Array[Dictionary] = [
	{ "name": "By the window", "from": Vector3(0.35, 1.55, 1.75), "at": Vector3(-0.25, 1.5, -3.0) },
	{ "name": "Close to the glass", "from": Vector3(-0.12, 1.62, 0.42), "at": Vector3(-0.2, 1.56, 0.0) },
	{ "name": "From the garden", "from": Vector3(0.75, 1.65, -1.0), "at": Vector3(-0.1, 1.55, 0.3) },
	{ "name": "All kinds of glass", "from": Vector3(10.2, 1.5, 4.0), "at": Vector3(10.2, 1.15, 0.0) },
	{ "name": "Along the glass", "from": Vector3(1.15, 1.75, 0.45), "at": Vector3(-0.6, 1.5, -0.25) },
	{ "name": "Through two windows", "from": Vector3(6.75, 1.5, 0.75), "at": Vector3(6.5, 1.35, -0.9) },
]

var rain: GlassRain = null
var fx: WeatherFX = null
var camera: Camera3D = null
var window_glass: Array[GlassMaterial] = []
var sky_time: Daytime = Daytime.DUSK

var _outdoors: Node3D = Node3D.new()
var _indoors: Node3D = Node3D.new()
var _building: Node3D = _outdoors # where new parts go
var _environment: Environment = null
var _sky: ProceduralSkyMaterial = null
var _sun: DirectionalLight3D = null
var _lamps: Array[Light3D] = []
var _probe: ReflectionProbe = null
var _wind: int = 0
var _yaw: float = 0.0
var _pitch: float = 0.0
var _looking: bool = false
var _hud: Control = null
var _state: Label = null
var _rain_slider: HSlider = null
var _tint_slider: HSlider = null


func _ready() -> void:
	add_child(_outdoors)
	add_child(_indoors)
	_build_environment()
	_build_street()
	_build_room()
	_building = _outdoors
	_build_rack()
	camera = Camera3D.new()
	camera.fov = 60.0
	camera.near = 0.03
	camera.far = 400.0
	add_child(camera)
	camera.make_current()

	rain = GlassRain.new()
	rain.intensity = 0.4
	add_child(rain)
	for pane: Node in get_tree().get_nodes_in_group(&"glass_demo_pane"):
		rain.wet((pane as MeshInstance3D).material_override as GlassMaterial)
	fx = WeatherFX.new()
	add_child(fx)
	fx.convert_materials(_outdoors) # its wet surfaces come out black in the room's reflection probe
	GlassDemoSurfaces.add_heights(_outdoors)
	fx.set_ground(1.0, 0.7, 0.0)
	_build_hud()
	set_sky(Daytime.DUSK)
	set_rain(0.4)
	go_to(1)


# --- Scene -----------------------------------------------------------------------------------------------------

func _build_environment() -> void:
	_sky = ProceduralSkyMaterial.new()
	_sky.sun_angle_max = 1.0
	_environment = Environment.new()
	_environment.background_mode = Environment.BG_SKY
	_environment.sky = Sky.new()
	_environment.sky.sky_material = _sky
	_environment.tonemap_mode = Environment.TONE_MAPPER_AGX
	_environment.ssao_enabled = true
	_environment.ssr_enabled = true
	_environment.glow_enabled = true
	_environment.glow_intensity = 0.35
	_environment.glow_hdr_threshold = 1.2
	_environment.fog_enabled = true
	_environment.fog_density = 0.006
	var world := WorldEnvironment.new()
	world.environment = _environment
	add_child(world)
	_sun = DirectionalLight3D.new()
	_sun.rotation_degrees = Vector3(-32.0, 150.0, 0.0)
	_sun.shadow_enabled = true
	add_child(_sun)


func _build_street() -> void:
	var pale: StandardMaterial3D = _texture("limestone", Vector2(1.2, 1.2))
	var paving: StandardMaterial3D = _texture("paving", Vector2(3.0, 3.0))
	var curb: StandardMaterial3D = _texture("curb", Vector2(1.2, 1.2))
	var lawn: StandardMaterial3D = _texture("lawn", Vector2(3.0, 3.0), Color(0.75, 0.78, 0.7))
	lawn.normal_scale = 0.35 # at full strength the wet blades sparkle
	_box(Vector3(160.0, 0.2, 160.0), Vector3(0.0, -0.32, 0.0), lawn)
	# One image is the full width of the road, 9 m.
	_box(Vector3(160.0, 0.2, 9.0), Vector3(0.0, -0.21, -14.0), _texture("road", Vector2(9.0, 9.0)), Vector3(0.0, 0.0, -9.5), true)
	_box(Vector3(160.0, 0.2, 2.35), Vector3(0.0, -0.10, -8.175), paving)
	_box(Vector3(160.0, 0.2, 3.35), Vector3(0.0, -0.10, -20.325), paving)
	# The curb image is a strip sheet: the unpainted top starts at 0.6 m, the front face at 0.75 m.
	_box(Vector3(160.0, 0.2, 0.15), Vector3(0.0, -0.08, -9.425), curb, Vector3(0.0, 0.77, -10.1))
	_box(Vector3(160.0, 0.2, 0.15), Vector3(0.0, -0.08, -18.575), curb, Vector3(0.0, 0.77, -19.25))

	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var brick := Vector2(1.8, 1.2) # 22.5 x 7.5 cm for a brick with its joint
	var fronts: Array[StandardMaterial3D] = [
		_texture("brick_red", brick), _texture("ashlar", Vector2(1.6, 1.6)), _texture("brick_buff", brick),
		_texture("brick_red", brick, Color(0.62, 0.55, 0.55)), _texture("ashlar", Vector2(1.6, 1.6), Color(0.7, 0.72, 0.75))]
	var doors: Array[StandardMaterial3D] = [_texture("oak", Vector2(0.9, 0.9)), _texture("oak", Vector2(0.9, 0.9), Color(0.35, 0.6, 0.55))]
	var lit: StandardMaterial3D = _glow(Color(1.0, 0.72, 0.38), 2.2)
	var dark: StandardMaterial3D = _paint(Color(0.03, 0.035, 0.045), 0.15)
	for i: int in 13:
		var x: float = -48.0 + float(i) * 8.0
		var height: float = rng.randf_range(6.0, 12.0)
		_box(Vector3(7.6, height, 8.0), Vector3(x, height * 0.5, -26.0), fronts[i % fronts.size()])
		_box(Vector3(7.8, 0.28, 8.3), Vector3(x, height, -26.0), pale)
		for floor_: int in int(height / 2.9):
			for column: int in 3:
				if floor_ == 0 and column == 1:
					_box(Vector3(1.1, 2.2, 0.08), Vector3(x, 1.1, -21.98), doors[i % 2], Vector3.ZERO, true)
					_box(Vector3(1.5, 0.22, 0.2), Vector3(x, 2.31, -21.96), pale)
					continue
				var at := Vector3(x - 2.3 + float(column) * 2.3, 1.7 + float(floor_) * 2.9, -21.98)
				_box(Vector3(1.1, 1.5, 0.06), at, lit if rng.randf() < 0.4 else dark)
				_box(Vector3(1.35, 0.1, 0.18), at + Vector3(0.0, -0.8, 0.05), pale)
				_box(Vector3(1.35, 0.2, 0.08), at + Vector3(0.0, 0.85, 0.0), pale)

	for i: int in 5:
		var x: float = -23.0 + float(i) * 11.0
		_box(Vector3(0.12, 5.0, 0.12), Vector3(x, 2.5, -8.9), _paint(Color(0.05, 0.05, 0.055), 0.5))
		_box(Vector3(0.7, 0.12, 0.25), Vector3(x + 0.3, 5.0, -8.9), _glow(Color(1.0, 0.75, 0.42), 14.0))
		var lamp := SpotLight3D.new()
		lamp.light_color = Color(1.0, 0.75, 0.45)
		lamp.light_energy = 18.0
		lamp.spot_range = 14.0
		lamp.spot_angle = 62.0
		lamp.rotation_degrees.x = -90.0
		lamp.position = Vector3(x + 0.3, 4.9, -8.9)
		lamp.shadow_enabled = i in [1, 2, 3]
		add_child(lamp)
		_lamps.append(lamp)
	_car(Vector3(-3.4, 0.0, -12.75), Color(0.35, 0.03, 0.03), true)
	_car(Vector3(6.5, 0.0, -15.25), Color(0.05, 0.10, 0.22), false)
	# Spheres run their UVs from 0 to 1, so these say how often the image repeats around them.
	var leaves: StandardMaterial3D = _texture("foliage", Vector2(1.0 / 6.0, 1.0 / 3.0))
	var hedge: StandardMaterial3D = _texture("foliage", Vector2(1.0 / 2.0, 1.0))
	var bark: StandardMaterial3D = _texture("bark", Vector2(1.0, 1.0 / 5.0))
	for x: float in [-9.5, 3.6, 15.0]:
		_place(GlassDemoSurfaces.bush(1.35, int(x)), Vector3(x, 3.1, -7.0), leaves)
		_place(GlassDemoSurfaces.bush(0.95, int(x) + 1), Vector3(x + 0.7, 2.5, -6.7), leaves)
		_tube(0.14, 2.3, Vector3(x, 0.95, -7.0), bark)
	for i: int in 14:
		_place(GlassDemoSurfaces.bush(0.46, i), Vector3(-6.0 + float(i) * 0.9, 0.05, -6.1), hedge)


func _car(at: Vector3, colour: Color, to_right: bool) -> void:
	var body: StandardMaterial3D = _paint(colour, 0.25)
	body.metallic = 0.3
	var black: StandardMaterial3D = _paint(Color(0.015, 0.015, 0.018), 0.2)
	_box(Vector3(4.3, 0.6, 1.8), at + Vector3(0.0, 0.5, 0.0), body)
	_box(Vector3(2.2, 0.5, 1.55), at + Vector3(0.0, 1.03, 0.0), black)
	for x: float in [-1.35, 1.35]:
		_box(Vector3(0.62, 0.62, 1.84), at + Vector3(x, 0.2, 0.0), black)
	var front: float = 2.16 if to_right else -2.16
	for z: float in [-0.65, 0.65]:
		_box(Vector3(0.03, 0.14, 0.34), at + Vector3(front, 0.6, z), _glow(Color(1.0, 0.95, 0.85), 12.0))
		_box(Vector3(0.03, 0.12, 0.34), at + Vector3(-front, 0.65, z), _glow(Color(1.0, 0.04, 0.02), 6.0))


func _build_room() -> void:
	var plaster: StandardMaterial3D = _paint(Color(0.62, 0.56, 0.47), 0.95)
	var brick: StandardMaterial3D = _texture("brick_red", Vector2(1.8, 1.2))
	var oak: StandardMaterial3D = _texture("oak", Vector2(1.0, 1.0))
	var wallpaper: StandardMaterial3D = _texture("wallpaper", Vector2(0.9, 0.9), Color(1.6, 1.6, 1.6))
	var leather: StandardMaterial3D = _texture("leather", Vector2(0.45, 0.45))
	var brass: StandardMaterial3D = _texture("brass", Vector2(1.0, 1.0))
	var white: StandardMaterial3D = _paint(Color(0.78, 0.77, 0.73), 0.5)
	var width: float = PANE.x * 3.0 + 0.4
	var low: float = WINDOW_Y - PANE.y * 0.5 - 0.08
	var high: float = WINDOW_Y + PANE.y * 0.5 + 0.08
	# The wall with the window: plaster inside, brick outside.
	for layer: int in 2:
		var skin: StandardMaterial3D = plaster if layer == 0 else brick
		_building = _indoors if layer == 0 else _outdoors
		var z: float = 0.06 if layer == 0 else -0.06
		_box(Vector3(6.0, low, 0.12), Vector3(0.0, low * 0.5, z), skin)
		_box(Vector3(6.0, 2.9 - high, 0.12), Vector3(0.0, (2.9 + high) * 0.5, z), skin)
		for side: float in [-1.0, 1.0]:
			_box(Vector3(3.0 - width * 0.5, high - low, 0.12), Vector3(side * (3.0 + width * 0.5) * 0.5, WINDOW_Y, z), skin)
	_box(Vector3(width + 0.2, 0.08, 0.2), Vector3(0.0, low - 0.03, -0.18), _texture("limestone", Vector2(1.2, 1.2)))
	for x: float in [-3.09, 3.09]:
		_box(Vector3(0.18, 2.9, 5.24), Vector3(x, 1.45, 2.5), brick)
	_box(Vector3(6.0, 2.9, 0.12), Vector3(0.0, 1.45, 5.12), brick)
	_box(Vector3(6.36, 0.25, 5.24), Vector3(0.0, -0.13, 2.5), brick) # its foot, down to the lawn
	_building = _indoors
	_box(Vector3(6.0, 0.1, 5.0), Vector3(0.0, -0.05, 2.5), _texture("parquet", Vector2(1.1, 1.1)))
	_box(Vector3(6.6, 0.15, 5.7), Vector3(0.0, 2.95, 2.45), white)
	_box(Vector3(6.0, 2.9, 0.12), Vector3(0.0, 1.45, 5.0), wallpaper)
	for x: float in [-3.0, 3.0]:
		_box(Vector3(0.12, 2.9, 5.0), Vector3(x, 1.45, 2.5), wallpaper)
	# Frame, sill, panes.
	for i: int in 4:
		_box(Vector3(0.07, PANE.y + 0.14, 0.09), Vector3((float(i) - 1.5) * (PANE.x + 0.06), WINDOW_Y, 0.0), white)
	for y: float in [WINDOW_Y - PANE.y * 0.5 - 0.035, WINDOW_Y + PANE.y * 0.5 + 0.035]:
		_box(Vector3(width, 0.07, 0.09), Vector3(0.0, y, 0.0), white)
	_box(Vector3(width + 0.2, 0.04, 0.3), Vector3(0.0, low - 0.01, 0.2), oak)
	for i: int in 3:
		window_glass.append(_pane(PANE, Vector3((float(i) - 1.0) * (PANE.x + 0.06), WINDOW_Y, 0.0), Kind.CLEAR, 180.0))
	# Furniture.
	_box(Vector3(1.6, 0.06, 0.8), Vector3(-1.7, 0.74, 2.6), oak)
	for x: float in [-2.4, -1.0]:
		_box(Vector3(0.06, 0.72, 0.7), Vector3(x, 0.36, 2.6), oak, Vector3.ZERO, true)
	_box(Vector3(1.8, 0.45, 0.9), Vector3(1.6, 0.3, 4.2), leather)
	_box(Vector3(1.8, 0.6, 0.25), Vector3(1.6, 0.7, 4.65), leather)
	for x: float in [0.6, 2.6]:
		_box(Vector3(0.22, 0.62, 0.95), Vector3(x, 0.38, 4.3), leather)
	_box(Vector3(2.2, 0.012, 2.2), Vector3(0.3, 0.006, 2.5), _texture("rug", Vector2(2.2, 2.2)), Vector3(-0.8, 0.0, 1.4))
	_box(Vector3(1.0, 1.0, 0.03), Vector3(-1.5, 1.7, 4.92), oak)
	_box(Vector3(0.9, 0.9, 0.03), Vector3(-1.5, 1.7, 4.90), _texture("star_map", Vector2(0.9, 0.9), Color(2.2, 2.2, 2.2)), Vector3(-1.05, 2.15, 0.0))
	_build_bookcase(Vector3(-0.2, 0.0, 4.77), oak)
	_ball(0.17, Vector3(-1.9, 1.15, 2.6), _glow(Color(1.0, 0.78, 0.5), 5.0))
	_tube(0.02, 0.24, Vector3(-1.9, 0.88, 2.6), brass)
	_tube(0.11, 0.03, Vector3(-1.9, 0.785, 2.6), brass)
	_ball(0.09, Vector3(0.75, low + 0.1, 0.22), _texture("porcelain", Vector2(0.5, 1.0)))
	var lamp := OmniLight3D.new()
	lamp.light_color = Color(1.0, 0.78, 0.52)
	lamp.light_energy = 2.2
	lamp.omni_range = 7.0
	lamp.position = Vector3(-1.9, 1.5, 2.5)
	lamp.shadow_enabled = true
	add_child(lamp)
	_lamps.append(lamp)
	_probe = ReflectionProbe.new()
	_probe.size = Vector3(6.0, 2.9, 5.2)
	_probe.position = Vector3(0.0, 1.45, 2.4)
	_probe.box_projection = true
	_probe.blend_distance = 0.05 # the window is at its edge
	_probe.interior = true
	_probe.ambient_mode = ReflectionProbe.AMBIENT_COLOR
	_probe.ambient_color = Color(0.32, 0.27, 0.22)
	_probe.ambient_color_energy = 0.35
	add_child(_probe)


func _build_bookcase(at: Vector3, wood: Material) -> void:
	var books: StandardMaterial3D = _texture("books", Vector2(0.42, 0.28)) # ten books
	for x: float in [-0.47, 0.47]:
		_box(Vector3(0.03, 2.0, 0.3), at + Vector3(x, 1.0, 0.0), wood, Vector3.ZERO, true)
	for i: int in 6:
		_box(Vector3(0.91, 0.03, 0.3), at + Vector3(0.0, 0.06 + 0.385 * float(i), 0.0), wood)
		if i < 5:
			var foot: float = 0.075 + 0.385 * float(i)
			var width: float = 0.042 * float([21, 17, 20, 14, 19][i])
			var left := Vector3(at.x + 0.45, foot + 0.28, 0.0) # seen from the room, which looks along +Z
			_box(Vector3(width, 0.28, 0.2), Vector3(left.x - width * 0.5, foot + 0.14, at.z + 0.03), books, left + Vector3(0.126 * float(i), 0.0, 0.0))


func _build_rack() -> void:
	var steel: StandardMaterial3D = _paint(Color(0.12, 0.12, 0.13), 0.5)
	var colours: Array[Color] = [Color(0.8, 0.1, 0.05), Color(0.9, 0.6, 0.05), Color(0.1, 0.5, 0.15), Color(0.08, 0.2, 0.65), Color(0.85, 0.85, 0.8)]
	var count: int = Kind.size() + STAINED.size()
	var middle: float = 6.2 + float(count) * 0.4
	_box(Vector3(float(count) * 0.8 + 0.6, 0.08, 2.4), Vector3(middle, 0.0, -0.4), _texture("deck", Vector2(1.0, 1.0)))
	for i: int in count:
		var x: float = 6.6 + float(i) * 0.8
		var glass: GlassMaterial = _pane(Vector2(0.7, 1.5), Vector3(x, 1.15, 0.0), (i if i < Kind.size() else 0) as Kind, 0.0)
		if i >= Kind.size():
			glass.tint = STAINED[i - Kind.size()]
		for j: int in colours.size():
			_ball(0.10, Vector3(x - 0.18 + 0.09 * float(j % 5), 0.45 + 0.3 * float(j), -0.7), _paint(colours[j], 0.5))
	for i: int in count + 1:
		_box(Vector3(0.05, 1.9, 0.05), Vector3(6.2 + float(i) * 0.8, 0.95, 0.0), steel)
	_box(Vector3(float(count) * 0.8, 0.05, 0.05), Vector3(middle, 1.92, 0.0), steel)
	_box(Vector3(float(count) * 0.8, 0.05, 0.05), Vector3(middle, 0.38, 0.0), steel)
	# A second sheet behind the first, to look through both.
	_pane(Vector2(0.7, 1.5), Vector3(6.6, 1.15, -1.3), Kind.GREY, 180.0)


func _pane(size: Vector2, at: Vector3, kind: Kind, turn: float) -> GlassMaterial:
	var quad := QuadMesh.new()
	quad.size = size
	var pane := MeshInstance3D.new()
	pane.mesh = quad
	pane.position = at
	pane.rotation_degrees.y = turn
	pane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	pane.sorting_offset = 20.0 # after the falling rain
	var glass: GlassMaterial = GlassMaterial.create(kind, size)
	pane.material_override = glass
	pane.add_to_group(&"glass_demo_pane")
	add_child(pane)
	return glass


func _paint(colour: Color, roughness: float) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = colour
	material.roughness = roughness
	return material


func _glow(colour: Color, energy: float) -> StandardMaterial3D:
	var material: StandardMaterial3D = _paint(Color.BLACK, 0.5)
	material.emission_enabled = true
	material.emission = colour
	material.emission_energy_multiplier = energy
	return material


func _texture(id: String, tile: Vector2, tint: Color = Color.WHITE) -> StandardMaterial3D:
	return GlassDemoSurfaces.load_material(id, tile, tint)


func _box(size: Vector3, at: Vector3, material: Material, origin: Vector3 = Vector3.ZERO, turned: bool = false) -> void:
	_place(GlassDemoSurfaces.box(size, at, origin, turned), at, material)


func _tube(radius: float, height: float, at: Vector3, material: Material) -> void:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	_place(mesh, at, material)


func _ball(radius: float, at: Vector3, material: Material) -> void:
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	_place(mesh, at, material)


func _place(mesh: Mesh, at: Vector3, material: Material) -> void:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = material
	node.position = at
	_building.add_child(node)


# --- Controls --------------------------------------------------------------------------------------------------

func go_to(number: int) -> void:
	var view: Dictionary = VIEWS[number - 1]
	var from: Vector3 = view["from"]
	var at: Vector3 = view["at"]
	camera.look_at_from_position(from, at)
	_yaw = camera.rotation.y
	_pitch = camera.rotation.x
	camera.reset_physics_interpolation()


func set_rain(amount: float) -> void:
	rain.intensity = amount
	fx.precipitation = amount
	_rain_slider.set_value_no_signal(amount)


func set_sky(time: Daytime) -> void:
	sky_time = time
	var top: Color = [Color(0.36, 0.42, 0.50), Color(0.10, 0.14, 0.24), Color(0.006, 0.008, 0.016)][time]
	var horizon: Color = [Color(0.66, 0.70, 0.74), Color(0.34, 0.36, 0.42), Color(0.022, 0.024, 0.034)][time]
	_sky.sky_top_color = top
	_sky.sky_horizon_color = horizon
	_sky.ground_horizon_color = horizon * 0.8
	_sky.ground_bottom_color = top * 0.4
	_sun.light_energy = [0.9, 0.08, 0.01][time]
	_sun.light_color = [Color(1.0, 0.97, 0.92), Color(0.6, 0.7, 1.0), Color(0.6, 0.7, 1.0)][time]
	_environment.fog_light_color = horizon
	_environment.tonemap_exposure = [1.0, 1.5, 1.8][time]
	fx.sky_light = horizon
	for i: int in _lamps.size():
		_lamps[i].visible = time != Daytime.DAY or i == _lamps.size() - 1
	_probe.update_mode = ReflectionProbe.UPDATE_ALWAYS
	await get_tree().create_timer(0.5).timeout
	_probe.update_mode = ReflectionProbe.UPDATE_ONCE


func set_window(kind: Kind) -> void:
	for glass: GlassMaterial in window_glass:
		glass.kind = kind
		glass.tint_strength = _tint_slider.value


func set_wind(index: int) -> void:
	_wind = index
	rain.wind_along = WINDS.values()[index]


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_RIGHT:
		_looking = (event as InputEventMouseButton).pressed
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if _looking else Input.MOUSE_MODE_VISIBLE
	elif event is InputEventMouseMotion and _looking:
		var motion: Vector2 = (event as InputEventMouseMotion).relative
		_yaw -= motion.x * 0.0025
		_pitch = clampf(_pitch - motion.y * 0.0025, -1.5, 1.5)
		camera.rotation = Vector3(_pitch, _yaw, 0.0)
	elif event is InputEventKey and event.is_pressed() and not event.is_echo():
		var key: Key = (event as InputEventKey).keycode
		if key >= KEY_1 and key < KEY_1 + VIEWS.size():
			go_to(key - KEY_1 + 1)
		match key:
			KEY_T:
				set_window(((window_glass[0].kind + 1) % Kind.size()) as Kind)
			KEY_N:
				set_sky(((sky_time + 1) % Daytime.size()) as Daytime)
			KEY_V:
				set_wind((_wind + 1) % WINDS.size())
			KEY_C:
				rain.clear()
			KEY_G:
				rain.quality = GlassRain.Quality.LOW if rain.quality == GlassRain.Quality.HIGH else GlassRain.Quality.HIGH
			KEY_H:
				_hud.visible = not _hud.visible


func _process(delta: float) -> void:
	var step := Vector3(
			float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A)),
			float(Input.is_physical_key_pressed(KEY_E)) - float(Input.is_physical_key_pressed(KEY_Q)),
			float(Input.is_physical_key_pressed(KEY_S)) - float(Input.is_physical_key_pressed(KEY_W)))
	var speed: float = 3.5 if Input.is_physical_key_pressed(KEY_SHIFT) else 0.9
	camera.position += camera.basis * step * speed * delta
	_state.text = "Glass: %s    Wind: %s    Map: %d\nDrops: %d    Running: %d    Simulation: %.2f ms    %d fps" % [
		(Kind.keys()[window_glass[0].kind] as String).capitalize(), WINDS.keys()[_wind], rain.quality,
		rain.drop_count, rain.runner_count, float(rain.step_usec) / 1000.0, int(Engine.get_frames_per_second())]


func _build_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	var panel := PanelContainer.new()
	panel.position = Vector2(16.0, 16.0)
	layer.add_child(panel)
	_hud = panel
	var margin := MarginContainer.new()
	for side: String in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 10)
	panel.add_child(margin)
	var box := VBoxContainer.new()
	margin.add_child(box)
	_state = Label.new()
	box.add_child(_state)
	_rain_slider = _slider(box, "Rain", 0.0, 1.0, set_rain)
	_tint_slider = _slider(box, "Tint strength", 0.0, 3.0, func(value: float) -> void:
		for glass: GlassMaterial in window_glass:
			glass.tint_strength = value)
	_tint_slider.set_value_no_signal(1.0)
	var help := Label.new()
	help.modulate = Color(1.0, 1.0, 1.0, 0.7)
	help.text = "1-6 views   T glass   N day / dusk / night   V wind\nC wipe dry   G map size   H hide   WASD QE, right mouse"
	box.add_child(help)


func _slider(parent: Control, title: String, low: float, high: float, changed: Callable) -> HSlider:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var label := Label.new()
	label.text = title
	label.custom_minimum_size.x = 110.0
	row.add_child(label)
	var slider := HSlider.new()
	slider.min_value = low
	slider.max_value = high
	slider.step = 0.01
	slider.custom_minimum_size.x = 220.0
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.focus_mode = Control.FOCUS_NONE
	slider.value_changed.connect(changed)
	row.add_child(slider)
	return slider
