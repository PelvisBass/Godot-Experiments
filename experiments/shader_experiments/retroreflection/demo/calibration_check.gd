extends Node3D
## Renders a white panel with one lamp and one camera at known angles, reads the pixels back and compares them
## with published figures and with the ray-traced prism. Results are printed.

const DISTANCE: float = 10.0
const LAMP_ENERGY: float = 0.05

var _view: SubViewport = null
var _camera: Camera3D = null
var _lamp: SpotLight3D = null
var _material: RetroreflectiveMaterial = null


func _ready() -> void:
	# Every reading waits a few frames, so do not wait for the monitor as well.
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	_view = SubViewport.new()
	_view.size = Vector2i(64, 64)
	_view.own_world_3d = true
	_view.use_hdr_2d = true
	_view.use_taa = false
	_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_view)

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color.BLACK
	env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	_view.add_child(world_env)

	_material = RetroreflectiveMaterial.create(RetroreflectiveMaterial.Grade.PRISMATIC_LONG_RANGE)
	_material.set_shader_parameter(&"cell_size", 0.0)
	_material.set_shader_parameter(&"roughness", 1.0)
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	var panel := MeshInstance3D.new()
	panel.mesh = quad
	panel.material_override = _material
	_view.add_child(panel)

	_camera = Camera3D.new()
	_camera.fov = 0.5
	_camera.near = 1.0
	_camera.far = 50.0
	_view.add_child(_camera)
	_lamp = SpotLight3D.new()
	_lamp.spot_range = 1000.0
	_lamp.spot_angle = 20.0
	_lamp.light_energy = LAMP_ENERGY
	_view.add_child(_lamp)
	_camera.make_current()

	await _run()


func _direction(entrance: float, azimuth: float) -> Vector3:
	return Vector3(sin(entrance) * cos(azimuth), sin(entrance) * sin(azimuth), cos(entrance))


## Coefficient of retroreflection, cd/lx/m2, per channel. The matte panel facing the lamp is the reference, since
## its luminance is known: illuminance / PI.
func measure(entrance_deg: float, observation_deg: float, azimuth_deg: float = 0.0) -> Color:
	var azimuth: float = deg_to_rad(azimuth_deg)
	var lamp_dir: Vector3 = _direction(deg_to_rad(entrance_deg), azimuth)
	var view_dir: Vector3 = _direction(deg_to_rad(entrance_deg + observation_deg), azimuth)
	_material.set_shader_parameter(&"retro_enabled", false)
	_place(Vector3.BACK, Vector3.BACK)
	var reference: Color = await _read()
	_place(lamp_dir, view_dir)
	var matte: Color = await _read()
	_material.set_shader_parameter(&"retro_enabled", true)
	var lit: Color = await _read()
	return (lit - matte) / (reference.g * PI) * maxf(view_dir.z, 0.1)


func _place(lamp_dir: Vector3, view_dir: Vector3) -> void:
	_lamp.look_at_from_position(lamp_dir * DISTANCE, Vector3.ZERO)
	_camera.look_at_from_position(view_dir * DISTANCE, Vector3.ZERO)


func _read() -> Color:
	for i: int in 3:
		await RenderingServer.frame_post_draw
	return _view.get_texture().get_image().get_pixel(32, 32)


func _run() -> void:
	print("RETRO entrance observation measured published")
	for row: Array in [[0.0, 0.2, 600.0], [0.0, 0.5, 160.0], [30.0, 0.2, 350.0], [30.0, 0.5, 75.0], [0.0, 1.0, -1.0], [0.0, 3.0, -1.0]]:
		var result: Color = await measure(row[0], row[1])
		print("RETRO %5.1f %5.2f  %8.2f  %s" % [row[0], row[1], result.g, "-" if row[2] < 0.0 else str(row[2])])
	# The ray trace puts 0.45 / 0.55 / 0.65 um at the angles below for a lamp along a prism edge.
	print("RAINBOW lamp angle, viewer angle from lamp (negative: nearer the surface normal), radiance r g b")
	_material.set_shader_parameter(&"dispersion", 1.0)
	for lamp: float in [62.0, 66.0, 70.0]:
		for i: int in 25:
			var observation: float = -10.0 + float(i)
			if lamp + observation > 80.0:
				continue
			var result: Color = await measure(lamp, observation)
			if maxf(result.r, maxf(result.g, result.b)) > 0.5:
				print("RAINBOW %4.0f %6.1f  %7.2f %7.2f %7.2f" % [lamp, observation, result.r, result.g, result.b])
	_material.set_shader_parameter(&"dispersion", 0.35)
	var clean: float = (await measure(0.0, 0.2)).g
	for state: Array in [[&"dirt", 0.25], [&"dirt", 0.5], [&"dirt", 1.0], [&"frost", 0.25], [&"frost", 0.5], [&"frost", 1.0]]:
		_material.set_shader_parameter(state[0], state[1])
		print("WEATHER %s %.2f keeps %.3f" % [state[0], state[1], await _average_return() / clean])
		_material.set_shader_parameter(state[0], 0.0)
	print("CALIBRATION DONE")


## Mean over the whole panel, for effects that vary across it.
func _average_return() -> float:
	_camera.fov = rad_to_deg(2.0 * atan(0.5 / DISTANCE)) * 0.95
	var result: Array[float] = []
	_place(Vector3.BACK, _direction(deg_to_rad(0.2), 0.0))
	for enabled: bool in [false, true]:
		_material.set_shader_parameter(&"retro_enabled", enabled)
		await _read()
		var image: Image = _view.get_texture().get_image()
		var sum: float = 0.0
		for y: int in image.get_height():
			for x: int in image.get_width():
				sum += image.get_pixel(x, y).g
		result.append(sum / float(image.get_width() * image.get_height()))
	_camera.fov = 0.5
	_material.set_shader_parameter(&"retro_enabled", false)
	_place(Vector3.BACK, Vector3.BACK)
	var grime: Array[Variant] = [_material.get_shader_parameter(&"dirt"), _material.get_shader_parameter(&"frost")]
	_material.set_shader_parameter(&"dirt", 0.0)
	_material.set_shader_parameter(&"frost", 0.0)
	var reference: float = (await _read()).g
	_material.set_shader_parameter(&"dirt", grime[0])
	_material.set_shader_parameter(&"frost", grime[1])
	return (result[1] - result[0]) / (reference * PI)
