extends SceneTree
## Measures how much hair is inside the real skin of the demo head and hand, not inside the shapes the solver uses.
## godot --path . --fixed-fps 60 -s res://experiments/strand_hair/tools/collision_metrics.gd -- <style> <motion>
##       [hand=<mode>] [head=<index>] [beard=<style>] [headwear=<kind>] [frames=<n>] [name=<label>] [lod=<0-3>]
##   motion: 0 idle, 1 look around, 2 head whip, 3 jog, 4 spin 360, 5 still
## Prints, over all sampled frames (every 4th): share of points more than 1 mm below the skin and the largest depth,
##   guide     simulated control points
##   between   points halfway between two control points
##   drawn     strands as drawn, but without the shader's own push-out: what the solver leaves to it
##   hand      drawn strands inside the hand
##   headwear  simulated control points that belong below the headwear but are above its inner side
##   brim      other control points inside the material of the headwear (moved out again when drawn)
## and tip_acc, the mean acceleration of the tips relative to the head (popping shows up here).

const CVS: int = 16
const STRANDS: int = 1500
const POINTS: int = 25

var _demo: Node
var _manager: StrandHairManager
var _hero: HairDemoCharacter
var _groom: StrandHairGroom
var _body: StrandHairBodyField
var _hand: StrandHairBodyField
var _hand_node: Node3D
var _frame: int = 0
var _frames: int = 180
var _label: String = ""
var _pending: bool = false
var _tables: Array[PackedFloat32Array] = []
var _counts: Dictionary = {}
var _tips: Array[PackedVector3Array] = []
var _tip_acc: PackedFloat32Array = PackedFloat32Array()
var _options: Dictionary = {}


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	_options = {"style": args[0], "motion": args[1]}
	for i: int in range(2, args.size()):
		var pair := args[i].split("=")
		_options[pair[0]] = pair[1]
	_frames = int(_options.get("frames", "180"))
	_label = _options.get("name", "")
	_demo = (load("res://experiments/strand_hair/demo/strand_hair_demo.tscn") as PackedScene).instantiate()
	root.add_child.call_deferred(_demo)
	process_frame.connect(_on_frame)


func _on_frame() -> void:
	_frame += 1
	if _frame == 5:
		if _options.has("head"):
			_demo.call("_select_head", int(_options["head"]))
		_demo.call("_select_style", int(_options["style"]))
		if _options.has("beard"):
			_demo.call("_select_facial_style", int(_options["beard"]))
		if _options.has("headwear"):
			_demo.call("_select_headwear", int(_options["headwear"]))
	if _frame == 20:
		_manager = _demo.get("_hair_manager")
		_hero = _demo.get("_hero")
		_hero.motion_mode = int(_options["motion"]) as HairDemoCharacter.MotionMode
		_hero.set("_time", 0.0)
		_groom = _hero.facial_groom if _options.has("beard") else _hero.hair_groom
		_groom.forced_lod = int(_options.get("lod", "0"))
		var folder := "res://experiments/strand_hair/demo/assets/heads/"
		_body = load(folder + _hero.head_id + "_field.res")
		if _options.has("hand"):
			_demo.call("_select_hand_mode", int(_options["hand"]))
			_hand = load(folder + "hand_realistic_field.res")
			_hand_node = (_demo.get("_demo_hand") as Node3D).get_node("HandOrientRoot")
		var data := _groom.groom_data
		for texture: Texture2D in [data.strand_guides_tex, data.strand_weights_tex, data.strand_root_tex]:
			var image := texture.get_image()
			image.convert(Image.FORMAT_RGBAF)
			_tables.append(image.get_data().to_float32_array())
	if _frame < 60 or _pending:
		return
	if _frame >= 60 + _frames:
		_report()
		quit()
		return
	_pending = true
	var parity := int(_manager.get("_frame_index")) & 1
	var hand_from_head := Transform3D.IDENTITY
	if _hand_node != null:
		hand_from_head = _hand_node.global_transform.affine_inverse() * _groom.global_transform
	RenderingServer.call_on_render_thread(_read.bind(parity * int(_manager.get("_atlas_slot_rows")), hand_from_head, _frame))


func _read(row: int, hand_from_head: Transform3D, frame: int) -> void:
	var rd := RenderingServer.get_rendering_device()
	var values := rd.texture_get_data(_manager.get("_guide_pos_tex_rid"), 0).to_float32_array()
	_analyze.call_deferred(values, row, hand_from_head, frame)


func _count(kind: String, depth: float) -> void:
	var c: Array = _counts.get_or_add(kind, [0, 0, 0.0])
	c[0] += 1
	if depth > 0.001:
		c[1] += 1
	c[2] = maxf(c[2], depth)


func _count_headwear(points: PackedVector3Array) -> void:
	var cover := _groom._cover
	var rest := _groom.groom_data.rest_local_pos
	for i: int in range(points.size()):
		var away := points[i] - cover.center
		var wall := cover.at(away.normalized())
		if wall.x == INF:
			continue
		var at_rest := Vector3(rest[i * 4], rest[i * 4 + 1], rest[i * 4 + 2]) - cover.center
		var rest_wall := cover.at(at_rest.normalized()).x
		if rest_wall < INF and at_rest.length() <= rest_wall:
			_count("headwear", away.length() - wall.x)
		else:
			_count("brim", minf(away.length() - wall.x, wall.y - away.length()))


func _analyze(v: PackedFloat32Array, row: int, hand_from_head: Transform3D, frame: int) -> void:
	_pending = false
	var data := _groom.groom_data
	var offset := int(_groom.get("_guide_row_offset"))
	var points := PackedVector3Array()
	points.resize(data.guide_count * CVS)
	var tips := PackedVector3Array()
	for g: int in range(data.guide_count):
		var slot := g + offset
		var o := ((row + (slot >> 4)) * 256 + (slot & 15) * CVS) * 4
		for i: int in range(CVS):
			points[g * CVS + i] = Vector3(v[o + i * 4], v[o + i * 4 + 1], v[o + i * 4 + 2])
		tips.append(points[g * CVS + CVS - 1])
	_tips.append(tips)
	if _tips.size() == 3:
		var sum := 0.0
		for g: int in range(data.guide_count):
			sum += (_tips[0][g] - 2.0 * _tips[1][g] + _tips[2][g]).length()
		_tip_acc.append(sum / data.guide_count * 3600.0)
		_tips.pop_front()
	if frame % 4 != 0:
		return
	for g: int in range(data.guide_count):
		for i: int in range(2, CVS):
			_count("guide", -_body.sample(points[g * CVS + i]))
			_count("between", -_body.sample((points[g * CVS + i] + points[g * CVS + i - 1]) * 0.5))
	if _groom._cover != null:
		_count_headwear(points)
	var profile := _groom.profile
	var stride := maxi(data.render_strand_count / STRANDS, 1)
	for s: int in range(0, data.render_strand_count, stride):
		var k := s * 4
		var clump := _tables[0][k + 3]
		var w0 := _tables[1][k]
		var w1 := _tables[1][k + 1]
		var length_scale := _tables[1][k + 2]
		var root_offset := Vector3(_tables[2][k], _tables[2][k + 1], _tables[2][k + 2])
		for p: int in range(3, POINTS):
			var t := float(p) / (POINTS - 1)
			var clump_t := clampf((t - profile.clump_start_t) / maxf(1.0 - profile.clump_start_t, 0.05), 0.0, 1.0)
			var gather := 0.0 if clump < 0.0 else clampf(clump * pow(clump_t, profile.clump_curve_power), 0.0, 0.94)
			if profile.stylized_chunk_mode:
				gather = 1.0
			var u := t * length_scale * (CVS - 1)
			var i := mini(int(u), CVS - 2)
			var own := int(_tables[0][k] + 0.5) * CVS
			var kept: Array[float] = [w1, maxf(1.0 - w0 - w1, 0.0)]
			for j: int in range(2):
				var other := int(_tables[0][k + 1 + j] + 0.5) * CVS
				var start := 0.015 + 2.2 * points[own].distance_to(points[other])
				var gap := points[own + i].lerp(points[own + i + 1], u - i).distance_to(points[other + i].lerp(points[other + i + 1], u - i))
				var below := maxf(points[own + 9].distance_to(points[other + 9]), points[own + 15].distance_to(points[other + 15]))
				var parted := maxf(smoothstep(start, start * 1.6, gap), smoothstep(start, start * 1.6, below) * smoothstep(0.05, 0.45, t))
				kept[j] *= (1.0 - parted) * (1.0 - gather)
			var weights: Array[float] = [1.0 - kept[0] - kept[1], kept[0], kept[1]]
			var point := root_offset * (1.0 - gather * 0.85)
			for j: int in range(3):
				var base := int(_tables[0][k + j] + 0.5) * CVS + i
				point += points[base].lerp(points[base + 1], u - i) * weights[j]
			_count("drawn", -_body.sample(point))
			if _hand != null:
				_count("hand", -_hand.sample(hand_from_head * point))


func _report() -> void:
	var line := "COLLISION %s style=%s motion=%s |" % [_label, _options["style"], _options["motion"]]
	for kind: String in _counts:
		var c: Array = _counts[kind]
		line += " %s %.2f%% max %.0f mm |" % [kind, 100.0 * c[1] / c[0], c[2] * 1000.0]
	var sum := 0.0
	for a: float in _tip_acc:
		sum += a
	print(line + " tip_acc %.1f" % (sum / maxi(_tip_acc.size(), 1)))
