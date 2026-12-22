extends Node3D
## Test yard for WeatherFX: a roof on posts, a room with a doorway, a bridge, stairs, a wall, a ball.
## From the command line, after `--`: shots=<folder> plan=<name> runs a capture plan and quits.

var fx: WeatherFX
var camera: Camera3D
var sun: DirectionalLight3D
var environment: Environment
var ball: MeshInstance3D


func _ready() -> void:
	environment = Environment.new()
	environment.background_mode = Environment.BG_SKY
	environment.sky = Sky.new()
	var sky := ProceduralSkyMaterial.new()
	sky.sky_top_color = Color(0.36, 0.42, 0.5)
	sky.sky_horizon_color = Color(0.6, 0.65, 0.7)
	sky.ground_horizon_color = sky.sky_horizon_color
	sky.ground_bottom_color = Color(0.3, 0.32, 0.34)
	environment.sky.sky_material = sky
	environment.tonemap_mode = Environment.TONE_MAPPER_AGX
	environment.ssao_enabled = true
	environment.ssr_enabled = true
	var world := WorldEnvironment.new()
	world.environment = environment
	add_child(world)
	sun = DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40.0, 145.0, 0.0)
	sun.light_energy = 0.7
	sun.shadow_enabled = true
	add_child(sun)
	camera = Camera3D.new()
	camera.fov = 65.0
	add_child(camera)
	_build_yard()
	fx = WeatherFX.new()
	add_child(fx)
	fx.convert_materials(self)
	look(Vector3(1.5, 3.9, 12.5), Vector3(0.3, 0.6, 0.0))
	var folder := ShowcasePlans.argument("shots")
	if not folder.is_empty():
		await GreyboxPlans.run(self, ShowcasePlans.argument("plan"), folder)
		get_tree().quit()


func look(from: Vector3, at: Vector3) -> void:
	camera.look_at_from_position(from, at)


func block(centre: Vector3, extents: Vector3, colour: Color, turn: Vector3 = Vector3.ZERO, rough: float = 0.85) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = extents
	node.mesh = mesh
	var material := StandardMaterial3D.new()
	material.albedo_color = colour
	material.roughness = rough
	node.material_override = material
	node.position = centre
	node.rotation_degrees = turn
	add_child(node)
	return node


func _build_yard() -> void:
	var stone := Color(0.42, 0.41, 0.39)
	var wood := Color(0.42, 0.29, 0.19)
	var plaster := Color(0.66, 0.6, 0.5)
	block(Vector3(0.0, -0.5, 0.0), Vector3(120.0, 1.0, 120.0), stone)
	# A roof on posts, tilted.
	block(Vector3(-4.0, 3.0, 0.0), Vector3(5.0, 0.14, 5.0), wood, Vector3(0.0, 0.0, 12.0))
	for x: float in [-6.0, -2.0]:
		for z: float in [-2.0, 2.0]:
			block(Vector3(x, 1.35, z), Vector3(0.16, 2.7 + (x + 4.0) * 0.2, 0.16), wood)
	# A room with a doorway.
	block(Vector3(4.0, 1.5, -4.5), Vector3(5.0, 3.0, 0.25), plaster)
	block(Vector3(6.4, 1.5, -2.4), Vector3(0.25, 3.0, 4.0), plaster)
	block(Vector3(1.6, 1.5, -2.4), Vector3(0.25, 3.0, 4.0), plaster)
	block(Vector3(2.5, 1.5, -0.4), Vector3(1.8, 3.0, 0.25), plaster)
	block(Vector3(5.5, 1.5, -0.4), Vector3(1.8, 3.0, 0.25), plaster)
	block(Vector3(4.0, 3.1, -2.4), Vector3(5.6, 0.2, 4.8), wood)
	# A bridge deck and stairs.
	block(Vector3(0.0, 2.6, 7.5), Vector3(14.0, 0.3, 2.4), stone)
	for i: int in 6:
		block(Vector3(8.4 + i * 0.4, 1.0 - i * 0.18, 3.0), Vector3(0.42, 0.18, 2.0), stone)
	block(Vector3(-8.0, 0.4, 5.0), Vector3(1.2, 0.8, 1.2), wood, Vector3(0.0, 25.0, 0.0))
	ball = MeshInstance3D.new()
	var sphere := SphereMesh.new()
	ball.mesh = sphere
	ball.position = Vector3(1.0, 0.5, 3.0)
	var paint := StandardMaterial3D.new()
	paint.albedo_color = Color(0.62, 0.1, 0.07)
	paint.roughness = 0.4
	ball.material_override = paint
	add_child(ball)
