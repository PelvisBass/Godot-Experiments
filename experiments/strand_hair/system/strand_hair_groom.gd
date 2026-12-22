class_name StrandHairGroom
extends Node3D
## Drop-in Strand-Based Hair Component for any character head / BoneAttachment3D.
##
## Features:
##  - Automatically registers with a shared StrandHairManager (zero autoload required!)
##  - Continuous distance-based LOD: progressively scales MultiMesh visible_instance_count,
##    compensates strand width to preserve volume, swaps ribbon segment density, and
##    tiers physics substeps / update cadence / Eulerian density grid per NPC!
##  - Works with custom artist guide curves or built-in StrandHairProfile presets.

## The hair was generated and laid out again.
signal rebuilt

const LOD_DEBUG_COLORS: Array[Color] = [
	Color(0.18, 0.92, 0.35), # LOD 0 (Hero) - Green
	Color(0.95, 0.85, 0.18), # LOD 1 (Mid)  - Yellow
	Color(0.96, 0.48, 0.12), # LOD 2 (Far)  - Orange
	Color(0.92, 0.18, 0.28), # LOD 3 (Crowd)- Red
]

# Shared static template meshes across ALL StrandHairGroom instances in the project!
static var _ribbon_mesh_cache: Dictionary = {}
static var _chunk_mesh_cache: Dictionary = {}
static var _cached_hair_shader: Shader = null
static var _cached_outline_shader: Shader = null
static var _cached_guide_debug_shader: Shader = null
static var _identity_cache := PackedFloat32Array()

@export var profile: StrandHairProfile
@export var colliders: Array[StrandHairCollider] = []
@export var auto_create_default_colliders: bool = true
@export var scalp_cap_enabled: bool = true:
	set(v):
		scalp_cap_enabled = v
		if _scalp_cap_mesh:
			_scalp_cap_mesh.visible = v

## Hat, helmet or other headwear that the hair is pressed below. It has to move with the head, like this node.
@export var headwear: StrandHairHeadwear:
	set(v):
		if headwear == v:
			return
		headwear = v
		if is_node_ready() and groom_data != null:
			refresh_headwear()

## Generate the hair on a worker thread, in _ready() and in set_profile(). The old hair stays until the new one is
## ready a moment later, and a new head is bald until then. rebuild_groom() itself always finishes before it returns.
@export var generate_in_background: bool = false

@export_group("LOD & Rendering")
@export var enable_lod: bool = true
@export_range(-1, 3, 1) var forced_lod: int = -1
@export var cast_shadows: bool = true:
	set(v):
		cast_shadows = v
		if _multi_mesh_inst:
			_multi_mesh_inst.cast_shadow = (
				GeometryInstance3D.SHADOW_CASTING_SETTING_ON if v
				else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			)
@export_range(0, 6, 1) var debug_shader_mode: int = 0:
	set(v):
		debug_shader_mode = v
		if _material:
			_material.set_shader_parameter("debug_mode", debug_shader_mode)
			_sync_outline_next_pass()
@export var show_guide_strands: bool = false:
	set(v):
		show_guide_strands = v
		if _guide_debug_mmi:
			_guide_debug_mmi.visible = v
@export var show_eulerian_grid: bool = false:
	set(v):
		show_eulerian_grid = v
		if _grid_debug_mesh:
			_grid_debug_mesh.visible = v

@export var wind_scale: float = 1.0
@export var extra_wind_velocity: Vector3 = Vector3.ZERO

var groom_data: StrandHairGenerator.GroomData
## Result of StrandHairGenerator.generate_from_profile() for `profile`, used by the next rebuild instead of
## generating here. The generator may run on a worker thread, so a crowd can appear without a stall.
var prepared_data: StrandHairGenerator.GroomData
var _manager: StrandHairManager
var _multi_mesh_inst: MultiMeshInstance3D
var _multi_mesh: MultiMesh
var _material: ShaderMaterial
var _outline_material: ShaderMaterial
var _loose_rest: Array[PackedFloat32Array] = [] # rest shape without headwear
var _cover: StrandHairHeadwear.Cover
var _scalp_cap_mesh: MeshInstance3D
var _scalp_cap_mat: StandardMaterial3D
var _hair_ties_root: Node3D
var _default_colliders_root: Node3D
var _guide_debug_mmi: MultiMeshInstance3D
var _guide_debug_mm: MultiMesh
var _guide_debug_mat: ShaderMaterial
var _grid_debug_mesh: MeshInstance3D

var _background_tasks: Array[int] = []
var _generation: int = 0 # counts rebuilds, so that a background result that was overtaken is dropped

var _guide_row_offset: int = 0
var _groom_data_version: int = 0 # bumped on every rebuild so the manager knows which sim state is stale
var _needs_sim_reset: bool = true
var _prev_global_transform: Transform3D = Transform3D.IDENTITY
# Head motion history for the per-actor inertia / shock-propagation coefficients
var _prev_lin_vel: Vector3 = Vector3.ZERO
var _prev_ang_vel: Vector3 = Vector3.ZERO
var _has_motion_history: bool = false
var _shock: float = 0.0
var _has_prev_transform: bool = false

var _current_lod_tier: int = 0
var _current_segments: int = 16
var _current_visible_strands: int = 0
var _current_width_lod_scale: float = 1.0
var _camera_distance: float = 1.5
var _assigned_grid_slot: int = -1

const MAX_DRAWN_FIELDS: int = 3 # matches hair_body_contact.gdshaderinc
var _active_colliders: Array[StrandHairCollider] = []
var _drawn_field_count: int = 0
var _drawn_field_rows: PackedVector4Array = _empty_rows(MAX_DRAWN_FIELDS * 6)
var _drawn_field_boxes: PackedVector4Array = _empty_rows(MAX_DRAWN_FIELDS)


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	if profile == null:
		profile = StrandHairProfile.create_preset(StrandHairProfile.StylePreset.LONG_WAVY_LAYERED)
	_ensure_render_nodes()
	_ensure_colliders()
	if generate_in_background and prepared_data == null:
		rebuild_groom_in_background()
	else:
		rebuild_groom()
	_manager = StrandHairManager.get_or_create(get_tree())
	if _manager != null:
		_manager.register_groom(self)


func _exit_tree() -> void:
	if _manager != null and is_instance_valid(_manager):
		_manager.unregister_groom(self)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		for task: int in _background_tasks:
			WorkerThreadPool.wait_for_task_completion(task)


## Replace profile at runtime (e.g. changing hairstyle on an NPC or in a character creator).
func set_profile(new_profile: StrandHairProfile, rebuild: bool = true) -> void:
	if rebuild and is_inside_tree() and generate_in_background:
		rebuild_groom_in_background(new_profile)
		return
	profile = new_profile
	if rebuild and is_inside_tree():
		rebuild_groom()
	else:
		apply_shading_params()


## Like rebuild_groom(), but generates on a worker thread and keeps the present hair until the result is there.
## `profile` changes at that moment too. A later rebuild replaces this one. Await `rebuilt` to know when it is done.
func rebuild_groom_in_background(new_profile: StrandHairProfile = profile) -> void:
	if new_profile == null:
		new_profile = StrandHairProfile.create_preset(StrandHairProfile.StylePreset.LONG_WAVY_LAYERED)
	_generation += 1
	var generation := _generation
	var tree := get_tree()
	# The thread works on a copy, so the profile may change in the meantime.
	var source := new_profile.duplicate() as StrandHairProfile
	var result: Array[StrandHairGenerator.GroomData] = []
	var task := WorkerThreadPool.add_task(func() -> void:
		result.append(StrandHairGenerator.generate_from_profile(source)))
	_background_tasks.append(task)
	while not WorkerThreadPool.is_task_completed(task) or not is_inside_tree():
		await tree.process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	_background_tasks.erase(task)
	if generation != _generation:
		return
	profile = new_profile
	prepared_data = result[0]
	rebuild_groom()


## Rebuild procedural groom buffers and static render-strand binding textures.
func rebuild_groom(custom_guide_curves: Array = [], custom_part_ids: PackedInt32Array = PackedInt32Array()) -> void:
	if profile == null:
		profile = StrandHairProfile.create_preset(StrandHairProfile.StylePreset.LONG_WAVY_LAYERED)
	_ensure_render_nodes()

	if custom_guide_curves.size() > 0:
		groom_data = StrandHairGenerator.generate_from_custom_guides(profile, custom_guide_curves, custom_part_ids)
	elif prepared_data != null:
		groom_data = prepared_data
	else:
		groom_data = StrandHairGenerator.generate_from_profile(profile)
	prepared_data = null
	_generation += 1
	_groom_data_version += 1

	# Configure MultiMesh with progressive stratified strand/chunk instances
	_current_segments = _get_lod_segments(0)
	_multi_mesh.mesh = _get_template_mesh(_current_segments)
	_multi_mesh.instance_count = groom_data.render_strand_count
	_multi_mesh.visible_instance_count = groom_data.render_strand_count
	_current_visible_strands = groom_data.render_strand_count

	_multi_mesh.buffer = _identity_transforms(groom_data.render_strand_count)

	_multi_mesh_inst.custom_aabb = groom_data.local_aabb

	# Bind static per-strand tables
	_material.set_shader_parameter("strand_guides_tex", groom_data.strand_guides_tex)
	_material.set_shader_parameter("strand_weights_tex", groom_data.strand_weights_tex)
	_material.set_shader_parameter("strand_root_tex", groom_data.strand_root_tex)
	_material.set_shader_parameter("strand_normal_tex", groom_data.strand_normal_tex)
	_material.set_shader_parameter("strand_tex_width", groom_data.tex_width)
	_material.set_shader_parameter("scalp_center", profile.scalp_center)
	_material.set_shader_parameter("scalp_radii", profile.scalp_radii)
	_material.set_shader_parameter("disable_skull_guard", profile.is_facial_hair)
	_material.set_shader_parameter("tufted", groom_data.strand_tuft_tex != null)
	if groom_data.strand_tuft_tex != null:
		_material.set_shader_parameter("strand_tuft_tex", groom_data.strand_tuft_tex)
	if _outline_material:
		_outline_material.set_shader_parameter("strand_guides_tex", groom_data.strand_guides_tex)
		_outline_material.set_shader_parameter("strand_weights_tex", groom_data.strand_weights_tex)
		_outline_material.set_shader_parameter("strand_root_tex", groom_data.strand_root_tex)
		_outline_material.set_shader_parameter("strand_normal_tex", groom_data.strand_normal_tex)
		_outline_material.set_shader_parameter("strand_tex_width", groom_data.tex_width)

	_loose_rest = [groom_data.rest_local_pos, groom_data.rest_seg_len, groom_data.rest_local_dir]
	_press_below_headwear()

	apply_shading_params()
	_update_scalp_cap()
	_update_hair_ties()
	_update_debug_overlays()
	request_sim_reset()

	if _manager != null and is_instance_valid(_manager):
		_manager.mark_groom_dirty()
	rebuilt.emit()


## Lays the hair out for the current headwear, or as it was without. Needed after moving or changing the headwear.
func refresh_headwear() -> void:
	if groom_data == null or _loose_rest.is_empty():
		return
	_press_below_headwear()
	_update_hair_ties()
	_groom_data_version += 1
	request_sim_reset()
	if _manager != null and is_instance_valid(_manager):
		_manager.mark_groom_dirty()


func _press_below_headwear() -> void:
	groom_data.rest_local_pos = (_loose_rest[0] as PackedFloat32Array).duplicate()
	groom_data.rest_seg_len = (_loose_rest[1] as PackedFloat32Array).duplicate()
	groom_data.rest_local_dir = (_loose_rest[2] as PackedFloat32Array).duplicate()
	var worn := headwear != null and is_instance_valid(headwear) and headwear.is_inside_tree() and groom_data.guide_count > 0
	_cover = null
	if worn:
		_cover = headwear.measure(profile.scalp_center, global_transform.affine_inverse() * headwear.global_transform)
		var spans := headwear.press(groom_data, _cover, profile)
		spans.resize(256 * ceili(spans.size() / 256.0))
		var span_texture := ImageTexture.create_from_image(Image.create_from_data(
				256, floori(spans.size() / 256.0), false, Image.FORMAT_RGF, spans.to_byte_array()))
		for material: ShaderMaterial in [_material, _outline_material]:
			if material != null:
				material.set_shader_parameter("headwear_center", _cover.center)
				material.set_shader_parameter("headwear_map", _cover.texture)
				material.set_shader_parameter("headwear_spans", span_texture)
	for material: ShaderMaterial in [_material, _outline_material]:
		if material != null:
			material.set_shader_parameter("headwear_on", worn)


## Live-updates all Marschner/Chiang shading & groom-detail uniforms (zero rebuild cost!).
func apply_shading_params() -> void:
	if _material == null or profile == null:
		return
	var base_col := profile.compute_base_hair_color()
	_material.set_shader_parameter("root_radius", profile.root_radius)
	_material.set_shader_parameter("tip_taper", profile.tip_taper)
	_material.set_shader_parameter("width_lod_scale", _current_width_lod_scale)
	_material.set_shader_parameter("min_pixel_width", profile.min_pixel_width)
	_material.set_shader_parameter("clump_curve_power", profile.clump_curve_power)
	_material.set_shader_parameter("clump_start_t", profile.clump_start_t)
	_material.set_shader_parameter("flyaway_amplitude", profile.flyaway_amplitude)
	_material.set_shader_parameter("micro_frizz", profile.micro_frizz)
	_material.set_shader_parameter("strand_length", maxf(profile.strand_length, 0.005))
	_material.set_shader_parameter("curl_detail_amp", profile.curl_radius * 0.50)
	_material.set_shader_parameter("curl_detail_freq", maxf(profile.curl_turns * 0.95, 1.5))
	_material.set_shader_parameter("tie_pinch_t", profile.tie_pinch_t)

	_material.set_shader_parameter("base_hair_color", base_col)
	_material.set_shader_parameter("melanin_variation", profile.melanin_variation)
	_material.set_shader_parameter("tip_sun_bleach", profile.tip_sun_bleach)
	_material.set_shader_parameter("roughness", profile.roughness)
	_material.set_shader_parameter("azimuthal_roughness", profile.azimuthal_roughness)
	_material.set_shader_parameter("cuticle_tilt_rad", deg_to_rad(profile.cuticle_tilt_deg))
	_material.set_shader_parameter("hair_ior", profile.ior)
	_material.set_shader_parameter("specular_r_scale", profile.specular_r_scale)
	_material.set_shader_parameter("transmission_tt_scale", profile.transmission_tt_scale)
	_material.set_shader_parameter("secondary_trt_scale", profile.secondary_trt_scale)
	_material.set_shader_parameter("dual_scatter_scale", profile.dual_scatter_scale)
	_material.set_shader_parameter("root_ao_strength", profile.root_ao_strength)
	_material.set_shader_parameter("density_ao_strength", profile.density_ao_strength)
	_material.set_shader_parameter("macro_normal_blend", profile.macro_normal_blend)
	_material.set_shader_parameter("canopy_depth", profile.canopy_depth)
	_material.set_shader_parameter("contact_softness", clampf(profile.strand_length * 0.10, 0.0004, 0.0025))
	_material.set_shader_parameter("alpha_hash_scale", profile.alpha_hash_scale)
	_material.set_shader_parameter("debug_mode", debug_shader_mode)
	_material.set_shader_parameter("lod_debug_color", LOD_DEBUG_COLORS[clampi(_current_lod_tier, 0, 3)])

	# Stylized / Anime NPR uniforms (Cel Shading, Halo Highlight & Inverted-Hull Ink Outline)
	_material.set_shader_parameter("stylized_mode", profile.stylized_enabled)
	_material.set_shader_parameter("stylized_chunk_mode", profile.stylized_chunk_mode)
	_material.set_shader_parameter("stylized_chunk_width", profile.stylized_chunk_width)
	_material.set_shader_parameter("stylized_chunk_thickness", profile.stylized_chunk_thickness)
	_material.set_shader_parameter("stylized_normal_blend", profile.stylized_normal_blend)
	_material.set_shader_parameter("stylized_cel_threshold", profile.stylized_cel_threshold)
	_material.set_shader_parameter("stylized_cel_feather", profile.stylized_cel_feather)
	_material.set_shader_parameter("stylized_shadow_tint", profile.stylized_shadow_tint)
	_material.set_shader_parameter("stylized_deep_shadow_tint", profile.stylized_deep_shadow_tint)
	_material.set_shader_parameter("stylized_tip_color", profile.stylized_tip_color)
	_material.set_shader_parameter("stylized_tip_gradient", profile.stylized_tip_gradient)
	_material.set_shader_parameter("stylized_angel_ring_strength", profile.stylized_angel_ring_strength)
	_material.set_shader_parameter("stylized_angel_ring_height", profile.stylized_angel_ring_height)
	_material.set_shader_parameter("stylized_angel_ring_width", profile.stylized_angel_ring_width)
	_material.set_shader_parameter("stylized_angel_ring_color", profile.stylized_angel_ring_color)
	_material.set_shader_parameter("stylized_rim_strength", profile.stylized_rim_strength)
	_material.set_shader_parameter("stylized_inner_line_strength", profile.stylized_inner_line_strength)

	if _outline_material:
		_outline_material.set_shader_parameter("width_lod_scale", _current_width_lod_scale)
		_outline_material.set_shader_parameter("stylized_chunk_width", profile.stylized_chunk_width)
		_outline_material.set_shader_parameter("stylized_chunk_thickness", profile.stylized_chunk_thickness)
		_outline_material.set_shader_parameter("outline_width", profile.stylized_outline_width)
		_outline_material.set_shader_parameter("outline_color", profile.stylized_outline_color)
	_sync_outline_next_pass()

	if _scalp_cap_mat != null:
		var cap_srgb := base_col.linear_to_srgb()
		if profile.stylized_enabled:
			# Vibrant cel-shaded root-matched scalp cap for anime styles
			_scalp_cap_mat.albedo_color = Color(
				cap_srgb.r * profile.stylized_shadow_tint.r * 0.95,
				cap_srgb.g * profile.stylized_shadow_tint.g * 0.95,
				cap_srgb.b * profile.stylized_shadow_tint.b * 0.95,
				1.0
			)
		else:
			# Short hair lets the skin show, so there the tint has to carry the shade between the strands as well.
			var shade := 0.30 if profile.is_facial_hair or profile.is_short_cut() else 0.44
			_scalp_cap_mat.albedo_color = Color(cap_srgb.r * shade, cap_srgb.g * shade, cap_srgb.b * shade, 1.0)


func request_sim_reset() -> void:
	_needs_sim_reset = true
	_has_prev_transform = false
	_has_motion_history = false
	_shock = 0.0


func get_groom_data_version() -> int:
	return _groom_data_version


var _guide_slot_rows: int = 0

## Rows per slot of the manager's double-buffered position atlas.
func set_guide_slot_rows(rows: int) -> void:
	_guide_slot_rows = rows
	for mat in [_material, _outline_material, _guide_debug_mat]:
		if mat:
			(mat as ShaderMaterial).set_shader_parameter("guide_slot_rows", rows)


## Tags this frame's atlas slot (0/1) into the hair meshes' x-scale. Godot's motion-vector pass
## re-runs vertex() with LAST frame's MODEL_MATRIX, so the shader reads the matching slot and
## TAA gets true hair motion vectors (must match HAIR_PARITY_EPS in the render shaders).
const MOTION_PARITY_EPS: float = 1.0 / 512.0
func set_motion_parity(parity: int) -> void:
	var sx := 1.0 + MOTION_PARITY_EPS * float(parity & 1)
	for mmi in [_multi_mesh_inst, _guide_debug_mmi]:
		if mmi:
			(mmi as Node3D).scale = Vector3(sx, 1.0, 1.0)


func set_guide_row_offset(offset: int) -> void:
	_guide_row_offset = offset
	if _material:
		_material.set_shader_parameter("guide_row_offset", offset)
	if _outline_material:
		_outline_material.set_shader_parameter("guide_row_offset", offset)
	if _guide_debug_mat:
		_guide_debug_mat.set_shader_parameter("guide_row_offset", offset)


func bind_shared_textures(pos_tex: Texture2DRD, frame_tex: Texture2DRD, field_atlas: Texture3DRD) -> void:
	if _material:
		_material.set_shader_parameter("body_field_atlas", field_atlas)
		_material.set_shader_parameter("guide_pos_tex", pos_tex)
		_material.set_shader_parameter("guide_frame_tex", frame_tex)
		_material.set_shader_parameter("guide_row_offset", _guide_row_offset)
	if _outline_material:
		_outline_material.set_shader_parameter("body_field_atlas", field_atlas)
		_outline_material.set_shader_parameter("guide_pos_tex", pos_tex)
		_outline_material.set_shader_parameter("guide_row_offset", _guide_row_offset)
	if _guide_debug_mat:
		_guide_debug_mat.set_shader_parameter("guide_pos_tex", pos_tex)
		_guide_debug_mat.set_shader_parameter("guide_frame_tex", frame_tex)
		_guide_debug_mat.set_shader_parameter("guide_row_offset", _guide_row_offset)
	set_guide_slot_rows(_guide_slot_rows)


func set_colliders_debug_visible(vis: bool) -> void:
	for c in _gather_active_colliders():
		c.debug_visible = vis


func get_camera_distance() -> float:
	return _camera_distance


func set_assigned_grid_slot(slot: int) -> void:
	_assigned_grid_slot = slot


func wants_density_grid() -> bool:
	if profile == null or not is_visible_in_tree():
		return false
	if profile.volume_preservation <= 0.001 and profile.inter_strand_friction <= 0.001:
		return false
	var tier := clampi(_current_lod_tier, 0, profile.lod_enable_density_grid.size() - 1)
	return profile.lod_enable_density_grid[tier]


## Evaluates camera distance and smoothly updates continuous LOD density, width compensation,
## and ribbon segment count with zero buffer reallocations!
func update_lod_state() -> void:
	if profile == null or groom_data == null or _multi_mesh == null:
		return

	var cam := get_viewport().get_camera_3d() if get_viewport() else null
	if cam != null:
		_camera_distance = cam.global_position.distance_to(global_position)
	else:
		_camera_distance = 1.5

	var d0 := profile.lod_distances[0] if profile.lod_distances.size() > 0 else 3.2
	var d1 := profile.lod_distances[1] if profile.lod_distances.size() > 1 else 7.5
	var d2 := profile.lod_distances[2] if profile.lod_distances.size() > 2 else 15.0
	var d3 := profile.lod_distances[3] if profile.lod_distances.size() > 3 else 32.0

	var tier := 0
	var strand_ratio := 1.0
	var width_scale := 1.0

	if forced_lod >= 0:
		tier = clampi(forced_lod, 0, 3)
		strand_ratio = _get_lod_ratio(tier)
		width_scale = _get_lod_width(tier)
	elif not enable_lod:
		tier = 0
		strand_ratio = 1.0
		width_scale = 1.0
	else:
		if _camera_distance <= d0:
			tier = 0
			strand_ratio = _get_lod_ratio(0)
			width_scale = _get_lod_width(0)
		elif _camera_distance <= d1:
			tier = 1
			var f := (_camera_distance - d0) / maxf(d1 - d0, 0.01)
			strand_ratio = lerpf(_get_lod_ratio(0), _get_lod_ratio(1), f)
			width_scale = lerpf(_get_lod_width(0), _get_lod_width(1), f)
		elif _camera_distance <= d2:
			tier = 2
			var f := (_camera_distance - d1) / maxf(d2 - d1, 0.01)
			strand_ratio = lerpf(_get_lod_ratio(1), _get_lod_ratio(2), f)
			width_scale = lerpf(_get_lod_width(1), _get_lod_width(2), f)
		else:
			tier = 3
			var f := clampf((_camera_distance - d2) / maxf(d3 - d2, 0.01), 0.0, 1.0)
			strand_ratio = lerpf(_get_lod_ratio(2), _get_lod_ratio(3), f)
			width_scale = lerpf(_get_lod_width(2), _get_lod_width(3), f)

	_current_lod_tier = tier
	_current_width_lod_scale = width_scale
	var min_vis := mini(48 if profile.stylized_chunk_mode else 128, groom_data.render_strand_count)
	_current_visible_strands = clampi(int(round(float(groom_data.render_strand_count) * strand_ratio)), min_vis, groom_data.render_strand_count)
	_multi_mesh.visible_instance_count = _current_visible_strands

	var target_segs := _get_lod_segments(tier)
	if target_segs != _current_segments:
		_current_segments = target_segs
		_multi_mesh.mesh = _get_template_mesh(_current_segments)

	if _material:
		_material.set_shader_parameter("width_lod_scale", _current_width_lod_scale)
		_material.set_shader_parameter("lod_debug_color", LOD_DEBUG_COLORS[tier])
	if _outline_material:
		_outline_material.set_shader_parameter("width_lod_scale", _current_width_lod_scale)


## Colliders used this frame. Gathered once per frame by the manager.
func refresh_active_colliders() -> Array[StrandHairCollider]:
	_active_colliders.clear()
	for collider: StrandHairCollider in _gather_active_colliders():
		if collider.is_usable():
			_active_colliders.append(collider)
	return _active_colliders


func pack_colliders_into(dst: PackedFloat32Array, first_slot: int, max_count: int, manager: StrandHairManager) -> int:
	var count := mini(_active_colliders.size(), max_count)
	for i: int in range(count):
		var collider := _active_colliders[i]
		collider.pack_into(dst, (first_slot + i) * StrandHairManager.COLLIDER_STRIDE_FLOATS, manager.get_field_layer(collider.field))
	return count


## Hands the distance fields of the own body and of hands within reach to the hair shader.
func update_drawn_fields(interactors: Array[StrandHairCollider], manager: StrandHairManager, parity: int) -> void:
	if _material == null or profile == null:
		return
	var rows: PackedVector4Array = _drawn_field_rows.duplicate()
	var boxes := PackedVector4Array()
	boxes.resize(MAX_DRAWN_FIELDS)
	var scales := Vector4.ZERO
	var count := 0
	var from_hair := global_transform
	var hair_scale := maxf(from_hair.basis.get_scale().x, 1e-4)
	# From the third distance level on the few millimetres this corrects are smaller than a pixel.
	var wanted: int = MAX_DRAWN_FIELDS if _current_lod_tier < 2 else 0
	for list: Array[StrandHairCollider] in [_active_colliders, interactors]:
		for collider: StrandHairCollider in list:
			if count >= wanted:
				break
			if collider.shape_type != StrandHairCollider.ShapeType.FIELD:
				continue
			var field := collider.field
			var placed := collider.global_transform
			if list == interactors:
				var reach := profile.strand_length * 1.2 + 0.15 + field.get_reach() * placed.basis.get_scale().x
				if placed.origin.distance_to(from_hair.origin) > reach:
					continue
			var to_cells := placed.affine_inverse() * from_hair
			for row: int in range(3):
				rows[(parity * MAX_DRAWN_FIELDS + count) * 3 + row] = Vector4(
						to_cells.basis.x[row], to_cells.basis.y[row], to_cells.basis.z[row],
						to_cells.origin[row] - field.origin[row]) / field.cell_size
			boxes[count] = Vector4(field.size.x, field.size.y, field.size.z, manager.get_field_layer(field))
			scales[count] = placed.basis.get_scale().x / hair_scale
			count += 1
	if count == _drawn_field_count and rows == _drawn_field_rows and boxes == _drawn_field_boxes:
		return
	_drawn_field_count = count
	_drawn_field_rows = rows
	_drawn_field_boxes = boxes
	for material: ShaderMaterial in [_material, _outline_material]:
		if material != null:
			material.set_shader_parameter("body_field_count", count)
			material.set_shader_parameter("body_field_rows", rows)
			material.set_shader_parameter("body_field_box", boxes)
			material.set_shader_parameter("body_field_scale", scales)


func pack_actor_data_into(
	dst: PackedFloat32Array,
	base: int,
	col_offset: int,
	col_count: int,
	grid_slot: int,
	frame_index: int,
	actor_index: int,
	sim_paused: bool,
	carried: float = 0.0
) -> void:
	var curr_xf := global_transform
	var inv_xf := curr_xf.affine_inverse()
	var prev_xf := _prev_global_transform if _has_prev_transform else curr_xf

	_write_mat4_col_major(dst, base + 0, curr_xf)
	_write_mat4_col_major(dst, base + 16, inv_xf)
	_write_mat4_col_major(dst, base + 32, prev_xf)

	# Determine LOD-tiered physics cadence & substeps
	var tier := clampi(_current_lod_tier, 0, 3)
	var substeps := profile.lod_sim_substeps[tier] if tier < profile.lod_sim_substeps.size() else profile.base_substeps
	substeps = mini(substeps, profile.base_substeps)
	var interval := profile.lod_sim_intervals[tier] if tier < profile.lod_sim_intervals.size() else 1
	interval = maxi(interval, 1)
	var skip_frame := sim_paused or ((frame_index + actor_index) % interval != 0)
	var dt_scale := float(interval)

	var flags := 1 if is_visible_in_tree() else 0
	if _needs_sim_reset:
		flags |= 2
		skip_frame = false
		_needs_sim_reset = false
	if grid_slot >= 0 and not skip_frame:
		flags |= 4
	if skip_frame:
		flags |= 8

	# physics_a
	dst[base + 48] = profile.gravity_scale
	dst[base + 49] = profile.velocity_damping
	dst[base + 50] = profile.global_shape_stiffness
	dst[base + 51] = profile.global_shape_range
	# physics_b
	dst[base + 52] = profile.local_shape_stiffness
	dst[base + 53] = profile.dftl_damping
	var follow := _compute_inertia_follow(curr_xf, prev_xf, skip_frame).lerp(Vector2.ONE, carried)
	dst[base + 54] = follow.x # rigid follow fraction of head translation this frame
	dst[base + 55] = follow.y # rigid follow fraction of head rotation this frame
	# physics_c
	dst[base + 56] = profile.volume_preservation
	dst[base + 57] = profile.inter_strand_friction
	dst[base + 58] = profile.aero_drag_perpendicular
	dst[base + 59] = profile.aero_drag_parallel
	# physics_d
	dst[base + 60] = profile.collider_friction
	dst[base + 61] = float(maxi(substeps, 1))
	dst[base + 62] = float(maxi(profile.base_constraint_iterations, 1))
	dst[base + 63] = float(flags)

	# grid_bounds: center around head or lower-face beard volume!
	var grid_extent := StrandHairGenerator.get_density_grid_extent(profile)
	var base_center := StrandHairGenerator.get_density_grid_centre(profile)
	var grid_center := curr_xf * base_center
	dst[base + 64] = grid_center.x
	dst[base + 65] = grid_center.y
	dst[base + 66] = grid_center.z
	dst[base + 67] = float(StrandHairManager.GRID_DIM) / grid_extent

	# collider_info
	dst[base + 68] = float(col_offset)
	dst[base + 69] = float(col_count)
	dst[base + 70] = float(grid_slot)
	dst[base + 71] = dt_scale

	# wind_override
	dst[base + 72] = extra_wind_velocity.x
	dst[base + 73] = extra_wind_velocity.y
	dst[base + 74] = extra_wind_velocity.z
	dst[base + 75] = wind_scale
	dst[base + 76] = profile.gravity_preload

	_prev_global_transform = curr_xf
	_has_prev_transform = true


## Per-actor inertia transfer for this frame -> (linear_follow, angular_follow).
## Baseline follow = local-space simulation (how much of the head's motion hair does not feel); on top, a
## Shock term ramps toward vsp_coefficient when head acceleration spikes and decays
## smoothly over ~0.15 s to avoid popping, computed once per actor so neighbouring
## strands never disagree (the old GPU version keyed it off each root's speed).
func _compute_inertia_follow(curr_xf: Transform3D, prev_xf: Transform3D, skip_frame: bool) -> Vector2:
	var dt := get_process_delta_time()
	if dt <= 1e-5 or not _has_prev_transform:
		return Vector2(profile.inertia_follow_linear, profile.inertia_follow_angular)
	var lin_v := (curr_xf.origin - prev_xf.origin) / dt
	var d_basis := curr_xf.basis.orthonormalized() * prev_xf.basis.orthonormalized().inverse()
	var dq := d_basis.get_rotation_quaternion()
	var ang_v := Vector3.ZERO
	var angle := dq.get_angle()
	if angle > 1e-5:
		ang_v = dq.get_axis().normalized() * (angle / dt)
	if not _has_motion_history:
		_prev_lin_vel = lin_v
		_prev_ang_vel = ang_v
		_has_motion_history = true
	# Low-pass the head velocity with a fixed time constant before differencing: raw frame differences of
	# a velocity kink (footfall, snap) grow with fps, which made the shock term fire harder at 144 than 30.
	var k := 1.0 - exp(-dt / 0.03)
	var lin_s := _prev_lin_vel.lerp(lin_v, k)
	var ang_s := _prev_ang_vel.lerp(ang_v, k)
	var lin_a := (lin_s - _prev_lin_vel).length() / dt
	var ang_a := (ang_s - _prev_ang_vel).length() / dt
	_prev_lin_vel = lin_s
	_prev_ang_vel = ang_s
	# Express rotation as linear acceleration at the hair's mid radius (angular + centripetal)
	var hair_r := profile.strand_length * 0.5 + 0.08
	var accel_eq := maxf(lin_a, maxf(ang_a * hair_r, ang_s.length_squared() * hair_r))
	var thr := maxf(profile.vsp_accel_threshold, 1.0)
	var shock_target := smoothstep(thr * 0.5, thr * 1.6, accel_eq)
	_shock = maxf(shock_target, _shock * exp(-dt / 0.15))
	if skip_frame:
		_shock = maxf(_shock, shock_target)
	var vsp := clampf(profile.vsp_coefficient, 0.0, 0.92)
	return Vector2(
		clampf(lerpf(profile.inertia_follow_linear, maxf(vsp, profile.inertia_follow_linear), _shock), 0.0, 0.92),
		clampf(lerpf(profile.inertia_follow_angular, maxf(vsp, profile.inertia_follow_angular), _shock), 0.0, 0.92)
	)


func get_stats() -> Dictionary:
	var tris_per_seg := 12 if (profile != null and profile.stylized_chunk_mode) else 2
	return {
		"guide_strands": groom_data.guide_count if groom_data else 0,
		"total_strands": groom_data.render_strand_count if groom_data else 0,
		"visible_strands": _current_visible_strands,
		"segments": _current_segments,
		"triangles": _current_visible_strands * _current_segments * tris_per_seg,
		"lod_tier": _current_lod_tier,
		"distance": _camera_distance,
		"uses_density_grid": _assigned_grid_slot >= 0,
	}


# ==============================================================================
# INTERNAL HELPERS
# ==============================================================================
func _ensure_render_nodes() -> void:
	if _cached_hair_shader == null:
		var shader_path := (get_script() as Script).resource_path.get_base_dir() + "/shaders/hair_strand.gdshader"
		_cached_hair_shader = load(shader_path)
	if _cached_outline_shader == null:
		var oshader_path := (get_script() as Script).resource_path.get_base_dir() + "/shaders/hair_stylized_outline.gdshader"
		_cached_outline_shader = load(oshader_path)

	if _material == null:
		_material = ShaderMaterial.new()
		_material.shader = _cached_hair_shader
	if _outline_material == null:
		_outline_material = ShaderMaterial.new()
		_outline_material.shader = _cached_outline_shader

	if _multi_mesh == null:
		_multi_mesh = MultiMesh.new()
		_multi_mesh.transform_format = MultiMesh.TRANSFORM_3D
		_multi_mesh.use_colors = false
		_multi_mesh.use_custom_data = false

	if _multi_mesh_inst == null:
		_multi_mesh_inst = MultiMeshInstance3D.new()
		_multi_mesh_inst.name = "_StrandHairMultiMesh"
		_multi_mesh_inst.multimesh = _multi_mesh
		_multi_mesh_inst.material_override = _material
		_multi_mesh_inst.cast_shadow = (
			GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadows
			else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		)
		add_child(_multi_mesh_inst, false, Node.INTERNAL_MODE_FRONT)

	if _scalp_cap_mesh == null:
		_scalp_cap_mesh = MeshInstance3D.new()
		_scalp_cap_mesh.name = "_ScalpUnderCap"
		_scalp_cap_mat = StandardMaterial3D.new()
		_scalp_cap_mat.roughness = 1.0
		_scalp_cap_mat.metallic_specular = 0.1
		_scalp_cap_mat.metallic = 0.0
		_scalp_cap_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_HASH
		_scalp_cap_mat.vertex_color_use_as_albedo = true
		_scalp_cap_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		_scalp_cap_mesh.material_override = _scalp_cap_mat
		_scalp_cap_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_scalp_cap_mesh, false, Node.INTERNAL_MODE_FRONT)

	if _hair_ties_root == null:
		_hair_ties_root = Node3D.new()
		_hair_ties_root.name = "_HairTies"
		add_child(_hair_ties_root, false, Node.INTERNAL_MODE_FRONT)

	if _cached_guide_debug_shader == null:
		var gshader_path := (get_script() as Script).resource_path.get_base_dir() + "/shaders/hair_guide_debug.gdshader"
		_cached_guide_debug_shader = load(gshader_path)

	if _guide_debug_mat == null:
		_guide_debug_mat = ShaderMaterial.new()
		_guide_debug_mat.shader = _cached_guide_debug_shader
		_guide_debug_mat.set_shader_parameter("guide_slot_rows", _guide_slot_rows)

	if _guide_debug_mm == null:
		_guide_debug_mm = MultiMesh.new()
		_guide_debug_mm.transform_format = MultiMesh.TRANSFORM_3D
		_guide_debug_mm.mesh = _get_or_create_ribbon_mesh(15)

	if _guide_debug_mmi == null:
		_guide_debug_mmi = MultiMeshInstance3D.new()
		_guide_debug_mmi.name = "_GuideDebugOverlay"
		_guide_debug_mmi.multimesh = _guide_debug_mm
		_guide_debug_mmi.material_override = _guide_debug_mat
		_guide_debug_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_guide_debug_mmi.visible = show_guide_strands
		add_child(_guide_debug_mmi, false, Node.INTERNAL_MODE_FRONT)

	if _grid_debug_mesh == null:
		_grid_debug_mesh = MeshInstance3D.new()
		_grid_debug_mesh.name = "_EulerianGridDebug"
		var gmat := StandardMaterial3D.new()
		gmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		gmat.albedo_color = Color(0.18, 0.92, 0.95, 0.72)
		gmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_grid_debug_mesh.material_override = gmat
		_grid_debug_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_grid_debug_mesh.visible = show_eulerian_grid
		add_child(_grid_debug_mesh, false, Node.INTERNAL_MODE_FRONT)


func _update_debug_overlays() -> void:
	if groom_data == null or profile == null:
		return
	if _guide_debug_mm != null:
		var gc := groom_data.guide_count
		_guide_debug_mm.instance_count = gc
		_guide_debug_mm.visible_instance_count = gc
		_guide_debug_mm.buffer = _identity_transforms(gc)
		_guide_debug_mmi.custom_aabb = groom_data.local_aabb

	if _grid_debug_mesh != null:
		# Build crisp wireframe cube + subdivided 4x4x4 grid lines representing the 16^3 Eulerian volume
		var grid_extent := StrandHairGenerator.get_density_grid_extent(profile)
		var center_local := (profile.face_center + Vector3(0.0, -profile.strand_length * 0.35, 0.03)) if profile.is_facial_hair else (profile.scalp_center + Vector3(0.0, -profile.strand_length * 0.28, -0.02))
		var half := grid_extent * 0.5
		var im := ImmediateMesh.new()
		im.surface_begin(Mesh.PRIMITIVE_LINES)
		var divs := 4
		for a in range(divs + 1):
			var fa := -half + grid_extent * (float(a) / float(divs))
			for b in range(divs + 1):
				var fb := -half + grid_extent * (float(b) / float(divs))
				var on_outer := (a == 0 or a == divs or b == 0 or b == divs)
				if not on_outer:
					continue
				im.surface_add_vertex(center_local + Vector3(-half, fa, fb))
				im.surface_add_vertex(center_local + Vector3(half, fa, fb))
				im.surface_add_vertex(center_local + Vector3(fa, -half, fb))
				im.surface_add_vertex(center_local + Vector3(fa, half, fb))
				im.surface_add_vertex(center_local + Vector3(fa, fb, -half))
				im.surface_add_vertex(center_local + Vector3(fa, fb, half))
		im.surface_end()
		_grid_debug_mesh.mesh = im


func _update_hair_ties() -> void:
	if _hair_ties_root == null or profile == null:
		return
	for ch in _hair_ties_root.get_children():
		ch.queue_free()

	var anchors := profile.get_hair_tie_anchors()
	if anchors.is_empty():
		return

	for a in anchors:
		var anchor: Vector3 = a.position
		if _cover != null and _cover.at((anchor - _cover.center).normalized()).x < INF:
			continue # The headwear pushes the tail off its tie.
		var tie_mat := StandardMaterial3D.new()
		tie_mat.albedo_color = a.get("color", Color(0.11, 0.11, 0.14))
		tie_mat.roughness = 0.42 if a.has("color") else 0.72
		tie_mat.metallic = 0.18 if a.has("color") else 0.05
		var mi := MeshInstance3D.new()
		var tm := TorusMesh.new()
		var r: float = a.radius
		tm.inner_radius = r * 0.68
		tm.outer_radius = r * 1.18
		tm.rings = 20
		tm.ring_segments = 14
		mi.mesh = tm
		mi.material_override = tie_mat
		mi.position = a.position
		var axis: Vector3 = (a.axis as Vector3).normalized()
		# Torus hole axis is +Y; orient +Y along the hair-tie exit axis!
		var up_q := StrandHairGenerator._quat_from_two_vectors(Vector3.UP, axis)
		mi.basis = Basis(up_q)
		_hair_ties_root.add_child(mi)


func _update_scalp_cap() -> void:
	if _scalp_cap_mesh == null or profile == null:
		return
	_scalp_cap_mesh.visible = scalp_cap_enabled
	# Below short hair the skin shows, and noise from alpha hashing would too.
	var tint := groom_data != null and groom_data.undercoat_mesh != null
	_scalp_cap_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA if tint else BaseMaterial3D.TRANSPARENCY_ALPHA_HASH
	if tint:
		_scalp_cap_mesh.mesh = groom_data.undercoat_mesh
		return
	if not scalp_cap_enabled or profile.is_facial_hair:
		_scalp_cap_mesh.mesh = null
		return
	# Smooth feathered hairline scalp under-cap (alpha-hashed per-vertex SDF -> zero stair-stepping!)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rings := 32
	var segs := 48
	for r in range(rings):
		var phi0 := lerpf(0.01, PI * 0.74, float(r) / float(rings))
		var phi1 := lerpf(0.01, PI * 0.74, float(r + 1) / float(rings))
		for s in range(segs):
			var th0 := TAU * float(s) / float(segs)
			var th1 := TAU * float(s + 1) / float(segs)
			var d00 := Vector3(sin(phi0) * cos(th0), cos(phi0), sin(phi0) * sin(th0))
			var d10 := Vector3(sin(phi1) * cos(th0), cos(phi1), sin(phi1) * sin(th0))
			var d11 := Vector3(sin(phi1) * cos(th1), cos(phi1), sin(phi1) * sin(th1))
			var d01 := Vector3(sin(phi0) * cos(th1), cos(phi0), sin(phi0) * sin(th1))
			var a00 := _eval_scalp_cap_alpha(d00)
			var a10 := _eval_scalp_cap_alpha(d10)
			var a11 := _eval_scalp_cap_alpha(d11)
			var a01 := _eval_scalp_cap_alpha(d01)
			if maxf(maxf(a00, a10), maxf(a11, a01)) <= 0.01:
				continue
			# Between the skin and the roots (1.2 mm): it only fills gaps and must never cover hair.
			var p00 := profile.sample_scalp_surface_point(d00, 0.0006)
			var p10 := profile.sample_scalp_surface_point(d10, 0.0006)
			var p11 := profile.sample_scalp_surface_point(d11, 0.0006)
			var p01 := profile.sample_scalp_surface_point(d01, 0.0006)
			st.set_color(Color(1, 1, 1, a00)); st.set_normal(d00); st.add_vertex(p00)
			st.set_color(Color(1, 1, 1, a11)); st.set_normal(d11); st.add_vertex(p11)
			st.set_color(Color(1, 1, 1, a01)); st.set_normal(d01); st.add_vertex(p01)
			st.set_color(Color(1, 1, 1, a00)); st.set_normal(d00); st.add_vertex(p00)
			st.set_color(Color(1, 1, 1, a10)); st.set_normal(d10); st.add_vertex(p10)
			st.set_color(Color(1, 1, 1, a11)); st.set_normal(d11); st.add_vertex(p11)
	_scalp_cap_mesh.mesh = st.commit()


static func _eval_scalp_cap_alpha(d: Vector3) -> float:
	var ax := absf(d.x)
	var min_y: float
	if d.z > 0.0:
		var forehead_base := 0.21
		var temple_arch := 0.11 * smoothstep(0.22, 0.62, ax)
		var widows_peak := -0.035 * exp(-pow(ax * 4.5, 2.0))
		var sideburn_boost := 0.28 * exp(-pow((ax - 0.85) / 0.16, 2.0)) * (1.0 - smoothstep(0.0, 0.58, d.z))
		min_y = forehead_base + temple_arch + widows_peak - sideburn_boost
	else:
		var ear_cutout := 0.13 * smoothstep(0.58, 0.90, ax) * smoothstep(-0.52, -0.02, d.z)
		var nape_base := -0.52
		min_y = nape_base + 0.12 * smoothstep(0.26, 0.78, ax) + ear_cutout
	return smoothstep(min_y, min_y + 0.09, d.y)


func _ensure_colliders() -> void:
	if not auto_create_default_colliders:
		return
	if not _gather_active_colliders().is_empty():
		return
	_default_colliders_root = Node3D.new()
	_default_colliders_root.name = "_DefaultHeadColliders"
	add_child(_default_colliders_root, false, Node.INTERNAL_MODE_FRONT)

	if profile.body_field != null:
		var body := StrandHairCollider.new()
		body.name = "Body"
		body.shape_type = StrandHairCollider.ShapeType.FIELD
		body.field = profile.body_field
		_default_colliders_root.add_child(body)
		return

	# 1. Anatomical Cranium Ellipsoid
	var skull := StrandHairCollider.new()
	skull.name = "SkullEllipsoid"
	skull.shape_type = StrandHairCollider.ShapeType.ELLIPSOID
	skull.position = profile.scalp_center + Vector3(0.0, -0.008, 0.005)
	skull.ellipsoid_radii = profile.scalp_radii + Vector3(0.005, 0.006, 0.006)
	skull.margin = 0.003
	_default_colliders_root.add_child(skull)

	# 2. Face / Jaw Sphere (keeps hair framing face instead of clipping nose/cheeks)
	var jaw := StrandHairCollider.new()
	jaw.name = "FaceJawSphere"
	jaw.shape_type = StrandHairCollider.ShapeType.SPHERE
	jaw.position = profile.scalp_center + Vector3(0.0, -0.068, 0.044)
	jaw.radius = 0.064
	jaw.margin = 0.004
	_default_colliders_root.add_child(jaw)

	# 2b. Face Ellipsoid (brow -> nose -> lips) so front locks can't swing through the nose
	var face := StrandHairCollider.new()
	face.name = "FaceEllipsoid"
	face.shape_type = StrandHairCollider.ShapeType.ELLIPSOID
	face.position = profile.scalp_center + Vector3(0.0, -0.050, 0.030)
	face.ellipsoid_radii = Vector3(profile.scalp_radii.x * 0.90, profile.scalp_radii.y * 0.93, profile.scalp_radii.z * 0.80)
	face.margin = 0.003
	_default_colliders_root.add_child(face)

	# 3. Neck Capsule
	var neck := StrandHairCollider.new()
	neck.name = "NeckCapsule"
	neck.shape_type = StrandHairCollider.ShapeType.CAPSULE
	neck.position = profile.scalp_center + Vector3(0.0, -0.155, -0.012)
	neck.radius = 0.056
	neck.radius_b = 0.052
	neck.height = 0.11
	_default_colliders_root.add_child(neck)


func _gather_active_colliders() -> Array[StrandHairCollider]:
	var result: Array[StrandHairCollider] = []
	for c in colliders:
		if is_instance_valid(c) and c.enabled:
			result.append(c)
	for child in get_children(true):
		if child is StrandHairCollider and (child as StrandHairCollider).enabled and not result.has(child):
			result.append(child as StrandHairCollider)
	if _default_colliders_root != null and is_instance_valid(_default_colliders_root):
		for child in _default_colliders_root.get_children():
			if child is StrandHairCollider and (child as StrandHairCollider).enabled and not result.has(child):
				result.append(child as StrandHairCollider)
	return result


func _get_lod_ratio(tier: int) -> float:
	if profile.lod_strand_ratios.is_empty():
		return 1.0
	return profile.lod_strand_ratios[clampi(tier, 0, profile.lod_strand_ratios.size() - 1)]


func _get_lod_width(tier: int) -> float:
	if profile.lod_width_scales.is_empty():
		return 1.0
	return profile.lod_width_scales[clampi(tier, 0, profile.lod_width_scales.size() - 1)]


func _get_lod_segments(tier: int) -> int:
	if profile.lod_segment_counts.is_empty():
		return 16
	return maxi(profile.lod_segment_counts[clampi(tier, 0, profile.lod_segment_counts.size() - 1)], 3)


func _sync_outline_next_pass() -> void:
	if _material == null:
		return
	var want_outline := (
		profile != null
		and profile.stylized_enabled
		and profile.stylized_chunk_mode
		and profile.stylized_outline_width > 0.0001
		and debug_shader_mode == 0
	)
	_material.next_pass = _outline_material if want_outline else null


func _get_template_mesh(segments: int) -> ArrayMesh:
	if profile != null and profile.stylized_chunk_mode:
		return _get_or_create_stylized_chunk_mesh(segments)
	return _get_or_create_ribbon_mesh(segments)


## Builds & caches a 6-sided sculpted almond/diamond 3D anime chunk tube mesh.
## UV = (cross_x, t), UV2 = (cross_z, across_u) with verified outward CW front-face winding!
static func _get_or_create_stylized_chunk_mesh(segments: int) -> ArrayMesh:
	if _chunk_mesh_cache.has(segments):
		return _chunk_mesh_cache[segments] as ArrayMesh

	# 6-point sculpted anime blade cross-section: front ridge -> right shoulder -> right edge -> back -> left edge -> left shoulder
	const RING_N := 6
	const CROSS_X := [0.0, 0.68, 1.0, 0.0, -1.0, -0.68]
	const CROSS_Z := [1.0, 0.58, 0.0, -0.78, 0.0, 0.58]
	const ACROSS_U := [0.50, 0.78, 1.00, 0.50, 0.00, 0.22]

	var rows := segments + 1
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var uv2s := PackedVector2Array()
	var indices := PackedInt32Array()

	verts.resize(rows * RING_N)
	uvs.resize(rows * RING_N)
	uv2s.resize(rows * RING_N)
	indices.resize(segments * RING_N * 6)

	for r in range(rows):
		var t := float(r) / float(segments)
		var row_base := r * RING_N
		for k in range(RING_N):
			verts[row_base + k] = Vector3(CROSS_X[k] * 0.02, -t * 0.3, CROSS_Z[k] * 0.01)
			uvs[row_base + k] = Vector2(CROSS_X[k], t)
			uv2s[row_base + k] = Vector2(CROSS_Z[k], ACROSS_U[k])

	var idx := 0
	for s in range(segments):
		var r0 := s * RING_N
		var r1 := (s + 1) * RING_N
		for k in range(RING_N):
			var k1 := (k + 1) % RING_N
			var a0 := r0 + k
			var a1 := r0 + k1
			var b0 := r1 + k
			var b1 := r1 + k1
			# Verified Godot CW outward front-face winding!
			indices[idx + 0] = a0
			indices[idx + 1] = b0
			indices[idx + 2] = a1
			indices[idx + 3] = a1
			indices[idx + 4] = b0
			indices[idx + 5] = b1
			idx += 6

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_TEX_UV2] = uv2s
	arrays[Mesh.ARRAY_INDEX] = indices

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.custom_aabb = AABB(Vector3(-0.7, -0.8, -0.7), Vector3(1.4, 1.4, 1.4))
	_chunk_mesh_cache[segments] = mesh
	return mesh


## Builds & caches a static unit ribbon mesh with UV.y = t in [0..1], UV.x = side in {-1, +1}.
static func _get_or_create_ribbon_mesh(segments: int) -> ArrayMesh:
	if _ribbon_mesh_cache.has(segments):
		return _ribbon_mesh_cache[segments] as ArrayMesh

	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()

	var rows := segments + 1
	verts.resize(rows * 2)
	uvs.resize(rows * 2)
	indices.resize(segments * 6)

	for r in range(rows):
		var t := float(r) / float(segments)
		var v0 := r * 2
		verts[v0 + 0] = Vector3(-0.002, -t * 0.3, 0.0)
		verts[v0 + 1] = Vector3(0.002, -t * 0.3, 0.0)
		uvs[v0 + 0] = Vector2(-1.0, t)
		uvs[v0 + 1] = Vector2(1.0, t)

	for s in range(segments):
		var a := s * 2
		var b := a + 1
		var c := a + 2
		var d := a + 3
		var idx := s * 6
		indices[idx + 0] = a
		indices[idx + 1] = b
		indices[idx + 2] = c
		indices[idx + 3] = b
		indices[idx + 4] = d
		indices[idx + 5] = c

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.custom_aabb = AABB(Vector3(-0.5, -0.7, -0.5), Vector3(1.0, 1.0, 1.0))
	_ribbon_mesh_cache[segments] = mesh
	return mesh


## Transforms of a MultiMesh whose instances all sit at the origin. The shader places the strands.
static func _identity_transforms(count: int) -> PackedFloat32Array:
	if _identity_cache.size() < count * 12:
		if _identity_cache.is_empty():
			_identity_cache = PackedFloat32Array([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0])
		while _identity_cache.size() < count * 12:
			_identity_cache.append_array(_identity_cache.duplicate())
	return _identity_cache.slice(0, count * 12)


static func _empty_rows(count: int) -> PackedVector4Array:
	var rows := PackedVector4Array()
	rows.resize(count)
	return rows


static func _write_mat4_col_major(dst: PackedFloat32Array, offset: int, xf: Transform3D) -> void:
	# Column 0 (basis.x)
	dst[offset + 0] = xf.basis.x.x
	dst[offset + 1] = xf.basis.x.y
	dst[offset + 2] = xf.basis.x.z
	dst[offset + 3] = 0.0
	# Column 1 (basis.y)
	dst[offset + 4] = xf.basis.y.x
	dst[offset + 5] = xf.basis.y.y
	dst[offset + 6] = xf.basis.y.z
	dst[offset + 7] = 0.0
	# Column 2 (basis.z)
	dst[offset + 8] = xf.basis.z.x
	dst[offset + 9] = xf.basis.z.y
	dst[offset + 10] = xf.basis.z.z
	dst[offset + 11] = 0.0
	# Column 3 (origin)
	dst[offset + 12] = xf.origin.x
	dst[offset + 13] = xf.origin.y
	dst[offset + 14] = xf.origin.z
	dst[offset + 15] = 1.0
