class_name StrandHairManager
extends Node
## Batched Multi-Actor GPU Strand Hair Simulation Server.
## Simulates all registered StrandHairGroom actors in a single Vulkan compute submission
## per frame and outputs simulated guide control vertices directly into shared Texture2DRD
## atlases (zero CPU readback!).
##
## Zero autoload required: StrandHairGroom automatically discovers or creates a shared
## StrandHairManager in the active SceneTree.

const CVS_PER_STRAND: int = 16
const ATLAS_GUIDES_PER_ROW: int = 16
const ATLAS_WIDTH: int = 256 # 16 guides x 16 CVs per row -> scales cleanly to 500+ NPCs!
const GRID_DIM: int = 16
const CELLS_PER_GRID: int = 4096
const MAX_GRID_SLOTS: int = 8
const ACTOR_STRIDE_FLOATS: int = 80
const COLLIDER_STRIDE_FLOATS: int = 40
const MAX_COLLIDERS_PER_ACTOR: int = 12
const MAX_GLOBAL_COLLIDERS: int = 16
const GLOBAL_PARAMS_FLOATS: int = 80 # 4*4 + 16*4
const MAX_STEP_SECONDS: float = 0.04
const MAX_ATLAS_LAYERS: int = 2048 # limit of 3D textures that every desktop GPU supports

@export_group("Global Wind Field")
@export var wind_direction: Vector3 = Vector3(1.0, 0.06, 0.25)
@export_range(0.0, 25.0, 0.1) var wind_speed: float = 2.4
@export_range(0.0, 8.0, 0.1) var turbulence_strength: float = 1.65
@export_range(0.2, 10.0, 0.1) var turbulence_frequency: float = 2.6
@export_range(0.0, 2.5, 0.05) var gust_strength: float = 0.65
@export_range(0.1, 6.0, 0.05) var gust_frequency: float = 1.15

## When a shared "wind_provider" (e.g. the weather module's GlobalWindField) is in the scene,
## each actor feels provider.sample_wind() at its head instead of wind_direction/wind_speed,
## and the hair-local gust wave is turned off (the provider's gusts already include it).
## The local turbulence above still adds per-lock flutter on top.
@export var use_shared_wind: bool = true
@export_range(0.0, 3.0, 0.05) var shared_wind_scale: float = 1.0

@export_group("Simulation Control")
@export var simulation_paused: bool = false
@export_range(0.0, 2.0, 0.05) var time_scale: float = 1.0

var _grooms: Array[StrandHairGroom] = []
var _buffers_dirty: bool = false
var _sim_time: float = 0.0
var _last_delta: float = 0.0
var _frame_index: int = 0
var _total_guides: int = 0
var _gpu_ready: bool = false
var _is_shutting_down: bool = false

# Shared Texture2DRD wrappers bound to every groom's ShaderMaterial
var guide_pos_texture_rd: Texture2DRD = Texture2DRD.new()
var guide_frame_texture_rd: Texture2DRD = Texture2DRD.new()

# RenderingDevice handles (created & mutated exclusively on the render thread!)
var _rd: RenderingDevice
var _clear_shader: RID
var _clear_pipeline: RID
var _clear_uset: RID

var _splat_shader: RID
var _splat_pipeline: RID
var _splat_uset: RID

var _sim_shader: RID
var _sim_pipeline: RID
var _sim_uset: RID

var _curr_pos_buf: RID
var _prev_pos_buf: RID
var _rest_local_buf: RID
var _local_dir_buf: RID
var _guide_meta_buf: RID
var _actor_buf: RID
var _collider_buf: RID
var _grid_buf: RID
var _global_params_buf: RID

var _guide_pos_tex_rid: RID
var _guide_frame_tex_rid: RID
var _allocated_guides: int = 0
var _allocated_actors: int = 0
var _allocated_colliders: int = 0
# instance_id -> [groom_data_version, guide_offset, guide_count] of the currently allocated layout.
# Lets a rebuild (another NPC spawning / changing style) keep every unchanged groom's live
# simulation state instead of snapping all hair in the scene back to its rest pose.
## Distance fields of all bodies stacked along z, shared by the solver and the hair shader.
var field_atlas_rd: Texture3DRD = Texture3DRD.new()
var _field_layers: Dictionary[StrandHairBodyField, int] = {}
var _field_atlas_rid: RID
var _field_sampler: RID

var _groom_layout: Dictionary = {}
# Rows per position-atlas slot. The position atlas holds 2 slots (even/odd frame) so render
# shaders can rebuild LAST frame's hair in Godot's motion-vector pass (fixes TAA smearing).
var _atlas_slot_rows: int = 0

static var _active_instance: StrandHairManager = null


## Helper for drop-in portability: finds or spawns a shared manager without needing an autoload.
static func get_or_create(tree: SceneTree) -> StrandHairManager:
	if tree == null:
		return null
	if _active_instance != null and is_instance_valid(_active_instance) and not _active_instance.is_queued_for_deletion():
		return _active_instance
	var existing := tree.get_first_node_in_group("strand_hair_manager")
	if existing is StrandHairManager:
		_active_instance = existing as StrandHairManager
		return _active_instance
	var mgr := StrandHairManager.new()
	mgr.name = "StrandHairManager"
	_active_instance = mgr
	var host: Node = tree.current_scene if tree.current_scene != null else tree.root
	host.call_deferred("add_child", mgr)
	return mgr


func _enter_tree() -> void:
	add_to_group("strand_hair_manager")
	_active_instance = self


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		push_error("StrandHairManager: RenderingDevice unavailable (Forward+ / Vulkan required).")
		return
	RenderingServer.call_on_render_thread(_init_pipelines_rt.bind(
			_load_spirv("hair_grid_clear.glsl"), _load_spirv("hair_grid_splat.glsl"), _load_spirv("hair_simulate.glsl")))


func _exit_tree() -> void:
	if _active_instance == self:
		_active_instance = null
	_is_shutting_down = true
	guide_pos_texture_rd.texture_rd_rid = RID()
	guide_frame_texture_rd.texture_rd_rid = RID()
	if _rd != null:
		RenderingServer.call_on_render_thread(_cleanup_rt)


func register_groom(groom: StrandHairGroom) -> void:
	if groom == null or _grooms.has(groom):
		return
	_grooms.append(groom)
	_buffers_dirty = true


func unregister_groom(groom: StrandHairGroom) -> void:
	var idx := _grooms.find(groom)
	if idx >= 0:
		_grooms.remove_at(idx)
		_buffers_dirty = true


func mark_groom_dirty() -> void:
	_buffers_dirty = true


func get_aggregate_stats() -> Dictionary:
	var total_render_strands := 0
	var total_triangles := 0
	var lod_counts := [0, 0, 0, 0]
	var active_grids := 0
	for g in _grooms:
		if not is_instance_valid(g) or not g.is_visible_in_tree():
			continue
		var st := g.get_stats()
		total_render_strands += st.visible_strands
		total_triangles += st.triangles
		var tier: int = clampi(st.lod_tier, 0, 3)
		lod_counts[tier] += 1
		if st.uses_density_grid:
			active_grids += 1
	return {
		"actors": _grooms.size(),
		"guide_strands": _total_guides,
		"render_strands": total_render_strands,
		"triangles": total_triangles,
		"lod_counts": lod_counts,
		"active_grids": active_grids,
	}


func _process(delta: float) -> void:
	if Engine.is_editor_hint() or _rd == null or _is_shutting_down:
		return

	# Clean any freed groom references
	for i in range(_grooms.size() - 1, -1, -1):
		if not is_instance_valid(_grooms[i]):
			_grooms.remove_at(i)
			_buffers_dirty = true

	if _grooms.is_empty():
		return

	if _buffers_dirty:
		_rebuild_batched_buffers()
		_buffers_dirty = false

	if _total_guides <= 0:
		return

	_frame_index += 1
	# One step covers at most MAX_STEP_SECONDS. When a frame took longer, the head has moved further than the hair can
	# follow in that step, which would fling it about, so hair is carried along with the head for the rest of the time.
	# Characters may move before or after this node, so a long frame can show up in the movement one frame later.
	var elapsed: float = maxf(delta, _last_delta)
	var carried: float = 1.0 - minf(delta, MAX_STEP_SECONDS) / elapsed if elapsed > MAX_STEP_SECONDS else 0.0
	_last_delta = delta
	var sim_dt := 0.0 if simulation_paused else clampf(delta * time_scale, 0.001, MAX_STEP_SECONDS)
	if not simulation_paused:
		_sim_time += sim_dt

	# Assign Eulerian 3D density grid slots to the closest high-LOD actors (up to MAX_GRID_SLOTS)
	var grid_candidates: Array = []
	for i in range(_grooms.size()):
		var g := _grooms[i]
		g.update_lod_state()
		if g.wants_density_grid():
			grid_candidates.append([g.get_camera_distance(), i])
	grid_candidates.sort_custom(func(a, b): return a[0] < b[0])

	var actor_grid_slots := PackedInt32Array()
	actor_grid_slots.resize(_grooms.size())
	actor_grid_slots.fill(-1)
	var active_grid_slots := mini(grid_candidates.size(), MAX_GRID_SLOTS)
	for s in range(active_grid_slots):
		actor_grid_slots[grid_candidates[s][1]] = s

	# Pack per-frame ActorData & ColliderData SSBO snapshots (per-actor + global hand/prop interactors!)
	var actor_floats := PackedFloat32Array()
	actor_floats.resize(maxi(_grooms.size(), 1) * ACTOR_STRIDE_FLOATS)
	var global_col_offset := _grooms.size() * MAX_COLLIDERS_PER_ACTOR
	var total_col_slots := maxi(global_col_offset + MAX_GLOBAL_COLLIDERS, 1)
	var collider_floats := PackedFloat32Array()
	collider_floats.resize(total_col_slots * COLLIDER_STRIDE_FLOATS)

	var interactors := _gather_interactors()
	_update_field_atlas(interactors)
	for i: int in range(interactors.size()):
		interactors[i].pack_into(collider_floats, (global_col_offset + i) * COLLIDER_STRIDE_FLOATS, get_field_layer(interactors[i].field))

	var provider := _find_wind_provider()
	for a_idx in range(_grooms.size()):
		var groom := _grooms[a_idx]
		var slot := actor_grid_slots[a_idx]
		groom.set_assigned_grid_slot(slot)
		groom.set_motion_parity(_frame_index & 1)
		var col_offset := a_idx * MAX_COLLIDERS_PER_ACTOR
		var col_count := groom.pack_colliders_into(collider_floats, col_offset, MAX_COLLIDERS_PER_ACTOR, self)
		groom.update_drawn_fields(interactors, self, _frame_index & 1)
		groom.pack_actor_data_into(
			actor_floats,
			a_idx * ACTOR_STRIDE_FLOATS,
			col_offset,
			col_count,
			slot,
			_frame_index,
			a_idx,
			simulation_paused,
			carried
		)
		if provider != null:
			var w: Vector3 = provider.call("sample_wind", groom.global_position) * shared_wind_scale
			var wb := a_idx * ACTOR_STRIDE_FLOATS + 72
			actor_floats[wb] += w.x
			actor_floats[wb + 1] += w.y
			actor_floats[wb + 2] += w.z

	# Pack GlobalSimParams (wind + gusts + global collider info + localized wind zones)
	var global_floats := _pack_global_params(sim_dt, active_grid_slots, global_col_offset, interactors.size(), provider != null)

	var actor_bytes := actor_floats.to_byte_array()
	var collider_bytes := collider_floats.to_byte_array()
	var global_bytes := global_floats.to_byte_array()

	RenderingServer.call_on_render_thread(
		_step_simulation_rt.bind(
			actor_bytes,
			collider_bytes,
			global_bytes,
			_total_guides,
			active_grid_slots,
			simulation_paused
		)
	)


func _rebuild_batched_buffers() -> void:
	var total_guides := 0
	for g in _grooms:
		if g.groom_data != null:
			total_guides += g.groom_data.guide_count

	_total_guides = total_guides
	if total_guides <= 0:
		return

	var total_cvs := total_guides * CVS_PER_STRAND
	var init_curr := PackedFloat32Array()
	var init_prev := PackedFloat32Array()
	var init_rest := PackedFloat32Array()
	var init_ldir := PackedFloat32Array()
	var init_meta := PackedInt32Array()

	init_curr.resize(total_cvs * 4)
	init_prev.resize(total_cvs * 4)
	init_rest.resize(total_cvs * 4)
	init_ldir.resize(total_cvs * 4)
	init_meta.resize(total_guides * 4)

	var guide_cursor := 0
	var state_copies := PackedInt32Array() # (old_guide_offset, new_guide_offset, guide_count) triples
	var new_layout: Dictionary = {}
	for a_idx in range(_grooms.size()):
		var g := _grooms[a_idx]
		var gd := g.groom_data
		if gd == null or gd.guide_count <= 0:
			continue

		var g_count := gd.guide_count
		g.set_guide_row_offset(guide_cursor)
		var key := g.get_instance_id()
		var old_entry: Array = _groom_layout.get(key, [])
		if (
			_allocated_guides > 0
			and old_entry.size() == 3
			and int(old_entry[0]) == g.get_groom_data_version()
			and int(old_entry[2]) == g_count
		):
			state_copies.append_array(PackedInt32Array([int(old_entry[1]), guide_cursor, g_count]))
		else:
			g.request_sim_reset()
		new_layout[key] = [g.get_groom_data_version(), guide_cursor, g_count]
		var xform := g.global_transform

		for gi in range(g_count):
			var dst_g := guide_cursor + gi
			init_meta[dst_g * 4 + 0] = a_idx
			init_meta[dst_g * 4 + 1] = gd.guide_meta[gi * 4 + 1]
			init_meta[dst_g * 4 + 2] = gd.guide_meta[gi * 4 + 2]
			init_meta[dst_g * 4 + 3] = gd.guide_meta[gi * 4 + 3]

			for c in range(CVS_PER_STRAND):
				var src4 := (gi * CVS_PER_STRAND + c) * 4
				var dst4 := (dst_g * CVS_PER_STRAND + c) * 4
				var lp := Vector3(
					gd.rest_local_pos[src4 + 0],
					gd.rest_local_pos[src4 + 1],
					gd.rest_local_pos[src4 + 2]
				)
				var wp := xform * lp
				var pin_mask := gd.rest_local_pos[src4 + 3]
				var seg_len := gd.rest_seg_len[src4 + 3]

				init_curr[dst4 + 0] = wp.x
				init_curr[dst4 + 1] = wp.y
				init_curr[dst4 + 2] = wp.z
				init_curr[dst4 + 3] = 0.0 if pin_mask >= 0.99 else 1.0 + gd.rest_density[gi * CVS_PER_STRAND + c]

				init_prev[dst4 + 0] = wp.x
				init_prev[dst4 + 1] = wp.y
				init_prev[dst4 + 2] = wp.z
				init_prev[dst4 + 3] = seg_len

				init_rest[dst4 + 0] = lp.x
				init_rest[dst4 + 1] = lp.y
				init_rest[dst4 + 2] = lp.z
				init_rest[dst4 + 3] = pin_mask

				init_ldir[dst4 + 0] = gd.rest_local_dir[src4 + 0]
				init_ldir[dst4 + 1] = gd.rest_local_dir[src4 + 1]
				init_ldir[dst4 + 2] = gd.rest_local_dir[src4 + 2]
				init_ldir[dst4 + 3] = gd.rest_local_dir[src4 + 3]

		guide_cursor += g_count

	_groom_layout = new_layout
	var actor_cap := maxi(_grooms.size(), 1)
	var col_cap := maxi(actor_cap * MAX_COLLIDERS_PER_ACTOR + MAX_GLOBAL_COLLIDERS, 1)

	# Pad rest_bytes to match 256-wide atlas height (16 guides per row!), then duplicate it for
	# the second (odd-frame) slot of the double-buffered position atlas.
	var atlas_h := ceili(float(total_guides) / float(ATLAS_GUIDES_PER_ROW))
	var slot_bytes := init_rest.to_byte_array()
	var required_slot_bytes := ATLAS_WIDTH * atlas_h * 16 # RGBA32F = 16 bytes/px
	if slot_bytes.size() < required_slot_bytes:
		slot_bytes.resize(required_slot_bytes)
	var atlas_init_bytes := slot_bytes.duplicate()
	atlas_init_bytes.append_array(slot_bytes)
	_atlas_slot_rows = atlas_h
	for g in _grooms:
		g.set_guide_slot_rows(atlas_h)

	RenderingServer.call_on_render_thread(
		_rebuild_buffers_rt.bind(
			total_guides,
			actor_cap,
			col_cap,
			init_curr.to_byte_array(),
			init_prev.to_byte_array(),
			init_rest.to_byte_array(),
			init_ldir.to_byte_array(),
			init_meta.to_byte_array(),
			atlas_init_bytes,
			state_copies
		)
	)


func _gather_interactors() -> Array[StrandHairCollider]:
	var found: Array[StrandHairCollider] = []
	for node: Node in get_tree().get_nodes_in_group("strand_hair_global_colliders"):
		var collider := node as StrandHairCollider
		if collider != null and collider.is_usable() and collider.is_visible_in_tree():
			found.append(collider)
			if found.size() == MAX_GLOBAL_COLLIDERS:
				break
	return found


## First layer of a field in the atlas, 0 for colliders without one.
func get_field_layer(field: StrandHairBodyField) -> int:
	return _field_layers.get(field, 0)


## Rebuilds the atlas when a body appears that is not in it yet. Fields nobody uses any more are dropped then.
func _update_field_atlas(interactors: Array[StrandHairCollider]) -> void:
	var fields: Array[StrandHairBodyField] = []
	for collider: StrandHairCollider in interactors:
		if collider.field != null and not fields.has(collider.field):
			fields.append(collider.field)
	for groom: StrandHairGroom in _grooms:
		for collider: StrandHairCollider in groom.refresh_active_colliders():
			if collider.field != null and not fields.has(collider.field):
				fields.append(collider.field)
	var complete := true
	for field: StrandHairBodyField in fields:
		complete = complete and _field_layers.has(field)
	if complete:
		return
	_field_layers.clear()
	var extent := Vector3i.ONE
	var layers := 0
	for field: StrandHairBodyField in fields:
		_field_layers[field] = layers
		layers += field.size.z
		extent = extent.max(field.size)
	if layers > MAX_ATLAS_LAYERS:
		push_error("StrandHairManager: %d different body fields do not fit into one atlas. Bake them with larger cells." % fields.size())
	extent.z = clampi(layers, 1, MAX_ATLAS_LAYERS)
	RenderingServer.call_on_render_thread(_build_field_atlas_rt.bind(fields, extent))


## Soft link to the shared wind module: never references its class, so this folder runs alone.
func _find_wind_provider() -> Node:
	if not use_shared_wind or not is_inside_tree():
		return null
	var nodes := get_tree().get_nodes_in_group("wind_provider")
	if nodes.is_empty() or not is_instance_valid(nodes[0]) or not nodes[0].has_method("sample_wind"):
		return null
	return nodes[0]


func _pack_global_params(sim_dt: float, active_grid_slots: int, global_col_offset: int, global_col_count: int, shared_wind: bool = false) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(GLOBAL_PARAMS_FLOATS)
	var wdir := wind_direction.normalized() if wind_direction.length_squared() > 1e-6 else Vector3.RIGHT
	var wvel := Vector3.ZERO if shared_wind else wdir * wind_speed

	out[0] = sim_dt
	out[1] = _sim_time
	out[2] = float(_total_guides)
	out[3] = float(active_grid_slots)

	out[4] = wvel.x
	out[5] = wvel.y
	out[6] = wvel.z
	out[7] = turbulence_strength

	out[8] = turbulence_frequency
	out[9] = 0.0 if shared_wind else gust_strength
	out[10] = gust_frequency

	# global_collider_info vec4
	out[12] = float(global_col_offset)
	out[13] = float(global_col_count)
	out[14] = float((_frame_index & 1) * _atlas_slot_rows) # this frame's position-atlas slot row offset
	out[15] = 0.0

	var zones := get_tree().get_nodes_in_group("strand_hair_wind_zones")
	var z_count := 0
	for node in zones:
		if z_count >= 8:
			break
		if node is StrandHairWindZone and node.is_visible_in_tree():
			var packed := (node as StrandHairWindZone).pack_gpu_floats(_sim_time)
			var base := 16 + z_count * 8
			for k in range(8):
				out[base + k] = packed[k]
			z_count += 1
	out[11] = float(z_count)
	return out


func _get_shader_dir() -> String:
	var scr: Script = get_script()
	return scr.resource_path.get_base_dir() + "/shaders/"


func _load_spirv(file_name: String) -> RDShaderSPIRV:
	var file: RDShaderFile = load(_get_shader_dir() + file_name)
	return file.get_spirv() if file != null else null


# ==============================================================================
# RENDER THREAD METHODS (Vulkan RenderingDevice)
# ==============================================================================
func _compile_compute_rt(spirv: RDShaderSPIRV, label: String) -> Array[RID]:
	if spirv == null or not spirv.compile_error_compute.is_empty():
		push_error("StrandHairManager: %s failed to compile. %s" % [label, spirv.compile_error_compute if spirv != null else ""])
		return [RID(), RID()]
	var shader := _rd.shader_create_from_spirv(spirv, label)
	return [shader, _rd.compute_pipeline_create(shader)]


func _init_pipelines_rt(clear_src: RDShaderSPIRV, splat_src: RDShaderSPIRV, sim_src: RDShaderSPIRV) -> void:
	if _is_shutting_down or _rd == null:
		return
	var c_res := _compile_compute_rt(clear_src, "hair_grid_clear")
	_clear_shader = c_res[0]
	_clear_pipeline = c_res[1]

	var sp_res := _compile_compute_rt(splat_src, "hair_grid_splat")
	_splat_shader = sp_res[0]
	_splat_pipeline = sp_res[1]

	var sim_res := _compile_compute_rt(sim_src, "hair_simulate")
	_sim_shader = sim_res[0]
	_sim_pipeline = sim_res[1]

	var sampler_state := RDSamplerState.new()
	sampler_state.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	sampler_state.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	_field_sampler = _rd.sampler_create(sampler_state)
	_build_field_atlas_rt([], Vector3i.ONE)

	_gpu_ready = _clear_pipeline.is_valid() and _splat_pipeline.is_valid() and _sim_pipeline.is_valid()


func _free_data_buffers_rt() -> void:
	guide_pos_texture_rd.texture_rd_rid = RID()
	guide_frame_texture_rd.texture_rd_rid = RID()
	for r in [
		_clear_uset, _splat_uset, _sim_uset,
		_curr_pos_buf, _prev_pos_buf, _rest_local_buf, _local_dir_buf,
		_guide_meta_buf, _actor_buf, _collider_buf, _grid_buf, _global_params_buf,
		_guide_pos_tex_rid, _guide_frame_tex_rid
	]:
		if r.is_valid():
			_rd.free_rid(r)
	_clear_uset = RID()
	_splat_uset = RID()
	_sim_uset = RID()
	_curr_pos_buf = RID()
	_prev_pos_buf = RID()
	_rest_local_buf = RID()
	_local_dir_buf = RID()
	_guide_meta_buf = RID()
	_actor_buf = RID()
	_collider_buf = RID()
	_grid_buf = RID()
	_global_params_buf = RID()
	_guide_pos_tex_rid = RID()
	_guide_frame_tex_rid = RID()


func _rebuild_buffers_rt(
	total_guides: int,
	actor_cap: int,
	col_cap: int,
	curr_bytes: PackedByteArray,
	prev_bytes: PackedByteArray,
	rest_bytes: PackedByteArray,
	ldir_bytes: PackedByteArray,
	meta_bytes: PackedByteArray,
	atlas_init_bytes: PackedByteArray,
	state_copies: PackedInt32Array = PackedInt32Array()
) -> void:
	if _is_shutting_down or not _gpu_ready:
		return

	# Keep the old live state buffers alive until unchanged grooms' ranges are copied across.
	var old_curr := _curr_pos_buf
	var old_prev := _prev_pos_buf
	_curr_pos_buf = RID()
	_prev_pos_buf = RID()
	_free_data_buffers_rt()

	_allocated_guides = total_guides
	_allocated_actors = actor_cap
	_allocated_colliders = col_cap

	_curr_pos_buf = _rd.storage_buffer_create(curr_bytes.size(), curr_bytes)
	_prev_pos_buf = _rd.storage_buffer_create(prev_bytes.size(), prev_bytes)

	if old_curr.is_valid() and old_prev.is_valid():
		var guide_bytes := CVS_PER_STRAND * 16 # 16 CVs x vec4
		for k in range(0, state_copies.size(), 3):
			var src_off := state_copies[k] * guide_bytes
			var dst_off := state_copies[k + 1] * guide_bytes
			var size := state_copies[k + 2] * guide_bytes
			_rd.buffer_copy(old_curr, _curr_pos_buf, src_off, dst_off, size)
			_rd.buffer_copy(old_prev, _prev_pos_buf, src_off, dst_off, size)
	if old_curr.is_valid():
		_rd.free_rid(old_curr)
	if old_prev.is_valid():
		_rd.free_rid(old_prev)
	_rest_local_buf = _rd.storage_buffer_create(rest_bytes.size(), rest_bytes)
	_local_dir_buf = _rd.storage_buffer_create(ldir_bytes.size(), ldir_bytes)
	_guide_meta_buf = _rd.storage_buffer_create(meta_bytes.size(), meta_bytes)

	var actor_empty := PackedByteArray()
	actor_empty.resize(actor_cap * ACTOR_STRIDE_FLOATS * 4)
	_actor_buf = _rd.storage_buffer_create(actor_empty.size(), actor_empty)

	var col_empty := PackedByteArray()
	col_empty.resize(col_cap * COLLIDER_STRIDE_FLOATS * 4)
	_collider_buf = _rd.storage_buffer_create(col_empty.size(), col_empty)

	var grid_empty := PackedByteArray()
	grid_empty.resize(MAX_GRID_SLOTS * CELLS_PER_GRID * 4 * 4) # 4 ints per cell
	_grid_buf = _rd.storage_buffer_create(grid_empty.size(), grid_empty)

	var gp_empty := PackedByteArray()
	gp_empty.resize(GLOBAL_PARAMS_FLOATS * 4)
	_global_params_buf = _rd.storage_buffer_create(gp_empty.size(), gp_empty)

	# Create shared 256-wide Texture2DRD output atlases (16 guides/row -> scales to 500+ NPCs!)
	var atlas_h := ceili(float(total_guides) / float(ATLAS_GUIDES_PER_ROW))
	var fmt_pos := RDTextureFormat.new()
	fmt_pos.format = RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT
	fmt_pos.texture_type = RenderingDevice.TEXTURE_TYPE_2D
	fmt_pos.width = ATLAS_WIDTH
	fmt_pos.height = atlas_h * 2 # even/odd frame slots
	fmt_pos.depth = 1
	fmt_pos.array_layers = 1
	fmt_pos.mipmaps = 1
	fmt_pos.usage_bits = (
		RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
		| RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
		| RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT

		| RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT # debug/metric readback
	)
	_guide_pos_tex_rid = _rd.texture_create(fmt_pos, RDTextureView.new(), [atlas_init_bytes])

	var fmt_frame := RDTextureFormat.new()
	fmt_frame.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
	fmt_frame.texture_type = RenderingDevice.TEXTURE_TYPE_2D
	fmt_frame.width = ATLAS_WIDTH
	fmt_frame.height = atlas_h
	fmt_frame.depth = 1
	fmt_frame.array_layers = 1
	fmt_frame.mipmaps = 1
	fmt_frame.usage_bits = (
		RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
		| RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	)
	_guide_frame_tex_rid = _rd.texture_create(fmt_frame, RDTextureView.new(), [])

	guide_pos_texture_rd.texture_rd_rid = _guide_pos_tex_rid
	guide_frame_texture_rd.texture_rd_rid = _guide_frame_tex_rid

	# Uniform sets
	_clear_uset = _rd.uniform_set_create([
		_make_ssbo_uniform(0, _grid_buf),
	], _clear_shader, 0)

	_splat_uset = _rd.uniform_set_create([
		_make_ssbo_uniform(0, _curr_pos_buf),
		_make_ssbo_uniform(1, _prev_pos_buf),
		_make_ssbo_uniform(2, _guide_meta_buf),
		_make_ssbo_uniform(3, _actor_buf),
		_make_ssbo_uniform(4, _grid_buf),
	], _splat_shader, 0)

	_create_sim_uniform_set_rt()

	call_deferred("_notify_grooms_textures_bound")


func _create_sim_uniform_set_rt() -> void:
	_sim_uset = _rd.uniform_set_create([
		_make_ssbo_uniform(0, _curr_pos_buf),
		_make_ssbo_uniform(1, _prev_pos_buf),
		_make_ssbo_uniform(2, _rest_local_buf),
		_make_ssbo_uniform(3, _local_dir_buf),
		_make_ssbo_uniform(4, _guide_meta_buf),
		_make_ssbo_uniform(5, _actor_buf),
		_make_ssbo_uniform(6, _collider_buf),
		_make_ssbo_uniform(7, _grid_buf),
		_make_ssbo_uniform(8, _global_params_buf),
		_make_image_uniform(9, _guide_pos_tex_rid),
		_make_image_uniform(10, _guide_frame_tex_rid),
		_make_sampler_uniform(11, _field_sampler, _field_atlas_rid),
	], _sim_shader, 0)


func _build_field_atlas_rt(fields: Array, extent: Vector3i) -> void:
	if _is_shutting_down or _rd == null:
		return
	var format := RDTextureFormat.new()
	format.format = RenderingDevice.DATA_FORMAT_R16_SFLOAT
	format.texture_type = RenderingDevice.TEXTURE_TYPE_3D
	format.width = extent.x
	format.height = extent.y
	format.depth = extent.z
	format.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
	var atlas := _rd.texture_create(format, RDTextureView.new(), [])
	_rd.texture_clear(atlas, Color(1.0, 1.0, 1.0), 0, 1, 0, 1)
	format.usage_bits = RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
	var layer := 0
	for field: StrandHairBodyField in fields:
		if layer + field.size.z > extent.z:
			break
		format.width = field.size.x
		format.height = field.size.y
		format.depth = field.size.z
		var single := _rd.texture_create(format, RDTextureView.new(), [field.distances])
		_rd.texture_copy(single, atlas, Vector3.ZERO, Vector3(0.0, 0.0, layer), Vector3(field.size), 0, 0, 0, 0)
		_rd.free_rid(single)
		layer += field.size.z

	# Freeing the old atlas also frees the uniform set that uses it.
	field_atlas_rd.texture_rd_rid = RID()
	if _field_atlas_rid.is_valid():
		_rd.free_rid(_field_atlas_rid)
	_field_atlas_rid = atlas
	_sim_uset = RID()
	field_atlas_rd.texture_rd_rid = atlas
	if _collider_buf.is_valid():
		_create_sim_uniform_set_rt()


func _notify_grooms_textures_bound() -> void:
	for g in _grooms:
		if is_instance_valid(g):
			g.bind_shared_textures(guide_pos_texture_rd, guide_frame_texture_rd, field_atlas_rd)


func _step_simulation_rt(
	actor_bytes: PackedByteArray,
	collider_bytes: PackedByteArray,
	global_bytes: PackedByteArray,
	total_guides: int,
	active_grid_slots: int,
	is_paused: bool
) -> void:
	if _is_shutting_down or not _gpu_ready or not _sim_uset.is_valid():
		return
	if total_guides != _allocated_guides:
		return

	if actor_bytes.size() <= _allocated_actors * ACTOR_STRIDE_FLOATS * 4:
		_rd.buffer_update(_actor_buf, 0, actor_bytes.size(), actor_bytes)
	if collider_bytes.size() <= _allocated_colliders * COLLIDER_STRIDE_FLOATS * 4:
		_rd.buffer_update(_collider_buf, 0, collider_bytes.size(), collider_bytes)
	_rd.buffer_update(_global_params_buf, 0, global_bytes.size(), global_bytes)

	var cl := _rd.compute_list_begin()

	# Pass 1 & 2: Eulerian 3D Density & Velocity Grid (hybrid volume preservation!)
	if active_grid_slots > 0 and not is_paused:
		var total_ints := active_grid_slots * CELLS_PER_GRID * 4
		var clear_pc := PackedInt32Array([total_ints, 0, 0, 0]).to_byte_array()
		_rd.compute_list_bind_compute_pipeline(cl, _clear_pipeline)
		_rd.compute_list_bind_uniform_set(cl, _clear_uset, 0)
		_rd.compute_list_set_push_constant(cl, clear_pc, clear_pc.size())
		_rd.compute_list_dispatch(cl, ceili(float(total_ints) / 64.0), 1, 1)
		_rd.compute_list_add_barrier(cl)

		var total_particles := total_guides * CVS_PER_STRAND
		var splat_pc := PackedByteArray()
		splat_pc.resize(16)
		splat_pc.encode_u32(0, total_particles)
		_rd.compute_list_bind_compute_pipeline(cl, _splat_pipeline)
		_rd.compute_list_bind_uniform_set(cl, _splat_uset, 0)
		_rd.compute_list_set_push_constant(cl, splat_pc, splat_pc.size())
		_rd.compute_list_dispatch(cl, ceili(float(total_particles) / 64.0), 1, 1)
		_rd.compute_list_add_barrier(cl)

	# Pass 3: Batched Strand Physics + Zero-Readback Texture2DRD Export
	_rd.compute_list_bind_compute_pipeline(cl, _sim_pipeline)
	_rd.compute_list_bind_uniform_set(cl, _sim_uset, 0)
	_rd.compute_list_dispatch(cl, ceili(float(total_guides) / 64.0), 1, 1)
	_rd.compute_list_end()


func _cleanup_rt() -> void:
	_free_data_buffers_rt()
	field_atlas_rd.texture_rd_rid = RID()
	for r in [_field_atlas_rid, _field_sampler, _clear_pipeline, _clear_shader, _splat_pipeline, _splat_shader, _sim_pipeline, _sim_shader]:
		if r.is_valid():
			_rd.free_rid(r)
	_clear_pipeline = RID()
	_clear_shader = RID()
	_splat_pipeline = RID()
	_splat_shader = RID()
	_sim_pipeline = RID()
	_sim_shader = RID()


static func _make_ssbo_uniform(binding: int, rid: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	u.binding = binding
	u.add_id(rid)
	return u


static func _make_sampler_uniform(binding: int, sampler: RID, texture: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	u.binding = binding
	u.add_id(sampler)
	u.add_id(texture)
	return u


static func _make_image_uniform(binding: int, rid: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	u.binding = binding
	u.add_id(rid)
	return u
