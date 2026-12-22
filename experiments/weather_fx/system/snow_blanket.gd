class_name SnowBlanket
extends Node3D
## The snow surface: nested square rings of a grid that follow the camera and read their height from
## the ground memory. The rings cost the same whether there is one house below them or a town.

var _rings: Array[MeshInstance3D] = []
var _sizes: PackedFloat32Array = PackedFloat32Array()


func build(quality: WeatherQuality) -> void:
	var cells := quality.snow_ring_cells
	# The outermost ring just fills the map.
	var finest := quality.map_extent / float(cells) / pow(2.0, quality.snow_rings - 1)
	var shader := WeatherFX.load_shader("snow_blanket")
	var full := _grid(cells, false)
	var holed := _grid(cells, true)
	# A second, smaller set of rings carries the snow on below the edge of roofs.
	for index: int in quality.snow_rings + mini(quality.snow_rings, 4):
		var under := index >= quality.snow_rings
		var i := index - quality.snow_rings if under else index
		var cell := finest * pow(2.0, i)
		var material := ShaderMaterial.new()
		material.shader = shader
		material.set_shader_parameter("cell", cell)
		material.set_shader_parameter("half_cells", cells * 0.5)
		material.set_shader_parameter("under", under)
		var ring := MeshInstance3D.new()
		ring.mesh = full if i == 0 else holed
		ring.material_override = material
		ring.layers = Precipitation.FX_LAYER
		ring.custom_aabb = AABB(Vector3.ONE * -120.0, Vector3.ONE * 240.0)
		ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(ring)
		_rings.append(ring)
		_sizes.append(cell)


func update(eye: Vector3, depth: float) -> void:
	visible = depth > 0.002
	if not visible:
		return
	global_position = eye
	for i: int in _rings.size():
		var step := _sizes[i] * 2.0
		var centre := Vector2(roundf(eye.x / step), roundf(eye.z / step)) * step
		(_rings[i].material_override as ShaderMaterial).set_shader_parameter("centre", centre)


## A square grid with unit cells. With `hole`, the middle that the next finer ring covers is left out,
## less one cell, because the finer ring moves in smaller steps.
static func _grid(cells: int, hole: bool) -> ArrayMesh:
	var points := PackedVector3Array()
	var indices := PackedInt32Array()
	@warning_ignore("integer_division")
	var half := cells / 2
	for z: int in cells + 1:
		for x: int in cells + 1:
			points.append(Vector3(x - half, 0.0, z - half))
	@warning_ignore("integer_division")
	var inner := cells / 4 - 1
	for z: int in cells:
		for x: int in cells:
			var cx := x - half
			var cz := z - half
			if hole and cx >= -inner and cx < inner and cz >= -inner and cz < inner:
				continue
			var a := z * (cells + 1) + x
			var b := a + cells + 1
			if (x + z) % 2 == 0:
				indices.append_array([a, a + 1, b + 1, a, b + 1, b])
			else:
				indices.append_array([a, a + 1, b, a + 1, b + 1, b])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
