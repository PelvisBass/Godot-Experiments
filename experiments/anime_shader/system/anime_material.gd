@tool
class_name AnimeMaterial
extends ShaderMaterial
## Cel shading for characters. Everything visual is a shader parameter; what Godot cannot change with a parameter
## (how alpha works, which sides are drawn) is set here and picks one of a few generated shaders.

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
	&"albedo", &"albedo_tex", &"alpha_tex", &"alpha_cutoff", &"light_limit", &"light_minimum", &"light_greyness",
	&"sun_wrap", &"lamp_wrap", &"ambient_strength",
]

static var _shaders: Dictionary[String, Shader] = {}


func _init() -> void:
	AnimeAmbient.prepare()
	_pick_shader()
	if not Engine.is_editor_hint():
		_find_ambient.call_deferred()


## Takes the colour, texture and normal map of an ordinary material, for example from an imported model.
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
	return made


## The line takes its colour from the surface. Call this after changing textures or light settings of the material.
func refresh_outline() -> void:
	if outline_width <= 0.0 or surface == Surface.BLEND:
		next_pass = null
		return
	var line: ShaderMaterial = next_pass as ShaderMaterial
	if line == null:
		line = ShaderMaterial.new()
	line.shader = _shader(PackedStringArray(["cull_front"]), "#define ANIME_OUTLINE\n" + ("#define ANIME_CUTOUT\n" if surface == Surface.CUTOUT else ""))
	for id: StringName in OUTLINE_SHARES:
		line.set_shader_parameter(id, get_shader_parameter(id))
	line.set_shader_parameter(&"outline_width", outline_width)
	line.set_shader_parameter(&"outline_color", outline_color)
	line.set_shader_parameter(&"outline_tex", outline_mask)
	next_pass = line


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
	if not _shaders.has(key):
		var folder: String = (AnimeMaterial as Script).resource_path.get_base_dir()
		var made := Shader.new()
		made.code = "shader_type spatial;\nrender_mode %s;\n%s#include \"%s/shaders/anime_surface.gdshaderinc\"\n" % [", ".join(modes), defines, folder]
		_shaders[key] = made
	return _shaders[key]


static func _find_ambient() -> void:
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	if tree != null:
		AnimeAmbient.get_or_create(tree)
