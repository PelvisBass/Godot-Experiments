@tool
class_name AnimeShading
extends Node
## Puts the anime shader on a model with one click. Add this node below a character or a thing, then press
## "Shade the model" in the inspector. Every ordinary material below the parent becomes an AnimeMaterial with the same
## colours and textures, which is saved with the scene and can be edited on the meshes.
##
## In a game or a script, AnimeMaterial.shade(model) does the same.

## What to shade. Empty means the parent of this node.
@export var model: Node3D = null:
	set(value):
		model = value
		_place_face()
## Outline of the new materials in metres. 0 for none. Things with hard edges look better without.
@export_range(0.0, 0.01, 0.0001) var outline_width: float = 0.0015
## The settings of this material go to every material of the model, except colours, textures and `face_round`.
@export var look: AnimeMaterial = null
@export_tool_button("Shade the model") var _shade_button: Callable = shade
@export_tool_button("Give the look to every material") var _look_button: Callable = give_look
## Meshes with hard edges tear their outline open at the corners. This makes copies of them that do not, saves these next to
## the scene and puts them into the model.
@export_tool_button("Close the gaps in outlines") var _gaps_button: Callable = close_gaps
@export_tool_button("Back to the ordinary materials") var _restore_button: Callable = restore
## Length of the drawn shadow the hair throws on the face, in metres. 0 for none. Needs materials with "hair" and "face" in
## their names. Otherwise set `fringe_shadow` and `takes_fringe_shadow` on the materials.
@export_range(0.0, 0.05, 0.001) var fringe_shadow: float = 0.012:
	set(value):
		fringe_shadow = value
		if is_node_ready():
			_set_fringe()
## Lets eyes and brows show through the hair, 0 for not at all. Finds hair, eyes, brows and face skin by the names of the
## materials. Where a name says nothing, set `through` on the material itself.
@export_range(0.0, 1.0) var eyes_through_hair: float = 0.0:
	set(value):
		eyes_through_hair = value
		if is_node_ready(): # a loaded scene keeps what is saved in its materials
			_show_eyes()
## The model dissolves when the camera comes closer than this, in metres. 0 for never. For cameras that follow a character
## and get pushed into it by walls.
@export_range(0.0, 5.0, 0.05) var fade_near: float = 0.0:
	set(value):
		fade_near = value
		if is_node_ready():
			_set_fade()
## The bone that carries the head, for materials with `face_round`. Found by name if left empty.
@export var head_bone: StringName = &"":
	set(value):
		head_bone = value
		_place_face()
## Middle of the head, measured from that bone in metres.
@export var head_offset: Vector3 = Vector3(0.0, 0.08, 0.0):
	set(value):
		head_offset = value
		_place_face()

const BEFORE: StringName = &"mesh_before_outline"

var _face: AnimeFace = null


func _ready() -> void:
	_place_face.call_deferred()


func _exit_tree() -> void:
	if is_instance_valid(_face):
		_face.queue_free()
	_face = null


## Returns the new materials by name.
func shade() -> Dictionary[String, AnimeMaterial]:
	var target: Node = _target()
	if target == null:
		return {}
	_open_for_changes(target)
	var made: Dictionary[String, AnimeMaterial] = AnimeMaterial.shade(target, look, outline_width)
	_set_fringe()
	if fade_near > 0.0:
		_set_fade()
	if eyes_through_hair > 0.0:
		_show_eyes()
	_place_face()
	print("Anime shader: %d new materials on %s" % [made.size(), target.name])
	return made


func _set_fringe() -> void:
	for part: MeshInstance3D in _parts():
		for i: int in part.get_surface_override_material_count():
			var material: AnimeMaterial = part.get_active_material(i) as AnimeMaterial
			if material == null:
				continue
			match AnimeMaterial.guess_through(material.resource_name):
				AnimeMaterial.Through.HAIR:
					material.fringe_shadow = fringe_shadow
				AnimeMaterial.Through.FACE_SKIN:
					material.takes_fringe_shadow = fringe_shadow > 0.0
	_changed()


func _show_eyes() -> void:
	for part: MeshInstance3D in _parts():
		for i: int in part.get_surface_override_material_count():
			var material: AnimeMaterial = part.get_active_material(i) as AnimeMaterial
			if material == null:
				continue
			var role: AnimeMaterial.Through = AnimeMaterial.guess_through(material.resource_name)
			if role != AnimeMaterial.Through.NONE: # without a telling name, what was set by hand stays
				material.through = role if eyes_through_hair > 0.0 else AnimeMaterial.Through.NONE
			if role == AnimeMaterial.Through.HAIR or material.through == AnimeMaterial.Through.HAIR:
				material.through_strength = eyes_through_hair
	_changed()


func give_look() -> void:
	if look == null:
		push_warning("AnimeShading: set `look` first")
		return
	for part: MeshInstance3D in _parts():
		for i: int in part.get_surface_override_material_count():
			var material: AnimeMaterial = part.get_active_material(i) as AnimeMaterial
			if material != null and material != look:
				material.copy_look(look)
	_changed()


func _set_fade() -> void:
	for part: MeshInstance3D in _parts():
		for i: int in part.get_surface_override_material_count():
			var material: AnimeMaterial = part.get_active_material(i) as AnimeMaterial
			if material != null:
				if fade_near > 0.0:
					material.can_fade = true
				material.set_shader_parameter(&"fade_near", fade_near)
	_changed()


## See the button. In a running game nothing is saved. Returns how many meshes needed it. After changing the model file, press
## it again: it always starts from the original meshes.
func close_gaps() -> int:
	var done: Dictionary[Mesh, ArrayMesh] = {}
	var count: int = 0
	for part: MeshInstance3D in _parts():
		var original: Mesh = _original(part)
		if original == null:
			continue
		if not done.has(original):
			var closed: ArrayMesh = AnimeOutlineMesh.close_gaps(original)
			if closed != null and Engine.is_editor_hint():
				closed = _saved(closed, part)
			done[original] = closed
			count += int(closed != null)
		if done[original] != null:
			# The mesh of a model file is found again in that file. Keeping it here would copy it into the scene.
			part.set_meta(BEFORE, &"file" if _is_from_file(part) else original)
			_swap(part, done[original])
	print("Anime shader: closed the outlines of %d meshes" % count)
	_changed()
	return count


## Puts another mesh in without losing materials and blend shapes.
func _swap(part: MeshInstance3D, mesh: Mesh) -> void:
	var materials: Array[Material] = []
	for i: int in part.get_surface_override_material_count():
		materials.append(part.get_surface_override_material(i))
	var shapes: Array[float] = []
	for i: int in part.get_blend_shape_count():
		shapes.append(part.get_blend_shape_value(i))
	part.mesh = mesh
	for i: int in mini(materials.size(), part.get_surface_override_material_count()):
		part.set_surface_override_material(i, materials[i])
	for i: int in mini(shapes.size(), part.get_blend_shape_count()):
		part.set_blend_shape_value(i, shapes[i])


## Whether the mesh belongs to a scene or model file that is only instanced here.
func _is_from_file(part: MeshInstance3D) -> bool:
	return Engine.is_editor_hint() and part.owner != null and part.owner != owner and not part.owner.scene_file_path.is_empty()


func _original(part: MeshInstance3D) -> Mesh:
	if not part.has_meta(BEFORE):
		return part.mesh
	var kept: Variant = part.get_meta(BEFORE)
	if kept is Mesh:
		return kept
	var file: PackedScene = load(part.owner.scene_file_path) as PackedScene if part.owner != null and not part.owner.scene_file_path.is_empty() else null
	if file == null:
		return null
	var copy: Node = file.instantiate()
	var twin: MeshInstance3D = copy.get_node_or_null(part.owner.get_path_to(part)) as MeshInstance3D
	var found: Mesh = twin.mesh if twin != null else null
	copy.free()
	if found == null:
		push_warning("AnimeShading: %s is no longer in %s" % [part.name, part.owner.scene_file_path])
	return found


func _saved(mesh: ArrayMesh, part: MeshInstance3D) -> ArrayMesh:
	var scene: String = owner.scene_file_path if owner != null else scene_file_path
	if scene.is_empty():
		push_warning("AnimeShading: the scene has no file yet, so the new meshes are stored inside it")
		return mesh
	# The number keeps two characters with parts of the same name apart.
	var number: String = "%08x" % String(owner.get_path_to(part) if owner != null else part.get_path()).hash()
	var path: String = "%s_%s_%s_outline.res" % [scene.get_basename(), String(part.name).validate_filename(), number]
	var error: Error = ResourceSaver.save(mesh, path, ResourceSaver.FLAG_COMPRESS)
	if error != OK:
		push_error("AnimeShading: cannot save %s: %s" % [path, error_string(error)])
		return mesh
	Engine.get_singleton(&"EditorInterface").call(&"get_resource_filesystem").call(&"update_file", path)
	return ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REPLACE) as ArrayMesh


## Takes the anime materials off again. The meshes show what they had before.
func restore() -> void:
	var target: Node = _target()
	if target == null:
		return
	for part: MeshInstance3D in _parts():
		if part.has_meta(BEFORE):
			var original: Mesh = _original(part)
			if original != null:
				_swap(part, original)
				part.remove_meta(BEFORE)
	AnimeMaterial.restore(target)
	_changed()


func _target() -> Node:
	return model if model != null else get_parent()


func _parts() -> Array[MeshInstance3D]:
	var found: Array[MeshInstance3D] = []
	var target: Node = _target()
	if target != null:
		for node: Node in [target] + target.find_children("*", "MeshInstance3D", true, false):
			if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
				found.append(node as MeshInstance3D)
	return found


## Changes inside an instanced scene, such as an imported model, are only saved when its children are editable.
func _open_for_changes(target: Node) -> void:
	if not Engine.is_editor_hint() or owner == null:
		return
	for node: Node in [target] + target.find_children("*", "", true, false):
		if node != owner and not node.scene_file_path.is_empty() and owner.is_ancestor_of(node):
			var above: Node = node.owner if node.owner != null else owner
			above.set_editable_instance(node, true)
	_changed()


func _changed() -> void:
	if Engine.is_editor_hint():
		Engine.get_singleton(&"EditorInterface").call(&"mark_scene_as_unsaved")


func _place_face() -> void:
	if not is_inside_tree():
		return
	var skeleton: Skeleton3D = null
	for node: Node in _target().find_children("*", "Skeleton3D", true, false):
		if _head_of(node as Skeleton3D) >= 0:
			skeleton = node as Skeleton3D
			break
	if skeleton == null:
		return
	if not is_instance_valid(_face) or _face.get_parent() != skeleton:
		if is_instance_valid(_face):
			_face.queue_free()
		_face = AnimeFace.new()
		skeleton.add_child(_face, false, Node.INTERNAL_MODE_BACK) # not saved with the scene
	_face.bone_idx = _head_of(skeleton)
	_face.offset = head_offset


func _head_of(skeleton: Skeleton3D) -> int:
	if head_bone != &"":
		return skeleton.find_bone(head_bone)
	for i: int in skeleton.get_bone_count():
		var title: String = skeleton.get_bone_name(i).to_lower()
		if title == "head" or title.ends_with("_head") or title.ends_with(":head") or title.ends_with(".head"):
			return i
	return -1
