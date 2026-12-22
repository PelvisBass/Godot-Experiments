extends SceneTree
## Renders a short scenario to a contact sheet, to judge motion without opening the editor.
## godot --path . --fixed-fps 120 --resolution 400x450 -s res://experiments/active_ragdoll/tools/film_strip.gd -- out=/tmp/a.png J=80 deg=90
## Keys: J, deg (push), shot=<segment> (wound), run=<m/s>, box=<m/s> (thrown crate), rail=1, every=<ticks>, count, cam=<radians>, wait=<ticks>
const MODEL: String = "res://experiments/active_ragdoll/demo/assets/universal_mannequin.glb"

func _initialize() -> void:
	create_timer(50.0).timeout.connect(func() -> void: quit(3))
	_run()

func _run() -> void:
	await process_frame
	var o: Dictionary = {"J": 0.0, "deg": 0.0, "shot": -1.0, "run": 0.0, "box": 0.0, "rail": 0.0, "every": 18.0, "count": 12.0, "cam": 0.7, "wait": 150.0, "dist": 3.4}
	var out: String = "strip.png"; var profile := ActiveRagdollProfile.new()
	for a: String in OS.get_cmdline_user_args():
		var kv: PackedStringArray = a.split("=")
		if kv[0] == "out": out = kv[1]
		elif o.has(kv[0]): o[kv[0]] = float(kv[1])
		else: profile.set(kv[0], float(kv[1]))
	Engine.physics_ticks_per_second = 120
	var ground := StaticBody3D.new(); var gs := CollisionShape3D.new(); var box := BoxShape3D.new(); box.size = Vector3(200, 1, 200); gs.shape = box; gs.position.y = -0.5; ground.add_child(gs)
	ground.physics_material_override = PhysicsMaterial.new(); ground.physics_material_override.friction = 0.9
	var plane := MeshInstance3D.new(); var pm := PlaneMesh.new(); pm.size = Vector2(80, 80); plane.mesh = pm; var mat := ShaderMaterial.new(); mat.shader = Shader.new()
	mat.shader.code = "shader_type spatial; varying vec3 w; void vertex(){w=(MODEL_MATRIX*vec4(VERTEX,1.)).xyz;} void fragment(){vec2 f=abs(fract(w.xz*2.)-.5);ALBEDO=mix(vec3(.30),vec3(.2),step(.48,max(f.x,f.y)));ROUGHNESS=.9;}"
	plane.material_override = mat; ground.add_child(plane); root.add_child(ground)
	var sun := DirectionalLight3D.new(); sun.rotation = Vector3(-0.9, 0.7, 0); sun.shadow_enabled = true; root.add_child(sun)
	var we := WorldEnvironment.new(); var env := Environment.new(); env.background_mode = Environment.BG_COLOR; env.background_color = Color(0.55, 0.62, 0.7); env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR; env.ambient_light_color = Color.WHITE; env.ambient_light_energy = 0.5; we.environment = env; root.add_child(we)
	var model: Node3D = (load(MODEL) as PackedScene).instantiate(); root.add_child(model)
	var player: AnimationPlayer = model.find_children("*", "AnimationPlayer", true, false)[0]
	player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_PHYSICS; player.playback_default_blend_time = 0.25; player.play("Idle"); player.advance(0.0)
	var doll := ActiveRagdoll.new(); doll.profile = profile; doll.skeleton_path = model.find_children("*", "Skeleton3D", true, false)[0].get_path(); root.add_child(doll)
	if o.rail > 0.0:
		var rail := ActiveRagdollSupport.new(); rail.from = Vector3(-1.5, 0, 0); rail.to = Vector3(1.5, 0, 0); rail.rotation.y = deg_to_rad(o.deg); rail.position = Vector3(sin(deg_to_rad(o.deg)), 0, cos(deg_to_rad(o.deg))) * 0.62 + Vector3.UP; root.add_child(rail)
		var rm := MeshInstance3D.new(); var cyl := CylinderMesh.new(); cyl.top_radius = 0.025; cyl.bottom_radius = 0.025; cyl.height = 3.0; rm.mesh = cyl; rm.rotation.z = PI / 2; rail.add_child(rm)
	var cam := Camera3D.new(); cam.fov = 45; root.add_child(cam); cam.current = true
	if o.run > 0.0: player.playback_default_blend_time = 0.3
	for i: int in int(o.wait):
		await physics_frame
		if i == 60 and o.run > 0.0:
			player.play("Sprint" if o.run > 4.5 else ("Jog_Fwd" if o.run > 2.0 else "Walk")); doll.guide.velocity = Vector3(0, 0, o.run); print("guided: ", doll.guide.start())
	var way := Vector3(sin(deg_to_rad(o.deg)), 0, cos(deg_to_rad(o.deg)))
	if o.J > 0.0:
		var seg: int = int(o.shot) if o.shot >= 0.0 else 2
		doll.hit(seg, way * o.J, doll.seg_com[seg] - way * 0.1 + Vector3.UP * (0.0 if o.shot >= 0.0 else 0.05), o.shot >= 0.0)
	if o.box > 0.0:
		var crate := RigidBody3D.new(); var cs := CollisionShape3D.new(); var cb := BoxShape3D.new(); cb.size = Vector3.ONE * 0.45; cs.shape = cb; crate.add_child(cs); crate.mass = 25.0
		var cm := MeshInstance3D.new(); var bm := BoxMesh.new(); bm.size = cb.size; cm.mesh = bm; crate.add_child(cm); crate.position = doll.com - way * 1.6 + Vector3.UP * 0.2 + doll.com_vel * (1.4 / o.box); root.add_child(crate); crate.linear_velocity = way * o.box + doll.com_vel
	var shots: Array[Image] = []; var states: String = ""
	for f: int in int(o.count):
		for i: int in int(o.every) if f > 0 else 3: await physics_frame
		var foc := Vector3(doll.xf[0].origin.x, 0.8, doll.xf[0].origin.z)
		cam.position = foc + Vector3(sin(o.cam), 0.25, cos(o.cam)) * o.dist; cam.look_at(foc)
		await process_frame; await RenderingServer.frame_post_draw
		shots.append(root.get_texture().get_image()); states += "%s%s " % [["stand", "GUIDED", "FALL", "down", "RISE", "limp"][doll.state], "+%dN" % doll.helper_force if doll.helper_force > 0.0 else ""]
	var w: int = shots[0].get_width(); var h: int = shots[0].get_height(); var cols: int = 6
	var sheet := Image.create(w * cols, h * ceili(shots.size() / float(cols)), false, shots[0].get_format())
	for i: int in shots.size(): sheet.blit_rect(shots[i], Rect2i(0, 0, w, h), Vector2i((i % cols) * w, (i / cols) * h))
	sheet.resize(1800, int(1800.0 * sheet.get_height() / sheet.get_width())); sheet.save_png(out)
	print(out.get_file(), " steps ", doll.balance.steps, " | ", states)
	quit()
