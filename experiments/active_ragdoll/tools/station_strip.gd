extends SceneTree
## Plays one station of the street demo and saves a contact sheet.
## godot --path . --fixed-fps 60 --resolution 640x400 -s res://experiments/active_ragdoll/tools/station_strip.gd -- station=0 out=/tmp/a.png every=10 count=12
func _initialize() -> void:
	create_timer(60.0).timeout.connect(func() -> void: quit(3))
	_run()

func _run() -> void:
	var o: Dictionary = {"station": "0", "out": "station.png", "every": "10", "count": "12", "after": "0", "settle": "90"}
	for a: String in OS.get_cmdline_user_args(): var kv: PackedStringArray = a.split("="); o[kv[0]] = kv[1]
	await process_frame
	var demo: Node = (load("res://experiments/active_ragdoll/demo/street_reactions_demo.tscn") as PackedScene).instantiate(); root.add_child(demo)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	for i: int in int(o.settle): await process_frame
	var station: int = int(o.station)
	if station >= 0: demo.call("play_station", station)
	for i: int in 45 + int(o.after): await process_frame
	var shots: Array[Image] = []; var states: String = ""
	for f: int in int(o.count):
		for i: int in int(o.every): await process_frame
		var focus: RagdollPerson = demo.get("focus"); states += "%s " % ["stand", "GUIDED", "FALL", "down", "RISE", "limp"][focus.ragdoll.state]
		await RenderingServer.frame_post_draw
		shots.append(root.get_texture().get_image())
	var w: int = shots[0].get_width(); var h: int = shots[0].get_height(); var cols: int = 4
	var sheet := Image.create(w * cols, h * ceili(shots.size() / float(cols)), false, shots[0].get_format())
	for i: int in shots.size(): sheet.blit_rect(shots[i], Rect2i(0, 0, w, h), Vector2i((i % cols) * w, (i / cols) * h))
	sheet.resize(1900, int(1900.0 * sheet.get_height() / sheet.get_width())); sheet.save_png(o.out)
	var all: String = ""
	for p: RagdollPerson in demo.get("people"): all += ["S", "G", "F", "D", "R", "L"][p.ragdoll.state]
	print("station ", station, ": ", states, " | everyone ", all)
	quit()
