class_name DropMapRenderer
extends RefCounted
## Draws the drops of a GlassRain into a repeating texture with mipmaps. GPU work only, no simulation.

const GROUP_SIZE: int = 8
const BYTES_PER_DROP: int = 32
const FILM_SECONDS: float = 5.0
const FILM_DRYING: float = 0.006 # mm per second

## Give this to materials. It stays the same object when the resolution changes.
var texture: Texture2DRD = Texture2DRD.new()

var _rd: RenderingDevice = null
var _size: int = 0
var _max_drops: int = 0
var _owned: Array[RID] = []
var _draw_pipeline: RID
var _resolve_pipeline: RID
var _mips_pipeline: RID
var _resolve_shader: RID
var _mips_shader: RID
var _drops: RID
var _drops_set: RID
var _heights_target: RID
var _map: RID
var _resolve_sets: Array[RID] = []
var _mips_sets: Array[RID] = []
var _odd: int = 0


func _init(size: int, max_drops: int) -> void:
	_size = size
	_max_drops = max_drops
	RenderingServer.call_on_render_thread(_create)


## `drops` holds BYTES_PER_DROP for each drop, in the layout of drops_draw.glsl.
func render(drops: PackedByteArray, tile: float, now: float, delta: float) -> void:
	RenderingServer.call_on_render_thread(_render.bind(drops, tile, now, delta))


## Call before letting go of this object.
func release() -> void:
	texture.texture_rd_rid = RID()
	RenderingServer.call_on_render_thread(_free_all)


func _create() -> void:
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		push_error("Rain on glass needs the Forward+ or Mobile renderer.")
		return
	var draw_shader: RID = _load_shader("drops_draw")
	_resolve_shader = _load_shader("drops_resolve")
	_mips_shader = _load_shader("drops_mips")
	if not (draw_shader.is_valid() and _resolve_shader.is_valid() and _mips_shader.is_valid()):
		_rd = null
		return
	_resolve_pipeline = _keep(_rd.compute_pipeline_create(_resolve_shader))
	_mips_pipeline = _keep(_rd.compute_pipeline_create(_mips_shader))

	var half: RenderingDevice.DataFormat = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
	var single: RenderingDevice.DataFormat = RenderingDevice.DATA_FORMAT_R16_SFLOAT
	var heights: RID = _make_texture(half, 1, RenderingDevice.TEXTURE_USAGE_COLOR_ATTACHMENT_BIT)
	var film: Array[RID] = [_make_texture(single, 1), _make_texture(single, 1)]
	var levels: int = roundi(log(float(_size)) / log(2.0)) + 1
	_map = _make_texture(half, levels, RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT)

	_heights_target = _keep(_rd.framebuffer_create([heights]))
	var blend := RDPipelineColorBlendState.new()
	var add := RDPipelineColorBlendStateAttachment.new()
	add.enable_blend = true
	add.src_color_blend_factor = RenderingDevice.BLEND_FACTOR_ONE
	add.dst_color_blend_factor = RenderingDevice.BLEND_FACTOR_ONE
	add.src_alpha_blend_factor = RenderingDevice.BLEND_FACTOR_ONE
	add.dst_alpha_blend_factor = RenderingDevice.BLEND_FACTOR_ONE
	blend.attachments = [add]
	_draw_pipeline = _keep(_rd.render_pipeline_create(draw_shader, _rd.framebuffer_get_format(_heights_target), -1,
			RenderingDevice.RENDER_PRIMITIVE_TRIANGLES, RDPipelineRasterizationState.new(),
			RDPipelineMultisampleState.new(), RDPipelineDepthStencilState.new(), blend))

	_drops = _keep(_rd.storage_buffer_create(_max_drops * BYTES_PER_DROP))
	_drops_set = _keep(_rd.uniform_set_create([_uniform(0, RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, _drops)], draw_shader, 0))
	var level_views: Array[RID] = []
	for level: int in levels:
		level_views.append(_keep(_rd.texture_create_shared_from_slice(RDTextureView.new(), _map, 0, level)))
	for i: int in 2:
		_resolve_sets.append(_keep(_rd.uniform_set_create([
			_image(0, heights), _image(1, film[i]), _image(2, film[1 - i]), _image(3, level_views[0]),
		], _resolve_shader, 0)))
	for level: int in range(1, levels):
		_mips_sets.append(_keep(_rd.uniform_set_create([
			_image(0, level_views[level - 1]), _image(1, level_views[level]),
		], _mips_shader, 0)))
	texture.texture_rd_rid = _map


func _render(drops: PackedByteArray, tile: float, now: float, delta: float) -> void:
	if _rd == null:
		return
	@warning_ignore("integer_division")
	var count: int = drops.size() / BYTES_PER_DROP
	if count > 0:
		_rd.buffer_update(_drops, 0, drops.size(), drops)
	var draw_push: PackedByteArray = PackedFloat32Array([tile, now, tile / float(_size), 0.0]).to_byte_array()
	var draw: int = _rd.draw_list_begin(_heights_target, RenderingDevice.DRAW_CLEAR_COLOR_ALL, PackedColorArray([Color(0, 0, 0, 0)]))
	if count > 0:
		_rd.draw_list_bind_render_pipeline(draw, _draw_pipeline)
		_rd.draw_list_bind_uniform_set(draw, _drops_set, 0)
		_rd.draw_list_set_push_constant(draw, draw_push, draw_push.size())
		_rd.draw_list_draw(draw, false, count * 4, 6)
	_rd.draw_list_end()

	var texel_mm: float = tile / float(_size) * 1000.0
	var film_push: PackedByteArray = PackedFloat32Array([texel_mm, exp(-delta / FILM_SECONDS), FILM_DRYING * delta, 0.0]).to_byte_array()
	var compute: int = _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(compute, _resolve_pipeline)
	_rd.compute_list_bind_uniform_set(compute, _resolve_sets[_odd], 0)
	_rd.compute_list_set_push_constant(compute, film_push, film_push.size())
	@warning_ignore("integer_division")
	var all_groups: int = _size / GROUP_SIZE
	_rd.compute_list_dispatch(compute, all_groups, all_groups, 1)
	_odd = 1 - _odd
	_rd.compute_list_bind_compute_pipeline(compute, _mips_pipeline)
	var side: int = _size
	for level_set: RID in _mips_sets:
		side = maxi(side >> 1, 1)
		_rd.compute_list_add_barrier(compute)
		_rd.compute_list_bind_uniform_set(compute, level_set, 0)
		var groups: int = ceili(float(side) / float(GROUP_SIZE))
		_rd.compute_list_dispatch(compute, groups, groups, 1)
	_rd.compute_list_end()


func _free_all() -> void:
	if _rd != null:
		_owned.reverse()
		for rid: RID in _owned:
			_rd.free_rid(rid)
	_owned.clear()
	_rd = null


func _load_shader(file: String) -> RID:
	var folder: String = (get_script() as Script).resource_path.get_base_dir().path_join("shaders")
	var spirv: RDShaderSPIRV = (load(folder.path_join(file + ".glsl")) as RDShaderFile).get_spirv()
	var problem: String = spirv.compile_error_vertex + spirv.compile_error_fragment + spirv.compile_error_compute
	if not problem.is_empty():
		push_error("%s.glsl: %s" % [file, problem])
		return RID()
	return _keep(_rd.shader_create_from_spirv(spirv))


func _make_texture(format: RenderingDevice.DataFormat, levels: int, extra_usage: int = 0) -> RID:
	var description := RDTextureFormat.new()
	description.width = _size
	description.height = _size
	description.mipmaps = levels
	description.format = format
	description.usage_bits = (RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
			| RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT | extra_usage)
	var rid: RID = _keep(_rd.texture_create(description, RDTextureView.new()))
	_rd.texture_clear(rid, Color(0, 0, 0, 0), 0, levels, 0, 1)
	return rid


func _image(binding: int, rid: RID) -> RDUniform:
	return _uniform(binding, RenderingDevice.UNIFORM_TYPE_IMAGE, rid)


func _uniform(binding: int, type: RenderingDevice.UniformType, rid: RID) -> RDUniform:
	var uniform := RDUniform.new()
	uniform.binding = binding
	uniform.uniform_type = type
	uniform.add_id(rid)
	return uniform


func _keep(rid: RID) -> RID:
	_owned.append(rid)
	return rid
