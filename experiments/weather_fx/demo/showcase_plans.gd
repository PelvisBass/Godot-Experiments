class_name ShowcasePlans
extends RefCounted
## Scripted captures and measurements for the weather showcase, to compare versions with each other.
## Start the scene with `-- shots=<folder> plan=<name>`. The names are in run().

const RAIN: WeatherState.Preset = WeatherState.Preset.RAIN
const SNOW: WeatherState.Preset = WeatherState.Preset.SNOW


static func run_from_command_line(scene: WeatherShowcase) -> void:
	var folder := argument("shots")
	var plan := argument("plan")
	if folder.is_empty() or plan.is_empty():
		return
	scene.hide_panel()
	await run(scene, plan, folder)
	# Sounds still playing at exit would be reported as leaks.
	scene.audio.queue_free()
	await wait(scene, 20)
	scene.get_tree().quit()


## The value of `name=value` on the command line, after `--`.
static func argument(name: String) -> String:
	for text: String in OS.get_cmdline_user_args():
		if text.begins_with(name + "="):
			return text.trim_prefix(name + "=")
	return ""


static func shot(scene: Node, path: String) -> void:
	await RenderingServer.frame_post_draw
	scene.get_viewport().get_texture().get_image().save_png(path)


static func wait(scene: Node, frames: int) -> void:
	for i: int in frames:
		await scene.get_tree().process_frame


static func _seconds(scene: WeatherShowcase, time: float) -> void:
	await scene.get_tree().create_timer(time).timeout


static func _measure(scene: WeatherShowcase, label: String) -> void:
	await wait(scene, 90)
	var view := scene.get_viewport().get_viewport_rid()
	var gpu := 0.0
	var start := Time.get_ticks_usec()
	for i: int in 240:
		await scene.get_tree().process_frame
		gpu += RenderingServer.viewport_get_measured_render_time_gpu(view)
	print("BENCH %-30s frame %.2f ms, main view GPU %.2f ms, VRAM %d MB" % [label, (Time.get_ticks_usec() - start) / 240000.0,
			gpu / 240.0, roundi(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0)])


## Median snow depth on the ground map and how far the deepest print is pressed. Stalls the GPU.
static func _measure_ground(scene: WeatherShowcase) -> Vector2:
	var found: Array[Vector2] = []
	var field := scene.fx.maps.memory.field_rid
	RenderingServer.call_on_render_thread(func() -> void:
		var values := RenderingServer.get_rendering_device().texture_get_data(field, 0).to_float32_array()
		var depths := PackedFloat32Array()
		var pressed := 0.0
		for i: int in range(0, values.size(), 4):
			pressed = maxf(pressed, values[i + 3])
			if i % 148 == 0:
				depths.append(values[i + 2])
		depths.sort()
		@warning_ignore("integer_division")
		found.append(Vector2(depths[depths.size() / 2], pressed)))
	while found.is_empty():
		await scene.get_tree().process_frame
	return found[0]


static func setup(scene: WeatherShowcase, preset: int, time: int, view: int, ground: Array) -> void:
	scene.set_weather(preset, 0.0)
	scene.set_time(time, true)
	scene.set_view(view)
	scene.fx.callv("set_ground", ground)


## The plans. `folder` is where the pictures go.
static func run(scene: WeatherShowcase, plan: String, folder: String) -> void:
	scene.storm.use_weather_provider = false # it only strikes when a plan says so
	match plan:
		"dusk", "day", "night":
			await _stills(scene, folder, plan)
		"white":
			await _white(scene, folder)
		"storm":
			await _storm(scene, folder)
		"motion":
			await _motion(scene, folder)
		"bench":
			await _bench(scene)
		"sound":
			await _sound(scene, folder)
		"overlay":
			await _overlay(scene, folder)
		"edges":
			await _edges(scene, folder)
		"prints":
			await _prints(scene, folder)
		"keep":
			await _keep(scene, folder)
		"tiers":
			await _tiers(scene, folder)
		"wind":
			await _wind(scene, folder)
		"pinned":
			await _pinned(scene, folder)
		"swaps":
			await _swaps(scene)
		"extras":
			await _extras(scene, folder)
		_:
			push_error("There is no plan called " + plan)


## Every view in rain.
static func _stills(scene: WeatherShowcase, folder: String, plan: String) -> void:
	var time := {"day": 0, "dusk": 1, "night": 2}[plan] as int
	for view: int in 6:
		setup(scene, RAIN, time, view, [1.0, 0.9, 0.0])
		await wait(scene, 90 if view == 0 else 45)
		await shot(scene, "%s/%s_%d.png" % [folder, plan, view])


## Every view in snow.
static func _white(scene: WeatherShowcase, folder: String) -> void:
	for view: int in 6:
		setup(scene, SNOW, 1 if view % 2 == 0 else 0, view, [0.0, 0.0, 0.22, 1.0, 0.9])
		await wait(scene, 90 if view == 0 else 45)
		await shot(scene, "%s/white_%d.png" % [folder, view])


## A near strike frame by frame, then sheet lightning.
static func _storm(scene: WeatherShowcase, folder: String) -> void:
	setup(scene, WeatherState.Preset.STORM, 2, 0, [1.0, 1.0, 0.0])
	await wait(scene, 120)
	await shot(scene, folder + "/storm_dark.png")
	scene.storm.strike_at(Vector3(-60.0, 0.0, -420.0), true)
	for i: int in 6:
		await wait(scene, 2)
		await shot(scene, "%s/storm_%d.png" % [folder, i])
	await wait(scene, 60)
	scene.storm.strike_at(Vector3(100.0, 0.0, -1500.0), false)
	await wait(scene, 5)
	await shot(scene, folder + "/storm_sheet.png")


## Snow falls on dry ground, is walked and rolled through, survives quality changes, then melts in rain.
static func _motion(scene: WeatherShowcase, folder: String) -> void:
	var fx := scene.fx
	setup(scene, SNOW, 0, 0, [0.0, 0.0, 0.0])
	fx.time_scale = 60.0
	for i: int in 3:
		await _seconds(scene, 4.0)
		await shot(scene, "%s/motion_a%d_%02dcm.png" % [folder, i, roundi(fx.snow_depth * 100.0)])
	fx.time_scale = 1.0
	for i: int in 150:
		scene.walk(Vector3(-0.012, 0.0, -0.045))
		await wait(scene, 1)
		if i == 60:
			scene.roll_ball()
	await shot(scene, folder + "/motion_b_walk.png")
	scene.camera.position += Vector3(0.6, 1.0, -1.0)
	scene.turn(PI, -0.5)
	await _seconds(scene, 1.0)
	await shot(scene, folder + "/motion_c_prints.png")
	for swap: int in [0, 3, 1, 2]:
		scene.set_quality(swap)
		await wait(scene, 20)
		await shot(scene, "%s/motion_d_tier%d.png" % [folder, swap])
	scene.set_weather(RAIN, 1.0)
	fx.time_scale = 40.0
	for i: int in 3:
		await _seconds(scene, 4.0)
		await shot(scene, "%s/motion_e%d_%02dcm.png" % [folder, i, roundi(fx.snow_depth * 100.0)])


## Frame time and memory of every quality, of the scripts, and of the scene without weather.
static func _bench(scene: WeatherShowcase) -> void:
	var fx := scene.fx
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	for case: Array in [["storm", WeatherState.Preset.STORM, [1.0, 1.0, 0.0]], ["blizzard", WeatherState.Preset.BLIZZARD, [0.0, 0.0, 0.25, 1.0, 1.0]]]:
		for step: int in [0, 1, 2, 3]:
			scene.set_quality(step)
			setup(scene, case[1], 1, 0, case[2])
			await _measure(scene, "%s %s" % [case[0], WeatherQuality.Tier.keys()[step]])
	for id: String in ["fx", "audio", "storm", "lighting", "distant"]:
		var node: Node = scene.get(id)
		var start := Time.get_ticks_usec()
		for i: int in 60:
			node.call("_process", 0.0001)
		print("BENCH script %s %.3f ms" % [id, (Time.get_ticks_usec() - start) / 60000.0])
		await wait(scene, 10)
	for id: String in ["audio", "distant", "storm", "fx"]:
		(scene.get(id) as Node).process_mode = Node.PROCESS_MODE_DISABLED
	for part: Node in fx.find_children("*", "VisualInstance3D", true, false):
		(part as VisualInstance3D).visible = false
	for part: Node in fx.find_children("*", "SubViewport", true, false):
		(part as SubViewport).render_target_update_mode = SubViewport.UPDATE_DISABLED
	await _measure(scene, "same scene without weather")


## Records what the listener would hear: light rain, an open storm with a near strike, under a roof, snow.
static func _sound(scene: WeatherShowcase, folder: String) -> void:
	var recorder := AudioEffectRecord.new()
	AudioServer.add_bus_effect(0, recorder)
	for part: Array in [["light_rain", WeatherState.Preset.RAIN, 0], ["storm", WeatherState.Preset.STORM, 0], ["roof", WeatherState.Preset.STORM, 3], ["snow", SNOW, 0]]:
		setup(scene, part[1], 2, part[2], [1.0, 1.0, 0.0])
		await _seconds(scene, 3.0)
		recorder.set_recording_active(true)
		if part[0] == "storm":
			scene.storm.strike_at(scene.camera.global_position + Vector3(120.0, 0.0, -300.0), true)
		await _seconds(scene, 6.0)
		recorder.set_recording_active(false)
		recorder.get_recording().save_to_wav("%s/sound_%s.wav" % [folder, part[0]])
		print("SOUND %s shelter %.2f enclosure %.2f surfaces %s" % [part[0], scene.audio.shelter, scene.audio.enclosure, scene.audio.surfaces_heard()])


## Materials that are not converted, with add_overlay().
static func _overlay(scene: WeatherShowcase, folder: String) -> void:
	var fx := scene.fx
	setup(scene, RAIN, 0, 2, [1.0, 1.0, 0.0])
	var things := Node3D.new()
	scene.add_child(things)
	for i: int in 3:
		var thing := MeshInstance3D.new()
		var shape: PrimitiveMesh = BoxMesh.new()
		if i == 1:
			shape = SphereMesh.new()
		thing.mesh = shape
		var paint := StandardMaterial3D.new()
		paint.albedo_color = [Color.INDIAN_RED, Color.STEEL_BLUE, Color.DARK_KHAKI][i]
		thing.material_override = paint
		thing.position = Vector3(-0.6 + i * 1.4, 0.45, -2.4)
		things.add_child(thing)
	await wait(scene, 40)
	await shot(scene, folder + "/overlay_off.png")
	fx.add_overlay(things)
	await wait(scene, 40)
	await shot(scene, folder + "/overlay_rain.png")
	setup(scene, SNOW, 0, 2, [0.0, 0.0, 0.08])
	await wait(scene, 60)
	await shot(scene, folder + "/overlay_snow.png")


## Still camera, wind that turns: nothing that lies on the ground may move.
static func _edges(scene: WeatherShowcase, folder: String) -> void:
	var fx := scene.fx
	var looks: Array[Array] = [["gate", Vector3(1.5, 1.8, -13.6), Vector3(-3.0, 0.2, -18.5), 0.22], ["thin", Vector3(-1.0, 1.7, 14.0), Vector3(-8.0, 1.0, 1.0), 0.02],
			["shed", Vector3(4.4, 1.8, -1.6), Vector3(10.5, 0.1, -5.0), 0.12]]
	for look: Array in looks:
		setup(scene, SNOW, 0, 0, [0.0, 0.0, look[3], 1.0, 0.6])
		scene.look(look[1], look[2])
		fx.use_wind_provider = false
		fx.use_weather_provider = false
		fx.temperature = -4.0
		fx.precipitation = 0.0
		for i: int in 3:
			fx.wind = [Vector3(2.0, 0.0, 1.0), Vector3(-1.0, 0.0, 4.0), Vector3(4.0, 0.0, -2.0)][i]
			await _seconds(scene, 2.5 if i == 0 else 1.5)
			await shot(scene, "%s/edges_%s_%d.png" % [folder, look[0], i])
	fx.precipitation = 0.6
	fx.use_wind_provider = true
	fx.use_weather_provider = true


## Prints in thin and deep snow, and how they fill.
static func _prints(scene: WeatherShowcase, folder: String) -> void:
	var fx := scene.fx
	for depth: float in [0.03, 0.07, 0.12, 0.25]:
		setup(scene, SNOW, 0, 0, [0.0, 0.0, depth, 1.0, 0.6])
		scene.look(Vector3(0.0, 1.7, 9.0), Vector3(0.0, 0.0, 6.4))
		await wait(scene, 40)
		for i: int in 5:
			var foot := Vector3(-0.15 if i % 2 == 0 else 0.15, 0.03, 7.6 - i * 0.62)
			fx.press_snow(foot, foot + Vector3(0.0, 0.0, -0.2), 0.12)
		await wait(scene, 20)
		await shot(scene, "%s/prints_%02d.png" % [folder, roundi(depth * 100.0)])
	# The map has to grow as fast as open ground does, also when the snow is deep.
	for i: int in 4:
		var now := await _measure_ground(scene)
		print("after %d s: map %.4f m, open ground %.4f m, print %.3f" % [i * 10, now.x, fx.snow_depth, now.y])
		if i < 3:
			await _seconds(scene, 10.0)
	await shot(scene, folder + "/prints_25_later30s.png")


## Prints and depth have to survive every change of quality.
static func _keep(scene: WeatherShowcase, folder: String) -> void:
	var fx := scene.fx
	setup(scene, SNOW, 0, 0, [0.0, 0.0, 0.12, 1.0, 0.6])
	for i: int in 110:
		scene.walk(Vector3(-0.012, 0.0, -0.045))
		await wait(scene, 1)
	scene.turn(PI, -0.45)
	await wait(scene, 30)
	var number := 0
	for step: int in [2, 0, 1, 3, 2]:
		number += 1
		scene.set_quality(step)
		for i: int in 5:
			await wait(scene, 1)
			if i > 0 and i < 4 and step == 0:
				await shot(scene, "%s/keep_flash%d.png" % [folder, i])
		await wait(scene, 60)
		var now := await _measure_ground(scene)
		print("%s map %.4f m, open ground %.4f m, print %.3f" % [WeatherQuality.Tier.keys()[step], now.x, fx.snow_depth, now.y])
		await shot(scene, "%s/keep_%d_%s_%02dcm.png" % [folder, number, WeatherQuality.Tier.keys()[step], roundi(fx.snow_depth * 100.0)])


## The same places at every quality.
static func _tiers(scene: WeatherShowcase, folder: String) -> void:
	var fx := scene.fx
	fx.use_wind_provider = false
	fx.wind = Vector3(1.6, 0.0, 0.9)
	setup(scene, SNOW, 0, 0, [0.0, 0.0, 0.2, 1.0, 0.6])
	await _seconds(scene, 12.0) # or the levels would be compared under different winds
	for step: int in [3, 2, 1, 0]:
		scene.set_quality(step)
		setup(scene, SNOW, 0, 0, [0.0, 0.0, 0.2, 1.0, 0.6])
		scene.look(Vector3(1.5, 1.8, -13.6), Vector3(-3.0, 0.2, -18.5))
		await _seconds(scene, 2.0)
		await shot(scene, "%s/tiers_gate_%d.png" % [folder, step])
	fx.use_wind_provider = true
	for step: int in 4:
		scene.set_quality(step)
		setup(scene, WeatherState.Preset.BLIZZARD, 0, 0, [0.0, 0.0, 0.02, 1.0, 0.6])
		await _seconds(scene, 2.5)
		await shot(scene, "%s/tiers_house_%d.png" % [folder, step])


## Blowing snow, during and after a snowfall.
static func _wind(scene: WeatherShowcase, folder: String) -> void:
	var fx := scene.fx
	for part: Array in [["snow", SNOW, 0, 0], ["blizzard", WeatherState.Preset.BLIZZARD, 0, 0], ["dusk", WeatherState.Preset.BLIZZARD, 1, 4]]:
		setup(scene, part[1], part[2], part[3], [0.0, 0.0, 0.15, 1.0, 0.8])
		await _seconds(scene, 3.0)
		for i: int in 2:
			await shot(scene, "%s/wind_%s_%d.png" % [folder, part[0], i])
			await wait(scene, 12)
	# After the snowfall: only the wind is left.
	fx.use_weather_provider = false
	fx.use_wind_provider = false
	fx.precipitation = 0.0
	fx.temperature = -4.0
	scene.set_time(0, true)
	scene.set_view(2)
	for speed: float in [2.5, 6.0, 11.0]:
		fx.wind = Vector3(speed, 0.0, speed * 0.3)
		await _seconds(scene, 4.0)
		await shot(scene, "%s/wind_after_%d.png" % [folder, roundi(speed)])


## The clock stands still and the camera moves sideways: splashes have to stay on their stones.
static func _pinned(scene: WeatherShowcase, folder: String) -> void:
	var fx := scene.fx
	setup(scene, RAIN, 0, 0, [1.0, 0.0, 0.0])
	for id: String in ["drops", "tufts", "curtains"]:
		fx.falling.material_of(id).set_shader_parameter("opacity", 0.0)
	await _seconds(scene, 3.0)
	fx.use_wind_provider = false
	for part: Array in [["down", -1.45, 0.0], ["ahead", -0.5, 0.0], ["jump", -1.45, 0.5]]:
		for i: int in 3:
			scene.camera.position = Vector3(0.4 * i * (0.0 if part[2] > 0.0 else 1.0), 1.7 + float(part[2]) * i, 9.0)
			scene.turn(0.0, part[1])
			for shown: float in [0.75, 0.0]:
				fx.falling.material_of("splashes").set_shader_parameter("opacity", shown)
				for frame: int in 8:
					fx.clock = 100.0
					await scene.get_tree().process_frame
				await shot(scene, "%s/pinned_%s_%d_%s.png" % [folder, part[0], i, "on" if shown > 0.0 else "off"])
				fx.clock = 100.0


## Memory has to come back after every change of quality.
static func _swaps(scene: WeatherShowcase) -> void:
	setup(scene, SNOW, 1, 0, [0.0, 0.0, 0.2])
	for i: int in 5:
		for step: int in [0, 3]:
			scene.set_quality(step)
			await wait(scene, 60)
			print("SWAP %d tier %d VRAM %d MB, textures %d MB, buffers %d MB" % [i, step, roundi(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0),
					roundi(Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0), roundi(Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED) / 1048576.0)])


## Hail, rainbow, blizzard and a clear day.
static func _extras(scene: WeatherShowcase, folder: String) -> void:
	setup(scene, WeatherState.Preset.HAILSTORM, 0, 2, [0.8, 0.5, 0.0])
	await wait(scene, 90)
	await shot(scene, folder + "/extra_hail.png")
	setup(scene, WeatherState.Preset.THUNDERHEADS, 0, 4, [0.7, 0.6, 0.0])
	scene.distant.rainbow_override = 1.0
	scene.sun.rotation_degrees.x = -12.0
	scene.look(Vector3(2.6, 1.8, -11.0), Vector3(-6.0, 9.5, 20.0))
	await wait(scene, 320)
	await shot(scene, folder + "/extra_rainbow.png")
	scene.sun.rotation_degrees.x = -34.0
	scene.distant.rainbow_override = -1.0
	setup(scene, WeatherState.Preset.BLIZZARD, 0, 0, [0.0, 0.0, 0.3, 1.0, 1.0])
	await wait(scene, 120)
	await shot(scene, folder + "/extra_blizzard.png")
	setup(scene, WeatherState.Preset.CLEAR, 0, 0, [0.0, 0.0, 0.0])
	await wait(scene, 90)
	await shot(scene, folder + "/extra_clear.png")
