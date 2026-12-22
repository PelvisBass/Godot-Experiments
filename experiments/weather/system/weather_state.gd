@tool
class_name WeatherState
extends Resource
## One snapshot of the weather. WeatherSystem blends between two of these over time and
## publishes the result to wind, clouds, water, vegetation and anything else that asks.
## All values are plain floats so consumers can read them without knowing this class.

enum Preset { CLEAR, FAIR_CUMULUS, PARTLY_CLOUDY, OVERCAST, RAIN, STORM, THUNDERHEADS, SNOW, BLIZZARD, HAILSTORM }

@export_group("Wind (near surface)")
@export_range(0.0, 30.0, 0.1) var wind_speed: float = 3.2
## Direction the wind blows TOWARDS, degrees clockwise from +X in the XZ plane.
@export_range(-180.0, 180.0, 1.0) var wind_heading_deg: float = 30.0
@export_range(0.0, 25.0, 0.1) var gust_strength: float = 4.0
@export_range(0.0, 3.0, 0.05) var turbulence: float = 0.8

@export_group("Clouds")
## Fraction of the sky covered (0 clear .. 1 overcast).
@export_range(0.0, 1.0, 0.01) var cloud_coverage: float = 0.4
## Dominant low-cloud type: 0 stratus, 0.25 stratocumulus, 0.5 cumulus, 0.75 cumulus congestus,
## 1 cumulonimbus. Consumers may vary it locally around this value.
@export_range(0.0, 1.0, 0.01) var cloud_type: float = 0.5
## Extinction multiplier (thin wisps .. dense storm cores).
@export_range(0.0, 3.0, 0.01) var cloud_density: float = 1.0
## Low-cloud base, and the ceiling the tallest clouds (towers) may reach, metres above sea level.
@export_range(200.0, 6000.0, 10.0) var cloud_base_altitude: float = 1400.0
@export_range(200.0, 14000.0, 10.0) var cloud_top_altitude: float = 6000.0
## Edge erosion by high-frequency noise (0 = soft blobs, 1 = ragged wisps).
@export_range(0.0, 1.0, 0.01) var cloud_erosion: float = 0.55
## Mid-level altocumulus / altostratus sheet coverage (around 4-6 km).
@export_range(0.0, 1.0, 0.01) var alto_coverage: float = 0.1
## High cirrus coverage (around 8-10 km).
@export_range(0.0, 1.0, 0.01) var cirrus_coverage: float = 0.3
## Precipitation intensity 0..1 (darkens cloud bases, drives rain systems and surface wetness).
@export_range(0.0, 1.0, 0.01) var precipitation: float = 0.0
## Air temperature near the ground, Celsius. Decides between rain and snow, freezing and melting.
@export_range(-30.0, 45.0, 0.5) var temperature: float = 14.0
## Hail intensity 0..1, falls along with the rain.
@export_range(0.0, 1.0, 0.01) var hail: float = 0.0
## How often lightning strikes, 0 never .. 1 several times a minute.
@export_range(0.0, 1.0, 0.01) var lightning: float = 0.0

@export_group("Atmosphere")
## Aerial-perspective haze density multiplier.
@export_range(0.0, 4.0, 0.01) var haze: float = 1.0
## Scales sun light reaching the ground (storm dimming), 0..1.
@export_range(0.0, 1.0, 0.01) var sun_strength: float = 1.0


const FLOAT_KEYS: PackedStringArray = [
	"wind_speed", "wind_heading_deg", "gust_strength", "turbulence",
	"cloud_coverage", "cloud_type", "cloud_density", "cloud_base_altitude", "cloud_top_altitude",
	"cloud_erosion", "alto_coverage", "cirrus_coverage", "precipitation", "haze", "sun_strength",
	"temperature", "hail", "lightning",
]


static func from_preset(preset: Preset) -> WeatherState:
	var w := WeatherState.new()
	match preset:
		Preset.CLEAR:
			w.wind_speed = 2.0; w.gust_strength = 1.5; w.turbulence = 0.4
			w.cloud_coverage = 0.06; w.cloud_type = 0.45; w.cloud_density = 0.7
			w.cloud_base_altitude = 1600.0; w.cloud_top_altitude = 3500.0; w.cloud_erosion = 0.7
			w.alto_coverage = 0.0; w.cirrus_coverage = 0.3
			w.haze = 0.6
		Preset.FAIR_CUMULUS:
			w.wind_speed = 3.2; w.gust_strength = 3.5; w.turbulence = 0.7
			w.cloud_coverage = 0.34; w.cloud_type = 0.52; w.cloud_density = 1.0
			w.cloud_base_altitude = 1300.0; w.cloud_top_altitude = 6500.0; w.cloud_erosion = 0.55
			w.alto_coverage = 0.12; w.cirrus_coverage = 0.4
			w.haze = 0.9
		Preset.PARTLY_CLOUDY:
			w.wind_speed = 4.5; w.gust_strength = 5.0; w.turbulence = 0.9
			w.cloud_coverage = 0.55; w.cloud_type = 0.62; w.cloud_density = 1.1
			w.cloud_base_altitude = 1200.0; w.cloud_top_altitude = 7000.0; w.cloud_erosion = 0.5
			w.alto_coverage = 0.4; w.cirrus_coverage = 0.35
			w.haze = 1.0; w.sun_strength = 0.92
		Preset.OVERCAST:
			w.wind_speed = 5.5; w.gust_strength = 4.0; w.turbulence = 0.9
			w.cloud_coverage = 0.92; w.cloud_type = 0.18; w.cloud_density = 1.0
			w.cloud_base_altitude = 900.0; w.cloud_top_altitude = 3000.0; w.cloud_erosion = 0.3
			w.alto_coverage = 0.75; w.cirrus_coverage = 0.2
			w.haze = 1.5; w.sun_strength = 0.45
		Preset.RAIN:
			w.wind_speed = 7.0; w.gust_strength = 7.0; w.turbulence = 1.3
			w.cloud_coverage = 0.97; w.cloud_type = 0.3; w.cloud_density = 1.6
			w.cloud_base_altitude = 700.0; w.cloud_top_altitude = 4000.0; w.cloud_erosion = 0.35
			w.alto_coverage = 0.85; w.cirrus_coverage = 0.1
			w.precipitation = 0.7; w.haze = 2.2; w.sun_strength = 0.28; w.temperature = 11.0
		Preset.STORM:
			w.wind_speed = 12.0; w.gust_strength = 12.0; w.turbulence = 2.0
			w.cloud_coverage = 0.72; w.cloud_type = 0.68; w.cloud_density = 2.2
			w.cloud_base_altitude = 800.0; w.cloud_top_altitude = 11000.0; w.cloud_erosion = 0.45
			w.alto_coverage = 0.3; w.cirrus_coverage = 0.6
			w.precipitation = 1.0; w.haze = 2.6; w.sun_strength = 0.22; w.temperature = 13.0; w.lightning = 0.7
		Preset.THUNDERHEADS:
			# Afternoon convection: fair cumulus with a few towers growing into anvils.
			w.wind_speed = 4.0; w.gust_strength = 5.0; w.turbulence = 1.0
			w.cloud_coverage = 0.4; w.cloud_type = 0.64; w.cloud_density = 1.3
			w.cloud_base_altitude = 1200.0; w.cloud_top_altitude = 11500.0; w.cloud_erosion = 0.5
			w.alto_coverage = 0.1; w.cirrus_coverage = 0.45
			w.haze = 1.1; w.sun_strength = 0.9; w.temperature = 24.0; w.lightning = 0.12
		Preset.SNOW:
			w.wind_speed = 1.8; w.gust_strength = 1.6; w.turbulence = 0.6
			w.cloud_coverage = 0.96; w.cloud_type = 0.12; w.cloud_density = 1.0
			w.cloud_base_altitude = 650.0; w.cloud_top_altitude = 2800.0; w.cloud_erosion = 0.3
			w.alto_coverage = 0.8; w.cirrus_coverage = 0.1
			w.precipitation = 0.55; w.haze = 2.4; w.sun_strength = 0.4; w.temperature = -4.0
		Preset.BLIZZARD:
			w.wind_speed = 13.0; w.gust_strength = 9.0; w.turbulence = 2.2
			w.cloud_coverage = 1.0; w.cloud_type = 0.2; w.cloud_density = 1.8
			w.cloud_base_altitude = 450.0; w.cloud_top_altitude = 4000.0; w.cloud_erosion = 0.3
			w.alto_coverage = 0.9; w.cirrus_coverage = 0.0
			w.precipitation = 1.0; w.haze = 4.0; w.sun_strength = 0.2; w.temperature = -11.0
		Preset.HAILSTORM:
			w.wind_speed = 8.0; w.gust_strength = 9.0; w.turbulence = 1.8
			w.cloud_coverage = 0.8; w.cloud_type = 0.9; w.cloud_density = 2.2
			w.cloud_base_altitude = 900.0; w.cloud_top_altitude = 11500.0; w.cloud_erosion = 0.45
			w.alto_coverage = 0.3; w.cirrus_coverage = 0.5
			w.precipitation = 0.45; w.haze = 1.8; w.sun_strength = 0.35; w.temperature = 9.0
			w.hail = 0.8; w.lightning = 0.35
	return w


func to_dictionary() -> Dictionary:
	var d := {}
	for k in FLOAT_KEYS:
		d[k] = float(get(k))
	return d


func blended(other: WeatherState, t: float) -> WeatherState:
	var w := WeatherState.new()
	var tt := clampf(t, 0.0, 1.0)
	for k in FLOAT_KEYS:
		var a: float = get(k)
		var b: float = other.get(k)
		if k == "wind_heading_deg":
			w.set(k, a + wrapf(b - a, -180.0, 180.0) * tt)
		else:
			w.set(k, lerpf(a, b, tt))
	return w
