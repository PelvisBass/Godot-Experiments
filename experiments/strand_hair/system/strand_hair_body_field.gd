class_name StrandHairBodyField
extends Resource
## Signed distance field of a rigid body part (head and shoulders, a hand), baked from its mesh.
## Used by StrandHairCollider (shape FIELD) in the solver, by the hair shader to keep every drawn strand
## outside the skin, and by the generator to lay the rest shape on the body.
##
## Bake once with bake_from_node() or bake_from_triangles() and save it as a .res file. Baking runs on the GPU
## and takes from a tenth of a second to a few seconds.

## Number of cells along each axis.
@export var size: Vector3i = Vector3i.ZERO
## Position of the centre of the first cell, in the space of the baked node.
@export var origin: Vector3 = Vector3.ZERO
@export var cell_size: float = 0.004
## Distances in metres as 16-bit floats, x fastest, negative inside.
@export var distances: PackedByteArray = PackedByteArray()

const _TRIANGLES_PER_PASS: int = 256
const _PASSES_PER_SUBMIT: int = 8
## Openings narrower than twice this (mouth, nostrils, ears) are filled.
const _CLOSING_RADIUS: float = 0.005
const _GROW_ROUNDS: int = 6

var _values: PackedFloat32Array = PackedFloat32Array()
var _unpacked: bool = false
var _values_lock: Mutex = Mutex.new()
var _surface_mesh: ArrayMesh


## Bakes every visible mesh below `root` in the space of `root`. `keep` may drop triangles: it receives the centre
## of a triangle and returns whether it belongs to the body.
static func bake_from_node(root: Node3D, p_cell_size: float = 0.004, keep: Callable = Callable()) -> StrandHairBodyField:
	var triangles := PackedVector3Array()
	var nodes: Array[Node] = root.find_children("*", "MeshInstance3D", true, false)
	if root is MeshInstance3D:
		nodes.append(root)
	for node: Node in nodes:
		var instance := node as MeshInstance3D
		if instance.mesh == null:
			continue
		var to_root := Transform3D.IDENTITY
		var up: Node = instance
		while up != root:
			if up is Node3D:
				to_root = (up as Node3D).transform * to_root
			up = up.get_parent()
		var faces: PackedVector3Array = to_root * instance.mesh.get_faces()
		if not keep.is_valid():
			triangles.append_array(faces)
			continue
		for i: int in range(0, faces.size(), 3):
			if keep.call((faces[i] + faces[i + 1] + faces[i + 2]) / 3.0):
				triangles.append_array(faces.slice(i, i + 3))
	return bake_from_triangles(triangles, p_cell_size)


## `triangles` holds three corners per triangle. Open meshes are fine, holes are closed.
static func bake_from_triangles(triangles: PackedVector3Array, p_cell_size: float = 0.004, padding: float = 0.028) -> StrandHairBodyField:
	if triangles.size() < 3:
		push_error("StrandHairBodyField: no triangles to bake.")
		return null
	var low := triangles[0]
	var high := triangles[0]
	var corners := PackedFloat32Array()
	corners.resize(triangles.size() * 4)
	for i: int in range(triangles.size()):
		var v := triangles[i]
		low = low.min(v)
		high = high.max(v)
		corners[i * 4] = v.x
		corners[i * 4 + 1] = v.y
		corners[i * 4 + 2] = v.z

	var field := StrandHairBodyField.new()
	field.cell_size = p_cell_size
	field.origin = low - Vector3.ONE * padding
	field.size = Vector3i(((high - low + Vector3.ONE * padding * 2.0) / p_cell_size).ceil()) + Vector3i.ONE

	var rd := RenderingServer.create_local_rendering_device()
	if rd == null:
		push_error("StrandHairBodyField: baking needs a RenderingDevice (Forward+ or Mobile renderer).")
		return null
	var folder := (StrandHairBodyField as Script).resource_path.get_base_dir()
	var source := load(folder + "/shaders/hair_body_field_bake.glsl") as RDShaderFile
	var shader := rd.shader_create_from_spirv(source.get_spirv())
	var pipeline := rd.compute_pipeline_create(shader)
	var cells := field.size.x * field.size.y * field.size.z
	var corner_bytes := corners.to_byte_array()
	var buffers: Array[RID] = [
		rd.storage_buffer_create(corner_bytes.size(), corner_bytes),
		rd.storage_buffer_create(cells * 8),
		rd.storage_buffer_create(cells * 8),
		rd.storage_buffer_create(cells * 8),
		rd.storage_buffer_create(cells * 4),
	]
	var uniforms: Array[RDUniform] = []
	for i: int in range(buffers.size()):
		var uniform := RDUniform.new()
		uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
		uniform.binding = i
		uniform.add_id(buffers[i])
		uniforms.append(uniform)
	var uniform_set := rd.uniform_set_create(uniforms, shader, 0)

	# One entry per dispatch: mode, first triangle, end triangle, axis, read from the second cell buffer.
	var passes: Array[PackedInt32Array] = []
	@warning_ignore("integer_division")
	var triangle_count := triangles.size() / 3
	for first: int in range(0, triangle_count, _TRIANGLES_PER_PASS):
		passes.append(PackedInt32Array([0, first, mini(first + _TRIANGLES_PER_PASS, triangle_count), 0, 0]))
	var cell_distance: Array[PackedInt32Array] = []
	for axis: int in range(3):
		cell_distance.append(PackedInt32Array([2, 0, 0, axis, axis % 2]))
	passes.append(PackedInt32Array([1, 0, 0, 0, 0]))
	passes.append_array(cell_distance)
	passes.append(PackedInt32Array([3, 0, 0, 0, 1]))
	passes.append(PackedInt32Array([4, 0, 0, 0, 0]))
	for grow_round: int in range(_GROW_ROUNDS):
		for axis: int in range(3):
			passes.append(PackedInt32Array([5, 0, 0, axis, 0]))
	passes.append(PackedInt32Array([6, 0, 0, 0, 0]))
	passes.append_array(cell_distance)
	passes.append(PackedInt32Array([7, 0, 0, 0, 1]))
	passes.append_array(cell_distance)
	passes.append(PackedInt32Array([3, 0, 0, 0, 1]))

	for start: int in range(0, passes.size(), _PASSES_PER_SUBMIT):
		var list := rd.compute_list_begin()
		rd.compute_list_bind_compute_pipeline(list, pipeline)
		rd.compute_list_bind_uniform_set(list, uniform_set, 0)
		for p: int in range(start, mini(start + _PASSES_PER_SUBMIT, passes.size())):
			var info := passes[p]
			var push := PackedInt32Array([field.size.x, field.size.y, field.size.z, info[0]]).to_byte_array()
			push.append_array(PackedFloat32Array([field.origin.x, field.origin.y, field.origin.z, p_cell_size]).to_byte_array())
			push.append_array(PackedInt32Array([info[1], info[2], info[3], info[4]]).to_byte_array())
			push.append_array(PackedFloat32Array([_CLOSING_RADIUS, 0.0, 0.0, 0.0]).to_byte_array())
			rd.compute_list_set_push_constant(list, push, push.size())
			rd.compute_list_dispatch(list, ceili(field.size.x / 4.0), ceili(field.size.y / 4.0), ceili(field.size.z / 4.0))
			rd.compute_list_add_barrier(list)
		rd.compute_list_end()
		rd.submit()
		rd.sync()

	var values := rd.buffer_get_data(buffers[4])
	for rid: RID in buffers:
		rd.free_rid(rid)
	rd.free_rid(pipeline)
	rd.free_rid(shader)
	rd.free()

	# Image converts to 16-bit floats much faster than a script loop.
	var image := Image.create_from_data(field.size.x, field.size.y * field.size.z, false, Image.FORMAT_RF, values)
	image.convert(Image.FORMAT_RH)
	field.distances = image.get_data()
	return field


func is_valid() -> bool:
	return size.x > 0 and distances.size() == size.x * size.y * size.z * 2


## Distance to the skin in metres at a point in the space of the baked node, negative inside. Points outside the
## baked box count as far away. Safe to call from worker threads.
func sample(point: Vector3) -> float:
	if not _unpacked:
		_unpack()
	var g := (point - origin) / cell_size
	if g.x < 0.0 or g.y < 0.0 or g.z < 0.0 or g.x >= size.x - 1 or g.y >= size.y - 1 or g.z >= size.z - 1:
		return 1.0
	var x := int(g.x)
	var y := int(g.y)
	var z := int(g.z)
	var fx := g.x - x
	var fy := g.y - y
	var row := size.x
	var layer := size.x * size.y
	var i := x + row * y + layer * z
	var near := lerpf(
			lerpf(_values[i], _values[i + 1], fx),
			lerpf(_values[i + row], _values[i + row + 1], fx), fy)
	i += layer
	var far := lerpf(
			lerpf(_values[i], _values[i + 1], fx),
			lerpf(_values[i + row], _values[i + row + 1], fx), fy)
	return lerpf(near, far, g.z - z)


## Distance from the origin of the baked node to the far corner of the box.
func get_reach() -> float:
	return origin.abs().max((origin + Vector3(size) * cell_size).abs()).length()


## Direction away from the skin.
func normal(point: Vector3) -> Vector3:
	var h := cell_size
	return Vector3(
		sample(point + Vector3(h, 0.0, 0.0)) - sample(point - Vector3(h, 0.0, 0.0)),
		sample(point + Vector3(0.0, h, 0.0)) - sample(point - Vector3(0.0, h, 0.0)),
		sample(point + Vector3(0.0, 0.0, h)) - sample(point - Vector3(0.0, 0.0, h))
	).normalized()


## Coarse mesh of the skin as the solver sees it, for debug views.
func get_surface_mesh(step: int = 3) -> ArrayMesh:
	if _surface_mesh != null:
		return _surface_mesh
	if not _unpacked:
		_unpack()
	# Surface nets: one vertex per cell the surface passes through, one quad per grid edge it crosses.
	@warning_ignore("integer_division")
	var n := (size - Vector3i.ONE) / step
	var strides := Vector3i(step, size.x * step, size.x * size.y * step)
	var vertices := PackedVector3Array()
	var indices := PackedInt32Array()
	var vertex_of: Dictionary[int, int] = {}
	for z: int in range(n.z):
		for y: int in range(n.y):
			for x: int in range(n.x):
				var base := x * strides.x + y * strides.y + z * strides.z
				var sum := Vector3.ZERO
				var crossings := 0
				for axis: int in range(3):
					var u := (axis + 1) % 3
					var v := (axis + 2) % 3
					for corner: int in range(4):
						var from := base + (corner & 1) * strides[u] + (corner >> 1) * strides[v]
						var a := _values[from]
						var b := _values[from + strides[axis]]
						if (a < 0.0) != (b < 0.0):
							var at := Vector3.ZERO
							at[axis] = a / (a - b)
							at[u] = corner & 1
							at[v] = corner >> 1
							sum += at
							crossings += 1
				if crossings == 0:
					continue
				vertex_of[base] = vertices.size()
				vertices.append(origin + (Vector3(x, y, z) + sum / crossings) * (cell_size * step))
				for axis: int in range(3):
					var back_u := strides[(axis + 1) % 3]
					var back_v := strides[(axis + 2) % 3]
					if (_values[base] < 0.0) == (_values[base + strides[axis]] < 0.0):
						continue
					if vertex_of.has(base - back_u) and vertex_of.has(base - back_v) and vertex_of.has(base - back_u - back_v):
						indices.append_array(PackedInt32Array([
							vertex_of[base], vertex_of[base - back_u], vertex_of[base - back_u - back_v],
							vertex_of[base], vertex_of[base - back_u - back_v], vertex_of[base - back_v]]))
	_surface_mesh = ArrayMesh.new()
	if indices.is_empty():
		return _surface_mesh
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_INDEX] = indices
	var normals := PackedVector3Array()
	for vertex: Vector3 in vertices:
		normals.append(normal(vertex))
	arrays[Mesh.ARRAY_NORMAL] = normals
	_surface_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return _surface_mesh


func _unpack() -> void:
	_values_lock.lock()
	if not _unpacked:
		var image := Image.create_from_data(size.x, size.y * size.z, false, Image.FORMAT_RH, distances)
		image.convert(Image.FORMAT_RF)
		_values = image.get_data().to_float32_array()
		_unpacked = true
	_values_lock.unlock()
