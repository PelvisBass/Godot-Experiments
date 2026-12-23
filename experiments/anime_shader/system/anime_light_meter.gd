class_name AnimeLightMeter
extends Node
## Tells the anime shader how much ambient light reaches each character, so that ambient light plus lamps can stay under
## the brightness limit. AnimeMaterial creates this node by itself in a running game.
##
## The engine does the measuring: every character carries a block of 20 pixels that is lit like any other surface, so
## whatever Godot calls ambient light is in it (sky, reflection probes, light probes of a LightmapGI, VoxelGI, SDFGI).
## Characters without a reading use the engine's ambient light directly, which looks the same but is not limited: in the
## editor, in the first frame, past 128 of them, and surfaces with a lightmap of their own.

const NEARBY: float = 10.0 # metres outside the view that are still measured on the Mobile renderer
const NAME: StringName = &"AnimeLightMeter"
const LIGHT: StringName = &"anime_light"
const SLOT: StringName = &"anime_meter"
const LOOK: float = 0.5  # seconds between looks at lightmaps, cameras and compositors
const CHECKS: int = 32   # known meshes looked at again per frame, in case their material has changed

## How much of the ambient light is left in full sunlight. Low keeps the shadows clear. Shade is not affected.
var under_sun: float = 0.35
## On the Mobile renderer a reading is taken every so many frames. Each one also draws the sun's shadow for the area
## around the characters in view, so fewer are cheaper. The light still changes smoothly in between.
var mobile_interval: int = 4
## Seconds a character takes to follow a change of light.
var settle: float = 0.12

class Meter:
	var root: Node3D                       # the skeleton, or the mesh when it has none
	var bone: int = -1
	var offset: Vector3 = Vector3.ZERO     # local to the bone or the root
	var instance: RID
	var scenario: RID
	var frames: int = 0
	var shapes: Array[GeometryInstance3D] = []

var _gpu: AnimeLightEffect.Gpu = AnimeLightEffect.Gpu.new()
var _mobile: bool = false
var _probes: Dictionary[int, AnimeMobileProbe] = {} # by instance id of the view
var _frame: int = 0
var _ready_to_give: bool = false
var _mesh: ArrayMesh = null
var _material: ShaderMaterial = null
var _meters: Array[Meter] = []
var _views: Dictionary[int, Array] = {} # by instance id of the view: the compositor and the two effects in it
var _left: float = 0.0
var _shapes: PackedInt64Array = []                 # instance ids of every mesh in the tree
var _known: Dictionary[int, bool] = {}
var _next: int = 0
var _fresh: PackedInt64Array = []
var _lightmaps: Dictionary[int, LightmapGIData] = {} # by instance id of the LightmapGI
var _baked: Dictionary[int, bool] = {}               # meshes with a lightmap of their own
var _worlds: Dictionary[int, bool] = {}
var _suns: PackedInt64Array = []
var _lamps: PackedInt64Array = []
var _check_all: bool = false
var _added: int = 0 # meters made so far

static var _texture: Texture2DRD = null # outlives this node, because materials keep it


static func get_or_create(tree: SceneTree) -> AnimeLightMeter:
	var found: AnimeLightMeter = tree.root.get_node_or_null(NodePath(NAME)) as AnimeLightMeter
	if found == null:
		found = AnimeLightMeter.new()
		found.name = NAME
		tree.root.add_child(found)
	return found


## New meshes are found by themselves. Call this after giving an AnimeMaterial to many meshes that were there before, or
## it can take a moment (32 meshes per frame) until all of them are noticed.
func refresh() -> void:
	_left = 0.0
	_check_all = true


func _ready() -> void:
	process_priority = 100 # after whatever moves the characters
	process_mode = Node.PROCESS_MODE_ALWAYS
	_mobile = RenderingServer.get_current_rendering_method() == "mobile"
	for node: Node in get_tree().root.find_children("*", "", true, false):
		_note(node)
	get_tree().node_added.connect(_note)
	if RenderingServer.get_rendering_device() == null:
		set_process(false) # Compatibility renderer: the engine's ambient light is used
		return
	var folder: String = (get_script() as Script).resource_path.get_base_dir() + "/shaders/"
	_material = ShaderMaterial.new()
	_material.shader = load(folder + ("anime_meter_mobile.gdshader" if _mobile else "anime_meter.gdshader")) as Shader
	_material.render_priority = RenderingServer.MATERIAL_RENDER_PRIORITY_MAX
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.UP, Vector3.ONE])
	_mesh = ArrayMesh.new()
	_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLE_STRIP, arrays)
	_mesh.surface_set_material(0, _material)
	_meters.resize(AnimeLightEffect.SLOTS)
	if _mobile:
		RenderingServer.call_on_render_thread(_gpu.create_mobile.bind(load(folder + "anime_meter_mobile.glsl") as RDShaderFile))
	else:
		RenderingServer.call_on_render_thread(_gpu.create.bind(load(folder + "anime_meter.glsl") as RDShaderFile))


func _process(delta: float) -> void:
	if not _ready_to_give:
		if not _gpu.light.is_valid():
			return
		if _texture == null:
			_texture = Texture2DRD.new()
		_texture.texture_rd_rid = _gpu.light
		if not _mobile:
			_material.set_shader_parameter(LIGHT, _texture)
		_ready_to_give = true
	_left -= delta
	var due: bool = _left <= 0.0
	if due:
		_left = LOOK
		_look_at_lightmaps()
	var before: int = _added
	_check_shapes()
	if due or _added != before:
		_find_views()
	var points := PackedFloat32Array()
	points.resize(AnimeLightEffect.SLOTS * 4)
	for i: int in _meters.size():
		var meter: Meter = _meters[i]
		if meter == null:
			continue
		if not is_instance_valid(meter.root) or not meter.root.is_inside_tree():
			_drop(i)
			continue
		var at: Vector3 = _point(meter)
		RenderingServer.instance_set_transform(meter.instance, Transform3D(Basis.IDENTITY, at))
		RenderingServer.instance_set_visible(meter.instance, meter.root.is_visible_in_tree())
		meter.frames += 1
		points[i * 4] = at.x
		points[i * 4 + 1] = at.y
		points[i * 4 + 2] = at.z
		points[i * 4 + 3] = 0.0 if not meter.root.is_visible_in_tree() else (2.0 if meter.frames < 3 else 1.0)
	RenderingServer.call_on_render_thread(_gpu.set_points.bind(points.to_byte_array()))
	if _mobile:
		_measure_mobile(points)
		RenderingServer.call_on_render_thread(_gpu.run_mobile.bind(RID(), 1, 1.0 - exp(-delta / maxf(settle, 0.001)), under_sun))
	for entry: Array in _views.values():
		for effect: AnimeLightEffect in entry.slice(1):
			effect.blend = 1.0 - exp(-delta / maxf(settle, 0.001))
			effect.under_sun = under_sun


func _measure_mobile(points: PackedFloat32Array) -> void:
	_frame += 1
	var fresh: bool = _meters.any(func(meter: Meter) -> bool: return meter != null and meter.frames < 6)
	if not fresh and _frame % maxi(mobile_interval, 1) != 0:
		return
	for id: int in _probes:
		var view: Viewport = instance_from_id(id) as Viewport
		var camera: Camera3D = view.get_camera_3d() if view != null else null
		if camera == null:
			continue
		var frustum: Array[Plane] = camera.get_frustum()
		var spots := PackedVector3Array()
		for i: int in _meters.size():
			if points[i * 4 + 3] > 0.5 and _meters[i].root.get_world_3d() == view.find_world_3d():
				var spot := Vector3(points[i * 4], points[i * 4 + 1], points[i * 4 + 2])
				# Close-ups have the middle of the character out of view, and others are about to walk into it.
				if frustum.all(func(side: Plane) -> bool: return side.distance_to(spot) < NEARBY):
					spots.append(spot)
		if not spots.is_empty():
			_probes[id].measure(view, spots)


func _exit_tree() -> void:
	for i: int in _meters.size():
		_drop(i)
	for entry: Array in _views.values():
		_detach(entry)
	_views.clear()
	if _texture != null:
		_texture.texture_rd_rid = RID()
	RenderingServer.call_on_render_thread(_gpu.destroy)


func _note(node: Node) -> void:
	var id: int = node.get_instance_id()
	if node is GeometryInstance3D:
		_fresh.append(id)
		if not _known.has(id):
			_known[id] = true
			_shapes.append(id)
	elif node is LightmapGI:
		if not _lightmaps.has(id):
			_lightmaps[id] = null
	elif node is WorldEnvironment:
		_worlds[id] = true
	elif node is DirectionalLight3D and not _suns.has(id):
		_suns.append(id)
	elif (node is OmniLight3D or node is SpotLight3D) and not _lamps.has(id):
		_lamps.append(id)


## Collects the lights below a node, for a meter that is not in the tree.
func note_lights(from: Node) -> void:
	for light: Node in from.find_children("*", "Light3D", true, false):
		_note(light)


## The direction towards the brightest sun in a world, or zero.
func sun_direction(world: World3D) -> Vector3:
	var best: float = 0.0
	var found := Vector3.ZERO
	for i: int in range(_suns.size() - 1, -1, -1):
		var sun: DirectionalLight3D = instance_from_id(_suns[i]) as DirectionalLight3D
		if sun == null:
			_suns.remove_at(i)
		elif sun.is_visible_in_tree() and sun.get_world_3d() == world and sun.light_energy * sun.light_color.get_luminance() > best and sun.sky_mode != DirectionalLight3D.SKY_MODE_SKY_ONLY:
			best = sun.light_energy * sun.light_color.get_luminance()
			found = sun.global_basis.z.normalized()
	return found


## The nearest lamps that reach a spot in a world, at most `most`.
func lamps_near(world: World3D, spot: Vector3, most: int) -> PackedVector3Array:
	var found: Array[Vector3] = []
	for i: int in range(_lamps.size() - 1, -1, -1):
		var lamp: Light3D = instance_from_id(_lamps[i]) as Light3D
		if lamp == null:
			_lamps.remove_at(i)
		elif lamp.is_visible_in_tree() and lamp.get_world_3d() == world and lamp.light_energy > 0.0:
			var reach: float = (lamp as OmniLight3D).omni_range if lamp is OmniLight3D else (lamp as SpotLight3D).spot_range
			var at: Vector3 = lamp.get_global_transform_interpolated().origin
			if at.distance_to(spot) < reach + 0.3:
				found.append(at)
	if found.size() > most:
		found.sort_custom(func(a: Vector3, b: Vector3) -> bool: return a.distance_squared_to(spot) < b.distance_squared_to(spot))
		found.resize(most)
	return PackedVector3Array(found)


func _check_shapes() -> void:
	if _check_all:
		_check_all = false
		_fresh = _shapes.duplicate()
	for id: int in _fresh:
		_check(instance_from_id(id) as GeometryInstance3D)
	_fresh.clear()
	for i: int in mini(CHECKS, _shapes.size()):
		_next = wrapi(_next, 0, _shapes.size())
		var shape: GeometryInstance3D = instance_from_id(_shapes[_next]) as GeometryInstance3D
		if shape == null: # freed: the last one takes its place
			_known.erase(_shapes[_next])
			_shapes[_next] = _shapes[-1]
			_shapes.resize(_shapes.size() - 1)
			if _shapes.is_empty():
				return
			continue
		_check(shape)
		_next += 1


## Gives a mesh with an AnimeMaterial its row, or takes the row back when the material is gone.
func _check(shape: GeometryInstance3D) -> void:
	if shape == null or not shape.is_inside_tree():
		return
	var materials: Array[AnimeMaterial] = _materials(shape)
	var before: Variant = shape.get_instance_shader_parameter(SLOT)
	if materials.is_empty():
		if before is int and int(before) >= 0:
			_leave(shape, before)
		return
	for material: AnimeMaterial in materials:
		if material.get_shader_parameter(LIGHT) != _texture:
			material.set_shader_parameter(LIGHT, _texture)
		material.sync_outline()
	var root: Node3D = shape
	if shape is MeshInstance3D:
		var bones: Skeleton3D = shape.get_node_or_null((shape as MeshInstance3D).skeleton) as Skeleton3D
		if bones != null:
			root = bones
	var index: int = -1
	if not _baked.has(shape.get_instance_id()):
		index = _meters.find_custom(func(meter: Meter) -> bool: return meter != null and meter.root == root)
		if index < 0:
			index = _meters.find(null)
			if index >= 0:
				_meters[index] = _add(root, shape, index)
				_added += 1
		if index >= 0 and not _meters[index].shapes.has(shape):
			_meters[index].shapes.append(shape)
	if before is int and int(before) >= 0 and before != index:
		_leave(shape, before)
	if before != index:
		shape.set_instance_shader_parameter(SLOT, index)


func _leave(shape: GeometryInstance3D, index: int) -> void:
	shape.set_instance_shader_parameter(SLOT, -1)
	var meter: Meter = _meters[index] if index < _meters.size() else null
	if meter != null:
		meter.shapes.erase(shape)
		if meter.shapes.is_empty():
			_drop(index)


func _look_at_lightmaps() -> void:
	var changed: bool = false
	for id: int in _lightmaps.keys():
		var node: LightmapGI = instance_from_id(id) as LightmapGI
		if node == null:
			_lightmaps.erase(id)
			changed = true
		elif _lightmaps[id] != node.light_data:
			_lightmaps[id] = node.light_data
			changed = true
	if changed:
		_baked.clear()
		_check_all = true
		for id: int in _lightmaps:
			var data: LightmapGIData = _lightmaps[id]
			for i: int in (data.get_user_count() if data != null else 0):
				var user: Node = (instance_from_id(id) as LightmapGI).get_node_or_null(data.get_user_path(i))
				if user != null:
					_baked[user.get_instance_id()] = true
	# Light probes only reach dynamic objects. Without any, static saves VoxelGI from tracking the meter.
	var probes: bool = _lightmaps.values().any(func(data: LightmapGIData) -> bool: return data != null)
	for meter: Meter in _meters:
		if meter != null:
			RenderingServer.instance_geometry_set_flag(meter.instance, RenderingServer.INSTANCE_FLAG_USE_DYNAMIC_GI, probes)
			RenderingServer.instance_geometry_set_flag(meter.instance, RenderingServer.INSTANCE_FLAG_USE_BAKED_LIGHT, not probes)


func _materials(shape: GeometryInstance3D) -> Array[AnimeMaterial]:
	var found: Array[Material] = [shape.material_override]
	var mesh: Mesh = null
	if shape.material_override == null and shape is MeshInstance3D:
		for i: int in (shape as MeshInstance3D).get_surface_override_material_count():
			found.append((shape as MeshInstance3D).get_active_material(i))
	elif shape.material_override == null and shape is MultiMeshInstance3D and (shape as MultiMeshInstance3D).multimesh != null:
		mesh = (shape as MultiMeshInstance3D).multimesh.mesh
	if mesh != null:
		for i: int in mesh.get_surface_count():
			found.append(mesh.surface_get_material(i))
	var anime: Array[AnimeMaterial] = []
	for material: Material in found:
		if material is AnimeMaterial:
			anime.append(material)
	return anime


## Measures at two thirds of the height, on the bone closest to that spot, so that animations carry it along.
func _add(root: Node3D, shape: GeometryInstance3D, index: int) -> Meter:
	var made := Meter.new()
	made.root = root
	var skeleton: Skeleton3D = root as Skeleton3D
	var box: AABB = shape.get_aabb()
	if skeleton != null:
		for i: int in skeleton.get_bone_count():
			var joint: Vector3 = skeleton.get_bone_global_rest(i).origin
			box = AABB(joint, Vector3.ZERO) if i == 0 else box.expand(joint)
	var spot: Vector3 = box.position + box.size * Vector3(0.5, 0.66, 0.5)
	made.offset = spot
	if skeleton != null:
		var nearest: float = INF
		for i: int in skeleton.get_bone_count():
			var away: float = skeleton.get_bone_global_rest(i).origin.distance_to(spot)
			if away < nearest:
				nearest = away
				made.bone = i
		if made.bone >= 0:
			made.offset = skeleton.get_bone_global_rest(made.bone).affine_inverse() * spot
	made.scenario = root.get_world_3d().scenario
	made.instance = RenderingServer.instance_create2(_mesh.get_rid(), made.scenario)
	var reach: float = maxf((root.global_basis * box.size).length() * 0.5, 0.1)
	RenderingServer.instance_set_custom_aabb(made.instance, AABB(Vector3.ONE * -reach, Vector3.ONE * reach * 2.0))
	RenderingServer.instance_set_layer_mask(made.instance, shape.layers)
	RenderingServer.instance_geometry_set_flag(made.instance, RenderingServer.INSTANCE_FLAG_IGNORE_OCCLUSION_CULLING, true)
	RenderingServer.instance_geometry_set_cast_shadows_setting(made.instance, RenderingServer.SHADOW_CASTING_SETTING_OFF)
	RenderingServer.instance_geometry_set_shader_parameter(made.instance, &"meter", index)
	var probes: bool = _lightmaps.values().any(func(data: LightmapGIData) -> bool: return data != null)
	RenderingServer.instance_geometry_set_flag(made.instance, RenderingServer.INSTANCE_FLAG_USE_DYNAMIC_GI, probes)
	RenderingServer.instance_geometry_set_flag(made.instance, RenderingServer.INSTANCE_FLAG_USE_BAKED_LIGHT, not probes)
	# Above the character, or its own hair would shade it.
	RenderingServer.instance_geometry_set_shader_parameter(made.instance, &"sun_height", (root.global_basis * box.size).y * 0.34 + 0.3)
	return made


func _point(meter: Meter) -> Vector3:
	if meter.bone < 0:
		return meter.root.get_global_transform_interpolated() * meter.offset
	var skeleton: Skeleton3D = meter.root as Skeleton3D
	return skeleton.get_global_transform_interpolated() * (skeleton.get_bone_global_pose(meter.bone) * meter.offset)


func _drop(index: int) -> void:
	var meter: Meter = _meters[index]
	if meter != null:
		RenderingServer.free_rid(meter.instance)
		for shape: Variant in meter.shapes: # may be freed already
			if is_instance_valid(shape):
				(shape as GeometryInstance3D).set_instance_shader_parameter(SLOT, -1)
		_meters[index] = null


## The effects belong into the compositor that the view already uses: the camera's, or that of the environment.
func _find_views() -> void:
	var wanted: Dictionary[int, Viewport] = {}
	for meter: Meter in _meters:
		if meter != null and is_instance_valid(meter.root) and meter.root.is_inside_tree():
			wanted[meter.root.get_viewport().get_instance_id()] = meter.root.get_viewport()
	if _mobile:
		for id: int in _probes.keys():
			if not wanted.has(id):
				_probes[id].queue_free()
				_probes.erase(id)
		for id: int in wanted:
			if not _probes.has(id):
				_probes[id] = AnimeMobileProbe.new(_gpu)
				add_child(_probes[id])
		return
	for id: int in _views.keys():
		if not wanted.has(id):
			_detach(_views[id])
			_views.erase(id)
	for id: int in wanted:
		var view: Viewport = wanted[id]
		var camera: Camera3D = view.get_camera_3d()
		if camera == null:
			continue
		var compositor: Compositor = camera.compositor
		if compositor == null:
			var owner_of: WorldEnvironment = null
			for world: int in _worlds.keys():
				var node: WorldEnvironment = instance_from_id(world) as WorldEnvironment
				if node == null:
					_worlds.erase(world)
				elif node.is_inside_tree() and node.get_viewport() == view:
					owner_of = node
			if owner_of != null and owner_of.compositor == null:
				owner_of.compositor = Compositor.new()
			if owner_of == null:
				camera.compositor = Compositor.new()
			compositor = owner_of.compositor if owner_of != null else camera.compositor
		var entry: Array = _views.get(id, [])
		if not entry.is_empty() and entry[0] == compositor and compositor.compositor_effects.has(entry[1]) and compositor.compositor_effects.has(entry[2]):
			continue
		_detach(entry)
		entry = [compositor, AnimeLightEffect.new(_gpu, false), AnimeLightEffect.new(_gpu, true)]
		_views[id] = entry
		# The reading comes first after the transparent pass, before other effects use the picture.
		var effects: Array[CompositorEffect] = [entry[1], entry[2]]
		effects.append_array(compositor.compositor_effects)
		compositor.compositor_effects = effects


func _detach(entry: Array) -> void:
	if entry.is_empty() or not is_instance_valid(entry[0]):
		return
	var compositor: Compositor = entry[0]
	var effects: Array[CompositorEffect] = compositor.compositor_effects.duplicate()
	effects.erase(entry[1])
	effects.erase(entry[2])
	compositor.compositor_effects = effects
