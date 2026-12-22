@tool
class_name StrandHairCollider
extends Node3D
## Shape that hair collides with: sphere, tapered capsule, ellipsoid, or the distance field of a real mesh.
##
## Attach it to the part of the character it follows (head, chest, hand bone). The solver receives its exact rigid
## motion since the last frame, so hair stays on turning and fast moving parts.
## Set `is_global_interactor` on hands and props: they then collide with every StrandHairGroom nearby.

enum ShapeType {
	SPHERE = 0,
	CAPSULE = 1,
	ELLIPSOID = 2,
	FIELD = 3,
}

@export var enabled: bool = true:
	set(v):
		enabled = v
		_sync_global_group()
		_update_debug_visibility()

@export var shape_type: ShapeType = ShapeType.CAPSULE:
	set(v):
		shape_type = v
		_rebuild_debug_mesh()

@export_range(0.005, 0.5, 0.001) var radius: float = 0.075:
	set(v):
		radius = v
		_rebuild_debug_mesh()

@export_range(0.005, 0.5, 0.001) var radius_b: float = 0.065:
	set(v):
		radius_b = v
		_rebuild_debug_mesh()

@export_range(0.0, 0.6, 0.002) var height: float = 0.14:
	set(v):
		height = v
		_rebuild_debug_mesh()

@export var ellipsoid_radii: Vector3 = Vector3(0.086, 0.105, 0.100):
	set(v):
		ellipsoid_radii = v
		_rebuild_debug_mesh()

## For the shape FIELD: baked from the mesh of the body part this collider follows.
@export var field: StrandHairBodyField:
	set(v):
		field = v
		_rebuild_debug_mesh()

@export_range(0.0, 1.0, 0.02) var surface_friction: float = 0.35
@export_range(0.0, 0.03, 0.001) var margin: float = 0.004

@export_group("Moving Interaction (Hands / Props)")
@export var is_global_interactor: bool = false:
	set(v):
		is_global_interactor = v
		_sync_global_group()
		_update_debug_color()
@export var is_interactive_brush: bool = false:
	set(v):
		is_interactive_brush = v
		_update_debug_color()
@export_range(0.0, 1.0, 0.02) var interaction_drag: float = 0.65

@export_group("Debug")
@export var debug_visible: bool = false:
	set(v):
		debug_visible = v
		_update_debug_visibility()

var _debug_mesh_instance: MeshInstance3D
var _debug_mat: StandardMaterial3D
var _last_transform: Transform3D = Transform3D.IDENTITY
var _motion: Transform3D = Transform3D.IDENTITY
var _motion_frame: int = -1

## Movement within one frame that counts as a teleport instead of motion (metres).
const TELEPORT_DISTANCE: float = 0.75


func _enter_tree() -> void:
	_sync_global_group()


func _exit_tree() -> void:
	if is_in_group("strand_hair_global_colliders"):
		remove_from_group("strand_hair_global_colliders")


func _ready() -> void:
	_last_transform = global_transform
	_rebuild_debug_mesh()
	_update_debug_visibility()


func _sync_global_group() -> void:
	if not is_inside_tree():
		return
	if enabled and is_global_interactor:
		if not is_in_group("strand_hair_global_colliders"):
			add_to_group("strand_hair_global_colliders")
	else:
		if is_in_group("strand_hair_global_colliders"):
			remove_from_group("strand_hair_global_colliders")


## Rigid motion of this collider since the last frame, in world space. Safe to ask for several times per frame,
## which happens when the scalp hair and the beard share a collider.
func get_frame_motion() -> Transform3D:
	var frame := Engine.get_process_frames()
	if frame == _motion_frame:
		return _motion
	var now := global_transform
	if _motion_frame < 0 or now.origin.distance_to(_last_transform.origin) > TELEPORT_DISTANCE:
		_motion = Transform3D.IDENTITY
	else:
		_motion = now * _last_transform.affine_inverse()
	_last_transform = now
	_motion_frame = frame
	return _motion


## Writes the 40 floats of ColliderData (see hair_simulate.glsl). `field_layer` is where the manager put `field` in
## its atlas.
func pack_into(dst: PackedFloat32Array, base: int, field_layer: int = 0) -> void:
	var xform := global_transform
	var scale_avg := maxf((xform.basis.get_scale().x + xform.basis.get_scale().y + xform.basis.get_scale().z) / 3.0, 1e-4)
	match shape_type:
		ShapeType.SPHERE:
			dst[base] = radius
		ShapeType.CAPSULE:
			dst[base] = height * 0.5
			dst[base + 1] = radius
			dst[base + 2] = radius_b
		ShapeType.ELLIPSOID:
			dst[base] = maxf(ellipsoid_radii.x, 0.005)
			dst[base + 1] = maxf(ellipsoid_radii.y, 0.005)
			dst[base + 2] = maxf(ellipsoid_radii.z, 0.005)
		ShapeType.FIELD:
			dst[base] = field.origin.x
			dst[base + 1] = field.origin.y
			dst[base + 2] = field.origin.z
			dst[base + 3] = field.cell_size
			dst[base + 4] = field.size.x
			dst[base + 5] = field.size.y
			dst[base + 6] = field.size.z
			dst[base + 7] = field_layer
	dst[base + 8] = float(shape_type)
	dst[base + 9] = surface_friction
	dst[base + 10] = margin
	dst[base + 11] = scale_avg
	dst[base + 12] = interaction_drag if is_interactive_brush else 0.0
	_pack_rows(dst, base + 16, xform.affine_inverse())
	_pack_rows(dst, base + 28, get_frame_motion())


## Whether the solver can use this collider now.
func is_usable() -> bool:
	return enabled and is_inside_tree() and (shape_type != ShapeType.FIELD or (field != null and field.is_valid()))


static func _pack_rows(dst: PackedFloat32Array, base: int, t: Transform3D) -> void:
	for row: int in range(3):
		dst[base + row * 4] = t.basis.x[row]
		dst[base + row * 4 + 1] = t.basis.y[row]
		dst[base + row * 4 + 2] = t.basis.z[row]
		dst[base + row * 4 + 3] = t.origin[row]


func _update_debug_visibility() -> void:
	if shape_type == ShapeType.FIELD and debug_visible and _debug_mesh_instance and _debug_mesh_instance.mesh == null:
		_rebuild_debug_mesh()
	if _debug_mesh_instance:
		_debug_mesh_instance.visible = enabled and debug_visible


func _update_debug_color() -> void:
	if _debug_mat:
		_debug_mat.albedo_color = (
			Color(1.0, 0.62, 0.12, 0.38) if (is_interactive_brush or is_global_interactor)
			else Color(0.15, 0.92, 0.65, 0.24)
		)


func _rebuild_debug_mesh() -> void:
	if not is_inside_tree():
		return
	if _debug_mesh_instance == null:
		_debug_mesh_instance = MeshInstance3D.new()
		_debug_mesh_instance.name = "_ColliderDebugMesh"
		_debug_mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_debug_mat = StandardMaterial3D.new()
		_debug_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_debug_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_debug_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		_update_debug_color()
		_debug_mesh_instance.material_override = _debug_mat
		add_child(_debug_mesh_instance, false, Node.INTERNAL_MODE_FRONT)

	_debug_mesh_instance.scale = Vector3.ONE
	_debug_mat.grow = shape_type == ShapeType.FIELD
	match shape_type:
		ShapeType.SPHERE:
			var sm := SphereMesh.new()
			sm.radius = radius + margin
			sm.height = (radius + margin) * 2.0
			sm.radial_segments = 16
			sm.rings = 10
			_debug_mesh_instance.mesh = sm
		ShapeType.CAPSULE:
			var cm := CapsuleMesh.new()
			cm.radius = maxf(radius, radius_b) + margin
			cm.height = height + cm.radius * 2.0
			cm.radial_segments = 16
			cm.rings = 6
			_debug_mesh_instance.mesh = cm
		ShapeType.ELLIPSOID:
			var em := SphereMesh.new()
			em.radius = 1.0
			em.height = 2.0
			em.radial_segments = 18
			em.rings = 12
			_debug_mesh_instance.mesh = em
			_debug_mesh_instance.scale = ellipsoid_radii + Vector3.ONE * margin
		ShapeType.FIELD:
			# Built when it is first shown, because it takes a moment. Drawn where hair stops, just above the skin.
			_debug_mat.grow_amount = margin + 0.002
			_debug_mesh_instance.mesh = field.get_surface_mesh() if debug_visible and field != null else null

	_debug_mesh_instance.visible = enabled and debug_visible
