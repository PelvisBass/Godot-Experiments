class_name BottleLiquidProfile
extends Resource
## What is in the bottle and what the bottle is made of: optical, slosh, foam and carbonation properties.

enum FluidPreset {
	CRAFT_BEER = 0,
	RED_WINE = 1,
	AGED_WHISKEY = 2,
	SPARKLING_SODA = 3,
	MANA_POTION = 4,
	GOLDEN_HONEY = 5,
}

@export var preset_name: String = "Water"

@export_group("Liquid Optics")
## Colour white light has after travelling `transmission_depth` through the liquid (Beer-Lambert).
@export var transmission_color: Color = Color(0.85, 0.95, 0.98)
@export_range(0.002, 0.5, 0.001, "suffix:m") var transmission_depth: float = 0.05
@export_range(1.0, 1.7, 0.001) var ior: float = 1.333
## Cloudiness: how much light the liquid scatters per metre. 0 is perfectly clear.
@export_range(0.0, 60.0, 0.1) var turbidity: float = 0.0
@export var scatter_color: Color = Color(1.0, 1.0, 1.0)
## Light the liquid gives off by itself, per metre travelled through it, in slowly drifting wisps.
@export var emission_color: Color = Color(0.15, 0.75, 1.0)
@export_range(0.0, 60.0, 0.1) var emission_strength: float = 0.0

@export_group("Glass")
## Colour white light has after travelling 1 cm through the glass.
@export var glass_color: Color = Color(0.96, 0.985, 0.975)
@export_range(1.3, 1.9, 0.005) var glass_ior: float = 1.52
@export_range(0.0, 1.0, 0.01) var condensation: float = 0.0

@export_group("Slosh")
## 0 = water, 1 = thick honey. Sets damping, bubble speed and how readily the surface ripples.
@export_range(0.0, 1.0, 0.01) var viscosity: float = 0.05
@export_range(0.1, 2.0, 0.05) var slosh_sensitivity: float = 1.0
## How far the liquid climbs the glass (surface tension).
@export_range(0.0, 0.006, 0.0001, "suffix:m") var meniscus_height: float = 0.0022

@export_group("Foam")
@export var foam_color: Color = Color(0.95, 0.90, 0.78)
@export_range(0.0, 0.08, 0.001, "suffix:m") var base_foam_thickness: float = 0.0
@export_range(0.0, 0.16, 0.001, "suffix:m") var shake_foam_boost: float = 0.0
@export_range(0.02, 2.5, 0.01) var foam_settle_rate: float = 0.2

@export_group("Carbonation")
@export_range(0.0, 1.0, 0.01) var bubble_density: float = 0.0
@export_range(0.0, 1.0, 0.01) var shake_bubble_boost: float = 0.0
@export_range(0.001, 0.4, 0.001, "suffix:m/s") var bubble_rise_speed: float = 0.06
@export_range(0.3, 3.0, 0.05) var bubble_scale: float = 1.0


static func create_preset(preset: FluidPreset) -> BottleLiquidProfile:
	var p := BottleLiquidProfile.new()
	match preset:
		FluidPreset.CRAFT_BEER:
			p.preset_name = "Craft Beer"
			p.transmission_color = Color(0.95, 0.72, 0.24)
			p.transmission_depth = 0.050
			p.ior = 1.345
			p.turbidity = 1.6
			p.scatter_color = Color(0.98, 0.78, 0.40)
			p.glass_color = Color(0.97, 0.98, 0.97)
			p.condensation = 0.45
			p.viscosity = 0.08
			p.foam_color = Color(0.94, 0.88, 0.74)
			p.base_foam_thickness = 0.014
			p.shake_foam_boost = 0.050
			p.foam_settle_rate = 0.12
			p.bubble_density = 0.65
			p.shake_bubble_boost = 0.35
			p.bubble_rise_speed = 0.055
		FluidPreset.RED_WINE:
			p.preset_name = "Red Wine"
			p.transmission_color = Color(0.66, 0.10, 0.16)
			p.transmission_depth = 0.022
			p.ior = 1.344
			p.turbidity = 1.0
			p.scatter_color = Color(0.60, 0.10, 0.16)
			p.glass_color = Color(0.72, 0.86, 0.70)
			p.viscosity = 0.10
			p.foam_color = Color(0.80, 0.52, 0.58)
			p.shake_foam_boost = 0.010
			p.foam_settle_rate = 0.45
			p.shake_bubble_boost = 0.15
		FluidPreset.AGED_WHISKEY:
			p.preset_name = "Aged Whiskey"
			p.transmission_color = Color(0.93, 0.60, 0.20)
			p.transmission_depth = 0.065
			p.ior = 1.361
			p.turbidity = 0.8
			p.scatter_color = Color(0.90, 0.45, 0.12)
			p.glass_color = Color(0.985, 0.99, 0.99)
			p.viscosity = 0.14
			p.foam_color = Color(0.90, 0.78, 0.58)
			p.shake_foam_boost = 0.008
			p.foam_settle_rate = 0.60
			p.shake_bubble_boost = 0.20
		FluidPreset.SPARKLING_SODA:
			p.preset_name = "Sparkling Lime Soda"
			p.transmission_color = Color(0.74, 0.94, 0.52)
			p.transmission_depth = 0.055
			p.ior = 1.340
			p.turbidity = 1.5
			p.scatter_color = Color(0.75, 0.98, 0.60)
			p.glass_color = Color(0.96, 0.99, 0.975)
			p.condensation = 0.65
			p.viscosity = 0.03
			p.foam_color = Color(0.90, 0.96, 0.88)
			p.base_foam_thickness = 0.003
			p.shake_foam_boost = 0.045
			p.foam_settle_rate = 0.40
			p.bubble_density = 1.0
			p.bubble_rise_speed = 0.085
			p.bubble_scale = 1.1
		FluidPreset.MANA_POTION:
			p.preset_name = "Luminous Elixir"
			p.transmission_color = Color(0.30, 0.70, 0.96)
			p.transmission_depth = 0.060
			p.ior = 1.38
			p.turbidity = 2.0
			p.scatter_color = Color(0.20, 0.60, 1.0)
			p.emission_color = Color(0.10, 0.62, 1.0)
			p.emission_strength = 6.0
			p.glass_color = Color(0.95, 0.975, 0.99)
			p.viscosity = 0.22
			p.foam_color = Color(0.55, 0.85, 0.98)
			p.base_foam_thickness = 0.002
			p.shake_foam_boost = 0.025
			p.foam_settle_rate = 0.30
			p.bubble_density = 0.35
			p.shake_bubble_boost = 0.40
			p.bubble_rise_speed = 0.030
			p.bubble_scale = 1.5
		FluidPreset.GOLDEN_HONEY:
			p.preset_name = "Thick Golden Honey"
			p.transmission_color = Color(0.94, 0.62, 0.10)
			p.transmission_depth = 0.045
			p.ior = 1.49
			p.turbidity = 3.0
			p.scatter_color = Color(1.0, 0.74, 0.24)
			p.glass_color = Color(0.98, 0.985, 0.985)
			p.viscosity = 0.95
			p.slosh_sensitivity = 0.7
			p.meniscus_height = 0.0035
			p.foam_color = Color(0.98, 0.84, 0.50)
			p.bubble_density = 0.10
			p.bubble_rise_speed = 0.002
			p.bubble_scale = 1.6
	return p
