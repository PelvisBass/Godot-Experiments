class_name BounceLight
extends Node
## The graphics setting for bounced light. Add one node to every level that has reflection probes, a baked LightmapGI or
## a VoxelGI, and let the settings menu call `BounceLight.choose(quality)`. The choice also holds for levels loaded later.
##
## Works for every material, not only for the anime shader. If a level lacks what was chosen, it falls back to the next
## cheaper thing it has.

enum Quality { OFF, PROBES, LIGHTMAP, VOXEL_GI, SDFGI }

const NAMES: Dictionary[Quality, String] = {
	Quality.OFF: "Off", Quality.PROBES: "Reflection probes", Quality.LIGHTMAP: "Lightmap", Quality.VOXEL_GI: "VoxelGI",
	Quality.SDFGI: "SDFGI",
}
const GROUP: StringName = &"bounce_light"

## A lightmap already holds the light of lamps whose bake mode is Static. Left on, they would light characters twice.
@export var hide_baked_lamps: bool = true

## What is active in this level after falling back.
var active: Quality = Quality.OFF

static var chosen: Quality = Quality.LIGHTMAP

var _light_data: Dictionary[LightmapGI, LightmapGIData] = {}
var _voxels: Array[VoxelGI] = []
var _probes: Dictionary[ReflectionProbe, ReflectionProbe.AmbientMode] = {}
var _lamps: Array[Light3D] = []
var _hidden: Array[Light3D] = []
var _environment: Environment = null
var _had_sdfgi: bool = false


## Sets the quality for this and every later level. Save the number with your other settings.
static func choose(quality: Quality) -> void:
	chosen = quality
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	if tree != null:
		tree.call_group(GROUP, &"apply")


func _ready() -> void:
	add_to_group(GROUP)
	collect()


func _exit_tree() -> void:
	if _environment != null: # a resource, which may be in use elsewhere
		_environment.sdfgi_enabled = _had_sdfgi


## Looks at the level again. Call it after adding probes, lamps or a WorldEnvironment to a running level.
func collect() -> void:
	var level: Node = owner if owner != null else get_parent()
	for node: Node in level.find_children("*", "", true, false):
		if node is LightmapGI and (node as LightmapGI).light_data != null:
			_light_data[node as LightmapGI] = (node as LightmapGI).light_data
		elif node is VoxelGI and not _voxels.has(node as VoxelGI):
			_voxels.append(node as VoxelGI)
		elif node is ReflectionProbe and not _probes.has(node as ReflectionProbe):
			_probes[node as ReflectionProbe] = (node as ReflectionProbe).ambient_mode
		elif node is Light3D and (node as Light3D).light_bake_mode == Light3D.BAKE_STATIC and not _lamps.has(node as Light3D):
			_lamps.append(node as Light3D)
		elif node is WorldEnvironment and _environment == null and (node as WorldEnvironment).environment != null:
			_environment = (node as WorldEnvironment).environment
			_had_sdfgi = _environment.sdfgi_enabled
	apply()


## What this level offers, for greying out entries in a menu.
func available() -> Array[Quality]:
	var found: Array[Quality] = [Quality.OFF]
	if not _probes.is_empty():
		found.append(Quality.PROBES)
	if not _light_data.is_empty():
		found.append(Quality.LIGHTMAP)
	if _voxels.any(func(voxels: VoxelGI) -> bool: return is_instance_valid(voxels) and voxels.data != null):
		found.append(Quality.VOXEL_GI)
	if _environment != null:
		found.append(Quality.SDFGI)
	return found


func apply() -> void:
	active = Quality.OFF
	for quality: Quality in available():
		if quality <= chosen:
			active = quality
	for node: Variant in _light_data:
		if is_instance_valid(node):
			(node as LightmapGI).light_data = _light_data[node] if active == Quality.LIGHTMAP else null
	for node: Variant in _voxels:
		if is_instance_valid(node):
			(node as VoxelGI).visible = active == Quality.VOXEL_GI
	for node: Variant in _probes: # they keep reflecting, but their ambient light would cover the other systems
		if is_instance_valid(node):
			(node as ReflectionProbe).ambient_mode = _probes[node] if active == Quality.PROBES else ReflectionProbe.AMBIENT_DISABLED
	if _environment != null:
		_environment.sdfgi_enabled = active == Quality.SDFGI
	for node: Variant in _hidden:
		if is_instance_valid(node):
			(node as Light3D).visible = true
	_hidden.clear()
	if active == Quality.LIGHTMAP and hide_baked_lamps:
		for node: Variant in _lamps:
			if is_instance_valid(node) and (node as Light3D).visible:
				(node as Light3D).visible = false
				_hidden.append(node as Light3D)
