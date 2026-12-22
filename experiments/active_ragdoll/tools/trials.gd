extends SceneTree
## Headless push tests. One character per impulse and direction, all in one world, so a whole matrix takes seconds.
## godot --headless --path . --fixed-fps 120 -s res://experiments/active_ragdoll/tools/trials.gd -- J=20,40,60 seed=1
## Other keys: dirs, secs, hz, log=<index>, up=1 (report getting up), or any numeric ActiveRagdollProfile property.
const MODEL: String = "res://experiments/active_ragdoll/demo/assets/universal_mannequin.glb"
var state_names: PackedStringArray = ["STAND", "GUIDE", "FALL", "DOWN", "RISE", "LIMP"]

func _initialize() -> void:
	create_timer(3000.0).timeout.connect(func() -> void: quit(3))
	_run()

func _run() -> void:
	await process_frame
	var profile := ActiveRagdollProfile.new(); var impulses: PackedFloat64Array = [0.0, 20.0, 40.0, 60.0, 80.0]
	var secs: float = 5.0; var dirs: int = 8; var seed_i: int = 0; var log_i: int = -1; var up: bool = false; var hz: int = 120
	for a: String in OS.get_cmdline_user_args():
		var kv: PackedStringArray = a.split("=")
		match kv[0]:
			"J": impulses = kv[1].split_floats(",")
			"secs": secs = float(kv[1])
			"dirs": dirs = int(kv[1])
			"seed": seed_i = int(kv[1])
			"log": log_i = int(kv[1])
			"up": up = true
			"hz": hz = int(kv[1])
			_: profile.set(kv[0], float(kv[1]))
	Engine.physics_ticks_per_second = hz
	var ground := StaticBody3D.new(); var gs := CollisionShape3D.new(); var box := BoxShape3D.new(); box.size = Vector3(400, 1, 400)
	gs.shape = box; gs.position.y = -0.5; ground.add_child(gs); ground.physics_material_override = PhysicsMaterial.new(); ground.physics_material_override.friction = 0.9; root.add_child(ground)
	var scene: PackedScene = load(MODEL); var all: Array[ActiveRagdoll] = []
	for k: int in impulses.size() * dirs:
		var model: Node3D = scene.instantiate(); model.position = Vector3((k % dirs) * 8 - 28, 0, (k / dirs) * 8 - 16); root.add_child(model)
		var player: AnimationPlayer = model.find_children("*", "AnimationPlayer", true, false)[0]
		player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_PHYSICS; player.play("Idle"); player.advance(0.0)
		var doll := ActiveRagdoll.new(); doll.profile = profile; doll.skeleton_path = model.find_children("*", "Skeleton3D", true, false)[0].get_path(); root.add_child(doll); all.append(doll)
	for i: int in int(1.5 * hz): await physics_frame
	var rng := RandomNumberGenerator.new(); rng.seed = seed_i * 7919 + 13; var jitter: float = 1.0 if seed_i > 0 else 0.0
	var fell: PackedFloat32Array = []; var rose: PackedFloat32Array = []
	for k: int in all.size():
		var d: ActiveRagdoll = all[k]; fell.append(-1.0 if d.state == ActiveRagdoll.State.STANDING else 0.0); rose.append(-1.0); d.balance.steps = 0
		var a: float = TAU * (k % dirs) / dirs + rng.randf_range(-0.2, 0.2) * jitter; var j: float = impulses[k / dirs] * (1.0 + rng.randf_range(-0.1, 0.1) * jitter)
		d.bodies[2].apply_impulse(Vector3(sin(a), 0, cos(a)) * j, d.bodies[2].global_basis * Vector3(0, 0.1, 0))
	var t0: int = Time.get_ticks_usec()
	for i: int in int(secs * hz):
		await physics_frame
		for k: int in all.size():
			if fell[k] < 0.0 and all[k].state == ActiveRagdoll.State.FALLING: fell[k] = float(i) / hz
			if fell[k] >= 0.0 and rose[k] < 0.0 and all[k].state == ActiveRagdoll.State.STANDING and all[k].balance.height > 0.97: rose[k] = float(i) / hz
		if log_i >= 0 and i % (hz / 10) == 0:
			var d: ActiveRagdoll = all[log_i]
			print("%.1f %s h%.2f tilt%.2f out%+.2f alarm%.1f v%s swing%d steps%d feet%s help%.0f" % [float(i) / hz, state_names[d.state], d.xf[0].origin.y, d.tilt(), d.balance.capture_out, d.balance.alarm, d.com_vel.snappedf(0.1), d.balance.swing, d.balance.steps, d.foot_contact, d.helper_force])
	var ms: float = (Time.get_ticks_usec() - t0) / 1000.0 / (secs * hz) / all.size()
	print("            F    FL    L    BL    B    BR    R    FR     . stood, digit = steps, X = fell at second%s   %.3f ms per tick and character" % [", /up again" if up else "", ms])
	var ok: int = 0; var risen: int = 0; var down: int = 0
	for ji: int in impulses.size():
		var line: String = "J %4.0f N s " % impulses[ji]
		for di: int in dirs:
			var k: int = ji * dirs + di
			if fell[k] >= 0.0:
				down += 1
				if rose[k] >= 0.0: risen += 1
				line += " X%.1f " % fell[k] + ("/%-4s" % ("%.1f" % rose[k] if rose[k] >= 0.0 else "-") if up else "")
			else: ok += 1; line += "  %s  " % (str(all[k].balance.steps) if all[k].balance.steps > 0 else ".") + ("     " if up else "")
		print(line)
	var taken: int = 0; var stood: int = 0
	for k: int in all.size():
		if fell[k] < 0.0 and impulses[k / dirs] > 0.0: taken += all[k].balance.steps; stood += 1
	print("mean steps of those who stood %.2f" % (float(taken) / maxi(stood, 1)))
	print("survived %d/%d" % [ok, all.size()] + ("   up again %d/%d" % [risen, down] if up else ""))
	quit()
