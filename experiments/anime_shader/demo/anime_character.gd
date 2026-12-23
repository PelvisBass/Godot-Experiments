class_name AnimeCharacter
extends Node3D
## Loads a character folder: <name>.glb, textures/ and setup.json, which says how each material looks, how the body
## stands and which bones swing. Then keeps it alive: breathing, blinking, looking around.

var materials: Dictionary[String, AnimeMaterial] = {}
var skeleton: Skeleton3D = null
var title: String = ""
## Where the character looks when something is worth looking at.
var look_target: Node3D = null
## Blowing on hair and cloth, in m/s.
var wind: Vector3 = Vector3.ZERO

var _axes: Quaternion = Quaternion.IDENTITY # from the skeleton's axes to the model's
var _folder: String = ""
var _setup: Dictionary = {}
var _springs: SpringBoneSimulator3D = null
var _time: float = 0.0
var _rest: Dictionary[int, Quaternion] = {}
static var _closed: Dictionary[Mesh, ArrayMesh] = {} # meshes prepared for outlines, by the one they were made from
var _moods: Array[Array] = [] # mesh, shape index, weight
var _blink: Array[Array] = []
var _until_blink: float = 1.5
var _parts: Array[MeshInstance3D] = []
var _plain: Dictionary[String, StandardMaterial3D] = {}


static func open(folder: String) -> AnimeCharacter:
	var made := AnimeCharacter.new()
	made._folder = folder
	made._setup = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("setup.json")))
	made._build()
	return made


func _build() -> void:
	title = _setup["title"]
	_time = float(hash(title) % 100)
	var model: Node3D = (load(_folder.path_join(_setup["model"])) as PackedScene).instantiate()
	model.rotation_degrees.y = _setup.get("turn", 0.0)
	add_child(model)
	skeleton = model.find_children("*", "Skeleton3D", true, false)[0]
	_axes = _axes_below(model)
	for node: Node in model.find_children("*", "MeshInstance3D", true, false):
		_dress(node as MeshInstance3D)
	set_pose("relaxed")
	_add_look()
	_add_springs(_setup.get("springs", []))
	var face := AnimeFace.new()
	skeleton.add_child(face)
	face.bone_name = _setup["head"]
	var middle: Array = _setup.get("head_middle", [0.0, 0.08, 0.0])
	face.offset = Vector3(middle[0], middle[1], middle[2])


func has_pose(id: String) -> bool:
	return (_setup["poses"] as Dictionary).has(id)


func set_pose(id: String) -> void:
	skeleton.reset_bone_poses()
	_take_pose(_setup["poses"][id])
	for bone: String in _setup.get("alive", {}):
		var index: int = skeleton.find_bone(bone)
		_rest[index] = skeleton.get_bone_pose_rotation(index)


## Middle of the head in world space.
func head_position() -> Vector3:
	return skeleton.global_transform * skeleton.get_bone_global_pose(skeleton.find_bone(_setup["head"])) * Vector3(0.0, 0.08, 0.0)


## Where an umbrella belongs: in the fist.
func hand_position() -> Vector3:
	var sum := Vector3.ZERO
	var around: Array = _setup["umbrella_hand"] # bones on all sides of the pole
	for bone: String in around:
		sum += bone_position(bone)
	return sum / float(around.size())


func bone_position(bone: String) -> Vector3:
	return skeleton.global_transform * skeleton.get_bone_global_pose(skeleton.find_bone(bone)).origin


## Shows the same textures with Godot's ordinary material, to compare.
func show_plain(plain: bool) -> void:
	for part: MeshInstance3D in _parts:
		for i: int in part.mesh.get_surface_count():
			var original: Material = part.mesh.surface_get_material(i)
			var id: String = original.resource_name if original != null else ""
			if materials.has(id):
				part.set_surface_override_material(i, _plain_version(id) if plain else materials[id])


func _process(delta: float) -> void:
	_time += delta
	var alive: Dictionary = _setup.get("alive", {})
	for bone: String in alive:
		var index: int = skeleton.find_bone(bone)
		var move: Array = alive[bone] # degrees around x, y, z, seconds per round, share of a round it lags behind
		var phase: float = sin(TAU * (_time / float(move[3]) + float(move[4])))
		_turn_bone(index, Vector3(move[0], move[1], move[2]) * phase, _rest[index])
	_until_blink -= delta
	if _until_blink < -0.16:
		_until_blink = randf_range(1.8, 5.0) if randf() > 0.15 else 0.12
	var closed: float = smoothstep(0.0, 0.06, -_until_blink) * smoothstep(0.16, 0.09, -_until_blink)
	for entry: Array in _blink:
		(entry[0] as MeshInstance3D).set_blend_shape_value(entry[1], closed * float(entry[2]))
	if _springs != null:
		var flutter: float = 0.65 + 0.35 * sin(_time * 2.3) * sin(_time * 1.1 + 0.7) + 0.25 * sin(_time * 6.1)
		_springs.external_force = wind * flutter * float(_setup.get("wind_catch", 0.06))


func _dress(part: MeshInstance3D) -> void:
	_parts.append(part)
	if not _closed.has(part.mesh):
		_closed[part.mesh] = AnimeOutlineMesh.close_gaps(part.mesh)
	if _closed[part.mesh] != null:
		part.mesh = _closed[part.mesh]
	part.layers = 1 << 18 # the weather keeps lying snow and drips off this layer
	for i: int in part.mesh.get_surface_count():
		var original: Material = part.mesh.surface_get_material(i)
		var id: String = original.resource_name if original != null else ""
		if not materials.has(id):
			materials[id] = _build_material(id)
		part.set_surface_override_material(i, materials[id])
	var shapes: Dictionary = _setup.get("shapes", {}).get(String(part.name), {})
	for shape: String in shapes:
		var index: int = part.find_blend_shape_by_name(shape)
		if index >= 0:
			part.set_blend_shape_value(index, shapes[shape])
	var blink: Dictionary = _setup.get("blink", {})
	for shape: String in blink:
		var index: int = part.find_blend_shape_by_name(shape)
		if index >= 0:
			_blink.append([part, index, blink[shape]])


func _build_material(id: String) -> AnimeMaterial:
	var made := AnimeMaterial.new()
	made.resource_name = id
	var values: Dictionary = {}
	for group: String in _setup["materials"]: # later entries refine earlier ones
		if id.match(group):
			values.merge(_setup["materials"][group], true)
	for key: String in values:
		var value: Variant = values[key]
		if value is String and key != "surface" and key != "through":
			value = load(_folder.path_join("textures").path_join(value))
		elif value is Array:
			value = Color(value[0], value[1], value[2], value[3] if (value as Array).size() > 3 else 1.0)
		match key:
			"surface":
				made.surface = AnimeMaterial.Surface[String(value).to_upper()]
			"through":
				made.through = AnimeMaterial.Through[String(value).to_upper()]
			"both_sides":
				made.both_sides = value
			"priority":
				made.render_priority = int(value)
			"outline_width", "outline_color", "outline_mask", "through_strength", "through_mask", \
			"fringe_shadow", "takes_fringe_shadow":
				made.set(key, value)
			_:
				made.set_shader_parameter(key, value)
	made.refresh_outline()
	return made


## How clearly eyes and brows show through the hair.
func show_through_hair(strength: float) -> void:
	for material: AnimeMaterial in materials.values():
		if material.through == AnimeMaterial.Through.HAIR:
			material.through_strength = strength


func _plain_version(id: String) -> StandardMaterial3D:
	if not _plain.has(id):
		var from: AnimeMaterial = materials[id]
		var made := StandardMaterial3D.new()
		made.albedo_texture = from.get_shader_parameter(&"albedo_tex")
		var tint: Variant = from.get_shader_parameter(&"albedo")
		if tint is Color:
			made.albedo_color = tint
		if from.get_shader_parameter(&"normal_tex") != null:
			made.normal_enabled = true
			made.normal_texture = from.get_shader_parameter(&"normal_tex")
		made.roughness = 0.75
		made.render_priority = from.render_priority
		made.cull_mode = BaseMaterial3D.CULL_DISABLED if from.both_sides else BaseMaterial3D.CULL_BACK
		match from.surface:
			AnimeMaterial.Surface.CUTOUT:
				made.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
			AnimeMaterial.Surface.BLEND:
				made.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
				if from.get_shader_parameter(&"alpha_tex") != null: # the ordinary material has no separate alpha map
					made.albedo_color.a = 0.0
		_plain[id] = made
	return _plain[id]


## Each step either points a bone along a direction or turns it by degrees, both in the model's own axes.
func _take_pose(pose: Dictionary) -> void:
	for step: Dictionary in pose.get("steps", []):
		var index: int = skeleton.find_bone(step["bone"])
		if index < 0:
			push_warning("%s has no bone %s" % [title, step["bone"]])
			continue
		if step.has("aim"):
			var at: Array = step["aim"]
			var child: int = skeleton.find_bone(step["child"]) if step.has("child") else skeleton.get_bone_children(index)[0]
			var from: Vector3 = _axes * (skeleton.get_bone_global_pose(child).origin - skeleton.get_bone_global_pose(index).origin).normalized()
			_turn_bone_by(index, Quaternion(from, Vector3(at[0], at[1], at[2]).normalized()))
		else:
			var by: Array = step["turn"]
			_turn_bone(index, Vector3(by[0], by[1], by[2]), skeleton.get_bone_pose_rotation(index))


func _turn_bone(index: int, degrees: Vector3, from: Quaternion) -> void:
	skeleton.set_bone_pose_rotation(index, from)
	_turn_bone_by(index, Quaternion.from_euler(degrees * PI / 180.0))


func _turn_bone_by(index: int, turn: Quaternion) -> void:
	var parent: int = skeleton.get_bone_parent(index)
	var frame: Quaternion = skeleton.get_bone_global_pose(parent).basis.get_rotation_quaternion() if parent >= 0 else Quaternion.IDENTITY
	turn = _axes.inverse() * turn * _axes # from the model's axes to the skeleton's
	skeleton.set_bone_pose_rotation(index, frame.inverse() * turn * frame * skeleton.get_bone_pose_rotation(index))


func _axes_below(model: Node3D) -> Quaternion:
	var turned := Basis.IDENTITY
	var node: Node3D = skeleton
	while node != model:
		turned = node.basis.orthonormalized() * turned
		node = node.get_parent() as Node3D
	return turned.get_rotation_quaternion()


## The bone's own axis that points most along `direction`, given in the model's axes.
func _closest_axis(bone: int, direction: Vector3) -> int:
	var local: Vector3 = (_axes * skeleton.get_bone_global_pose(bone).basis.get_rotation_quaternion()).inverse() * direction
	var axis: int = local.abs().max_axis_index()
	return axis * 2 + (0 if local[axis] > 0.0 else 1)


func _add_look() -> void:
	look_target = Node3D.new()
	add_child(look_target)
	look_target.position = Vector3(0.0, 1.4, 2.0)
	var ahead := Vector3(0.0, 0.0, -1.0 if _setup.get("turn", 0.0) == 180.0 else 1.0)
	for entry: Array in _setup.get("look", []): # bone, limit in degrees, share of the way
		var look := LookAtModifier3D.new()
		skeleton.add_child(look)
		look.bone_name = entry[0]
		look.forward_axis = _closest_axis(skeleton.find_bone(entry[0]), ahead) as SkeletonModifier3D.BoneAxis
		look.primary_rotation_axis = (_closest_axis(skeleton.find_bone(entry[0]), Vector3.UP) / 2) as Vector3.Axis
		look.use_angle_limitation = true
		look.symmetry_limitation = true
		look.primary_limit_angle = deg_to_rad(float(entry[1]) * 2.0)
		look.primary_damp_threshold = 0.4
		look.secondary_limit_angle = deg_to_rad(float(entry[1]) * 1.1)
		look.secondary_damp_threshold = 0.4
		look.influence = entry[2]
		look.duration = 0.6
		look.target_node = look.get_path_to(look_target)


func _add_springs(groups: Array) -> void:
	if groups.is_empty():
		return
	_springs = SpringBoneSimulator3D.new()
	skeleton.add_child(_springs)
	for entry: Array in _setup.get("spring_colliders", []): # bone, x, y, z, radius
		var ball := SpringBoneCollisionSphere3D.new()
		_springs.add_child(ball)
		ball.bone_name = entry[0]
		ball.position_offset = Vector3(entry[1], entry[2], entry[3])
		ball.radius = entry[4]
	var chains: Array[Array] = []
	for group: Dictionary in groups:
		for bone: int in skeleton.get_bone_count():
			var name_: String = skeleton.get_bone_name(bone)
			if not name_.match(group["bones"]):
				continue
			var parent: int = skeleton.get_bone_parent(bone)
			if parent >= 0 and skeleton.get_bone_name(parent).match(group.get("inside", group["bones"])):
				continue # not the start of a chain
			var last: int = bone
			while not skeleton.get_bone_children(last).is_empty():
				last = skeleton.get_bone_children(last)[0]
			chains.append([bone, last, group])
	_springs.setting_count = chains.size()
	for i: int in chains.size():
		var group: Dictionary = chains[i][2]
		_springs.set_root_bone(i, chains[i][0])
		_springs.set_end_bone(i, chains[i][1])
		_springs.set_extend_end_bone(i, true)
		_springs.set_end_bone_length(i, 0.05)
		_springs.set_radius(i, group.get("radius", 0.02))
		_springs.set_stiffness(i, group.get("stiffness", 1.0))
		_springs.set_drag(i, group.get("drag", 0.4))
		_springs.set_gravity(i, group.get("gravity", 0.0))
		_springs.set_enable_all_child_collisions(i, group.get("collide", true))
