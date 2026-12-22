class_name StrandHairShortGenerator
extends RefCounted
## Generates short cuts and facial hair.
##
## Long hair hides its roots; short hair is all roots. So everything here starts from a map of the skin that holds, for
## every spot, how dense and how long the hair is. Follicles are drawn from that map one by one (dense where the map is
## dense), and every strand gets its own length from it. That is what makes a hairline thin out and a fade fade.
##
## Strands follow the simulated guides like long hair does, but gather into small tufts of their own instead of
## snapping to a guide, and every strand leans a little its own way.

const CVS: int = StrandHairGenerator.CVS_PER_STRAND
const MAP_CELLS: int = 168
## Guides are built longer than the hair around them, because a strand can only be shorter than its guides.
const GUIDE_HEADROOM: float = 1.15
const ROOT_HEIGHT: float = 0.0004
const FLOATS_PER_TEXEL: int = 4
## Lean and tuft offsets stop growing with the length here, otherwise long beards would fray.
const MAX_LEAN_LENGTH: float = 0.035

## The hairline as seen from above the ears: degrees around the head (0 = face, 180 = nape), height of the line on a
## unit sphere around the cranium, and the width over which the hair thins out there. Drawn for ears that begin at
## DRAWN_EAR degrees; the part around the ear moves with the ear of the head.
const DRAWN_EAR: float = 94.0
const HAIRLINE: Array[Vector3] = [
	Vector3(0.0, 0.205, 0.11), Vector3(14.0, 0.215, 0.11), Vector3(30.0, 0.26, 0.12), Vector3(44.0, 0.30, 0.12),
	Vector3(54.0, 0.26, 0.11), Vector3(63.0, 0.12, 0.08), Vector3(71.0, 0.0, 0.07), Vector3(77.0, -0.10, 0.05),
	Vector3(80.0, -0.26, 0.05), Vector3(91.0, -0.30, 0.06), Vector3(94.0, -0.12, 0.035), Vector3(109.0, -0.12, 0.035),
	Vector3(117.0, -0.24, 0.045), Vector3(125.0, -0.46, 0.06), Vector3(142.0, -0.58, 0.10), Vector3(180.0, -0.60, 0.12),
]

enum Part { MUSTACHE, BEARD }


## Density, length and position of the hair over a patch of skin, on an equal-area map of the directions around a centre.
class SkinMap:
	extends RefCounted
	const SIDE: int = MAP_CELLS + 1

	var extent: float
	var axis: Vector3
	var right: Vector3
	var up: Vector3
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var density := PackedFloat32Array()
	var length := PackedFloat32Array()
	var part := PackedInt32Array()
	var ear_azimuth: float = DRAWN_EAR # degrees from the face to the front of the ear
	var ear_z: float = -INF
	var _areas := PackedFloat32Array()
	var _cumulative := PackedFloat32Array()
	var _rows := PackedFloat32Array()

	func _init(p_axis: Vector3, p_extent: float) -> void:
		axis = p_axis.normalized()
		extent = p_extent
		right = Vector3.UP.cross(axis) if absf(axis.y) < 0.9 else Vector3.RIGHT
		right = (right - axis * right.dot(axis)).normalized()
		up = axis.cross(right)

	## Direction of a point of the map, or zero outside of it.
	func direction(x: float, y: float) -> Vector3:
		var plane := Vector2(x, y) / MAP_CELLS * 2.0 * extent - Vector2(extent, extent)
		var r2 := plane.length_squared()
		if r2 > 3.9:
			return Vector3.ZERO
		return axis * (1.0 - r2 * 0.5) + (right * plane.x + up * plane.y) * sqrt(1.0 - r2 * 0.25)

	func copy() -> SkinMap:
		var other := SkinMap.new(axis, extent)
		other.points = points.duplicate()
		other.normals = normals.duplicate()
		other.density = density.duplicate()
		other.length = length.duplicate()
		other.part = part.duplicate()
		other._cumulative = _cumulative.duplicate()
		other._rows = _rows.duplicate()
		return other

	func measure() -> void:
		_areas.resize(MAP_CELLS * MAP_CELLS)
		for y: int in range(MAP_CELLS):
			for x: int in range(MAP_CELLS):
				var i := y * SIDE + x
				if maxf(maxf(density[i], density[i + 1]), maxf(density[i + SIDE], density[i + SIDE + 1])) <= 0.0:
					continue
				var a := points[i]
				_areas[y * MAP_CELLS + x] = (points[i + 1] - a).cross(points[i + SIDE] - a).length()

	## Prepares pick(). Follicles fall where the map is dense; evenness 0 spreads them over all hair alike.
	func prepare_picking(evenness: float) -> bool:
		_cumulative.resize(MAP_CELLS * MAP_CELLS)
		_rows.resize(MAP_CELLS)
		var total := 0.0
		for y: int in range(MAP_CELLS):
			for x: int in range(MAP_CELLS):
				var area := _areas[y * MAP_CELLS + x]
				if area > 0.0:
					var i := y * SIDE + x
					var mean := (density[i] + density[i + 1] + density[i + SIDE] + density[i + SIDE + 1]) * 0.25
					total += area * pow(mean, evenness)
				_cumulative[y * MAP_CELLS + x] = total
			_rows[y] = total
		return total > 0.0

	## Point of the map (in cells) for two numbers between 0 and 1. Evenly spread numbers give evenly spread hair.
	func pick(u: float, v: float) -> Vector2:
		var row := mini(_rows.bsearch(u * _rows[-1], false), MAP_CELLS - 1)
		var row_start := _rows[row - 1] if row > 0 else 0.0
		var row_mass := _rows[row] - row_start
		var in_row := (u * _rows[-1] - row_start) / maxf(row_mass, 1e-12)
		var target := row_start + v * row_mass
		var cell := clampi(_cumulative.bsearch(target, false), row * MAP_CELLS, (row + 1) * MAP_CELLS - 1)
		var cell_start := _cumulative[cell - 1] if cell > 0 else 0.0
		var in_cell := (target - cell_start) / maxf(_cumulative[cell] - cell_start, 1e-12)
		return Vector2(cell % MAP_CELLS + clampf(in_cell, 0.0, 1.0), row + clampf(in_row, 0.0, 1.0))


## Finds the points near a spot of the map. Every cell lists the points in it and in the eight cells around it.
class Buckets:
	extends RefCounted
	var side: int
	var scale: float
	var starts := PackedInt32Array()
	var items := PackedInt32Array()

	func _init(spots: PackedVector2Array = PackedVector2Array()) -> void:
		side = maxi(int(sqrt(spots.size() * 1.3)), 1)
		scale = float(side) / MAP_CELLS
		var cells: Array[PackedInt32Array] = []
		cells.resize(side * side)
		for i: int in range(spots.size()):
			var x := clampi(int(spots[i].x * scale), 0, side - 1)
			var y := clampi(int(spots[i].y * scale), 0, side - 1)
			cells[y * side + x].append(i)
		starts.append(0)
		for y: int in range(side):
			for x: int in range(side):
				for ny: int in range(maxi(y - 1, 0), mini(y + 2, side)):
					for nx: int in range(maxi(x - 1, 0), mini(x + 2, side)):
						items.append_array(cells[ny * side + nx])
				starts.append(items.size())

	func copy() -> Buckets:
		var other := Buckets.new()
		other.side = side
		other.scale = scale
		other.starts = starts.duplicate()
		other.items = items.duplicate()
		return other


## Everything the strand threads read.
class Job:
	extends RefCounted
	var profile: StrandHairProfile
	var map: SkinMap
	var guide_spots := PackedVector2Array()
	var guide_roots := PackedVector3Array()
	var guide_parts := PackedInt32Array()
	var guide_lengths := PackedFloat32Array()
	var guide_buckets: Buckets
	var tuft_spots := PackedVector2Array()
	var tuft_points := PackedVector3Array()
	var tuft_parts := PackedInt32Array()
	var tuft_leans := PackedVector3Array()
	var tuft_buckets: Buckets

	## Threads that read the same arrays wait for each other's reference counting, so each one gets its own.
	func copy() -> Job:
		var other := Job.new()
		other.profile = profile
		other.map = map.copy()
		other.guide_roots = guide_roots.duplicate()
		other.guide_parts = guide_parts.duplicate()
		other.guide_lengths = guide_lengths.duplicate()
		other.guide_buckets = guide_buckets.copy()
		other.tuft_points = tuft_points.duplicate()
		other.tuft_parts = tuft_parts.duplicate()
		other.tuft_leans = tuft_leans.duplicate()
		other.tuft_buckets = tuft_buckets.copy()
		return other


static func generate(profile: StrandHairProfile) -> StrandHairGenerator.GroomData:
	var data := StrandHairGenerator.GroomData.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = profile.groom_seed
	var map := _build_map(profile)
	map.measure()
	data.undercoat_mesh = _build_undercoat(map, profile)
	if not map.prepare_picking(0.3):
		return data

	var job := Job.new()
	job.profile = profile
	job.map = map
	data.guide_count = clampi(profile.guide_count, 48, 512)
	_build_guides(data, job, rng)
	map.prepare_picking(1.0)
	_place_tufts(job, rng)
	data.render_strand_count = clampi(profile.render_strand_count, 256, StrandHairGenerator.MAX_STRANDS)
	_build_strands(data, job)
	return data


# ----------------------------------------------------------------------------------------------------------------------
# Skin map
# ----------------------------------------------------------------------------------------------------------------------

static func _build_map(profile: StrandHairProfile) -> SkinMap:
	var facial := profile.is_facial_hair
	var map := SkinMap.new(Vector3(0.0, -0.35, 0.94), 1.8) if facial else SkinMap.new(Vector3(0.0, 0.97, -0.24), 1.75)
	var total := SkinMap.SIDE * SkinMap.SIDE
	map.points.resize(total)
	map.normals.resize(total)
	map.density.resize(total)
	map.length.resize(total)
	map.part.resize(total)
	if profile.body_field != null and profile.body_field.is_valid():
		profile.body_field.sample(Vector3.ZERO) # unpacks the field before several threads read it
	var noise := FastNoiseLite.new()
	noise.seed = profile.groom_seed
	noise.frequency = 1.0
	noise.fractal_octaves = 2

	_find_ear(map, profile)
	var rows: Array[Array] = []
	rows.resize(SkinMap.SIDE)
	_run_parallel(SkinMap.SIDE, func(y: int) -> void: rows[y] = _map_row(map, y, profile, noise))
	for y: int in range(SkinMap.SIDE):
		var row: Array = rows[y]
		var points: PackedVector3Array = row[0]
		var values: PackedVector3Array = row[1]
		for x: int in range(SkinMap.SIDE):
			var i := y * SkinMap.SIDE + x
			map.points[i] = points[x]
			map.density[i] = values[x].x
			map.length[i] = values[x].y
			map.part[i] = int(values[x].z)

	var center := profile.face_center if facial else profile.scalp_center
	var last := SkinMap.SIDE - 1
	for y: int in range(SkinMap.SIDE):
		for x: int in range(SkinMap.SIDE):
			var i := y * SkinMap.SIDE + x
			var out := map.points[i] - center
			if not facial:
				# The ellipsoid is smoother than the baked radii.
				map.normals[i] = (out / (profile.scalp_radii * profile.scalp_radii)).normalized()
				continue
			var across := map.points[y * SkinMap.SIDE + mini(x + 2, last)] - map.points[y * SkinMap.SIDE + maxi(x - 2, 0)]
			var along := map.points[mini(y + 2, last) * SkinMap.SIDE + x] - map.points[maxi(y - 2, 0) * SkinMap.SIDE + x]
			var normal := across.cross(along)
			normal = normal.normalized() if normal.length_squared() > 1e-14 else out.normalized()
			map.normals[i] = normal if normal.dot(out) >= 0.0 else -normal
	return map


## Returns [points, values] of one row; values hold density, length in metres and part.
static func _map_row(map: SkinMap, y: int, profile: StrandHairProfile, noise: FastNoiseLite) -> Array:
	var points := PackedVector3Array()
	var values := PackedVector3Array()
	points.resize(SkinMap.SIDE)
	values.resize(SkinMap.SIDE)
	for x: int in range(SkinMap.SIDE):
		var d := map.direction(x, y)
		if d == Vector3.ZERO:
			points[x] = profile.face_center if profile.is_facial_hair else profile.scalp_center
			continue
		if profile.is_facial_hair:
			points[x] = _on_skin(profile.sample_face_surface_point(d, ROOT_HEIGHT), profile.face_center, d, profile.body_field)
			values[x] = _facial_hair_at(points[x], map, profile, noise)
		else:
			points[x] = _on_skin(profile.sample_scalp_surface_point(d, ROOT_HEIGHT), profile.scalp_center, d, profile.body_field)
			values[x] = _scalp_hair_at(d, map.ear_azimuth, profile, noise)
	return [points, values]


## Goes around the head at the height of the ear until the surface jumps outwards.
static func _find_ear(map: SkinMap, profile: StrandHairProfile) -> void:
	var field := profile.body_field
	if field == null or not field.is_valid():
		return
	const STEP := 1.5
	const EAR_LEAN := 9.0 # from the front of the ear to where it stands out
	var before := PackedFloat32Array()
	for i: int in range(28):
		var azimuth := 76.0 + i * STEP
		var radius := 0.0
		for height: float in [-0.28, -0.36, -0.44]:
			radius += _trace(profile.scalp_center, _around(azimuth, height), field).distance_to(profile.scalp_center) / 3.0
		before.append(radius)
		if i >= 3 and radius - before[i - 3] > 0.0045:
			map.ear_azimuth = azimuth - EAR_LEAN
			map.ear_z = _trace(profile.scalp_center, _around(map.ear_azimuth, -0.36), field).z
			return


static func _around(azimuth: float, height: float) -> Vector3:
	var a := deg_to_rad(azimuth)
	return Vector3(sin(a), 0.0, cos(a)) * sqrt(1.0 - height * height) + Vector3(0.0, height, 0.0)


## The baked radii are several millimetres off around the ears and useless where a ray leaves through another part of the
## head. There the skin is searched from outside.
static func _on_skin(point: Vector3, center: Vector3, d: Vector3, field: StrandHairBodyField) -> Vector3:
	if field == null or not field.is_valid() or absf(field.sample(point) - ROOT_HEIGHT) < 0.0012:
		return point
	return _trace(center, d, field)


## The skin in direction d, searched from outside.
static func _trace(center: Vector3, d: Vector3, field: StrandHairBodyField) -> Vector3:
	var radius := 0.17
	while radius > 0.03:
		var height := field.sample(center + d * radius) - ROOT_HEIGHT
		if height < 0.0001:
			break
		radius -= clampf(height * 0.8, 0.0002, 0.02)
	return center + d * radius


## Signed distance from the hairline on the unit sphere (positive inside the hair) and the feather width there.
static func _hairline_distance(d: Vector3, ear_azimuth: float) -> Vector2:
	var azimuth := rad_to_deg(atan2(absf(d.x), d.z))
	if azimuth < ear_azimuth:
		azimuth -= (ear_azimuth - DRAWN_EAR) * smoothstep(40.0, 72.0, azimuth)
	else:
		azimuth -= (ear_azimuth - DRAWN_EAR) * smoothstep(175.0, 125.0, azimuth)
	var spot := Vector2(deg_to_rad(azimuth), d.y)
	var stretch := Vector2(sqrt(maxf(1.0 - d.y * d.y, 0.05)), 1.0)
	var nearest := 10.0
	var line := 0.0
	var feather := 0.1
	for i: int in range(1, HAIRLINE.size()):
		var a := HAIRLINE[i - 1]
		var b := HAIRLINE[i]
		var from := (Vector2(deg_to_rad(a.x), a.y) - spot) * stretch
		var to := (Vector2(deg_to_rad(b.x), b.y) - spot) * stretch
		nearest = minf(nearest, Geometry2D.get_closest_point_to_segment(Vector2.ZERO, from, to).length())
		if azimuth >= a.x and azimuth <= b.x:
			var f := (azimuth - a.x) / (b.x - a.x)
			line = lerpf(a.y, b.y, f)
			feather = lerpf(a.z, b.z, f)
	return Vector2(nearest if d.y > line else -nearest, feather)


static func _scalp_hair_at(d: Vector3, ear_azimuth: float, profile: StrandHairProfile, noise: FastNoiseLite) -> Vector3:
	var edge := _hairline_distance(d, ear_azimuth)
	if edge.x < -0.06:
		return Vector3.ZERO
	var ragged := edge.x + 0.022 * noise.get_noise_3dv(d * 16.0) + 0.012 * noise.get_noise_3dv(d * 47.0)
	var density := smoothstep(-0.015, edge.y, ragged)
	var length := lerpf(0.35, 1.0, smoothstep(0.0, edge.y * 1.4, edge.x))
	match profile.style_preset:
		StrandHairProfile.StylePreset.BUZZ_CUT:
			length *= lerpf(0.62, 1.0, smoothstep(-0.25, 0.35, d.y))
		StrandHairProfile.StylePreset.HIGH_TIGHT_FADE:
			var top := _top_of_head(d, 0.34, 0.66)
			var fade := smoothstep(-0.06, 0.44, d.y)
			length *= lerpf(lerpf(0.055, 0.42, fade * fade), 1.0, top)
			density *= lerpf(0.0, 1.0, smoothstep(-0.20, 0.32, d.y + 0.03 * noise.get_noise_3dv(d * 9.0)))
		StrandHairProfile.StylePreset.CLASSIC_CREW_CUT:
			var top := _top_of_head(d, 0.26, 0.60)
			var sides := lerpf(0.10, 0.36, smoothstep(-0.40, 0.34, d.y))
			length *= lerpf(sides, lerpf(0.52, 1.0, smoothstep(-0.45, 0.62, d.z)), top)
			density *= lerpf(0.45, 1.0, smoothstep(-0.48, -0.05, d.y))
		StrandHairProfile.StylePreset.SWEPT_POMPADOUR:
			var top := _top_of_head(d, 0.24, 0.56)
			var sides := lerpf(0.06, 0.20, smoothstep(-0.40, 0.30, d.y))
			length *= lerpf(sides, lerpf(0.50, 1.08, smoothstep(-0.25, 0.60, d.z)), top)
			density *= lerpf(0.5, 1.0, smoothstep(-0.48, -0.05, d.y))
		StrandHairProfile.StylePreset.LAYERED_PIXIE:
			length *= lerpf(0.26, lerpf(1.0, 0.62, smoothstep(0.0, 0.7, d.z)), smoothstep(-0.38, 0.62, d.y))
	return Vector3(density, length * profile.strand_length, 0.0)


## 1 on top of the head, 0 on the sides and the back, with a soft step in between.
static func _top_of_head(d: Vector3, low: float, high: float) -> float:
	return smoothstep(low, high, d.y - 0.10 * smoothstep(0.35, 0.85, absf(d.x)))


## Density, length and part of the facial hair at a point of the face.
static func _facial_hair_at(p: Vector3, map: SkinMap, profile: StrandHairProfile, noise: FastNoiseLite) -> Vector3:
	var style := profile.facial_style
	var ax := absf(p.x)
	var front := p.z - profile.face_center.z
	var mouth_w := profile.face_mouth_half_w
	var jaw_z := profile.face_jaw_back_z
	var y := p.y + 0.0016 * noise.get_noise_3dv(p * 190.0) + 0.0008 * noise.get_noise_3dv(p * 520.0)
	if y > profile.face_cheek_top_y + 0.04 or y < profile.face_neck_cut_y - 0.008 or p.z < jaw_z - 0.004:
		return Vector3.ZERO

	# Lips stay free.
	var lip_height := maxf((profile.face_lip_top_y - profile.face_lip_bot_y) * 0.5, 0.007)
	var lips := Vector2(ax / (mouth_w * 1.02), (y - (profile.face_lip_top_y + profile.face_lip_bot_y) * 0.5) / lip_height).length()
	var off_lips := smoothstep(0.96, 1.14, lips) if front > 0.02 else 1.0

	# Upper lip. The hair starts at the lip and ends under the nose, a little lower towards the corners of the mouth.
	var only_mustache := style == StrandHairProfile.FacialStyle.CHEVRON_MUSTACHE or style == StrandHairProfile.FacialStyle.HANDLEBAR_MUSTACHE
	var reach := mouth_w * (1.24 if only_mustache else 1.36)
	var drop := 0.011 * smoothstep(mouth_w * 0.35, reach, ax)
	var under_nose := profile.face_nose_base_y - 0.0015 - drop
	var mustache := 0.0
	if front > 0.022:
		mustache = (smoothstep(under_nose + 0.0015, under_nose - 0.0025, y)
				* smoothstep(-0.0025, 0.001, y - profile.face_lip_top_y + drop * 1.15)
				* smoothstep(reach, reach * 0.78, ax)
				* lerpf(0.8, 1.0, smoothstep(0.0005, 0.005, ax)) * off_lips)

	var beard := 0.0
	var on_jaw := smoothstep(profile.face_lip_top_y, profile.face_chin_y + 0.004, y)
	var middle := (profile.face_lip_top_y + profile.face_chin_y) * 0.5
	if style == StrandHairProfile.FacialStyle.GOATEE_VAN_DYKE:
		# Two strips next to the mouth and the chin, inside one rounded outline.
		var outline := Vector2(ax / (mouth_w * lerpf(1.42, 1.12, on_jaw)), (y - middle) / (absf(profile.face_chin_y - middle) + 0.014)).length()
		beard = smoothstep(1.0, 0.84, outline) * smoothstep(0.012, 0.022, front)
	elif not only_mustache:
		# The front of the ear, and the back of the jaw below it.
		var ear := lerpf(jaw_z, maxf(map.ear_z, jaw_z), smoothstep(profile.face_mouth_y, profile.face_lip_top_y + 0.01, y))
		var throat := maxf(smoothstep(-0.004, 0.008, front), smoothstep(profile.face_chin_y + 0.006, profile.face_chin_y + 0.016, y))
		# From the sideburn the cheek line drops to the corner of the mustache.
		var behind := smoothstep(ear + 0.032, ear + 0.018, p.z)
		var along := clampf((p.z - jaw_z - 0.030) / maxf(profile.face_center.z + 0.048 - jaw_z - 0.030, 0.02), 0.0, 1.0)
		var cheek_line := lerpf(profile.face_cheek_top_y - 0.006, profile.face_lip_top_y + 0.002, pow(along, 0.8))
		cheek_line = lerpf(cheek_line, profile.face_cheek_top_y + 0.034, behind)
		var neck_line := lerpf(profile.face_chin_y + 0.008, profile.face_neck_cut_y, smoothstep(0.0, 0.055, p.z - jaw_z))
		beard = (smoothstep(cheek_line + 0.001, cheek_line - 0.009, y) * smoothstep(neck_line, neck_line + 0.012, y)
				* smoothstep(ear, ear + 0.006, p.z) * throat)
		if style == StrandHairProfile.FacialStyle.MUTTON_CHOPS:
			beard *= maxf(smoothstep(mouth_w * 1.05, mouth_w * 1.3, ax), smoothstep(middle, middle + 0.012, y))
	# The two spots beside the soul patch, where hardly any beard grows.
	var bare := Vector2((ax - mouth_w * 0.52) / (mouth_w * 0.36), (y - profile.face_lip_bot_y + 0.005) / 0.006).length()
	beard *= off_lips * lerpf(0.25, 1.0, smoothstep(0.4, 1.2, bare))

	var is_mustache := mustache > beard * 0.6 and y > (profile.face_lip_top_y + profile.face_lip_bot_y) * 0.5
	var density := maxf(mustache, beard)
	if density <= 0.0:
		return Vector3(0.0, profile.strand_length * 0.4, Part.MUSTACHE if is_mustache else Part.BEARD)
	density *= clampf(1.0 + 0.35 * noise.get_noise_3dv(p * 90.0), 0.0, 1.0)

	var length := lerpf(0.45, 1.0, smoothstep(0.0, 0.8, density))
	match style:
		StrandHairProfile.FacialStyle.HANDLEBAR_MUSTACHE:
			length = 1.0
		StrandHairProfile.FacialStyle.GOATEE_VAN_DYKE:
			length *= 0.50 if is_mustache else lerpf(0.40, 1.0, on_jaw * smoothstep(mouth_w * 1.3, mouth_w * 0.3, ax))
		StrandHairProfile.FacialStyle.SHORT_BOXED_BEARD:
			length *= 0.55 if is_mustache else lerpf(0.30, 1.0, on_jaw * smoothstep(-0.005, 0.045, front) * 0.6 + on_jaw * 0.4)
		StrandHairProfile.FacialStyle.MUTTON_CHOPS:
			length *= 0.55 if is_mustache else lerpf(0.30, 1.0, smoothstep(profile.face_cheek_top_y + 0.01, middle, y))
		StrandHairProfile.FacialStyle.FULL_LUMBERJACK:
			length *= 0.24 if is_mustache else lerpf(0.10, 1.0, on_jaw * smoothstep(-0.03, 0.045, front))
		StrandHairProfile.FacialStyle.VIKING_LONG_BEARD:
			length *= 0.17 if is_mustache else lerpf(0.05, 1.0, on_jaw * smoothstep(-0.025, 0.05, front))
	return Vector3(density, length * profile.strand_length, Part.MUSTACHE if is_mustache else Part.BEARD)


## A tint on the skin below the hair: the follicles themselves, and the shade between the strands.
static func _build_undercoat(map: SkinMap, profile: StrandHairProfile) -> ArrayMesh:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var slots := PackedInt32Array()
	slots.resize(SkinMap.SIDE * SkinMap.SIDE)
	slots.fill(-1)
	for y: int in range(MAP_CELLS):
		for x: int in range(MAP_CELLS):
			var i := y * SkinMap.SIDE + x
			var corners := PackedInt32Array([i, i + 1, i + SkinMap.SIDE + 1, i + SkinMap.SIDE])
			if map.density[corners[0]] + map.density[corners[1]] + map.density[corners[2]] + map.density[corners[3]] <= 0.0:
				continue
			for c: int in corners:
				if slots[c] < 0:
					slots[c] = vertices.size()
					vertices.append(map.points[c])
					normals.append(map.normals[c])
					colors.append(Color(1.0, 1.0, 1.0, map.density[c] * profile.undercoat_strength))
			for corner: int in [0, 1, 2, 0, 2, 3]:
				indices.append(slots[corners[corner]])
	var mesh := ArrayMesh.new()
	if indices.is_empty():
		return mesh
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


# ----------------------------------------------------------------------------------------------------------------------
# Guides
# ----------------------------------------------------------------------------------------------------------------------

static func _build_guides(data: StrandHairGenerator.GroomData, job: Job, rng: RandomNumberGenerator) -> void:
	var profile := job.profile
	var map := job.map
	var count := data.guide_count
	data.rest_local_pos.resize(count * CVS * 4)
	data.rest_seg_len.resize(count * CVS * 4)
	data.rest_local_dir.resize(count * CVS * 4)
	data.guide_meta.resize(count * 4)
	var box := AABB()
	var start := Vector2(rng.randf(), rng.randf())
	for g: int in range(count):
		var spot := map.pick(fposmod(start.x + g * 0.7548776662, 1.0), fposmod(start.y + g * 0.5698402910, 1.0))
		var node := roundi(spot.y) * SkinMap.SIDE + roundi(spot.x)
		var root := map.points[node]
		var normal := map.normals[node]
		# The waxed strand of a handlebar ends in one point, so all of its hair has to be as long as its guides.
		var headroom := 1.0 if profile.facial_style == StrandHairProfile.FacialStyle.HANDLEBAR_MUSTACHE else GUIDE_HEADROOM
		var length := map.length[node] * headroom
		var part := map.part[node]
		job.guide_spots.append(Vector2(node % SkinMap.SIDE, floori(float(node) / SkinMap.SIDE)))
		job.guide_roots.append(root)
		job.guide_parts.append(part)
		job.guide_lengths.append(length)

		var curve: PackedVector3Array
		var pins: PackedFloat32Array
		if profile.is_facial_hair:
			curve = _facial_curve(root, normal, part, length, profile, rng)
			var loose := part == Part.BEARD and profile.strand_length > 0.06
			pins = PackedFloat32Array([1.0, 0.45, 0.0]) if loose else PackedFloat32Array([1.0, 0.72, 0.28])
			pins.resize(CVS)
		else:
			var d := (root - profile.scalp_center).normalized()
			if profile.style_preset == StrandHairProfile.StylePreset.SWEPT_POMPADOUR:
				curve = _pompadour_curve(root, normal, d, length, profile, rng)
			else:
				curve = _cropped_curve(root, normal, d, length, profile, rng)
			pins = StrandHairGenerator._build_stiffness_masks(profile, 0.0 if d.z > 0.28 and d.y < 0.78 else 1.0, false)
		var seed_value := rng.randi() & 0x7FFFFFFF
		StrandHairGenerator._lay_on_body(curve, pins, profile, seed_value)

		var bends := StrandHairGenerator._compute_bishop_local_dirs(curve, normal)
		data.guide_meta[g * 4 + 1] = part
		data.guide_meta[g * 4 + 3] = seed_value
		for c: int in range(CVS):
			var p := curve[c]
			box = AABB(p, Vector3.ZERO) if g == 0 and c == 0 else box.expand(p)
			var o := (g * CVS + c) * 4
			data.rest_local_pos[o] = p.x
			data.rest_local_pos[o + 1] = p.y
			data.rest_local_pos[o + 2] = p.z
			data.rest_local_pos[o + 3] = pins[c]
			data.rest_seg_len[o] = p.x
			data.rest_seg_len[o + 1] = p.y
			data.rest_seg_len[o + 2] = p.z
			data.rest_seg_len[o + 3] = maxf(p.distance_to(curve[c - 1]), 0.0001) if c > 0 else 0.0
			data.rest_local_dir[o] = bends[c].x
			data.rest_local_dir[o + 1] = bends[c].y
			data.rest_local_dir[o + 2] = bends[c].z
			data.rest_local_dir[o + 3] = 1.0
	job.guide_buckets = Buckets.new(job.guide_spots)
	data.local_aabb = box.grow(profile.strand_length * 0.8 + 0.12)


## Buzz cut, fade, crew cut and pixie: hair that leaves the skin at an angle, settles towards it and follows the head.
static func _cropped_curve(
		root: Vector3, normal: Vector3, d: Vector3, length: float, profile: StrandHairProfile, rng: RandomNumberGenerator) -> PackedVector3Array:
	# Hair grows away from a whorl at the back of the crown.
	var whorl := Vector3(0.20, 0.76, -0.62).normalized()
	var away := (d - whorl * d.dot(whorl)).normalized()
	var growth := (away * 0.90 + normal.cross(away) * 0.34).normalized()
	var top := _top_of_head(d, 0.26, 0.60)
	var flow := growth
	var lift := Vector2(0.8, 0.6) # angle to the skin at the root and at the tip
	match profile.style_preset:
		StrandHairProfile.StylePreset.BUZZ_CUT:
			flow = Vector3(d.x * 0.1, -0.95, -0.10).lerp(growth, smoothstep(0.10, 0.60, d.y))
			lift = Vector2(0.70, 0.45)
		StrandHairProfile.StylePreset.HIGH_TIGHT_FADE:
			flow = Vector3(d.x * 0.1, -0.95, -0.18).lerp(growth.lerp(Vector3(0.18, 0.05, 0.95), smoothstep(-0.45, 0.25, d.z)), top)
			lift = Vector2(0.60, 0.45).lerp(Vector2(0.95, 0.55), top)
		StrandHairProfile.StylePreset.CLASSIC_CREW_CUT:
			var front := smoothstep(0.10, 0.72, d.z)
			var brushed := growth.lerp(Vector3(0.30, 0.10, 0.90), smoothstep(-0.45, 0.10, d.z)).lerp(Vector3(0.62, 0.60, -0.10), front)
			flow = Vector3(d.x * 0.1, -0.93, -0.25).lerp(brushed, top)
			lift = Vector2(0.50, 0.28).lerp(Vector2(0.95, 0.42).lerp(Vector2(1.20, 0.75), front), top)
		StrandHairProfile.StylePreset.LAYERED_PIXIE:
			# Side part: the hair falls away from it to both sides, the fringe sweeps across the forehead.
			var side := lerpf(-1.0, 1.0, smoothstep(-0.10, 0.10, root.x - profile.part_offset_x))
			var fringe := smoothstep(0.05, 0.70, d.z)
			var crown := Vector3(side * 0.62, -0.42, -0.42).lerp(Vector3(side * 0.86, -0.30, 0.34), fringe)
			flow = Vector3(d.x * 0.2, -0.95, -0.12).lerp(crown, smoothstep(-0.05, 0.42, d.y))
			lift = Vector2(0.34, 0.06).lerp(Vector2(0.62, 0.02), smoothstep(0.3, 0.8, d.y))
	flow = flow.normalized()

	var curve := PackedVector3Array()
	curve.resize(CVS)
	curve[0] = root
	var step := length / (CVS - 1)
	var turn := rng.randf_range(-0.16, 0.16)
	var phase := rng.randf() * TAU
	var p := root
	for i: int in range(1, CVS):
		var t := float(i) / (CVS - 1)
		var out := normal if i == 1 else ((p - profile.scalp_center) / (profile.scalp_radii * profile.scalp_radii)).normalized()
		var along := flow - out * flow.dot(out)
		along = along.normalized() if along.length_squared() > 1e-4 else growth
		along = along.rotated(out, turn * (0.5 + t) + profile.wave_amplitude * 40.0 * sin(t * TAU * profile.wave_frequency + phase))
		var angle := lerpf(lift.x, lift.y, sqrt(t))
		p += (along * cos(angle) + out * sin(angle)) * step
		curve[i] = p
	return curve


## Hair on top rises off the forehead, rolls over and lies down towards the crown; the sides are combed back.
static func _pompadour_curve(
		root: Vector3, normal: Vector3, d: Vector3, length: float, profile: StrandHairProfile, rng: RandomNumberGenerator) -> PackedVector3Array:
	var top := _top_of_head(d, 0.24, 0.56)
	var front := smoothstep(-0.10, 0.62, d.z)
	var combed := Vector3(d.x * 0.15, -0.50, -0.85).lerp(Vector3(0.22, 0.0, -0.95), top).normalized()
	var root_angle := lerpf(0.30, lerpf(0.50, 1.22, front), top)
	var tip_angle := lerpf(0.10, lerpf(0.02, -0.30, front), top)
	var curve := PackedVector3Array()
	curve.resize(CVS)
	curve[0] = root
	var step := length / (CVS - 1)
	var turn := rng.randf_range(-0.09, 0.09)
	var p := root
	for i: int in range(1, CVS):
		var t := float(i) / (CVS - 1)
		var out := normal if i == 1 else ((p - profile.scalp_center) / (profile.scalp_radii * profile.scalp_radii)).normalized()
		var along := combed - out * combed.dot(out)
		along = along.normalized() if along.length_squared() > 1e-4 else combed
		along = along.rotated(out, turn * (0.5 + t))
		var angle := lerpf(root_angle, tip_angle, smoothstep(0.0, 0.75, t))
		p += (along * cos(angle) + out * sin(angle)) * step
		curve[i] = p
	return curve


static func _facial_curve(
		root: Vector3, normal: Vector3, part: int, length: float, profile: StrandHairProfile, rng: RandomNumberGenerator) -> PackedVector3Array:
	var style := profile.facial_style
	if style == StrandHairProfile.FacialStyle.HANDLEBAR_MUSTACHE:
		return _handlebar_curve(root, profile, rng)
	var across := clampf(root.x / maxf(profile.face_mouth_half_w, 0.01), -1.4, 1.4)
	var flow := Vector3(root.x * 3.0, -1.0, 0.12)
	var angle := Vector2(0.60, 0.30)
	var fall := 0.25
	match style:
		StrandHairProfile.FacialStyle.STUBBLE_HEAVY:
			angle = Vector2(0.75, 0.60)
			fall = 0.0
		StrandHairProfile.FacialStyle.MUTTON_CHOPS:
			flow = Vector3(root.x * 7.0, -1.0, 0.0)
			angle = Vector2(0.80, 0.50)
		StrandHairProfile.FacialStyle.FULL_LUMBERJACK, StrandHairProfile.FacialStyle.VIKING_LONG_BEARD:
			angle = Vector2(0.75, 0.55)
			fall = 0.75
	if part == Part.MUSTACHE:
		# Combed down and to the sides, more so towards the corners.
		flow = Vector3(across * 0.85, -0.80, 0.0)
		angle = Vector2(0.55, 0.22)
		fall = 0.15 if profile.strand_length < 0.06 else 0.4
	flow = (flow.normalized() + Vector3(rng.randfn(), rng.randfn(), rng.randfn()) * 0.10).normalized()

	var along := flow - normal * flow.dot(normal)
	along = along.normalized() if along.length_squared() > 0.01 else flow
	var curve := PackedVector3Array()
	curve.resize(CVS)
	curve[0] = root
	var step := length / (CVS - 1)
	var phase := rng.randf() * TAU
	var sway := along.cross(normal).normalized()
	var tails := style == StrandHairProfile.FacialStyle.VIKING_LONG_BEARD and part == Part.BEARD
	var p := root
	for i: int in range(1, CVS):
		var t := float(i) / (CVS - 1)
		var a := lerpf(angle.x, angle.y, sqrt(t))
		var dir := along * cos(a) + normal * sin(a)
		dir = dir.lerp(Vector3(0.0, -1.0, 0.06), fall * smoothstep(0.0, 0.7, t)).normalized()
		if tails and t > 0.2:
			# Two gathered tails.
			var tail := signf(root.x) * 0.026
			dir.x += clampf((tail - p.x) * 5.0, -0.45, 0.45) * smoothstep(0.2, 0.8, t)
		var bend := profile.wave_amplitude * TAU * profile.wave_frequency / maxf(length, 0.004)
		dir += sway * (minf(bend, 0.5) * cos(t * TAU * profile.wave_frequency + phase) * smoothstep(0.0, 0.4, t))
		dir += normal * (minf(bend, 0.5) * 0.4 * sin(t * TAU * profile.wave_frequency * 1.3 + phase * 2.0) * smoothstep(0.0, 0.4, t))
		p += dir.normalized() * step
		curve[i] = p
	return curve


## All hair of one side joins a waxed strand that runs along the lip, past the corner of the mouth and up into a curl.
static func _handlebar_curve(root: Vector3, profile: StrandHairProfile, rng: RandomNumberGenerator) -> PackedVector3Array:
	var side := -1.0 if root.x < 0.0 else 1.0
	var spine := PackedVector3Array()
	var corner := profile.face_mouth_half_w * 1.12
	var y := lerpf(profile.face_nose_base_y, profile.face_lip_top_y, 0.55)
	for i: int in range(9):
		var f := i / 8.0
		var x := lerpf(0.002, corner, f)
		var on_lip := Vector3(side * x, y - 0.010 * f * f, profile.face_center.z + 0.06)
		var d := (on_lip - profile.face_center).normalized()
		spine.append(profile.sample_face_surface_point(d, 0.0030 + 0.0015 * f))
	# The curl: a spiral that starts in the direction of the lip.
	var p := spine[-1]
	var heading := -0.35
	for i: int in range(26):
		var f := i / 25.0
		heading += lerpf(0.055, 0.30, f * f)
		p += Vector3(side * cos(heading), sin(heading), 0.10 * (1.0 - f)) * 0.00145
		spine.append(p)

	# Join the spine next to the root and run along it from there.
	var from := 0
	for i: int in range(9):
		if absf(spine[i].x) <= absf(root.x):
			from = i
	var spread := (root - spine[from]) + Vector3(rng.randfn(), rng.randfn(), rng.randfn()) * 0.0008
	var path := PackedVector3Array([root])
	for i: int in range(from + 1, spine.size()):
		var f := float(i - from) / (spine.size() - from)
		path.append(spine[i] + spread * (1.0 - smoothstep(0.0, 0.55, f)) + spread.normalized() * (0.0011 * (1.0 - f)))
	var curve := StrandHairGenerator._resample_polyline(path, CVS)
	return curve


# ----------------------------------------------------------------------------------------------------------------------
# Strands
# ----------------------------------------------------------------------------------------------------------------------

static func _place_tufts(job: Job, rng: RandomNumberGenerator) -> void:
	var map := job.map
	var start := Vector2(rng.randf(), rng.randf())
	for i: int in range(maxi(job.profile.tuft_count, 1)):
		var spot := map.pick(fposmod(start.x + i * 0.7548776662, 1.0), fposmod(start.y + i * 0.5698402910, 1.0))
		spot += Vector2(rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0))
		spot = spot.clampf(0.0, MAP_CELLS)
		var node := roundi(spot.y) * SkinMap.SIDE + roundi(spot.x)
		var lean := Vector3(rng.randfn(), rng.randfn(), rng.randfn())
		job.tuft_spots.append(spot)
		job.tuft_points.append(map.points[node])
		job.tuft_parts.append(map.part[node])
		job.tuft_leans.append(lean * job.profile.tuft_lean)
	job.tuft_buckets = Buckets.new(job.tuft_spots)


static func _build_strands(data: StrandHairGenerator.GroomData, job: Job) -> void:
	var rows := ceili(data.render_strand_count / 256.0)
	data.tex_width = 256
	data.tex_height = rows
	const ROWS_PER_TASK := 16
	var tasks := ceili(float(rows) / ROWS_PER_TASK)
	var copies: Array[Job] = []
	for task: int in range(tasks):
		copies.append(job.copy())
	var parts: Array[Array] = []
	parts.resize(tasks)
	_run_parallel(tasks, func(task: int) -> void:
			parts[task] = _strand_rows(copies[task], task * ROWS_PER_TASK * 256, mini((task + 1) * ROWS_PER_TASK, rows) * 256))
	var tables: Array[ImageTexture] = []
	for table: int in range(5):
		var values := PackedFloat32Array()
		for part: Array in parts:
			var chunk: PackedFloat32Array = part[table]
			values.append_array(chunk)
		tables.append(ImageTexture.create_from_image(
				Image.create_from_data(256, rows, false, Image.FORMAT_RGBAF, values.to_byte_array())))
	data.strand_guides_tex = tables[0]
	data.strand_weights_tex = tables[1]
	data.strand_root_tex = tables[2]
	data.strand_normal_tex = tables[3]
	data.strand_tuft_tex = tables[4]


## The five strand tables for strands first..last. Every strand only depends on its number, so threads need no order.
static func _strand_rows(job: Job, first: int, last: int) -> Array:
	var profile := job.profile
	var length_variance := profile.length_variance
	var flyaway_ratio := profile.flyaway_ratio
	var strand_lean := profile.strand_lean
	var tuft_pull := profile.tuft_pull
	var map := job.map
	var points := map.points
	var densities := map.density
	var lengths := map.length
	var guide_roots := job.guide_roots
	var guide_parts := job.guide_parts
	var guide_lengths := job.guide_lengths
	var guide_side := job.guide_buckets.side
	var guide_scale := job.guide_buckets.scale
	var guide_starts := job.guide_buckets.starts
	var guide_items := job.guide_buckets.items
	var tuft_points := job.tuft_points
	var tuft_parts := job.tuft_parts
	var tuft_leans := job.tuft_leans
	var tuft_side := job.tuft_buckets.side
	var tuft_scale := job.tuft_buckets.scale
	var tuft_starts := job.tuft_buckets.starts
	var tuft_items := job.tuft_buckets.items
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(Vector2i(profile.groom_seed, first))
	var guides := PackedFloat32Array()
	var weights := PackedFloat32Array()
	var roots := PackedFloat32Array()
	var normals := PackedFloat32Array()
	var tufts := PackedFloat32Array()
	var floats := (last - first) * FLOATS_PER_TEXEL
	guides.resize(floats)
	weights.resize(floats)
	roots.resize(floats)
	normals.resize(floats)
	tufts.resize(floats)

	for s: int in range(first, last):
		# A sequence that is evenly spread however many strands are drawn, so any LOD keeps the shape of the style.
		var spot := map.pick(fposmod(0.5 + s * 0.7548776662, 1.0), fposmod(0.5 + s * 0.5698402910, 1.0))
		spot += Vector2(rng.randf_range(-0.6, 0.6), rng.randf_range(-0.6, 0.6))
		var x := clampi(int(spot.x), 0, MAP_CELLS - 1)
		var y := clampi(int(spot.y), 0, MAP_CELLS - 1)
		var fx := clampf(spot.x - x, 0.0, 1.0)
		var fy := clampf(spot.y - y, 0.0, 1.0)
		var i := y * SkinMap.SIDE + x
		var j := i + SkinMap.SIDE
		var root := points[i].lerp(points[i + 1], fx).lerp(points[j].lerp(points[j + 1], fx), fy)
		var density := lerpf(lerpf(densities[i], densities[i + 1], fx), lerpf(densities[j], densities[j + 1], fx), fy)
		var length := lerpf(lerpf(lengths[i], lengths[i + 1], fx), lerpf(lengths[j], lengths[j + 1], fx), fy)
		var near := i + (1 if fx > 0.5 else 0) + (SkinMap.SIDE if fy > 0.5 else 0)
		var normal := map.normals[near]
		var part := map.part[near]
		length *= 1.0 + rng.randf_range(-1.0, 0.35) * length_variance

		# The three nearest guides of the same part.
		var best := Vector3i(-1, -1, -1)
		var distance := Vector3(1e9, 1e9, 1e9)
		var cell := clampi(int(spot.y * guide_scale), 0, guide_side - 1) * guide_side + clampi(int(spot.x * guide_scale), 0, guide_side - 1)
		var first_item := guide_starts[cell]
		var last_item := guide_starts[cell + 1]
		var search_all := false
		while best.x < 0:
			for item: int in range(first_item, last_item):
				var g := item if search_all else guide_items[item]
				if guide_parts[g] != part:
					continue
				var gap := root.distance_squared_to(guide_roots[g])
				if gap < distance.x:
					distance = Vector3(gap, distance.x, distance.y)
					best = Vector3i(g, best.x, best.y)
				elif gap < distance.y:
					distance = Vector3(distance.x, gap, distance.y)
					best = Vector3i(best.x, g, best.y)
				elif gap < distance.z:
					distance.z = gap
					best.z = g
			if search_all:
				break
			# None of the same part around here: look at all guides.
			search_all = true
			first_item = 0
			last_item = guide_roots.size()
		if best.x < 0:
			best.x = 0
		if best.y < 0:
			best.y = best.x
		if best.z < 0:
			best.z = best.y
		var w := Vector3(1.0 / (distance.x + 4e-6), 1.0 / (distance.y + 4e-6), 1.0 / (distance.z + 4e-6))
		w /= w.x + w.y + w.z
		var offset := root - guide_roots[best.x] * w.x - guide_roots[best.y] * w.y - guide_roots[best.z] * w.z
		var guide_length := guide_lengths[best.x] * w.x + guide_lengths[best.y] * w.y + guide_lengths[best.z] * w.z

		# The tuft, and what the tip moves by: towards the tuft, with its lean, and a little on its own.
		var tuft := -1
		var tuft_gap := 1e9
		cell = clampi(int(spot.y * tuft_scale), 0, tuft_side - 1) * tuft_side + clampi(int(spot.x * tuft_scale), 0, tuft_side - 1)
		for item: int in range(tuft_starts[cell], tuft_starts[cell + 1]):
			var candidate := tuft_items[item]
			var gap := root.distance_squared_to(tuft_points[candidate]) * (0.6 + 0.8 * fposmod(candidate * 0.6180340, 1.0))
			if gap < tuft_gap and tuft_parts[candidate] == part:
				tuft_gap = gap
				tuft = candidate
		var flyaway := rng.randf() < flyaway_ratio
		var lean_length := minf(length, MAX_LEAN_LENGTH)
		var shift := Vector3(rng.randfn(), rng.randfn(), rng.randfn()) * (strand_lean * lean_length * (2.2 if flyaway else 1.0))
		if tuft >= 0 and not flyaway:
			shift += tuft_leans[tuft] * lean_length
			shift += (tuft_points[tuft] - root).limit_length(lean_length * 0.4) * tuft_pull * rng.randf_range(0.6, 1.0)
		shift -= normal * minf(shift.dot(normal), 0.0)

		var o := (s - first) * FLOATS_PER_TEXEL
		guides[o] = best.x
		guides[o + 1] = best.y
		guides[o + 2] = best.z
		guides[o + 3] = -rng.randf_range(0.4, 1.0) if flyaway else 0.0
		weights[o] = w.x
		weights[o + 1] = w.y
		weights[o + 2] = clampf(length / maxf(guide_length, 1e-5), 0.04, 1.0)
		weights[o + 3] = rng.randf()
		roots[o] = offset.x
		roots[o + 1] = offset.y
		roots[o + 2] = offset.z
		roots[o + 3] = rng.randf_range(0.75, 1.25) * lerpf(0.6, 1.0, density)
		normals[o] = normal.x
		normals[o + 1] = normal.y
		normals[o + 2] = normal.z
		normals[o + 3] = rng.randf_range(-1.0, 1.0)
		tufts[o] = shift.x
		tufts[o + 1] = shift.y
		tufts[o + 2] = shift.z
		tufts[o + 3] = density
	return [guides, weights, roots, normals, tufts]


## Runs task(0..count-1) on the worker threads. Called from a worker itself it runs in place, because waiting there
## could block the pool.
static func _run_parallel(count: int, task: Callable) -> void:
	if OS.get_thread_caller_id() != OS.get_main_thread_id():
		for i: int in range(count):
			task.call(i)
		return
	WorkerThreadPool.wait_for_group_task_completion(WorkerThreadPool.add_group_task(task, count, -1, true))
