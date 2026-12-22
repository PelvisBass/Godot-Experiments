class_name WeatherCompute
extends RefCounted
## Compute shaders and the GPU objects they need, freed together with this object.
## Everything except creating and dropping it has to happen on the render thread.

var rd: RenderingDevice

var _owned: Array[RID] = []
var _shaders: Dictionary[StringName, RID] = {}
var _pipelines: Dictionary[StringName, RID] = {}
var _samplers: Dictionary[bool, RID] = {}


func _notification(what: int) -> void:
	if what != NOTIFICATION_PREDELETE or rd == null:
		return
	var device := rd
	var doomed := _owned.duplicate()
	doomed.reverse()
	RenderingServer.call_on_render_thread(func() -> void:
		for rid: RID in doomed:
			device.free_rid(rid))


## Loads shaders/<name>.glsl for every name. False without a RenderingDevice or when one does not compile.
func load_kernels(names: Array[StringName]) -> bool:
	rd = RenderingServer.get_rendering_device()
	if rd == null:
		return false
	var folder := (get_script() as Script).resource_path.get_base_dir().path_join("shaders")
	for kernel: StringName in names:
		var spirv := (load(folder.path_join(kernel + ".glsl")) as RDShaderFile).get_spirv()
		if not spirv.compile_error_compute.is_empty():
			push_error("%s.glsl: %s" % [kernel, spirv.compile_error_compute])
			return false
		_shaders[kernel] = _keep(rd.shader_create_from_spirv(spirv))
		_pipelines[kernel] = _keep(rd.compute_pipeline_create(_shaders[kernel]))
	for wraps: bool in [false, true]:
		var state := RDSamplerState.new()
		state.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT if wraps else RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
		state.repeat_v = state.repeat_u
		_samplers[wraps] = _keep(rd.sampler_create(state))
	return true


func texture(side: int, format: RenderingDevice.DataFormat, start: Color = Color(0.0, 0.0, 0.0, 0.0)) -> RID:
	var description := RDTextureFormat.new()
	description.width = side
	description.height = side
	description.format = format
	description.usage_bits = (RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
			| RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT)
	var rid := _keep(rd.texture_create(description, RDTextureView.new()))
	rd.texture_clear(rid, start, 0, 1, 0, 1)
	return rid


func buffer(bytes: int) -> RID:
	return _keep(rd.storage_buffer_create(bytes))


## Uniforms are bound in the order they are given.
func run(kernel: StringName, uniforms: Array[RDUniform], side: int, push: PackedByteArray = PackedByteArray()) -> void:
	for i: int in uniforms.size():
		uniforms[i].binding = i
	var list := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(list, _pipelines[kernel])
	rd.compute_list_bind_uniform_set(list, UniformSetCacheRD.get_cache(_shaders[kernel], 0, uniforms), 0)
	if not push.is_empty():
		rd.compute_list_set_push_constant(list, push, push.size())
	var groups := ceili(side / 8.0)
	rd.compute_list_dispatch(list, groups, groups, 1)
	rd.compute_list_end()


## A texture to read from, unfiltered. `wraps` for the ground maps, which repeat.
func sampled(from: RID, wraps: bool = false) -> RDUniform:
	var uniform := RDUniform.new()
	uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	uniform.add_id(_samplers[wraps])
	uniform.add_id(from)
	return uniform


static func image(target: RID) -> RDUniform:
	return _uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, target)


static func storage(from: RID) -> RDUniform:
	return _uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, from)


static func _uniform(type: RenderingDevice.UniformType, rid: RID) -> RDUniform:
	var uniform := RDUniform.new()
	uniform.uniform_type = type
	uniform.add_id(rid)
	return uniform


func _keep(rid: RID) -> RID:
	_owned.append(rid)
	return rid
