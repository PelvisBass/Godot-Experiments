extends SceneTree
# Deterministic extreme-motion metric harness for the strand hair demo.
# Usage: tools/run_motion_metrics.sh (see there)

const CVS := 16
var ctrl: Node
var mgr: StrandHairManager
var hero: HairDemoCharacter
var groom: StrandHairGroom
var frame := 0
var warm := 90
var measure_frames := 0
var history: Array = [] # last two local-position arrays
var acc := {}
var style_idx := 0
var motion_idx := 2
var label := ""
var pending := false
var fps := 60
var drive_speed := 0.0
var shot_frames: Array[int] = []

func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() >= 2:
		style_idx = int(args[0]); motion_idx = int(args[1])
	if args.size() >= 3:
		label = args[2]
	if args.size() >= 4:
		fps = int(args[3])
	var scene: PackedScene = load("res://experiments/strand_hair/demo/strand_hair_demo.tscn")
	ctrl = scene.instantiate()
	root.add_child.call_deferred(ctrl)
	process_frame.connect(_on_frame)
	for k in ["bend_dev_p95", "bend_dev_gt60", "crown_mm", "tip_mm", "stretch_max", "acc_ms2", "acc_tip_ms2"]:
		acc[k] = []

func _find_groom(n: Node) -> StrandHairGroom:
	if n is StrandHairGroom: return n
	for c in n.get_children():
		var g := _find_groom(c)
		if g: return g
	return null

func _colliders(n: Node, out: Array) -> void:
	if n is StrandHairCollider and not (n as StrandHairCollider).is_global_interactor:
		out.append(n)
	for c in n.get_children(): _colliders(c, out)

func _on_frame() -> void:
	frame += 1
	if frame == 5:
		ctrl.call("_select_style", style_idx)
	if frame == 20:
		mgr = ctrl.get("_hair_manager")
		hero = ctrl.get("_hero")
		hero.motion_mode = motion_idx as HairDemoCharacter.MotionMode
		hero.set("_time", 0.0)
		groom = _find_groom(hero)
		groom.forced_lod = 0
		var args := OS.get_cmdline_user_args()
		for k in range(4, args.size()):
			var kv := args[k].split("=")
			if kv.size() == 2 and kv[0] == "drive":
				drive_speed = float(kv[1])
			elif kv.size() == 2 and kv[0] == "shots":
				for f in kv[1].split(","):
					shot_frames.append(int(f))
			elif kv.size() == 2 and kv[0] == "hand":
				ctrl.call("_select_hand_mode", int(kv[1]))
			elif kv.size() == 2 and kv[0] == "lod":
				groom.forced_lod = int(kv[1])
			elif kv.size() == 2 and kv[0] == "yaw":
				hero.rotation.y = float(kv[1])
			elif kv.size() == 2 and kv[0] == "wind":
				mgr.wind_speed = float(kv[1])
			elif kv[0] == "nogrid":
				groom.profile.lod_enable_density_grid = [false, false, false, false]
			elif kv[0] == "nocol":
				var cl: Array = []
				_colliders(hero, cl)
				for c in cl: c.enabled = false
				print("override colliders off: ", cl.size())
			elif kv.size() == 2:
				groom.profile.set(kv[0], float(kv[1]))
				print("override ", kv[0], "=", groom.profile.get(kv[0]))
	if hero and drive_speed != 0.0 and frame > 30:
		# accelerate over 0.5 s then cruise (sprint / vehicle test)
		var ramp := clampf(float(frame - 30) / (0.5 * fps), 0.0, 1.0)
		hero.position.x += drive_speed * ramp / float(fps)
	if shot_frames.has(frame):
		var dir := OS.get_environment("SHOT_DIR")
		if dir != "":
			root.get_viewport().get_texture().get_image().save_png("%s/%s_f%d.png" % [dir, label, frame])
	if frame < warm or groom == null or mgr == null:
		return
	if pending:
		return
	var parity := int(mgr.get("_frame_index")) & 1
	var rows := int(mgr.get("_atlas_slot_rows"))
	pending = true
	RenderingServer.call_on_render_thread(_read_rt.bind(parity, rows))

func _read_rt(parity: int, rows: int) -> void:
	var rd := RenderingServer.get_rendering_device()
	var tex: RID = mgr.get("_guide_pos_tex_rid")
	var bytes := rd.texture_get_data(tex, 0)
	var f := bytes.to_float32_array()
	_analyze.call_deferred(f, parity, rows)

func _analyze(f: PackedFloat32Array, parity: int, rows: int) -> void:
	pending = false
	var gd := groom.groom_data
	var gc := gd.guide_count
	var rest := gd.rest_local_pos
	var segl := gd.rest_seg_len
	var L := PackedVector3Array(); L.resize(gc * CVS)
	for g in range(gc):
		var ax := (g & 15) * CVS
		var ay := parity * rows + (g >> 4)
		for i in range(CVS):
			var o := ((ay * 256) + ax + i) * 4
			L[g * CVS + i] = Vector3(f[o], f[o + 1], f[o + 2])
	var kinks := PackedFloat32Array()
	var gt90 := 0
	var crown := 0.0
	var tip := 0.0
	var stretch_max := 0.0
	for g in range(gc):
		var kmax := 0.0
		for i in range(CVS):
			var p := L[g * CVS + i]
			var r := Vector3(rest[(g * CVS + i) * 4], rest[(g * CVS + i) * 4 + 1], rest[(g * CVS + i) * 4 + 2])
			if i >= 1 and i <= 4: crown += p.distance_to(r)
			if i == CVS - 1: tip += p.distance_to(r)
			if i >= 1:
				var sl := segl[(g * CVS + i) * 4 + 3]
				if sl > 1e-5:
					var sr := p.distance_to(L[g * CVS + i - 1]) / sl
					if sr > stretch_max:
						stretch_max = sr
						if sr > 1.05 and OS.get_environment("STRETCH_PROBE") != "" and measure_frames == 0:
							print("stretch g=%d i=%d ratio=%.2f dist=%.4f seg=%.4f pin=%.2f" % [g, i, sr, p.distance_to(L[g * CVS + i - 1]), sl, rest[(g * CVS + i) * 4 + 3]])
			if i >= 2:
				var a := (L[g * CVS + i - 1] - L[g * CVS + i - 2])
				var b := (p - L[g * CVS + i - 1])
				var ra := _rp(rest, g * CVS + i - 1) - _rp(rest, g * CVS + i - 2)
				var rb := _rp(rest, g * CVS + i) - _rp(rest, g * CVS + i - 1)
				if a.length() > 1e-5 and b.length() > 1e-5 and ra.length() > 1e-5 and rb.length() > 1e-5:
					var dev := absf(rad_to_deg(a.angle_to(b)) - rad_to_deg(ra.angle_to(rb)))
					kinks.append(dev)
					if dev > 60.0: gt90 += 1
	kinks.sort()
	var jit := 0.0
	var jit_tip := 0.0
	if history.size() == 2:
		var a0: PackedVector3Array = history[0]
		var a1: PackedVector3Array = history[1]
		for k in range(gc * CVS):
			var d2 := (L[k] - 2.0 * a1[k] + a0[k]).length()
			jit += d2
			if k % CVS == CVS - 1: jit_tip += d2
		acc["acc_ms2"].append(jit / float(gc * CVS) * fps * fps)
		acc["acc_tip_ms2"].append(jit_tip / float(gc) * fps * fps)
	history.append(L)
	if history.size() > 2: history.pop_front()
	acc["bend_dev_p95"].append(kinks[int(kinks.size() * 0.95)])
	acc["bend_dev_gt60"].append(gt90)
	acc["crown_mm"].append(crown / float(gc * 4) * 1000.0)
	acc["tip_mm"].append(tip / float(gc) * 1000.0)
	acc["stretch_max"].append(stretch_max)
	measure_frames += 1
	# 2 whip cycles (1.333 s each) + a bit
	if measure_frames >= int(2.8 * fps):
		_report()
		quit()

func _rp(rest: PackedFloat32Array, k: int) -> Vector3:
	return Vector3(rest[k * 4], rest[k * 4 + 1], rest[k * 4 + 2])

func _stat(a: Array) -> String:
	if a.is_empty(): return "-"
	var s := 0.0
	var m := -1e9
	for v in a:
		s += float(v); m = maxf(m, float(v))
	return "%.2f/%.2f" % [s / a.size(), m]

func _report() -> void:
	var line := "METRIC %s fps=%d style=%d motion=%d |" % [label, fps, style_idx, motion_idx]
	for k in acc.keys():
		line += " %s=%s" % [k, _stat(acc[k])]
	print(line)
