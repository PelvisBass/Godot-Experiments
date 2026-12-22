class_name GreyboxPlans
extends RefCounted
## Scripted captures for greybox.gd.


## Saves a GPU map as an image, each channel scaled by `gain` around `middle`.
static func dump(texture: RID, side: int, format: Image.Format, path: String, gain: float, middle: float) -> void:
	RenderingServer.call_on_render_thread(func() -> void:
		var data := RenderingServer.get_rendering_device().texture_get_data(texture, 0)
		var image := Image.create_from_data(side, side, false, format, data)
		image.convert(Image.FORMAT_RGBAF)
		for y: int in side:
			for x: int in side:
				var c := image.get_pixel(x, y) * gain
				image.set_pixel(x, y, Color(c.r + middle, c.g + middle, c.b + middle, 1.0))
		image.save_png(path))


static func lamp(yard: Node3D, at: Vector3) -> void:
	var light := OmniLight3D.new()
	light.position = at
	light.light_color = Color(1.0, 0.72, 0.42)
	light.light_energy = 6.0
	light.omni_range = 14.0
	light.shadow_enabled = true
	yard.add_child(light)


static func run(yard: Node3D, plan: String, folder: String) -> void:
	var fx: WeatherFX = yard.get("fx")
	match plan:
		"rain":
			fx.precipitation = 0.8
			fx.wind = Vector3(3.0, 0.0, 1.5)
			fx.set_ground(1.0, 1.0, 0.0)
			await ShowcasePlans.wait(yard, 60)
			await ShowcasePlans.shot(yard, folder + "/rain_wide.png")
			yard.call("look", Vector3(2.2, 0.9, 4.7), Vector3(0.9, 0.0, 3.1))
			await ShowcasePlans.wait(yard, 40)
			await ShowcasePlans.shot(yard, folder + "/rain_puddle.png")
			yard.call("look", Vector3(-0.5, 1.2, 4.2), Vector3(-4.0, 0.4, 0.0))
			await ShowcasePlans.wait(yard, 40)
			await ShowcasePlans.shot(yard, folder + "/rain_roof.png")
			var memory: GroundMemory = fx.maps.memory
			dump(memory.ripple_rid, GroundMemory.RIPPLE_SIZE, Image.FORMAT_RGBAH, folder + "/map_ripples.png", 0.4, 0.5)
			dump(memory.field_rid, memory.size, Image.FORMAT_RGBAF, folder + "/map_field.png", 1.0, 0.0)
			dump(memory.snow_rid, memory.size, Image.FORMAT_RGBAF, folder + "/map_snow.png", 0.3, 0.0)
			await ShowcasePlans.wait(yard, 3)
		"night":
			fx.precipitation = 0.9
			fx.wind = Vector3(4.0, 0.0, 1.5)
			fx.sky_light = Color(0.03, 0.035, 0.05)
			fx.set_ground(1.0, 1.0, 0.0)
			(yard.get("sun") as Node3D).visible = false
			var environment: Environment = yard.get("environment")
			environment.background_energy_multiplier = 0.05
			environment.glow_enabled = true
			lamp(yard, Vector3(0.0, 3.2, 3.0))
			lamp(yard, Vector3(4.0, 2.4, -2.4))
			await ShowcasePlans.wait(yard, 60)
			await ShowcasePlans.shot(yard, folder + "/night_wide.png")
			yard.call("look", Vector3(3.5, 1.5, 6.5), Vector3(-0.8, 1.3, 1.5))
			await ShowcasePlans.wait(yard, 40)
			await ShowcasePlans.shot(yard, folder + "/night_near.png")
		"snow":
			fx.temperature = -4.0
			fx.precipitation = 0.6
			fx.wind = Vector3(2.0, 0.0, 1.0)
			for depth: float in [0.02, 0.08, 0.25]:
				fx.set_ground(0.0, 0.0, depth, 0.0, depth * 5.0)
				await ShowcasePlans.wait(yard, 50)
				await ShowcasePlans.shot(yard, folder + "/snow_%d.png" % int(depth * 100.0))
			for i: int in 14:
				var x := -2.0 + i * 0.36
				var z := 3.8 + (0.13 if i % 2 == 0 else -0.13)
				fx.press_snow(Vector3(x, 0.02, z), Vector3(x + 0.16, 0.02, z), 0.085)
				await ShowcasePlans.wait(yard, 2)
			yard.call("look", Vector3(2.5, 1.1, 6.0), Vector3(-0.5, 0.1, 3.0))
			await ShowcasePlans.wait(yard, 30)
			await ShowcasePlans.shot(yard, folder + "/snow_prints.png")
