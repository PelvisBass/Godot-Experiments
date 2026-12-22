extends SceneTree
## Bakes the collision fields of the demo heads and hand.
## godot --path . -s res://experiments/strand_hair/tools/bake_body_fields.gd [head_id ...]

const FOLDER: String = "res://experiments/strand_hair/demo/assets/heads/"


func _initialize() -> void:
	var names: PackedStringArray = OS.get_cmdline_user_args()
	if names.is_empty():
		names = PackedStringArray(HairDemoCharacter.HEAD_IDS)
		names.append("hand_realistic")
	for id: String in names:
		var is_hand := id == "hand_realistic"
		var model := (load(FOLDER + id + ".glb") as PackedScene).instantiate() as Node3D
		var started := Time.get_ticks_msec()
		var field: StrandHairBodyField
		if is_hand:
			field = StrandHairBodyField.bake_from_node(model, 0.002)
		else:
			field = StrandHairBodyField.bake_from_node(model, 0.004, _is_on_bust)
		var path := FOLDER + id + "_field.res"
		var error := ResourceSaver.save(field, path, ResourceSaver.FLAG_COMPRESS)
		print("%s: %s cells, %d ms, error %d" % [path, field.size, Time.get_ticks_msec() - started, error])
		model.free()
	quit()


## Same cut as bust_skin.gdshader, so that hair does not rest on skin that is not drawn.
static func _is_on_bust(point: Vector3) -> bool:
	return point.y >= -0.13 or Vector2(point.x / 0.2, (point.y + 0.13) / 0.165).length() <= 1.0
