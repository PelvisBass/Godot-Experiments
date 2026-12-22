extends Node3D
## One WeatherSystem drives clouds, grass, trees, rain and light in a small valley.
##
## Right mouse and WASD/QE fly, Shift faster. 1-4 views, F1-F7, 8, 9 and 0 weather, X shockwave, V whirlwind, H panel.

const TREES: String = "res://experiments/vegetation_grass/demo/assets/trees/"
const GROUND_SHADER: String = "res://experiments/vegetation_grass/system/shaders/meadow_terrain.gdshader"
const HALF_SIZE: float = 260.0
const TREE_COUNT: int = 3500
const BLEND_SECONDS: float = 8.0

const VIEWS: Array[Array] = [
	[Vector3(-3.0, 3.4, 13.0), Vector3(8.0, 8.0, -40.0)],
	[Vector3(3.5, 1.6, 9.0), Vector3(-2.0, 2.4, -6.0)],
	[Vector3(-60.0, 45.0, 90.0), Vector3(20.0, 12.0, -60.0)],
	[Vector3(-1.0, 7.5, 12.0), Vector3(-13.0, 1.0, -8.0)],
]
const BARN: Vector3 = Vector3(-14.0, 0.0, -10.0)
const BARN_SIZE: Vector3 = Vector3(9.0, 4.6, 6.0)
## One in the open, one that the barn shelters from most winds.
const WINDSOCKS: Array[Vector3] = [Vector3.ZERO, Vector3(-6.0, 0.0, -6.0)]

var weather: WeatherSystem
var wind: GlobalWindField
var terrain_map: VegetationTerrainMap
var camera: Camera3D
var sun: DirectionalLight3D
var environment: Environment
var sky: ProceduralSkyMaterial
var effects: WeatherFX
var windsocks: Array[Array] = []
var whirlwind: WindForceZone
var panel: PanelContainer
var readout: Label
var _preset: int = WeatherState.Preset.FAIR_CUMULUS


func _ready() -> void:
	_build_light()
	weather = WeatherSystem.new()
	weather.initial_preset = _preset as WeatherState.Preset
	add_child(weather)
	wind = GlobalWindField.get_or_create(get_tree())
	add_child(VolumetricClouds.new())

	camera = Camera3D.new()
	camera.far = 60000.0
	add_child(camera)
	set_view(0)

	effects = WeatherFX.get_or_create(get_tree())
	_build_valley()
	_build_barn()
	for place: Vector3 in WINDSOCKS:
		_build_windsock(place)
	whirlwind = WindForceZone.new()
	whirlwind.mode = WindForceZone.ZoneMode.VORTEX_SWIRL
	whirlwind.radius = 10.0
	whirlwind.strength = 16.0
	whirlwind.enabled = false
	add_child(whirlwind)
	_build_panel()
	_plant_forest()


func set_view(index: int) -> void:
	var eye: Vector3 = VIEWS[index][0]
	eye.y += _height(eye.x, eye.z)
	camera.look_at_from_position(eye, VIEWS[index][1])


func set_weather(preset: int, seconds: float = BLEND_SECONDS) -> void:
	_preset = preset
	weather.transition_to_preset(preset as WeatherState.Preset, seconds)


func trigger_shockwave() -> void:
	var ahead := camera.global_position - camera.global_transform.basis.z * 14.0
	wind.trigger_shockwave(Vector3(ahead.x, _height(ahead.x, ahead.z), ahead.z), 26.0)


func toggle_whirlwind() -> void:
	whirlwind.enabled = not whirlwind.enabled
	var ahead := camera.global_position - camera.global_transform.basis.z * 14.0
	whirlwind.global_position = Vector3(ahead.x, _height(ahead.x, ahead.z), ahead.z)


static func _height(x: float, z: float) -> float:
	var r := Vector2(x, z).length()
	var hills := 9.0 * sin(x * 0.017 + 0.4) * cos(z * 0.015 - 0.3) + 4.0 * sin(x * 0.033 - z * 0.027 + 1.2)
	return hills * smoothstep(15.0, 60.0, r) + 22.0 * smoothstep(80.0, 230.0, r)


func _build_light() -> void:
	sky = ProceduralSkyMaterial.new()
	environment = Environment.new()
	environment.background_mode = Environment.BG_SKY
	environment.sky = Sky.new()
	environment.sky.sky_material = sky
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	environment.tonemap_mode = Environment.TONE_MAPPER_AGX
	environment.ssao_enabled = true
	environment.fog_enabled = true
	environment.fog_sky_affect = 0.0
	environment.fog_aerial_perspective = 0.5
	var world := WorldEnvironment.new()
	world.environment = environment
	add_child(world)

	sun = DirectionalLight3D.new()
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 115.0
	sun.directional_shadow_blend_splits = true
	sun.rotation_degrees = Vector3(-38.0, 130.0, 0.0)
	add_child(sun)


func _build_valley() -> void:
	const STEPS: int = 104
	var plane := PlaneMesh.new()
	plane.size = Vector2.ONE * HALF_SIZE * 2.0
	plane.subdivide_width = STEPS - 1
	plane.subdivide_depth = STEPS - 1
	var arrays := plane.get_mesh_arrays()
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var masks := PackedColorArray()
	for i: int in points.size():
		var p := points[i]
		points[i].y = _height(p.x, p.z)
		normals[i] = Vector3(_height(p.x - 1.0, p.z) - _height(p.x + 1.0, p.z), 2.0,
				_height(p.x, p.z - 1.0) - _height(p.x, p.z + 1.0)).normalized()
		masks.append(Color(1.0, 0.5 + 0.35 * sin(p.x * 0.04) * cos(p.z * 0.04), 0.25, 0.0))
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = masks
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var ground := MeshInstance3D.new()
	ground.mesh = mesh
	add_child(ground)

	var corner := Vector2.ONE * -HALF_SIZE
	terrain_map = VegetationTerrainMap.new()
	terrain_map.bake_from_meshes([ground], corner, corner * -2.0, 512)
	terrain_map.carve_exclusion_circles([Vector4(BARN.x, BARN.z, BARN_SIZE.x * 0.4, 1.0)])
	var grass := GrassField.new()
	grass.style_profile = GrassStyleProfile.create_lush_meadow()
	add_child(grass)
	grass.set_terrain_map(terrain_map)
	var trampling := VegetationInteractionField.get_or_create(get_tree())
	trampling.terrain_map = terrain_map
	grass.set_interaction_field(trampling)
	# Snow lies on the ground, not on the tips of the blades.
	_set_layers(grass, Precipitation.FX_LAYER)

	var material := ShaderMaterial.new()
	material.shader = load(GROUND_SHADER)
	material.set_shader_parameter("terrain_biome_tex", terrain_map.biome_texture)
	material.set_shader_parameter("terrain_origin_xz", terrain_map.domain_origin_xz)
	material.set_shader_parameter("terrain_size_xz", terrain_map.domain_size_xz)
	grass.style_profile.apply_to_ground(material)
	ground.material_override = material
	effects.add_overlay(ground, 0.9)

	# The wind learns the hills, so that valleys lie in their shelter.
	const CELLS: int = 512
	var heights := Image.create_empty(CELLS, CELLS, false, Image.FORMAT_RF)
	for z: int in CELLS:
		for x: int in CELLS:
			var at := corner + Vector2(x + 0.5, z + 0.5) * (HALF_SIZE * 2.0 / CELLS)
			heights.set_pixel(x, z, Color(_height(at.x, at.y), 0.0, 0.0))
	wind.set_ground(heights, corner, corner * -2.0)


func _build_barn() -> void:
	var barn := Node3D.new()
	barn.position = BARN + Vector3.UP * _height(BARN.x, BARN.z)
	add_child(barn)
	var wood := StandardMaterial3D.new()
	wood.albedo_color = Color(0.30, 0.21, 0.15)
	wood.roughness = 0.9
	var walls := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(BARN_SIZE.x, 3.4, BARN_SIZE.z)
	box.material = wood
	walls.mesh = box
	walls.position.y = 1.5
	barn.add_child(walls)
	var tiles := StandardMaterial3D.new()
	tiles.albedo_color = Color(0.36, 0.16, 0.11)
	tiles.roughness = 0.8
	var roof := MeshInstance3D.new()
	var prism := PrismMesh.new()
	prism.size = Vector3(BARN_SIZE.z + 0.9, 1.9, BARN_SIZE.x + 0.7)
	prism.material = tiles
	roof.mesh = prism
	roof.position.y = 3.15 + prism.size.y * 0.5
	roof.rotation.y = PI * 0.5
	barn.add_child(roof)
	effects.convert_materials(barn)
	wind.add_ground_box(Transform3D(barn.basis, barn.position), Vector3(BARN_SIZE.x, BARN_SIZE.y * 2.0, BARN_SIZE.z))


## The weather maps look at everything on the other layers.
static func _set_layers(root: Node, layers: int) -> void:
	for node: Node in root.find_children("*", "VisualInstance3D", true, false):
		(node as VisualInstance3D).layers = layers


func _plant_forest() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var places: Array[Array] = [[], []]
	while places[0].size() + places[1].size() < TREE_COUNT:
		var x := rng.randf_range(-HALF_SIZE, HALF_SIZE)
		var z := rng.randf_range(-HALF_SIZE, HALF_SIZE)
		if Vector2(x, z).length() < 45.0 + 18.0 * sin(atan2(z, x) * 3.0):
			continue
		var turned := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * rng.randf_range(0.8, 1.35))
		places[rng.randi() % 2].append(Transform3D(turned, Vector3(x, _height(x, z) - 0.18, z)))
	var forest := TreeForestField.new()
	add_child(forest)
	var names: PackedStringArray = ["coastal_pine", "woodland_oak"]
	for i: int in names.size():
		var scene: PackedScene = load(TREES + names[i] + ".glb")
		var data: OctahedralImpostorData = await OctahedralImpostorBaker.load_or_bake(
				self, scene, names[i] + "_ext", TREES + "baked_impostors")
		var transforms: Array[Transform3D] = []
		transforms.assign(places[i])
		forest.add_species_forest(names[i], scene, data, transforms)
	_set_layers(forest, Precipitation.FX_LAYER)


## Points along GlobalWindField.sample_wind(), so it shows the wind that scripts see next to the
## grass, which reads the texture.
func _build_windsock(place: Vector3) -> void:
	var windsock: Array[MeshInstance3D] = []
	var foot := Vector3(place.x, _height(place.x, place.z), place.z)
	var pole := MeshInstance3D.new()
	var pole_mesh := CylinderMesh.new()
	pole_mesh.top_radius = 0.03
	pole_mesh.bottom_radius = 0.045
	pole_mesh.height = 4.0
	pole.mesh = pole_mesh
	pole.position = foot + Vector3.UP * 2.0
	add_child(pole)
	for i: int in 6:
		var ring := CylinderMesh.new()
		ring.bottom_radius = 0.24 - i * 0.025
		ring.top_radius = ring.bottom_radius - 0.025
		ring.height = 0.36
		ring.cap_top = false
		ring.cap_bottom = false
		var cloth := StandardMaterial3D.new()
		cloth.albedo_color = Color(0.85, 0.24, 0.08) if i % 2 == 0 else Color(0.9, 0.88, 0.82)
		cloth.cull_mode = BaseMaterial3D.CULL_DISABLED
		ring.material = cloth
		var segment := MeshInstance3D.new()
		segment.mesh = ring
		add_child(segment)
		windsock.append(segment)
	windsocks.append(windsock)


func _update_windsock(windsock: Array, place: Vector3, delta: float) -> void:
	var joint := Vector3(place.x, _height(place.x, place.z) + 3.95, place.z)
	for i: int in windsock.size():
		var air := wind.sample_wind(joint)
		# Cloth weight against drag: it hangs in still air and is level at about 8 m/s.
		var pull := (air * air.length() * 0.09 + Vector3.DOWN * (1.0 + 0.25 * i)).normalized()
		var segment: MeshInstance3D = windsock[i]
		var axis := segment.basis.y.slerp(pull, 1.0 - exp(-delta * (9.0 - i)))
		var side := axis.cross(Vector3.RIGHT if absf(axis.x) < 0.9 else Vector3.BACK).normalized()
		segment.transform = Transform3D(Basis(side, axis, side.cross(axis)), joint + axis * 0.18)
		joint += axis * 0.36


func _process(delta: float) -> void:
	_fly(delta)
	for i: int in WINDSOCKS.size():
		_update_windsock(windsocks[i], WINDSOCKS[i], delta)
	_follow_weather()
	var here := wind.sample_wind(camera.global_position)
	readout.text = "FPS %d\nWind here %.1f m/s, at 1500 m %.1f m/s\nWeather: %s%s" % [
			Engine.get_frames_per_second(), here.length(), wind.get_mean_wind(1500.0).length(),
			str(WeatherState.Preset.keys()[_preset]).capitalize(), " (blending)" if weather.is_transitioning() else ""]


func _follow_weather() -> void:
	var now := weather.current
	var cover := maxf(now.cloud_coverage * now.cloud_coverage, now.precipitation)
	sun.light_energy = 2.0 * now.sun_strength
	sun.light_specular = pow(1.0 - cover, 2.0) # no sharp sun in wet ground under a closed deck
	var grey := Color(0.5, 0.54, 0.59) * lerpf(1.0, 0.55, now.precipitation)
	# Under a closed cover the light comes from the whole sky, and the eye adapts.
	environment.ambient_light_energy = lerpf(1.1, 4.0, cover)
	environment.tonemap_exposure = lerpf(1.15, 1.9, cover)
	sky.sky_top_color = Color(0.22, 0.42, 0.78).lerp(grey, cover)
	sky.sky_horizon_color = Color(0.62, 0.72, 0.85).lerp(grey, cover)
	sky.ground_horizon_color = sky.sky_horizon_color
	sky.ground_bottom_color = sky.sky_horizon_color # seen past the edge of the terrain
	environment.fog_light_color = sky.sky_horizon_color
	environment.fog_density = 0.0006 * now.haze * (1.0 + now.precipitation)

	effects.sky_light = sky.sky_horizon_color * 0.45


func _fly(delta: float) -> void:
	if not Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		return
	var move := Vector3(
			float(Input.is_key_pressed(KEY_D)) - float(Input.is_key_pressed(KEY_A)),
			float(Input.is_key_pressed(KEY_E)) - float(Input.is_key_pressed(KEY_Q)),
			float(Input.is_key_pressed(KEY_S)) - float(Input.is_key_pressed(KEY_W)))
	var speed := 40.0 if Input.is_key_pressed(KEY_SHIFT) else 9.0
	camera.global_position += camera.global_basis * move.limit_length() * speed * delta
	var floor_height := _height(camera.global_position.x, camera.global_position.z) + 0.4
	camera.global_position.y = maxf(camera.global_position.y, floor_height)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		var turn := (event as InputEventMouseMotion).relative * 0.003
		camera.rotation = Vector3(clampf(camera.rotation.x - turn.y, -1.5, 1.5), camera.rotation.y - turn.x, 0.0)
	elif event is InputEventKey and event.is_pressed() and not event.is_echo():
		var key := (event as InputEventKey).keycode
		if key >= KEY_1 and key <= KEY_4:
			set_view(key - KEY_1)
		elif key >= KEY_F1 and key <= KEY_F7:
			set_weather(key - KEY_F1)
		elif key in [KEY_8, KEY_9, KEY_0]: # the editor keeps F8 and F9 of a running game for itself
			set_weather(posmod(key - KEY_1, 10))
		elif key == KEY_X:
			trigger_shockwave()
		elif key == KEY_V:
			toggle_whirlwind()
		elif key == KEY_H:
			panel.visible = not panel.visible


func _build_panel() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	panel = PanelContainer.new()
	panel.position = Vector2(16.0, 16.0)
	var back := StyleBoxFlat.new()
	back.bg_color = Color(0.05, 0.07, 0.1, 0.72)
	back.set_corner_radius_all(8)
	back.set_content_margin_all(12)
	panel.add_theme_stylebox_override("panel", back)
	layer.add_child(panel)
	var column := VBoxContainer.new()
	panel.add_child(column)
	readout = Label.new()
	column.add_child(readout)
	var grid := GridContainer.new()
	grid.columns = 2
	column.add_child(grid)
	for i: int in WeatherState.Preset.size():
		_add_button(grid, "%s  %s" % ["F%d" % (i + 1) if i < 7 else str((i + 1) % 10), str(WeatherState.Preset.keys()[i]).capitalize()], set_weather.bind(i))
	_add_button(grid, "X  Shockwave", trigger_shockwave)
	_add_button(grid, "V  Whirlwind", toggle_whirlwind)
	var help := Label.new()
	help.text = "1-4 views, right mouse and WASD fly, H panel"
	column.add_child(help)


func _add_button(parent: Control, text: String, action: Callable) -> void:
	var button := Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_NONE
	button.pressed.connect(action)
	parent.add_child(button)
