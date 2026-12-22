class_name HairDemoHeadwear
extends StrandHairHeadwear
## Eight pieces of headwear for the hair demo, shaped around the head they are worn on.

enum Kind { NONE, BEANIE, BASEBALL_CAP, WIDE_BRIM_HAT, STEEL_HELMET, NASAL_HELM, FULL_FACE_HELMET, HEADBAND, CROWN }

const NAMES: Array[String] = [
	"None", "Beanie", "Baseball Cap", "Wide-Brim Hat", "Steel Helmet", "Nasal Helm", "Full-Face Helmet", "Headband", "Crown",
]
const COLUMNS: int = 120
const CLOTH: Shader = preload("hair_demo_cloth.gdshader")

var kind: Kind = Kind.NONE
var _center: Vector3
var _radii: Vector3
var _profile: StrandHairProfile


static func create(p_kind: Kind, profile: StrandHairProfile) -> HairDemoHeadwear:
	var piece := HairDemoHeadwear.new()
	piece.name = "Headwear"
	piece.kind = p_kind
	piece._center = profile.scalp_center
	piece._radii = profile.scalp_radii
	piece._profile = profile
	match p_kind:
		Kind.BEANIE: piece._beanie()
		Kind.BASEBALL_CAP: piece._cap()
		Kind.WIDE_BRIM_HAT: piece._wide_brim()
		Kind.STEEL_HELMET: piece._steel_helmet()
		Kind.NASAL_HELM: piece._nasal_helm()
		Kind.FULL_FACE_HELMET: piece._full_face()
		Kind.HEADBAND: piece._headband()
		Kind.CROWN: piece._crown()
	return piece


# ----------------------------------------------------------------------------------------------------------------------
# Pieces. Angles go around the head from the face (0) over its left side to the nape (PI). "Rim" is the height of an
# edge as the y of a unit direction from the middle of the head.
# ----------------------------------------------------------------------------------------------------------------------

func _beanie() -> void:
	var rim := func(a: float) -> float: return _around(a, 0.24, -0.14, -0.30)
	var gap := func(a: float, v: float) -> float:
		var cuff := 0.0042 * smoothstep(0.31, 0.27, v)
		var slouch := 0.016 * smoothstep(0.55, 1.0, v) * (0.6 - 0.4 * cos(a))
		var ribs := 0.0010 * absf(sin(a * 42.0)) * smoothstep(1.0, 0.75, v)
		return 0.0095 + cuff + slouch + ribs
	_part("Knit", _dome(rim, gap, 0.0035, 44, 336), _cloth(Color(0.42, 0.10, 0.09), 1, Vector2(168.0, 62.0)))
	var pompom := SphereMesh.new()
	pompom.radius = 0.024
	pompom.height = 0.044
	var top := _part("Pompom", pompom, _cloth(Color(0.70, 0.66, 0.58), 2, Vector2(9.0, 5.0)))
	top.position = _center + Vector3(0.0, _radii.y + 0.040, -0.004)


func _cap() -> void:
	var rim := func(a: float) -> float: return _around(a, 0.27, 0.04, -0.12)
	var gap := func(a: float, v: float) -> float:
		return 0.0085 + 0.010 * _front(a) * sin(PI * clampf(v * 1.25, 0.0, 1.0)) + 0.004 * smoothstep(0.7, 1.0, v)
	_part("Crown", _dome(rim, gap, 0.0022, 36), _cloth(Color(0.06, 0.09, 0.17), 3, Vector2(220.0, 120.0)))
	# The visor grows out of the front of the rim and bends down at its sides.
	const SPREAD := 1.12
	var visor := func(u: float, v: float) -> Vector3:
		var a := (u - 0.5) * 2.0 * SPREAD
		var edge := _at(a, rim.call(a) + 0.015, 0.0085)
		var reach := 0.074 * pow(maxf(cos(a / SPREAD * PI * 0.5), 0.0), 0.55)
		var ahead := Vector3(sin(a) * 0.45, 0.0, 1.0).normalized()
		var p := edge + ahead * reach * v
		p.y -= (0.10 * reach + 2.4 * p.x * p.x * v) * v
		return p
	_part("Visor", _sheet(visor, 0.0030, 40, 14), _cloth(Color(0.055, 0.08, 0.155), 3, Vector2(70.0, 40.0)))
	var button := SphereMesh.new()
	button.radius = 0.0065
	button.height = 0.007
	_part("Button", button, _cloth(Color(0.055, 0.08, 0.155), 0, Vector2.ONE)).position = _at(0.0, 0.99999, 0.0135)


func _wide_brim() -> void:
	var rim := func(a: float) -> float: return _around(a, 0.30, 0.16, 0.04)
	var gap := func(a: float, v: float) -> float:
		# Tall, with a crease along the top and two dents at the front.
		var tall := 0.052 * smoothstep(0.05, 0.62, v)
		var crease := 0.026 * smoothstep(0.80, 1.0, v)
		var dents := 0.013 * exp(-pow((absf(wrapf(a, -PI, PI)) - 0.62) / 0.34, 2.0)) * sin(PI * smoothstep(0.35, 1.0, v))
		return 0.0095 + tall - crease - dents
	var felt := Color(0.27, 0.17, 0.10)
	_part("Crown", _dome(rim, gap, 0.0025, 44), _cloth(felt, 2, Vector2(90.0, 50.0)))
	var brim := func(u: float, v: float) -> Vector3:
		var a := u * TAU
		var edge := _at(a, rim.call(a) + 0.006, 0.0085)
		var out := Vector3(sin(a), 0.0, cos(a))
		var p := edge + out * 0.078 * v
		# Rolled up at the sides, dipping at the front and the back.
		p.y += 0.034 * v * v * sin(a) * sin(a) - 0.012 * v * v * cos(a) * cos(a)
		return p
	_part("Brim", _sheet(brim, 0.0028, COLUMNS, 14, true), _cloth(felt, 2, Vector2(120.0, 14.0)))
	var low := func(a: float) -> float: return rim.call(a) + 0.02
	var band := func(a: float) -> float: return rim.call(a) + 0.20
	var ribbon := func(a: float, v: float) -> float: return gap.call(a, v * 0.20 / 1.05) + 0.0016
	_part("Ribbon", _ring(low, band, ribbon, 0.0022, 8), _cloth(Color(0.05, 0.04, 0.04), 3, Vector2(300.0, 16.0)))


func _steel_helmet() -> void:
	holding_gap = 0.05
	var rim := func(a: float) -> float: return _around(a, 0.24, -0.30, -0.34) + 0.03 * _front(a)
	var gap := func(a: float, v: float) -> float:
		var flare := 0.012 * smoothstep(0.16, 0.0, v) * (0.6 + 0.4 * _front(a))
		return 0.021 + flare + 0.004 * smoothstep(0.4, 1.0, v)
	_part("Shell", _dome(rim, gap, 0.0035, 40), _painted(Color(0.13, 0.15, 0.09), 0.0, 0.62))
	var top := func(a: float) -> float: return rim.call(a) + 0.045
	var edge := func(_a: float, _v: float) -> float: return 0.0342
	_part("Edge", _ring(rim, top, edge, 0.004, 6), _painted(Color(0.045, 0.05, 0.035), 0.0, 0.8))
	for a: float in [1.25, -1.25, 2.2, -2.2]:
		_rivet(a, rim.call(a) + 0.13, 0.0265, 0.0042, _painted(Color(0.10, 0.11, 0.07), 0.3, 0.5))


func _nasal_helm() -> void:
	var steel := _painted(Color(0.50, 0.51, 0.53), 0.95, 0.36)
	var bronze := _painted(Color(0.62, 0.40, 0.17), 0.95, 0.34)
	var rim := func(a: float) -> float: return _around(a, 0.26, -0.02, -0.14)
	var gap := func(a: float, v: float) -> float:
		var ridges := 0.0012 * smoothstep(0.12, 0.0, absf(wrapf(a * 4.0, -PI, PI)) / 4.0)
		return 0.013 + 0.040 * pow(v, 2.6) + ridges
	_part("Skull", _dome(rim, gap, 0.0025, 44), steel)
	var top := func(a: float) -> float: return rim.call(a) + 0.16
	var brow := func(_a: float, v: float) -> float: return 0.0162 + 0.0014 * v
	_part("Browband", _ring(rim, top, brow, 0.0032, 6), bronze)
	for i: int in range(18):
		var a := (i + 0.5) / 18.0 * TAU
		_rivet(a, rim.call(a) + 0.08, 0.0178, 0.0028, steel)
	# Two bronze bands that cross at the top.
	for turn: float in [0.0, PI * 0.5]:
		var strap := func(u: float, v: float) -> Vector3:
			var over := lerpf(-1.0, 1.0, v) * PI * 0.5
			var side := (u - 0.5) * 0.016
			var a := turn if over > 0.0 else turn + PI
			var low: float = asin(rim.call(a) + 0.15)
			var height := lerpf(PI * 0.5, low, absf(over) / (PI * 0.5))
			var foot := asin(rim.call(a) as float)
			var f := (height - foot) / (PI * 0.5 - foot)
			var p := _at(a, sin(height), gap.call(a, f) + 0.0022)
			return p + Vector3(cos(turn), 0.0, -sin(turn)) * side
		_part("Band", _sheet(strap, 0.0022, 3, 60), bronze)
	# The nose guard hangs from the browband.
	var start := _at(0.0, rim.call(0.0) + 0.10, 0.0170)
	var guard := func(u: float, v: float) -> Vector3:
		var width := lerpf(0.0085, 0.0125, smoothstep(0.3, 1.0, v)) * (1.0 - 0.5 * smoothstep(0.92, 1.0, v))
		var x := (u - 0.5) * 2.0 * width
		return start + Vector3(x, -0.076 * v, 0.017 * smoothstep(0.0, 0.8, v) - 14.0 * x * x)
	_part("NoseGuard", _sheet(guard, 0.0030, 8, 20), bronze)


func _full_face() -> void:
	holding_gap = 0.12
	var rim := func(a: float) -> float: return _around(a, -0.93, -0.86, -0.72)
	var gap := func(a: float, v: float) -> float:
		# Rounder than the head, with a chin bar in front.
		return 0.030 + 0.004 * smoothstep(0.5, 1.0, v) + 0.034 * pow(_front(a), 1.5) * smoothstep(0.62, 0.30, v)
	var window := func(a: float, y: float) -> float:
		return Vector2(wrapf(a, -PI, PI) / 1.22, (y - 0.08) / 0.36).length() - 1.0
	var shell := _dome(rim, gap, 0.006, 64, COLUMNS * 2, func(a: float, y: float) -> bool: return window.call(a, y) < 0.0)
	_part("Shell", shell, _painted(Color(0.62, 0.05, 0.035), 0.05, 0.16, 1.0))
	var visor := func(u: float, v: float) -> Vector3:
		var a := lerpf(-1.32, 1.32, u)
		var y := lerpf(-0.33, 0.49, v)
		var f := (asin(y) - asin(rim.call(a))) / (PI * 0.5 - asin(rim.call(a)))
		return _at(a, y, gap.call(a, f) + 0.0042)
	var glass := _painted(Color(0.02, 0.022, 0.026, 0.93), 0.4, 0.06, 1.0)
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_part("Visor", _sheet(visor, 0.002, 48, 24), glass)
	for side: float in [1.0, -1.0]:
		_rivet(side * 1.42, 0.10, 0.0375, 0.013, _painted(Color(0.05, 0.05, 0.055), 0.2, 0.4))


func _headband() -> void:
	var low := func(a: float) -> float: return _around(a, 0.27, 0.04, -0.12)
	var high := func(a: float) -> float: return low.call(a) + 0.36
	var gap := func(_a: float, v: float) -> float: return 0.0056 + 0.0030 * sin(PI * v)
	_part("Band", _ring(low, high, gap, 0.0034, 14), _cloth(Color(0.80, 0.79, 0.75), 2, Vector2(240.0, 26.0)))
	for stripe: float in [0.11, 0.21]:
		var from := func(a: float) -> float: return low.call(a) + stripe
		var to := func(a: float) -> float: return low.call(a) + stripe + 0.045
		var on_top := func(_a: float, _v: float) -> float: return 0.0104
		_part("Stripe", _ring(from, to, on_top, 0.0012, 4), _cloth(Color(0.55, 0.06, 0.07), 2, Vector2(240.0, 5.0)))


func _crown() -> void:
	var gold := _painted(Color(1.0, 0.74, 0.30), 0.85, 0.28)
	var low := func(a: float) -> float: return _around(a, 0.36, 0.26, 0.16)
	var foot := func(u: float) -> Vector3: return _at(u * TAU, low.call(u * TAU), 0.0095)
	var wall := func(u: float, v: float) -> Vector3:
		var point := absf(fposmod(u * 8.0 + 0.5, 1.0) - 0.5) * 2.0 # 0 at a point, 1 between two
		var height := lerpf(0.064, 0.030, pow(point, 0.75))
		var base: Vector3 = foot.call(u)
		var out := Vector3(sin(u * TAU), 0.0, cos(u * TAU))
		return base + Vector3(0.0, height * v, 0.0) + out * (0.012 * v * v)
	_part("Wall", _sheet(wall, 0.0024, 240, 12, true), gold)
	for level: float in [0.0035, 0.0235]:
		var bead := func(u: float, v: float) -> Vector3:
			var base: Vector3 = foot.call(u)
			var out := Vector3(sin(u * TAU), 0.0, cos(u * TAU))
			return base + Vector3(0.0, level + sin(v * TAU) * 0.0026, 0.0) + out * (0.0015 + cos(v * TAU) * 0.0026)
		_part("Bead", _surface(bead, COLUMNS, 10), gold)
	var ruby := _painted(Color(0.45, 0.01, 0.03), 0.1, 0.06, 1.0)
	var sapphire := _painted(Color(0.02, 0.06, 0.42), 0.1, 0.06, 1.0)
	for i: int in range(16):
		var u := i / 16.0
		var base: Vector3 = foot.call(u)
		var out := Vector3(sin(u * TAU), 0.0, cos(u * TAU))
		var gem := SphereMesh.new()
		gem.radius = 0.0048 if i % 2 == 0 else 0.0034
		gem.height = gem.radius * 2.0
		_part("Gem", gem, ruby if i % 2 == 0 else sapphire).position = base + Vector3(0.0, 0.0135, 0.0) + out * 0.003
		if i % 2 == 0:
			var tip := SphereMesh.new()
			tip.radius = 0.0042
			tip.height = 0.0084
			_part("Tip", tip, gold).position = base + Vector3(0.0, 0.067, 0.0) + out * 0.013


# ----------------------------------------------------------------------------------------------------------------------
# Shapes
# ----------------------------------------------------------------------------------------------------------------------

## Blends values given for the front, the ears and the back.
static func _around(a: float, front: float, ears: float, back: float) -> float:
	var c := cos(a)
	return lerpf(ears, front if c > 0.0 else back, c * c)


static func _front(a: float) -> float:
	return smoothstep(0.2, 1.0, cos(a))


## A point `gap` above the head, at angle `a` and height `y` on the unit sphere.
func _at(a: float, y: float, gap: float) -> Vector3:
	var side := sqrt(maxf(1.0 - y * y, 0.0))
	var d := Vector3(sin(a) * side, y, cos(a) * side)
	var skull := 1.0 / (d / _radii).length()
	# The baked radii know the real head, but also contain the ears.
	skull = maxf(skull, _profile.sample_scalp_radius(d)) if y > 0.0 else skull
	return _center + d * (skull + gap)


## A bowl over the head, with an inner side and a rounded rim. rim(a) is the height of the edge, gap(a, v) the distance
## of the outer side from the head, with v from 0 at the rim to 1 on top. skip(a, y) cuts holes.
func _dome(rim: Callable, gap: Callable, thickness: float, rows: int, columns: int = COLUMNS, skip := Callable()) -> ArrayMesh:
	var point := func(u: float, v: float) -> Vector3:
		var a := u * TAU
		var inside := v < 0.5
		var f := clampf(absf(v - 0.5) * 2.0, 0.0, 1.0) # 0 at the rim
		var low := asin(rim.call(a) as float)
		var y := sin(lerpf(low, PI * 0.5, f))
		var wall := thickness * smoothstep(0.0, 0.04, f)
		var distance: float = gap.call(a, f)
		return _at(a, y, distance - thickness * 0.5 + (-wall if inside else wall) * 0.5)
	var hole := Callable()
	if skip.is_valid():
		hole = func(u: float, v: float) -> bool:
			var a := u * TAU
			var low := asin(rim.call(a) as float)
			return skip.call(a, sin(lerpf(low, PI * 0.5, absf(v - 0.5) * 2.0)))
	return _surface(point, columns, rows * 2, hole)


## A band around the head from low(a) to high(a).
func _ring(low: Callable, high: Callable, gap: Callable, thickness: float, rows: int) -> ArrayMesh:
	var band := func(u: float, v: float) -> Vector3:
		var a := u * TAU
		return _at(a, lerpf(low.call(a), high.call(a), v), gap.call(a, v))
	return _sheet(band, thickness, COLUMNS, rows, true)


## Gives the surface point(u, v) a back side.
static func _sheet(point: Callable, thickness: float, columns: int, rows: int, closed: bool = false) -> ArrayMesh:
	# v runs over the front, around the edge and over the back.
	var both := func(u: float, v: float) -> Vector3:
		var f := v * 2.0 if v <= 0.5 else 2.0 - v * 2.0
		var p: Vector3 = point.call(u, f)
		const E := 0.01
		var across: Vector3 = point.call(minf(u + E, 1.0), f) - point.call(maxf(u - E, 0.0), f)
		var along: Vector3 = point.call(u, minf(f + E, 1.0)) - point.call(u, maxf(f - E, 0.0))
		var n := along.cross(across)
		var edge := smoothstep(0.0, 0.06, f) * smoothstep(1.0, 0.94, f)
		if not closed:
			edge *= smoothstep(0.0, 0.03, u) * smoothstep(1.0, 0.97, u)
		return p + n.normalized() * (thickness * 0.5 * edge * (1.0 if v <= 0.5 else -1.0))
	return _surface(both, columns, rows * 2)


static func _surface(point: Callable, columns: int, rows: int, skip := Callable()) -> ArrayMesh:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	tool.set_smooth_group(0)
	for r: int in range(rows + 1):
		for c: int in range(columns + 1):
			var uv := Vector2(float(c) / columns, float(r) / rows)
			tool.set_uv(uv)
			# Rounded, so that front and back meet exactly at the edges and share their normals.
			tool.add_vertex((point.call(uv.x, uv.y) as Vector3).snappedf(0.00001))
	for r: int in range(rows):
		for c: int in range(columns):
			if skip.is_valid() and skip.call((c + 0.5) / columns, (r + 0.5) / rows):
				continue
			var i := r * (columns + 1) + c
			for k: int in [i, i + columns + 1, i + 1, i + 1, i + columns + 1, i + columns + 2]:
				tool.add_index(k)
	tool.generate_normals()
	tool.generate_tangents()
	return tool.commit()


func _rivet(a: float, y: float, gap: float, radius: float, material: Material) -> void:
	var head := SphereMesh.new()
	head.radius = radius
	head.height = radius * 1.3
	head.radial_segments = 16
	head.rings = 8
	var rivet := _part("Rivet", head, material)
	rivet.position = _at(a, y, gap)
	rivet.quaternion = Quaternion(Vector3.UP, (rivet.position - _center).normalized())


func _part(label: String, mesh: Mesh, material: Material) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	part.name = label
	part.mesh = mesh
	part.material_override = material
	add_child(part, true)
	return part


# ----------------------------------------------------------------------------------------------------------------------
# Materials
# ----------------------------------------------------------------------------------------------------------------------

## Weaves: 0 plain, 1 knit, 2 felt or terry, 3 twill.
static func _cloth(color: Color, weave: int, repeat: Vector2) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = CLOTH
	material.set_shader_parameter("color", color)
	material.set_shader_parameter("weave", weave)
	material.set_shader_parameter("repeat", repeat)
	return material


static func _painted(color: Color, metallic: float, roughness: float, clearcoat: float = 0.0) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.metallic = metallic
	material.roughness = roughness
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	if clearcoat > 0.0:
		material.clearcoat_enabled = true
		material.clearcoat = clearcoat
		material.clearcoat_roughness = 0.05
	return material
