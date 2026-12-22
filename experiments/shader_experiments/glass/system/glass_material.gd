@tool
class_name GlassMaterial
extends ShaderMaterial
## Window glass. Pick a kind, or set any tint, darkness and frosting. Meant for flat panes: a QuadMesh whose
## front (+Z) faces outdoors. For rain on it, hand the material to a GlassRain node.

enum Kind {
	CLEAR, ## Ordinary window, a trace of green.
	GREY, ## Tinted office glass.
	BRONZE,
	GREEN, ## Car windows, older offices.
	BLUE,
	PRIVACY, ## Very dark, for rear car windows.
	FROSTED, ## Bathroom window.
}

## Share of light the body of 6 mm glass lets through, straight on. The reflection comes on top of that.
const KINDS: Dictionary[Kind, Dictionary] = {
	Kind.CLEAR: { &"tint": Color(0.955, 0.975, 0.960), &"frost": 0.0 },
	Kind.GREY: { &"tint": Color(0.47, 0.48, 0.49), &"frost": 0.0 },
	Kind.BRONZE: { &"tint": Color(0.65, 0.565, 0.47), &"frost": 0.0 },
	Kind.GREEN: { &"tint": Color(0.68, 0.86, 0.76), &"frost": 0.0 },
	Kind.BLUE: { &"tint": Color(0.44, 0.65, 0.80), &"frost": 0.0 },
	Kind.PRIVACY: { &"tint": Color(0.19, 0.20, 0.21), &"frost": 0.0 },
	Kind.FROSTED: { &"tint": Color(0.94, 0.96, 0.95), &"frost": 0.75 },
}

@export var kind: Kind = Kind.CLEAR:
	set(value):
		kind = value
		tint = KINDS[kind][&"tint"]
		frost = KINDS[kind][&"frost"]

## Colour of the light that comes through. The numbers are plain fractions, not a paint colour.
@export var tint: Color = Color(0.955, 0.975, 0.960):
	set(value):
		tint = value
		_send_tint()

## How thick or strongly coloured the glass is. 0 is colourless, 2 lets through what two panes would.
@export_range(0.0, 4.0, 0.01) var tint_strength: float = 1.0:
	set(value):
		tint_strength = value
		_send_tint()

@export_range(0.0, 1.0, 0.01) var frost: float = 0.0:
	set(value):
		frost = value
		set_shader_parameter(&"frost", frost)

## Size of the pane in metres, for the drops and the unevenness.
@export var pane_size: Vector2 = Vector2.ONE:
	set(value):
		pane_size = value
		set_shader_parameter(&"surface_size", pane_size)


func _init() -> void:
	if shader == null:
		var base_dir: String = (get_script() as Script).resource_path.get_base_dir()
		shader = load(base_dir.path_join("shaders/glass.gdshader")) as Shader
	_send_tint()


static func create(p_kind: Kind, size: Vector2 = Vector2.ONE) -> GlassMaterial:
	var material := GlassMaterial.new()
	material.kind = p_kind
	material.pane_size = size
	return material


func _send_tint() -> void:
	var passed := Vector3(pow(tint.r, tint_strength), pow(tint.g, tint_strength), pow(tint.b, tint_strength))
	set_shader_parameter(&"transmission", passed)
