# Godot 4.8 experiments

Reusable game-tech prototypes for Godot 4.8: strand hair, simulated water, liquid in bottles, grass and forests,
weather, volumetric clouds, an anime shader and characters that keep their own balance. Each one is a self-contained folder you can copy into your own project.
Free to use under the [MIT licence](LICENSE).

<table>
  <tr>
    <td align="center" width="33%"><a href="#strand-hair"><img src="docs/images/thumb_hair.jpg" width="100%" alt="Strand hair"><br><sub>Strand hair</sub></a></td>
    <td align="center" width="33%"><a href="#fluid-water"><img src="docs/images/thumb_water.jpg" width="100%" alt="Fluid water"><br><sub>Fluid water</sub></a></td>
    <td align="center" width="33%"><a href="#bottle-liquid"><img src="docs/images/thumb_bottles.jpg" width="100%" alt="Bottle liquid"><br><sub>Bottle liquid</sub></a></td>
  </tr>
  <tr>
    <td align="center" width="33%"><a href="#grass-and-trees"><img src="docs/images/thumb_grass.jpg" width="100%" alt="Grass"><br><sub>Grass</sub></a></td>
    <td align="center" width="33%"><a href="#grass-and-trees"><img src="docs/images/thumb_forest.jpg" width="100%" alt="Impostor forest"><br><sub>Impostor forest</sub></a></td>
    <td align="center" width="33%"><a href="#weather-effects"><img src="docs/images/thumb_weather_fx.jpg" width="100%" alt="Weather effects"><br><sub>Weather effects</sub></a></td>
  </tr>
  <tr>
    <td align="center" width="33%"><a href="#wind-and-weather"><img src="docs/images/thumb_weather.jpg" width="100%" alt="Wind and weather"><br><sub>Wind and weather</sub></a></td>
    <td align="center" width="33%"><a href="#volumetric-clouds"><img src="docs/images/thumb_clouds.jpg" width="100%" alt="Volumetric clouds"><br><sub>Volumetric clouds</sub></a></td>
    <td align="center" width="33%"><a href="#retroreflection"><img src="docs/images/thumb_shaders.jpg" width="100%" alt="Retroreflection"><br><sub>Retro&shy;reflection</sub></a></td>
  </tr>
  <tr>
    <td align="center" width="33%"><a href="#glass-and-rain"><img src="docs/images/thumb_glass.jpg" width="100%" alt="Glass and rain"><br><sub>Glass and rain</sub></a></td>
    <td align="center" width="33%"><a href="#active-ragdoll"><img src="docs/images/thumb_ragdoll.jpg" width="100%" alt="Active ragdoll"><br><sub>Active ragdoll</sub></a></td>
    <td align="center" width="33%"><a href="#anime-shader"><img src="docs/images/thumb_anime.jpg" width="100%" alt="Anime shader"><br><sub>Anime shader</sub></a></td>
  </tr>
</table>

## Getting started

1. Clone the repository and open it in **Godot 4.8** (Forward+ renderer, Jolt physics).
2. Let the first import finish.
3. Press **F5** for the menu and pick a demo. In a demo, `Esc` pauses it and leads back. You can also open any demo's
   scene and press **F6**. Every demo lists its controls on the left; `H` hides them.

![The menu: a village in a storm fills the screen, with a row of demos below it](docs/images/menu.jpg)

Tested on Linux with Vulkan on an RTX 5070. On Windows the project is set to Direct3D 12, which has not been tested.
The modules use compute shaders, so the Compatibility renderer will not work.

The project includes the [Godot AI](addons/godot_ai/README.md) editor plugin that was used during development. No
experiment needs it; you can turn it off under **Project Settings → Plugins**.

## Using a module in your game

1. Copy `experiments/<name>/system/` anywhere into your project, for example `addons/<name>/`.
2. Let the editor scan the files so the `class_name` scripts are registered.
3. Follow the integration notes in that experiment's [documentation](docs/README.md).

There are no autoloads and no fixed paths, and `system/` never depends on the demo. The links between experiments
are optional: wind and weather are found through scene groups, and every module runs without them.

These are experiments, not a finished add-on. Open problems are listed in the `TODO.md` file beside each experiment.

---

## Strand hair

![Eight heads with different hairstyles, a hat and a beard](docs/images/strand_hair.jpg)

Hair simulated and drawn as individual strands on the GPU, for one close-up character or a crowd.

- 19 hairstyles (14 realistic, 5 stylised cel-shaded) and 8 facial hair styles
- Headwear that presses the hair down and lets it out below the rim
- Collisions against the head and body, and hands that comb through the hair
- Level of detail by distance; the demo goes up to 50 characters

**Demo:** `experiments/strand_hair/demo/strand_hair_demo.tscn`. `←` `→` hairstyle, `B` head, `N` facial hair,
`E` headwear, `G` hand, `C` crowd, `M` head motion, `F` fan, `O` debug views.

**Cost:** 1.5 to 4.5 ms of GPU time for the whole frame with one head close up, at 1080p.

**Docs:** [overview](docs/strand_hair/overview.md) · [physics](docs/strand_hair/physics_and_collisions.md) ·
[rendering](docs/strand_hair/rendering_and_lod.md) · [stylised](docs/strand_hair/stylized_anime.md) ·
[integration](docs/strand_hair/integration_guide.md) · [benchmarks](docs/strand_hair/benchmarks.md)

## Fluid water

![A coastal cove, a waterfall close up, surf between rocks, and the view under water](docs/images/fluid_water.jpg)

Water that is simulated rather than animated: a shallow-water solver on the GPU, with 3D particles wherever water
leaves the surface.

- Waves run up beaches and drain back; rivers flow over whatever terrain you give it
- Waterfalls, breaking crests and splashes return their water to the simulation when they land
- Open sea to the horizon, an underwater view, shore wetness and caustics
- Buoyancy and wakes for any `RigidBody3D`, plus a stylised look

**Demos:** `experiments/fluid_water/demo/`: `coastal_cove_demo.tscn` (everything), `waterfall_flume_demo.tscn` (falls
and breakers) and `lab_tank_demo.tscn` (accuracy). Left drag splashes, right drag orbits, number keys change the view.

**Cost:** 0.5 to 1.2 ms of GPU time, depending on the demo.

**Docs:** [overview](docs/fluid_water/overview.md) · [research and architecture](docs/fluid_water/research_and_architecture.md)

## Bottle liquid

![Six bottles of different drinks, one being tipped, and the foam from the side and from above](docs/images/bottle_liquid.jpg)

Glass bottles with liquid that sloshes and keeps its volume at any angle, ray traced in one draw call.

- Real refraction, total internal reflection and colour that deepens with thickness
- Slosh that depends on bottle size, fill level and viscosity
- Foam that grows when shaken, rising bubbles, several bottle shapes and six liquids
- Works on any `Node3D` or `RigidBody3D`

**Demo:** `experiments/bottle_liquid/demo/bottle_liquid_demo.tscn`. Left drag to grab and shake, `Q` `E` tilt,
`Space` shake, `1`–`6` liquid, `F` drop a physics bottle.

**Cost:** 0.47 ms of GPU time for six bottles.

**Docs:** [overview](docs/bottle_liquid/overview.md)

## Grass and trees

![A meadow in summer, in autumn, close up, and in the painted style](docs/images/grass.jpg)

Grass made of real curved blades, not textured cards.

- Blades thin out with distance in four rings around the camera
- Grass is pushed aside and trampled by moving objects and shockwaves
- Four styles: meadow, reed, autumn and painterly

![A large forest, and mesh trees beside impostors from the front, from above and from below](docs/images/forest.jpg)

Forests where distant trees become two triangles each.

- Octahedral impostors baked from any tree model, relit by the current sun
- Parallax inside the crown, matching shadows and self-shading
- The demo draws 12,000 trees

**Demos:** `experiments/vegetation_grass/demo/`: `grass_demo.tscn` (`F1`–`F4` style, `G` quality, `X` blast, `V` whirlwind) and
`forest_impostor_demo.tscn` (`G` debug views, `T` moving sun, `P` atlas). Right mouse and `WASD` fly in both.

**Cost:** 1.6 to 3.7 ms of GPU time for the whole grass demo, 3.0 to 4.7 ms for the forest demo.

**Docs:** [grass](docs/vegetation_grass/overview.md) · [impostors](docs/vegetation_grass/octahedral_impostors.md)

## Weather effects

![A village in a thunderstorm, under snow, from above, and a dry shed while it rains outside](docs/images/weather_fx.jpg)

What weather does to a scene, on any mesh, without preparing it.

- Rain, puddles, ripples and wet surfaces; drops on the camera lens
- Snow that builds up, drifts, takes footprints and melts
- Hail, lightning, rainbows and synthesised sound
- Roofs and walls keep it out, so doorways and porches stay dry

**Demos:** `experiments/weather_fx/demo/weather_showcase.tscn`. Right mouse looks, `WASD` walks, `1`–`9` and `0`
weather, `N` time of day, `L` lightning, `B` roll a ball, `T` speed up the ground. `greybox.tscn` is a plain test yard.

**Cost:** 0.8 ms (Low) to 3.0 ms (Ultra) of frame time added to the village in a storm.

**Docs:** [overview](docs/weather_fx/overview.md)

## Wind and weather

![A windsock in fair weather and under a closed sky, the valley from above, and a barn that shelters from the wind](docs/images/weather.jpg)

One wind and one weather state that grass, trees, hair, water and clouds can all follow.

- Gusts, stronger and turned with altitude, plus local fans, blasts and whirlwinds
- Ten weather presets that blend into each other
- No module depends on it: anything that offers the same methods can take its place

**Demo:** `experiments/weather/demo/weather_demo.tscn`. `F1`–`F7`, `8`, `9`, `0` weather, `X` shockwave,
`V` whirlwind.

**Docs:** [overview](docs/weather/overview.md)

## Volumetric clouds

![Clouds from above, from the ground, at dusk, and thunderheads](docs/images/volumetric_clouds.jpg)

Ray-marched clouds on a curved planet that the camera can fly below, through and above.

- From flat stratus to towering thunderheads with anvils, plus altocumulus and cirrus layers
- Coverage and cloud type follow the weather, and clouds drift with the wind
- Lighting with multiple scattering, ground shadows and painterly, cel and outline styles

**Demo:** `experiments/volumetric_clouds/demo/volumetric_clouds_demo.tscn`. Right mouse and `WASD` fly, `1`–`6` views,
`F1`–`F7` weather, `Y` style, `G` quality.

**Cost:** 0.9 to 3.6 ms of GPU time added at High quality.

**Docs:** [overview](docs/volumetric_clouds/overview.md)

## Shader experiments

Smaller effects that are mostly one shader, collected in `experiments/shader_experiments/`.

### Retroreflection

![Signs lit by your own headlights, a rainbow on a sign, and another car's light from two places](docs/images/retroreflection.jpg)

Road signs, studs and safety clothing that light up only for whoever is near the lamp.

- Works with every spot, omni and directional light, separately per lamp
- Someone else's headlights leave a sign dark for you unless you stand beside them
- A rainbow at the rare steep angle where real sheeting shows one, computed from the optics
- Six grades, from sign sheeting to jacket tape and lane paint

**Demo:** `experiments/shader_experiments/retroreflection/demo/retroreflection_demo.tscn`. `1`–`6` views, `R` effect
on or off, `F` flashlight, `N` other car, `WASD` drive or walk.

**Cost:** too small to measure in the demo; 0.24 ms if sheeting fills a 2826 × 1587 frame.

**Docs:** [overview](docs/shader_experiments/retroreflection.md)

### Glass and rain

![Close to a wet window, a lit room from outside, every kind of glass, and the window from inside](docs/images/glass.jpg)

Window glass in any tint, and rain that behaves like water on it.

- Seven kinds, from clear to frosted, with tints matched to real glass where figures exist
- Rain, smoke and other windows stay visible behind clear glass
- Drops stick until they are too heavy, then run, merge, leave beads behind and stop again
- One simulation serves every window; wind slants the tracks or drives the drops upwards

**Demo:** `experiments/shader_experiments/glass/demo/glass_demo.tscn`. `1`–`6` views, `T` glass, `N` time of day,
`V` wind, `C` wipe dry, sliders for rain and tint.

**Cost:** 0.6 to 1.0 ms of frame time at 1080p for the windows and all the rain on them.

**Docs:** [overview](docs/shader_experiments/glass.md)

## Anime shader

![A bus stop at noon, golden hour, on a rainy evening and at night](docs/images/anime.jpg)

Cel shading for characters that stays clean under any number of lights.

- Two shadow steps, outlines that stay whole at hard edges, rim light, painted hair shine, gloss and matcaps
- Painted face shadows that follow the light around the head, with a tool that makes the map from a few drawings
- A drawn shadow of the fringe on the forehead, and eyes and brows that show through the hair
- Works with every sun, spot and omni light. Lamps add up without burning out
- Takes bounced and baked light from reflection probes, lightmaps, VoxelGI and SDFGI, with a ready-made quality switch
- One button in the editor puts it on a whole model. Characters can dissolve when the camera gets too close
- The demo is a small country bus stop that brings together the clouds, rain, wet glass, retroreflective sign, grass,
  trees and bottled liquid from the other experiments

**Demo:** `experiments/anime_shader/demo/anime_demo.tscn`. `1`–`7` views, `N` time of day, `C` ordinary material,
`T` eyes through hair, `V` send a car, right mouse and `WASD` `QE` move. `light_room.tscn` next to it switches between the kinds of bounced light.

**Cost:** 0.1 to 0.2 ms more than ordinary materials for two characters in a close-up. The whole demo takes 4.1 to 6.7 ms.

**Docs:** [overview](docs/anime_shader/overview.md)

## Active ragdoll

![A shove, stairs, a roof edge, a car, a crate and a shot in the leg](docs/images/active_ragdoll.jpg)

Characters that are simulated all the time and stay on their feet with their own muscles, on Jolt Physics.

- Torque-limited joints, balance by capture point, and catching steps in any direction
- They brace when falling, hold a wound, grab a railing and get up again
- No outside force while balancing or falling. Running and getting up use a capped helper force, shown on screen
- Reads any humanoid animation as the pose to aim for

**Demo:** `experiments/active_ragdoll/demo/street_reactions_demo.tscn`. `1`–`6` scenes, left click shoot, right click
shove, `E` drag, `F` crate, `Tab` take over a character, `T` slow motion, `R` reset.

**Cost:** about 0.1 ms of CPU time per character and physics tick. Needs 120 ticks per second.

**Docs:** [overview](docs/active_ragdoll/overview.md) ·
[research and architecture](docs/active_ragdoll/research_and_architecture.md)

---

## Performance

All costs above were measured on an RTX 5070 and Ryzen 5 9600X at 1920 × 1080. The scenes differ, so they cannot be
added together. [The documentation index](docs/README.md) has the full table, and each experiment's docs list the
conditions.

## Credits and licence

The code, documentation and original assets are released under the [MIT licence](LICENSE). Some demo assets come from
other people, including a head scan by Lee Perry-Smith under CC BY 3.0 that **requires credit** if you reuse it. See
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). The `system/` folders contain no third-party assets.

The techniques build on published work by many people, among them the authors of AMD TressFX, the Frostbite hair and
cloud talks, Andrew Schneider's cloud papers, Ryan Brucks' octahedral impostors, and the shallow-water and screen-space
fluid research cited in the docs. Several experiments were inspired by effects seen in commercial games; no code or
assets from any game are included.
