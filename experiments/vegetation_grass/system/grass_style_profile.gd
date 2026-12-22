@tool
class_name GrassStyleProfile
extends Resource
## Portable configuration resource defining blade geometry, Voronoi clumping,
## wind response, realistic PBR/translucency colors, and stylized painterly cel appearance.

@export var profile_name: String = "Lush Meadow"

@export_group("Blade Geometry")
@export_range(0.15, 2.2, 0.01) var blade_height: float = 0.62
@export_range(0.0, 0.8, 0.01) var height_variation: float = 0.42
## Width at the base in metres, next to the camera. Distant blades are drawn wider.
@export_range(0.004, 0.1, 0.001) var blade_width: float = 0.021
@export_range(0.35, 1.6, 0.02) var width_taper: float = 0.72
@export_range(0.05, 0.85, 0.01) var natural_bend: float = 0.34
@export_range(0.0, 0.45, 0.01) var droop_curve: float = 0.22
@export_range(0.0, 1.6, 0.05) var view_thickening: float = 0.65

@export_group("Voronoi Clumping")
@export_range(0.4, 5.0, 0.05) var clump_scale: float = 1.45
@export_range(0.0, 0.75, 0.02) var clump_pull: float = 0.38
@export_range(0.0, 0.7, 0.02) var clump_height_influence: float = 0.48
@export_range(0.0, 1.0, 0.02) var clump_facing_cohesion: float = 0.52

@export_group("Wind & Elasticity")
@export_range(0.1, 3.0, 0.02) var wind_flexibility: float = 1.05
@export_range(0.0, 1.5, 0.02) var flutter_strength: float = 0.34
@export_range(1.0, 12.0, 0.1) var flutter_frequency: float = 5.4
@export_range(0.0, 0.65, 0.02) var gust_highlight_strength: float = 0.24

@export_group("Colors & Shading")
@export var root_color: Color = Color(0.075, 0.135, 0.048, 1.0)
@export var mid_color: Color = Color(0.195, 0.345, 0.095, 1.0)
@export var tip_color: Color = Color(0.445, 0.565, 0.185, 1.0)
@export var dry_tip_color: Color = Color(0.645, 0.545, 0.245, 1.0)
@export var translucency_color: Color = Color(0.62, 0.78, 0.20, 1.0)
@export_range(0.0, 2.0, 0.02) var translucency_strength: float = 0.78
@export_range(0.1, 1.0, 0.02) var roughness: float = 0.44
@export_range(0.0, 1.2, 0.02) var specular_strength: float = 0.46
@export_range(0.0, 0.9, 0.02) var root_ao: float = 0.22
@export_range(0.4, 2.5, 0.05) var ao_power: float = 1.15
@export_range(0.0, 1.0, 0.02) var curved_normal_strength: float = 0.62
@export_range(0.0, 1.0, 0.02) var terrain_normal_blend: float = 0.42

@export_group("Stylization (Painterly / Cel)")
@export_range(0.0, 1.0, 0.02) var stylized_blend: float = 0.0
@export var cel_shadow_tint: Color = Color(0.13, 0.24, 0.34, 1.0)
@export var cel_gust_streak_color: Color = Color(0.76, 0.92, 0.42, 1.0)
@export_range(0.0, 1.0, 0.02) var cel_shadow_threshold: float = 0.22
@export_range(0.01, 0.4, 0.01) var cel_shadow_softness: float = 0.10


## Gives a meadow_terrain.gdshader material the colours of this grass, seen from above with its shade.
func apply_to_ground(ground: ShaderMaterial) -> void:
	ground.set_shader_parameter("meadow_soil_color", root_color)
	ground.set_shader_parameter("meadow_lush_color", mid_color.darkened(0.3))
	ground.set_shader_parameter("meadow_dry_color", dry_tip_color.darkened(0.52))
	ground.set_shader_parameter("stylized_blend", stylized_blend)


static func create_lush_meadow() -> GrassStyleProfile:
	var p := GrassStyleProfile.new()
	p.profile_name = "Lush Meadow"
	p.blade_height = 0.52
	p.height_variation = 0.46
	p.blade_width = 0.021
	p.width_taper = 0.72
	p.natural_bend = 0.38
	p.droop_curve = 0.25
	p.view_thickening = 0.72
	p.clump_scale = 1.45
	p.clump_pull = 0.40
	p.clump_height_influence = 0.50
	p.clump_facing_cohesion = 0.55
	p.wind_flexibility = 1.05
	p.flutter_strength = 0.26
	p.flutter_frequency = 2.6
	p.gust_highlight_strength = 0.30
	p.root_color = Color(0.16, 0.21, 0.09, 1.0)
	p.mid_color = Color(0.27, 0.39, 0.14, 1.0)
	p.tip_color = Color(0.42, 0.54, 0.21, 1.0)
	p.dry_tip_color = Color(0.68, 0.61, 0.36, 1.0)
	p.translucency_color = Color(0.66, 0.76, 0.24, 1.0)
	p.translucency_strength = 0.92
	p.roughness = 0.48
	p.specular_strength = 0.42
	p.root_ao = 0.22
	p.ao_power = 1.15
	p.curved_normal_strength = 0.64
	p.terrain_normal_blend = 0.42
	p.stylized_blend = 0.0
	return p


static func create_windswept_reed() -> GrassStyleProfile:
	var p := GrassStyleProfile.new()
	p.profile_name = "Tall Wind-Swept Reed"
	p.blade_height = 1.18
	p.height_variation = 0.36
	p.blade_width = 0.022
	p.width_taper = 0.85
	p.natural_bend = 0.52
	p.droop_curve = 0.36
	p.view_thickening = 0.55
	p.clump_scale = 1.95
	p.clump_pull = 0.46
	p.clump_height_influence = 0.54
	p.clump_facing_cohesion = 0.62
	p.wind_flexibility = 1.18
	p.flutter_strength = 0.26
	p.flutter_frequency = 1.65
	p.gust_highlight_strength = 0.34
	p.root_color = Color(0.22, 0.22, 0.12, 1.0)
	p.mid_color = Color(0.42, 0.43, 0.24, 1.0)
	p.tip_color = Color(0.68, 0.63, 0.43, 1.0)
	p.dry_tip_color = Color(0.76, 0.68, 0.48, 1.0)
	p.translucency_color = Color(0.86, 0.84, 0.58, 1.0)
	p.translucency_strength = 0.96
	p.roughness = 0.38
	p.specular_strength = 0.58
	p.root_ao = 0.16
	p.ao_power = 1.25
	p.curved_normal_strength = 0.68
	p.terrain_normal_blend = 0.35
	p.stylized_blend = 0.0
	return p


static func create_painterly_cel() -> GrassStyleProfile:
	var p := GrassStyleProfile.new()
	p.profile_name = "Painterly Cel Meadow"
	p.blade_height = 0.68
	p.height_variation = 0.34
	p.blade_width = 0.040
	p.width_taper = 0.58
	p.natural_bend = 0.38
	p.droop_curve = 0.24
	p.view_thickening = 0.92
	p.clump_scale = 1.65
	p.clump_pull = 0.42
	p.clump_height_influence = 0.44
	p.clump_facing_cohesion = 0.68
	p.wind_flexibility = 1.10
	p.flutter_strength = 0.22
	p.flutter_frequency = 2.2
	p.gust_highlight_strength = 0.56
	p.root_color = Color(0.10, 0.27, 0.18, 1.0)
	p.mid_color = Color(0.17, 0.40, 0.19, 1.0)
	p.tip_color = Color(0.37, 0.57, 0.22, 1.0)
	p.dry_tip_color = Color(0.55, 0.62, 0.26, 1.0)
	p.translucency_color = Color(0.74, 0.95, 0.36, 1.0)
	p.translucency_strength = 0.55
	p.roughness = 0.65
	p.specular_strength = 0.22
	p.root_ao = 0.38
	p.ao_power = 0.92
	p.curved_normal_strength = 0.28
	p.terrain_normal_blend = 0.82
	p.stylized_blend = 1.0
	p.cel_shadow_tint = Color(0.11, 0.26, 0.36, 1.0)
	p.cel_gust_streak_color = Color(0.60, 0.72, 0.36, 1.0)
	p.cel_shadow_threshold = 0.24
	p.cel_shadow_softness = 0.08
	return p


static func create_autumn_steppe() -> GrassStyleProfile:
	var p := GrassStyleProfile.new()
	p.profile_name = "Golden Autumn Steppe"
	p.blade_height = 0.66
	p.height_variation = 0.48
	p.blade_width = 0.018
	p.width_taper = 0.78
	p.natural_bend = 0.44
	p.droop_curve = 0.30
	p.view_thickening = 0.68
	p.clump_scale = 1.70
	p.clump_pull = 0.44
	p.clump_height_influence = 0.50
	p.clump_facing_cohesion = 0.56
	p.wind_flexibility = 1.12
	p.flutter_strength = 0.25
	p.flutter_frequency = 2.1
	p.gust_highlight_strength = 0.30
	p.root_color = Color(0.24, 0.17, 0.09, 1.0)
	p.mid_color = Color(0.5, 0.38, 0.18, 1.0)
	p.tip_color = Color(0.7, 0.55, 0.29, 1.0)
	p.dry_tip_color = Color(0.7, 0.42, 0.22, 1.0)
	p.translucency_color = Color(0.92, 0.68, 0.22, 1.0)
	p.translucency_strength = 0.92
	p.roughness = 0.42
	p.specular_strength = 0.52
	p.root_ao = 0.20
	p.ao_power = 1.15
	p.curved_normal_strength = 0.65
	p.terrain_normal_blend = 0.38
	p.stylized_blend = 0.0
	return p
