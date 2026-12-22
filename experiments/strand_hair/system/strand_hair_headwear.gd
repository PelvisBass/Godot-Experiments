class_name StrandHairHeadwear
extends Node3D
## A hat, helmet, headband or anything else worn on a head with strand hair. The meshes below this node are the headwear.
##
## Assign it to StrandHairGroom.headwear. The hair is then laid out again below it: whatever would stick through is
## pressed into the gap between head and headwear, keeps its length and comes out below the rim. No hair is hidden.
##
## The meshes are measured once, as seen from the middle of the head. That fits everything that is worn around a head;
## a shape that folds back over itself (a coiled turban, a veil) counts as one thick layer. Call
## StrandHairGroom.refresh_headwear() after moving or changing the meshes.

const CVS: int = StrandHairGenerator.CVS_PER_STRAND
## The engine's ray test misses triangles of about a millimetre, so the meshes are enlarged for measuring.
const MEASURE_SCALE: float = 100.0
## Space between hair and headwear.
const CLEARANCE: float = 0.0012

## Where the headwear sits closer to the skin than this, it holds the hair in place. Below a wide brim the hair can
## move. Helmets need more than hats, because their padding fills the gap.
@export_range(0.0, 0.12, 0.001) var holding_gap: float = 0.024
## Hair coming out from below the rim hangs down more than it did without headwear.
@export_range(0.0, 1.0, 0.05) var droop: float = 0.45


## Distance of the headwear from a point in the head, for all directions.
class Cover:
	extends RefCounted
	const SIZE: int = 128
	var center: Vector3
	var inner := PackedFloat32Array() # INF where nothing covers the head
	var outer := PackedFloat32Array()
	var texture: ImageTexture # inner, outer (both times coverage), coverage, limit for hair that goes below

	## Equal-area map of all directions. The same formula is in hair_headwear.gdshaderinc.
	static func to_map(d: Vector3) -> Vector2:
		return Vector2(d.x, d.z) * (0.25 * sqrt(2.0 / maxf(1.0 + d.y, 1e-4))) + Vector2(0.5, 0.5)

	static func to_direction(texel: Vector2) -> Vector3:
		var plane := (texel / SIZE - Vector2(0.5, 0.5)) * 4.0
		var r2 := plane.length_squared()
		if r2 >= 4.0:
			return Vector3.DOWN
		var side := plane * sqrt(1.0 - r2 * 0.25)
		return Vector3(side.x, 1.0 - r2 * 0.5, side.y)

	## Inner and outer distance in direction d, or INF.
	func at(d: Vector3) -> Vector2:
		var spot := to_map(d) * SIZE
		var i := clampi(int(spot.y), 0, SIZE - 1) * SIZE + clampi(int(spot.x), 0, SIZE - 1)
		return Vector2(inner[i], outer[i])


## Measures the headwear from `center`, a point of the hair's space. `to_hair` leads from this node to that space.
func measure(center: Vector3, to_hair: Transform3D) -> Cover:
	var cover := Cover.new()
	cover.center = center
	cover.inner.resize(Cover.SIZE * Cover.SIZE)
	cover.outer.resize(Cover.SIZE * Cover.SIZE)
	cover.inner.fill(INF)
	cover.outer.fill(0.0)
	# Enlarged, with the middle of the head at the origin.
	var to_middle := Transform3D(Basis.from_scale(Vector3.ONE * MEASURE_SCALE), -center * MEASURE_SCALE) * to_hair
	var faces := PackedVector3Array()
	for node: Node in find_children("*", "MeshInstance3D", true, false):
		var part := node as MeshInstance3D
		if part.mesh != null and part.visible:
			faces.append_array(to_middle * _transform_below(part) * part.mesh.get_faces())
	var solid := TriangleMesh.new()
	if not faces.is_empty() and solid.create_from_faces(faces):
		var box := AABB(faces[0], Vector3.ZERO)
		for point: Vector3 in faces:
			box = box.expand(point)
		var reach := box.get_longest_axis_size() + box.get_center().length()
		for i: int in range(Cover.SIZE * Cover.SIZE):
			var far := Cover.to_direction(Vector2(i % Cover.SIZE + 0.5, floori(float(i) / Cover.SIZE) + 0.5)) * reach
			var hit := solid.intersect_segment(Vector3.ZERO, far)
			if hit.is_empty():
				continue
			cover.inner[i] = (hit.position as Vector3).length() / MEASURE_SCALE
			hit = solid.intersect_segment(far, Vector3.ZERO)
			cover.outer[i] = (hit.position as Vector3).length() / MEASURE_SCALE if not hit.is_empty() else cover.inner[i]

	var limit := _limit_around_edges(cover.inner)
	var values := PackedFloat32Array()
	values.resize(Cover.SIZE * Cover.SIZE * 4)
	for i: int in range(Cover.SIZE * Cover.SIZE):
		if cover.inner[i] < INF:
			cover.outer[i] = maxf(cover.outer[i], cover.inner[i])
			values[i * 4] = cover.inner[i]
			values[i * 4 + 1] = cover.outer[i]
			values[i * 4 + 2] = 1.0
		values[i * 4 + 3] = minf(limit[i], 1.0)
	cover.texture = ImageTexture.create_from_image(Image.create_from_data(
			Cover.SIZE, Cover.SIZE, false, Image.FORMAT_RGBAF, values.to_byte_array()))
	return cover


## Headwear pinches the hair next to it too. The limit continues past the edges and rises from there.
static func _limit_around_edges(inner: PackedFloat32Array) -> PackedFloat32Array:
	const SLOPE := 0.55
	const STEP := 0.1 * 4.0 / Cover.SIZE * SLOPE # per texel, on a head of 10 cm radius
	var limit := inner.duplicate()
	var n := Cover.SIZE
	for y: int in range(1, n):
		for x: int in range(1, n - 1):
			var i := y * n + x
			var near := minf(limit[i - 1], limit[i - n]) + STEP
			var diagonal := minf(limit[i - n - 1], limit[i - n + 1]) + STEP * 1.414
			limit[i] = minf(limit[i], minf(near, diagonal))
	for y: int in range(n - 2, -1, -1):
		for x: int in range(n - 2, 0, -1):
			var i := y * n + x
			var near := minf(limit[i + 1], limit[i + n]) + STEP
			var diagonal := minf(limit[i + n - 1], limit[i + n + 1]) + STEP * 1.414
			limit[i] = minf(limit[i], minf(near, diagonal))
	# Level up to the first texel outside, because the shader reads between texels.
	for i: int in range(limit.size()):
		if inner[i] == INF:
			limit[i] -= STEP * 1.414
	return limit


func _transform_below(part: Node3D) -> Transform3D:
	var total := Transform3D.IDENTITY
	var node: Node = part
	while node != self:
		if node is Node3D:
			total = (node as Node3D).transform * total
		node = node.get_parent()
	return total


## Lays the rest shape of a groom below the headwear. Returns, for every guide, the part of its length that lies
## below it: x = where it goes in, y = where it comes out, both 0..1, and y < x if it never does.
func press(data: StrandHairGenerator.GroomData, cover: Cover, profile: StrandHairProfile) -> PackedVector2Array:
	var spans := PackedVector2Array()
	var field := profile.body_field if profile.body_field != null and profile.body_field.is_valid() else null
	var curve := PackedVector3Array()
	curve.resize(CVS)
	for g: int in range(data.guide_count):
		var pins := PackedFloat32Array()
		pins.resize(CVS)
		var original := PackedVector3Array()
		original.resize(CVS)
		for c: int in range(CVS):
			var o := (g * CVS + c) * 4
			original[c] = Vector3(data.rest_local_pos[o], data.rest_local_pos[o + 1], data.rest_local_pos[o + 2])
			pins[c] = data.rest_local_pos[o + 3]
		# Hair lies in layers, so every guide gets a height of its own in the gap.
		var layer := lerpf(0.25, 0.95, fposmod(g * 0.6180340, 1.0))
		var span := Vector2(2.0, -1.0)
		var pressed := false
		curve[0] = original[0]
		if _is_below(cover, curve[0]):
			span = Vector2(0.0, 1.0 / (CVS - 1))
		for c: int in range(1, CVS):
			var from := curve[c - 1]
			var out := (from - cover.center).normalized()
			var step := original[c] - original[c - 1]
			var length := step.length()
			# Down, but towards the side on which the style has its tips, so a parting stays open.
			var aside := original[CVS - 1] - from
			aside.y = 0.0
			var goal := (Vector3.DOWN + aside.limit_length(0.06) / 0.06 * 0.75).normalized()
			if pressed:
				# The hair grew somewhere else than where it is now. It keeps its angle to the head.
				step = _turn((original[c - 1] - cover.center).normalized(), out) * step
				if not _holds(cover, from, field):
					step = step.lerp(goal * length, droop).normalized() * length
			var to := from + step
			var limit := _limit(cover, to, layer, field)
			if (to - cover.center).length() > limit:
				pressed = true
				# Along the head instead of away from it, and down towards the rim.
				var down := goal - out * goal.dot(out)
				if down.length_squared() < 0.02:
					down = original[CVS - 1] - original[0]
					down.y = 0.0
				var along := step - out * step.dot(out) + down.normalized() * (maxf(step.dot(out), 0.0) + length * 0.15)
				step = (along.normalized() if along.length_squared() > 1e-14 else down.normalized()) * length
				for attempt: int in range(3):
					to = from + step
					var away := to - cover.center
					limit = _limit(cover, to, layer, field)
					if away.length() > limit:
						to = cover.center + away.normalized() * limit
					step = (to - from).normalized() * length
				to = from + step
			if field != null:
				var gap := 0.0008 - field.sample(to)
				if gap > 0.0 and gap < 0.01:
					to += field.normal(to) * gap
			if pressed:
				to = cover.center + (to - cover.center).limit_length(minf(_limit(cover, to, 1.0, field), 100.0))
			curve[c] = to
			if _holds(cover, to, field):
				pins[c] = 1.0
			if _is_below(cover, to):
				var t := float(c) / (CVS - 1)
				# Up to the next points: the edge is somewhere between them.
				const NEXT := 1.0 / (CVS - 1)
				span = Vector2(minf(span.x, t - NEXT), maxf(span.y, t + NEXT))
		spans.append(span)
		if span.y < span.x and not pressed:
			continue
		var root := g * CVS * 4
		var normal := Vector3(data.rest_local_dir[root], data.rest_local_dir[root + 1], data.rest_local_dir[root + 2])
		var bends := StrandHairGenerator._compute_bishop_local_dirs(curve, normal)
		for c: int in range(CVS):
			var o := root + c * 4
			var p := curve[c]
			data.rest_local_pos[o] = p.x
			data.rest_local_pos[o + 1] = p.y
			data.rest_local_pos[o + 2] = p.z
			data.rest_local_pos[o + 3] = pins[c]
			data.rest_seg_len[o] = p.x
			data.rest_seg_len[o + 1] = p.y
			data.rest_seg_len[o + 2] = p.z
			if c > 0:
				data.rest_seg_len[o + 3] = maxf(p.distance_to(curve[c - 1]), 0.0001)
			data.rest_local_dir[o] = bends[c].x
			data.rest_local_dir[o + 1] = bends[c].y
			data.rest_local_dir[o + 2] = bends[c].z
	return spans


## Largest distance from the middle of the head that hair can have in the direction of p.
static func _limit(cover: Cover, p: Vector3, layer: float, field: StrandHairBodyField) -> float:
	var d := (p - cover.center).normalized()
	var inner := cover.at(d).x
	if inner == INF:
		return INF
	var room := inner - CLEARANCE
	if field == null:
		return room
	var gap := field.sample(cover.center + d * room)
	return room - clampf(gap - 0.0008, 0.0, 0.02) * (1.0 - layer)


static func _is_below(cover: Cover, p: Vector3) -> bool:
	var away := p - cover.center
	var inner := cover.at(away.normalized()).x
	return inner < INF and away.length() <= inner


## True below headwear that is close enough to the skin to hold the hair.
func _holds(cover: Cover, p: Vector3, field: StrandHairBodyField) -> bool:
	if not _is_below(cover, p):
		return false
	var d := (p - cover.center).normalized()
	return field == null or field.sample(cover.center + d * cover.at(d).x) < holding_gap


static func _turn(a: Vector3, b: Vector3) -> Quaternion:
	return Quaternion(a, b) if a.dot(b) > -0.98 else Quaternion.IDENTITY
