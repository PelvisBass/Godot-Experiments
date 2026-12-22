class_name GrassField
extends Node3D
## Grass around the camera: tiles of blades in four rings, each with fewer and wider blades than the last.
## Every blade is placed and bent in the vertex shader; nothing is uploaded per frame.
## Soft-links to a shared "wind_provider" (weather module) and auto-discovers VegetationInteractionField.

enum QualityTier {
	LOW = 0,
	MEDIUM = 1,
	HIGH = 2,
	ULTRA = 3,
}

@export var style_profile: GrassStyleProfile = null:
	set(v):
		if style_profile == v:
			return
		style_profile = v
		if _initialized and style_profile != null:
			_push_style_profile_uniforms(style_profile)

@export var quality_tier: QualityTier = QualityTier.HIGH:
	set(v):
		var clamped: QualityTier = clampi(v, QualityTier.LOW, QualityTier.ULTRA) as QualityTier
		if quality_tier == clamped:
			return
		quality_tier = clamped
		if _initialized:
			_rebuild_for_quality_tier()

@export var cast_shadows_near_tier: bool = true:
	set(v):
		cast_shadows_near_tier = v
		_update_shadow_modes()

@export var cast_shadows_mid_tier: bool = true:
	set(v):
		cast_shadows_mid_tier = v
		_update_shadow_modes()

var debug_shadow_view: bool = false:
	set(v):
		debug_shadow_view = v
		for tier: Dictionary in _tiers:
			var mat: ShaderMaterial = tier["material"]
			if mat != null:
				mat.set_shader_parameter("debug_shadow_view", 1.0 if debug_shadow_view else 0.0)

@export_range(0.1, 1.5, 0.05) var density_multiplier: float = 1.0:
	set(v):
		density_multiplier = v
		_push_shared_uniforms()

var terrain_map: VegetationTerrainMap = null
var wind_field: Node = null ## soft-bound "wind_provider" (see find_wind_provider)
var interaction_field: Node = null

var _initialized: bool = false
var _blade_shader: Shader = null

## One entry per ring, near to far.
var _tiers: Array[Dictionary] = []
var _total_active_tiles: int = 0
var _estimated_total_blades: int = 0
var _estimated_visible_blades: int = 0


func _init() -> void:
	process_priority = -80


func _ready() -> void:
	if style_profile == null:
		style_profile = GrassStyleProfile.create_lush_meadow()

	var shader_path: String = (get_script() as Script).resource_path.get_base_dir().path_join("shaders/grass_blade.gdshader")
	_blade_shader = load(shader_path) as Shader
	if _blade_shader == null:
		push_error("GrassField: failed to load grass_blade.gdshader at " + shader_path)
		return

	_discover_shared_fields()
	_rebuild_tiers()
	_initialized = true
	apply_style_profile(style_profile)
	if terrain_map != null:
		set_terrain_map(terrain_map)


func _discover_shared_fields() -> void:
	var tree: SceneTree = get_tree()
	if tree == null:
		return
	if wind_field == null:
		wind_field = find_wind_provider(tree)
	if interaction_field == null:
		var inter_nodes: Array[Node] = tree.get_nodes_in_group("vegetation_interaction_field")
		for n: Node in inter_nodes:
			if is_instance_valid(n):
				interaction_field = n
				break


func set_terrain_map(map: VegetationTerrainMap) -> void:
	terrain_map = map
	if not _initialized or terrain_map == null:
		return
	for tier: Dictionary in _tiers:
		var mat: ShaderMaterial = tier["material"]
		if mat == null:
			continue
		mat.set_shader_parameter("terrain_height_normal_tex", terrain_map.height_normal_texture)
		mat.set_shader_parameter("terrain_biome_tex", terrain_map.biome_texture)
		mat.set_shader_parameter("terrain_origin_xz", terrain_map.domain_origin_xz)
		mat.set_shader_parameter("terrain_size_xz", terrain_map.domain_size_xz)
		# Force AABB recalculation on next snap
		tier["last_center_tile"] = Vector2i(999999, 999999)


func set_interaction_field(field: Node) -> void:
	interaction_field = field


func set_quality_tier(tier_idx: int) -> void:
	var clamped: QualityTier = clampi(tier_idx, QualityTier.LOW, QualityTier.ULTRA) as QualityTier
	if quality_tier == clamped and _initialized and not _tiers.is_empty():
		return
	quality_tier = clamped
	if _initialized:
		_rebuild_for_quality_tier()


func _rebuild_for_quality_tier() -> void:
	_rebuild_tiers()
	if style_profile != null:
		_push_style_profile_uniforms(style_profile)
	if terrain_map != null:
		set_terrain_map(terrain_map)


func apply_style_profile(profile: GrassStyleProfile) -> void:
	if profile == null:
		return
	if style_profile != profile:
		style_profile = profile
	else:
		_push_style_profile_uniforms(profile)


func _push_style_profile_uniforms(profile: GrassStyleProfile) -> void:
	if profile == null:
		return
	for tier: Dictionary in _tiers:
		var mat: ShaderMaterial = tier["material"]
		if mat == null:
			continue
		mat.set_shader_parameter("blade_height", profile.blade_height)
		mat.set_shader_parameter("height_variation", profile.height_variation)
		mat.set_shader_parameter("blade_width", profile.blade_width)
		mat.set_shader_parameter("width_taper", profile.width_taper)
		mat.set_shader_parameter("natural_bend", profile.natural_bend)
		mat.set_shader_parameter("droop_curve", profile.droop_curve)
		mat.set_shader_parameter("view_thickening", profile.view_thickening)
		mat.set_shader_parameter("clump_scale", profile.clump_scale)
		mat.set_shader_parameter("clump_pull", profile.clump_pull)
		mat.set_shader_parameter("clump_height_influence", profile.clump_height_influence)
		mat.set_shader_parameter("clump_facing_cohesion", profile.clump_facing_cohesion)
		mat.set_shader_parameter("wind_flexibility", profile.wind_flexibility)
		mat.set_shader_parameter("flutter_strength", profile.flutter_strength)
		mat.set_shader_parameter("flutter_frequency", profile.flutter_frequency)
		mat.set_shader_parameter("gust_highlight_strength", profile.gust_highlight_strength)
		mat.set_shader_parameter("root_color", profile.root_color)
		mat.set_shader_parameter("mid_color", profile.mid_color)
		mat.set_shader_parameter("tip_color", profile.tip_color)
		mat.set_shader_parameter("dry_tip_color", profile.dry_tip_color)
		mat.set_shader_parameter("translucency_color", profile.translucency_color)
		mat.set_shader_parameter("translucency_strength", profile.translucency_strength)
		mat.set_shader_parameter("blade_roughness", profile.roughness)
		mat.set_shader_parameter("specular_strength", profile.specular_strength)
		mat.set_shader_parameter("root_ao", profile.root_ao)
		mat.set_shader_parameter("ao_power", profile.ao_power)
		mat.set_shader_parameter("curved_normal_strength", profile.curved_normal_strength)
		mat.set_shader_parameter("terrain_normal_blend", profile.terrain_normal_blend)
		mat.set_shader_parameter("stylized_blend", profile.stylized_blend)
		mat.set_shader_parameter("cel_shadow_tint", profile.cel_shadow_tint)
		mat.set_shader_parameter("cel_gust_streak_color", profile.cel_gust_streak_color)
		mat.set_shader_parameter("cel_shadow_threshold", profile.cel_shadow_threshold)
		mat.set_shader_parameter("cel_shadow_softness", profile.cel_shadow_softness)


func set_stylized_blend(value: float) -> void:
	if style_profile != null:
		style_profile.stylized_blend = clampf(value, 0.0, 1.0)
	for tier: Dictionary in _tiers:
		var mat: ShaderMaterial = tier["material"]
		if mat != null:
			mat.set_shader_parameter("stylized_blend", clampf(value, 0.0, 1.0))


func get_stats() -> Dictionary:
	return {
		"quality_tier": QualityTier.keys()[quality_tier],
		"active_tiles": _total_active_tiles,
		"total_blades_pool": _estimated_total_blades,
		"approx_in_frustum_blades": _estimated_visible_blades,
	}


func _process(_delta: float) -> void:
	if not _initialized:
		return
	if wind_field == null or interaction_field == null:
		_discover_shared_fields()

	var cam: Camera3D = get_viewport().get_camera_3d() if get_viewport() != null else null
	var cam_pos: Vector3 = cam.global_position if (cam != null and cam.is_inside_tree()) else Vector3.ZERO
	var cam_fwd: Vector3 = (-cam.global_transform.basis.z) if (cam != null and cam.is_inside_tree()) else Vector3(0.0, 0.0, -1.0)

	_snap_tiles_to_camera(cam_pos, cam_fwd)
	_push_per_frame_uniforms(cam_pos)


## Rings from near to far. Only tile size, blades along a tile edge, reach and blade segments are chosen;
## the rest follows. Before a ring ends it thins to the next ring's density, and its blades widen with the
## square root of what was lost, so there is no visible seam.
func _get_tier_configs() -> Array[Dictionary]:
	var tile_sizes: Array[float] = [6.0, 12.0, 24.0, 40.0]
	var blades_per_edge: Array[int] = [84, 84, 86, 78]
	var reach: Array[float] = [12.0, 36.0, 70.0, 118.0]
	var fade: Array[float] = [4.0, 9.0, 14.0, 18.0]
	var segments: Array[int] = [5, 3, 2, 1]
	var amount: float = [0.5, 0.7, 0.85, 1.0][quality_tier]
	var reach_scale: float = [0.85, 0.92, 0.96, 1.0][quality_tier]

	var configs: Array[Dictionary] = []
	for i: int in tile_sizes.size():
		var dim: int = roundi(float(blades_per_edge[i]) * amount)
		var density: float = pow(float(dim) / tile_sizes[i], 2.0)
		var last: bool = i == tile_sizes.size() - 1
		var next_density: float = density * 0.5 if last else pow(roundf(float(blades_per_edge[i + 1]) * amount) / tile_sizes[i + 1], 2.0)
		var full_density: float = pow(float(blades_per_edge[0]) / tile_sizes[0], 2.0)
		var start: float = 0.0 if i == 0 else reach[i - 1] * reach_scale
		var end: float = reach[i] * reach_scale
		configs.append({
			"segments": segments[i],
			"tile_size": tile_sizes[i],
			"grid_dim": dim,
			"span": 2 * ceili((end + fade[i] * 0.5 + 2.5) / tile_sizes[i]) + 1,
			"min_dist": start,
			"max_dist": end,
			"fade_in": 0.0 if i == 0 else fade[i - 1],
			"fade_out": fade[i],
			"thin_start": lerpf(start, end, 0.3),
			"thin_end": end - fade[i] * 0.3,
			"keep_ratio": 1.0 if last else next_density / density,
			"w_start": sqrt(full_density / density),
			"w_end": sqrt(full_density / next_density),
		})
	return configs


func _rebuild_tiers() -> void:
	for tier: Dictionary in _tiers:
		var tiles: Array = tier.get("tiles", [])
		for n in tiles:
			if is_instance_valid(n):
				n.queue_free()
	_tiers.clear()

	var configs: Array[Dictionary] = _get_tier_configs()
	for t_idx: int in range(configs.size()):
		var cfg: Dictionary = configs[t_idx]
		var segments: int = int(cfg["segments"])
		var tile_size: float = float(cfg["tile_size"])
		var grid_dim: int = int(cfg["grid_dim"])
		var span: int = int(cfg["span"])
		var instance_count: int = grid_dim * grid_dim

		var blade_mesh: ArrayMesh = _create_blade_mesh(segments)
		var mat := ShaderMaterial.new()
		mat.shader = _blade_shader
		mat.set_shader_parameter("tile_grid_dim", grid_dim)
		mat.set_shader_parameter("tile_size", tile_size)
		mat.set_shader_parameter("lod_min_dist", float(cfg["min_dist"]))
		mat.set_shader_parameter("lod_max_dist", float(cfg["max_dist"]))
		mat.set_shader_parameter("lod_fade_in_band", float(cfg["fade_in"]))
		mat.set_shader_parameter("lod_fade_out_band", float(cfg["fade_out"]))
		mat.set_shader_parameter("lod_thin_start", float(cfg["thin_start"]))
		mat.set_shader_parameter("lod_thin_end", float(cfg["thin_end"]))
		mat.set_shader_parameter("lod_thin_keep_ratio", float(cfg["keep_ratio"]))
		mat.set_shader_parameter("lod_width_start", float(cfg["w_start"]))
		mat.set_shader_parameter("lod_width_end", float(cfg["w_end"]))
		mat.set_shader_parameter("density_scale", density_multiplier)
		mat.set_shader_parameter("debug_shadow_view", 1.0 if debug_shadow_view else 0.0)

		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = blade_mesh
		mm.instance_count = instance_count
		var buf := PackedFloat32Array()
		buf.resize(instance_count * 12)
		for i: int in range(instance_count):
			var o: int = i * 12
			buf[o + 0] = 1.0
			buf[o + 5] = 1.0
			buf[o + 10] = 1.0
		mm.buffer = buf

		var tile_nodes: Array[MultiMeshInstance3D] = []
		var total_tiles: int = span * span
		var shadow_mode: GeometryInstance3D.ShadowCastingSetting = _get_shadow_mode_for_tier(t_idx)
		for k: int in range(total_tiles):
			var mmi := MultiMeshInstance3D.new()
			mmi.name = "GrassTier%d_Tile%d" % [t_idx, k]
			mmi.multimesh = mm
			mmi.material_override = mat
			mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
			mmi.cast_shadow = shadow_mode
			mmi.custom_aabb = AABB(Vector3(-0.5, -10.0, -0.5), Vector3(tile_size + 1.0, 25.0, tile_size + 1.0))
			add_child(mmi)
			tile_nodes.append(mmi)

		_tiers.append({
			"tier_index": t_idx,
			"tile_size": tile_size,
			"grid_dim": grid_dim,
			"span": span,
			"min_dist": float(cfg["min_dist"]),
			"max_dist": float(cfg["max_dist"]),
			"fade_in": float(cfg["fade_in"]),
			"fade_out": float(cfg["fade_out"]),
			"material": mat,
			"multimesh": mm,
			"tiles": tile_nodes,
			"last_center_tile": Vector2i(999999, 999999),
		})


func _get_shadow_mode_for_tier(t_idx: int) -> GeometryInstance3D.ShadowCastingSetting:
	# DOUBLE_SIDED prevents backface-culling thin single-sheet blades in the shadow map!
	if t_idx == 0 and cast_shadows_near_tier:
		return GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED
	if t_idx == 1 and cast_shadows_mid_tier and quality_tier >= QualityTier.HIGH:
		return GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED
	return GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _update_shadow_modes() -> void:
	for t_idx: int in range(_tiers.size()):
		var mode: GeometryInstance3D.ShadowCastingSetting = _get_shadow_mode_for_tier(t_idx)
		var tiles: Array = _tiers[t_idx]["tiles"]
		for mmi_var in tiles:
			var mmi: MultiMeshInstance3D = mmi_var as MultiMeshInstance3D
			if is_instance_valid(mmi):
				mmi.cast_shadow = mode


func _push_shared_uniforms() -> void:
	for tier: Dictionary in _tiers:
		var mat: ShaderMaterial = tier["material"]
		if mat != null:
			mat.set_shader_parameter("density_scale", density_multiplier)


func _snap_tiles_to_camera(cam_pos: Vector3, cam_fwd: Vector3) -> void:
	var active_tiles: int = 0
	var pool_blades: int = 0
	var vis_blades: int = 0
	var cam_xz := Vector2(cam_pos.x, cam_pos.z)
	var fwd_xz := Vector2(cam_fwd.x, cam_fwd.z).normalized()
	if fwd_xz.length_squared() < 0.01:
		fwd_xz = Vector2(0.0, -1.0)

	for tier: Dictionary in _tiers:
		var tile_size: float = float(tier["tile_size"])
		var span: int = int(tier["span"])
		@warning_ignore("integer_division")
		var half_span: int = span / 2
		var min_dist: float = float(tier["min_dist"])
		var max_dist: float = float(tier["max_dist"])
		var fade_in: float = float(tier["fade_in"])
		var fade_out: float = float(tier["fade_out"])
		var blades_per_tile: int = int(tier["grid_dim"]) * int(tier["grid_dim"])

		var cx: int = int(floorf(cam_pos.x / tile_size))
		var cz: int = int(floorf(cam_pos.z / tile_size))
		var center_tile := Vector2i(cx, cz)
		var needs_snap: bool = center_tile != (tier["last_center_tile"] as Vector2i)
		if needs_snap:
			tier["last_center_tile"] = center_tile

		var tiles: Array = tier["tiles"]
		var idx: int = 0
		var half_diag: float = tile_size * 0.72
		for dz: int in range(-half_span, half_span + 1):
			for dx: int in range(-half_span, half_span + 1):
				var mmi: MultiMeshInstance3D = tiles[idx] as MultiMeshInstance3D
				idx += 1
				var tx: float = float(cx + dx) * tile_size
				var tz: float = float(cz + dz) * tile_size
				var tile_center := Vector2(tx + tile_size * 0.5, tz + tile_size * 0.5)

				# Skip tiles completely inside the inner LOD ring or beyond outer ring
				var dist_to_center: float = tile_center.distance_to(cam_xz)
				var far_corner_dist: float = dist_to_center + half_diag
				var near_corner_dist: float = maxf(dist_to_center - half_diag, 0.0)
				var in_ring: bool = (far_corner_dist >= maxf(min_dist - fade_in * 0.5 - 2.5, 0.0)) and (near_corner_dist <= max_dist + fade_out * 0.5 + 2.5)

				# Also skip tiles completely outside terrain map bounds
				var in_terrain: bool = true
				if terrain_map != null:
					var t_min: Vector2 = terrain_map.domain_origin_xz
					var t_max: Vector2 = t_min + terrain_map.domain_size_xz
					if tx + tile_size < t_min.x or tx > t_max.x or tz + tile_size < t_min.y or tz > t_max.y:
						in_terrain = false

				var tile_active: bool = in_ring and in_terrain
				mmi.visible = tile_active

				if tile_active:
					active_tiles += 1
					pool_blades += blades_per_tile
					# Rough forward cone estimate for HUD telemetry
					var to_tile: Vector2 = tile_center - cam_xz
					if to_tile.length() < tile_size * 1.1 or to_tile.normalized().dot(fwd_xz) > 0.22:
						vis_blades += blades_per_tile

				if needs_snap:
					mmi.global_position = Vector3(tx, 0.0, tz)
					if terrain_map != null and in_terrain:
						var y_bounds: Vector2 = terrain_map.get_tile_y_bounds(tx, tz, tile_size)
						var h_margin: float = maxf(style_profile.blade_height * 2.2, 2.5) if style_profile != null else 2.5
						mmi.custom_aabb = AABB(
							Vector3(-0.6, y_bounds.x - 0.5, -0.6),
							Vector3(tile_size + 1.2, (y_bounds.y - y_bounds.x) + h_margin + 1.0, tile_size + 1.2)
						)

	_total_active_tiles = active_tiles
	_estimated_total_blades = pool_blades
	_estimated_visible_blades = vis_blades


func _push_per_frame_uniforms(cam_pos: Vector3) -> void:
	if wind_field == null or not is_instance_valid(wind_field):
		wind_field = find_wind_provider(get_tree())
	var has_wind: bool = wind_field != null and bool(wind_field.get("is_gpu_ready")) and wind_field.get("wind_texture") != null
	var stime: float = float(wind_field.call("get_wind_time")) if wind_field != null else float(Time.get_ticks_msec()) * 0.001

	var has_inter: bool = false
	var inter_tex: Texture2D = null
	var inter_origin := Vector2(-32.0, -32.0)
	var inter_extent: float = 64.0
	if interaction_field != null and is_instance_valid(interaction_field):
		if interaction_field.get("is_gpu_ready") == true:
			inter_tex = interaction_field.get("interaction_texture") as Texture2D
			if inter_tex != null:
				has_inter = true
				inter_origin = interaction_field.get("field_origin_xz") as Vector2
				inter_extent = float(interaction_field.get("field_extent"))

	for tier: Dictionary in _tiers:
		var mat: ShaderMaterial = tier["material"]
		if mat == null:
			continue
		mat.set_shader_parameter("camera_world_pos", cam_pos)
		mat.set_shader_parameter("sim_time", stime)
		if has_wind:
			mat.set_shader_parameter("wind_field_tex", wind_field.get("wind_texture"))
			mat.set_shader_parameter("wind_origin_xz", wind_field.get("field_origin_xz"))
			mat.set_shader_parameter("wind_extent", wind_field.get("field_extent"))
			mat.set_shader_parameter("wind_enabled", 1.0)
		else:
			mat.set_shader_parameter("wind_enabled", 0.0)

		if has_inter:
			mat.set_shader_parameter("interaction_field_tex", inter_tex)
			mat.set_shader_parameter("interaction_origin_xz", inter_origin)
			mat.set_shader_parameter("interaction_extent", inter_extent)
			mat.set_shader_parameter("interaction_enabled", 1.0)
		else:
			mat.set_shader_parameter("interaction_enabled", 0.0)


## Builds a blade strip with segments * 2 + 1 vertices.
## Vertex encoding: x = side (-1, +1, or 0 at tip), y = normalized t in [0, 1].
static func _create_blade_mesh(segments: int) -> ArrayMesh:
	var segs: int = maxi(segments, 1)
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()

	for s: int in range(segs):
		var t: float = float(s) / float(segs)
		verts.append(Vector3(-1.0, t, 0.0))
		normals.append(Vector3(0.0, 0.0, 1.0))
		uvs.append(Vector2(0.0, t))

		verts.append(Vector3(1.0, t, 0.0))
		normals.append(Vector3(0.0, 0.0, 1.0))
		uvs.append(Vector2(1.0, t))

	# Pointed tip vertex
	var tip_idx: int = verts.size()
	verts.append(Vector3(0.0, 1.0, 0.0))
	normals.append(Vector3(0.0, 0.0, 1.0))
	uvs.append(Vector2(0.5, 1.0))

	for s: int in range(segs - 1):
		var i0: int = s * 2
		var i1: int = i0 + 1
		var i2: int = i0 + 2
		var i3: int = i0 + 3
		indices.append(i0)
		indices.append(i1)
		indices.append(i2)
		indices.append(i1)
		indices.append(i3)
		indices.append(i2)

	# Top cap triangle connecting final pair to tip vertex
	var last_l: int = (segs - 1) * 2
	var last_r: int = last_l + 1
	indices.append(last_l)
	indices.append(last_r)
	indices.append(tip_idx)

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## Soft link to the shared wind module: the first node in the "wind_provider" group, or null.
## Vegetation never references the provider's class, so this folder still runs on its own.
static func find_wind_provider(tree: SceneTree) -> Node:
	return tree.get_first_node_in_group("wind_provider") if tree != null else null
