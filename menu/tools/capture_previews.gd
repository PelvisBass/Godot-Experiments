extends SceneTree
## Photographs every demo for the menu: a clean picture and a depth map for each.
##
##   godot --path . --resolution 3200x1350 -s res://menu/tools/capture_previews.gd -- [out=<folder>] [only=<id>,<id>]
##
## Writes <id>.png and <id>_depth.png. pack_previews.py turns them into the files the menu loads.

const DEPTH_SHADER: String = "shader_type spatial;
render_mode unshaded, fog_disabled, cull_disabled, depth_test_disabled, depth_draw_never, shadows_disabled;
uniform sampler2D depth_texture : hint_depth_texture, repeat_disable, filter_nearest;
uniform float half_distance = 10.0;
void vertex() { POSITION = vec4(VERTEX.xy, 1.0, 1.0); }
void fragment() {
	vec4 view = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, texture(depth_texture, SCREEN_UV).r, 1.0);
	float away = max(-view.z / view.w, 0.0);
	ALBEDO = vec3(half_distance / (half_distance + away));
}"

## Scene, seconds to run before the picture, and the distance that ends up mid-grey in the depth map.
const SHOTS: Dictionary[String, Array] = {
	"strand_hair": ["strand_hair/demo/strand_hair_demo", 5.0, 1.2],
	"coastal_cove": ["fluid_water/demo/coastal_cove_demo", 9.0, 18.0],
	"waterfall_flume": ["fluid_water/demo/waterfall_flume_demo", 8.0, 5.0],
	"lab_tank": ["fluid_water/demo/lab_tank_demo", 6.0, 5.0],
	"bottle_liquid": ["bottle_liquid/demo/bottle_liquid_demo", 5.0, 1.0],
	"grass": ["vegetation_grass/demo/grass_demo", 5.0, 8.0],
	"forest": ["vegetation_grass/demo/forest_impostor_demo", 8.0, 40.0],
	"weather_fx": ["weather_fx/demo/weather_showcase", 14.0, 9.0],
	"weather": ["weather/demo/weather_demo", 8.0, 20.0],
	"clouds": ["volumetric_clouds/demo/volumetric_clouds_demo", 8.0, 900.0],
	"glass": ["shader_experiments/glass/demo/glass_demo", 14.0, 1.0],
	"retroreflection": ["shader_experiments/retroreflection/demo/retroreflection_demo", 5.0, 5.0],
	"anime": ["anime_shader/demo/anime_demo", 5.0, 3.0],
	"active_ragdoll": ["active_ragdoll/demo/street_reactions_demo", 3.0, 4.0],
}

var _out: String = "user://previews"


func _initialize() -> void:
	_run()


func _run() -> void:
	var wanted: PackedStringArray = PackedStringArray(SHOTS.keys())
	for argument: String in OS.get_cmdline_user_args():
		if argument.begins_with("out="):
			_out = argument.trim_prefix("out=")
		elif argument.begins_with("only="):
			wanted = argument.trim_prefix("only=").split(",")
	DirAccess.make_dir_recursive_absolute(_out)
	await process_frame
	for id: String in wanted:
		await _photograph(id)
	quit()


func _photograph(id: String) -> void:
	var shot: Array = SHOTS[id]
	change_scene_to_file("res://experiments/%s.tscn" % shot[0])
	await create_timer(1.5).timeout
	var scene: Node = current_scene
	await _pose(id, scene)
	for layer: Node in root.find_children("*", "CanvasLayer", true, false):
		(layer as CanvasLayer).visible = false
	for label: Node in root.find_children("*", "Label3D", true, false):
		(label as Label3D).visible = false
	await create_timer(shot[1]).timeout
	await _last_moment(id, scene)
	await _save(id)

	var quad: MeshInstance3D = MeshInstance3D.new()
	var mesh: QuadMesh = QuadMesh.new()
	mesh.size = Vector2(2.0, 2.0)
	quad.mesh = mesh
	quad.extra_cull_margin = 16384.0
	var shader: Shader = Shader.new()
	shader.code = DEPTH_SHADER
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = shader
	material.render_priority = 127
	material.set_shader_parameter(&"half_distance", shot[2])
	quad.material_override = material
	quad.layers = 0xFFFFF
	root.get_camera_3d().add_child(quad)
	quad.position = Vector3(0.0, 0.0, -1.0)
	paused = true
	await _save(id + "_depth")
	paused = false
	print("captured ", id)


func _save(file: String) -> void:
	for i: int in 4:
		await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(_out.path_join(file + ".png"))


## Puts the demo into its most telling state, with the subject right of the middle: the menu's text is on the left.
func _pose(id: String, scene: Node) -> void:
	match id:
		"strand_hair":
			scene.call("_set_camera_view", Vector3(-0.17, 1.47, 0.0), 0.42, -0.03, 0.86)
		"coastal_cove":
			scene.set("_cam_target", Vector3(-3.0, 0.8, 2.5))
			scene.set("_cam_yaw", 0.8)
			scene.set("_cam_pitch", -0.26)
			scene.set("_cam_dist", 21.0)
			scene.call("_update_camera_transform")
		"waterfall_flume":
			scene.set("_cam_target", Vector3(-1.2, 0.95, 0.9))
			scene.set("_cam_yaw", 0.8)
			scene.set("_cam_pitch", -0.34)
			scene.set("_cam_dist", 6.4)
			scene.call("_update_camera_transform")
		"lab_tank":
			scene.set("_cam_target", Vector3(-0.6, 0.45, -0.8))
			scene.set("_cam_yaw", -0.62)
			scene.set("_cam_pitch", -0.3)
			scene.set("_cam_dist", 6.0)
			scene.call("_update_camera_transform")
		"bottle_liquid":
			scene.call("_set_lineup_camera", true)
			scene.set("_cam_target", Vector3(-0.12, 0.13, -0.08))
			scene.set("_cam_dist", 0.95)
			scene.call("_update_camera_transform")
		"anime":
			scene.call("show_only", 0) # nobody private in the menu's picture
			scene.call("set_mood", 3, true)
			(scene.get("camera") as Camera3D).fov = 36.0
			scene.call("look", Vector3(-1.95, 1.3, 2.75), Vector3(-1.12, 1.45, 0.0))
		"weather_fx":
			scene.call("set_weather", WeatherState.Preset.STORM, 1.0)
		"forest":
			_place(scene, Vector3(-6.0, 27.0, 46.0), Vector3(-6.0, 8.0, -20.0))
		"grass":
			_turn(scene, 0.16)
		"clouds":
			scene.call("set_bookmark", 4)
		"glass":
			scene.call("go_to", 2)
			_place(scene, Vector3(0.03, 1.62, 0.25), Vector3(0.02, 1.58, 0.0))
			scene.call("set_rain", 0.8)
		"retroreflection":
			scene.call("go_to", 6)
			scene.set("_foot", scene.call("rainbow_spot", 70.0, 2.3))
			var sign_at: Vector3 = scene.get("SPEED_SIGN")
			scene.call("_look_at_point", sign_at)
			scene.call("_apply_state")
			_shift_picture(0.42) # turning away would take the flashlight off the sign


func _last_moment(id: String, scene: Node) -> void:
	match id:
		"active_ragdoll":
			(scene.get("overlay") as Node3D).visible = false
			scene.call("play_station", 4)
			await create_timer(1.98).timeout
		"weather_fx":
			(scene.get("storm") as Node).call("strike")
			await create_timer(0.12).timeout


func _place(scene: Node, from: Vector3, at: Vector3) -> void:
	var camera: Camera3D = scene.get("camera")
	camera.look_at_from_position(from, at)
	_turn(scene, 0.0)


## Demos that let the visitor look around keep the angles themselves.
func _turn(scene: Node, by: float) -> void:
	var camera: Camera3D = scene.get("camera")
	camera.rotation.y += by
	scene.set("_yaw", camera.rotation.y)
	scene.set("_pitch", camera.rotation.x)


## Moves the picture sideways, by a share of its height, without turning the camera.
func _shift_picture(by: float) -> void:
	var camera: Camera3D = root.get_camera_3d()
	var height: float = 2.0 * camera.near * tan(deg_to_rad(camera.fov) * 0.5)
	camera.set_frustum(height, Vector2(-by * height, 0.0), camera.near, camera.far)
