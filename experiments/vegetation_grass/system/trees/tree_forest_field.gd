class_name TreeForestField
extends Node3D
## Forests of any number of species. Near the camera trees are meshes; between `lod_fade_start` and
## `lod_fade_end` they dissolve into impostors, which carry on to the horizon.
## Trees sit in square chunks so that the engine can cull them. Impostor shadows are separate
## shadow-only chunks, switched off beyond `impostor_shadow_max_dist`.

@export_range(15.0, 120.0, 1.0) var lod_fade_start: float = 28.0:
	set(v):
		lod_fade_start = v
		_sync_lod_uniforms()

@export_range(20.0, 150.0, 1.0) var lod_fade_end: float = 40.0:
	set(v):
		lod_fade_end = maxf(v, lod_fade_start + 2.0)
		_sync_lod_uniforms()

@export_range(0.0, 1.5, 0.05) var parallax_strength: float = 0.35:
	set(v):
		parallax_strength = v
		_sync_impostor_uniforms()

@export_range(0.0, 1.5, 0.05) var wind_sway_strength: float = 0.38:
	set(v):
		wind_sway_strength = v
		_sync_impostor_uniforms()

@export_range(40.0, 220.0, 5.0) var impostor_shadow_max_dist: float = 115.0
@export var impostor_cast_shadows: bool = true

var debug_mode: int = 0:
	set(v):
		debug_mode = clampi(v, 0, 6)
		_sync_debug_uniforms()

var wind_field: Node = null ## soft-bound "wind_provider"

var _impostor_close_shader: Shader = null
var _impostor_forest_shader: Shader = null
var _impostor_shadow_shader: Shader = null
var _hero_shader: Shader = null
var _quad_mesh: ArrayMesh = null
var _species_entries: Array[Dictionary] = []
var _total_trees: int = 0


func _init() -> void:
	process_priority = -70


func _ready() -> void:
	var base_dir: String = (get_script() as Script).resource_path.get_base_dir()
	_impostor_close_shader = load(base_dir.path_join("shaders/octahedral_impostor.gdshader")) as Shader
	_impostor_forest_shader = load(base_dir.path_join("shaders/octahedral_impostor_forest.gdshader")) as Shader
	_impostor_shadow_shader = load(base_dir.path_join("shaders/octahedral_impostor_shadow.gdshader")) as Shader
	_hero_shader = load(base_dir.path_join("shaders/hero_tree_wind.gdshader")) as Shader
	_quad_mesh = create_impostor_quad_mesh()
	wind_field = get_tree().get_first_node_in_group("wind_provider")


static func create_impostor_quad_mesh() -> ArrayMesh:
	var verts := PackedVector3Array([
		Vector3(-1.0, -1.0, 0.0),
		Vector3( 1.0, -1.0, 0.0),
		Vector3( 1.0,  1.0, 0.0),
		Vector3(-1.0,  1.0, 0.0),
	])
	var norms := PackedVector3Array([
		Vector3(0.0, 0.0, 1.0),
		Vector3(0.0, 0.0, 1.0),
		Vector3(0.0, 0.0, 1.0),
		Vector3(0.0, 0.0, 1.0),
	])
	var uvs := PackedVector2Array([
		Vector2(0.0, 1.0),
		Vector2(1.0, 1.0),
		Vector2(1.0, 0.0),
		Vector2(0.0, 0.0),
	])
	var indices := PackedInt32Array([0, 1, 2, 0, 2, 3])
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return m


func create_impostor_material(data: OctahedralImpostorData, is_standalone: bool = false) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = _impostor_close_shader if is_standalone else _impostor_forest_shader
	mat.set_shader_parameter("albedo_alpha_tex", data.albedo_alpha_texture)
	mat.set_shader_parameter("normal_depth_tex", data.normal_depth_texture)
	mat.set_shader_parameter("orm_sss_tex", data.orm_sss_texture)
	mat.set_shader_parameter("grid_size", data.grid_size)
	mat.set_shader_parameter("bounding_center", data.bounding_center)
	mat.set_shader_parameter("bounding_radius", data.bounding_radius)
	mat.set_shader_parameter("parallax_strength", parallax_strength)
	mat.set_shader_parameter("wind_sway_strength", wind_sway_strength)
	mat.set_shader_parameter("fade_in_start", 0.0 if is_standalone else lod_fade_start)
	mat.set_shader_parameter("fade_in_end", 0.0 if is_standalone else lod_fade_end)
	mat.set_shader_parameter("debug_mode", debug_mode)
	mat.set_shader_parameter("shadow_map_range", 1.0e6 if is_standalone else impostor_shadow_max_dist)
	return mat


## Material for the shadow-only twin of an impostor quad.
func create_shadow_material(data: OctahedralImpostorData, is_standalone: bool = false) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = _impostor_shadow_shader
	mat.set_shader_parameter("albedo_alpha_tex", data.albedo_alpha_texture)
	mat.set_shader_parameter("normal_depth_tex", data.normal_depth_texture)
	mat.set_shader_parameter("grid_size", data.grid_size)
	mat.set_shader_parameter("bounding_center", data.bounding_center)
	mat.set_shader_parameter("bounding_radius", data.bounding_radius)
	mat.set_shader_parameter("fade_in_start", 0.0 if is_standalone else lod_fade_start)
	mat.set_shader_parameter("fade_in_end", 0.0 if is_standalone else lod_fade_end)
	return mat


func build_hero_mesh_and_materials(scene: PackedScene, data: OctahedralImpostorData, is_standalone: bool = false) -> Dictionary:
	var temp: Node3D = scene.instantiate() as Node3D
	var first_mi: MeshInstance3D = _find_first_mesh_instance(temp)
	var mesh_copy: Mesh = null
	var mats: Array[ShaderMaterial] = []
	if first_mi != null and first_mi.mesh != null:
		mesh_copy = first_mi.mesh.duplicate() as Mesh
		for s: int in range(mesh_copy.get_surface_count()):
			var orig_mat: Material = first_mi.get_active_material(s)
			var hm := ShaderMaterial.new()
			hm.shader = _hero_shader
			hm.set_shader_parameter("tree_height", data.tree_height)
			hm.set_shader_parameter("crown_center", data.bounding_center)
			hm.set_shader_parameter("wind_sway_strength", wind_sway_strength)
			hm.set_shader_parameter("fade_out_start", 0.0 if is_standalone else lod_fade_start)
			hm.set_shader_parameter("fade_out_end", 0.0 if is_standalone else lod_fade_end)
			hm.set_shader_parameter("debug_mode", debug_mode)

			var info: Dictionary = OctahedralImpostorBaker.read_material(orig_mat)
			hm.set_shader_parameter("albedo_tint", info["tint"])
			if info["texture"] != null:
				hm.set_shader_parameter("albedo_tex", info["texture"])
			hm.set_shader_parameter("use_albedo_tex", 1.0 if info["texture"] != null else 0.0)
			hm.set_shader_parameter("use_alpha_scissor", 1.0 if info["is_leaf"] else 0.0)
			hm.set_shader_parameter("alpha_scissor", 0.24)
			hm.set_shader_parameter("roughness_val", info["roughness"])
			hm.set_shader_parameter("is_leaf_surface", 1.0 if info["is_leaf"] else 0.0)
			mesh_copy.surface_set_material(s, hm)
			mats.append(hm)
	temp.free()
	return {"mesh": mesh_copy, "materials": mats}


## Adds all trees of one species.
func add_species_forest(
		species_name: String,
		hero_scene: PackedScene,
		impostor_data: OctahedralImpostorData,
		transforms: Array[Transform3D],
		hero_chunk_size: float = 40.0,
		impostor_chunk_size: float = 96.0
) -> void:
	if hero_scene == null or impostor_data == null or transforms.is_empty():
		return

	var hero_pack: Dictionary = build_hero_mesh_and_materials(hero_scene, impostor_data, false)
	var hero_mesh: Mesh = hero_pack["mesh"]
	var hero_mats: Array[ShaderMaterial] = hero_pack["materials"]
	var imp_mat: ShaderMaterial = create_impostor_material(impostor_data, false)

	var shd_mat: ShaderMaterial = create_shadow_material(impostor_data)
	var rad_pad: float = impostor_data.bounding_radius * 2.0

	# Impostors, each chunk with a shadow-only twin on the same instance data
	var imp_chunks: Dictionary = _bucket_transforms_into_chunks(transforms, impostor_chunk_size)
	var imp_nodes: Array[Dictionary] = []
	for key: Vector2i in imp_chunks.keys():
		var list: Array[Transform3D] = imp_chunks[key]
		var imm: MultiMesh = _build_chunk_multimesh(_quad_mesh, list)
		var aabb: AABB = _compute_chunk_aabb(list, rad_pad)

		var immi := MultiMeshInstance3D.new()
		immi.name = "%s_ImpTile_%d_%d" % [species_name, key.x, key.y]
		immi.multimesh = imm
		immi.material_override = imp_mat
		immi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		immi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		immi.custom_aabb = aabb
		add_child(immi)

		var shd_mmi := MultiMeshInstance3D.new()
		shd_mmi.name = "%s_ImpShd_%d_%d" % [species_name, key.x, key.y]
		shd_mmi.multimesh = imm
		shd_mmi.material_override = shd_mat
		shd_mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		shd_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		shd_mmi.custom_aabb = aabb
		add_child(shd_mmi)

		imp_nodes.append({"node": immi, "shadow_node": shd_mmi, "center": aabb.get_center(), "half_diag": impostor_chunk_size * 0.72})

	# Meshes
	var hero_chunks: Dictionary = _bucket_transforms_into_chunks(transforms, hero_chunk_size)
	var hero_nodes: Array[Dictionary] = []
	for key: Vector2i in hero_chunks.keys():
		var list: Array[Transform3D] = hero_chunks[key]
		var hmm: MultiMesh = _build_chunk_multimesh(hero_mesh, list)
		var aabb: AABB = _compute_chunk_aabb(list, rad_pad)

		var hmmi := MultiMeshInstance3D.new()
		hmmi.name = "%s_HeroChunk_%d_%d" % [species_name, key.x, key.y]
		hmmi.multimesh = hmm
		hmmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		hmmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		hmmi.custom_aabb = aabb
		add_child(hmmi)
		hero_nodes.append({"node": hmmi, "center": aabb.get_center(), "half_diag": hero_chunk_size * 0.72})

	_total_trees += transforms.size()
	_species_entries.append({
		"name": species_name,
		"data": impostor_data,
		"impostor_nodes": imp_nodes,
		"impostor_mat": imp_mat,
		"shadow_mat": shd_mat,
		"hero_mats": hero_mats,
		"hero_nodes": hero_nodes,
		"count": transforms.size(),
	})


func get_stats() -> Dictionary:
	var active_hero: int = 0
	var total_hero: int = 0
	var shadow_imp: int = 0
	var total_imp: int = 0
	for sp: Dictionary in _species_entries:
		var hnodes: Array = sp["hero_nodes"]
		total_hero += hnodes.size()
		for entry in hnodes:
			var n: Node3D = (entry as Dictionary)["node"]
			if is_instance_valid(n) and n.visible:
				active_hero += 1
		var inodes: Array = sp["impostor_nodes"]
		total_imp += inodes.size()
		for entry in inodes:
			var sn: Node3D = (entry as Dictionary)["shadow_node"]
			if is_instance_valid(sn) and sn.visible:
				shadow_imp += 1
	return {
		"total_trees": _total_trees,
		"species_count": _species_entries.size(),
		"active_hero_chunks": active_hero,
		"total_hero_chunks": total_hero,
		"shadow_imp_tiles": shadow_imp,
		"total_imp_tiles": total_imp,
	}


func _process(_delta: float) -> void:
	if wind_field == null:
		wind_field = get_tree().get_first_node_in_group("wind_provider")
	var cam: Camera3D = get_viewport().get_camera_3d() if get_viewport() != null else null
	var cam_pos: Vector3 = cam.global_position if (cam != null and cam.is_inside_tree()) else Vector3.ZERO
	var cam_xz := Vector2(cam_pos.x, cam_pos.z)
	var has_wind: bool = wind_field != null and is_instance_valid(wind_field) and bool(wind_field.get("is_gpu_ready")) and wind_field.get("wind_texture") != null
	var stime: float = float(wind_field.call("get_wind_time")) if has_wind else float(Time.get_ticks_msec()) * 0.001

	for sp: Dictionary in _species_entries:
		var imp_mat: ShaderMaterial = sp["impostor_mat"]
		var shd_mat: ShaderMaterial = sp["shadow_mat"]
		_push_wind_and_cam(imp_mat, cam_pos, has_wind, stime)
		if shd_mat != null:
			shd_mat.set_shader_parameter("player_camera_pos", cam_pos)
		for hm in sp["hero_mats"]:
			_push_wind_and_cam(hm as ShaderMaterial, cam_pos, has_wind, stime)

		for entry in sp["hero_nodes"]:
			var d: Dictionary = entry as Dictionary
			var mmi: MultiMeshInstance3D = d["node"]
			var c: Vector3 = d["center"]
			var hdiag: float = float(d["half_diag"])
			mmi.visible = Vector2(c.x, c.z).distance_to(cam_xz) <= (lod_fade_end + hdiag)

		for entry in sp["impostor_nodes"]:
			var d: Dictionary = entry as Dictionary
			var smmi: MultiMeshInstance3D = d["shadow_node"]
			var c: Vector3 = d["center"]
			var hdiag: float = float(d["half_diag"])
			var near_d: float = Vector2(c.x, c.z).distance_to(cam_xz) - hdiag
			smmi.visible = impostor_cast_shadows and (near_d <= impostor_shadow_max_dist)


func _push_wind_and_cam(mat: ShaderMaterial, cam_pos: Vector3, has_wind: bool, stime: float) -> void:
	if mat == null:
		return
	mat.set_shader_parameter("player_camera_pos", cam_pos)
	mat.set_shader_parameter("sim_time", stime)
	if has_wind:
		mat.set_shader_parameter("wind_field_tex", wind_field.get("wind_texture"))
		mat.set_shader_parameter("wind_origin_xz", wind_field.get("field_origin_xz"))
		mat.set_shader_parameter("wind_extent", wind_field.get("field_extent"))
		mat.set_shader_parameter("wind_enabled", 1.0)
	else:
		mat.set_shader_parameter("wind_enabled", 0.0)


func _sync_lod_uniforms() -> void:
	for sp: Dictionary in _species_entries:
		var imp_mat: ShaderMaterial = sp["impostor_mat"]
		if imp_mat != null:
			imp_mat.set_shader_parameter("fade_in_start", lod_fade_start)
			imp_mat.set_shader_parameter("fade_in_end", lod_fade_end)
		var shd_mat: ShaderMaterial = sp["shadow_mat"]
		if shd_mat != null:
			shd_mat.set_shader_parameter("fade_in_start", lod_fade_start)
			shd_mat.set_shader_parameter("fade_in_end", lod_fade_end)
		for hm in sp["hero_mats"]:
			(hm as ShaderMaterial).set_shader_parameter("fade_out_start", lod_fade_start)
			(hm as ShaderMaterial).set_shader_parameter("fade_out_end", lod_fade_end)


func _sync_impostor_uniforms() -> void:
	for sp: Dictionary in _species_entries:
		var imp_mat: ShaderMaterial = sp["impostor_mat"]
		if imp_mat != null:
			imp_mat.set_shader_parameter("parallax_strength", parallax_strength)
			imp_mat.set_shader_parameter("wind_sway_strength", wind_sway_strength)
		for hm in sp["hero_mats"]:
			(hm as ShaderMaterial).set_shader_parameter("wind_sway_strength", wind_sway_strength)


func _sync_debug_uniforms() -> void:
	for sp: Dictionary in _species_entries:
		var imp_mat: ShaderMaterial = sp["impostor_mat"]
		if imp_mat != null:
			imp_mat.set_shader_parameter("debug_mode", debug_mode)
		for hm in sp["hero_mats"]:
			(hm as ShaderMaterial).set_shader_parameter("debug_mode", debug_mode)


static func _bucket_transforms_into_chunks(transforms: Array[Transform3D], chunk_size: float) -> Dictionary:
	var chunks: Dictionary = {}
	for xf: Transform3D in transforms:
		var key := Vector2i(int(floorf(xf.origin.x / chunk_size)), int(floorf(xf.origin.z / chunk_size)))
		if not chunks.has(key):
			chunks[key] = [] as Array[Transform3D]
		(chunks[key] as Array[Transform3D]).append(xf)
	return chunks


static func _build_chunk_multimesh(mesh: Mesh, transforms: Array[Transform3D]) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = transforms.size()
	for i: int in range(transforms.size()):
		mm.set_instance_transform(i, transforms[i])
	return mm


static func _compute_chunk_aabb(transforms: Array[Transform3D], rad_pad: float) -> AABB:
	var cmin := Vector3(1e9, 1e9, 1e9)
	var cmax := Vector3(-1e9, -1e9, -1e9)
	var pad_min := Vector3(rad_pad, 2.0, rad_pad)
	var pad_max := Vector3(rad_pad, rad_pad * 2.0, rad_pad)
	for xf: Transform3D in transforms:
		var p: Vector3 = xf.origin
		cmin = cmin.min(p - pad_min)
		cmax = cmax.max(p + pad_max)
	return AABB(cmin, cmax - cmin)


static func _find_first_mesh_instance(node: Node) -> MeshInstance3D:
	if node is MeshInstance3D:
		return node as MeshInstance3D
	for c: Node in node.get_children():
		var found: MeshInstance3D = _find_first_mesh_instance(c)
		if found != null:
			return found
	return null
