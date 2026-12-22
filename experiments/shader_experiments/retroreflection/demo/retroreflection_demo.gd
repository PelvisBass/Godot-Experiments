class_name RetroreflectionDemo
extends Node3D
## Night road with reflective signs, studs, posts and clothing. Drive past them, walk up with a flashlight, or
## stand in the dark while someone else's headlights are on the sign.

enum View { DRIVER, CHASE, ON_FOOT }

const Face := RetroSignPainter.Face
const Grade := RetroreflectiveMaterial.Grade
const EYE_HEIGHT: float = 1.68
const CHASE_SPREAD: float = 5.0
const GLARE_LIMIT: float = 0.9 # for this scene's exposure
const STOP_SIGN: Vector3 = Vector3(5.6, 2.1, -62.0)
const SPEED_SIGN: Vector3 = Vector3(5.6, 2.2, -28.0)

var _view: View = View.DRIVER
var _camera: Camera3D = null
var _flashlight: SpotLight3D = null
var _car: Node3D = null
var _other_car: Node3D = null
var _moon: DirectionalLight3D = null
var _materials: Array[RetroreflectiveMaterial] = []
var _targets: Array[MeshInstance3D] = []
var _beam_cookie: ImageTexture = null

var _car_speed: float = 0.0
var _yaw: float = 0.0
var _pitch: float = 0.0
var _foot: Vector3 = Vector3(3.0, 0.0, 4.0)
var _looking: bool = false

var _headlights: bool = true
var _high_beam: bool = false
var _flashlight_on: bool = true
var _other_on: bool = false
var _retro_on: bool = true

var _hud: Control = null
var _readout: Label = null
var _state: Label = null


func _ready() -> void:
	_beam_cookie = _make_beam_cookie()
	_build_environment()
	_build_road()
	await _build_signs()
	_build_roadside()
	_car = _build_car(Color(0.10, 0.12, 0.16))
	_other_car = _build_car(Color(0.25, 0.05, 0.05))
	_other_car.position = Vector3(3.6, 0.0, -36.0)
	_camera = Camera3D.new()
	_camera.fov = 60.0
	_camera.near = 0.05
	_camera.far = 600.0
	add_child(_camera)
	_camera.make_current()
	_flashlight = _make_lamp(2.5, 60.0, 17.0, null)
	_camera.add_child(_flashlight)
	_flashlight.position = Vector3(0.20, -0.10, 0.0)
	_build_hud()
	go_to(1)


# --- Scene -----------------------------------------------------------------------------------------------------

func _build_environment() -> void:
	var env := Environment.new()
	var sky_material := ProceduralSkyMaterial.new()
	sky_material.sky_top_color = Color(0.010, 0.014, 0.030)
	sky_material.sky_horizon_color = Color(0.060, 0.062, 0.085)
	sky_material.ground_horizon_color = Color(0.030, 0.032, 0.042)
	sky_material.ground_bottom_color = Color(0.004, 0.004, 0.006)
	sky_material.sky_curve = 0.10
	sky_material.sun_angle_max = 1.0
	sky_material.energy_multiplier = 0.45
	var sky := Sky.new()
	sky.sky_material = sky_material
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.35, 0.45, 0.70)
	env.ambient_light_energy = 0.03
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 3.0
	env.glow_enabled = true
	env.glow_intensity = 0.4
	env.glow_bloom = 0.0
	env.glow_hdr_threshold = 1.0
	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = 0.0025
	env.volumetric_fog_sky_affect = 0.3
	env.volumetric_fog_length = 90.0
	env.volumetric_fog_anisotropy = 0.6
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)

	_moon = DirectionalLight3D.new()
	_moon.light_color = Color(0.55, 0.68, 1.0)
	_moon.light_energy = 0.01
	_moon.rotation_degrees = Vector3(-50.0, 40.0, 0.0)
	add_child(_moon)


func _build_road() -> void:
	var noise := FastNoiseLite.new()
	noise.frequency = 0.08
	noise.fractal_octaves = 5
	var grain := NoiseTexture2D.new()
	grain.noise = noise
	grain.seamless = true
	grain.generate_mipmaps = true
	var ramp := Gradient.new()
	ramp.set_color(0, Color(0.035, 0.035, 0.037))
	ramp.set_color(1, Color(0.105, 0.102, 0.098))
	grain.color_ramp = ramp
	var bumps := NoiseTexture2D.new()
	bumps.noise = noise
	bumps.seamless = true
	bumps.generate_mipmaps = true
	bumps.as_normal_map = true
	bumps.bump_strength = 3.0

	var asphalt := StandardMaterial3D.new()
	asphalt.albedo_texture = grain
	asphalt.normal_enabled = true
	asphalt.normal_texture = bumps
	asphalt.roughness = 0.88
	asphalt.uv1_scale = Vector3(6.0, 180.0, 1.0)
	asphalt.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	_plane(Vector2(9.0, 300.0), Vector3(0.0, 0.0, -110.0), asphalt)

	var grass := asphalt.duplicate() as StandardMaterial3D
	grass.albedo_color = Color(0.75, 1.0, 0.45)
	grass.roughness = 1.0
	grass.uv1_scale = Vector3(30.0, 150.0, 1.0)
	for side: float in [-1.0, 1.0]:
		_plane(Vector2(60.0, 300.0), Vector3(side * 34.5, -0.02, -110.0), grass)

	var white: RetroreflectiveMaterial = _material(Grade.ROAD_PAINT, Color(0.80, 0.80, 0.77))
	var yellow: RetroreflectiveMaterial = _material(Grade.ROAD_PAINT, Color(0.80, 0.50, 0.05))
	for side: float in [-1.0, 1.0]:
		_plane(Vector2(0.12, 300.0), Vector3(side * 3.9, 0.012, -110.0), white)
	for i: int in 25:
		_plane(Vector2(0.12, 3.0), Vector3(0.0, 0.012, 28.0 - float(i) * 12.0), yellow)


func _build_signs() -> void:
	await _sign(Face.SPEED, Vector2(0.75, 0.95), SPEED_SIGN, 0.0, Grade.PRISMATIC_WIDE)
	await _sign(Face.STOP, Vector2(0.9, 0.9), STOP_SIGN, 0.0, Grade.PRISMATIC_WIDE)
	await _sign(Face.CURVE, Vector2(0.9, 0.9), Vector3(5.7, 2.3, -92.0), 45.0, Grade.PRISMATIC_LONG_RANGE)
	await _sign(Face.WORK, Vector2(0.9, 0.9), Vector3(-5.7, 2.2, -48.0), 45.0, Grade.PRISMATIC_WIDE)
	await _sign(Face.GUIDE, Vector2(4.2, 1.7), Vector3(0.6, 6.4, -125.0), 0.0, Grade.PRISMATIC_WIDE, false)
	var steel: StandardMaterial3D = _steel()
	for x: float in [-6.2, 6.2]:
		_box(Vector3(0.25, 7.6, 0.25), Vector3(x, 3.8, -125.4), steel)
	_box(Vector3(12.6, 0.25, 0.25), Vector3(0.0, 7.0, -125.4), steel)
	for i: int in 5:
		await _sign(Face.CHEVRON, Vector2(0.45, 0.6), Vector3(4.9 - float(i) * 1.5, 1.4, -140.0 - float(i) * 3.0), 0.0, Grade.PRISMATIC_WIDE)


func _build_roadside() -> void:
	var post_paint := StandardMaterial3D.new()
	post_paint.albedo_color = Color(0.55, 0.55, 0.53)
	var amber: RetroreflectiveMaterial = _material(Grade.MOULDED_REFLECTOR, Color(1.0, 0.45, 0.02), Vector2(0.07, 0.16))
	var clear: RetroreflectiveMaterial = _material(Grade.MOULDED_REFLECTOR, Color.WHITE, Vector2(0.10, 0.02))
	var amber_stud: RetroreflectiveMaterial = _material(Grade.MOULDED_REFLECTOR, Color(1.0, 0.5, 0.02), Vector2(0.10, 0.02))
	for i: int in 14:
		var z: float = 8.0 - float(i) * 12.0
		for x: float in [-4.7, 4.7]:
			_box(Vector3(0.10, 1.0, 0.05), Vector3(x, 0.5, z), post_paint)
			_quad(Vector2(0.07, 0.16), Vector3(x, 0.85, z + 0.028), amber)
	for i: int in 24:
		var z: float = 10.0 - float(i) * 6.0
		for x: float in [-3.75, 0.0, 3.75]:
			_box(Vector3(0.10, 0.018, 0.09), Vector3(x, 0.009, z), post_paint)
			var stud: MeshInstance3D = _quad(Vector2(0.10, 0.024), Vector3(x, 0.013, z + 0.052), amber_stud if x == 0.0 else clear)
			stud.rotation_degrees.x = -35.0

	_build_trees()
	var rail: StandardMaterial3D = _steel()
	_box(Vector3(0.05, 0.30, 130.0), Vector3(-6.6, 0.62, -95.0), rail)
	for i: int in 33:
		_box(Vector3(0.10, 0.75, 0.10), Vector3(-6.7, 0.37, -30.0 - float(i) * 4.0), rail)

	# Cones and a worker by the road-work sign.
	var orange := StandardMaterial3D.new()
	orange.albedo_color = Color(0.95, 0.20, 0.02)
	orange.roughness = 0.7
	var collar: RetroreflectiveMaterial = _material(Grade.PRISMATIC_WIDE, Color.WHITE, Vector2(0.8, 0.12))
	for i: int in 5:
		var base := Vector3(-4.4 + float(i) * 0.35, 0.0, -50.0 - float(i) * 2.5)
		_cylinder(0.02, 0.16, 0.7, base + Vector3(0.0, 0.35, 0.0), orange)
		_cylinder(0.086, 0.113, 0.12, base + Vector3(0.0, 0.39, 0.0), collar)
	_build_worker(Vector3(-5.0, 0.0, -44.0))


func _build_trees() -> void:
	var needles := StandardMaterial3D.new()
	needles.albedo_color = Color(0.045, 0.075, 0.035)
	needles.roughness = 1.0
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var crown := CylinderMesh.new()
	crown.top_radius = 0.0
	crown.bottom_radius = 0.5
	crown.height = 1.0
	crown.radial_segments = 9
	crown.rings = 1
	var trees := MultiMesh.new()
	trees.transform_format = MultiMesh.TRANSFORM_3D
	trees.mesh = crown
	const TREES: int = 170
	const TIERS: int = 5
	trees.instance_count = TREES * TIERS
	for i: int in TREES:
		var side: float = -1.0 if i % 2 == 0 else 1.0
		var at := Vector3(side * (11.0 + 26.0 * rng.randf() * rng.randf()), 0.0, rng.randf_range(-235.0, 10.0))
		var height: float = rng.randf_range(6.0, 13.0)
		for tier: int in TIERS:
			var t: float = float(tier) / float(TIERS)
			var width: float = height * 0.42 * (1.0 - t * 0.78)
			var turned := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(width, height * 0.36, width))
			trees.set_instance_transform(i * TIERS + tier, Transform3D(turned, at + Vector3(0.0, height * (0.22 + t * 0.70), 0.0)))
	var forest := MultiMeshInstance3D.new()
	forest.multimesh = trees
	forest.material_override = needles
	add_child(forest)


func _build_worker(at: Vector3) -> void:
	var vest := StandardMaterial3D.new()
	vest.albedo_color = Color(0.55, 0.85, 0.05)
	vest.roughness = 0.9
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.05, 0.06, 0.09)
	var skin := StandardMaterial3D.new()
	skin.albedo_color = Color(0.45, 0.30, 0.22)
	var helmet := StandardMaterial3D.new()
	helmet.albedo_color = Color(0.9, 0.9, 0.85)
	helmet.roughness = 0.4
	var tape: RetroreflectiveMaterial = _material(Grade.FABRIC_TAPE, Color(0.62, 0.63, 0.65), Vector2(1.0, 0.05))
	for side: float in [-1.0, 1.0]:
		_cylinder(0.075, 0.065, 0.82, at + Vector3(side * 0.10, 0.41, 0.0), dark)
		_cylinder(0.055, 0.045, 0.60, at + Vector3(side * 0.26, 1.12, 0.0), dark)
		_cylinder(0.077, 0.077, 0.05, at + Vector3(side * 0.10, 0.36, 0.0), tape)
		_quad(Vector2(0.05, 0.50), at + Vector3(side * 0.10, 1.17, 0.192), tape)
	_cylinder(0.19, 0.185, 0.60, at + Vector3(0.0, 1.12, 0.0), vest)
	_cylinder(0.191, 0.191, 0.05, at + Vector3(0.0, 0.98, 0.0), tape)
	var head := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.11
	sphere.height = 0.25
	head.mesh = sphere
	head.material_override = skin
	head.position = at + Vector3(0.0, 1.56, 0.0)
	add_child(head)
	_cylinder(0.10, 0.135, 0.12, at + Vector3(0.0, 1.66, 0.0), helmet)


func _build_car(paint: Color) -> Node3D:
	var car := Node3D.new()
	add_child(car)
	var body := StandardMaterial3D.new()
	body.albedo_color = paint
	body.metallic = 0.4
	body.roughness = 0.3
	var black := StandardMaterial3D.new()
	black.albedo_color = Color(0.01, 0.01, 0.012)
	black.roughness = 0.25
	var red: RetroreflectiveMaterial = _material(Grade.MOULDED_REFLECTOR, Color(0.7, 0.01, 0.01), Vector2(0.35, 0.10))
	_box(Vector3(1.80, 0.55, 4.40), Vector3(0.0, 0.57, 0.0), body, car)
	_box(Vector3(1.50, 0.50, 2.10), Vector3(0.0, 1.08, 0.35), black, car)
	for x: float in [-0.82, 0.82]:
		for z: float in [-1.35, 1.35]:
			var wheel: MeshInstance3D = _cylinder(0.32, 0.32, 0.22, Vector3(x, 0.32, z), black, car)
			wheel.rotation_degrees.z = 90.0
	for x: float in [-0.66, 0.66]:
		_quad(Vector2(0.35, 0.10), Vector3(x, 0.70, 2.203), red, car)
		var tail := StandardMaterial3D.new()
		tail.albedo_color = Color(0.3, 0.0, 0.0)
		tail.emission_enabled = true
		tail.emission = Color(1.0, 0.03, 0.02)
		tail.emission_energy_multiplier = 0.9
		_quad(Vector2(0.35, 0.05), Vector3(x, 0.79, 2.203), tail, car).add_to_group(&"retro_demo_lens")
		var glass := StandardMaterial3D.new()
		glass.emission_enabled = true
		glass.emission = Color(1.0, 0.95, 0.85)
		glass.emission_energy_multiplier = 6.0
		var lens: MeshInstance3D = _quad(Vector2(0.26, 0.12), Vector3(x, 0.66, -2.203), glass, car)
		lens.rotation_degrees.y = 180.0
		lens.add_to_group(&"retro_demo_lens")
		var lamp: SpotLight3D = _make_lamp(90.0, 160.0, 36.0, _beam_cookie)
		lamp.position = Vector3(x, 0.66, -2.24)
		lamp.shadow_enabled = true
		lamp.name = "HeadlightL" if x < 0.0 else "HeadlightR"
		car.add_child(lamp)
	return car


func _make_lamp(energy: float, reach: float, angle: float, cookie: Texture2D) -> SpotLight3D:
	var lamp := SpotLight3D.new()
	lamp.light_color = Color(1.0, 0.95, 0.87)
	lamp.light_energy = energy
	lamp.spot_range = reach
	lamp.spot_attenuation = 2.0 # inverse square
	lamp.spot_angle = angle
	lamp.spot_angle_attenuation = 0.7
	lamp.light_volumetric_fog_energy = 0.6
	if cookie != null:
		lamp.light_projector = cookie
		lamp.shadow_enabled = true
	return lamp


## Low beam: bright just below the horizon, only a few percent above it. Without the cut-off, signs blow out.
func _make_beam_cookie() -> ImageTexture:
	var size: int = 256
	var image := Image.create_empty(size, size, false, Image.FORMAT_RGB8)
	for y: int in size:
		for x: int in size:
			var p := Vector2(float(x) / float(size) * 2.0 - 1.0, float(y) / float(size) * 2.0 - 1.0)
			var below: float = p.y - 0.02 + maxf(p.x, 0.0) * 0.10
			var beam: float = smoothstep(-0.03, 0.05, below) * exp(-maxf(below, 0.0) * 5.0) * exp(-p.x * p.x * 3.0)
			var stray: float = 0.035 * exp(-p.length_squared() * 2.0)
			var value: float = clampf(beam + stray, 0.0, 1.0)
			# The projector is read as sRGB.
			image.set_pixel(x, y, Color(value, value, value).linear_to_srgb())
	return ImageTexture.create_from_image(image)


# --- Building blocks -------------------------------------------------------------------------------------------

func _material(grade: Grade, color: Color, size: Vector2 = Vector2.ONE) -> RetroreflectiveMaterial:
	var material: RetroreflectiveMaterial = RetroreflectiveMaterial.create(grade, color, size)
	material.set_shader_parameter(&"glare_limit", GLARE_LIMIT)
	_materials.append(material)
	return material


func _steel() -> StandardMaterial3D:
	var steel := StandardMaterial3D.new()
	steel.albedo_color = Color(0.42, 0.43, 0.44)
	steel.metallic = 0.6
	steel.roughness = 0.55
	return steel


func _sign(face: Face, size: Vector2, at: Vector3, roll: float, grade: Grade, with_post: bool = true) -> void:
	var painter := RetroSignPainter.new()
	painter.face = face
	painter.size = size / maxf(size.x, size.y) * 1024.0
	var canvas := SubViewport.new()
	canvas.size = Vector2i(painter.size)
	canvas.render_target_update_mode = SubViewport.UPDATE_ONCE
	canvas.msaa_2d = Viewport.MSAA_4X
	canvas.add_child(painter)
	add_child(canvas)
	await RenderingServer.frame_post_draw
	var image: Image = canvas.get_texture().get_image()
	image.generate_mipmaps()
	canvas.queue_free()

	var material: RetroreflectiveMaterial = _material(grade, Color.WHITE, size)
	material.set_shader_parameter(&"albedo_texture", ImageTexture.create_from_image(image))
	var panel := MeshInstance3D.new()
	panel.name = "Sign%s%d" % [Face.keys()[face].capitalize(), _targets.size()]
	panel.mesh = _face_mesh(size, face == Face.STOP)
	panel.material_override = material
	panel.position = at
	panel.rotation_degrees.z = roll
	if roll != 0.0:
		# The lettering stays upright on a diamond, so turn the picture back inside the turned panel.
		var upright: Image = image
		upright.resize(1024, 1024)
		material.set_shader_parameter(&"albedo_texture", ImageTexture.create_from_image(_turn_picture(upright)))
	add_child(panel)
	_targets.append(panel)
	var back := StandardMaterial3D.new()
	back.albedo_color = Color(0.35, 0.36, 0.37)
	back.metallic = 0.5
	back.roughness = 0.6
	back.cull_mode = BaseMaterial3D.CULL_DISABLED
	var plate := MeshInstance3D.new()
	plate.mesh = panel.mesh
	plate.material_override = back
	plate.position = Vector3(0.0, 0.0, -0.004)
	panel.add_child(plate)
	if with_post:
		var height: float = at.y + size.y * 0.3
		_box(Vector3(0.06, height, 0.04), Vector3(at.x, height * 0.5, at.z - 0.03), _steel())


func _turn_picture(source: Image) -> Image:
	var size: int = 512
	var result := Image.create_empty(size, size, false, Image.FORMAT_RGBA8)
	var fill: Color = source.get_pixel(4, 4)
	for y: int in size:
		for x: int in size:
			var p := Vector2(float(x) + 0.5, float(y) + 0.5) / float(size) - Vector2(0.5, 0.5)
			var border: float = 0.5 - maxf(absf(p.x), absf(p.y))
			if border > 0.03 and border < 0.045:
				result.set_pixel(x, y, Color.BLACK)
				continue
			var q: Vector2 = p.rotated(deg_to_rad(-45.0)) * 1.15 + Vector2(0.5, 0.5)
			var inside: bool = q.x > 0.09 and q.x < 0.91 and q.y > 0.09 and q.y < 0.91
			result.set_pixel(x, y, source.get_pixel(int(q.x * 1024.0), int(q.y * 1024.0)) if inside else fill)
	result.generate_mipmaps()
	return result


func _face_mesh(size: Vector2, octagon: bool) -> Mesh:
	if not octagon:
		var quad := QuadMesh.new()
		quad.size = size
		return quad
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var corners: Array[Vector2] = []
	for i: int in 8:
		var angle: float = PI / 8.0 + float(i) * PI / 4.0
		corners.append(Vector2(cos(angle), sin(angle)) * 0.5 / cos(PI / 8.0))
	for i: int in 8:
		for p: Vector2 in [Vector2.ZERO, corners[(i + 1) % 8], corners[i]]:
			tool.set_normal(Vector3.BACK)
			tool.set_uv(Vector2(p.x + 0.5, 0.5 - p.y))
			tool.add_vertex(Vector3(p.x * size.x, p.y * size.y, 0.0))
	tool.generate_tangents()
	return tool.commit()


func _spawn(mesh: Mesh, at: Vector3, material: Material, parent: Node3D) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = material
	node.position = at
	(parent if parent != null else self).add_child(node)
	return node


func _plane(size: Vector2, at: Vector3, material: Material) -> MeshInstance3D:
	var mesh := PlaneMesh.new()
	mesh.size = size
	return _spawn(mesh, at, material, null)


func _quad(size: Vector2, at: Vector3, material: Material, parent: Node3D = null) -> MeshInstance3D:
	var mesh := QuadMesh.new()
	mesh.size = size
	return _spawn(mesh, at, material, parent)


func _box(size: Vector3, at: Vector3, material: Material, parent: Node3D = null) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	return _spawn(mesh, at, material, parent)


func _cylinder(top: float, bottom: float, height: float, at: Vector3, material: Material, parent: Node3D = null) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = top
	mesh.bottom_radius = bottom
	mesh.height = height
	return _spawn(mesh, at, material, parent)


# --- Control ---------------------------------------------------------------------------------------------------

## Bookmarks: 1 driver, 2 chase camera, 3 flashlight, 4 someone else's light, 5 beside their lamp, 6 rainbow.
func go_to(index: int) -> void:
	_car_speed = 0.0
	_car.transform = Transform3D(Basis.IDENTITY, Vector3(1.9, 0.0, 6.0))
	_other_on = false
	_flashlight_on = true
	_headlights = true
	match index:
		1:
			_set_view(View.DRIVER)
		2:
			_set_view(View.CHASE)
		3:
			_stand(Vector3(3.2, 0.0, -52.0), STOP_SIGN)
		4:
			_stand(Vector3(-2.5, 0.0, -44.0), STOP_SIGN)
			_other_on = true
			_flashlight_on = false
		5:
			_stand(Vector3(2.94, 0.0, -38.6), STOP_SIGN)
			_foot.y = 0.92 - EYE_HEIGHT
			_other_on = true
			_flashlight_on = false
		6:
			_stand(rainbow_spot(70.0, 3.2), SPEED_SIGN)
	if index >= 3:
		_headlights = false
	_apply_state()


## Where to stand so that the lamp meets the speed sign at this angle.
func rainbow_spot(entrance_deg: float, distance: float) -> Vector3:
	var angle: float = deg_to_rad(entrance_deg)
	return Vector3(SPEED_SIGN.x - sin(angle) * distance, 0.0, SPEED_SIGN.z + cos(angle) * distance)


func _stand(at: Vector3, target: Vector3) -> void:
	_foot = at
	_look_at_point(target)
	_set_view(View.ON_FOOT)


func _look_at_point(target: Vector3) -> void:
	var to: Vector3 = target - (_foot + Vector3(0.0, EYE_HEIGHT, 0.0))
	_yaw = atan2(-to.x, -to.z)
	_pitch = atan2(to.y, Vector2(to.x, to.z).length())


func _set_view(view: View) -> void:
	_view = view
	if view != View.ON_FOOT:
		_yaw = 0.0
		_pitch = 0.0
	_apply_state()


func _apply_state() -> void:
	_flashlight.visible = _view == View.ON_FOOT and _flashlight_on
	for entry: Array in [[_car, _headlights], [_other_car, _other_on]]:
		var car: Node3D = entry[0]
		for child: Node in car.get_children():
			if child is SpotLight3D:
				(child as SpotLight3D).visible = entry[1]
				(child as SpotLight3D).light_projector = null if _high_beam else _beam_cookie
				(child as SpotLight3D).light_energy = 30.0 if _high_beam else 90.0
			elif child.is_in_group(&"retro_demo_lens"):
				(child as MeshInstance3D).visible = entry[1]
	_other_car.visible = _other_on # parked in the lane, so only there when it is needed
	var spread: float = CHASE_SPREAD if _view == View.CHASE else 1.0
	for material: RetroreflectiveMaterial in _materials:
		material.set_shader_parameter(&"retro_enabled", _retro_on)
		material.set_shader_parameter(&"viewer_spread", spread)
	if _state != null:
		_state.text = "View: %s\nHeadlights: %s   Flashlight: %s\nOther car: %s   Retroreflection: %s" % [
			["Driver", "Chase camera", "On foot"][_view],
			("high beam" if _high_beam else "low beam") if _headlights else "off",
			"on" if _flashlight.visible else "off", "on" if _other_on else "off", "on" if _retro_on else "OFF"]


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_RIGHT:
		_looking = (event as InputEventMouseButton).pressed
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if _looking else Input.MOUSE_MODE_VISIBLE
	elif event is InputEventMouseMotion and _looking:
		var move: Vector2 = (event as InputEventMouseMotion).relative
		_yaw -= move.x * 0.0022
		_pitch = clampf(_pitch - move.y * 0.0022, -1.4, 1.4)
	elif event is InputEventKey and (event as InputEventKey).pressed and not (event as InputEventKey).echo:
		var key: Key = (event as InputEventKey).physical_keycode
		if key >= KEY_1 and key <= KEY_6:
			go_to(int(key - KEY_1) + 1)
			return
		match key:
			KEY_C:
				_set_view(((_view + 1) % View.size()) as View)
				return
			KEY_L:
				_headlights = not _headlights
			KEY_B:
				_high_beam = not _high_beam
			KEY_F:
				_flashlight_on = not _flashlight_on
			KEY_N:
				_other_on = not _other_on
			KEY_R:
				_retro_on = not _retro_on
			KEY_M:
				_moon.light_energy = 1.2 if _moon.light_energy < 0.5 else 0.01
			KEY_H:
				_hud.visible = not _hud.visible
		_apply_state()


func _process(delta: float) -> void:
	if _camera == null or _hud == null:
		return
	var forward: float = float(Input.is_physical_key_pressed(KEY_W)) - float(Input.is_physical_key_pressed(KEY_S))
	var side: float = float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A))
	if _view == View.ON_FOOT:
		var speed: float = 5.0 if Input.is_physical_key_pressed(KEY_SHIFT) else 1.6
		_foot += Basis(Vector3.UP, _yaw) * Vector3(side, 0.0, -forward).limit_length() * speed * delta
		_camera.transform = Transform3D(Basis.from_euler(Vector3(_pitch, _yaw, 0.0)), _foot + Vector3(0.0, EYE_HEIGHT, 0.0))
	else:
		_car_speed = move_toward(_car_speed, forward * 22.0, delta * (6.0 if forward != 0.0 else 9.0))
		_car.rotate_y(-side * clampf(_car_speed * 0.05, -0.6, 0.6) * delta)
		_car.position -= _car.basis.z * _car_speed * delta
		if _car.position.z < -175.0:
			_car.transform = Transform3D(Basis.IDENTITY, Vector3(1.9, 0.0, 6.0))
		var look := Basis.from_euler(Vector3(_pitch, _yaw, 0.0))
		if _view == View.DRIVER:
			_camera.transform = _car.transform * Transform3D(look, Vector3(-0.35, 1.22, -1.15))
		else:
			_camera.transform = _car.transform * Transform3D(look, look * Vector3(0.0, 0.6, 6.0) + Vector3(0.0, 1.5, 0.0))
	_update_readout()


## Angles at the sign nearest to the middle of the screen, for the lamp that lights it best.
func _update_readout() -> void:
	var eye: Vector3 = _camera.global_position
	var ahead: Vector3 = -_camera.global_basis.z
	var best: MeshInstance3D = null
	var best_dot: float = 0.9
	for target: MeshInstance3D in _targets:
		var aligned: float = eye.direction_to(target.global_position).dot(ahead)
		if aligned > best_dot:
			best_dot = aligned
			best = target
	if best == null:
		_readout.text = "Look at a sign to read its angles"
		return
	var lamps: Array[Node3D] = []
	if _flashlight.visible:
		lamps.append(_flashlight)
	for car: Node3D in [_car, _other_car]:
		for child: Node in car.get_children():
			if child is SpotLight3D and (child as SpotLight3D).visible:
				lamps.append(child as Node3D)
	var at: Vector3 = best.global_position
	var smallest: float = 180.0
	var entrance: float = 0.0
	for lamp: Node3D in lamps:
		var angle: float = rad_to_deg((lamp.global_position - at).angle_to(eye - at))
		if angle < smallest:
			smallest = angle
			entrance = rad_to_deg((lamp.global_position - at).angle_to(best.global_basis.z))
	if lamps.is_empty():
		_readout.text = "%.0f m to sign, no lamp on" % eye.distance_to(at)
	else:
		_readout.text = "%.0f m to sign\nEye to lamp, seen from sign: %.2f°\nLamp to sign normal: %.0f°" % [eye.distance_to(at), smallest, entrance]


# --- HUD -------------------------------------------------------------------------------------------------------

func _build_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	var panel := PanelContainer.new()
	panel.position = Vector2(14.0, 14.0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.03, 0.04, 0.06, 0.78)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(12.0)
	panel.add_theme_stylebox_override(&"panel", style)
	layer.add_child(panel)
	_hud = panel
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(300.0, 0.0)
	panel.add_child(box)
	_label(box, "Retroreflection", 18)
	_state = _label(box, "", 13)
	_readout = _label(box, "", 13)
	_readout.add_theme_color_override(&"font_color", Color(1.0, 0.85, 0.45))
	_readout.custom_minimum_size.y = 58.0
	_slider(box, "Brightness", &"brightness", 0.0, 3.0, 1.0)
	_slider(box, "Rainbow", &"dispersion", 0.0, 1.5, 0.35)
	_slider(box, "Dirt", &"dirt", 0.0, 1.0, 0.0)
	_slider(box, "Frost", &"frost", 0.0, 1.0, 0.0)
	_slider(box, "Water", &"wetness", 0.0, 1.0, 0.0)
	_label(box, "1 driver   2 chase   3 flashlight\n4 someone else's light   5 beside their lamp   6 rainbow\nWASD move   Shift run   Right mouse look   C view\nL headlights   B high beam   F flashlight\nN other car   R retroreflection   M moon   H hide", 11)


func _label(parent: Control, text: String, font_size: int) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override(&"font_size", font_size)
	parent.add_child(label)
	return label


func _slider(parent: Control, title: String, parameter: StringName, low: float, high: float, value: float) -> void:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var label: Label = _label(row, title, 12)
	label.custom_minimum_size.x = 80.0
	var slider := HSlider.new()
	slider.focus_mode = Control.FOCUS_NONE
	slider.min_value = low
	slider.max_value = high
	slider.step = 0.01
	slider.value = value
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.value_changed.connect(func(amount: float) -> void:
		for material: RetroreflectiveMaterial in _materials:
			if parameter != &"dispersion" or RetroreflectiveMaterial.GRADES[material.grade][&"dispersion"] > 0.0:
				material.set_shader_parameter(parameter, amount))
	row.add_child(slider)
