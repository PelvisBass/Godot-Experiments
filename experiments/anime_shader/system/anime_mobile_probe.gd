class_name AnimeMobileProbe
extends SubViewport
## Measures ambient light for one view of the Mobile renderer: a picture of 80 x 32 pixels that the meters fill in.
## AnimeLightMeter makes one per view. Its camera sees the same layers as the view's own, since only what it sees casts
## shadows for it, but no more than a box around the characters, which keeps the picture cheap.

const SIZE: Vector2i = Vector2i(80, 32)
const MARGIN: float = 3.0 # metres around the characters

var _camera: Camera3D = null


func _init(gpu: AnimeLightEffect.Gpu = null) -> void:
	size = SIZE
	use_hdr_2d = true # readings need more than the usual 10 bits
	positional_shadow_atlas_size = 0
	render_target_update_mode = SubViewport.UPDATE_DISABLED
	_camera = Camera3D.new()
	_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	_camera.compositor = Compositor.new()
	_camera.compositor.compositor_effects = [Take.new(gpu)]
	add_child(_camera)


## Takes a new reading in this frame. `spots` holds the characters in view.
func measure(view: Viewport, spots: PackedVector3Array) -> void:
	var from: Camera3D = view.get_camera_3d()
	if from == null or spots.is_empty():
		return
	world_3d = view.find_world_3d()
	_camera.make_current()
	_camera.cull_mask = from.cull_mask
	_camera.environment = from.environment
	_camera.attributes = from.attributes
	var turn: Basis = from.get_camera_transform().basis.orthonormalized()
	var box := AABB(spots[0] * turn, Vector3.ZERO)
	for spot: Vector3 in spots:
		box = box.expand(spot * turn)
	box = box.grow(MARGIN)
	_camera.global_transform = Transform3D(turn, turn * (box.get_center() + Vector3(0.0, 0.0, box.size.z * 0.5)))
	_camera.set_orthogonal(maxf(box.size.y, box.size.x * SIZE.y / SIZE.x), 0.01, box.size.z)
	render_target_update_mode = SubViewport.UPDATE_ONCE


class Take extends CompositorEffect:
	var gpu: AnimeLightEffect.Gpu = null

	func _init(p_gpu: AnimeLightEffect.Gpu = null) -> void:
		gpu = p_gpu
		effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT

	func _render_callback(_type: int, data: RenderData) -> void:
		var buffers: RenderSceneBuffersRD = data.get_render_scene_buffers() as RenderSceneBuffersRD
		if gpu != null and buffers != null and buffers.get_internal_size() == SIZE:
			gpu.run_mobile(buffers.get_color_layer(0), 0, 1.0, 1.0)
