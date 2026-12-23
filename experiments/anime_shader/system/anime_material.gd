@tool
class_name AnimeMaterial
extends ShaderMaterial
## Cel shading for characters and things. To use it on a whole model, add an AnimeShading node below the model or call
## AnimeMaterial.shade(model). To use it on one mesh, make an AnimeMaterial like any other material.
##
## The look is set under Shader Parameters in the inspector. Hover over a name to read what it does. The few settings
## above that pick one of several shaders or draw the outline.

enum Surface { OPAQUE, CUTOUT, BLEND }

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
## Red scales the width, black removes the line.
@export var outline_mask: Texture2D = null:
	set(value):
		outline_mask = value
		refresh_outline()

const OUTLINE_SHARES: Array[StringName] = [
	&"albedo", &"albedo_tex", &"uv_scale", &"uv_offset", &"vertex_colors", &"alpha_tex", &"alpha_cutoff", &"light_limit", &"light_minimum", &"light_greyness",
	&"sun_wrap", &"lamp_wrap", &"ambient_strength", &"ambient_flatness",
	&"anime_light",
]

## What belongs to one surface and is left alone by copy_look().
const OWN: Array[StringName] = [
	&"albedo", &"albedo_tex", &"alpha_tex", &"alpha_cutoff", &"normal_tex", &"normal_strength", &"occlusion_tex", &"rim_tex",
	&"shine_tex", &"shine_strength", &"glow_tex", &"glow_color", &"face_round", &"uv_scale", &"uv_offset", &"vertex_colors",
	&"anime_light",
]

var _line: ShaderMaterial = null

static var _shaders: Dictionary[String, Shader] = {}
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
			part.material_override = _shaded(part.material_override as BaseMaterial3D, look, line_width, from, made)
		for i: int in part.get_surface_override_material_count():
			var own: Material = part.get_surface_override_material(i)
			var source: Material = own if own != null else part.mesh.surface_get_material(i)
			if source is BaseMaterial3D:
				part.set_surface_override_material(i, _shaded(source as BaseMaterial3D, look, line_width, from, made))
	return made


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
		if fresh.resource_name.to_lower().contains("face"):
			fresh.set_shader_parameter(&"face_round", 1.0)
		fresh.outline_width = line_width
		if look != null:
			fresh.copy_look(look)
		from[source] = fresh
		made[title] = fresh
	return from[source]


## Takes shadow, light, rim and outline settings from another material. Colours, textures and everything else that
## belongs to this surface stay. Tune one material, then hand its look to the rest of the character.
func copy_look(other: AnimeMaterial) -> void:
	for entry: Dictionary in shader.get_shader_uniform_list():
		var id: StringName = entry["name"]
		if not OWN.has(id):
			set_shader_parameter(id, other.get_shader_parameter(id))
	outline_width = other.outline_width
	outline_color = other.outline_color


## The outline is a second material in `next_pass` that shares some settings with this one. It follows by itself: at once
## in the editor and after set(), and within a moment in a running game. Call this to see a change in the same frame.
func refresh_outline() -> void:
	var theirs: Material = next_pass # a pass that is not ours stays, behind the line
	if theirs != null and theirs.has_meta(&"anime_outline"):
		theirs = theirs.next_pass
	if outline_width <= 0.0 or surface == Surface.BLEND:
		_line = null
		next_pass = theirs
		return
	if _line == null: # a duplicated material must not share the line of the original
		_line = ShaderMaterial.new()
		_line.set_meta(&"anime_outline", true)
	_line.shader = _shader(PackedStringArray(["cull_front"]), "#define ANIME_OUTLINE\n" + ("#define ANIME_CUTOUT\n" if surface == Surface.CUTOUT else ""))
	_line.set_shader_parameter(&"outline_width", outline_width)
	_line.set_shader_parameter(&"outline_color", outline_color)
	_line.set_shader_parameter(&"outline_tex", outline_mask)
	_line.next_pass = theirs
	next_pass = _line
	sync_outline()


## Passes on what has changed. AnimeLightMeter calls this now and then.
func sync_outline() -> void:
	if _line == null:
		return
	for id: StringName in OUTLINE_SHARES:
		var value: Variant = get_shader_parameter(id)
		if _line.get_shader_parameter(id) != value:
			_line.set_shader_parameter(id, value)


func _set(property: StringName, _value: Variant) -> bool:
	if _line != null and property.begins_with("shader_parameter/"):
		sync_outline.call_deferred()
	return false


func _validate_property(property: Dictionary) -> void:
	if property.name == "shader_parameter/anime_light":
		property.usage = PROPERTY_USAGE_NONE # handed out by AnimeLightMeter, nothing to set or save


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
	shader = _shader(modes, defines)
	refresh_outline()


static func _shader(modes: PackedStringArray, defines: String) -> Shader:
	var key: String = ",".join(modes) + defines
	_lock.lock()
	if not _shaders.has(key):
		var folder: String = (AnimeMaterial as Script).resource_path.get_base_dir()
		var made := Shader.new()
		made.code = "shader_type spatial;\nrender_mode %s;\n%s#include \"%s/shaders/anime_surface.gdshaderinc\"\n" % [", ".join(modes), defines, folder]
		_shaders[key] = made
	var found: Shader = _shaders[key]
	_lock.unlock()
	return found


static func _start_meter() -> void:
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	if tree != null:
		AnimeLightMeter.get_or_create(tree)
