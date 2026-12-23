extends Node3D
## Forest demo.
## Features:
## - Side-by-side Real 3D Tree vs. 2-Triangle Octahedral Impostor inspection pairs
## - 12,000-tree forested valley (Coastal Pine + Woodland Oak) with seamless 3D<->Impostor LOD
## - Integrated GrassField meadow synced with GlobalWindField & radial shockwaves
## - 7 real-time Debug Views + Live 12x12 Octahedral Atlas Preview with active angle crosshair
## - Dynamic Sun Rotation (T) to prove full PBR relighting on impostors

const PINE_GLB: String = "res://experiments/vegetation_grass/demo/assets/trees/coastal_pine.glb"
const OAK_GLB: String = "res://experiments/vegetation_grass/demo/assets/trees/woodland_oak.glb"
const IMPOSTOR_CACHE_DIR: String = "res://experiments/vegetation_grass/demo/assets/trees/baked_impostors"
const TERRAIN_SHADER_PATH: String = "res://experiments/vegetation_grass/system/shaders/meadow_terrain.gdshader"

const FOREST_HALF_EXTENT: float = 320.0
const FOREST_TREE_COUNT: int = 12000

@onready var camera: Camera3D = $Camera3D
@onready var sun_light: DirectionalLight3D = $SunLight
@onready var world_env: WorldEnvironment = $WorldEnvironment

var wind_field: GlobalWindField = null
var grass_field: GrassField = null
var forest_field: TreeForestField = null
var terrain_map: VegetationTerrainMap = null

var _pine_scene: PackedScene = null
var _oak_scene: PackedScene = null
var _pine_data: OctahedralImpostorData = null
var _oak_data: OctahedralImpostorData = null

# Standalone side-by-side inspection nodes & materials
var _inspect_impostor_mats: Array[ShaderMaterial] = []
var _inspect_hero_mats: Array[ShaderMaterial] = []
var _inspect_impostor_center: Vector3 = Vector3(6.2, 4.2, 0.0)

var _debug_mode: int = 0
var _debug_names: Array[String] = [
	"Finished picture", "One picture only", "Blend weights", "Picture number", "Normals", "Depth", "Mesh or impostor",
]

var _orbit_active: bool = false
var _orbit_angle: float = 0.0
var _sun_orbit_active: bool = false
var _sun_angle: float = 0.65
var _atlas_preview_visible: bool = true
var _atlas_channel_idx: int = 0 # 0=Albedo, 1=Normal+Depth, 2=ORM+SSS
var _atlas_species_idx: int = 0 # 0=Coastal Pine, 1=Woodland Oak

# Camera state
var _yaw: float = 0.0
var _pitch: float = -0.15
var _mouse_captured: bool = false
var _move_speed: float = 18.0

# HUD references
var _panel: DemoPanel = null
var _slab: DemoSlab = null
var _show_choice: DemoChoice = null
var _switches: Array[DemoButton] = [] # orbit, moving sun, atlas
var _atlas_slab: DemoSlab = null
var _atlas_rect: TextureRect = null
var _atlas_crosshair: Control = null

var _bookmarks: Array[Dictionary] = [
	{"name": "Side by side", "pos": Vector3(0.0, 5.4, 21.0), "target": Vector3(0.0, 5.6, 1.5)},
	{"name": "Foot of the tree", "pos": Vector3(5.8, 1.8, 8.6), "target": Vector3(5.8, 2.8, 1.5)},
	{"name": "From above", "pos": Vector3(0.0, 26.0, 7.0), "target": Vector3(0.0, 4.5, -2.5)},
	{"name": "Valley", "pos": Vector3(-22.0, 32.0, 62.0), "target": Vector3(14.0, 10.0, -95.0)},
	{"name": "From below", "pos": Vector3(1.0, 2.0, 12.5), "target": Vector3(0.0, 3.6, 1.5)},
	{"name": "High above", "pos": Vector3(0.0, 115.0, 165.0), "target": Vector3(0.0, 8.0, -60.0)},
]


func _ready() -> void:
	_setup_lighting()
	_build_hud()
	_panel.note("Preparing the trees. The first time takes a while")

	wind_field = GlobalWindField.get_or_create(get_tree())
	wind_field.wind_direction = Vector2(0.86, 0.51)
	wind_field.base_speed = 2.8
	wind_field.gust_strength = 5.2
	wind_field.gust_wavelength = 28.0
	wind_field.gust_speed = 7.5
	wind_field.turbulence = 0.85

	_build_valley_terrain()
	_setup_grass_clearing()

	_pine_scene = load(PINE_GLB) as PackedScene
	_oak_scene = load(OAK_GLB) as PackedScene

	forest_field = TreeForestField.new()
	forest_field.name = "TreeForestField"
	forest_field.lod_fade_start = 28.0
	forest_field.lod_fade_end = 40.0
	forest_field.impostor_shadow_max_dist = 115.0
	add_child(forest_field)

	# 12x12 (144 angles, -10.3 deg .. +90 deg) @ 192px MSAA 4x -> razor-sharp & cached to disk!
	_pine_data = await OctahedralImpostorBaker.load_or_bake(
		self, _pine_scene, "coastal_pine_ext", IMPOSTOR_CACHE_DIR, 12, 192, false
	)
	_oak_data = await OctahedralImpostorBaker.load_or_bake(
		self, _oak_scene, "woodland_oak_ext", IMPOSTOR_CACHE_DIR, 12, 192, false
	)

	_build_turntable_inspection_pairs()
	_populate_forest_valley()
	_refresh_atlas_preview()
	_panel.note("")
	jump_to_bookmark(0)


func _setup_lighting() -> void:
	if sun_light != null:
		sun_light.light_energy = 2.0
		sun_light.shadow_enabled = true
		sun_light.shadow_bias = 0.02
		sun_light.shadow_normal_bias = 0.30
		sun_light.shadow_contact_shadows_allow = true
		sun_light.shadow_contact_shadows_blur = 0.35
		sun_light.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
		sun_light.directional_shadow_split_1 = 0.08
		sun_light.directional_shadow_split_2 = 0.22
		sun_light.directional_shadow_split_3 = 0.52
		sun_light.directional_shadow_blend_splits = true
		sun_light.directional_shadow_fade_start = 0.82
		sun_light.directional_shadow_max_distance = 115.0
	if world_env != null and world_env.environment != null:
		world_env.environment.ambient_light_sky_contribution = 0.45
		world_env.environment.ambient_light_energy = 0.48


static func _valley_height(x: float, z: float) -> float:
	# Flat elevated inspection clearing near origin (r < 24m) surrounded by sweeping forested hills
	var r: float = Vector2(x, z).length()
	var clearing_blend: float = clampf((r - 18.0) / 22.0, 0.0, 1.0)
	clearing_blend = clearing_blend * clearing_blend * (3.0 - 2.0 * clearing_blend)

	var h1: float = 11.5 * sin(x * 0.017 + 0.4) * cos(z * 0.015 - 0.3)
	var h2: float = 6.2 * sin(x * 0.033 - z * 0.027 + 1.2)
	var h3: float = 2.4 * cos(x * 0.068 + z * 0.059)
	var rim_rise: float = clampf((r - 75.0) / 150.0, 0.0, 1.0)
	rim_rise = rim_rise * rim_rise * 24.0
	return (h1 + h2 + h3 + rim_rise) * clearing_blend


func _build_valley_terrain() -> void:
	var subdiv: int = 128
	var size: float = FOREST_HALF_EXTENT * 2.0
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var verts: Array[Array] = []
	for iz: int in range(subdiv + 1):
		var row: Array[Vector3] = []
		var wz: float = -FOREST_HALF_EXTENT + (float(iz) / float(subdiv)) * size
		for ix: int in range(subdiv + 1):
			var wx: float = -FOREST_HALF_EXTENT + (float(ix) / float(subdiv)) * size
			var wy: float = _valley_height(wx, wz)
			row.append(Vector3(wx, wy, wz))
		verts.append(row)

	for iz: int in range(subdiv):
		for ix: int in range(subdiv):
			var p00: Vector3 = verts[iz][ix]
			var p10: Vector3 = verts[iz][ix + 1]
			var p01: Vector3 = verts[iz + 1][ix]
			var p11: Vector3 = verts[iz + 1][ix + 1]

			var tri_pts: Array[Vector3] = [p00, p10, p11, p00, p11, p01]
			for p: Vector3 in tri_pts:
				var r: float = Vector2(p.x, p.z).length()
				# Clear packed-earth inspection pad right around the side-by-side pairs
				var pad: float = 1.0 - clampf((r - 13.0) / 5.0, 0.0, 1.0)
				var dens: float = clampf(1.0 - pad * 0.92, 0.0, 1.0)
				var tall: float = clampf(0.45 + 0.45 * sin(p.x * 0.04) * cos(p.z * 0.04), 0.25, 0.95)
				var dry: float = clampf(0.22 + 0.35 * clampf(p.y / 22.0, 0.0, 1.0), 0.0, 1.0)
				st.set_color(Color(dens, tall, dry, pad))
				st.set_uv(Vector2((p.x + FOREST_HALF_EXTENT) / size, (p.z + FOREST_HALF_EXTENT) / size))
				st.add_vertex(p)

	st.generate_normals()
	var terrain_mesh: ArrayMesh = st.commit()
	var mi := MeshInstance3D.new()
	mi.name = "ForestValleyTerrain"
	mi.mesh = terrain_mesh
	add_child(mi)

	terrain_map = VegetationTerrainMap.new()
	terrain_map.bake_from_meshes([mi], Vector2(-FOREST_HALF_EXTENT, -FOREST_HALF_EXTENT), Vector2(size, size), 512, 0.60)

	var t_shader: Shader = load(TERRAIN_SHADER_PATH) as Shader
	if t_shader != null:
		var t_mat := ShaderMaterial.new()
		t_mat.shader = t_shader
		t_mat.set_shader_parameter("terrain_biome_tex", terrain_map.biome_texture)
		t_mat.set_shader_parameter("terrain_origin_xz", terrain_map.domain_origin_xz)
		t_mat.set_shader_parameter("terrain_size_xz", terrain_map.domain_size_xz)
		GrassStyleProfile.create_lush_meadow().apply_to_ground(t_mat)
		mi.material_override = t_mat


func _setup_grass_clearing() -> void:
	grass_field = GrassField.new()
	grass_field.name = "ValleyGrassField"
	grass_field.quality_tier = GrassField.QualityTier.MEDIUM
	grass_field.cast_shadows_near_tier = false
	grass_field.cast_shadows_mid_tier = false
	grass_field.style_profile = GrassStyleProfile.create_lush_meadow()
	add_child(grass_field)
	grass_field.set_terrain_map(terrain_map)


func _build_turntable_inspection_pairs() -> void:
	var inspect_root := Node3D.new()
	inspect_root.name = "SideBySideInspection"
	add_child(inspect_root)

	# Pair 1: Coastal Pine — Left = Real 3D (3.4k tris), Right = 2-Tri Impostor
	_spawn_inspection_pair(inspect_root, "Coastal pine", _pine_scene, _pine_data, Vector3(-5.8, 0.0, 1.5), Vector3(5.8, 0.0, 1.5))
	if _pine_data != null:
		_inspect_impostor_center = Vector3(5.8, _pine_data.bounding_center.y, 1.5)

	# Pair 2: Woodland Oak — offset in background-left/right
	_spawn_inspection_pair(inspect_root, "Woodland oak", _oak_scene, _oak_data, Vector3(-13.5, 0.0, -9.5), Vector3(13.5, 0.0, -9.5))


func _spawn_inspection_pair(
		parent: Node3D,
		label_prefix: String,
		scene: PackedScene,
		data: OctahedralImpostorData,
		hero_pos: Vector3,
		imp_pos: Vector3
) -> void:
	if scene == null or data == null:
		return

	# Real 3D Hero Tree (standalone: always visible, zero distance fade)
	var hero_pack: Dictionary = forest_field.build_hero_mesh_and_materials(scene, data, true)
	var hero_mi := MeshInstance3D.new()
	hero_mi.name = "%s_Hero3D" % label_prefix
	hero_mi.mesh = hero_pack["mesh"]
	hero_mi.position = Vector3(hero_pos.x, _valley_height(hero_pos.x, hero_pos.z), hero_pos.z)
	hero_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED
	parent.add_child(hero_mi)
	for hm in hero_pack["materials"]:
		_inspect_hero_mats.append(hm as ShaderMaterial)

	# 2-Triangle Octahedral Impostor (standalone: always visible, zero distance fade)
	var imp_mat: ShaderMaterial = forest_field.create_impostor_material(data, true)
	var imp_mi := MeshInstance3D.new()
	imp_mi.name = "%s_OctahedralImpostor" % label_prefix
	imp_mi.mesh = TreeForestField.create_impostor_quad_mesh()
	imp_mi.material_override = imp_mat
	imp_mi.position = Vector3(imp_pos.x, _valley_height(imp_pos.x, imp_pos.z), imp_pos.z)
	imp_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var r: float = data.bounding_radius * 2.2
	imp_mi.custom_aabb = AABB(data.bounding_center - Vector3(r, r, r), Vector3(r * 2.0, r * 2.0, r * 2.0))
	parent.add_child(imp_mi)
	var shadow_mi: MeshInstance3D = imp_mi.duplicate() as MeshInstance3D
	shadow_mi.material_override = forest_field.create_shadow_material(data, true)
	shadow_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	parent.add_child(shadow_mi)
	_inspect_impostor_mats.append(imp_mat)

	# Crisp floating 3D labels above the ground in front of each tree
	_spawn_3d_label(parent, "%s: mesh" % label_prefix, hero_mi.position + Vector3(0.0, 0.6, 3.8))
	_spawn_3d_label(parent, "%s: impostor, 2 triangles" % label_prefix, imp_mi.position + Vector3(0.0, 0.6, 3.8))


func _spawn_3d_label(parent: Node3D, text_str: String, pos: Vector3) -> void:
	var lbl := Label3D.new()
	lbl.text = text_str
	lbl.position = pos
	lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lbl.pixel_size = 0.008
	lbl.font_size = 42
	lbl.font = MenuStyle.font(650)
	lbl.modulate = MenuStyle.INK
	lbl.outline_size = 12
	lbl.outline_modulate = Color(0.035, 0.04, 0.055, 0.7)
	parent.add_child(lbl)


func _populate_forest_valley() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261220

	var pine_xfs: Array[Transform3D] = []
	var oak_xfs: Array[Transform3D] = []
	var max_coord: float = FOREST_HALF_EXTENT - 10.0

	var attempts: int = 0
	while (pine_xfs.size() + oak_xfs.size()) < FOREST_TREE_COUNT and attempts < FOREST_TREE_COUNT * 4:
		attempts += 1
		var wx: float = rng.randf_range(-max_coord, max_coord)
		var wz: float = rng.randf_range(-max_coord, max_coord)
		# Keep the central inspection clearing & foreground camera corridor completely clear
		if Vector2(wx, wz).length() < 24.0:
			continue
		if absf(wx) < 12.0 and wz > 0.0 and wz < 32.0:
			continue
		var wy: float = _valley_height(wx, wz)
		var yaw: float = rng.randf_range(0.0, TAU)
		var sc: float = rng.randf_range(0.78, 1.32)
		var xf := Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3(sc, sc, sc)), Vector3(wx, wy - 0.18, wz))

		# Natural elevation & patch biome mix (oaks in lush lower valley, coastal pines on upper ridges)
		var ridge_bias: float = clampf((wy - 4.0) / 14.0, 0.0, 1.0)
		var patch: float = 0.5 + 0.5 * sin(wx * 0.025 + 1.1) * cos(wz * 0.025 - 0.7)
		var pine_prob: float = clampf(0.28 + ridge_bias * 0.52 + (patch - 0.5) * 0.35, 0.15, 0.88)
		if rng.randf() < pine_prob:
			pine_xfs.append(xf)
		else:
			oak_xfs.append(xf)

	forest_field.add_species_forest("CoastalPine", _pine_scene, _pine_data, pine_xfs, 44.0, 96.0)
	forest_field.add_species_forest("WoodlandOak", _oak_scene, _oak_data, oak_xfs, 44.0, 96.0)


func set_debug_mode(mode_idx: int) -> void:
	_debug_mode = clampi(mode_idx, 0, _debug_names.size() - 1)
	if forest_field != null:
		forest_field.debug_mode = _debug_mode
	for m: ShaderMaterial in _inspect_impostor_mats:
		m.set_shader_parameter("debug_mode", _debug_mode)
	for m: ShaderMaterial in _inspect_hero_mats:
		m.set_shader_parameter("debug_mode", _debug_mode)


func cycle_debug_mode() -> void:
	set_debug_mode((_debug_mode + 1) % _debug_names.size())


func show_atlas_channel(channel: int) -> void:
	_atlas_channel_idx = channel
	_refresh_atlas_preview()


func show_atlas_species(species: int) -> void:
	_atlas_species_idx = species
	_refresh_atlas_preview()


func toggle_atlas_preview() -> void:
	_atlas_preview_visible = not _atlas_preview_visible
	_atlas_slab.wanted = _atlas_preview_visible


func toggle_orbit() -> void:
	_orbit_active = not _orbit_active


func toggle_sun() -> void:
	_sun_orbit_active = not _sun_orbit_active


func _refresh_atlas_preview() -> void:
	var data: OctahedralImpostorData = _pine_data if _atlas_species_idx == 0 else _oak_data
	if data != null:
		_atlas_rect.texture = [data.albedo_alpha_texture, data.normal_depth_texture, data.orm_sss_texture][_atlas_channel_idx]


func trigger_center_shockwave() -> void:
	if wind_field == null or camera == null:
		return
	var p: Vector3 = camera.global_position - camera.global_transform.basis.z * 16.0
	p.y = _valley_height(p.x, p.z)
	wind_field.trigger_shockwave(p, 26.0, 38.0, 22.0, 4.5)


func jump_to_bookmark(idx: int) -> void:
	if idx < 0 or idx >= _bookmarks.size() or camera == null:
		return
	_orbit_active = false
	var bm: Dictionary = _bookmarks[idx]
	var pos: Vector3 = bm["pos"]
	var target: Vector3 = bm["target"]
	camera.global_position = pos
	camera.look_at(target, Vector3.UP)
	var e: Vector3 = camera.rotation
	_pitch = e.x
	_yaw = e.y


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			_mouse_captured = mb.pressed
			_orbit_active = false
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if _mouse_captured else Input.MOUSE_MODE_VISIBLE
		elif mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed and not _mouse_captured:
			trigger_center_shockwave()
	elif event is InputEventMouseMotion and _mouse_captured:
		var mm: InputEventMouseMotion = event as InputEventMouseMotion
		_yaw -= mm.relative.x * 0.0028
		_pitch = clampf(_pitch - mm.relative.y * 0.0028, -1.48, 1.48)
		camera.rotation = Vector3(_pitch, _yaw, 0.0)
	elif event is InputEventKey and event.pressed and not event.echo:
		var ke: InputEventKey = event as InputEventKey
		match ke.keycode:
			KEY_1: jump_to_bookmark(0)
			KEY_2: jump_to_bookmark(1)
			KEY_3: jump_to_bookmark(2)
			KEY_4: jump_to_bookmark(3)
			KEY_5: jump_to_bookmark(4)
			KEY_6: jump_to_bookmark(5)
			KEY_G: cycle_debug_mode()
			KEY_F1: set_debug_mode(0)
			KEY_F2: set_debug_mode(1)
			KEY_F3: set_debug_mode(2)
			KEY_F4: set_debug_mode(3)
			KEY_F5: set_debug_mode(4)
			KEY_F6: set_debug_mode(5)
			KEY_F7: set_debug_mode(6)
			KEY_P: toggle_atlas_preview()
			KEY_R: toggle_orbit()
			KEY_T: toggle_sun()
			KEY_X: trigger_center_shockwave()


func _process(delta: float) -> void:
	_update_camera(delta)
	_update_sun(delta)
	_sync_standalone_materials()
	_update_atlas_crosshair()


func _update_camera(delta: float) -> void:
	if camera == null:
		return
	if _orbit_active:
		_orbit_angle += delta * 0.55
		var elev: float = 5.5 + 7.5 * (0.5 + 0.5 * sin(_orbit_angle * 0.5))
		var rad: float = 17.5
		camera.global_position = Vector3(sin(_orbit_angle) * rad, elev, cos(_orbit_angle) * rad)
		camera.look_at(Vector3(0.0, 4.0, 0.0), Vector3.UP)
		var e: Vector3 = camera.rotation
		_pitch = e.x
		_yaw = e.y
		return

	var input_vec := Vector3.ZERO
	if Input.is_key_pressed(KEY_W): input_vec.z -= 1.0
	if Input.is_key_pressed(KEY_S): input_vec.z += 1.0
	if Input.is_key_pressed(KEY_A): input_vec.x -= 1.0
	if Input.is_key_pressed(KEY_D): input_vec.x += 1.0
	if Input.is_key_pressed(KEY_E): input_vec.y += 1.0
	if Input.is_key_pressed(KEY_Q): input_vec.y -= 1.0
	if input_vec.length_squared() > 0.001:
		var spd: float = _move_speed * (2.6 if Input.is_key_pressed(KEY_SHIFT) else 1.0)
		var cam_b: Basis = camera.global_transform.basis
		var move: Vector3 = (cam_b.x * input_vec.x + cam_b.z * input_vec.z + Vector3.UP * input_vec.y).normalized()
		camera.global_position += move * spd * delta
		var min_y: float = _valley_height(camera.global_position.x, camera.global_position.z) + 0.8
		if camera.global_position.y < min_y:
			camera.global_position.y = min_y


func _update_sun(delta: float) -> void:
	if not _sun_orbit_active or sun_light == null:
		return
	_sun_angle += delta * 0.45
	var sun_dir := Vector3(cos(_sun_angle), 0.58, sin(_sun_angle)).normalized()
	sun_light.look_at_from_position(sun_dir * 30.0, Vector3.ZERO, Vector3.UP)


func _sync_standalone_materials() -> void:
	var has_wind: bool = wind_field != null and wind_field.is_gpu_ready and wind_field.wind_texture != null
	var stime: float = wind_field.sim_time if wind_field != null else float(Time.get_ticks_msec()) * 0.001
	var cam_pos: Vector3 = camera.global_position if camera != null else Vector3.ZERO
	for mat: ShaderMaterial in _inspect_impostor_mats:
		mat.set_shader_parameter("player_camera_pos", cam_pos)
		mat.set_shader_parameter("sim_time", stime)
		mat.set_shader_parameter("parallax_strength", forest_field.parallax_strength if forest_field != null else 0.35)
		if has_wind:
			mat.set_shader_parameter("wind_field_tex", wind_field.wind_texture)
			mat.set_shader_parameter("wind_origin_xz", wind_field.field_origin_xz)
			mat.set_shader_parameter("wind_extent", wind_field.field_extent)
			mat.set_shader_parameter("wind_enabled", 1.0)
	for mat: ShaderMaterial in _inspect_hero_mats:
		mat.set_shader_parameter("player_camera_pos", cam_pos)
		mat.set_shader_parameter("sim_time", stime)
		if has_wind:
			mat.set_shader_parameter("wind_field_tex", wind_field.wind_texture)
			mat.set_shader_parameter("wind_origin_xz", wind_field.field_origin_xz)
			mat.set_shader_parameter("wind_extent", wind_field.field_extent)
			mat.set_shader_parameter("wind_enabled", 1.0)


func _update_atlas_crosshair() -> void:
	if _atlas_crosshair == null or _atlas_rect == null or camera == null or not _atlas_preview_visible:
		return
	var d: Vector3 = (camera.global_position - _inspect_impostor_center).normalized()
	var oct_uv: Vector2 = OctahedralImpostorBaker.hemi_octa_encode(d)
	var sz: Vector2 = _atlas_rect.size
	_atlas_crosshair.position = Vector2(oct_uv.x * sz.x, oct_uv.y * sz.y)


func _update_hud() -> void:
	if forest_field != null:
		var st: Dictionary = forest_field.get_stats()
		_slab.stat("Trees", str(st["total_trees"]))
		_slab.stat("Chunks with meshes", "%d of %d" % [st["active_hero_chunks"], st["total_hero_chunks"]])
		_slab.stat("Tiles casting shadows", "%d of %d" % [st["shadow_imp_tiles"], st["total_imp_tiles"]])
	_show_choice.select(_debug_mode)
	_switches[0].active = _orbit_active
	_switches[1].active = _sun_orbit_active
	_switches[2].active = _atlas_preview_visible


func _build_hud() -> void:
	_panel = DemoPanel.new()
	add_child(_panel)
	_slab = _panel.add_slab("Forest")
	_slab.stats(["Trees", "Chunks with meshes", "Tiles casting shadows"])
	_show_choice = _slab.choice("F1 – F7", "Show", _debug_names, 0, set_debug_mode)
	_slab.slider("Parallax", DemoSlider.new(0.0, 1.4, 0.05, 0.35), func(v: float) -> void:
		if forest_field != null:
			forest_field.parallax_strength = v
	)
	_slab.section("Scene")
	_switches = _slab.buttons(2, [
		["R", "Circle the trees", toggle_orbit], ["T", "Moving sun", toggle_sun], ["P", "Picture atlas", toggle_atlas_preview],
		["X", "Shockwave", trigger_center_shockwave],
	])
	_slab.section("Views")
	var names: PackedStringArray = PackedStringArray()
	for view: Dictionary in _bookmarks:
		names.append(view["name"])
	_slab.numbered(2, names, jump_to_bookmark)
	_slab.keys([["Right drag", "Look"], ["W A S D", "Fly"], ["Shift", "Faster"], ["G", "Next picture"]])
	_build_atlas_slab()
	_panel.refresh.connect(_update_hud)


## Every view that was baked of one tree, with a ring around the direction the camera sees it from now.
func _build_atlas_slab() -> void:
	_atlas_slab = _panel.add_slab("", Control.PRESET_BOTTOM_RIGHT, 180.0)
	_atlas_slab.wanted = _atlas_preview_visible
	_atlas_rect = TextureRect.new()
	_atlas_rect.custom_minimum_size = Vector2(180.0, 180.0)
	_atlas_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_atlas_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_atlas_slab.column.add_child(_atlas_rect)
	_atlas_crosshair = Control.new()
	_atlas_crosshair.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_atlas_crosshair.draw.connect(func() -> void:
		_atlas_crosshair.draw_circle(Vector2.ZERO, 9.0, Color(0.0, 0.0, 0.0, 0.5), false, 4.0, true)
		_atlas_crosshair.draw_circle(Vector2.ZERO, 9.0, MenuStyle.INK, false, 2.0, true))
	_atlas_rect.add_child(_atlas_crosshair)
	_atlas_slab.choice("", "Tree", ["Coastal pine", "Woodland oak"], _atlas_species_idx, show_atlas_species)
	_atlas_slab.choice("", "Channels", ["Colour", "Normals", "Occlusion"], _atlas_channel_idx, show_atlas_channel)
