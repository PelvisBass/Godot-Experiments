class_name Hamlet
extends Node3D
## Builds the village of the weather showcase out of boxes: two houses, a workshop with a metal roof,
## a covered passage, a well, lamps, a market stall and the hills and trees around them.

const TEXTURES: String = "res://experiments/weather_fx/demo/textures/"
const TREES: String = "res://experiments/vegetation_grass/demo/assets/trees/"
const CORNERS: Array[Vector2] = [Vector2(-1, -1), Vector2(1, 1), Vector2(1, -1), Vector2(-1, -1), Vector2(-1, 1), Vector2(1, 1)]
## What rain sounds like on each material. Everything else is stone.
const SOUNDS: Dictionary[String, String] = {"metal": "metal", "planks": "wood", "beam": "wood", "shingles": "wood",
		"cloth": "leaves", "cloth_pale": "leaves", "iron": "metal"}

var lamps: Array[OmniLight3D] = []
var glowing: Array[ShaderMaterial] = []

var _surface: Shader = preload("res://experiments/weather_fx/system/shaders/weather_surface.gdshader")
var _tools: Dictionary[String, SurfaceTool] = {}
var _materials: Dictionary[String, ShaderMaterial] = {}
var _bodies: Dictionary[String, StaticBody3D] = {}
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()


func _ready() -> void:
	_rng.seed = 11
	_make_materials()
	_ground()
	_house(Vector3(-10.6, 0.0, -3.0), Vector3(7.0, 3.1, 8.5), true)
	_house(Vector3(-10.9, 0.0, -20.5), Vector3(6.6, 2.9, 7.5), false)
	_house(Vector3(10.9, 0.0, -21.0), Vector3(7.0, 3.3, 8.0), false)
	_workshop(Vector3(10.2, 0.0, -5.0))
	_passage(-13.0)
	_well(Vector3(-1.9, 0.0, -7.6))
	_stall(Vector3(4.9, 0.0, 4.2))
	_clutter()
	for place: Vector3 in [Vector3(-4.9, 0.0, 3.2), Vector3(4.6, 0.0, -1.2), Vector3(-4.9, 0.0, -10.3), Vector3(4.8, 0.0, -17.5)]:
		_lamp(place)
	_finish()
	_trees()


static func height(x: float, z: float) -> float:
	var lane := maxf(absf(x) - 17.0, 0.0)
	var along := maxf(maxf(z - 22.0, -z - 34.0), 0.0)
	var far := sqrt(lane * lane + along * along)
	var hills := 1.6 * sin(x * 0.07 + 1.0) * cos(z * 0.06) + 0.9 * sin(x * 0.13 - z * 0.11)
	return smoothstep(0.0, 26.0, far) * (2.4 + hills) + smoothstep(18.0, 110.0, far) * 17.0


## Worn cobbles: shallow bowls and wheel tracks, so that water has somewhere to stand.
static func lane_height(x: float, z: float) -> float:
	var dips := 0.022 * sin(x * 0.9 + 0.7 * sin(z * 0.5)) * cos(z * 0.62 + 0.4) + 0.010 * sin(x * 2.3 - z * 1.7)
	var ruts := -0.020 * (exp(-pow((absf(x + 0.3) - 0.85) / 0.28, 2.0)))
	return 0.03 + dips + ruts


func _make_materials() -> void:
	var tiles := {
		"cobble": ["cobble", 2.3, Color.WHITE], "turf": ["turf", 4.0, Color.WHITE], "masonry": ["masonry", 2.2, Color.WHITE],
		"plaster": ["plaster", 3.6, Color.WHITE], "planks": ["planks", 1.35, Color.WHITE], "beam": ["planks", 1.9, Color(0.48, 0.42, 0.38)],
		"shingles": ["shingles", 2.1, Color.WHITE], "metal": ["corrugated", 1.7, Color.WHITE], "cloth": ["", 1.0, Color(0.50, 0.085, 0.06)],
		"cloth_pale": ["", 1.0, Color(0.66, 0.60, 0.47)], "iron": ["", 1.0, Color(0.045, 0.047, 0.05)], "clay": ["", 1.0, Color(0.42, 0.17, 0.09)],
		"glow": ["", 1.0, Color(0.9, 0.62, 0.3)], "window": ["", 1.0, Color(0.05, 0.06, 0.07)],
	}
	for id: String in tiles:
		var material := ShaderMaterial.new()
		material.shader = _surface
		var file: String = tiles[id][0]
		if not file.is_empty():
			for kind: String in ["albedo", "normal", "orm", "height"]:
				material.set_shader_parameter(kind + "_tex", load("%s%s_%s.png" % [TEXTURES, file, kind]))
			material.set_shader_parameter("metallic", 1.0)
		else:
			material.set_shader_parameter("roughness", {"iron": 0.5, "clay": 0.75, "window": 0.12}.get(id, 0.9))
		material.set_shader_parameter("albedo", tiles[id][2])
		material.set_shader_parameter("uv_scale", Vector3.ONE / float(tiles[id][1]))
		material.set_shader_parameter("world_uv", id in ["cobble", "turf"])
		_materials[id] = material
	for id: String in ["glow", "window"]:
		_materials[id].set_shader_parameter("emission", Color(1.0, 0.62, 0.28))
		glowing.append(_materials[id])


## 0 day, 1 night.
func set_lights(level: float) -> void:
	for lamp: OmniLight3D in lamps:
		lamp.light_energy = float(lamp.get_meta("full")) * level
		lamp.visible = level > 0.01
	_materials["glow"].set_shader_parameter("emission_energy", 7.0 * level)
	_materials["window"].set_shader_parameter("emission_energy", 1.5 * level)


func _tool(id: String) -> SurfaceTool:
	if not _tools.has(id):
		var made := SurfaceTool.new()
		made.begin(Mesh.PRIMITIVE_TRIANGLES)
		_tools[id] = made
	return _tools[id]


## A box with its texture in metres. Loose pieces (`solid` false) have no collision.
func _box(id: String, centre: Vector3, size: Vector3, turn: Vector3 = Vector3.ZERO, solid: bool = true) -> void:
	var place := Transform3D(Basis.from_euler(turn * PI / 180.0), centre)
	_faces(id, place, size, Vector2(_rng.randf(), _rng.randf()) * 5.0)
	if solid:
		_collide(place, size, SOUNDS.get(id, "stone"))


## The six sides of a box. Texture v runs down walls and along z on flat faces.
func _faces(id: String, place: Transform3D, size: Vector3, shift: Vector2) -> void:
	var tool := _tool(id)
	var h := size * 0.5
	for axis: int in 3:
		for side: float in [-1.0, 1.0]:
			var n := Vector3.ZERO
			n[axis] = side
			var v := Vector3.BACK if axis == 1 else Vector3.DOWN
			var u := v.cross(n)
			var hu := absf(u.dot(h))
			var hv := absf(v.dot(h))
			for c: Vector2 in CORNERS:
				tool.set_normal(place.basis * n)
				tool.set_tangent(Plane(place.basis * u, 1.0))
				tool.set_uv(Vector2(c.x * hu, c.y * hv) + shift)
				tool.add_vertex(place * (n * h + u * hu * c.x + v * hv * c.y))


func _collide(place: Transform3D, size: Vector3, kind: String) -> void:
	if not _bodies.has(kind):
		var body := StaticBody3D.new()
		body.set_meta(&"weather_surface", kind)
		add_child(body)
		_bodies[kind] = body
	var shape := BoxShape3D.new()
	shape.size = size
	var holder := CollisionShape3D.new()
	holder.shape = shape
	holder.transform = place
	_bodies[kind].add_child(holder)


func _finish() -> void:
	for id: String in _tools:
		var node := MeshInstance3D.new()
		node.name = id.to_pascal_case()
		node.mesh = _tools[id].commit()
		node.material_override = _materials[id]
		add_child(node)
	_tools.clear()


func _sheet(id: String, from: Vector2, to: Vector2, cells: Vector2i, height_at: Callable) -> void:
	var plane := PlaneMesh.new()
	plane.size = to - from
	plane.subdivide_width = cells.x - 1
	plane.subdivide_depth = cells.y - 1
	var arrays := plane.get_mesh_arrays()
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var middle := (from + to) * 0.5
	for i: int in points.size():
		var x := points[i].x + middle.x
		var z := points[i].z + middle.y
		points[i] = Vector3(x, height_at.call(x, z), z)
		normals[i] = Vector3(float(height_at.call(x - 0.1, z)) - float(height_at.call(x + 0.1, z)), 0.2,
				float(height_at.call(x, z - 0.1)) - float(height_at.call(x, z + 0.1))).normalized()
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_NORMAL] = normals
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = _materials[id]
	add_child(node)


func _ground() -> void:
	_sheet("cobble", Vector2(-5.6, -34.0), Vector2(5.6, 22.0), Vector2i(56, 280), lane_height)
	_sheet("turf", Vector2(-190.0, -190.0), Vector2(190.0, 190.0), Vector2i(190, 190), func(x: float, z: float) -> float:
		var under_lane := smoothstep(6.4, 5.4, absf(x)) * smoothstep(-36.0, -34.0, z) * smoothstep(24.0, 22.0, z)
		return height(x, z) + 0.05 - 0.25 * under_lane + 0.03 * sin(x * 1.3) * sin(z * 1.1) * (1.0 - under_lane))
	_collide(Transform3D(Basis.IDENTITY, Vector3(0.0, -0.45, 0.0)), Vector3(400.0, 0.96, 400.0), "stone")
	for side: float in [-1.0, 1.0]:
		for i: int in 47:
			_box("masonry", Vector3(side * 5.72, 0.05, 21.4 - i * 1.18), Vector3(0.28, 0.24, 1.13), Vector3(0.0, _rng.randf_range(-1.5, 1.5), 0.0))


func _roof(id: String, centre: Vector3, length: float, half_span: float, pitch: float, thick: float = 0.12) -> void:
	# Two slabs meeting at a ridge along z.
	var slope := half_span / cos(deg_to_rad(pitch))
	for side: float in [-1.0, 1.0]:
		var middle := centre + Vector3(side * half_span * 0.5, -tan(deg_to_rad(pitch)) * half_span * 0.5, 0.0)
		_slab(id, middle, length, slope + 0.05, Vector3(side * cos(deg_to_rad(pitch)), -sin(deg_to_rad(pitch)), 0.0), thick)
	_box("beam", centre + Vector3(0.0, 0.05, 0.0), Vector3(0.2, 0.12, length + 0.06), Vector3.ZERO, false)


## A roof surface: `down` is the way water runs, the texture's rows lie across it.
func _slab(id: String, centre: Vector3, length: float, run: float, down: Vector3, thick: float) -> void:
	var across := Vector3.BACK if absf(down.z) < 0.5 else Vector3.RIGHT
	var up := across.cross(down).normalized()
	if up.y < 0.0:
		up = -up
	var place := Transform3D(Basis(across, up, down), centre)
	if place.basis.determinant() < 0.0:
		place.basis = Basis(-across, up, down)
	var size := Vector3(length, thick, run)
	_faces(id, place, size, Vector2.ZERO)
	_collide(place, size, "metal" if id == "metal" else "wood")


func _house(at: Vector3, size: Vector3, porch: bool) -> void:
	var w := size.x * 0.5
	var d := size.z * 0.5
	var facing := -signf(at.x)
	var thick := 0.28
	var base := 0.55
	# Walls on a stone foot, with a doorway to the lane.
	var front := at.x + facing * w
	var door_z := at.z + 0.6
	for part: Array in [["masonry", 0.0, base], ["plaster", base, size.y]]:
		var low: float = part[1]
		var high: float = part[2]
		var y := (low + high) * 0.5
		var tall := high - low
		var grow := 0.05 if part[0] == "masonry" else 0.0
		_box(part[0], Vector3(at.x - facing * w, y, at.z), Vector3(thick + grow, tall, size.z + grow))
		for side: float in [-1.0, 1.0]:
			_box(part[0], Vector3(at.x, y, at.z + side * d), Vector3(size.x + thick + grow, tall, thick + grow))
		var left := (at.z - d + door_z - 0.55) * 0.5
		var right := (at.z + d + door_z + 0.55) * 0.5
		_box(part[0], Vector3(front, y, left), Vector3(thick + grow, tall, door_z - 0.55 - (at.z - d)))
		_box(part[0], Vector3(front, y, right), Vector3(thick + grow, tall, at.z + d - (door_z + 0.55)))
	_box("plaster", Vector3(front, size.y - 0.4, door_z), Vector3(thick, 0.8, 1.1))
	# Timber frame.
	for side: float in [-1.0, 1.0]:
		_box("beam", Vector3(front + facing * 0.03, size.y * 0.5, at.z + side * d), Vector3(thick + 0.08, size.y, 0.34))
		_box("beam", Vector3(front + facing * 0.05, 1.15, door_z + side * 0.62), Vector3(thick + 0.08, 2.3, 0.16))
	_box("beam", Vector3(front + facing * 0.04, size.y - 0.1, at.z), Vector3(thick + 0.09, 0.24, size.z + 0.5))
	_box("beam", Vector3(front + facing * 0.05, 2.34, door_z), Vector3(thick + 0.10, 0.18, 1.5))
	for z: float in [at.z - d * 0.55, at.z + d * 0.62]:
		_box("window", Vector3(front + facing * 0.09, 1.65, z), Vector3(thick * 0.7, 1.0, 0.95), Vector3.ZERO, false)
		_box("beam", Vector3(front + facing * 0.14, 1.65, z), Vector3(thick * 0.8, 1.0, 0.06), Vector3.ZERO, false)
		_box("beam", Vector3(front + facing * 0.14, 1.65, z), Vector3(thick * 0.8, 0.06, 0.95), Vector3.ZERO, false)
		_box("beam", Vector3(front + facing * 0.16, 1.10, z), Vector3(thick, 0.10, 1.2))
		_box("beam", Vector3(front + facing * 0.10, 2.20, z), Vector3(thick, 0.10, 1.2))
	# Gables in shrinking courses, then the roof.
	var pitch := 41.0
	var over := 0.55
	var ridge := size.y + tan(deg_to_rad(pitch)) * w
	for side: float in [-1.0, 1.0]:
		var courses := 14
		for i: int in courses:
			var y0 := float(i) / courses
			var wide := size.x * (1.0 - y0 - 0.5 / courses)
			_box("planks", Vector3(at.x, size.y + (y0 + 0.5 / courses) * (ridge - size.y), at.z + side * d), Vector3(wide, (ridge - size.y) / courses + 0.01, 0.2), Vector3.ZERO, false)
	_roof("shingles", Vector3(at.x, ridge + 0.14, at.z), size.z + 1.1, w + over, pitch)
	_box("masonry", Vector3(at.x - facing * w * 0.45, ridge + 0.2, at.z - d * 0.5), Vector3(0.75, 2.6, 0.75))
	# Floor, table and a light inside.
	_box("planks", Vector3(at.x, 0.06, at.z), Vector3(size.x, 0.12, size.z))
	_box("beam", Vector3(at.x, 0.80, at.z + 1.6), Vector3(1.0, 0.07, 1.7))
	for x: float in [-0.4, 0.4]:
		for z: float in [-0.7, 0.7]:
			_box("beam", Vector3(at.x + x, 0.45, at.z + 1.6 + z), Vector3(0.09, 0.7, 0.09), Vector3.ZERO, false)
	_light(Vector3(at.x + facing * 0.6, 2.15, at.z + 0.4), 2.6, 8.5, true)
	if porch:
		var reach := 2.0
		var x := front + facing * reach * 0.5
		var run := reach / cos(deg_to_rad(16.0)) + 0.3
		_slab("shingles", Vector3(x + facing * 0.08, size.y - 0.42, at.z), size.z + 0.3, run, Vector3(facing * cos(deg_to_rad(16.0)), -sin(deg_to_rad(16.0)), 0.0), 0.1)
		_box("planks", Vector3(x, 0.10, at.z), Vector3(reach, 0.16, size.z))
		for z: float in [-d + 0.15, -d * 0.34, d * 0.36, d - 0.15]:
			_box("beam", Vector3(front + facing * (reach - 0.12), 1.2, at.z + z), Vector3(0.16, 2.2, 0.16))
		_box("beam", Vector3(front + facing * (reach - 0.12), 2.28, at.z), Vector3(0.17, 0.18, size.z))
		_box("planks", Vector3(front + facing * 0.45, 0.52, at.z + d * 0.62), Vector3(0.45, 0.07, 1.7))
		for z: float in [-0.7, 0.7]:
			_box("beam", Vector3(front + facing * 0.45, 0.34, at.z + d * 0.62 + z), Vector3(0.4, 0.34, 0.09), Vector3.ZERO, false)


func _workshop(at: Vector3) -> void:
	var w := 3.3
	var d := 3.6
	var rise := tan(deg_to_rad(8.0))
	var eave := 3.36
	_box("planks", at + Vector3(w, 2.1, 0.0), Vector3(0.14, 4.2, d * 2.0))
	for side: float in [-1.0, 1.0]:
		for i: int in 11:
			var x := -w + (i + 0.5) * w * 2.0 / 11.0
			var tall := eave + (x + w) * rise - 0.02
			_box("planks", at + Vector3(x, tall * 0.5, side * d), Vector3(w * 2.0 / 11.0, tall, 0.14))
		for x: float in [-w, 0.0, w]:
			var tall := eave + (x + w) * rise - 0.04
			_box("beam", at + Vector3(x, tall * 0.5, side * d), Vector3(0.2, tall, 0.2))
	_box("beam", at + Vector3(-w, 1.65, 0.0), Vector3(0.2, 3.3, 0.2))
	_box("beam", at + Vector3(-w, eave - 0.13, 0.0), Vector3(0.22, 0.22, d * 2.0 + 0.4))
	_slab("metal", at + Vector3(-0.3, eave + (w - 0.3) * rise + 0.03, 0.0), d * 2.0 + 0.9, w * 2.0 + 1.5, Vector3(-cos(deg_to_rad(8.0)), -sin(deg_to_rad(8.0)), 0.0), 0.05)
	_box("masonry", at + Vector3(0.0, 0.06, 0.0), Vector3(w * 2.0, 0.20, d * 2.0))
	_box("planks", at + Vector3(2.4, 0.95, -0.6), Vector3(1.1, 0.10, 3.4))
	for z: float in [-2.1, 0.9]:
		_box("beam", at + Vector3(2.4, 0.5, z), Vector3(0.9, 0.85, 0.12))
	_light(at + Vector3(-0.8, 2.6, 0.4), 3.4, 10.0, true)
	_box("glow", at + Vector3(-0.8, 2.75, 0.4), Vector3(0.18, 0.16, 0.18), Vector3.ZERO, false)
	_box("iron", at + Vector3(-0.8, 2.86, 0.4), Vector3(0.36, 0.05, 0.36), Vector3.ZERO, false)


func _passage(z: float) -> void:
	for x: float in [-5.0, 5.0]:
		_box("masonry", Vector3(x, 1.65, z), Vector3(1.0, 3.3, 3.0))
	_box("beam", Vector3(0.0, 3.45, z - 1.2), Vector3(11.4, 0.34, 0.3))
	_box("beam", Vector3(0.0, 3.45, z + 1.2), Vector3(11.4, 0.34, 0.3))
	_box("planks", Vector3(0.0, 3.68, z), Vector3(11.4, 0.14, 3.0))
	for x: float in [-3.6, 3.6]:
		for side: float in [-1.0, 1.0]:
			_box("beam", Vector3(x, 2.95, z + side * 1.2), Vector3(0.18, 1.5, 0.18), Vector3(0.0, 0.0, 45.0 * signf(x)), false)
	for side: float in [-1.0, 1.0]:
		for i: int in 9:
			_box("beam", Vector3(-5.0 + i * 1.25, 4.3, z + side * 1.35), Vector3(0.12, 1.15, 0.12), Vector3.ZERO, false)
		_box("beam", Vector3(0.0, 4.42, z + side * 1.35), Vector3(11.2, 0.12, 0.14), Vector3.ZERO, false)
	# Its own little roof, with the ridge along x.
	for side: float in [-1.0, 1.0]:
		_slab("shingles", Vector3(0.0, 5.32, z + side * 0.95), 11.9, 2.25, Vector3(0.0, -sin(deg_to_rad(30.0)), side * cos(deg_to_rad(30.0))), 0.1)


func _well(at: Vector3) -> void:
	for i: int in 12:
		var a := TAU * i / 12.0
		_box("masonry", at + Vector3(cos(a) * 0.85, 0.42, sin(a) * 0.85), Vector3(0.30, 0.86, 0.50), Vector3(0.0, -rad_to_deg(a), 0.0))
	_box("window", at + Vector3(0.0, 0.30, 0.0), Vector3(1.35, 0.05, 1.35), Vector3.ZERO, false)
	for side: float in [-1.0, 1.0]:
		_box("beam", at + Vector3(0.0, 1.35, side * 0.98), Vector3(0.14, 2.7, 0.14))
	_box("beam", at + Vector3(0.0, 1.9, 0.0), Vector3(0.16, 0.16, 2.0), Vector3(0.0, 0.0, 20.0), false)
	_roof("shingles", at + Vector3(0.0, 3.12, 0.0), 2.7, 0.95, 38.0, 0.07)
	_box("planks", at + Vector3(0.0, 1.15, 0.12), Vector3(0.26, 0.30, 0.26), Vector3(0.0, 18.0, 0.0), false)


func _stall(at: Vector3) -> void:
	for x: float in [-0.9, 0.9]:
		for z: float in [-1.4, 1.4]:
			_box("beam", at + Vector3(x, 1.15 + (0.15 if x > 0.0 else 0.0), z), Vector3(0.09, 2.3 + (0.3 if x > 0.0 else 0.0), 0.09))
	for i: int in 7:
		_box("cloth" if i % 2 == 0 else "cloth_pale", at + Vector3(-0.05, 2.46, -1.5 + i * 0.5), Vector3(2.35, 0.03, 0.5), Vector3(0.0, 0.0, 10.0))
		_box("cloth" if i % 2 == 0 else "cloth_pale", at + Vector3(-1.22, 2.13, -1.5 + i * 0.5), Vector3(0.025, 0.26, 0.5), Vector3.ZERO, false)
	_box("planks", at + Vector3(-0.2, 0.86, 0.0), Vector3(1.0, 0.07, 2.7))
	_box("planks", at + Vector3(-0.62, 0.45, 0.0), Vector3(0.05, 0.75, 2.6))
	for i: int in 9:
		_pot(at + Vector3(-0.25 + _rng.randf_range(-0.28, 0.28), 0.90, -1.15 + i * 0.29), _rng.randf_range(0.07, 0.13))


func _pot(at: Vector3, radius: float, id: String = "clay") -> void:
	var steps := 10
	var tool := _tool(id)
	var outline: Array[Vector2] = [Vector2(0.62, 0.0), Vector2(1.0, 0.9), Vector2(0.95, 1.6), Vector2(0.62, 2.0), Vector2(0.74, 2.2), Vector2(0.0, 2.1)]
	for k: int in outline.size() - 1:
		var a := outline[k] * radius
		var b := outline[k + 1] * radius
		var slope := Vector2(b.y - a.y, a.x - b.x).normalized()
		for i: int in steps:
			var t0 := TAU * i / steps
			var t1 := TAU * (i + 1) / steps
			var d0 := Vector3(cos(t0), 0.0, sin(t0))
			var d1 := Vector3(cos(t1), 0.0, sin(t1))
			for corner: Array in [[d0, a], [d1, b], [d0, b], [d0, a], [d1, a], [d1, b]]:
				var d: Vector3 = corner[0]
				var p: Vector2 = corner[1]
				tool.set_normal((d * slope.x + Vector3.UP * slope.y).normalized())
				tool.set_tangent(Plane(Vector3(-d.z, 0.0, d.x), 1.0))
				tool.set_uv(Vector2(t0 * radius, p.y))
				tool.add_vertex(at + d * p.x + Vector3.UP * p.y)


func _barrel(at: Vector3) -> void:
	_pot(at, 0.31, "beam")
	_collide(Transform3D(Basis.IDENTITY, at + Vector3.UP * 0.33), Vector3(0.6, 0.66, 0.6), "wood")


func _clutter() -> void:
	for crate: Array in [[Vector3(6.9, 0.0, -0.2), 0.8, 12.0], [Vector3(7.0, 0.8, -0.1), 0.6, 40.0], [Vector3(6.6, 0.0, 0.9), 0.62, -8.0],
			[Vector3(-5.2, 0.0, 6.6), 0.75, 21.0], [Vector3(3.9, 0.0, -11.0), 0.7, 5.0], [Vector3(11.8, 0.05, -3.2), 0.8, 10.0]]:
		var s: float = crate[1]
		var turn := Vector3(0.0, crate[2], 0.0)
		var place: Vector3 = crate[0] + Vector3.UP * s * 0.5
		_box("planks", place, Vector3.ONE * s, turn)
		for y: float in [-0.44, 0.44]:
			_box("beam", place + Vector3.UP * s * y, Vector3(s * 1.05, s * 0.12, s * 1.05), turn, false)
	for at: Vector3 in [Vector3(-5.9, 0.0, 5.6), Vector3(6.3, 0.0, -9.3), Vector3(5.9, 0.0, -8.6), Vector3(-6.0, 0.0, -8.3)]:
		_barrel(at)
	# A cart left out in the weather.
	var cart := Vector3(2.7, 0.0, -9.4)
	_box("planks", cart + Vector3(0.0, 0.72, 0.0), Vector3(1.15, 0.07, 2.0), Vector3(4.0, 24.0, 0.0))
	for side: float in [-1.0, 1.0]:
		var out := Vector3(side * 0.62, 0.0, 0.0).rotated(Vector3.UP, deg_to_rad(24.0))
		_box("planks", cart + out * 0.95 + Vector3.UP * 0.92, Vector3(0.05, 0.36, 2.0), Vector3(4.0, 24.0, 0.0))
		for k: int in 6:
			_box("beam", cart + out * 1.12 + Vector3.UP * 0.48, Vector3(0.07, 0.10, 0.94), Vector3(k * 30.0, 24.0, 0.0), false)
		_box("beam", cart + out * 0.7 + Vector3(0.0, 0.62, 0.0) + Vector3(0.0, -0.10, 1.6).rotated(Vector3.UP, deg_to_rad(24.0)), Vector3(0.07, 0.07, 1.6), Vector3(9.0, 24.0, 0.0), false)
	# Fence.
	for side: float in [-1.0, 1.0]:
		for i: int in 8:
			var z := 8.6 + i * 1.7
			var x := side * 7.4
			_box("beam", Vector3(x, 0.55, z), Vector3(0.12, 1.15, 0.12), Vector3(_rng.randf_range(-3, 3), 0.0, _rng.randf_range(-3, 3)))
			if i < 7:
				for y: float in [0.48, 0.88]:
					_box("planks", Vector3(x, y, z + 0.85), Vector3(0.05, 0.13, 1.7), Vector3(_rng.randf_range(-1.5, 1.5), 0.0, 0.0))


func _lamp(at: Vector3) -> void:
	_box("iron", at + Vector3(0.0, 0.18, 0.0), Vector3(0.26, 0.36, 0.26))
	_box("iron", at + Vector3(0.0, 1.55, 0.0), Vector3(0.09, 2.9, 0.09))
	var inward := -signf(at.x)
	_box("iron", at + Vector3(inward * 0.28, 2.98, 0.0), Vector3(0.62, 0.06, 0.06), Vector3.ZERO, false)
	var head := at + Vector3(inward * 0.52, 2.72, 0.0)
	_box("glow", head, Vector3(0.17, 0.26, 0.17), Vector3.ZERO, false)
	_box("iron", head + Vector3.UP * 0.17, Vector3(0.34, 0.06, 0.34), Vector3.ZERO, false)
	_box("iron", head + Vector3.DOWN * 0.15, Vector3(0.22, 0.04, 0.22), Vector3.ZERO, false)
	_light(head + Vector3.DOWN * 0.05, 5.2, 13.0, true)


func _light(at: Vector3, energy: float, reach: float, shadow: bool) -> void:
	var lamp := OmniLight3D.new()
	lamp.position = at
	lamp.light_color = Color(1.0, 0.73, 0.45)
	lamp.omni_range = reach
	lamp.omni_attenuation = 1.3
	lamp.shadow_enabled = shadow
	lamp.shadow_bias = 0.05
	lamp.light_size = 0.12
	lamp.shadow_blur = 1.6
	lamp.light_specular = 0.22
	lamp.set_meta("full", energy)
	add_child(lamp)
	lamps.append(lamp)


func _trees() -> void:
	var fx := WeatherFX.find(get_tree())
	var kinds: Array[PackedScene] = [load(TREES + "coastal_pine.glb"), load(TREES + "woodland_oak.glb")]
	var placed := 0
	while placed < 46:
		var angle := _rng.randf() * TAU
		var reach := _rng.randf_range(19.0, 95.0)
		var at := Vector3(cos(angle) * reach, 0.0, -8.0 + sin(angle) * reach)
		if absf(at.x) < 16.5 and at.z < 34.0 and at.z > -33.0:
			continue
		at.y = height(at.x, at.z) - 0.1
		var tree := kinds[0 if _rng.randf() < 0.75 else 1].instantiate() as Node3D
		tree.position = at
		tree.rotation.y = _rng.randf() * TAU
		tree.scale = Vector3.ONE * _rng.randf_range(0.8, 1.35)
		add_child(tree)
		for part: Node in tree.find_children("*", "MeshInstance3D", true, false):
			(part as MeshInstance3D).layers = WeatherFX.NO_BLANKET_LAYER
		if fx != null:
			fx.convert_materials(tree)
		placed += 1
