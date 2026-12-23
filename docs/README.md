# Godot 4.8 experiments

A collection of game-tech prototypes for Godot 4.8 (Forward+, Vulkan `RenderingDevice`, Jolt). The part worth
keeping of every experiment sits in its `system/` folder and can be copied into another project.

| Experiment | What it is | Demo scenes | Docs |
| :--- | :--- | :--- | :--- |
| **Strand hair** | GPU-simulated strand hair: 19 hairstyles, 8 facial styles, headwear that presses it down, hands that comb through it, crowds | `strand_hair_demo` | [overview](strand_hair/overview.md), [physics](strand_hair/physics_and_collisions.md), [rendering and LOD](strand_hair/rendering_and_lod.md), [stylised](strand_hair/stylized_anime.md), [short hair](strand_hair/short_hair.md), [facial hair](strand_hair/facial_hair.md), [headwear](strand_hair/headwear.md), [integration](strand_hair/integration_guide.md), [measurements](strand_hair/benchmarks.md) |
| **Fluid water** | Shallow-water simulation coupled to liquid particles, open sea, underwater view, buoyancy | `lab_tank_demo`, `waterfall_flume_demo`, `coastal_cove_demo` | [overview](fluid_water/overview.md), [research and architecture](fluid_water/research_and_architecture.md) |
| **Bottle liquid** | Ray-traced glass and liquid that keeps its volume at any tilt, sloshes and foams | `bottle_liquid_demo` | [overview](bottle_liquid/overview.md) |
| **Grass and trees** | Bézier-blade grass that can be trampled, octahedral impostor forests | `grass_demo`, `forest_impostor_demo` | [grass](vegetation_grass/overview.md), [impostors](vegetation_grass/octahedral_impostors.md) |
| **Weather effects** | Rain, snow that builds up and takes footprints, puddles, hail, lightning and sound, all kept out by roofs | `weather_showcase`, `greybox` | [overview](weather_fx/overview.md) |
| **Weather and wind** | One wind field and one weather state (10 presets) that the other experiments follow | `weather_demo` | [overview](weather/overview.md) |
| **Volumetric clouds** | Ray-marched clouds from stratus to anvils that the camera can fly through | `volumetric_clouds_demo` | [overview](volumetric_clouds/overview.md) |
| **Shader experiments** | Smaller single-shader effects. So far: retroreflective road signs, studs and clothing; tinted window glass with rain on it | `retroreflection_demo`, `glass_demo` | [index](shader_experiments/README.md), [retroreflection](shader_experiments/retroreflection.md), [glass and rain](shader_experiments/glass.md) |
| **Anime shader** | Cel shading for characters that works with every light, including probes, lightmaps and real-time GI, with outlines, painted face shadows, eyes that show through hair, rim light and hair shine. The demo joins most of the other experiments | `anime_demo`, `light_room` | [overview](anime_shader/overview.md) |
| **Active ragdoll** | Simulated characters that balance with torque-limited muscles, take catching steps, brace, grab railings, hold wounds and get up | `street_reactions_demo` | [overview](active_ragdoll/overview.md), [research and architecture](active_ragdoll/research_and_architecture.md) |

Known problems are listed in the `TODO.md` of an experiment where there is one.

## Running a demo

Open the project in Godot 4.8. **F5** starts the [menu](menu/overview.md), which leads to every demo in the table except
`greybox`, a test scene. Any demo also runs on its own: open `experiments/<name>/demo/<scene>.tscn` and press **F6**. Keys are listed on screen or in the experiment's docs.

## Layout

```text
docs/<name>/                 architecture, integration, limitations, measurements
experiments/<name>/system/   the portable module, with its shaders
experiments/<name>/demo/     showcase scenes and their assets
menu/                        the start screen and the control panels of the demos; no `system/` folder depends on it
```

## Taking a module into a game

1. Copy `experiments/<name>/system/` anywhere into the project, for example `addons/<name>/`.
2. Let the editor scan the files so that the `class_name` scripts are registered.
3. Follow the integration part of the experiment's docs.

What makes that possible:

- **No autoloads.** Shared managers add themselves to the scene tree when the first component needs them.
- **`system/` never refers to `demo/`.**
- **Paths are relative to the script**, so the folder can live anywhere.
- **Links between experiments are optional.** Wind and weather are found through the scene groups
  `"wind_provider"` and `"weather_provider"` and called by method name. Without a provider every module uses its
  own settings.

## Cost at a glance

RTX 5070, Ryzen 5 9600X, 1920 x 1080, uncapped, December 2026. Times are GPU milliseconds; the scenes differ, so
the rows cannot be added up. Conditions and more numbers are in the docs of each experiment.

| Experiment | Case | GPU |
| :--- | :--- | :---: |
| Strand hair | one head close up, whole frame | 1.5 to 4.5 ms (1.2 with it hidden) |
| Strand hair | 15 / 32 / 50 heads, camera further back each time | 9.1 / 5.8 / 4.1 ms |
| Fluid water | lab tank / waterfall / coastal cove | 0.52 / 0.66 / 1.18 ms |
| Bottle liquid | six bottles, only the bottles | 0.47 ms |
| Grass | whole demo, Low to Ultra | 1.4 to 2.9 ms (1.0 without grass) |
| Impostor forest | whole demo, three views | 3.0 to 4.7 ms |
| Clouds | added by the clouds, High | 0.9 to 3.6 ms |
| Weather effects | added to a village at dusk, storm, Low / Medium / High / Ultra (frame time) | 0.8 / 1.3 / 1.7 / 3.0 ms |
| Weather effects | the same in a blizzard | 0.4 / 0.7 / 1.3 / 2.8 ms |
| Weather demo | clouds, grass, trees and rain in a storm | 5.7 ms |
| Glass and rain | added by three wet windows and the rain on them (frame time) | 0.6 to 1.0 ms |
| Anime shader | whole bus stop scene with weather, noon to rainy night | 4.1 to 6.7 ms |
| Anime shader | two characters in a portrait, compared with ordinary materials | 0.1 to 0.2 ms more |

The active ragdoll runs on the CPU: about 0.1 ms per character and physics tick, at 120 ticks per second.
