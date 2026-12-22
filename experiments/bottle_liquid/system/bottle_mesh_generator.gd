class_name BottleMeshGenerator
extends RefCounted
## Builds everything the bottle renderer and the volume solver need from one lathe profile:
##  - a closed outer hull mesh (what gets rasterised),
##  - a (radius, height) signed-distance texture of the glass hull and the cavity, which the shader
##    ray traces, so glass, liquid and refraction all agree on the same geometry,
##  - the stopper mesh and a simplified shadow caster,
##  - the cavity as solid discs for the volume-conserving fill solver.
##
## Results are cached per shape: any number of bottles share one mesh and one texture.

enum BottleShape {
	WINE_BOTTLE = 0,
	BEER_BOTTLE = 1,
	POTION_FLASK = 2,
	WHISKEY_DECANTER = 3,
}

enum StopperStyle { CORK, CROWN_CAP, BAR_TOP }

## Spacing of the distance texture (m). Walls are 3 mm or more, so this resolves them.
const SDF_TEXEL: float = 0.00075
const SDF_PAD: float = 0.004
const VOLUME_SLABS: int = 32


## Everything generated for one shape. Lengths are metres in the bottle's local space, +Y up.
class BottleGeometry extends RefCounted:
	var hull_mesh: ArrayMesh
	var stopper_mesh: ArrayMesh
	var shadow_mesh: ArrayMesh
	var stopper_style: StopperStyle = StopperStyle.CORK
	## R = signed distance to the glass hull, G = signed distance to the cavity (negative inside).
	var sdf_texture: ImageTexture
	## xy = (radius, height) of the texture's origin, zw = 1 / its size in metres.
	var sdf_rect: Vector4
	var sdf_texel: float = SDF_TEXEL
	var sdf_fingerprint: int = 0
	var hull_min_y: float
	var hull_max_y: float
	var max_radius: float
	## Height of the stopper's underside; liquid can fill the cavity up to here.
	var cavity_min_y: float
	var cavity_max_y: float
	var cavity_max_radius: float
	## Solid discs (y centre, radius, thickness) whose signed volumes sum to the cavity. The domed base
	## (punt) is a second set of discs with negative volume.
	var slabs: Array[Vector3] = []
	var slab_volumes: PackedFloat32Array = PackedFloat32Array()
	var cavity_volume: float = 0.0


static var _cache: Dictionary = {}


static func generate(shape: BottleShape, radial_segments: int = 64) -> BottleGeometry:
	var key := Vector2i(int(shape), radial_segments)
	if _cache.has(key):
		return _cache[key] as BottleGeometry
	var geometry: BottleGeometry = _build(shape, radial_segments)
	_cache[key] = geometry
	return geometry


static func _build(shape: BottleShape, radial_segments: int) -> BottleGeometry:
	var g := BottleGeometry.new()
	var wall: float = 0.003
	var base: float = 0.005
	## Height of the dome in the middle of the base.
	var punt: float = 0.006
	var side: Array[Vector2] = []
	var stopper := PackedVector2Array()

	match shape:
		BottleShape.WINE_BOTTLE:
			wall = 0.0032
			base = 0.006
			punt = 0.020
			side = [
				Vector2(0.036, -0.155), Vector2(0.0375, -0.153), Vector2(0.038, -0.146), Vector2(0.038, -0.060),
				Vector2(0.038, 0.020), Vector2(0.0365, 0.044), Vector2(0.028, 0.066), Vector2(0.0175, 0.086),
				Vector2(0.0145, 0.110), Vector2(0.0140, 0.146), Vector2(0.0152, 0.1485), Vector2(0.0152, 0.156),
				Vector2(0.0142, 0.1585), Vector2(0.0138, 0.165),
			]
			g.stopper_style = StopperStyle.CORK
			stopper = PackedVector2Array([Vector2(0.0, 0.126), Vector2(0.0102, 0.126), Vector2(0.0104, 0.165),
				Vector2(0.0112, 0.168), Vector2(0.0112, 0.1735), Vector2(0.0104, 0.175), Vector2(0.0, 0.175)])
		BottleShape.BEER_BOTTLE:
			wall = 0.0028
			base = 0.005
			punt = 0.005
			side = [
				Vector2(0.027, -0.115), Vector2(0.0295, -0.113), Vector2(0.0305, -0.106), Vector2(0.0305, -0.050),
				Vector2(0.0305, 0.006), Vector2(0.0285, 0.028), Vector2(0.0210, 0.054), Vector2(0.0150, 0.078),
				Vector2(0.0130, 0.100), Vector2(0.0125, 0.1045), Vector2(0.0140, 0.1065), Vector2(0.0136, 0.1105),
				Vector2(0.0128, 0.1120), Vector2(0.0128, 0.115),
			]
			g.stopper_style = StopperStyle.CROWN_CAP
			stopper = PackedVector2Array([Vector2(0.0, 0.1125), Vector2(0.0129, 0.1125), Vector2(0.0152, 0.1105),
				Vector2(0.0160, 0.1108), Vector2(0.0150, 0.1152), Vector2(0.0138, 0.1170), Vector2(0.0, 0.1176)])
		BottleShape.POTION_FLASK:
			wall = 0.0032
			base = 0.005
			punt = 0.006
			side = [
				Vector2(0.030, -0.100), Vector2(0.036, -0.098), Vector2(0.054, -0.084), Vector2(0.066, -0.056),
				Vector2(0.069, -0.026), Vector2(0.063, 0.008), Vector2(0.044, 0.036), Vector2(0.024, 0.053),
				Vector2(0.0185, 0.066), Vector2(0.0180, 0.086), Vector2(0.0215, 0.092), Vector2(0.0225, 0.096),
				Vector2(0.0205, 0.100),
			]
			g.stopper_style = StopperStyle.CORK
			stopper = PackedVector2Array([Vector2(0.0, 0.080), Vector2(0.0140, 0.080), Vector2(0.0147, 0.098),
				Vector2(0.0166, 0.114), Vector2(0.0158, 0.116), Vector2(0.0, 0.1165)])
		BottleShape.WHISKEY_DECANTER:
			wall = 0.0042
			base = 0.013
			punt = 0.004
			side = [
				Vector2(0.044, -0.105), Vector2(0.0475, -0.102), Vector2(0.0490, -0.094), Vector2(0.0490, -0.040),
				Vector2(0.0490, 0.022), Vector2(0.0465, 0.040), Vector2(0.0360, 0.053), Vector2(0.0210, 0.062),
				Vector2(0.0170, 0.072), Vector2(0.0165, 0.090), Vector2(0.0200, 0.095), Vector2(0.0205, 0.100),
				Vector2(0.0190, 0.104),
			]
			g.stopper_style = StopperStyle.BAR_TOP
			stopper = PackedVector2Array([Vector2(0.0, 0.080), Vector2(0.0112, 0.080), Vector2(0.0118, 0.104),
				Vector2(0.0210, 0.1055), Vector2(0.0225, 0.109), Vector2(0.0215, 0.121), Vector2(0.0175, 0.126),
				Vector2(0.0, 0.127)])

	var side_curve: PackedVector2Array = _sample_catmull_profile(side, 14)
	var foot: Vector2 = side_curve[0]
	var top: Vector2 = side_curve[side_curve.size() - 1]
	g.hull_min_y = foot.y
	g.hull_max_y = top.y

	# Hull: dome under the base -> side -> rim -> closed across the mouth.
	var hull := PackedVector2Array()
	var foot_ring: float = foot.x - 0.004
	for i: int in range(9):
		var r: float = foot_ring * float(i) / 8.0
		hull.append(Vector2(r, foot.y + punt * (1.0 - pow(r / foot_ring, 2.0))))
	hull.append_array(side_curve)
	hull.append(Vector2(0.0, top.y))
	for p: Vector2 in hull:
		g.max_radius = maxf(g.max_radius, p.x)

	# Cavity: the side offset inwards by the wall thickness, a rounded heel, and a dome matching the base.
	var floor_y: float = foot.y + base
	var stopper_y: float = stopper[0].y
	var heel: float = 0.007
	var cavity_side := PackedVector2Array()
	for i: int in range(side_curve.size()):
		var p: Vector2 = side_curve[i]
		if p.y <= floor_y:
			continue
		var tangent: Vector2 = side_curve[mini(i + 1, side_curve.size() - 1)] - side_curve[maxi(i - 1, 0)]
		var normal: Vector2 = Vector2(tangent.y, -tangent.x).normalized()
		var r_in: float = p.x - wall / maxf(normal.x, 0.45)
		# The bore ignores the bulge of the lip.
		if not cavity_side.is_empty() and p.y > stopper_y:
			r_in = minf(r_in, cavity_side[cavity_side.size() - 1].x)
		var heel_t: float = clampf((p.y - floor_y) / heel, 0.0, 1.0)
		r_in -= heel * (1.0 - sqrt(heel_t * (2.0 - heel_t)))
		cavity_side.append(Vector2(maxf(r_in, 0.002), p.y))
	var floor_r: float = maxf(cavity_side[0].x - 0.002, 0.004)
	var cavity := PackedVector2Array()
	for i: int in range(9):
		var r: float = floor_r * float(i) / 8.0
		cavity.append(Vector2(r, floor_y + punt * (1.0 - pow(r / floor_r, 2.0))))
	cavity.append_array(cavity_side)
	var bore: float = cavity_side[cavity_side.size() - 1].x
	cavity.append(Vector2(bore, top.y + SDF_PAD * 2.0))
	cavity.append(Vector2(0.0, top.y + SDF_PAD * 2.0))

	g.cavity_min_y = floor_y
	g.cavity_max_y = stopper_y
	_build_slabs(g, cavity_side, floor_y, floor_r, punt)
	_bake_sdf(g, shape, _simplify(hull), _simplify(cavity))
	g.hull_mesh = _build_lathe_mesh(_simplify(hull, 3e-5), radial_segments)
	g.stopper_mesh = _build_lathe_mesh(stopper, 40)
	# Pulled in so it never shadows the lit side of the bottle it belongs to.
	var shadow := PackedVector2Array()
	for p: Vector2 in _simplify(hull, 3e-4):
		shadow.append(Vector2(p.x * 0.86, p.y))
	g.shadow_mesh = _build_lathe_mesh(shadow, 24)
	return g


static func _build_slabs(g: BottleGeometry, side: PackedVector2Array, floor_y: float, floor_r: float, punt: float) -> void:
	var dy: float = (g.cavity_max_y - floor_y) / float(VOLUME_SLABS)
	for i: int in range(VOLUME_SLABS):
		var y: float = floor_y + (float(i) + 0.5) * dy
		var r: float = _radius_at(side, y)
		g.cavity_max_radius = maxf(g.cavity_max_radius, r)
		g.slabs.append(Vector3(y, r, dy))
		g.slab_volumes.append(PI * r * r * dy)
	var punt_slabs: int = 6
	var pdy: float = punt / float(punt_slabs)
	for i: int in range(punt_slabs):
		var h: float = (float(i) + 0.5) * pdy
		var r: float = floor_r * sqrt(1.0 - h / punt)
		g.slabs.append(Vector3(floor_y + h, r, pdy))
		g.slab_volumes.append(-PI * r * r * pdy)
	for v: float in g.slab_volumes:
		g.cavity_volume += v


static func _radius_at(side: PackedVector2Array, y: float) -> float:
	if y <= side[0].y:
		return side[0].x
	for i: int in range(side.size() - 1):
		if y <= side[i + 1].y:
			return lerpf(side[i].x, side[i + 1].x, (y - side[i].y) / maxf(side[i + 1].y - side[i].y, 1e-6))
	return side[side.size() - 1].x


# --- Signed-distance texture ---------------------------------------------------------------------

## Drops points that lie within `tolerance` metres of a straight run; build time follows the point count.
static func _simplify(line: PackedVector2Array, tolerance: float = 5e-6) -> PackedVector2Array:
	var out := PackedVector2Array([line[0]])
	var start: int = 0
	for i: int in range(2, line.size()):
		var ab: Vector2 = line[i] - line[start]
		var straight: bool = ab.length_squared() > 1e-12
		for k: int in range(start + 1, i):
			if not straight or absf(ab.normalized().cross(line[k] - line[start])) > tolerance:
				straight = false
				break
		if not straight:
			out.append(line[i - 1])
			start = i - 1
	out.append(line[line.size() - 1])
	return out


## Folder of the distance fields that ship with the module. See save_baked_shapes().
static func _baked_path(shape: BottleShape) -> String:
	var script: Script = BottleMeshGenerator as Script
	var file: String = str(BottleShape.find_key(shape)).to_lower() + "_sdf.res"
	return script.resource_path.get_base_dir().path_join("baked").path_join(file)


## Changes whenever the outline or the texture layout does, so a stale file is never used.
static func _fingerprint(hull: PackedVector2Array, cavity: PackedVector2Array) -> int:
	var values := PackedInt32Array([roundi(SDF_TEXEL * 1e7), roundi(SDF_PAD * 1e7), hull.size(), cavity.size()])
	for line: PackedVector2Array in [hull, cavity]:
		for p: Vector2 in line:
			values.append(roundi(p.x * 1e5))
			values.append(roundi(p.y * 1e5))
	return hash(values)


## Writes the distance field of every shape next to this script. Run it again after changing an outline;
## until then the changed shape is baked when it is first used.
static func save_baked_shapes() -> Error:
	for shape: BottleShape in BottleShape.values():
		var path: String = _baked_path(shape)
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
		var image: Image = generate(shape).sdf_texture.get_image()
		image.set_meta("fingerprint", generate(shape).sdf_fingerprint)
		var error: Error = ResourceSaver.save(image, path, ResourceSaver.FLAG_COMPRESS)
		if error != OK:
			return error
	return OK


static func _load_baked(shape: BottleShape, fingerprint: int, width: int, height: int) -> Image:
	var path: String = _baked_path(shape)
	if not ResourceLoader.exists(path):
		return null
	var image := load(path) as Image
	if image == null or int(image.get_meta("fingerprint", 0)) != fingerprint or image.get_size() != Vector2i(width, height):
		return null
	return image


static func _bake_sdf(g: BottleGeometry, shape: BottleShape, hull: PackedVector2Array, cavity: PackedVector2Array) -> void:
	var width: int = ceili((g.max_radius + SDF_PAD) / SDF_TEXEL)
	var height: int = ceili((g.hull_max_y - g.hull_min_y + 2.0 * SDF_PAD) / SDF_TEXEL)
	var origin := Vector2(0.0, g.hull_min_y - SDF_PAD)
	g.sdf_rect = Vector4(origin.x, origin.y, 1.0 / (float(width) * SDF_TEXEL), 1.0 / (float(height) * SDF_TEXEL))
	g.sdf_fingerprint = _fingerprint(hull, cavity)
	var baked: Image = _load_baked(shape, g.sdf_fingerprint, width, height)
	if baked != null:
		g.sdf_texture = ImageTexture.create_from_image(baked)
		return
	# Rows are independent, so they run on the worker pool, each writing its own array.
	var rows: Array[PackedFloat32Array] = []
	rows.resize(height)
	var task: int = WorkerThreadPool.add_group_task(
		func(iy: int) -> void: rows[iy] = _bake_row(iy, width, origin, hull, cavity), height, -1, true, "Bottle SDF")
	WorkerThreadPool.wait_for_group_task_completion(task)
	var data := PackedFloat32Array()
	for row: PackedFloat32Array in rows:
		data.append_array(row)
	var image: Image = Image.create_from_data(width, height, false, Image.FORMAT_RGF, data.to_byte_array())
	g.sdf_texture = ImageTexture.create_from_image(image)


static func _bake_row(iy: int, width: int, origin: Vector2, hull: PackedVector2Array, cavity: PackedVector2Array) -> PackedFloat32Array:
	var row := PackedFloat32Array()
	row.resize(width * 2)
	var hull_bound: float = INF
	var cavity_bound: float = INF
	for ix: int in range(width):
		var p: Vector2 = origin + (Vector2(ix, iy) + Vector2(0.5, 0.5)) * SDF_TEXEL
		row[ix * 2] = _signed_distance(p, hull, hull_bound)
		row[ix * 2 + 1] = _signed_distance(p, cavity, cavity_bound)
		# One texel further on, the distance can have grown by at most one texel.
		hull_bound = absf(row[ix * 2]) + SDF_TEXEL * 1.01
		cavity_bound = absf(row[ix * 2 + 1]) + SDF_TEXEL * 1.01
	return row


## Distance to an open polyline whose two ends lie on the axis; the axis closes the shape.
## `bound` is a known upper limit of the distance, used to skip segments that are too far away.
static func _signed_distance(p: Vector2, line: PackedVector2Array, bound: float) -> float:
	var near: float = bound
	var best: float = bound * bound
	var inside: bool = false
	var a: Vector2 = line[0]
	for i: int in range(1, line.size()):
		var b: Vector2 = line[i]
		if (a.y > p.y) != (b.y > p.y) and p.x < a.x + (b.x - a.x) * (p.y - a.y) / (b.y - a.y):
			inside = not inside
		if not ((a.y > p.y + near and b.y > p.y + near) or (a.y < p.y - near and b.y < p.y - near)):
			var ab: Vector2 = b - a
			var ap: Vector2 = p - a
			var t: float = clampf(ap.dot(ab) / maxf(ab.length_squared(), 1e-14), 0.0, 1.0)
			var d: float = (ap - ab * t).length_squared()
			if d < best:
				best = d
				near = sqrt(d)
		a = b
	return -near if inside else near


# --- Lathe ---------------------------------------------------------------------------------------

static func _sample_catmull_profile(ctrl: Array[Vector2], subdiv: int) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i: int in range(ctrl.size() - 1):
		var p0: Vector2 = ctrl[maxi(0, i - 1)]
		var p3: Vector2 = ctrl[mini(ctrl.size() - 1, i + 2)]
		for s: int in range(subdiv):
			# Centripetal-style weights keep tight corners from overshooting into loops.
			var p: Vector2 = _centripetal(p0, ctrl[i], ctrl[i + 1], p3, float(s) / float(subdiv))
			out.append(Vector2(maxf(p.x, 0.0), p.y))
	out.append(ctrl[ctrl.size() - 1])
	return out


## Centripetal Catmull-Rom (Barry-Goldman form).
static func _centripetal(p0: Vector2, p1: Vector2, p2: Vector2, p3: Vector2, t: float) -> Vector2:
	var t0: float = 0.0
	var t1: float = t0 + sqrt(maxf(p0.distance_to(p1), 1e-5))
	var t2: float = t1 + sqrt(maxf(p1.distance_to(p2), 1e-5))
	var t3: float = t2 + sqrt(maxf(p2.distance_to(p3), 1e-5))
	var u: float = lerpf(t1, t2, t)
	var a1: Vector2 = p0.lerp(p1, (u - t0) / (t1 - t0))
	var a2: Vector2 = p1.lerp(p2, (u - t1) / (t2 - t1))
	var a3: Vector2 = p2.lerp(p3, (u - t2) / (t3 - t2))
	var b1: Vector2 = a1.lerp(a2, (u - t0) / (t2 - t0))
	var b2: Vector2 = a2.lerp(a3, (u - t1) / (t3 - t1))
	return b1.lerp(b2, (u - t1) / (t2 - t1))


static func _build_lathe_mesh(profile: PackedVector2Array, segs: int) -> ArrayMesh:
	var rings: int = profile.size()
	var stride: int = segs + 1
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	verts.resize(rings * stride)
	normals.resize(rings * stride)
	uvs.resize(rings * stride)

	var total_len: float = 0.0
	for ir: int in range(rings):
		var prev_p: Vector2 = profile[maxi(0, ir - 1)]
		var next_p: Vector2 = profile[mini(rings - 1, ir + 1)]
		if ir > 0:
			total_len += profile[ir].distance_to(prev_p)
		# The profile runs upwards on the outside, so its right-hand side is outward.
		var n2 := Vector2(next_p.y - prev_p.y, prev_p.x - next_p.x).normalized()
		if ir == 0:
			n2 = Vector2(0.0, -1.0)
		elif ir == rings - 1:
			n2 = Vector2(0.0, 1.0)
		for iseg: int in range(stride):
			var ang: float = TAU * float(iseg) / float(segs)
			var vi: int = ir * stride + iseg
			verts[vi] = Vector3(cos(ang) * profile[ir].x, profile[ir].y, sin(ang) * profile[ir].x)
			normals[vi] = Vector3(cos(ang) * n2.x, n2.y, sin(ang) * n2.x)
			uvs[vi] = Vector2(float(iseg) / float(segs), total_len)

	for ir: int in range(rings - 1):
		for iseg: int in range(segs):
			var a: int = ir * stride + iseg
			var c: int = a + stride
			indices.append_array(PackedInt32Array([a, c + 1, c, a, a + 1, c + 1]))

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
