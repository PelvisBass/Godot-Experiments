# Weather & Shared Wind (`experiments/weather/`)

One wind and one weather source that every experiment can read, without any experiment depending
on another's classes. `demo/weather_demo.tscn` shows clouds, grass, trees and rain under one
`WeatherSystem`.

```text
experiments/weather/system/
├── global_wind_field.gd      # GlobalWindField: GPU 256² wind texture + CPU sample_wind / altitude profile
├── wind_force_zone.gd        # WindForceZone: local fans, blasts, vortices (up to 8)
├── weather_state.gd          # WeatherState resource + 10 presets, blendable
├── weather_system.gd         # WeatherSystem node: transitions, drives the wind field
└── shaders/wind_field_compute.glsl
```

## The soft-binding protocol

Consumers find providers through **scene groups** and call them by **method name**. Nothing in
`strand_hair/`, `fluid_water/`, `vegetation_grass/` or `volumetric_clouds/` references
`GlobalWindField` or `WeatherSystem`. Any node that implements these methods can stand in, for example a
game's own networked weather.

### Group `"wind_provider"`

| Member | Type | Used by |
| :--- | :--- | :--- |
| `sample_wind(world_pos: Vector3) -> Vector3` | m/s, world space, includes gusts, zones, shockwaves and altitude shear | hair (per groom), water (domain centre) |
| `get_mean_wind(altitude: float) -> Vector3` | m/s, gust-free mean at a world altitude | clouds (advection + shear) |
| `get_wind_time() -> float` | s, the wind animation clock | grass, trees |
| `get_active_shockwaves() -> Array[Dictionary]` | live radial blasts | grass/tree interaction field |
| `wind_texture`, `field_origin_xz`, `field_extent`, `is_gpu_ready` | properties of the 256² GPU field | grass, impostor trees |

### Group `"weather_provider"`

`get_weather() -> Dictionary` with the keys of `WeatherState.FLOAT_KEYS`: `wind_speed`,
`wind_heading_deg`, `gust_strength`, `turbulence`, `cloud_coverage`, `cloud_type`, `cloud_density`, `cloud_base_altitude`, `cloud_top_altitude`,
`cloud_erosion`, `alto_coverage`, `cirrus_coverage`, `precipitation`, `temperature` (°C, decides between rain and snow), `hail`, `lightning`, `haze`, `sun_strength`.
Consumers read only the keys they know. `cloud_type` is the dominant low-cloud type (0 stratus,
0.25 stratocumulus, 0.5 cumulus, 0.75 congestus, 1 cumulonimbus), and `cloud_top_altitude` is the
ceiling the tallest towers may reach, not the height of every cloud.

### Altitude profile

Surface winds are slow and turbulent; winds aloft are faster and veer. `GlobalWindField` applies
a power-law profile above `surface_layer_height` (`shear_exponent` 0.14, the neutral-stability
value used in wind engineering) and an Ekman-style veer of `veer_degrees_per_km` (18°/km),
capped at `max_upper_wind`. So a 4 m/s breeze on the grass becomes roughly 6–8 m/s at
cumulus level. The clouds use the base-to-top difference to lean their tops downwind.

### The wind texture

256 x 256 texels, RGBA16F, 160 m wide, centred on the camera and snapped to whole texels. Red and
green are the wind along world X and Z in m/s, blue is gust strength (0 to 1), alpha is turbulence
(−1 to 1). In a spatial shader:

```glsl
vec2 uv = (world_xz - wind_origin_xz) / wind_extent;
vec2 wind = textureLod(wind_field_tex, uv, 0.0).rg;
```

### Gusts

Gust fronts travel at `gust_speed`, smaller eddies at about half of it. Their position is added up
frame by frame, so a change of speed, direction or wavelength bends the pattern and never makes it
jump. `sample_wind()` repeats the shader's function on the CPU with the same integer noise.

### Shelter

`set_ground(heights, origin_xz, size_xz)` gives the wind a height map (one float per texel, in metres), and
`add_ground_box()` adds houses and walls to it. For every texel and every `sample_wind()` call, 20 steps upwind look for
whatever rises most steeply above the point, as in Winstral and others' upwind-slope index for snow drift. The
steeper it is, the less wind is left. The curve is fitted to solid windbreaks: about a third of the wind at 5 times
their height behind them, 60 % at 10 and 85 % at 20. The same map lets zones and shockwaves fade with height on the
grass, as they always did in `sample_wind()`.

```gdscript
wind.set_ground(height_image, Vector2(-260, -260), Vector2(520, 520))
wind.add_ground_box(house.global_transform, Vector3(9, 6, 6))
```

This is a rule, not a flow simulation: air does not speed up over a crest or between houses, and does not curl
behind them. Without a height map everything is as before.

### Local wind

`WindForceZone` is a fan, an outward blast or a whirlwind. `trigger_shockwave(position, radius)`
sends out a ring that also flattens grass.

## Who reads what

| Experiment | Reads | Effect |
| :--- | :--- | :--- |
| Grass / impostor trees | GPU wind texture, wind time, shockwaves | sway, gust waves, blast flattening |
| Strand hair | `sample_wind` at each groom (`use_shared_wind`) | replaces the manager's own gust model |
| Fluid water | `sample_wind` at the domain centre, `precipitation` | wind stress on the SWE momentum (Wu 1982 drag), cat's-paw ripples, ocean chop, rain ripples |
| Volumetric clouds | `get_mean_wind` at base/mid/top, full weather dictionary | drift, shear lean, coverage/genus/altitudes/density blend |

## Integration

```gdscript
# One weather node drives everything. It creates a GlobalWindField if none exists.
var weather := WeatherSystem.new()
weather.initial_preset = WeatherState.Preset.FAIR_CUMULUS
add_child(weather)

# Later: blend to a storm over 30 s. Clouds, water, hair and grass follow.
weather.transition_to_preset(WeatherState.Preset.STORM, 30.0)
```

Without a `WeatherSystem`, each consumer falls back to its own exported values, so every module
still runs alone.

Execution order: `WeatherSystem` −130, `GlobalWindField` −120, consumers after (clouds −90).

## Known limitations

- The GPU wind texture covers 160 m around the camera; beyond it, consumers use `get_mean_wind`.
- Without `set_ground()` nothing gives shelter, and zones and shockwaves act on grass at any height.
- Trees give no shelter, and wind does not speed up over crests.
- Water wind stress is one uniform vector per domain, not a spatial field.
- Hair samples wind once per groom (at its root), not per strand.

## Demo

`demo/weather_demo.tscn`: `F1`–`F7`, `8`, `9` and `0` weather, `X` shockwave, `V` whirlwind, `1`–`4` views, right
mouse and WASD fly, `H` panel. The windsocks follow `sample_wind()`, the grass next to them the texture. One stands in the
lee of a barn. Rain and snow come from `experiments/weather_fx/`.

## Measured

RTX 5070, Ryzen 5 9600X, Godot 4.8 stable, December 2026.

| What | Result |
| :--- | ---: |
| `sample_wind` against the texture, 2704 points with three zones, a shockwave and turbulence 2 | mean 0.002, worst 0.017 m/s |
| The same over hills and a barn, with a whirlwind and a blast at 1, 8 and 30 m, 2333 points | mean 0.006, worst 0.018 m/s |
| Largest change in one frame at 60 fps, steady wind | 0.038 m/s |
| Same while speed, heading and wavelength all change | 0.031 m/s |
| `sample_wind`, three zones in the scene | 13 µs |
| `sample_wind` with a height map | 16 to 17 µs |
| Demo in a storm, 1920x1080, uncapped | 5.7 ms GPU |
