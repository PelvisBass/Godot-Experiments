class_name RagdollOverlay
extends MeshInstance3D
## Draws what the balance controller thinks: support area, capture point, wanted pressure and step target.

var target: ActiveRagdoll
var _mesh := ImmediateMesh.new()
var _material := StandardMaterial3D.new()

func _ready() -> void:
	mesh = _mesh; top_level = true; cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	extra_cull_margin = 10000.0
	_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED; _material.vertex_color_use_as_albedo = true
	_material.no_depth_test = true; _material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA; _material.cull_mode = BaseMaterial3D.CULL_DISABLED

func _process(_delta: float) -> void:
	_mesh.clear_surfaces()
	if not visible or not is_instance_valid(target) or not target.built: return
	global_transform = Transform3D.IDENTITY
	var b: ActiveRagdollBalance = target.balance
	_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES, _material)
	if target.state == ActiveRagdoll.State.STANDING:
		var y: float = minf(b.sole(0).y, b.sole(1).y) + 0.015
		for i: int in range(1, b.support.size() - 2): _tri(_at(b.support[0], y), _at(b.support[i], y), _at(b.support[i + 1], y), Color(0.3, 0.8, 1.0, 0.30))
		_disc(Vector3(b.pressure.x, y, b.pressure.z), 0.035, Color(1.0, 0.85, 0.2, 0.95))
		_disc(Vector3(b.capture.x, y, b.capture.z), 0.05, Color(0.3, 1.0, 0.4, 0.95) if b.capture_out < 0.0 else Color(1.0, 0.25, 0.2, 0.95))
		if b.swing >= 0: _disc(b.step_target + Vector3.UP * 0.02, 0.09, Color(1.0, 0.5, 0.1, 0.6))
	_disc(target.com, 0.04, Color(1, 1, 1, 0.9))
	for i: int in range(1, ActiveRagdollRig.COUNT): # weakened joints glow
		if target.vigor[i] < 0.95: _disc(target.xf[i].origin, 0.09, Color(1.0, 0.15, 0.1, 0.75 * (1.0 - target.vigor[i])))
	for s: int in 2:
		if target.reactions.grips[s].is_valid(): _disc(target.seg_com[ActiveRagdoll.ARM[s] + 2], 0.08, Color(0.2, 1.0, 0.9, 0.8))
	_mesh.surface_end()

func _at(p: Vector2, y: float) -> Vector3: return Vector3(p.x, y, p.y)

func _tri(a: Vector3, b: Vector3, c: Vector3, color: Color) -> void:
	for p: Vector3 in [a, b, c]: _mesh.surface_set_color(color); _mesh.surface_add_vertex(p)

func _disc(at: Vector3, radius: float, color: Color) -> void:
	var camera: Camera3D = get_viewport().get_camera_3d()
	if camera == null: return
	var x: Vector3 = camera.global_basis.x * radius; var y: Vector3 = camera.global_basis.y * radius
	for i: int in 12:
		var a: float = TAU * i / 12.0; var c: float = TAU * (i + 1) / 12.0
		_tri(at, at + x * cos(a) + y * sin(a), at + x * cos(c) + y * sin(c), color)
