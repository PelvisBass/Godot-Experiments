@tool
class_name CloudStyleProfile
extends Resource
## How clouds look and how much they cost. Weather (coverage, genus, altitudes...) lives elsewhere;
## this is the art-direction and quality side, so one weather system can drive many styles.

enum Preset { REALISTIC, SOFT_PAINTERLY, CEL_SHADED, INK_OUTLINE }
enum Quality { LOW, MEDIUM, HIGH, ULTRA }

@export_group("Shape")
## World size of one tile of the base shape noise (m). Larger = bigger, smoother cloud bodies.
@export_range(1000.0, 40000.0, 100.0) var shape_scale: float = 7000.0
## World size of one tile of the erosion detail noise (m).
@export_range(100.0, 6000.0, 10.0) var detail_scale: float = 900.0
## Size of the tiling weather map (m). Should be a multiple of shape_scale to wrap seamlessly.
@export_range(4000.0, 200000.0, 1000.0) var weather_extent: float = 35000.0
## Cloud clusters per weather-map edge.
@export_range(2, 24, 1) var weather_cell_count: int = 7
## Strength of the swirling distortion on the detail noise, in detail tiles.
@export_range(0.0, 1.0, 0.01) var curl_strength: float = 0.25
## Detail noise drifts this much faster than the bulk, so edges billow and evolve.
@export_range(0.0, 3.0, 0.05) var detail_drift: float = 1.3
## How far tops lean downwind: seconds of wind shear accumulated over the layer.
@export_range(0.0, 1800.0, 10.0) var shear_lean_seconds: float = 420.0

@export_group("Cloud Types")
## Maximum thickness (m) each low-cloud type grows to above the base. Cumulonimbus fill the layer
## up to the weather's top altitude. A column reaches 30-100% of its type's height, peaking at
## each cloud's core, so tall types dome over.
@export_range(50.0, 2000.0, 10.0) var stratus_height: float = 250.0
@export_range(100.0, 3000.0, 10.0) var stratocumulus_height: float = 600.0
@export_range(300.0, 5000.0, 10.0) var cumulus_height: float = 1600.0
@export_range(500.0, 9000.0, 10.0) var congestus_height: float = 4800.0
## How far the local type wanders from the weather's dominant type (0 = one type everywhere).
@export_range(0.0, 2.0, 0.01) var type_variety: float = 1.0
## How far cumulonimbus tops spread into anvils.
@export_range(0.0, 1.0, 0.01) var anvil_spread: float = 0.6

@export_group("Upper Layers")
## Altitude (m above ground_height) of the thin mid-level altocumulus / altostratus sheet.
@export_range(2000.0, 8000.0, 10.0) var altocumulus_altitude: float = 5200.0
## Altitude (m above ground_height) of the cirrus layer.
@export_range(5000.0, 14000.0, 10.0) var cirrus_altitude: float = 9500.0
## Brightness of the upper layers relative to the volumetric clouds.
@export_range(0.0, 3.0, 0.01) var upper_layer_brightness: float = 1.0

@export_group("Light")
## Extinction per unit density (1/m). Real cumulus is roughly 0.05-0.1 /m at full density.
@export_range(0.005, 0.4, 0.001) var extinction: float = 0.075
## Single-scattering albedo. Water droplets barely absorb, so close to 1.
@export_range(0.5, 1.0, 0.005) var albedo: float = 0.97
## Dual-lobe Henyey-Greenstein: strong forward lobe + weak back lobe.
@export_range(0.0, 0.95, 0.01) var phase_forward_g: float = 0.8
@export_range(-0.9, 0.0, 0.01) var phase_back_g: float = -0.25
@export_range(0.0, 1.0, 0.01) var phase_back_blend: float = 0.25
## Multiple-scattering octaves (Wrenninge): extinction a^i, contribution b^i, eccentricity c^i.
@export_range(1, 4, 1) var scattering_octaves: int = 3
@export_range(0.05, 1.0, 0.01) var octave_extinction: float = 0.5
@export_range(0.05, 1.0, 0.01) var octave_contribution: float = 0.6
@export_range(0.05, 1.0, 0.01) var octave_eccentricity: float = 0.5
## Extra forward glow around the sun ("silver lining").
@export_range(0.0, 6.0, 0.05) var silver_lining: float = 1.2
## Lower albedo where density is thin to reveal edge detail. Keep subtle (<0.35).
@export_range(0.0, 1.0, 0.01) var edge_darkening: float = 0.2
## Beer-Powder sunward edge darkening (artistic, not physical).
@export_range(0.0, 1.0, 0.01) var powder: float = 0.0
## Minimum phase value of the first scattering octave, so clouds facing away from the sun are not grey.
@export_range(0.0, 0.3, 0.001) var back_scatter_floor: float = 0.05
## Sky light darkens in the creases between billows and inside the cloud core (0 = flat ambient).
@export_range(0.0, 1.0, 0.01) var crease_darkening: float = 0.75
## Exponent on the eroded density: low = dense, well-defined billowy surfaces; 1 = soft fog.
@export_range(0.15, 1.0, 0.01) var surface_sharpness: float = 0.35
## Multiplier on the sun light reaching the clouds.
@export_range(0.0, 20.0, 0.05) var sun_intensity: float = 9.0
## Light that seeps through thick clouds to their undersides. Makes an overcast sky bright or gloomy.
@export_range(0.0, 0.5, 0.005) var seeping_light: float = 0.05
## Multiplier on sky/ground ambient light inside the clouds.
@export_range(0.0, 4.0, 0.05) var ambient_strength: float = 1.0
## Haze density for distant clouds (1/m) at weather haze = 1.
@export_range(0.0, 0.0002, 0.000001) var haze_density: float = 0.000028
## Cloud shadows on the ground (screen-space multiply on opaque pixels).
@export_range(0.0, 1.0, 0.01) var ground_shadow_strength: float = 0.75

@export_group("Stylize")
## 0 = physically based, 1 = fully stylized lighting.
@export_range(0.0, 1.0, 0.01) var stylize: float = 0.0
@export_range(1.0, 8.0, 1.0) var light_bands: float = 3.0
@export_range(0.0, 0.5, 0.01) var band_softness: float = 0.08
## Crisp, cartoon-like silhouettes instead of soft wispy falloff.
@export_range(0.0, 1.0, 0.01) var edge_hardness: float = 0.0
@export var shadow_tint: Color = Color(0.42, 0.48, 0.66)
@export var lit_tint: Color = Color(1.0, 0.97, 0.92)
@export var rim_color: Color = Color(1.0, 0.92, 0.75)
@export_range(0.0, 4.0, 0.05) var rim_strength: float = 1.0
## Share of the sky/ground ambient kept in stylized mode.
@export_range(0.0, 1.0, 0.01) var stylized_ambient: float = 0.35
@export var outline_color: Color = Color(0.12, 0.13, 0.2)
@export_range(0.0, 1.0, 0.01) var outline_strength: float = 0.0

@export_group("Quality")
@export var quality: Quality = Quality.HIGH:
	set(v):
		quality = v
		_apply_quality()
## Trace at full resolution (sharper, ~4x trace cost) instead of 1 pixel per 2x2 block per frame.
@export var full_resolution: bool = true
## Variable-rate trace: rays within this many degrees of straight up are traced one frame in four
## (quarter rate, filled in temporally). Players rarely look straight up. 0 disables.
@export_range(0.0, 89.0, 1.0) var reduced_rate_cone_up_deg: float = 40.0
## The same for rays within this many degrees of straight down (looking down from above the
## clouds). Off by default: flying views often look down at the deck.
@export_range(0.0, 89.0, 1.0) var reduced_rate_cone_down_deg: float = 0.0
## Beyond this distance (m) the light march uses half its steps. 0 disables.
@export_range(0.0, 100000.0, 100.0) var light_lod_distance: float = 15000.0
@export_range(16, 256, 1) var max_view_steps: int = 112
@export_range(2, 10, 1) var light_steps: int = 6
## Nearest/farthest march step (m) and step growth per metre of distance.
@export_range(5.0, 400.0, 1.0) var min_step: float = 32.0
@export_range(50.0, 4000.0, 10.0) var max_step: float = 900.0
@export_range(0.0, 0.1, 0.0005) var step_growth: float = 0.012
## Farthest distance clouds are traced (m).
@export_range(5000.0, 200000.0, 1000.0) var max_distance: float = 80000.0
## History weight of the new frame (lower = smoother, more ghosting).
@export_range(0.02, 1.0, 0.01) var temporal_blend: float = 0.12


func _apply_quality() -> void:
	match quality:
		Quality.LOW:
			full_resolution = false; max_view_steps = 56; light_steps = 4; min_step = 60.0; max_step = 1600.0; step_growth = 0.02
		Quality.MEDIUM:
			full_resolution = false; max_view_steps = 80; light_steps = 5; min_step = 45.0; max_step = 1200.0; step_growth = 0.016
		Quality.HIGH:
			full_resolution = true; max_view_steps = 112; light_steps = 6; min_step = 32.0; max_step = 900.0; step_growth = 0.012
		Quality.ULTRA:
			full_resolution = true; max_view_steps = 176; light_steps = 8; min_step = 20.0; max_step = 600.0; step_growth = 0.008


static func from_preset(preset: Preset) -> CloudStyleProfile:
	var p := CloudStyleProfile.new()
	match preset:
		Preset.REALISTIC:
			pass
		Preset.SOFT_PAINTERLY:
			p.stylize = 0.6
			p.light_bands = 5.0
			p.band_softness = 0.3
			p.edge_hardness = 0.25
			p.shadow_tint = Color(0.55, 0.52, 0.72)
			p.lit_tint = Color(1.0, 0.95, 0.86)
			p.rim_color = Color(1.0, 0.85, 0.7)
			p.rim_strength = 1.4
			p.stylized_ambient = 0.5
			p.curl_strength = 0.15
		Preset.CEL_SHADED:
			p.stylize = 1.0
			p.light_bands = 2.0
			p.band_softness = 0.04
			p.edge_hardness = 0.85
			p.shadow_tint = Color(0.38, 0.45, 0.72)
			p.lit_tint = Color(1.0, 1.0, 1.0)
			p.rim_color = Color(1.0, 0.98, 0.9)
			p.rim_strength = 2.0
			p.stylized_ambient = 0.25
			p.curl_strength = 0.05
			p.extinction = 0.15
		Preset.INK_OUTLINE:
			p.stylize = 1.0
			p.light_bands = 3.0
			p.band_softness = 0.02
			p.edge_hardness = 0.9
			p.shadow_tint = Color(0.62, 0.66, 0.8)
			p.lit_tint = Color(0.99, 0.98, 0.94)
			p.rim_strength = 0.6
			p.stylized_ambient = 0.2
			p.outline_strength = 0.85
			p.curl_strength = 0.05
			p.extinction = 0.18
	return p
