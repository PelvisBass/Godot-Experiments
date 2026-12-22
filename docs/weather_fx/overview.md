# Weather effects (`experiments/weather_fx/`)

What the weather does to a scene: rain, snow, hail, puddles, lightning and sound. It reads its orders from
`experiments/weather/` (wind and weather state) and lights up `experiments/volumetric_clouds/`, but needs neither.

![Showcase](showcase_sheet.jpg)

## The idea

Two orthographic cameras follow the player and store depth only:

- **The cover map** looks straight down and gives the height of whatever is on top. Snow, puddles, splashes, drips
  and icicles use it.
- **The rain map** looks along the falling rain, so it is a shadow map for rain. What it cannot see stays dry,
  including the lee side of a wall and the floor just inside a doorway.

A compute pass (`ground_memory.glsl`) keeps a map of the ground: wetness, water, snow depth and how far the snow is
pressed down. A second layer holds the floor below roofs: it learns that floor's height from the roof's edge
inwards, and how much snow blows in. Everything else reads those textures, so any mesh takes part without preparation.

```text
WeatherSystem ─► WeatherFX ─► WeatherMaps: SkyCoverCamera x2 ─► GroundMemory (compute) ─► wx_* global textures
   (group)          │
                    ├─ Precipitation: drops, tufts, curtains, hail, flakes, loose snow, splashes, drips,
                    │                 icicles
                    ├─ SnowBlanket: nested grid rings laid over the snow height
                    ├─ SkyProbe ─► CPU ─► WeatherAudio, LensDrops
                    └─ weather_surface / weather_foliage / weather_overlay shaders
LightningStorm ─► bolt, flash light, clouds (group "lightning_provider"), thunder
WeatherLighting ─► sun, sky, fog, exposure          DistantWeather ─► rain shafts, rainbow
```

## The maps

`WeatherMaps` holds one set: both cameras, which take turns in one small viewport, and the ground.

| Global texture | Format | Holds |
| :--- | :--- | :--- |
| `wx_cover_tex` | R32F | height of whatever is on top |
| `wx_snow_tex` | RGBA32F | height and depth of the snow surface, on top and below roofs |
| `wx_look_tex` | RGBA8 | wetness, puddle, pressed snow, nearness of a roof |
| `wx_rain_tex` | R32F | distance along the rain to the first thing it hits |
| `wx_ripple_tex` | RGBA16F | a repeating tile of rain rings |

- **Nothing scrolls.** The ground maps wrap around the world: a texel keeps its place for as long as that place is in
  reach. Shaders read them at `wx_uv(xz)` where `wx_inside(xz)` is above 0.
- **Work is spread over frames.** The ground is updated every third frame, each capture every 3 (Ultra, High), 5
  (Medium) or 8 frames (Low). On High and Ultra no two of them share a frame.
- **Captures only need shape.** During them the weather materials skip their whole `fragment()`. Own shaders can do the
  same with `wx_capturing(CAMERA_VISIBLE_LAYERS)`.
- **Changing quality** fills a second set from the first, then swaps them.

## What is simulated and what is a trick

| Part | |
| :--- | :--- |
| Shelter from rain and snow | Real, per pixel, at map resolution (8 cm on High) |
| Snow and water building up, melting, drying | Simple rates per map cell, not physics. Much faster than nature by default |
| Snow shape at edges, drifts behind walls | Rules: a limit on slope near edges, extra snow in the lee |
| Snow below the edge of a roof | Stored per cell, from the rain map under a slowly changing wind. Drawn as raised snow, then as grains |
| Loose snow in the wind | Each grain or ribbon follows a curved path fixed in the world, over the real snow height. It takes no snow away and builds no drifts |
| Splashes | Land on the real surface and stay there. They are not tied to single drops |
| Footprints | Real displacement of the snow surface, but nothing pushes back on physics bodies |
| Puddles | Level ground and noise decide where. Water does not flow |
| Puddle mirror | Stronger than real water, because it reads better |
| Drops | Placed by a formula in the vertex shader. They do not collide one by one |
| Runs on walls, drops on the lens | Animated patterns |
| Rainbow | At the true angles (42 and 51 degrees) opposite the sun. It has no link to where rain falls |
| Sounds | Synthesized with numpy, see below |

## Using it

Copy `experiments/weather_fx/system/` into the project and let the editor scan it.

```gdscript
var fx := WeatherFX.get_or_create(get_tree())
fx.quality = WeatherQuality.from_tier(WeatherQuality.Tier.HIGH)
fx.convert_materials(level_root)          # StandardMaterial3D -> weather_surface or weather_foliage
fx.add_overlay(prop, 0.5)                 # or keep the material and lay wetness and thin snow over it
add_child(LightningStorm.new())
add_child(WeatherLighting.new())          # optional: drives sun, ProceduralSkyMaterial, fog, exposure
add_child(WeatherAudio.new())
add_child(LensDrops.new())
add_child(DistantWeather.new())
```

Without a `weather_provider`, set `precipitation`, `temperature`, `hail` and `wind` on `WeatherFX`. It snows below
about 0 °C and rains above 2 °C, with sleet in between.

- **Own shaders:** include `weather_surface.gdshaderinc` and call `wx_weather_surface()` at the end of `fragment()`.
- **Trees, characters, small or moving things:** put them on render layer 19 (`WeatherFX.NO_BLANKET_LAYER`). They
  still stop rain, but the snow surface does not drape over them.
- **Footprints:** add a `WeatherInteractor` under each foot or wheel, or call `press_snow()`.
- **How long prints last:** `prints_last`. At 1 a print is gone once as much snow has fallen as it is deep. Default 1.5.
- **Loose snow:** `blowing_snow` scales it, 0 turns it off. It needs lying powder and more than about 1 m/s of wind;
  powder packs in some minutes after the snowfall, and at once in a thaw.
- **Change quality at any time:** the new maps take over wetness, water, snow and prints from the old ones.
- **Start in deep winter:** `set_ground(wetness, water, snow_m, ice, icicles)`.
- **Surface sounds:** `body.set_meta(&"weather_surface", "metal")`, or `wood`, `leaves`, `water`, `stone`.
- **Your own recordings:** `WeatherAudio.overrides = {"rain_heavy": my_stream}`. The keys are the file names in
  `system/audio/`.
- **Photosensitive players:** `LightningStorm.reduce_flashing` replaces the flicker with one soft pulse.
- **Anti-aliasing:** use SMAA. Temporal anti-aliasing blurs rain, thins lightning and rings both with dark edges. This
  project has TAA on, so the showcase switches it off for its own viewport.

Shader globals named `wx_*` are registered at run time, so no project setting is needed. The editor preview of these
materials may stay blank until the game runs.

## Sound

`audio/source/make_sounds.py` made all 21 files from noise, resonators and a simple thunder model, so nothing in
it comes from a recording. Rain blends three beds by intensity. Up to nine emitters sit where rain lands nearby and sound like that
surface. Under a roof the outside grows quiet and dull and the roof drums. Thunder arrives after distance / 343 s.

Measured from recordings of the showcase, at the default volume: steady rain −18.7 LUFS, storm with a strike at 320 m
−17.4 LUFS, under the workshop roof −22.4 LUFS, snowfall −44.5 LUFS. Peaks stay below −9.9 dB. Nobody has judged
these sounds by ear yet.

## Demos

`demo/weather_showcase.tscn`: a village square. Right mouse looks, WASD walks, Shift hurries, F flies, 1 to 9 and 0
weather, N time of day, L lightning, B rolls a ball, T fast ground, G quality, F1 to F6 views, M sound, H panel.
The village's textures are drawn by `demo/textures/source/make_textures.py`. Its trees come from the grass experiment.
`demo/greybox.tscn` is the plain test yard, with the plans `rain`, `night` and `snow`.

Captures and measurements run from the command line and then quit:

```bash
godot --path . --audio-driver Dummy res://experiments/weather_fx/demo/weather_showcase.tscn -- shots=/some/folder plan=dusk
```

Plans: `day`, `dusk`, `night`, `white`, `storm`, `extras`, `motion`, `overlay`, `sound`, `swaps`, `bench`, `edges`, `prints`,
`keep`, `tiers`, `wind`, `pinned`. `prints` and `keep` also print the snow depth on the map next to that of open ground.

## Measurements

RTX 5070, Ryzen 5 9600X, 1920 x 1080, uncapped, December 2026. View 1 of the showcase at dusk with clouds and eleven
shadowed lamps. Mean of 240 frames. "Added" is against the same scene with the weather nodes off (4.98 ms).
The materials keep their weather code in both cases. Two runs differed by up to 0.1 ms.

| Tier | Storm frame | Added | Blizzard frame | Added | Video memory, whole demo |
| :--- | :---: | :---: | :---: | :---: | :---: |
| Low | 5.73 ms | 0.8 ms | 5.41 ms | 0.4 ms | 480 MB |
| Medium | 6.24 ms | 1.3 ms | 5.64 ms | 0.7 ms | 513 MB |
| High | 6.68 ms | 1.7 ms | 6.24 ms | 1.3 ms | 559 MB |
| Ultra | 7.95 ms | 3.0 ms | 7.78 ms | 2.8 ms | 868 MB |

Scripts on the CPU: `WeatherFX` 0.043 ms, sound 0.006 ms, the rest together 0.010 ms per frame. Five rounds of switching
between Low and Ultra end at the same video memory each time. No other graphics card was measured.

## Known limits

- Two heights per map cell: the topmost surface, and one floor below it. That floor counts as level from the roof's
  edge inwards, so a floor much higher or lower than the ground outside gets no blown-in snow.
- The maps reach 32 m (Low, Medium) or 40 m (High, Ultra) from the camera. Beyond that surfaces take the
  average state of open ground, without shelter.
- What leaves the map is forgotten: walk away and back, and footprints are gone.
- Going down in quality blurs prints, and going up again cannot sharpen them.
- Rain slants at most 45 degrees.
- Clouds are not in the sky reflection, so puddles mirror the plain sky colour.
- Open problems are in `experiments/weather_fx/TODO.md`.

## Mistakes worth not repeating

- **Keys F8 and F9 in a demo:** when a game is started from the editor, these stop and freeze it.
- **Splashes that walked along:** each was an offset from the camera, so it slid with the player until it died. Now each
  repeats in a square fixed in the world, and the camera only decides which copy shows. Measured with the clock stopped
  and the camera moved 0.4 m sideways or 0.5 m up: they stay within 0.4 cm, the resolution of the test.
- **Blowing snow that jumped with the relief:** it read the ground below it anew every frame. A grain now reads seven
  points of its whole path, which stay the same for its life, and glides along the curve through them. It climbs low
  things, sinks slowly behind edges and ends at walls.
- **Half floats for slow changes:** one frame of snowfall is less than a 16-bit value can add to deep snow. Prints lost a
  whole rounding step per frame, deep snow stopped growing, and a quality change made it jump. The state maps are now
  32-bit. Measured after that: the map stays within 2 mm of open ground for 30 s of snowfall and through all levels.
- **Snow edges that followed the gusts:** shelter, drifts and the ripple pattern read the live wind. Lying snow now uses
  a wind averaged over about 40 s, and its ripples keep the direction they started with.
- **Prints vanished in seconds:** falling snow refilled them at a fixed rate instead of by depth. A boot was also
  narrower than two texels, so the map could not hold it. Stamps now have a minimum radius.
- **172 MB lost per quality change:** a signal connection bound to its own emitter kept every old map alive.
- **Compute shaders did not change:** a game started from the command line runs the last import. Scan in the editor
  after editing a `.glsl` file.
- **White blobs in puddles:** the sharp glint of a sun that was behind closed clouds. `WeatherLighting` now turns
  the sun's specular off as the deck closes.

- **Black in reflection probes:** the materials turned normals by `FRONT_FACING`, which is the wrong way round when
  Godot draws a probe, so every surface was lit from behind. Culled materials need no such test. Two-sided ones now ask
  which side faces the camera.
- **Drifts that sank at once:** the raised snow was switched off by the depth on open ground, while drifts are up to 3.25
  times as deep. `drift_depth` now follows the deepest drift that the rules allow, and the surface stays until it is gone.

## Sources

- Sébastien Lagarde's rain work, as covered by fxguide: <https://www.fxguide.com/?p=42356> (wet surfaces, ripples)
- Crytek on the thunder shower in *Hunt: Showdown*:
  <https://huntshowdown.com/news/behind-the-storm-technical-design-of-thundershower-in-hunt-showdown>
- Colin Barré-Brisebois, *Deformable Snow Rendering in Batman: Arkham Origins*, GDC 2014:
  <https://www.slideshare.net/colinbb/gdc2014-deformable-snow-rendering-in-batman-arkham-origins>
- Godot `CompositorEffect`: <https://docs.godotengine.org/en/latest/classes/class_compositoreffect.html>
