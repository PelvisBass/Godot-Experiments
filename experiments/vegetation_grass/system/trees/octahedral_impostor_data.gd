@tool
class_name OctahedralImpostorData
extends Resource
## A baked octahedral impostor: atlases and the bounding sphere they were taken from.
## Made by OctahedralImpostorBaker.

@export var bake_version: int = 0
@export var asset_name: String = ""
@export var grid_size: int = 12
@export var cell_resolution: int = 160
@export var bounding_center: Vector3 = Vector3(0.0, 4.0, 0.0)
@export var bounding_radius: float = 5.0
@export var tree_height: float = 8.5

@export var albedo_alpha_texture: Texture2D = null
@export var normal_depth_texture: Texture2D = null
@export var orm_sss_texture: Texture2D = null


func is_valid_impostor() -> bool:
	return (
		grid_size >= 4
		and bounding_radius > 0.05
		and albedo_alpha_texture != null
		and normal_depth_texture != null
		and orm_sss_texture != null
	)
