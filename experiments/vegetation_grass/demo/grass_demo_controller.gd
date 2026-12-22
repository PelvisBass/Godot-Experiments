extends Node3D
## Grass demo.
## Free-fly camera (WASD + Q/E + Right-Mouse look), bookmarks (1-6), style presets (F1-F4),
## quality tiers (G), live patrolling interactors, rolling boulders, whirlwind vortex & click shockwaves.

const MEADOW_GLB_PATH: String = "res://experiments/vegetation_grass/demo/assets/rolling_meadow.glb"
const TERRAIN_SHADER_PATH: String = "res://experiments/vegetation_grass/system/shaders/meadow_terrain.gdshader"

@onready var camera: Camera3D = $Camera3D
@onready var sun_light: DirectionalLight3D = $SunLight
@onready var world_env: WorldEnvironment = $WorldEnvironment

var wind_field: GlobalWindField = null
var interaction_field: VegetationInteractionField = null
var grass_field: GrassField = null
var terrain_map: VegetationTerrainMap = null
var terrain_mat: ShaderMaterial = null
var meadow_root: Node3D = null

var _profiles: Array[GrassStyleProfile] = []
var _active_profile_idx: int = 0

# Stage 2 Interactive Actors
var _walker_node: Node3D = null
var _boulder_a: Node3D = null
var _boulder_b: Node3D = null
var _vortex_zone: WindForceZone = null
var _vortex_ring_mesh: MeshInstance3D = null
var _shock_rings: Array[Dictionary] = []
var _actor_time: float = 0.0
var _actors_paused: bool = false

# Camera free-fly state
var _yaw: float = 0.0
var _pitch: float = -0.18
var _mouse_captured: bool = false
var _move_speed: float = 12.0

# HUD references
var _hud_layer: CanvasLayer = null
var _stats_label: Label = null
var _wind_slider: HSlider = null
var _wind_val_label: Label = null
var _style_slider: HSlider = null
var _style_val_label: Label = null
var _vortex_btn: Button = null
var _contact_btn: Button = null
var _shadow_dbg_btn: Button = null

var _bookmarks: Array[Dictionary] = [
	{"name": "1: Meadow Overview", "pos": Vector3(-3.0, 4.2, 24.0), "target": Vector3(1.5, 4.6, -18.0)},
	{"name": "2: Close-Up Blades", "pos": Vector3(-5.8, 1.35, 8.2), "target": Vector3(-3.2, 0.85, 3.6)},
	{"name": "3: Backlit Sun", "pos": Vector3(12.0, 3.8, -22.0), "target": Vector3(-8.0, 2.2, 12.0)},
	{"name": "4: LOD & Horizon", "pos": Vector3(-28.0, 18.0, 34.0), "target": Vector3(6.0, 4.0, -24.0)},
	{"name": "5: Path & Boulders", "pos": Vector3(-1.5, 3.2, 12.5), "target": Vector3(-7.5, 2.2, -5.5)},
	{"name": "6: Trample & Blast", "pos": Vector3(8.5, 7.2, 20.5), "target": Vector3(3.5, 1.2, 6.5)},
]


func _ready() -> void:
	_profiles = [
		GrassStyleProfile.create_lush_meadow(),
		GrassStyleProfile.create_windswept_reed(),
		GrassStyleProfile.create_painterly_cel(),
		GrassStyleProfile.create_autumn_steppe(),
	]

	_setup_lighting_and_shadows()
	_setup_wind_and_terrain()
	_setup_interaction_and_actors()
	_setup_grass_field()
	_build_hud()
	jump_to_bookmark(0)


func _setup_lighting_and_shadows() -> void:
	if sun_light != null:
		sun_light.light_energy = 2.0
		sun_light.shadow_enabled = true
		sun_light.shadow_bias = 0.015
		sun_light.shadow_normal_bias = 0.22
		sun_light.shadow_contact_shadows_allow = true
		sun_light.shadow_contact_shadows_blur = 0.35
		sun_light.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
		sun_light.directional_shadow_split_1 = 0.12
		sun_light.directional_shadow_split_2 = 0.30
		sun_light.directional_shadow_split_3 = 0.62
		sun_light.directional_shadow_blend_splits = true
		sun_light.directional_shadow_fade_start = 0.78
		sun_light.directional_shadow_max_distance = 85.0
	if world_env != null and world_env.environment != null:
		world_env.environment.ambient_light_sky_contribution = 0.42
		world_env.environment.ambient_light_energy = 0.42


func _setup_wind_and_terrain() -> void:
	wind_field = GlobalWindField.get_or_create(get_tree())
	wind_field.wind_direction = Vector2(0.86, 0.51)
	wind_field.base_speed = 3.4
	wind_field.gust_strength = 6.2
	wind_field.gust_wavelength = 24.0
	wind_field.gust_speed = 8.0
	wind_field.turbulence = 1.05

	var glb_scene: PackedScene = load(MEADOW_GLB_PATH) as PackedScene
	if glb_scene == null:
		push_error("GrassDemoController: failed to load " + MEADOW_GLB_PATH)
		return
	meadow_root = glb_scene.instantiate() as Node3D
	meadow_root.name = "RollingMeadow"
	add_child(meadow_root)

	var terrain_meshes: Array[MeshInstance3D] = []
	var rock_meshes: Array[MeshInstance3D] = []
	var fence_meshes: Array[MeshInstance3D] = []
	_collect_scene_meshes(meadow_root, terrain_meshes, rock_meshes, fence_meshes)

	terrain_map = VegetationTerrainMap.new()
	terrain_map.bake_from_meshes(terrain_meshes, Vector2(-70.0, -70.0), Vector2(140.0, 140.0), 512, 0.66)

	var t_shader: Shader = load(TERRAIN_SHADER_PATH) as Shader
	if t_shader != null:
		terrain_mat = ShaderMaterial.new()
		terrain_mat.shader = t_shader
		terrain_mat.set_shader_parameter("terrain_biome_tex", terrain_map.biome_texture)
		terrain_mat.set_shader_parameter("terrain_origin_xz", terrain_map.domain_origin_xz)
		terrain_mat.set_shader_parameter("terrain_size_xz", terrain_map.domain_size_xz)
		for mi: MeshInstance3D in terrain_meshes:
			mi.material_override = terrain_mat

	# Rich procedural mossy granite shader for MeadowRocks
	var rock_mat: ShaderMaterial = _create_mossy_rock_material()
	for mi: MeshInstance3D in rock_meshes:
		mi.material_override = rock_mat

	# Weathered cedar timber material for MeadowFence
	var wood_mat := StandardMaterial3D.new()
	wood_mat.albedo_color = Color(0.26, 0.19, 0.13, 1.0)
	wood_mat.roughness = 0.90
	wood_mat.metallic = 0.0
	for mi: MeshInstance3D in fence_meshes:
		mi.material_override = wood_mat


func _create_mossy_rock_material() -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

varying vec3 v_wpos;
varying vec3 v_wnorm;

float h21(vec2 p) {
	p = fract(p * vec2(127.1, 311.7));
	p += dot(p, p + 34.5);
	return fract(p.x * p.y);
}

float vn(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(h21(i), h21(i + vec2(1.0, 0.0)), u.x), mix(h21(i + vec2(0.0, 1.0)), h21(i + vec2(1.0, 1.0)), u.x), u.y);
}

void vertex() {
	v_wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_wnorm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	float n1 = vn(v_wpos.xz * 1.4 + v_wpos.y * 0.9);
	float n2 = vn(v_wpos.xy * 3.8 + v_wpos.z * 2.1);
	float grain = n1 * 0.65 + n2 * 0.35;
	vec3 dark_granite = vec3(0.07, 0.072, 0.066);
	vec3 light_granite = vec3(0.19, 0.185, 0.165);
	vec3 rock_col = mix(dark_granite, light_granite, grain);

	// Soft green lichen / moss growing on upward-facing boulder tops
	float moss_mask = smoothstep(0.56, 0.84, v_wnorm.y + (n1 - 0.5) * 0.35);
	vec3 moss_col = mix(vec3(0.035, 0.055, 0.015), vec3(0.075, 0.105, 0.03), n2);
	ALBEDO = mix(rock_col, moss_col, moss_mask * 0.72);
	ROUGHNESS = mix(0.86, 0.94, moss_mask);
	SPECULAR = 0.18;
}
"""
	var mat := ShaderMaterial.new()
	mat.shader = sh
	return mat


func _collect_scene_meshes(
		node: Node,
		terrain_out: Array[MeshInstance3D],
		rock_out: Array[MeshInstance3D],
		fence_out: Array[MeshInstance3D]
) -> void:
	if node is MeshInstance3D:
		var mi: MeshInstance3D = node as MeshInstance3D
		if mi.name.contains("Terrain"):
			terrain_out.append(mi)
		elif mi.name.contains("Rock"):
			rock_out.append(mi)
		elif mi.name.contains("Fence"):
			fence_out.append(mi)
	for c: Node in node.get_children():
		_collect_scene_meshes(c, terrain_out, rock_out, fence_out)


func _setup_interaction_and_actors() -> void:
	interaction_field = VegetationInteractionField.get_or_create(get_tree())
	interaction_field.terrain_map = terrain_map
	interaction_field.field_extent = 64.0
	interaction_field.spring_stiffness = 20.0
	interaction_field.spring_damping = 4.0
	interaction_field.trample_recovery_rate = 0.095

	# 1. Patrolling Meadow Runner (wooden/bronze automaton silhouette weaving through tall grass)
	_walker_node = Node3D.new()
	_walker_node.name = "MeadowRunner"
	add_child(_walker_node)

	var body_mesh := MeshInstance3D.new()
	var cap := CapsuleMesh.new()
	cap.radius = 0.34
	cap.height = 1.55
	body_mesh.mesh = cap
	body_mesh.position = Vector3(0.0, 0.85, 0.0)
	var walker_mat := StandardMaterial3D.new()
	walker_mat.albedo_color = Color(0.62, 0.22, 0.14, 1.0)
	walker_mat.roughness = 0.45
	body_mesh.material_override = walker_mat
	_walker_node.add_child(body_mesh)

	var walker_inter := VegetationInteractor.new()
	walker_inter.radius = 1.25
	walker_inter.push_strength = 1.95
	walker_inter.flatten_strength = 0.92
	_walker_node.add_child(walker_inter)

	# 2. Rolling Stone Boulders carving wide curved trails through the hillside grass
	var stone_mat: ShaderMaterial = _create_mossy_rock_material()
	_boulder_a = _create_rolling_boulder("RollingBoulderA", 0.62, stone_mat)
	_boulder_b = _create_rolling_boulder("RollingBoulderB", 0.50, stone_mat)

	# 3. Toggleable Localized Whirlwind Vortex (WindForceZone) in the foreground meadow
	_vortex_zone = WindForceZone.new()
	_vortex_zone.name = "MeadowWhirlwind"
	_vortex_zone.mode = WindForceZone.ZoneMode.VORTEX_SWIRL
	_vortex_zone.radius = 7.5
	_vortex_zone.strength = 18.0
	_vortex_zone.enabled = false
	var vx: float = 5.5
	var vz: float = 8.0
	var vy: float = terrain_map.sample_height(vx, vz) if terrain_map != null else 0.0
	_vortex_zone.position = Vector3(vx, vy + 0.5, vz)
	add_child(_vortex_zone)

	_vortex_ring_mesh = MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 1.6
	torus.outer_radius = 1.82
	_vortex_ring_mesh.mesh = torus
	var v_mat := StandardMaterial3D.new()
	v_mat.albedo_color = Color(0.85, 0.96, 1.0, 0.35)
	v_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	v_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_vortex_ring_mesh.material_override = v_mat
	_vortex_ring_mesh.visible = false
	_vortex_zone.add_child(_vortex_ring_mesh)


func _create_rolling_boulder(b_name: String, rad: float, mat: Material) -> Node3D:
	var root := Node3D.new()
	root.name = b_name
	add_child(root)

	var mi := MeshInstance3D.new()
	var sph := SphereMesh.new()
	sph.radius = rad
	sph.height = rad * 2.0
	sph.radial_segments = 16
	sph.rings = 10
	mi.mesh = sph
	mi.position = Vector3(0.0, rad * 0.92, 0.0)
	mi.material_override = mat
	root.add_child(mi)

	var inter := VegetationInteractor.new()
	inter.radius = rad * 2.1
	inter.push_strength = 2.0
	inter.flatten_strength = 0.94
	root.add_child(inter)
	return root


func _setup_grass_field() -> void:
	grass_field = GrassField.new()
	grass_field.name = "GrassField"
	grass_field.quality_tier = GrassField.QualityTier.HIGH
	grass_field.style_profile = _profiles[0]
	add_child(grass_field)
	grass_field.set_terrain_map(terrain_map)
	grass_field.set_interaction_field(interaction_field)
	_sync_terrain_colors_to_profile(_profiles[0])


func _sync_terrain_colors_to_profile(p: GrassStyleProfile) -> void:
	if terrain_mat == null or p == null:
		return
	p.apply_to_ground(terrain_mat)


func select_profile(idx: int) -> void:
	_active_profile_idx = clampi(idx, 0, _profiles.size() - 1)
	var p: GrassStyleProfile = _profiles[_active_profile_idx]
	if grass_field != null:
		grass_field.apply_style_profile(p)
	_sync_terrain_colors_to_profile(p)
	if _style_slider != null:
		_style_slider.set_value_no_signal(p.stylized_blend)
	if _style_val_label != null:
		_style_val_label.text = "%.2f" % p.stylized_blend


func set_quality_tier(idx: int) -> void:
	if grass_field != null:
		grass_field.set_quality_tier(idx)


func toggle_vortex() -> void:
	if _vortex_zone == null:
		return
	_vortex_zone.enabled = not _vortex_zone.enabled
	if _vortex_ring_mesh != null:
		_vortex_ring_mesh.visible = _vortex_zone.enabled
	if _vortex_btn != null:
		_vortex_btn.text = "Vortex: ON" if _vortex_zone.enabled else "Vortex: OFF"


func _set_wind_value(v: float) -> void:
	var val: float = maxf(v, 0.0)
	if wind_field != null:
		wind_field.gust_strength = val
		wind_field.base_speed = val * 0.52
		wind_field.turbulence = clampf(val / 3.0, 0.0, 1.05)
	if _wind_slider != null:
		_wind_slider.set_value_no_signal(val)
	if _wind_val_label != null:
		_wind_val_label.text = "%.1f" % val


func _toggle_shadow_debug() -> void:
	if grass_field != null:
		grass_field.debug_shadow_view = not grass_field.debug_shadow_view
		if _shadow_dbg_btn != null:
			_shadow_dbg_btn.text = "Shadow View: ON" if grass_field.debug_shadow_view else "Shadow View"


func _toggle_contact_shadows() -> void:
	if sun_light != null:
		sun_light.shadow_contact_shadows_allow = not sun_light.shadow_contact_shadows_allow
		if _contact_btn != null:
			_contact_btn.text = "Contact Shd: ON" if sun_light.shadow_contact_shadows_allow else "Contact Shd: OFF"


func trigger_explosion_at(world_pos: Vector3) -> void:
	if wind_field == null:
		return
	var max_r: float = 13.5
	var spd: float = 16.5
	wind_field.trigger_shockwave(world_pos, max_r, 34.0, spd, 3.0)
	_spawn_shockwave_visual(world_pos, max_r, spd)


func trigger_center_shockwave() -> void:
	if terrain_map == null or camera == null:
		return
	var target_pos: Vector3 = camera.global_position - camera.global_transform.basis.z * 11.5
	target_pos.y = terrain_map.sample_height(target_pos.x, target_pos.z)
	trigger_explosion_at(target_pos)


func _spawn_shockwave_visual(origin: Vector3, max_r: float, speed: float) -> void:
	var mi := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 0.88
	torus.outer_radius = 1.0
	mi.mesh = torus
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.88, 0.56, 0.72)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.82, 0.44, 1.0)
	mat.emission_energy_multiplier = 1.6
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mi.material_override = mat
	mi.position = Vector3(origin.x, origin.y + 0.35, origin.z)
	add_child(mi)
	_shock_rings.append({
		"node": mi,
		"mat": mat,
		"radius": 0.5,
		"max_radius": max_r,
		"speed": speed,
	})


func jump_to_bookmark(idx: int) -> void:
	if idx < 0 or idx >= _bookmarks.size() or camera == null:
		return
	var bm: Dictionary = _bookmarks[idx]
	var pos: Vector3 = bm["pos"]
	var target: Vector3 = bm["target"]
	if terrain_map != null:
		var ground_y: float = terrain_map.sample_height(pos.x, pos.z)
		var t_ground: float = terrain_map.sample_height(target.x, target.z)
		match idx:
			0:
				pos.y = ground_y + 3.2
				target.y = t_ground + 0.6
			1:
				pos.y = ground_y + 0.72
				target.y = t_ground + 0.35
			2:
				pos.y = ground_y + 2.4
				target.y = t_ground + 0.8
			4:
				pos.y = ground_y + 2.4
				target.y = t_ground + 0.8
			5:
				pos.y = ground_y + 5.8
				target.y = t_ground + 0.5
	camera.global_position = pos
	camera.look_at(target, Vector3.UP)
	var euler: Vector3 = camera.rotation
	_pitch = euler.x
	_yaw = euler.y


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			_mouse_captured = mb.pressed
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if _mouse_captured else Input.MOUSE_MODE_VISIBLE
		elif mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed and not _mouse_captured:
			_trigger_click_shockwave(mb.position)
	elif event is InputEventMouseMotion and _mouse_captured:
		var mm: InputEventMouseMotion = event as InputEventMouseMotion
		_yaw -= mm.relative.x * 0.0028
		_pitch = clampf(_pitch - mm.relative.y * 0.0028, -1.45, 1.45)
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
			KEY_X: trigger_center_shockwave()
			KEY_V: toggle_vortex()
			KEY_F1: select_profile(0)
			KEY_F2: select_profile(1)
			KEY_F3: select_profile(2)
			KEY_F4: select_profile(3)
			# Not F8 or F9: the editor keeps those for itself while the game runs.
			KEY_G:
				if grass_field != null:
					set_quality_tier((grass_field.quality_tier + 1) % GrassField.QualityTier.size())
			KEY_B: _toggle_shadow_debug()
			KEY_C: _toggle_contact_shadows()
			KEY_0: _set_wind_value(0.0)


func _trigger_click_shockwave(screen_pos: Vector2) -> void:
	if camera == null or terrain_map == null:
		return
	var ray_orig: Vector3 = camera.project_ray_origin(screen_pos)
	var ray_dir: Vector3 = camera.project_ray_normal(screen_pos)
	var hit_pos: Vector3 = ray_orig + ray_dir * 12.0
	for step_i: int in range(1, 90):
		var d: float = float(step_i) * 0.85
		var p: Vector3 = ray_orig + ray_dir * d
		var h: float = terrain_map.sample_height(p.x, p.z)
		if p.y <= h + 0.15:
			hit_pos = Vector3(p.x, h, p.z)
			break
	trigger_explosion_at(hit_pos)


func _process(delta: float) -> void:
	_update_camera_movement(delta)
	_update_demo_actors(delta)
	_update_shockwave_visuals(delta)
	_update_hud_stats()


func _update_demo_actors(delta: float) -> void:
	if terrain_map == null or _actors_paused:
		return
	_actor_time += delta

	# Patrolling runner weaving a crisp figure-8 through the lush right-side foreground meadow
	if _walker_node != null:
		var wt: float = _actor_time * 0.58
		var wx: float = 4.8 + sin(wt) * 5.2
		var wz: float = 9.0 + sin(wt * 2.0) * 4.2
		var wy: float = terrain_map.sample_height(wx, wz)
		var next_pos := Vector3(wx, wy, wz)
		var move_dir: Vector3 = next_pos - _walker_node.global_position
		_walker_node.global_position = next_pos
		if Vector2(move_dir.x, move_dir.z).length() > 0.005:
			_walker_node.rotation.y = atan2(move_dir.x, move_dir.z)

	# Rolling boulder A cruising a wide circular meadow loop
	if _boulder_a != null:
		var bt: float = _actor_time * 0.44
		var bx: float = -7.8 + cos(bt) * 4.8
		var bz: float = 11.5 + sin(bt) * 4.4
		var by: float = terrain_map.sample_height(bx, bz)
		var prev_a: Vector3 = _boulder_a.global_position
		_boulder_a.global_position = Vector3(bx, by, bz)
		var mesh_a: Node3D = _boulder_a.get_child(0) as Node3D
		if mesh_a != null:
			var disp: Vector3 = _boulder_a.global_position - prev_a
			mesh_a.rotate_x(disp.z / 0.62)
			mesh_a.rotate_z(-disp.x / 0.62)

	# Rolling boulder B rolling across the mid-field meadow
	if _boulder_b != null:
		var bt2: float = _actor_time * 0.62 + 1.8
		var bx2: float = 3.2 + cos(bt2) * 4.6
		var bz2: float = 2.0 + sin(bt2 * 0.85) * 4.0
		var by2: float = terrain_map.sample_height(bx2, bz2)
		var prev_b: Vector3 = _boulder_b.global_position
		_boulder_b.global_position = Vector3(bx2, by2, bz2)
		var mesh_b: Node3D = _boulder_b.get_child(0) as Node3D
		if mesh_b != null:
			var disp2: Vector3 = _boulder_b.global_position - prev_b
			mesh_b.rotate_x(disp2.z / 0.50)
			mesh_b.rotate_z(-disp2.x / 0.50)

	if _vortex_zone != null and _vortex_zone.enabled and _vortex_ring_mesh != null:
		_vortex_ring_mesh.rotate_y(delta * 4.5)


func _update_shockwave_visuals(delta: float) -> void:
	var i: int = _shock_rings.size() - 1
	while i >= 0:
		var r: Dictionary = _shock_rings[i]
		var cur_r: float = float(r["radius"]) + float(r["speed"]) * delta
		var max_r: float = float(r["max_radius"])
		r["radius"] = cur_r
		var node: MeshInstance3D = r["node"]
		var mat: StandardMaterial3D = r["mat"]
		if cur_r >= max_r or not is_instance_valid(node):
			if is_instance_valid(node):
				node.queue_free()
			_shock_rings.remove_at(i)
		else:
			var fade: float = 1.0 - cur_r / max_r
			node.scale = Vector3(cur_r, 0.35 + fade * 0.65, cur_r)
			mat.albedo_color.a = fade * fade * 0.72
		i -= 1


func _update_camera_movement(delta: float) -> void:
	if camera == null:
		return
	var input_vec := Vector3.ZERO
	if Input.is_key_pressed(KEY_W): input_vec.z -= 1.0
	if Input.is_key_pressed(KEY_S): input_vec.z += 1.0
	if Input.is_key_pressed(KEY_A): input_vec.x -= 1.0
	if Input.is_key_pressed(KEY_D): input_vec.x += 1.0
	if Input.is_key_pressed(KEY_E): input_vec.y += 1.0
	if Input.is_key_pressed(KEY_Q): input_vec.y -= 1.0
	if input_vec.length_squared() > 0.001:
		var spd: float = _move_speed * (2.4 if Input.is_key_pressed(KEY_SHIFT) else 1.0)
		var cam_basis: Basis = camera.global_transform.basis
		var world_move: Vector3 = (cam_basis.x * input_vec.x + cam_basis.z * input_vec.z + Vector3.UP * input_vec.y).normalized()
		camera.global_position += world_move * spd * delta
		if terrain_map != null:
			var min_y: float = terrain_map.sample_height(camera.global_position.x, camera.global_position.z) + 0.45
			if camera.global_position.y < min_y:
				camera.global_position.y = min_y


func _update_hud_stats() -> void:
	if _stats_label == null or grass_field == null:
		return
	var st: Dictionary = grass_field.get_stats()
	var fps: int = int(Engine.get_frames_per_second())
	var w_spd: float = (wind_field.base_speed + wind_field.gust_strength * 0.5) if wind_field != null else 0.0
	var pool_k: float = float(int(st["total_blades_pool"])) / 1000.0
	var vis_k: float = float(int(st["approx_in_frustum_blades"])) / 1000.0
	_stats_label.text = (
		"FPS: %d  |  Tier: %s  |  Tiles: %d\n"
		+ "Active Pool: %.0fk blades  (~%.0fk in cone)\n"
		+ "Wind: %.1f m/s  |  Profile: %s\n"
		+ "RMB+WASD: Fly | 1-6: Views | LMB/X: Blast | V: Vortex"
	) % [
		fps,
		str(st["quality_tier"]),
		int(st["active_tiles"]),
		pool_k,
		vis_k,
		w_spd,
		_profiles[_active_profile_idx].profile_name,
	]


func _build_hud() -> void:
	_hud_layer = CanvasLayer.new()
	add_child(_hud_layer)

	var panel := PanelContainer.new()
	panel.position = Vector2(14, 14)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.06, 0.08, 0.07, 0.78)
	style.corner_radius_top_left = 8
	style.corner_radius_top_right = 8
	style.corner_radius_bottom_left = 8
	style.corner_radius_bottom_right = 8
	style.content_margin_left = 12
	style.content_margin_right = 12
	style.content_margin_top = 10
	style.content_margin_bottom = 10
	panel.add_theme_stylebox_override("panel", style)
	_hud_layer.add_child(panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	panel.add_child(vbox)

	var title := Label.new()
	title.text = "Grass"
	title.add_theme_font_size_override("font_size", 15)
	title.add_theme_color_override("font_color", Color(0.84, 0.96, 0.72))
	vbox.add_child(title)

	_stats_label = Label.new()
	_stats_label.add_theme_font_size_override("font_size", 12)
	_stats_label.add_theme_color_override("font_color", Color(0.88, 0.92, 0.88))
	vbox.add_child(_stats_label)

	# Camera bookmarks row
	var cam_row := HBoxContainer.new()
	cam_row.add_theme_constant_override("separation", 4)
	vbox.add_child(cam_row)
	for i: int in range(_bookmarks.size()):
		var btn := Button.new()
		btn.text = str(i + 1)
		btn.tooltip_text = str(_bookmarks[i]["name"])
		btn.focus_mode = Control.FOCUS_NONE
		var idx_copy: int = i
		btn.pressed.connect(func() -> void: jump_to_bookmark(idx_copy))
		cam_row.add_child(btn)

	# Style presets row
	var prof_row := HBoxContainer.new()
	prof_row.add_theme_constant_override("separation", 4)
	vbox.add_child(prof_row)
	var prof_labels: Array[String] = ["Meadow", "Reed", "Cel", "Autumn"]
	for i: int in range(prof_labels.size()):
		var btn := Button.new()
		btn.text = prof_labels[i]
		btn.focus_mode = Control.FOCUS_NONE
		var idx_copy: int = i
		btn.pressed.connect(func() -> void: select_profile(idx_copy))
		prof_row.add_child(btn)

	# Quality tiers row
	var tier_row := HBoxContainer.new()
	tier_row.add_theme_constant_override("separation", 4)
	vbox.add_child(tier_row)
	var tier_labels: Array[String] = ["Low", "Med", "High", "Ultra"]
	for i: int in range(tier_labels.size()):
		var btn := Button.new()
		btn.text = tier_labels[i]
		btn.focus_mode = Control.FOCUS_NONE
		var idx_copy: int = i
		btn.pressed.connect(func() -> void: set_quality_tier(idx_copy))
		tier_row.add_child(btn)

	# Interactive forces row
	var fx_row := HBoxContainer.new()
	fx_row.add_theme_constant_override("separation", 4)
	vbox.add_child(fx_row)

	var blast_btn := Button.new()
	blast_btn.text = "Blast (X)"
	blast_btn.focus_mode = Control.FOCUS_NONE
	blast_btn.pressed.connect(trigger_center_shockwave)
	fx_row.add_child(blast_btn)

	_vortex_btn = Button.new()
	_vortex_btn.text = "Vortex: OFF"
	_vortex_btn.focus_mode = Control.FOCUS_NONE
	_vortex_btn.pressed.connect(toggle_vortex)
	fx_row.add_child(_vortex_btn)

	# Shadow & Contact Shadow A/B row
	var shd_row := HBoxContainer.new()
	shd_row.add_theme_constant_override("separation", 4)
	vbox.add_child(shd_row)

	_contact_btn = Button.new()
	_contact_btn.text = "Contact Shd: ON"
	_contact_btn.focus_mode = Control.FOCUS_NONE
	_contact_btn.pressed.connect(_toggle_contact_shadows)
	shd_row.add_child(_contact_btn)

	_shadow_dbg_btn = Button.new()
	_shadow_dbg_btn.text = "Shadow View"
	_shadow_dbg_btn.focus_mode = Control.FOCUS_NONE
	_shadow_dbg_btn.pressed.connect(_toggle_shadow_debug)
	shd_row.add_child(_shadow_dbg_btn)

	# Wind strength slider
	var w_row := HBoxContainer.new()
	vbox.add_child(w_row)
	var w_lbl := Label.new()
	w_lbl.text = "Wind"
	w_lbl.custom_minimum_size = Vector2(56, 0)
	w_row.add_child(w_lbl)
	_wind_slider = HSlider.new()
	_wind_slider.min_value = 0.0
	_wind_slider.max_value = 18.0
	_wind_slider.step = 0.2
	_wind_slider.value = 6.2
	_wind_slider.custom_minimum_size = Vector2(130, 0)
	_wind_slider.focus_mode = Control.FOCUS_NONE
	_wind_slider.value_changed.connect(func(v: float) -> void:
		_set_wind_value(v)
	)
	w_row.add_child(_wind_slider)
	_wind_val_label = Label.new()
	_wind_val_label.text = "6.2"
	w_row.add_child(_wind_val_label)

	# Stylize blend slider
	var s_row := HBoxContainer.new()
	vbox.add_child(s_row)
	var s_lbl := Label.new()
	s_lbl.text = "Stylize"
	s_lbl.custom_minimum_size = Vector2(56, 0)
	s_row.add_child(s_lbl)
	_style_slider = HSlider.new()
	_style_slider.min_value = 0.0
	_style_slider.max_value = 1.0
	_style_slider.step = 0.02
	_style_slider.value = 0.0
	_style_slider.custom_minimum_size = Vector2(130, 0)
	_style_slider.focus_mode = Control.FOCUS_NONE
	_style_slider.value_changed.connect(func(v: float) -> void:
		if grass_field != null:
			grass_field.set_stylized_blend(v)
		if terrain_mat != null:
			terrain_mat.set_shader_parameter("stylized_blend", v)
		if _style_val_label != null:
			_style_val_label.text = "%.2f" % v
	)
	s_row.add_child(_style_slider)
	_style_val_label = Label.new()
	_style_val_label.text = "0.00"
	s_row.add_child(_style_val_label)
