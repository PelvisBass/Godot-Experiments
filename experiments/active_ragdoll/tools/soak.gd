extends SceneTree
## Runs the street demo without a window, plays the stations, and looks for trouble: joints that come apart, runaway
## speeds, bodies stuck in one state, bodies below the ground.  -- secs=40 first=0 gap=5
func _initialize() -> void:
	create_timer(3000.0).timeout.connect(func() -> void: quit(3))
	_run()

func _run() -> void:
	var secs: float = 40.0; var gap: float = 5.0; var first: int = 0; var only: int = -1
	for a: String in OS.get_cmdline_user_args():
		var kv: PackedStringArray = a.split("=")
		match kv[0]:
			"secs": secs = float(kv[1])
			"gap": gap = float(kv[1])
			"first": first = int(kv[1])
			"only": only = int(kv[1])
	await process_frame
	var demo: Node = (load("res://experiments/active_ragdoll/demo/street_reactions_demo.tscn") as PackedScene).instantiate(); root.add_child(demo)
	var names: PackedStringArray = ["STAND", "GUIDED", "FALL", "DOWN", "RISE", "LIMP"]
	var worst_gap: float = 0.0; var gap_at: String = ""; var worst_v: float = 0.0; var v_at: String = ""; var since: Dictionary = {}; var last: Dictionary = {}; var stuck: Dictionary = {}; var history: Dictionary = {}; var below: int = 0; var gaps: Array[PackedFloat32Array] = [[], [], [], [], [], []]
	var t0: int = Time.get_ticks_usec(); var next: float = 1.0; var station: int = first
	for i: int in int(secs * 120):
		await physics_frame
		var t: float = i / 120.0
		if t >= next and (only < 0 or station == only):
			demo.call("play_station", station % 6); station += 1; next += gap
		var actors: Dictionary = demo.get("actors")
		for key: String in actors:
			var d: ActiveRagdoll = (actors[key] as RagdollPerson).ragdoll
			if last.get(key, -1) != d.state:
				last[key] = d.state; since[key] = t; history[key] = str(history.get(key, "")) + "%s@%.1f " % [names[d.state], t]
			var held: float = t - float(since[key])
			if held > 7.0 and d.state in [ActiveRagdoll.State.FALLING, ActiveRagdoll.State.DOWN, ActiveRagdoll.State.RISING]: stuck[key] = "%s for %.0f s, at %s" % [names[d.state], held, d.com.snappedf(0.1)]
			if d.com.y < -0.2: below += 1
			var widest: float = 0.0
			for k: int in range(1, ActiveRagdollRig.COUNT):
				var g: float = d.joint_gap(k); widest = maxf(widest, g)
				if g > worst_gap: worst_gap = g; gap_at = "%s %s %s t%.1f" % [key, ActiveRagdollRig.NAMES[k], names[d.state], t]
				var v: float = d.seg_vel[k].length()
				if v > worst_v or not is_finite(v): worst_v = v; v_at = "%s %s %s t%.1f" % [key, ActiveRagdollRig.NAMES[k], names[d.state], t]
			gaps[d.state].append(widest)
	for s: int in 6:
		if gaps[s].is_empty(): continue
		gaps[s].sort(); var n: int = gaps[s].size() - 1
		print("widest joint, %-6s median %.1f mm  99%% %.1f mm  99.9%% %.1f mm" % [names[s], gaps[s][n / 2] * 1000, gaps[s][int(n * 0.99)] * 1000, gaps[s][int(n * 0.999)] * 1000])
	print("largest joint gap %.3f m (%s)\nfastest part %.1f m/s (%s)\nticks below ground %d\ncost %.2f ms per tick for %d characters" % [worst_gap, gap_at, worst_v, v_at, below, (Time.get_ticks_usec() - t0) / 1000.0 / (secs * 120), (demo.get("people") as Array).size()])
	for key: String in history: print("%-10s %s%s" % [key, history[key], "   STUCK " + str(stuck[key]) if stuck.has(key) else ""])
	quit()
