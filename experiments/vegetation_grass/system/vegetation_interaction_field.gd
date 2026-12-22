class_name VegetationInteractionField
extends Node3D
## Bent and trampled vegetation around the camera, as a 512 x 512 spring simulation on the GPU.
## Fed by VegetationInteractor nodes and by shockwaves of the wind provider.
## Set `terrain_map` so that interactors in the air leave the grass alone.

signal gpu_ready

const GRID_RES: int = 512
const MAX_INTERACTORS: int = 32
const MAX_SHOCKWAVES: int = 8
# 3 header vec4s + 64 interactor vec4s + 16 shockwave vec4s = 83 vec4s = 332 floats
const UBO_FLOAT_COUNT: int = (3 + MAX_INTERACTORS * 2 + MAX_SHOCKWAVES * 2) * 4

@export_range(24.0, 128.0, 4.0) var field_extent: float = 64.0
@export_range(4.0, 60.0, 0.5) var spring_stiffness: float = 22.0
@export_range(1.0, 16.0, 0.25) var spring_damping: float = 4.2
@export_range(0.02, 0.6, 0.01) var trample_recovery_rate: float = 0.11

## Optional: ground heights for VegetationInteractor.ground_clearance_max.
var terrain_map: VegetationTerrainMap = null
var interaction_texture: Texture2DRD = null
var field_origin_xz: Vector2 = Vector2(-32.0, -32.0)
var is_gpu_ready: bool = false

var _last_origin_texel: Vector2i = Vector2i.ZERO
var _has_origin: bool = false
var _ping_pong: int = 0

var _rd: RenderingDevice = null
var _shader_rid: RID = RID()
var _pipeline_rid: RID = RID()
var _state_rids: Array[RID] = [RID(), RID()]
var _vel_rids: Array[RID] = [RID(), RID()]
var _ubo_rid: RID = RID()
var _uset_rids: Array[RID] = [RID(), RID()]


static func get_or_create(tree: SceneTree) -> VegetationInteractionField:
	if tree == null:
		return null
	var existing: Array[Node] = tree.get_nodes_in_group("vegetation_interaction_field")
	for n: Node in existing:
		if is_instance_valid(n) and n is VegetationInteractionField:
			return n as VegetationInteractionField
	var instance := VegetationInteractionField.new()
	instance.name = "VegetationInteractionField"
	var root_parent: Node = tree.current_scene if tree.current_scene != null else tree.root
	root_parent.add_child(instance)
	return instance


func _init() -> void:
	process_priority = -110


func _enter_tree() -> void:
	add_to_group("vegetation_interaction_field")


func _exit_tree() -> void:
	remove_from_group("vegetation_interaction_field")
	if interaction_texture != null:
		interaction_texture.texture_rd_rid = RID()
	var s_rid: RID = _shader_rid
	var p_rid: RID = _pipeline_rid
	var st0: RID = _state_rids[0]
	var st1: RID = _state_rids[1]
	var v0: RID = _vel_rids[0]
	var v1: RID = _vel_rids[1]
	var u_rid: RID = _ubo_rid
	var us0: RID = _uset_rids[0]
	var us1: RID = _uset_rids[1]
	_shader_rid = RID()
	_pipeline_rid = RID()
	_state_rids = [RID(), RID()]
	_vel_rids = [RID(), RID()]
	_ubo_rid = RID()
	_uset_rids = [RID(), RID()]
	is_gpu_ready = false
	RenderingServer.call_on_render_thread(_free_gpu_resources.bind(s_rid, p_rid, st0, st1, v0, v1, u_rid, us0, us1))


func _ready() -> void:
	interaction_texture = Texture2DRD.new()
	_update_origin_and_shift()

	var shader_path: String = (get_script() as Script).resource_path.get_base_dir().path_join("shaders/interaction_sim_compute.glsl")
	var shader_file: RDShaderFile = load(shader_path) as RDShaderFile
	if shader_file == null:
		push_error("VegetationInteractionField: failed to load compute shader at " + shader_path)
		return
	var spirv: RDShaderSPIRV = shader_file.get_spirv()
	if spirv == null or not spirv.compile_error_compute.is_empty():
		push_error("VegetationInteractionField: SPIR-V error: " + (spirv.compile_error_compute if spirv != null else "null"))
		return
	RenderingServer.call_on_render_thread(_init_gpu_resources.bind(spirv))


func _process(delta: float) -> void:
	if not is_gpu_ready:
		return
	var dt: float = clampf(delta, 0.0005, 0.033)
	var shift_texels: Vector2i = _update_origin_and_shift()
	var ubo_bytes: PackedByteArray = _pack_ubo_bytes(dt, shift_texels)
	var read_idx: int = _ping_pong
	var write_idx: int = 1 - _ping_pong
	_ping_pong = write_idx

	RenderingServer.call_on_render_thread(_dispatch_compute.bind(ubo_bytes, read_idx))
	# Update Texture2DRD safely on the main thread to point to the freshly written output
	var out_rid: RID = _state_rids[write_idx]
	if interaction_texture != null and out_rid.is_valid():
		interaction_texture.texture_rd_rid = out_rid


func _update_origin_and_shift() -> Vector2i:
	var cam: Camera3D = get_viewport().get_camera_3d() if get_viewport() != null else null
	var center_xz := Vector2.ZERO
	if cam != null and cam.is_inside_tree():
		center_xz = Vector2(cam.global_position.x, cam.global_position.z)

	var texel_size: float = field_extent / float(GRID_RES)
	var cur_texel := Vector2i(int(floorf(center_xz.x / texel_size)), int(floorf(center_xz.y / texel_size)))
	var shift := Vector2i.ZERO
	if _has_origin:
		shift = cur_texel - _last_origin_texel
	_last_origin_texel = cur_texel
	_has_origin = true

	field_origin_xz = Vector2(float(cur_texel.x) * texel_size, float(cur_texel.y) * texel_size) - Vector2(field_extent * 0.5, field_extent * 0.5)
	return shift


func _pack_ubo_bytes(dt: float, shift: Vector2i) -> PackedByteArray:
	var floats := PackedFloat32Array()
	floats.resize(UBO_FLOAT_COUNT)
	floats.fill(0.0)

	floats[0] = field_origin_xz.x
	floats[1] = field_origin_xz.y
	floats[2] = field_extent
	floats[3] = dt

	floats[4] = float(shift.x)
	floats[5] = float(shift.y)

	floats[8] = spring_stiffness
	floats[9] = spring_damping
	floats[10] = trample_recovery_rate
	floats[11] = float(GRID_RES)

	# Gather active VegetationInteractors
	var i_count: int = 0
	var tree: SceneTree = get_tree()
	if tree != null:
		var nodes: Array[Node] = tree.get_nodes_in_group("vegetation_interactors")
		for n: Node in nodes:
			if i_count >= MAX_INTERACTORS:
				break
			if not (is_instance_valid(n) and n is VegetationInteractor):
				continue
			var inter: VegetationInteractor = n as VegetationInteractor
			if not inter.enabled or not inter.is_inside_tree():
				continue
			var pos: Vector3 = inter.global_position
			if terrain_map != null and pos.y - terrain_map.sample_height(pos.x, pos.z) > inter.ground_clearance_max:
				continue
			var vel: Vector3 = inter.current_velocity
			var b_pos: int = 12 + i_count * 4
			var b_vel: int = 12 + MAX_INTERACTORS * 4 + i_count * 4
			floats[b_pos + 0] = pos.x
			floats[b_pos + 1] = pos.y
			floats[b_pos + 2] = pos.z
			floats[b_pos + 3] = maxf(inter.radius, 0.1)
			floats[b_vel + 0] = vel.x
			floats[b_vel + 1] = vel.z
			floats[b_vel + 2] = inter.push_strength
			floats[b_vel + 3] = inter.flatten_strength
			i_count += 1

	# Sync active radial shockwaves from the shared wind provider (soft link)
	var s_count: int = 0
	if tree != null:
		var wf: Node = tree.get_first_node_in_group("wind_provider")
		if wf != null and wf.has_method("get_active_shockwaves"):
			var shocks: Array = wf.call("get_active_shockwaves")
			s_count = mini(shocks.size(), MAX_SHOCKWAVES)
			var base_sa_root: int = 12 + MAX_INTERACTORS * 8
			var base_sb_root: int = base_sa_root + MAX_SHOCKWAVES * 4
			for i: int in range(s_count):
				var sw: Dictionary = shocks[i]
				var spos: Vector3 = sw["pos"]
				var cur_r: float = float(sw["current_radius"])
				var max_r: float = float(sw["max_radius"])
				var fade: float = clampf(1.0 - cur_r / max_r, 0.0, 1.0)
				fade = fade * fade
				var sa: int = base_sa_root + i * 4
				var sb: int = base_sb_root + i * 4
				floats[sa + 0] = spos.x
				floats[sa + 1] = spos.y
				floats[sa + 2] = spos.z
				floats[sa + 3] = cur_r
				floats[sb + 0] = float(sw["ring_width"])
				floats[sb + 1] = float(sw["strength"])
				floats[sb + 2] = fade
				floats[sb + 3] = max_r

	floats[6] = float(i_count)
	floats[7] = float(s_count)
	return floats.to_byte_array()


func _init_gpu_resources(spirv: RDShaderSPIRV) -> void:
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		return

	_shader_rid = _rd.shader_create_from_spirv(spirv)
	if not _shader_rid.is_valid():
		return
	_pipeline_rid = _rd.compute_pipeline_create(_shader_rid)

	var tf_state := RDTextureFormat.new()
	tf_state.width = GRID_RES
	tf_state.height = GRID_RES
	tf_state.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
	tf_state.texture_type = RenderingDevice.TEXTURE_TYPE_2D
	tf_state.usage_bits = (
		RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
		| RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
		| RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
	)

	var tf_vel := RDTextureFormat.new()
	tf_vel.width = GRID_RES
	tf_vel.height = GRID_RES
	tf_vel.format = RenderingDevice.DATA_FORMAT_R16G16_SFLOAT
	tf_vel.texture_type = RenderingDevice.TEXTURE_TYPE_2D
	tf_vel.usage_bits = (
		RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
		| RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
	)

	for i: int in range(2):
		_state_rids[i] = _rd.texture_create(tf_state, RDTextureView.new())
		_rd.texture_clear(_state_rids[i], Color(0.0, 0.0, 0.0, 0.0), 0, 1, 0, 1)
		_vel_rids[i] = _rd.texture_create(tf_vel, RDTextureView.new())
		_rd.texture_clear(_vel_rids[i], Color(0.0, 0.0, 0.0, 0.0), 0, 1, 0, 1)

	var init_bytes := PackedByteArray()
	init_bytes.resize(UBO_FLOAT_COUNT * 4)
	_ubo_rid = _rd.uniform_buffer_create(init_bytes.size(), init_bytes)

	for i: int in range(2):
		var w: int = 1 - i
		var u0 := RDUniform.new()
		u0.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
		u0.binding = 0
		u0.add_id(_state_rids[i])

		var u1 := RDUniform.new()
		u1.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
		u1.binding = 1
		u1.add_id(_vel_rids[i])

		var u2 := RDUniform.new()
		u2.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
		u2.binding = 2
		u2.add_id(_state_rids[w])

		var u3 := RDUniform.new()
		u3.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
		u3.binding = 3
		u3.add_id(_vel_rids[w])

		var u4 := RDUniform.new()
		u4.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
		u4.binding = 4
		u4.add_id(_ubo_rid)

		_uset_rids[i] = _rd.uniform_set_create([u0, u1, u2, u3, u4], _shader_rid, 0)

	call_deferred("_on_gpu_ready", _state_rids[0])


func _on_gpu_ready(tex_rid: RID) -> void:
	if not is_inside_tree() or not tex_rid.is_valid():
		return
	if interaction_texture != null:
		interaction_texture.texture_rd_rid = tex_rid
	is_gpu_ready = true
	gpu_ready.emit()


func _dispatch_compute(ubo_bytes: PackedByteArray, read_idx: int) -> void:
	if _rd == null or not _pipeline_rid.is_valid():
		return
	var uset: RID = _uset_rids[read_idx]
	if not uset.is_valid():
		return
	_rd.buffer_update(_ubo_rid, 0, ubo_bytes.size(), ubo_bytes)
	var cl: int = _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipeline_rid)
	_rd.compute_list_bind_uniform_set(cl, uset, 0)
	var groups: int = int(ceil(float(GRID_RES) / 8.0))
	_rd.compute_list_dispatch(cl, groups, groups, 1)
	_rd.compute_list_end()


func _free_gpu_resources(
		s_rid: RID, p_rid: RID, st0: RID, st1: RID, v0: RID, v1: RID, u_rid: RID, us0: RID, us1: RID
) -> void:
	var rd: RenderingDevice = RenderingServer.get_rendering_device()
	if rd == null:
		return
	for r: RID in [us0, us1, u_rid, st0, st1, v0, v1, p_rid, s_rid]:
		if r.is_valid():
			rd.free_rid(r)
