class_name AnimeAmbient
extends Node
## Tells the anime shader what the ambient light is. A Godot shader cannot read it, and without knowing it the shader
## cannot keep ambient plus lamps under its brightness limit. AnimeMaterial creates this node by itself in a running
## game. In the editor the shader falls back to the engine's own ambient light, which is not limited.
##
## Reads the environment only. Reflection probes, lightmaps and real-time GI do not reach the characters.

const NAME: StringName = &"AnimeAmbient"
const TOP: StringName = &"anime_ambient_top"       # linear colour, w is 1 once it is known
const BOTTOM: StringName = &"anime_ambient_bottom"
const BAKE_SIZE: Vector2i = Vector2i(16, 8)
const SETTLE: int = 30

## Seconds between looks at the sky, which wait for the GPU. Every other setting is followed each frame.
var interval: float = 1.0
## How much of the ambient light is left when the sun shines at full strength. Low keeps the shadows clear.
var under_sun: float = 0.35
## What the last look at the sky cost, in milliseconds.
var last_bake_ms: float = 0.0

var _left: float = 0.0
var _early: int = SETTLE # looks in a row, because the engine redraws a changed sky over several frames
var _sky: Sky = null
var _sky_top: Color = Color.BLACK
var _sky_bottom: Color = Color.BLACK
var _top: Color = Color.BLACK
var _bottom: Color = Color.BLACK

static var _ready_for_shaders: bool = false


## The shaders name these values, so they have to exist before the first one compiles.
static func prepare() -> void:
	if _ready_for_shaders:
		return
	_ready_for_shaders = true
	for id: StringName in [TOP, BOTTOM]:
		RenderingServer.global_shader_parameter_add(id, RenderingServer.GLOBAL_VAR_TYPE_VEC4, Vector4.ZERO)


static func get_or_create(tree: SceneTree) -> AnimeAmbient:
	var found: AnimeAmbient = tree.root.get_node_or_null(NodePath(NAME)) as AnimeAmbient
	if found == null:
		found = AnimeAmbient.new()
		found.name = NAME
		tree.root.add_child(found)
	return found


## Call after changing the colours of a sky to see it at once.
func refresh() -> void:
	_early = SETTLE


func _process(delta: float) -> void:
	_left -= delta
	_measure()
	var fade: float = lerpf(1.0, under_sun, _sun_strength())
	RenderingServer.global_shader_parameter_set(TOP, _pack(_top * fade))
	RenderingServer.global_shader_parameter_set(BOTTOM, _pack(_bottom * fade))


func _exit_tree() -> void:
	RenderingServer.global_shader_parameter_set(TOP, Vector4.ZERO)
	RenderingServer.global_shader_parameter_set(BOTTOM, Vector4.ZERO)


func _measure() -> void:
	var world: World3D = get_viewport().find_world_3d()
	var environment: Environment = world.environment if world.environment != null else world.fallback_environment
	_top = Color.BLACK
	_bottom = Color.BLACK
	if environment == null:
		return
	var source: Environment.AmbientSource = environment.ambient_light_source
	var backdrop: Environment.BGMode = environment.background_mode
	if source == Environment.AMBIENT_SOURCE_DISABLED:
		return
	var flat: Color = environment.ambient_light_color.srgb_to_linear() * environment.ambient_light_energy
	if source == Environment.AMBIENT_SOURCE_COLOR:
		_top = flat
		_bottom = flat
		return
	if source == Environment.AMBIENT_SOURCE_BG and backdrop != Environment.BG_SKY:
		if backdrop == Environment.BG_COLOR:
			_top = environment.background_color.srgb_to_linear() * environment.background_energy_multiplier
		elif backdrop == Environment.BG_CLEAR_COLOR:
			_top = RenderingServer.get_default_clear_color().srgb_to_linear() * environment.background_energy_multiplier
		_bottom = _top
		return
	if environment.sky == null:
		return
	if environment.sky != _sky:
		_sky = environment.sky
		_early = SETTLE
	if _left <= 0.0 or _early > 0:
		_early = maxi(_early - 1, 0)
		_left = interval
		_read_sky()
	var share: float = environment.ambient_light_sky_contribution
	_top = flat.lerp(_sky_top * environment.background_energy_multiplier, share)
	_bottom = flat.lerp(_sky_bottom * environment.background_energy_multiplier, share)


func _read_sky() -> void:
	var began: int = Time.get_ticks_usec()
	var image: Image = RenderingServer.sky_bake_panorama(_sky.get_rid(), 1.0, true, BAKE_SIZE)
	last_bake_ms = float(Time.get_ticks_usec() - began) / 1000.0
	if image == null or image.is_empty():
		return
	var above: Color = Color.BLACK
	var below: Color = Color.BLACK
	for y: int in BAKE_SIZE.y:
		for x: int in BAKE_SIZE.x:
			if y < BAKE_SIZE.y / 2:
				above += image.get_pixel(x, y)
			else:
				below += image.get_pixel(x, y)
	var share: float = 2.0 / float(BAKE_SIZE.x * BAKE_SIZE.y)
	_sky_top = above * share
	_sky_bottom = below * share


func _sun_strength() -> float:
	var strongest: float = 0.0
	for node: Node in get_tree().root.find_children("*", "DirectionalLight3D", true, false):
		var sun: DirectionalLight3D = node as DirectionalLight3D
		if sun.is_visible_in_tree():
			strongest = maxf(strongest, sun.light_color.srgb_to_linear().get_luminance() * sun.light_energy)
	return clampf(strongest, 0.0, 1.0)


func _pack(colour: Color) -> Vector4:
	return Vector4(colour.r, colour.g, colour.b, 1.0)
