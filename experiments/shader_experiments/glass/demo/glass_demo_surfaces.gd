class_name GlassDemoSurfaces
extends RefCounted
## Textured materials for the demo, and boxes whose texture has the right size in metres.

const MAPS: String = "%s/textures/%s_%s.jpg"


## `tile` is how many metres one image covers. Use it with box(), which puts metres in the UVs.
static func load_material(name: String, tile: Vector2, tint: Color = Color.WHITE) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_texture = _load_map(name, "albedo")
	material.albedo_color = tint
	material.normal_enabled = true
	material.normal_texture = _load_map(name, "normal")
	var packed: Texture2D = _load_map(name, "orm")
	material.ao_enabled = true
	material.ao_texture = packed
	material.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	material.roughness_texture = packed
	material.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
	material.metallic = 1.0
	material.metallic_texture = packed
	material.metallic_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_BLUE
	material.uv1_scale = Vector3(1.0 / tile.x, 1.0 / tile.y, 1.0)
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return material


## The wet-weather material lets puddles fill the joints of a surface first if it knows the heights.
static func add_heights(root: Node) -> void:
	for node: Node in root.find_children("*", "MeshInstance3D", true, false):
		var wet := (node as MeshInstance3D).material_override as ShaderMaterial
		var albedo: Texture2D = wet.get_shader_parameter(&"albedo_tex") as Texture2D if wet != null else null
		if albedo == null:
			continue
		var path: String = albedo.resource_path.replace("_albedo.", "_height.")
		if ResourceLoader.exists(path):
			wet.set_shader_parameter(&"height_tex", load(path))


## A box around `at` whose UVs are metres counted from `origin`, so that neighbours line up.
## `turned` rotates the image by a quarter: the grain runs up the sides, and lanes along X.
static func box(size: Vector3, at: Vector3, origin: Vector3 = Vector3.ZERO, turned: bool = false) -> ArrayMesh:
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var tangents := PackedFloat32Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	for normal: Vector3 in [Vector3.RIGHT, Vector3.LEFT, Vector3.UP, Vector3.DOWN, Vector3.BACK, Vector3.FORWARD]:
		var u: Vector3 = Vector3.RIGHT if normal.y != 0.0 else Vector3.UP.cross(normal)
		var v: Vector3 = -normal.cross(u)
		if turned:
			u = -v
			v = -normal.cross(u)
		var first: int = points.size()
		for corner: Vector2 in [Vector2(-0.5, -0.5), Vector2(0.5, -0.5), Vector2(0.5, 0.5), Vector2(-0.5, 0.5)]:
			var point: Vector3 = (normal * 0.5 + u * corner.x + v * corner.y) * size
			points.append(point)
			normals.append(normal)
			tangents.append_array([u.x, u.y, u.z, 1.0])
			uvs.append(Vector2((point + at - origin).dot(u), (point + at - origin).dot(v)))
		indices.append_array([first, first + 1, first + 2, first, first + 2, first + 3])
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TANGENT] = tangents
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## A ball with uneven lumps, for trees and hedges.
static func bush(radius: float, variation: int) -> ArrayMesh:
	var ball := SphereMesh.new()
	ball.radius = radius
	ball.height = radius * 2.0
	ball.radial_segments = 48
	ball.rings = 24
	var noise := FastNoiseLite.new()
	noise.seed = variation
	noise.frequency = 1.1 / radius
	noise.fractal_octaves = 3
	var arrays: Array = ball.get_mesh_arrays()
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	for i: int in points.size():
		points[i] *= 1.0 + 0.45 * noise.get_noise_3dv(points[i])
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_NORMAL] = null
	arrays[Mesh.ARRAY_TANGENT] = null
	var tool := SurfaceTool.new()
	tool.create_from_arrays(arrays)
	tool.generate_normals()
	tool.generate_tangents()
	return tool.commit()


static func _load_map(name: String, map: String) -> Texture2D:
	return load(MAPS % [(GlassDemoSurfaces as Script).resource_path.get_base_dir(), name, map]) as Texture2D
