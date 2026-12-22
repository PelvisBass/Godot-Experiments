class_name FluidWaterDomain
extends Node3D

signal gpu_ready

## Portable GPU Finite-Volume Shallow Water Simulation Domain + Coupled 3D Liquid.
## Implements:
##  - Well-balanced 2nd-order central-upwind FVM-SWE with hydrostatic reconstruction
##  - TVD RK2 time stepping & semi-implicit Manning bed friction
##  - Automatic float32 mesh bed rasterization (works on any imported GLB level)
##  - Pre-water POST_OPAQUE depth/color capture for hardware depth_draw_always self-occlusion
##  - Optional two-way SWE <-> 3D Liquid Particle Coupling (waterfalls & folding breaking waves)
##    rendered via Narrow-Range Screen-Space Fluid Rendering (POST_TRANSPARENT)
##  - Non-blocking async CPU readback for multi-point Jolt RigidBody buoyancy.

@export_group("Domain Dimensions")
@export var domain_size: Vector2 = Vector2(8.0, 8.0)
@export var grid_resolution: Vector2i = Vector2i(256, 256)
@export var initial_water_level: float = 0.56
@export var bed_min_y: float = -1.0
@export var bed_max_y: float = 4.0

@export_group("Physics")
@export var gravity: float = 9.81
@export var manning_n: float = 0.016
## Fraction of the largest stable time step to use. Lower is more accurate and slower.
@export_range(0.05, 0.45, 0.01) var cfl: float = 0.3
## Upper limit on solver steps per frame. When a frame would need more, the water runs in slow motion
## instead of becoming unstable.
@export_range(1, 32) var max_substeps: int = 16
@export var foam_decay: float = 0.55
@export var dry_eps: float = 0.0004
@export var desing_eps: float = 0.004

@export_group("Wave Maker & Open-Sea Boundary")
@export var paddle_enabled: bool = false
@export var paddle_amplitude: float = 0.65
@export var paddle_period: float = 1.65
@export var paddle_x_offset: float = 0.35
## Swell comes in at the +X side, and waves leave there.
@export var open_sea_east: bool = false
## Let waves and currents leave at the other sides instead of bouncing off a wall. Water rests at
## `initial_water_level` out there. Nothing comes in.
@export var open_west: bool = false ## -X
@export var open_north: bool = false ## -Z
@export var open_south: bool = false ## +Z
@export var ocean_swell_amp: float = 0.28

@export_group("Weather & Wetness")
@export_range(0.0, 1.0) var rain_intensity: float = 0.0
@export var wetness_dry_rate: float = 0.075

@export_group("3D Liquid Coupling (Waterfalls & Folding Waves)")
@export var enable_3d_particles: bool = false
@export var max_particles: int = 65536
## Water carried by one particle (m3). Falling water in the air at once / this = particles needed.
@export var particle_volume: float = 0.00003
## Smallest fall (m), over 0.3 m of travel, at which fast water leaves the bed.
@export var ledge_drop_threshold: float = 0.2
@export var breaker_slope_threshold: float = 0.28
@export var breaker_speed_threshold: float = 0.72
@export var particle_drag: float = 0.14
@export var ssfr_radius_scale: float = 1.7
@export var ssfr_stretch_factor: float = 0.30

@export_group("Shared Wind & Weather")
## Soft link to the weather module: if a "wind_provider" node exists, its wind at the domain
## centre drives surface wind stress (wind setup / drift) and wind ripples on both surfaces;
## a "weather_provider" adds its precipitation to rain_intensity.
@export var use_shared_wind: bool = true
@export_range(0.0, 5.0, 0.05) var wind_stress_scale: float = 1.0
## Fallback wind (m/s, XZ) when no provider is present.
@export var wind_velocity: Vector2 = Vector2.ZERO

@export_group("Rendering")
@export var absorption_rgb: Vector3 = Vector3(0.55, 0.16, 0.075)
@export var scatter_color: Color = Color(0.015, 0.085, 0.125)
@export var foam_color: Color = Color(0.92, 0.95, 0.97)
@export var refraction_strength: float = 0.055
@export var micro_ripple_strength: float = 0.018
@export var stylized_mode: bool = false:
	set(v):
		stylized_mode = v
		if _surface_mat != null:
			_surface_mat.set_shader_parameter("stylized_mode", 1.0 if stylized_mode else 0.0)
@export var enable_underwater_effect: bool = true
@export var debug_mode: int = 0:
	set(v):
		debug_mode = clampi(v, 0, 5)
		if _surface_mat != null:
			_surface_mat.set_shader_parameter("debug_mode", debug_mode)

@export_group("Bed Source")
@export var bed_root_path: NodePath
@export var bed_mesh_prefixes: PackedStringArray = PackedStringArray(["TankBed", "TankPiers"])

var render_state_texture: Texture2DRD = Texture2DRD.new()
var aux_state_texture: Texture2DRD = Texture2DRD.new()
var wetness_texture: Texture2DRD = Texture2DRD.new()

var _rd: RenderingDevice
var _rk2_shader: RID
var _rk2_pipeline: RID
var _interact_shader: RID
var _interact_pipeline: RID
var _prep_shader: RID
var _prep_pipeline: RID
var _detach_shader: RID
var _detach_pipeline: RID
var _pt_sim_shader: RID
var _pt_sim_pipeline: RID
var _reabsorb_shader: RID
var _reabsorb_pipeline: RID

var _state_a: RID
var _state_b: RID
var _state_rk: RID
var _bed_tex: RID
var _render_state_rid: RID
var _aux_state_rid: RID
var _wetness_rid: RID
var _impulse_buf: RID
var _particle_pool_buf: RID
var _free_buf: RID
var _pending_buf: RID
var _stats_buf: RID
var _reabsorb_buf: RID
var _source_buf: RID

var _surface_mesh_inst: MeshInstance3D
var _surface_mat: ShaderMaterial
var _capture_effect: FluidSceneCaptureEffect
var _ssfr_effect: FluidSSFRCompositorEffect
var _underwater_effect: FluidUnderwaterCompositorEffect

var _bed_cpu: PackedFloat32Array = PackedFloat32Array()
var _render_cpu: PackedFloat32Array = PackedFloat32Array()
var _readback_pending: bool = false
var _sun: DirectionalLight3D
var _open_ocean: FluidOpenOceanMesh
var _since_readback: float = 1.0
var _stats: PackedInt64Array = PackedInt64Array([0, 0, 0, 0, 0, 0, 0, 0])
var _stats_pending: bool = false
var _sim_time: float = 0.0
var _solitary_timer: float = -1.0
var _solitary_strength: float = 1.6
var _gpu_ready: bool = false

# Queued impulses flushed once per frame: each entry is 8 floats (2x vec4)
var _queued_impulses: Array[PackedFloat32Array] = []
# Continuous fluid sources / level regulators: up to 8 entries of 8 floats each
var _fluid_sources: Array[PackedFloat32Array] = []
var _sources_dirty: bool = false
var _last_step_substeps: int = 0


func _ready() -> void:
	process_priority = -100
	_build_surface_mesh()
	call_deferred("_initialize_simulation")


func _initialize_simulation() -> void:
	if not is_inside_tree():
		return

	_capture_effect = FluidSceneCaptureEffect.get_or_attach(get_tree())
	if _capture_effect != null:
		if not _capture_effect.targets_ready.is_connected(_on_capture_targets_ready):
			_capture_effect.targets_ready.connect(_on_capture_targets_ready)
		if _capture_effect.is_capture_ready():
			_on_capture_targets_ready()

	if enable_3d_particles:
		_ssfr_effect = FluidSSFRCompositorEffect.get_or_attach(get_tree())
		_sync_ssfr_lighting()

	if enable_underwater_effect:
		_underwater_effect = FluidUnderwaterCompositorEffect.get_or_attach(get_tree())
		_sync_underwater_params()

	_bake_bed_from_scene()

	var init_state_bytes: PackedByteArray = _build_initial_state_bytes(initial_water_level)
	var bed_bytes: PackedByteArray = _bed_cpu.to_byte_array()
	var gs: Vector2i = grid_resolution
	var use_3d: bool = enable_3d_particles
	var max_p: int = max_particles

	RenderingServer.call_on_render_thread(func() -> void:
		_init_gpu_resources(gs, bed_bytes, init_state_bytes, use_3d, max_p)
	)


func _sync_ssfr_lighting() -> void:
	if _ssfr_effect == null or not is_inside_tree():
		return
	_ssfr_effect.max_particles = max_particles
	_ssfr_effect.radius_scale = ssfr_radius_scale
	_ssfr_effect.stretch_factor = ssfr_stretch_factor
	_ssfr_effect.absorption_rgb = absorption_rgb
	_ssfr_effect.scatter_color = scatter_color
	var sun: DirectionalLight3D = _get_sun()
	if sun != null:
		# Light shines along -basis.z, so direction TOWARD sun is +basis.z
		_ssfr_effect.sun_direction = sun.global_transform.basis.z.normalized()
		_ssfr_effect.sun_color = sun.light_color.srgb_to_linear() * (sun.light_energy if sun.is_visible_in_tree() else 0.0)
	_ssfr_effect.set_environment(_find_environment())


func _find_environment() -> Environment:
	var world: World3D = get_world_3d()
	if world == null:
		return null
	return world.environment if world.environment != null else world.fallback_environment


func _sync_underwater_params() -> void:
	if _underwater_effect == null or not is_inside_tree():
		return
	_underwater_effect.domain_origin_xz = Vector2(global_position.x, global_position.z)
	_underwater_effect.domain_size = domain_size
	_underwater_effect.ocean_level = initial_water_level
	_underwater_effect.max_water_y = maxf(initial_water_level + ocean_swell_amp + 0.8, bed_max_y)
	var sun: DirectionalLight3D = _get_sun()
	if sun != null:
		_underwater_effect.sun_direction = sun.global_transform.basis.z.normalized()
		_underwater_effect.sun_energy = sun.light_energy


func _get_sun() -> DirectionalLight3D:
	if not is_instance_valid(_sun) or not _sun.is_inside_tree():
		_sun = _find_directional_light(get_tree().root)
	return _sun


func _find_directional_light(node: Node) -> DirectionalLight3D:
	if node == null:
		return null
	if node is DirectionalLight3D:
		return node as DirectionalLight3D
	for c in node.get_children():
		var found := _find_directional_light(c)
		if found != null:
			return found
	return null


func _bake_bed_from_scene() -> void:
	var root_node: Node = get_node_or_null(bed_root_path) if not bed_root_path.is_empty() else get_parent()
	var meshes: Array[MeshInstance3D] = FluidBedRasterizer.collect_meshes_under(root_node, bed_mesh_prefixes)
	var origin_xz := Vector2(global_position.x, global_position.z)
	_bed_cpu = FluidBedRasterizer.bake_bed_heights(
		meshes,
		origin_xz,
		domain_size,
		grid_resolution,
		bed_min_y,
		bed_max_y,
		0.0
	)


## Also resets the stability estimate, which the GPU statistics take over from the first frame on.
func _build_initial_state_bytes(water_level: float) -> PackedByteArray:
	var deepest: float = 0.0
	var total: int = grid_resolution.x * grid_resolution.y
	var state := PackedFloat32Array()
	state.resize(total * 4)
	for i in range(total):
		var b: float = _bed_cpu[i] if i < _bed_cpu.size() else 0.0
		var h: float = maxf(0.0, water_level - b)
		if h < dry_eps:
			h = 0.0
		deepest = maxf(deepest, h)
		var o: int = i * 4
		state[o] = h
		state[o + 1] = 0.0
		state[o + 2] = 0.0
		state[o + 3] = 0.0
	_stats[0] = int((sqrt(gravity * deepest) + 2.0) * 1000.0)
	return state.to_byte_array()


## Every slot free: a count, padding, then the slot numbers.
func _build_free_list(count: int) -> PackedByteArray:
	var ids := PackedInt32Array()
	ids.resize(count + 4)
	ids[0] = count
	for i: int in count:
		ids[i + 4] = i
	return ids.to_byte_array()


static func _empty_stats() -> PackedByteArray:
	return PackedInt32Array([0, 0, 0, 0, 0, 0x7fffffff, 0, 0]).to_byte_array()


func _init_gpu_resources(gs: Vector2i, bed_bytes: PackedByteArray, init_state_bytes: PackedByteArray, use_3d: bool, max_p: int) -> void:
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		push_error("FluidWaterDomain: RenderingDevice unavailable (requires Forward+).")
		return

	var base_dir: String = (get_script() as Script).resource_path.get_base_dir()
	_rk2_shader = _load_compute_shader(base_dir.path_join("shaders/swe_fvm_rk2.glsl"))
	_interact_shader = _load_compute_shader(base_dir.path_join("shaders/swe_interact.glsl"))
	_prep_shader = _load_compute_shader(base_dir.path_join("shaders/swe_render_prep.glsl"))
	if not _rk2_shader.is_valid() or not _interact_shader.is_valid() or not _prep_shader.is_valid():
		return

	_rk2_pipeline = _rd.compute_pipeline_create(_rk2_shader)
	_interact_pipeline = _rd.compute_pipeline_create(_interact_shader)
	_prep_pipeline = _rd.compute_pipeline_create(_prep_shader)

	var state_usage: int = (
		RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
		| RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
		| RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
		| RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
		| RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT
	)
	var f_rgba32 := _make_tex_format(gs, RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT, state_usage)
	var f_rgba16 := _make_tex_format(gs, RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT, state_usage)
	var f_r32 := _make_tex_format(gs, RenderingDevice.DATA_FORMAT_R32_SFLOAT, state_usage)
	var f_r16 := _make_tex_format(gs, RenderingDevice.DATA_FORMAT_R16_SFLOAT, state_usage)

	_state_a = _rd.texture_create(f_rgba32, RDTextureView.new(), [init_state_bytes])
	_state_b = _rd.texture_create(f_rgba32, RDTextureView.new(), [init_state_bytes])
	_state_rk = _rd.texture_create(f_rgba32, RDTextureView.new(), [init_state_bytes])
	_bed_tex = _rd.texture_create(f_r32, RDTextureView.new(), [bed_bytes])
	_render_state_rid = _rd.texture_create(f_rgba32, RDTextureView.new())
	_aux_state_rid = _rd.texture_create(f_rgba16, RDTextureView.new())
	_wetness_rid = _rd.texture_create(f_r16, RDTextureView.new())
	_rd.texture_clear(_wetness_rid, Color(0.0, 0.0, 0.0, 0.0), 0, 1, 0, 1)

	# 32 impulses * 8 floats * 4 bytes = 1024 bytes
	var zeros := PackedByteArray()
	zeros.resize(32 * 32)
	_impulse_buf = _rd.storage_buffer_create(zeros.size(), zeros)

	_stats_buf = _rd.storage_buffer_create(32, _empty_stats())

	# Re-absorption & source buffers (always created cleanly if 3D particles or sources are used)
	var src_zeros := PackedByteArray()
	src_zeros.resize(8 * 32)
	_source_buf = _rd.storage_buffer_create(src_zeros.size(), src_zeros)

	var reabs_zeros := PackedByteArray()
	reabs_zeros.resize(gs.x * gs.y * 16)
	_reabsorb_buf = _rd.storage_buffer_create(reabs_zeros.size(), reabs_zeros)

	_reabsorb_shader = _load_compute_shader(base_dir.path_join("shaders/swe_apply_reabsorb.glsl"))
	if _reabsorb_shader.is_valid():
		_reabsorb_pipeline = _rd.compute_pipeline_create(_reabsorb_shader)

	if use_3d:
		_detach_shader = _load_compute_shader(base_dir.path_join("shaders/swe_detach_particles.glsl"))
		_pt_sim_shader = _load_compute_shader(base_dir.path_join("shaders/fluid_particles_sim.glsl"))
		if _detach_shader.is_valid() and _pt_sim_shader.is_valid():
			_detach_pipeline = _rd.compute_pipeline_create(_detach_shader)
			_pt_sim_pipeline = _rd.compute_pipeline_create(_pt_sim_shader)

			# Particle pool: max_p * 48 bytes (3x vec4 per particle)
			var p_zeros := PackedByteArray()
			p_zeros.resize(max_p * 48)
			_particle_pool_buf = _rd.storage_buffer_create(p_zeros.size(), p_zeros)

			var free_bytes: PackedByteArray = _build_free_list(max_p)
			_free_buf = _rd.storage_buffer_create(free_bytes.size(), free_bytes)
			var pending_zeros := PackedByteArray()
			pending_zeros.resize(gs.x * gs.y * 4)
			_pending_buf = _rd.storage_buffer_create(pending_zeros.size(), pending_zeros)

	_dispatch_render_prep(gs, 0.016, wetness_dry_rate, 0.0)
	_gpu_ready = true
	call_deferred("_on_swe_gpu_ready", _render_state_rid, _aux_state_rid, _wetness_rid, _particle_pool_buf)


func _on_swe_gpu_ready(render_rid: RID, aux_rid: RID, wet_rid: RID, pool_rid: RID) -> void:
	render_state_texture.texture_rd_rid = render_rid
	aux_state_texture.texture_rd_rid = aux_rid
	wetness_texture.texture_rd_rid = wet_rid
	if _surface_mat != null:
		_surface_mat.set_shader_parameter("render_state_tex", render_state_texture)
		_surface_mat.set_shader_parameter("aux_state_tex", aux_state_texture)
	if _ssfr_effect != null and pool_rid.is_valid():
		_ssfr_effect.particle_pool_rid = pool_rid
		_sync_ssfr_lighting()
	if _underwater_effect != null and render_rid.is_valid():
		_underwater_effect.render_state_rid = render_rid
		_sync_underwater_params()
	_try_show_surface()
	gpu_ready.emit()


func _on_capture_targets_ready() -> void:
	if _capture_effect != null and _surface_mat != null:
		_surface_mat.set_shader_parameter("opaque_depth_tex", _capture_effect.opaque_depth_texture)
		_surface_mat.set_shader_parameter("opaque_color_tex", _capture_effect.opaque_color_texture)
	_try_show_surface()


func _try_show_surface() -> void:
	if _surface_mesh_inst != null and _gpu_ready:
		if _capture_effect == null or _capture_effect.is_capture_ready():
			_surface_mesh_inst.visible = true


func _load_compute_shader(path: String) -> RID:
	var sf: RDShaderFile = load(path) as RDShaderFile
	if sf == null:
		push_error("FluidWaterDomain: Could not load shader %s" % path)
		return RID()
	var spirv: RDShaderSPIRV = sf.get_spirv()
	if spirv.compile_error_compute != "":
		push_error("FluidWaterDomain shader compile error (%s): %s" % [path, spirv.compile_error_compute])
		return RID()
	return _rd.shader_create_from_spirv(spirv)


func _make_tex_format(gs: Vector2i, fmt: RenderingDevice.DataFormat, usage: int) -> RDTextureFormat:
	var tf := RDTextureFormat.new()
	tf.width = gs.x
	tf.height = gs.y
	tf.format = fmt
	tf.texture_type = RenderingDevice.TEXTURE_TYPE_2D
	tf.usage_bits = usage
	return tf


func _build_surface_mesh() -> void:
	var nx: int = maxi(grid_resolution.x, 8)
	var nz: int = maxi(grid_resolution.y, 8)
	var v_count: int = (nx + 1) * (nz + 1)
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var normals := PackedVector3Array()
	verts.resize(v_count)
	uvs.resize(v_count)
	normals.resize(v_count)

	var half_x: float = domain_size.x * 0.5
	var half_z: float = domain_size.y * 0.5

	var idx: int = 0
	for iz in range(nz + 1):
		var v: float = float(iz) / float(nz)
		var z: float = -half_z + v * domain_size.y
		for ix in range(nx + 1):
			var u: float = float(ix) / float(nx)
			var x: float = -half_x + u * domain_size.x
			verts[idx] = Vector3(x, initial_water_level, z)
			uvs[idx] = Vector2(u, v)
			normals[idx] = Vector3.UP
			idx += 1

	var indices := PackedInt32Array()
	indices.resize(nx * nz * 6)
	var tri_idx: int = 0
	var stride: int = nx + 1
	for iz in range(nz):
		for ix in range(nx):
			var v00: int = iz * stride + ix
			var v10: int = v00 + 1
			var v01: int = v00 + stride
			var v11: int = v01 + 1
			indices[tri_idx] = v00
			indices[tri_idx + 1] = v10
			indices[tri_idx + 2] = v11
			indices[tri_idx + 3] = v00
			indices[tri_idx + 4] = v11
			indices[tri_idx + 5] = v01
			tri_idx += 6

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices

	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	am.custom_aabb = AABB(
		Vector3(-half_x, bed_min_y, -half_z),
		Vector3(domain_size.x, bed_max_y - bed_min_y + 2.0, domain_size.y)
	)

	var base_dir: String = (get_script() as Script).resource_path.get_base_dir()
	var sh: Shader = load(base_dir.path_join("shaders/water_surface.gdshader")) as Shader
	_surface_mat = ShaderMaterial.new()
	_surface_mat.shader = sh
	_surface_mat.set_shader_parameter("render_state_tex", render_state_texture)
	_surface_mat.set_shader_parameter("aux_state_tex", aux_state_texture)
	_surface_mat.set_shader_parameter("domain_size", domain_size)
	_surface_mat.set_shader_parameter("grid_size", grid_resolution)
	_surface_mat.set_shader_parameter("absorption_rgb", absorption_rgb)
	_surface_mat.set_shader_parameter("scatter_color", scatter_color)
	_surface_mat.set_shader_parameter("foam_color", foam_color)
	_surface_mat.set_shader_parameter("refraction_strength", refraction_strength)
	_surface_mat.set_shader_parameter("micro_ripple_strength", micro_ripple_strength)
	_surface_mat.set_shader_parameter("debug_mode", debug_mode)

	_surface_mesh_inst = MeshInstance3D.new()
	_surface_mesh_inst.name = "WaterSurfaceMesh"
	_surface_mesh_inst.mesh = am
	_surface_mesh_inst.material_override = _surface_mat
	_surface_mesh_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_surface_mesh_inst.visible = false
	add_child(_surface_mesh_inst)


func _process(delta: float) -> void:
	if not _gpu_ready:
		return

	# Largest stable step for the fastest signal the GPU reported, with headroom because that number is a
	# few frames old.
	var cell_width: float = minf(domain_size.x / grid_resolution.x, domain_size.y / grid_resolution.y)
	var fastest: float = maxf(float(_stats[0]) * 0.001 * 1.25, 2.0)
	var stable_dt: float = cfl * cell_width / fastest
	var clamped_dt: float = clampf(delta, 0.0, minf(1.0 / 30.0, stable_dt * max_substeps))
	if clamped_dt <= 0.0:
		return
	var desired_steps: int = clampi(ceili(clamped_dt / stable_dt), 1, max_substeps)
	var sub_dt: float = clamped_dt / float(desired_steps)
	_last_step_substeps = desired_steps

	var cur_paddle_vel: float = 0.0
	if paddle_enabled:
		var omega: float = TAU / maxf(paddle_period, 0.25)
		cur_paddle_vel += paddle_amplitude * sin(omega * _sim_time)
	if _solitary_timer >= 0.0:
		var pulse_dur: float = 0.85
		if _solitary_timer < pulse_dur:
			var phase: float = _solitary_timer / pulse_dur
			cur_paddle_vel += _solitary_strength * sin(phase * TAU)
			_solitary_timer += clamped_dt
		else:
			_solitary_timer = -1.0

	_sim_time += clamped_dt
	_update_shared_wind()

	var imp_count: int = mini(_queued_impulses.size(), 32)
	var imp_bytes := PackedByteArray()
	if imp_count > 0:
		var flat := PackedFloat32Array()
		flat.resize(imp_count * 8)
		for i in range(imp_count):
			var src: PackedFloat32Array = _queued_impulses[i]
			for k in range(8):
				flat[i * 8 + k] = src[k]
		imp_bytes = flat.to_byte_array()
		_queued_impulses.clear()

	var src_count: int = mini(_fluid_sources.size(), 8)
	var src_bytes := PackedByteArray()
	if _sources_dirty and src_count > 0:
		var sflat := PackedFloat32Array()
		sflat.resize(src_count * 8)
		for i in range(src_count):
			var se: PackedFloat32Array = _fluid_sources[i]
			for k in range(8):
				sflat[i * 8 + k] = se[k]
		src_bytes = sflat.to_byte_array()
		_sources_dirty = false

	if _surface_mat != null:
		_surface_mat.set_shader_parameter("absorption_rgb", absorption_rgb)
		_surface_mat.set_shader_parameter("scatter_color", scatter_color)
		_surface_mat.set_shader_parameter("foam_color", foam_color)
		_surface_mat.set_shader_parameter("refraction_strength", refraction_strength)
		_surface_mat.set_shader_parameter("micro_ripple_strength", micro_ripple_strength)

	if _ssfr_effect != null:
		_ssfr_effect.enabled_render = enable_3d_particles and (debug_mode == 0)
		_sync_ssfr_lighting()

	if _underwater_effect != null:
		_underwater_effect.enabled_effect = enable_underwater_effect and (debug_mode == 0)
		_underwater_effect.sim_time = _sim_time
		_underwater_effect.ocean_level = initial_water_level
		if is_instance_valid(_open_ocean):
			var camera: Camera3D = get_viewport().get_camera_3d()
			if camera != null:
				var at := Vector2(camera.global_position.x, camera.global_position.z)
				_underwater_effect.set_outside_surface(at, _open_ocean.sample(at))

	_since_readback += delta
	var do_readback: bool = not _readback_pending and _since_readback >= 1.0 / 60.0
	if do_readback:
		_readback_pending = true
		_since_readback = 0.0
	var read_stats: bool = not _stats_pending
	_stats_pending = true

	var gs: Vector2i = grid_resolution
	var dx: float = domain_size.x / float(gs.x)
	var dom_sz: Vector2 = domain_size
	var origin_xz := Vector2(global_position.x, global_position.z)
	var g_val: float = gravity
	var mn_val: float = manning_n
	var fd_val: float = foam_decay
	var de_val: float = dry_eps
	var ds_val: float = desing_eps
	var px_off: float = paddle_x_offset
	var use_3d: bool = enable_3d_particles
	var max_p: int = max_particles
	var t_now: float = _sim_time
	var cliff_t: float = ledge_drop_threshold
	var p_vol: float = particle_volume
	var brk_slope: float = breaker_slope_threshold
	var brk_spd: float = breaker_speed_threshold
	var p_drag: float = particle_drag
	var ocean_lvl: float = initial_water_level
	var sw_amp: float = ocean_swell_amp
	var b_flags: int = int(open_sea_east) | int(open_west) << 1 | int(open_north) << 2 | int(open_south) << 3
	var rain_val: float = get_effective_rain()
	var dry_r: float = wetness_dry_rate

	RenderingServer.call_on_render_thread(func() -> void:
		_step_gpu(
			gs, dx, dom_sz, origin_xz, clamped_dt, sub_dt, desired_steps,
			g_val, mn_val, cur_paddle_vel, px_off, fd_val, de_val, ds_val,
			imp_count, imp_bytes, src_count, src_bytes,
			use_3d, max_p, t_now, cliff_t, brk_slope, brk_spd, p_drag, p_vol,
			ocean_lvl, sw_amp, b_flags, rain_val, dry_r, do_readback, read_stats
		)
	)


func _step_gpu(
	gs: Vector2i,
	dx: float,
	dom_sz: Vector2,
	origin_xz: Vector2,
	frame_dt: float,
	sub_dt: float,
	steps: int,
	g_val: float,
	mn_val: float,
	paddle_vel: float,
	paddle_x_dist: float,
	fd_val: float,
	de_val: float,
	ds_val: float,
	imp_count: int,
	imp_bytes: PackedByteArray,
	src_count: int,
	src_bytes: PackedByteArray,
	use_3d: bool,
	max_p: int,
	t_now: float,
	cliff_t: float,
	brk_slope: float,
	brk_spd: float,
	p_drag: float,
	p_vol: float,
	ocean_lvl: float,
	sw_amp: float,
	b_flags: int,
	rain_val: float,
	dry_r: float,
	do_readback: bool,
	read_stats: bool
) -> void:
	if _rd == null or not _state_a.is_valid():
		return

	var gx: int = int(ceil(float(gs.x) / 8.0))
	var gy: int = int(ceil(float(gs.y) / 8.0))

	if not src_bytes.is_empty() and _source_buf.is_valid():
		_rd.buffer_update(_source_buf, 0, src_bytes.size(), src_bytes)

	# 1. Apply continuous fluid sources & 3D particle re-absorption into SWE
	if (use_3d or src_count > 0) and _reabsorb_pipeline.is_valid():
		var uset_ra: RID = UniformSetCacheRD.get_cache(_reabsorb_shader, 0, [
			_img_uniform(0, _state_a),
			_img_uniform(1, _bed_tex),
			_ssbo_uniform(2, _reabsorb_buf),
			_ssbo_uniform(3, _source_buf),
		])
		var push_ra := _pack_reabsorb_push(gs, dom_sz, origin_xz, src_count, frame_dt)
		var cl_ra: int = _rd.compute_list_begin()
		_rd.compute_list_bind_compute_pipeline(cl_ra, _reabsorb_pipeline)
		_rd.compute_list_bind_uniform_set(cl_ra, uset_ra, 0)
		_rd.compute_list_set_push_constant(cl_ra, push_ra, push_ra.size())
		_rd.compute_list_dispatch(cl_ra, gx, gy, 1)
		_rd.compute_list_end()

	# 2. Apply user / rigid-body impulses & GPU raindrop ripples
	if imp_count > 0 or rain_val > 0.001:
		if imp_count > 0:
			_rd.buffer_update(_impulse_buf, 0, imp_bytes.size(), imp_bytes)
		var uset: RID = UniformSetCacheRD.get_cache(_interact_shader, 0, [
			_img_uniform(0, _state_a),
			_img_uniform(1, _bed_tex),
			_ssbo_uniform(2, _impulse_buf),
		])
		var push := _pack_interact_push(gs, dom_sz, imp_count, frame_dt, de_val, rain_val, t_now)
		var cl: int = _rd.compute_list_begin()
		_rd.compute_list_bind_compute_pipeline(cl, _interact_pipeline)
		_rd.compute_list_bind_uniform_set(cl, uset, 0)
		_rd.compute_list_set_push_constant(cl, push, push.size())
		_rd.compute_list_dispatch(cl, gx, gy, 1)
		_rd.compute_list_end()

	# 3. Substepped 2nd-order TVD RK2 Kurganov-Petrova FVM-SWE
	for _s in range(steps):
		var sub_t: float = t_now + float(_s) * sub_dt
		var uset0: RID = UniformSetCacheRD.get_cache(_rk2_shader, 0, [
			_img_uniform(0, _state_a),
			_img_uniform(1, _state_a),
			_img_uniform(2, _bed_tex),
			_img_uniform(3, _state_rk),
		])
		var push0 := _pack_rk2_push(gs, dx, sub_dt, g_val, mn_val, paddle_vel, 0, fd_val, de_val, ds_val, paddle_x_dist, sub_t, ocean_lvl, sw_amp, b_flags)
		var cl0: int = _rd.compute_list_begin()
		_rd.compute_list_bind_compute_pipeline(cl0, _rk2_pipeline)
		_rd.compute_list_bind_uniform_set(cl0, uset0, 0)
		_rd.compute_list_set_push_constant(cl0, push0, push0.size())
		_rd.compute_list_dispatch(cl0, gx, gy, 1)
		_rd.compute_list_end()

		var uset1: RID = UniformSetCacheRD.get_cache(_rk2_shader, 0, [
			_img_uniform(0, _state_a),
			_img_uniform(1, _state_rk),
			_img_uniform(2, _bed_tex),
			_img_uniform(3, _state_b),
		])
		var push1 := _pack_rk2_push(gs, dx, sub_dt, g_val, mn_val, paddle_vel, 1, fd_val, de_val, ds_val, paddle_x_dist, sub_t + sub_dt, ocean_lvl, sw_amp, b_flags)
		var cl1: int = _rd.compute_list_begin()
		_rd.compute_list_bind_compute_pipeline(cl1, _rk2_pipeline)
		_rd.compute_list_bind_uniform_set(cl1, uset1, 0)
		_rd.compute_list_set_push_constant(cl1, push1, push1.size())
		_rd.compute_list_dispatch(cl1, gx, gy, 1)
		_rd.compute_list_end()

		var tmp: RID = _state_a
		_state_a = _state_b
		_state_b = tmp

	# 4. SWE -> 3D Particle Detachment (waterfalls & curling breaking waves)
	if use_3d and _detach_pipeline.is_valid() and _particle_pool_buf.is_valid():
		var uset_det: RID = UniformSetCacheRD.get_cache(_detach_shader, 0, [
			_img_uniform(0, _state_a),
			_img_uniform(1, _bed_tex),
			_ssbo_uniform(2, _particle_pool_buf),
			_ssbo_uniform(3, _free_buf),
			_ssbo_uniform(4, _pending_buf),
		])
		var push_det := _pack_detach_push(gs, dom_sz, origin_xz, frame_dt, t_now, p_vol, cliff_t, brk_slope, brk_spd, g_val)
		var cl_det: int = _rd.compute_list_begin()
		_rd.compute_list_bind_compute_pipeline(cl_det, _detach_pipeline)
		_rd.compute_list_bind_uniform_set(cl_det, uset_det, 0)
		_rd.compute_list_set_push_constant(cl_det, push_det, push_det.size())
		_rd.compute_list_dispatch(cl_det, gx, gy, 1)
		_rd.compute_list_end()

	# 5. Prepare smooth render surface texture + aux foam/velocity + persistent wetness
	_rd.buffer_update(_stats_buf, 0, 32, _empty_stats())
	_dispatch_render_prep(gs, frame_dt, dry_r, rain_val * 0.72)

	# 6. 3D Particle ballistic motion, boulder bounce & atomic SWE re-absorption
	if use_3d and _pt_sim_pipeline.is_valid() and _particle_pool_buf.is_valid():
		var uset_ps: RID = UniformSetCacheRD.get_cache(_pt_sim_shader, 0, [
			_ssbo_uniform(0, _particle_pool_buf),
			_img_uniform(1, _render_state_rid),
			_img_uniform(2, _bed_tex),
			_ssbo_uniform(3, _reabsorb_buf),
			_ssbo_uniform(4, _free_buf),
			_ssbo_uniform(5, _stats_buf),
		])
		var push_ps := _pack_pt_sim_push(gs, dom_sz, origin_xz, frame_dt, g_val, max_p, p_drag, 6.0, t_now)
		var cl_ps: int = _rd.compute_list_begin()
		_rd.compute_list_bind_compute_pipeline(cl_ps, _pt_sim_pipeline)
		_rd.compute_list_bind_uniform_set(cl_ps, uset_ps, 0)
		_rd.compute_list_set_push_constant(cl_ps, push_ps, push_ps.size())
		_rd.compute_list_dispatch(cl_ps, int(ceil(float(max_p) / 128.0)), 1, 1)
		_rd.compute_list_end()

	# 7. Non-blocking async GPU readback for CPU buoyancy sampling
	if do_readback and _render_state_rid.is_valid():
		_rd.texture_get_data_async(_render_state_rid, 0, _on_render_state_readback)
	if read_stats and _stats_buf.is_valid():
		_rd.buffer_get_data_async(_stats_buf, _on_stats_readback)


func _dispatch_render_prep(gs: Vector2i, dt_val: float, dry_r: float, rain_wet: float) -> void:
	var gx: int = int(ceil(float(gs.x) / 8.0))
	var gy: int = int(ceil(float(gs.y) / 8.0))
	var uset: RID = UniformSetCacheRD.get_cache(_prep_shader, 0, [
		_img_uniform(0, _state_a),
		_img_uniform(1, _bed_tex),
		_img_uniform(2, _render_state_rid),
		_img_uniform(3, _aux_state_rid),
		_img_uniform(4, _wetness_rid),
		_ssbo_uniform(5, _stats_buf),
	])
	var push := PackedByteArray()
	push.resize(48)
	push.encode_s32(0, gs.x)
	push.encode_s32(4, gs.y)
	push.encode_float(8, dry_eps)
	push.encode_float(12, desing_eps)
	push.encode_float(16, dt_val)
	push.encode_float(20, dry_r)
	push.encode_float(24, rain_wet)
	push.encode_float(28, domain_size.x / float(maxi(gs.x, 1)))
	push.encode_float(32, gravity)
	push.encode_float(36, 1.0 if enable_3d_particles else 0.0)

	var cl: int = _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _prep_pipeline)
	_rd.compute_list_bind_uniform_set(cl, uset, 0)
	_rd.compute_list_set_push_constant(cl, push, push.size())
	_rd.compute_list_dispatch(cl, gx, gy, 1)
	_rd.compute_list_end()


func _on_render_state_readback(data: PackedByteArray) -> void:
	if not data.is_empty():
		var floats: PackedFloat32Array = data.to_float32_array()
		call_deferred("_apply_readback_cpu", floats)
	else:
		call_deferred("_clear_readback_flag")


func _on_stats_readback(data: PackedByteArray) -> void:
	_apply_stats.call_deferred(data)


func _apply_stats(data: PackedByteArray) -> void:
	_stats_pending = false
	if data.size() < 32:
		return
	for i: int in 8:
		_stats[i] = data.decode_u32(i * 4)


func _apply_readback_cpu(floats: PackedFloat32Array) -> void:
	_render_cpu = floats
	_readback_pending = false


func _clear_readback_flag() -> void:
	_readback_pending = false


func _img_uniform(binding: int, rid: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	u.binding = binding
	u.add_id(rid)
	return u


func _ssbo_uniform(binding: int, rid: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	u.binding = binding
	u.add_id(rid)
	return u


func _pack_rk2_push(
	gs: Vector2i,
	dx: float,
	dt: float,
	g_val: float,
	mn_val: float,
	paddle_vel: float,
	rk_stage: int,
	fd_val: float,
	de_val: float,
	ds_val: float,
	paddle_x_dist: float,
	sim_t: float,
	ocean_lvl: float,
	sw_amp: float,
	b_flags: int
) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(80)
	b.encode_s32(0, gs.x)
	b.encode_s32(4, gs.y)
	b.encode_float(8, dx)
	b.encode_float(12, dt)
	b.encode_float(16, g_val)
	b.encode_float(20, mn_val)
	b.encode_float(24, paddle_vel)
	b.encode_s32(28, rk_stage)
	b.encode_float(32, fd_val)
	b.encode_float(36, de_val)
	b.encode_float(40, ds_val)
	b.encode_float(44, paddle_x_dist)
	b.encode_float(48, sim_t)
	b.encode_float(52, ocean_lvl)
	b.encode_float(56, sw_amp)
	b.encode_s32(60, b_flags)
	b.encode_float(64, _wind_accel.x)
	b.encode_float(68, _wind_accel.y)
	return b


func _pack_interact_push(gs: Vector2i, dom_sz: Vector2, imp_count: int, dt: float, de_val: float, rain_val: float, t_now: float) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(48)
	b.encode_s32(0, gs.x)
	b.encode_s32(4, gs.y)
	b.encode_float(8, dom_sz.x)
	b.encode_float(12, dom_sz.y)
	b.encode_s32(16, imp_count)
	b.encode_float(20, dt)
	b.encode_float(24, de_val)
	b.encode_float(28, rain_val)
	b.encode_float(32, t_now)
	b.encode_float(36, 0.0)
	b.encode_float(40, 0.0)
	b.encode_float(44, 0.0)
	return b


func _pack_reabsorb_push(gs: Vector2i, dom_sz: Vector2, origin_xz: Vector2, src_count: int, dt: float) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(32)
	b.encode_s32(0, gs.x)
	b.encode_s32(4, gs.y)
	b.encode_float(8, dom_sz.x)
	b.encode_float(12, dom_sz.y)
	b.encode_float(16, origin_xz.x)
	b.encode_float(20, origin_xz.y)
	b.encode_s32(24, src_count)
	b.encode_float(28, dt)
	return b


func _pack_detach_push(
	gs: Vector2i,
	dom_sz: Vector2,
	origin_xz: Vector2,
	dt: float,
	t_now: float,
	p_vol: float,
	cliff_t: float,
	brk_slope: float,
	brk_spd: float,
	g_val: float
) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(64)
	b.encode_s32(0, gs.x)
	b.encode_s32(4, gs.y)
	b.encode_float(8, dom_sz.x)
	b.encode_float(12, dom_sz.y)
	b.encode_float(16, origin_xz.x)
	b.encode_float(20, origin_xz.y)
	b.encode_float(24, dt)
	b.encode_float(28, t_now)
	b.encode_float(32, p_vol)
	b.encode_float(36, cliff_t)
	b.encode_float(40, brk_slope)
	b.encode_float(44, brk_spd)
	b.encode_float(48, g_val)
	return b


func _pack_pt_sim_push(
	gs: Vector2i,
	dom_sz: Vector2,
	origin_xz: Vector2,
	dt: float,
	g_val: float,
	max_p: int,
	drag_val: float,
	max_age: float,
	t_now: float
) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(48)
	b.encode_s32(0, gs.x)
	b.encode_s32(4, gs.y)
	b.encode_float(8, dom_sz.x)
	b.encode_float(12, dom_sz.y)
	b.encode_float(16, origin_xz.x)
	b.encode_float(20, origin_xz.y)
	b.encode_float(24, dt)
	b.encode_float(28, g_val)
	b.encode_u32(32, max_p)
	b.encode_float(36, drag_val)
	b.encode_float(40, max_age)
	b.encode_float(44, t_now)
	return b


# ---------- Public Interactive, Source & Physics API ----------

## Register a continuous fluid source (mode=0: inflow with target_h & velocity)
## or recirculation level regulator (mode=1: gently drains excess above target_eta).
func add_fluid_source(
	world_xz: Vector2,
	radius: float,
	target_h_or_eta: float,
	velocity_xz: Vector2 = Vector2.ZERO,
	foam: float = 0.25,
	mode: int = 0
) -> void:
	if _fluid_sources.size() >= 8:
		return
	_fluid_sources.append(PackedFloat32Array([
		world_xz.x, world_xz.y, radius, target_h_or_eta,
		velocity_xz.x, velocity_xz.y, foam, float(mode),
	]))
	_sources_dirty = true


func clear_fluid_sources() -> void:
	_fluid_sources.clear()
	_sources_dirty = true


func queue_impulse(
	world_pos: Vector3,
	radius: float = 0.45,
	radial_strength: float = 1.6,
	vel_xz: Vector2 = Vector2.ZERO,
	foam_inject: float = 0.4,
	height_delta: float = 0.0
) -> void:
	if _queued_impulses.size() >= 32:
		return
	var local_p: Vector3 = world_pos - global_position
	var u: float = (local_p.x + domain_size.x * 0.5) / domain_size.x
	var v: float = (local_p.z + domain_size.y * 0.5) / domain_size.y
	if u < -0.1 or u > 1.1 or v < -0.1 or v > 1.1:
		return
	_queued_impulses.append(PackedFloat32Array([
		clampf(u, 0.0, 1.0),
		clampf(v, 0.0, 1.0),
		radius,
		radial_strength,
		vel_xz.x,
		vel_xz.y,
		foam_inject,
		height_delta,
	]))


func trigger_solitary_wave(strength: float = 1.85) -> void:
	_solitary_strength = strength
	_solitary_timer = 0.0


func reset_water(water_level: float = -1.0) -> void:
	if water_level >= 0.0:
		initial_water_level = water_level
	var bytes: PackedByteArray = _build_initial_state_bytes(initial_water_level)
	var gs: Vector2i = grid_resolution
	var clear_p: bool = enable_3d_particles
	var max_p: int = max_particles
	_solitary_timer = -1.0
	_sim_time = 0.0
	RenderingServer.call_on_render_thread(func() -> void:
		if _rd == null or not _state_a.is_valid():
			return
		_rd.texture_update(_state_a, 0, bytes)
		_rd.texture_update(_state_b, 0, bytes)
		_rd.texture_update(_state_rk, 0, bytes)
		if clear_p and _particle_pool_buf.is_valid():
			var pz := PackedByteArray()
			pz.resize(max_p * 48)
			_rd.buffer_update(_particle_pool_buf, 0, pz.size(), pz)
			var free_bytes: PackedByteArray = _build_free_list(max_p)
			_rd.buffer_update(_free_buf, 0, free_bytes.size(), free_bytes)
			_rd.buffer_clear(_pending_buf, 0, gs.x * gs.y * 4)
			_rd.buffer_clear(_reabsorb_buf, 0, gs.x * gs.y * 16)
		if _wetness_rid.is_valid():
			_rd.texture_clear(_wetness_rid, Color(0.0, 0.0, 0.0, 0.0), 0, 1, 0, 1)
		_dispatch_render_prep(gs, 0.016, wetness_dry_rate, 0.0)
	)


func sample_water_at(world_pos: Vector3) -> Dictionary:
	var result := {
		"inside": false,
		"eta": initial_water_level,
		"depth": 0.0,
		"velocity": Vector2.ZERO,
	}
	var local_p: Vector3 = world_pos - global_position
	var u: float = (local_p.x + domain_size.x * 0.5) / domain_size.x
	var v: float = (local_p.z + domain_size.y * 0.5) / domain_size.y
	if u < 0.0 or u > 1.0 or v < 0.0 or v > 1.0:
		if is_instance_valid(_open_ocean):
			result["inside"] = true
			result["eta"] = _open_ocean.sample(Vector2(world_pos.x, world_pos.z)).x
			result["depth"] = 10.0
		return result
	result["inside"] = true

	var nx: int = grid_resolution.x
	var nz: int = grid_resolution.y
	if _render_cpu.size() < nx * nz * 4:
		var ix0: int = clampi(int(u * float(nx)), 0, nx - 1)
		var iz0: int = clampi(int(v * float(nz)), 0, nz - 1)
		var b: float = _bed_cpu[iz0 * nx + ix0] if _bed_cpu.size() == nx * nz else 0.0
		var h0: float = maxf(0.0, initial_water_level - b)
		result["eta"] = b + h0
		result["depth"] = h0
		return result

	var fx: float = clampf(u * float(nx) - 0.5, 0.0, float(nx - 1))
	var fz: float = clampf(v * float(nz) - 0.5, 0.0, float(nz - 1))
	var x0: int = int(floor(fx))
	var z0: int = int(floor(fz))
	var x1: int = mini(x0 + 1, nx - 1)
	var z1: int = mini(z0 + 1, nz - 1)
	var tx: float = fx - float(x0)
	var tz: float = fz - float(z0)

	var o00: int = (z0 * nx + x0) * 4
	var o10: int = (z0 * nx + x1) * 4
	var o01: int = (z1 * nx + x0) * 4
	var o11: int = (z1 * nx + x1) * 4

	var w00: float = (1.0 - tx) * (1.0 - tz)
	var w10: float = tx * (1.0 - tz)
	var w01: float = (1.0 - tx) * tz
	var w11: float = tx * tz

	var eta: float = _render_cpu[o00] * w00 + _render_cpu[o10] * w10 + _render_cpu[o01] * w01 + _render_cpu[o11] * w11
	var h: float = _render_cpu[o00 + 1] * w00 + _render_cpu[o10 + 1] * w10 + _render_cpu[o01 + 1] * w01 + _render_cpu[o11 + 1] * w11
	var ux: float = _render_cpu[o00 + 2] * w00 + _render_cpu[o10 + 2] * w10 + _render_cpu[o01 + 2] * w01 + _render_cpu[o11 + 2] * w11
	var vz: float = _render_cpu[o00 + 3] * w00 + _render_cpu[o10 + 3] * w10 + _render_cpu[o01 + 3] * w01 + _render_cpu[o11 + 3] * w11

	result["eta"] = eta
	result["depth"] = maxf(0.0, h)
	result["velocity"] = Vector2(ux, vz)
	return result


## The sea continuing beyond this domain, if there is one. Called by FluidOpenOceanMesh.
func set_open_ocean(ocean: FluidOpenOceanMesh) -> void:
	_open_ocean = ocean
	if _surface_mat != null:
		_surface_mat.set_shader_parameter("open_ocean", 1.0 if ocean != null else 0.0)


func get_surface_material() -> ShaderMaterial:
	return _surface_mat


func get_sim_time() -> float:
	return _sim_time


## Runtime scalability tier (0 = low, 1 = medium, 2 = high, 3 = ultra): solver accuracy and spray smoothing.
func set_quality_tier(tier: int) -> void:
	var t: int = clampi(tier, 0, 3)
	cfl = [0.45, 0.38, 0.3, 0.2][t]
	if _ssfr_effect != null:
		_ssfr_effect.max_filter_radius = [4, 6, 9, 12][t]


## Physics-driven Audio / SFX energy telemetry for external audio buses (FMOD/Wwise/Godot Audio)
func get_sfx_metrics(listener_pos: Vector3) -> Dictionary:
	var local_sample: Dictionary = sample_water_at(listener_pos)
	var eta: float = local_sample["eta"] as float
	var depth: float = local_sample["depth"] as float
	var sub_depth: float = maxf(0.0, eta - listener_pos.y) if depth > 0.01 else 0.0
	var max_spd: float = float(_stats[1]) * 0.001
	return {
		"submerged_ratio": clampf(sub_depth / 0.35, 0.0, 1.0),
		"flow_energy": clampf(max_spd / 5.5, 0.0, 1.0),
		"surf_energy": clampf(ocean_swell_amp / 0.65, 0.0, 1.0),
		"rain_level": get_effective_rain(),
	}


## Figures the GPU gathered a frame or two ago; reading them costs nothing.
func get_diagnostics() -> Dictionary:
	var cell_area: float = (domain_size.x / grid_resolution.x) * (domain_size.y / grid_resolution.y)
	var wet: bool = _stats[3] > 0
	return {
		"substeps": _last_step_substeps,
		"wet_cells": _stats[3],
		"total_volume_m3": float(_stats[2]) / 1024.0 * cell_area,
		"airborne_volume_m3": float(_stats[7]) / 1.6e7,
		"airborne_particles": _stats[6],
		"max_speed_mps": float(_stats[1]) * 0.001,
		"max_eta_m": float(_stats[4]) * 0.001 - 1000.0 if wet else 0.0,
		"min_wet_eta_m": float(_stats[5]) * 0.001 - 1000.0 if wet else 0.0,
	}


func _exit_tree() -> void:
	_gpu_ready = false
	render_state_texture.texture_rd_rid = RID()
	aux_state_texture.texture_rd_rid = RID()
	wetness_texture.texture_rd_rid = RID()
	if _ssfr_effect != null:
		_ssfr_effect.particle_pool_rid = RID()
	if _underwater_effect != null:
		_underwater_effect.render_state_rid = RID()
	var rd := _rd
	var rids: Array[RID] = [
		_state_a, _state_b, _state_rk, _bed_tex,
		_render_state_rid, _aux_state_rid, _wetness_rid, _impulse_buf,
		_particle_pool_buf, _free_buf, _pending_buf, _stats_buf, _reabsorb_buf, _source_buf,
		_rk2_pipeline, _interact_pipeline, _prep_pipeline,
		_detach_pipeline, _pt_sim_pipeline, _reabsorb_pipeline,
		_rk2_shader, _interact_shader, _prep_shader,
		_detach_shader, _pt_sim_shader, _reabsorb_shader,
	]
	_state_a = RID()
	_state_b = RID()
	_state_rk = RID()
	_bed_tex = RID()
	_render_state_rid = RID()
	_aux_state_rid = RID()
	_wetness_rid = RID()
	_impulse_buf = RID()
	_particle_pool_buf = RID()
	_free_buf = RID()
	_pending_buf = RID()
	_stats_buf = RID()
	_reabsorb_buf = RID()
	_source_buf = RID()
	if rd != null:
		RenderingServer.call_on_render_thread(func() -> void:
			for r in rids:
				if r.is_valid():
					rd.free_rid(r)
		)


var _wind_accel: Vector2 = Vector2.ZERO
var _wind_xz: Vector2 = Vector2.ZERO
var _weather_rain: float = 0.0


## Current wind (m/s, XZ) the water is responding to.
func get_wind_xz() -> Vector2:
	return _wind_xz


func get_effective_rain() -> float:
	return maxf(rain_intensity, _weather_rain)


func _update_shared_wind() -> void:
	_wind_xz = wind_velocity
	_weather_rain = 0.0
	if use_shared_wind and is_inside_tree():
		var tree := get_tree()
		var wp := tree.get_nodes_in_group("wind_provider")
		if not wp.is_empty() and is_instance_valid(wp[0]) and wp[0].has_method("sample_wind"):
			var centre := global_position + Vector3(0.0, initial_water_level + 10.0, 0.0)
			var w: Vector3 = wp[0].call("sample_wind", centre)
			_wind_xz = Vector2(w.x, w.z)
		var weather := tree.get_nodes_in_group("weather_provider")
		if not weather.is_empty() and is_instance_valid(weather[0]) and weather[0].has_method("get_weather"):
			var d: Dictionary = weather[0].call("get_weather")
			_weather_rain = float(d.get("precipitation", 0.0))
	# Bulk formula: tau / rho_w = (rho_air / rho_w) * C_d * |U| U, with Wu (1982) drag
	# C_d = (0.8 + 0.065 U) * 1e-3 for 10 m wind.
	var u := _wind_xz.length()
	var cd := (0.8 + 0.065 * u) * 1e-3
	_wind_accel = _wind_xz * (u * cd * (1.225 / 1000.0) * wind_stress_scale)
	if _surface_mat != null:
		_surface_mat.set_shader_parameter("wind_xz", _wind_xz)
