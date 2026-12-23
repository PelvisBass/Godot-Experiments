class_name AnimeOutlineMesh
extends RefCounted
## Prepares meshes with hard edges for outlines. At a hard edge the same corner exists several times with different
## normals, so an outline that grows along the normals tears open there. This stores one common direction for all of them
## in CUSTOM0, relative to normal and tangent, so that it follows bones and blend shapes. The shading does not change.

const MARK: float = 7.25      # tells the shader that CUSTOM0 is ours
const HARD: float = 0.985     # cosine of the smallest angle that counts as a hard edge, about 10 degrees


## Returns a copy of the mesh, or null if it has no hard edges or is prepared already.
static func close_gaps(mesh: Mesh) -> ArrayMesh:
	var source: ArrayMesh = mesh as ArrayMesh
	if source == null:
		if mesh == null or mesh.get_surface_count() == 0:
			return null
		source = ArrayMesh.new() # a box or another built-in shape
		for i: int in mesh.get_surface_count():
			source.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, mesh.surface_get_arrays(i))
			source.surface_set_material(i, mesh.surface_get_material(i))
	var sums: Dictionary[Vector3i, Vector3] = {}
	var surfaces: Array[Array] = []
	for i: int in source.get_surface_count():
		var arrays: Array = source.surface_get_arrays(i)
		if source.surface_get_format(i) & Mesh.ARRAY_FORMAT_CUSTOM0:
			return null # prepared already, or used for something else
		surfaces.append(arrays)
		if source.surface_get_primitive_type(i) == Mesh.PRIMITIVE_TRIANGLES and arrays[Mesh.ARRAY_NORMAL] != null:
			_add_corners(arrays, sums)
	var hard: bool = false
	for arrays: Array in surfaces:
		hard = _write(arrays, sums) or hard
	if not hard:
		return null
	var made := ImporterMesh.new() # can work out the simpler versions for the distance again
	made.set_blend_shape_mode(source.blend_shape_mode)
	for i: int in source.get_blend_shape_count():
		made.add_blend_shape(source.get_blend_shape_name(i))
	for i: int in surfaces.size():
		var shapes: Array[Array] = []
		for shape: Array in source.surface_get_blend_shape_arrays(i):
			shape.resize(Mesh.ARRAY_MAX)
			for k: int in range(Mesh.ARRAY_TANGENT + 1, Mesh.ARRAY_MAX):
				shape[k] = null
			if shape[Mesh.ARRAY_TANGENT] == null and surfaces[i][Mesh.ARRAY_TANGENT] != null:
				var same: PackedFloat32Array = surfaces[i][Mesh.ARRAY_TANGENT].duplicate()
				if source.blend_shape_mode == Mesh.BLEND_SHAPE_MODE_RELATIVE:
					same.fill(0.0)
				shape[Mesh.ARRAY_TANGENT] = same
			shapes.append(shape)
		var flags: int = Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
		flags |= source.surface_get_format(i) & Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS
		made.add_surface(source.surface_get_primitive_type(i), surfaces[i], shapes, {}, source.surface_get_material(i), source.surface_get_name(i), flags)
	made.generate_lods(25.0, 60.0, [])
	var done: ArrayMesh = made.get_mesh()
	done.resource_name = mesh.resource_name
	return done


## Adds up the directions of all triangles around each corner, weighted by their angle there.
static func _add_corners(arrays: Array, sums: Dictionary[Vector3i, Vector3]) -> void:
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var order: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array(range(points.size()))
	for t: int in range(0, order.size() - 2, 3):
		for k: int in 3:
			var here: int = order[t + k]
			var one: Vector3 = points[order[t + (k + 1) % 3]] - points[here]
			var two: Vector3 = points[order[t + (k + 2) % 3]] - points[here]
			if one.is_zero_approx() or two.is_zero_approx():
				continue
			var key: Vector3i = _key(points[here])
			sums[key] = sums.get(key, Vector3.ZERO) + normals[here] * one.angle_to(two)


## Fills CUSTOM0 and, if need be, the tangents. Returns whether there are hard edges.
static func _write(arrays: Array, sums: Dictionary[Vector3i, Vector3]) -> bool:
	if arrays[Mesh.ARRAY_NORMAL] == null:
		return false
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var tangents := PackedFloat32Array()
	if arrays[Mesh.ARRAY_TANGENT] != null:
		tangents = arrays[Mesh.ARRAY_TANGENT]
	var given: bool = tangents.size() == points.size() * 4
	if not given:
		tangents.resize(points.size() * 4)
	var custom := PackedFloat32Array()
	custom.resize(points.size() * 4)
	var hard: bool = false
	for i: int in points.size():
		var normal: Vector3 = normals[i].normalized()
		if not given: # any direction along the surface will do
			var along: Vector3 = normal.cross(Vector3.UP if absf(normal.y) < 0.9 else Vector3.RIGHT).normalized()
			tangents[i * 4] = along.x
			tangents[i * 4 + 1] = along.y
			tangents[i * 4 + 2] = along.z
			tangents[i * 4 + 3] = 1.0
		var tangent := Vector3(tangents[i * 4], tangents[i * 4 + 1], tangents[i * 4 + 2])
		tangent = (tangent - normal * normal.dot(tangent)).normalized()
		var across: Vector3 = normal.cross(tangent) * tangents[i * 4 + 3]
		var common: Vector3 = sums.get(_key(points[i]), normal)
		# Two sheets back to back cancel each other out. They keep their own direction.
		common = common.normalized() if common.length() > 0.05 and common.normalized().dot(normal) > 0.05 else normal
		hard = hard or common.dot(normal) < HARD
		custom[i * 4] = common.dot(tangent)
		custom[i * 4 + 1] = common.dot(across)
		custom[i * 4 + 2] = common.dot(normal)
		custom[i * 4 + 3] = MARK
	arrays[Mesh.ARRAY_TANGENT] = tangents
	arrays[Mesh.ARRAY_CUSTOM0] = custom
	return hard


static func _key(point: Vector3) -> Vector3i:
	return Vector3i((point * 20000.0).round()) # corners closer than a twentieth of a millimetre are one
