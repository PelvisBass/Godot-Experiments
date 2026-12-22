class_name SkyCoverCamera
extends Camera3D
## Draws the scene as falling precipitation sees it: an orthographic view along one direction,
## kept around a focus point and stored as a float texture.
##
## Two of these exist, taking turns in one viewport. One looks straight down and gives the height of
## whatever is on top (snow, puddles, roof edges). The other looks along the falling rain, which makes
## it a shadow map for rain: anything it cannot see stays dry, including the lee side of a wall.

## How far above and below the focus the camera sees.
const REACH: float = 90.0

var effect: SkyCoverEffect
## World to texture: xy is the uv, z the distance along the view in metres.
var world_to_map: Projection = Projection.IDENTITY
## World XZ of texel (0, 0). Only meaningful when looking straight down.
var origin_xz: Vector2 = Vector2.ZERO

var _texel: float


func _init(map_size: int, extent: float, straight_down: bool, seen_layers: int) -> void:
	_texel = extent / map_size
	projection = PROJECTION_ORTHOGONAL
	size = extent
	near = 0.05
	far = REACH * 2.0
	cull_mask = seen_layers
	environment = Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	environment.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	effect = SkyCoverEffect.new(map_size, straight_down)
	effect.near = near
	effect.far = far
	compositor = Compositor.new()
	compositor.compositor_effects = [effect] as Array[CompositorEffect]


## The viewport that both cameras draw into. They only need its depth.
static func make_viewport(map_size: int) -> SubViewport:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(map_size, map_size)
	viewport.own_world_3d = false
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	viewport.positional_shadow_atlas_size = 0
	viewport.debug_draw = Viewport.DEBUG_DRAW_UNSHADED
	viewport.mesh_lod_threshold = 2.0
	viewport.gui_disable_input = true
	return viewport


## Straight down. `snap` is in metres, so that texels always cover the same ground.
func capture_down(focus: Vector3, snap: float) -> void:
	var centre := Vector3(floorf(focus.x / snap) * snap, focus.y + REACH, floorf(focus.z / snap) * snap)
	effect.camera_height = centre.y
	origin_xz = Vector2(centre.x, centre.z) - Vector2.ONE * size * 0.5
	_capture(Transform3D(Basis(Vector3.RIGHT, -PI * 0.5), centre))


func capture_along(focus: Vector3, direction: Vector3) -> void:
	var back := -direction.normalized()
	var right := Vector3.BACK.cross(back).normalized() if absf(back.z) < 0.99 else Vector3.RIGHT
	var up := back.cross(right)
	var x := snappedf(focus.dot(right), _texel)
	var y := snappedf(focus.dot(up), _texel)
	_capture(Transform3D(Basis(right, up, back), right * x + up * y + back * (focus.dot(back) + REACH)))


func _capture(frame: Transform3D) -> void:
	global_transform = frame
	var r := frame.basis.x / size
	var u := -frame.basis.y / size
	var f := -frame.basis.z
	var o := frame.origin
	world_to_map = Projection(
			Vector4(r.x, u.x, f.x, 0.0), Vector4(r.y, u.y, f.y, 0.0), Vector4(r.z, u.z, f.z, 0.0),
			Vector4(0.5 - r.dot(o), 0.5 - u.dot(o), -f.dot(o), 1.0))
	make_current()
	(get_viewport() as SubViewport).render_target_update_mode = SubViewport.UPDATE_ONCE
