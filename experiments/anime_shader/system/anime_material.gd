@tool
class_name AnimeMaterial
extends ShaderMaterial
## Cel shading for characters and things. To use it on a whole model, add an AnimeShading node below the model or call
## AnimeMaterial.shade(model). To use it on one mesh, make an AnimeMaterial like any other material.
##
## The look is set under Shader Parameters in the inspector. Hover over a name to read what it does. The few settings
## above that pick one of several shaders or draw the outline.

enum Surface { OPAQUE, CUTOUT, BLEND }
## What a surface is when eyes show through hair: the hair, the skin around the eyes, the eyeballs with everything on
## them, or brows and lashes, which lie on the skin.
enum Through { NONE, HAIR, FACE_SKIN, EYES, BROWS }

@export var surface: Surface = Surface.OPAQUE:
	set(value):
		surface = value
		_pick_shader()
@export var both_sides: bool = false:
	set(value):
		both_sides = value
		_pick_shader()

## Width of the drawn line around the shape in metres. 0 leaves it out. The line is a second pass over the mesh.
@export_range(0.0, 0.01, 0.0001) var outline_width: float = 0.0:
	set(value):
		outline_width = value
		refresh_outline()
@export var outline_color: Color = Color(0.45, 0.38, 0.42):
	set(value):
		outline_color = value
		refresh_outline()
## The line never gets thicker than this on screen, so that it stays fine in a close-up, as if drawn with one pen. Counted
## at 1080 lines and scaled up with the resolution from there.
@export_range(0.5, 20.0, 0.1) var outline_max_pixels: float = 2.5:
	set(value):
		outline_max_pixels = value
		refresh_outline()
## Red scales the width, black removes the line.
@export var outline_mask: Texture2D = null:
	set(value):
		outline_mask = value
		refresh_outline()

## Lets eyes and brows show through hair. Every surface that takes part needs its role: hair, face skin, eyes and brows.
## AnimeShading finds them by name.
@export var through: Through = Through.NONE:
	set(value):
		through = value
		_pick_shader()
		notify_property_list_changed()
## On hair: how clearly they show.
@export_range(0.0, 1.0) var through_strength: float = 0.6:
	set(value):
		through_strength = value
		refresh_outline()
## On eyes and brows: red says what shows. For a material that also paints other things, such as the mouth.
@export var through_mask: Texture2D = null:
	set(value):
		through_mask = value
		refresh_outline()

## On hair: lets it throw a drawn shadow on the face, this many metres long. 0 for none. The face skin has to have
## `takes_fringe_shadow` on. Unlike a real cast shadow it has clean edges and the same shape under every light.
@export_range(0.0, 0.05, 0.001) var fringe_shadow: float = 0.0:
	set(value):
		fringe_shadow = value
		refresh_outline()
## On face skin: shows the shadow of hair that has `fringe_shadow`.
@export var takes_fringe_shadow: bool = false:
	set(value):
		takes_fringe_shadow = value
		_pick_shader()

## Lets the surface dissolve: near the camera with `fade_near`, or as a whole with AnimeMaterial.fade(). Costs a little,
## because the depth of the surface can no longer be drawn without its shader.
@export var can_fade: bool = false:
	set(value):
		can_fade = value
		_pick_shader()

# Stencil values, in the order in which one may replace the other: the shadow of the fringe only falls on the face, and
# eyeballs only show through hair where no skin lies over them.
const MARK_FACE: int = 255
const MARK_FRINGE: int = 254
const MARK_HAIR: int = 253
const MARK_EYES: int = 252
const MARK_SKIN: int = 251

const OUTLINE_SHARES: Array[StringName] = [
	&"albedo", &"albedo_tex", &"uv_scale", &"uv_offset", &"vertex_colors", &"alpha_tex", &"alpha_cutoff", &"light_limit", &"light_minimum", &"light_greyness",
	&"sun_wrap", &"lamp_wrap", &"ambient_strength", &"ambient_flatness",
	&"anime_light", &"fade_near",
]

## What belongs to one surface and is left alone by copy_look().
const OWN: Array[StringName] = [
	&"albedo", &"albedo_tex", &"alpha_tex", &"alpha_cutoff", &"normal_tex", &"normal_strength", &"occlusion_tex", &"rim_tex",
	&"shine_tex", &"shine_strength", &"glow_tex", &"glow_color", &"face_round",
	&"face_shadow_tex", &"face_shadow_strength", &"face_shadow_mirrored", &"face_shadow_from", &"face_shadow_to", &"uv_scale", &"uv_offset", &"vertex_colors",
	&"gloss_tex", &"gloss_strength", &"matcap_tex", &"matcap_mask", &"matcap_strength", &"matcap_color", &"matcap_multiply", &"rim_round",
	&"fade_near", &"anime_light",
]
## Kept by faces as well, because a look made for clothes would bring ragged or blurred shadows back.
const OWN_FACE: Array[StringName] = [&"shade_receive", &"shade_border", &"shade_blur", &"edge_width", &"deep_strength"]

const BEFORE: String = "anime_before_" # meshes keep their former materials under this name

var _line: ShaderMaterial = null
var _again: ShaderMaterial = null # the pass for eyes through hair
var _fringe: ShaderMaterial = null # the pass for the shadow of the hair on the face

static var _shaders: Dictionary[String, Shader] = {}
static var _uniforms: Array[StringName] = []
static var _lock: Mutex = Mutex.new() # scenes may load on several threads


func _init() -> void:
	_pick_shader()
	if not Engine.is_editor_hint():
		_start_meter.call_deferred()


## Takes the colour, texture, normal map and glow of an ordinary material, for example from an imported model.
static func from_standard(source: BaseMaterial3D) -> AnimeMaterial:
	var made := AnimeMaterial.new()
	made.resource_name = source.resource_name
	made.both_sides = source.cull_mode == BaseMaterial3D.CULL_DISABLED
	match source.transparency:
		BaseMaterial3D.TRANSPARENCY_DISABLED:
			made.surface = Surface.OPAQUE
		BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR, BaseMaterial3D.TRANSPARENCY_ALPHA_HASH:
			made.surface = Surface.CUTOUT
			made.set_shader_parameter(&"alpha_cutoff", source.alpha_scissor_threshold)
		_:
			made.surface = Surface.BLEND
	made.set_shader_parameter(&"albedo", source.albedo_color)
	made.set_shader_parameter(&"albedo_tex", source.albedo_texture)
	if source.normal_enabled:
		made.set_shader_parameter(&"normal_tex", source.normal_texture)
		made.set_shader_parameter(&"normal_strength", source.normal_scale)
	if source.emission_enabled:
		made.set_shader_parameter(&"glow_color", source.emission)
		made.set_shader_parameter(&"glow_tex", source.emission_texture)
		made.set_shader_parameter(&"glow_strength", source.emission_energy_multiplier)
	made.set_shader_parameter(&"uv_scale", Vector2(source.uv1_scale.x, source.uv1_scale.y))
	made.set_shader_parameter(&"uv_offset", Vector2(source.uv1_offset.x, source.uv1_offset.y))
	made.set_shader_parameter(&"vertex_colors", source.vertex_color_use_as_albedo)
	return made


## Gives every mesh below `model` anime materials in place of its ordinary ones. Surfaces that shared a material still do.
## Returns the new materials by name. With `look`, they take its settings, see copy_look().
static func shade(model: Node, look: AnimeMaterial = null, line_width: float = 0.0015) -> Dictionary[String, AnimeMaterial]:
	var made: Dictionary[String, AnimeMaterial] = {}
	var from: Dictionary[Material, AnimeMaterial] = {}
	for node: Node in [model] + model.find_children("*", "MeshInstance3D", true, false):
		var part: MeshInstance3D = node as MeshInstance3D
		if part == null or part.mesh == null:
			continue
		if part.material_override is BaseMaterial3D:
			part.set_meta(BEFORE + "all", part.material_override)
			part.material_override = _shaded(part.material_override as BaseMaterial3D, look, line_width, from, made)
		for i: int in part.get_surface_override_material_count():
			var own: Material = part.get_surface_override_material(i)
			var source: Material = own if own != null else part.mesh.surface_get_material(i)
			if source is BaseMaterial3D:
				if own != null:
					part.set_meta(BEFORE + str(i), own)
				part.set_surface_override_material(i, _shaded(source as BaseMaterial3D, look, line_width, from, made))
	return made


## Takes the anime materials off again and puts back what was there before shade().
static func restore(model: Node) -> void:
	for node: Node in [model] + model.find_children("*", "MeshInstance3D", true, false):
		var part: MeshInstance3D = node as MeshInstance3D
		if part == null:
			continue
		if part.material_override is AnimeMaterial:
			part.material_override = _before(part, "all")
		for i: int in part.get_surface_override_material_count():
			if part.get_surface_override_material(i) is AnimeMaterial:
				part.set_surface_override_material(i, _before(part, str(i)))
		for title: StringName in part.get_meta_list():
			if title.begins_with(BEFORE):
				part.remove_meta(title)


static func _before(part: MeshInstance3D, title: String) -> Material:
	return part.get_meta(BEFORE + title) if part.has_meta(BEFORE + title) else null


## What a material is likely to be, going by its name.
static func guess_through(title: String) -> Through:
	var words: String = title.to_lower()
	if words.contains("brow") or words.contains("lash") or words.contains("eyeline"):
		return Through.BROWS
	if words.contains("eye") or words.contains("iris") or words.contains("pupil"):
		return Through.EYES
	if words.contains("hair") and not words.contains("chair"):
		return Through.HAIR
	if words.contains("face") and not words.contains("mouth"):
		return Through.FACE_SKIN
	return Through.NONE


static func _shaded(source: BaseMaterial3D, look: AnimeMaterial, line_width: float, from: Dictionary[Material, AnimeMaterial], made: Dictionary[String, AnimeMaterial]) -> AnimeMaterial:
	if not from.has(source):
		var fresh: AnimeMaterial = from_standard(source)
		if fresh.resource_name.is_empty():
			fresh.resource_name = "Material"
		var title: String = fresh.resource_name
		var count: int = 2
		while made.has(title):
			title = "%s %d" % [fresh.resource_name, count]
			count += 1
		fresh.outline_width = line_width
		if look != null:
			fresh.copy_look(look)
		if guess_through(fresh.resource_name) == Through.HAIR:
			fresh.set_shader_parameter(&"rim_round", 1.0)
		if fresh.resource_name.to_lower().contains("face"):
			fresh.set_shader_parameter(&"face_round", 1.0)
			fresh.set_shader_parameter(&"shade_receive", 0.0) # hair and nose would throw ragged shadows
		if fresh.resource_name.to_lower().contains("skin") or guess_through(fresh.resource_name) == Through.FACE_SKIN:
			fresh.set_shader_parameter(&"shade_color", Color(0.9, 0.755, 0.735))
			fresh.set_shader_parameter(&"shade_blur", 0.012)
			fresh.set_shader_parameter(&"deep_strength", 0.0)
			fresh.set_shader_parameter(&"edge_width", 0.0)
		from[source] = fresh
		made[title] = fresh
	return from[source]


## Dissolves everything below `model`: 0 is whole, 1 is gone. For characters that appear, leave or stand in the way of the
## camera. Only surfaces with `can_fade` take part.
static func fade(model: Node, amount: float) -> void:
	for node: Node in [model] + model.find_children("*", "GeometryInstance3D", true, false):
		if node is GeometryInstance3D:
			(node as GeometryInstance3D).set_instance_shader_parameter(&"fade_out", clampf(amount, 0.0, 1.0))


## Takes shadow, light, rim and outline settings from another material. Colours, textures and everything else that
## belongs to this surface stay. Tune one material, then hand its look to the rest of the character.
func copy_look(other: AnimeMaterial) -> void:
	var round_face: Variant = get_shader_parameter(&"face_round")
	var is_face: bool = round_face != null and float(round_face) > 0.0
	for entry: Dictionary in shader.get_shader_uniform_list():
		var id: StringName = entry["name"]
		if not OWN.has(id) and not (is_face and OWN_FACE.has(id)):
			set_shader_parameter(id, other.get_shader_parameter(id))
	outline_width = other.outline_width
	outline_color = other.outline_color
	outline_max_pixels = other.outline_max_pixels


## Outline and see-through hair are further materials in `next_pass` that share settings with this one. They follow by
## themselves: at once in the editor and after set(), and within a moment in a running game. Call this to see a change in
## the same frame.
func refresh_outline() -> void:
	var theirs: Material = next_pass # a pass that is not ours stays, behind our own
	while theirs != null and theirs.has_meta(&"anime_outline"):
		theirs = theirs.next_pass
	_again = _through_pass(theirs)
	_fringe = _fringe_pass(_again if _again != null else theirs)
	var after: Material = _fringe if _fringe != null else _again if _again != null else theirs
	if outline_width <= 0.0 or surface == Surface.BLEND:
		_line = null
	else:
		if _line == null: # a duplicated material must not share the line of the original
			_line = _own_pass()
		_line.shader = _shader(PackedStringArray(["cull_front"]), "#define ANIME_OUTLINE\n" + ("#define ANIME_CUTOUT\n" if surface == Surface.CUTOUT else "") + _fade_define())
		_line.set_shader_parameter(&"outline_width", outline_width)
		_line.set_shader_parameter(&"outline_color", outline_color)
		_line.set_shader_parameter(&"outline_max_pixels", outline_max_pixels)
		_line.set_shader_parameter(&"outline_tex", outline_mask)
		_line.next_pass = after
	next_pass = _line if _line != null else after
	sync_outline()


static func _own_pass() -> ShaderMaterial:
	var made := ShaderMaterial.new()
	made.set_meta(&"anime_outline", true)
	return made


## All of these are drawn before other transparent things, so that glass and rain in front of the hair cover them.
func _through_pass(after: Material) -> ShaderMaterial:
	if through == Through.NONE or (through == Through.HAIR and surface == Surface.BLEND):
		return null
	var made: ShaderMaterial = _again if _again != null else _own_pass()
	var modes := PackedStringArray(["cull_disabled" if both_sides else "cull_back", "blend_mix", "depth_draw_never"])
	var defines: String = ["", "#define ANIME_CUTOUT\n", "#define ANIME_BLEND\n"][surface] + _fade_define()
	var layer: int = surface + clampi(render_priority, -10, 10) # opaque below cut-out below blended, as they would lie
	match through:
		Through.HAIR:
			made.shader = _shader(modes, defines + "#define ANIME_VEIL\n", "read, compare_greater_or_equal, %d" % MARK_EYES)
			made.set_shader_parameter(&"through_strength", through_strength)
			made.render_priority = -60
		Through.FACE_SKIN:
			modes.append_array(["depth_test_disabled", "unshaded"])
			made.shader = _shader(modes, defines + "#define ANIME_COVER\n", "read, write, compare_less_or_equal, %d" % MARK_SKIN)
			made.render_priority = -120
		_:
			modes.append("depth_test_disabled")
			var mark: int = MARK_EYES if through == Through.EYES else MARK_SKIN
			made.shader = _shader(modes, defines + "#define ANIME_THROUGH\n", "read, write, compare_less_or_equal, %d" % mark)
			made.set_shader_parameter(&"through_tex", through_mask)
			made.render_priority = (-105 if through == Through.EYES else -80) + layer
	made.next_pass = after
	return made


func _fringe_pass(after: Material) -> ShaderMaterial:
	if surface == Surface.BLEND or not (takes_fringe_shadow or fringe_shadow > 0.0):
		return null
	var made: ShaderMaterial = _fringe if _fringe != null else _own_pass()
	var modes := PackedStringArray(["cull_disabled" if both_sides else "cull_back", "blend_mix", "depth_draw_never"])
	var defines: String = ("#define ANIME_CUTOUT\n" if surface == Surface.CUTOUT else "") + _fade_define()
	if takes_fringe_shadow:
		made.shader = _shader(modes, defines + "#define ANIME_SHADED\n", "read, compare_equal, %d" % MARK_FRINGE)
		made.render_priority = -124
	else:
		modes.append("unshaded")
		made.shader = _shader(modes, defines + "#define ANIME_FRINGE\n", "read, write, compare_less, %d" % MARK_FRINGE)
		made.set_shader_parameter(&"fringe_shadow", fringe_shadow)
		made.render_priority = -126
	made.next_pass = after
	return made


## Passes on what has changed. AnimeLightMeter calls this now and then.
func sync_outline() -> void:
	if _line != null:
		_share(_line, OUTLINE_SHARES)
	if _again != null:
		_share(_again, _uniforms_of(shader))
	if _fringe != null:
		_share(_fringe, _uniforms_of(shader))


func _share(with: ShaderMaterial, ids: Array[StringName]) -> void:
	for id: StringName in ids:
		var value: Variant = get_shader_parameter(id)
		if with.get_shader_parameter(id) != value:
			with.set_shader_parameter(id, value)


static func _uniforms_of(from: Shader) -> Array[StringName]:
	if _uniforms.is_empty(): # the same for every variant, since the includes declare them all
		for entry: Dictionary in from.get_shader_uniform_list():
			_uniforms.append(entry["name"])
	return _uniforms


func _set(property: StringName, _value: Variant) -> bool:
	if (_line != null or _again != null or _fringe != null) and property.begins_with("shader_parameter/"):
		sync_outline.call_deferred()
	return false


func _validate_property(property: Dictionary) -> void:
	if property.name == "shader_parameter/anime_light":
		property.usage = PROPERTY_USAGE_NONE # handed out by AnimeLightMeter, nothing to set or save
	elif property.name == "through_strength" and through != Through.HAIR:
		property.usage = PROPERTY_USAGE_STORAGE
	elif property.name == "through_mask" and through != Through.EYES and through != Through.BROWS:
		property.usage = PROPERTY_USAGE_STORAGE


func _pick_shader() -> void:
	var modes := PackedStringArray(["cull_disabled" if both_sides else "cull_back"])
	var defines: String = ""
	match surface:
		Surface.CUTOUT:
			defines = "#define ANIME_CUTOUT\n"
		Surface.BLEND:
			defines = "#define ANIME_BLEND\n"
			modes.append("blend_mix")
			modes.append("depth_draw_opaque")
	defines += _fade_define()
	var mark: int = MARK_HAIR if through == Through.HAIR else MARK_FACE if takes_fringe_shadow else 0
	shader = _shader(modes, defines, "write, %d" % mark if mark > 0 and surface != Surface.BLEND else "")
	refresh_outline()


func _fade_define() -> String:
	return "#define ANIME_FADE\n" if can_fade else ""


static func _shader(modes: PackedStringArray, defines: String, stencil: String = "") -> Shader:
	var key: String = ",".join(modes) + defines + stencil
	_lock.lock()
	if not _shaders.has(key):
		var folder: String = (AnimeMaterial as Script).resource_path.get_base_dir()
		var made := Shader.new()
		made.code = "shader_type spatial;\nrender_mode %s;\n%s%s#include \"%s/shaders/anime_surface.gdshaderinc\"\n" % [
				", ".join(modes), "" if stencil.is_empty() else "stencil_mode %s;\n" % stencil, defines, folder]
		_shaders[key] = made
	var found: Shader = _shaders[key]
	_lock.unlock()
	return found


static func _start_meter() -> void:
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	if tree != null:
		AnimeLightMeter.get_or_create(tree)
