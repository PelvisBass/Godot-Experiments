extends SceneTree
## Writes light_room_set.tscn: godot --headless --path . -s <this file>. Then open the scene in the editor, select the
## LightmapGI and press Bake Lightmaps.

const TARGET: String = "res://experiments/anime_shader/demo/assets/light_room/light_room_set.tscn"

var _room: Node3D = Node3D.new()


func _initialize() -> void:
	_room.name = "LightRoomSet"
	var white := Color(0.82, 0.80, 0.76)
	_box("Floor", Vector3(0.0, -0.1, 0.0), Vector3(12.0, 0.2, 5.0), Color(0.50, 0.36, 0.25))
	_box("Ceiling", Vector3(0.0, 3.1, 0.0), Vector3(12.0, 0.2, 5.0), white)
	_box("Back", Vector3(0.0, 1.5, -2.6), Vector3(12.0, 3.0, 0.2), white)
	_box("Left", Vector3(-6.1, 1.5, 0.0), Vector3(0.2, 3.4, 5.4), Color(0.85, 0.16, 0.10))
	_box("Right", Vector3(6.1, 1.5, 0.0), Vector3(0.2, 3.4, 5.4), Color(0.10, 0.28, 0.85))
	# Two wall stubs keep the middle dark.
	for x: float in [-2.0, 2.0]:
		_box("Stub%d" % int(x), Vector3(x, 1.5, -1.75), Vector3(0.2, 3.0, 1.5), white)
		_box("Lintel%d" % int(x), Vector3(x, 2.7, 0.75), Vector3(0.2, 0.6, 3.5), white)
	_box("Bench", Vector3(0.0, 0.25, -1.9), Vector3(1.8, 0.5, 0.6), Color(0.35, 0.24, 0.16))
	_lamp("WarmLamp", Vector3(-5.0, 2.4, -1.4), Color(1.0, 0.78, 0.52), 3.2)
	_lamp("ColdLamp", Vector3(5.0, 2.4, -1.4), Color(0.50, 0.70, 1.0), 2.2)
	var baked := LightmapGI.new()
	baked.quality = LightmapGI.BAKE_QUALITY_MEDIUM
	baked.generate_probes_subdiv = LightmapGI.GENERATE_PROBES_SUBDIV_16
	baked.interior = true
	_add(baked, "LightmapGI")
	var scene := PackedScene.new()
	scene.pack(_room)
	print("saved: ", error_string(ResourceSaver.save(scene, TARGET)))
	_room.free()
	quit()


func _add(node: Node, title: String) -> void:
	node.name = title
	_room.add_child(node)
	node.owner = _room


func _box(title: String, at: Vector3, size: Vector3, color: Color) -> void:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.9
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh.add_uv2 = true
	mesh.material = material
	var made := MeshInstance3D.new()
	made.mesh = mesh
	made.position = at
	_add(made, title)


func _lamp(title: String, at: Vector3, color: Color, energy: float) -> void:
	var made := OmniLight3D.new()
	made.position = at
	made.light_color = color
	made.light_energy = energy
	made.omni_range = 7.0
	made.shadow_enabled = true
	made.light_bake_mode = Light3D.BAKE_STATIC
	_add(made, title)
