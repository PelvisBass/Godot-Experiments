# Anime shader

A cel shader for characters, in the spirit of the avatar shaders used in social VR (lilToon is the main reference; no
code was taken from it). It is a normal lit Godot material: every sun, spot and omni light works, with shadows.

![A bus stop at noon, golden hour, on a rainy evening and at night](../images/anime.jpg)

![The same moment with an ordinary material and with this one](../images/anime_compare.jpg)

*Left: Godot's ordinary material with the same textures. Right: this shader.*

## What it does

| Part | How |
| :--- | :--- |
| Shading | Two shadow steps with their own colour, border and softness, and a coloured band along the edge |
| Many lights | Lamps combine as `a + b - a*b`, so their order never matters and the sum stops at `light_limit` instead of burning out |
| Coloured light | Bright colours are dimmed as a whole, so their hue does not shift. `light_greyness` tames strong tints |
| Ambient light | Sky, reflection probes, lightmaps, VoxelGI and SDFGI, added inside the same limit. Light that comes from one side draws a cel shadow (`ambient_shade`) |
| Face | `face_round` lights the face like a smooth ball. The nose and fringe throw no ragged shadows |
| Rim | A band of light on edges that a lamp hits from behind or the side. It respects shadows |
| Hair shine | A painted highlight that is lit like the hair and slides a little with the view |
| Outline | A second, slightly larger pass in the surface colour. Width in metres, with a limit in pixels for close-ups |

These are drawn effects, not a simulation of skin or hair.

## Bounced and baked light

![Shino at the warm and the blue end of a room, lit by each of Godot's systems](../images/anime_light.jpg)

A Godot shader never sees its ambient light: the engine adds it after the shader has run. To keep ambient light plus
lamps under one limit, the shader has to know it. So `AnimeLightMeter` lets the engine measure it:

```text
before the transparent pass   compute: pick 5 x 4 pixels on each character
transparent pass              the meter's block is drawn there, lit by the engine like any surface
after it                      compute: read the block, repair the picture, store the light per character
next frame                    the character's materials read their row of that texture
```

- The block uses `shadow_to_opacity`, which makes the engine write `length(ambient * ALBEDO)` to the alpha channel. With
  `ALBEDO` on one colour channel that is an exact reading. The picture's colours are only multiplied by a known factor
  close to 1, which the compute step takes out again.
- Six directions give an ambient cube per character. One more pixel measures how much sun arrives above the head;
  `under_sun` dims the ambient light only as far as the sun really reaches the character.
- Because the engine does the lighting, every ambient source works without code of its own.
- A mesh that has a lightmap of its own (`GI_MODE_STATIC` and baked) uses that lightmap directly.

In a scene, set characters to `GI_MODE_DYNAMIC`. Static ones would be baked into the room. For lightmaps, let
`LightmapGI` generate light probes, or moving things stay dark. Both are true for any material.

## Using it

Copy `experiments/anime_shader/system/` anywhere into a project. Nothing has to be registered or set up.
Exported games work with Godot's default *Export all resources in the project*. With *Export selected scenes*, Godot leaves
out scripts that are only used by class name, so select every file of the folder as well.

### On a whole model, in the editor

1. Put the character or thing into a scene and add an `AnimeShading` node below it.
2. Press **Shade the model** in the inspector. Every ordinary material becomes an `AnimeMaterial` with the same colours,
   textures, normal maps and glow. Bones called "head" and materials with "face" in their name are set up for `face_round`.
3. Click a mesh, open one of its materials under *Surface Material Override* and change *Shader Parameters*. Hover over a
   name to read what it does. Save the scene.

To tune once and use everywhere: save a material you like as a file, put it into `look` and press **Give the look to every
material**. Colours, textures and `face_round` stay as they are. **Back to the ordinary materials** takes it all off again.

### On a whole model, from a script

```gdscript
var materials := AnimeMaterial.shade(model)              # new materials by name
materials["Hair"].set_shader_parameter(&"shine_strength", 0.6)
materials["Body"].copy_look(materials["Hair"])           # everything but colours and textures
```

### On one mesh

Make a new `AnimeMaterial` like any other material, or convert one with `AnimeMaterial.from_standard(material)`.

### What to change first

| To get | Change |
| :--- | :--- |
| Lighter or tinted shadows | `shade_color`, then `deep_color` for the inner one |
| More or less of the body in shadow | `shade_border`, `deep_border` |
| Painterly instead of hard edges | `shade_blur`, `deep_blur` |
| No warm band along the shadow | `edge_width` 0 |
| Brighter or darker overall | `light_limit` |
| Painted hues under coloured lamps | `light_greyness` towards 1 |
| Less light from the surroundings | `ambient_strength` |
| Light around the silhouette | `rim_strength`, `rim_width` |
| Glowing parts | `glow_color`, `glow_strength`, `glow_tex` |
| Thicker, thinner or no line | `outline_width` (metres), `outline_color`, `outline_mask` |
| See-through or cut-out parts | `surface`. Blended surfaces get no outline |

The outline follows changes by itself. After `set_shader_parameter()` in a running game that can take a moment;
`refresh_outline()` does it at once. `AnimeLightMeter` appears by itself at the root of the running scene and adds two
effects to the compositor of the camera or, if that has none, of the `WorldEnvironment`.

### Bounced light as a graphics setting

Add a `BounceLight` node to each level. The settings menu then needs one line, which also holds for levels loaded later:

```gdscript
BounceLight.choose(BounceLight.Quality.LIGHTMAP)   # OFF, PROBES, LIGHTMAP, VOXEL_GI, SDFGI
```

Build into the level what you want to offer: `ReflectionProbe`s, a baked `LightmapGI`, a baked `VoxelGI`. SDFGI needs only a
`WorldEnvironment`. If a level lacks what was chosen, it uses the next lower thing it has. `available()` lists what is
there, `active` says what is in use. It works for all materials, not just this one.

Cost in the light room, whole frame at 1920 × 1080, RTX 5070, medians of 300 frames, two rounds:

| Quality | GPU | Frame | Video memory |
| :--- | :---: | :---: | :---: |
| Off | 0.7 ms | 0.7 to 0.8 ms | |
| Reflection probes | 0.7 ms | 0.7 ms | |
| Lightmap | 0.5 ms | 0.9 to 1.0 ms | |
| VoxelGI | 1.2 ms | 1.8 ms | about 70 MB more |
| SDFGI | 1.3 ms | 1.3 to 1.4 ms | about 370 to 440 MB more |

The lightmap needs the least GPU time because its lamps are off. This is a small room; a large level will cost more,
above all with SDFGI. Measure your own before choosing defaults.

## The demo

`experiments/anime_shader/demo/anime_demo.tscn`. `1`–`7` views, `N` time of day, `C` ordinary material, `V` car,
`M` sound, `H` panel. Right mouse looks, `WASD` `QE` moves.

The bus stop borrows from the other experiments: clouds, wind, rain and puddles, wet glass, retroreflective sign, grass,
impostor trees and a bottle of soda on the bench. The sign flares up only for whoever sits in the car (view 5 at night).
The umbrella really keeps the rain off, because the rain is stopped by any mesh.

The character breathes, blinks and glances at the camera. Hair and skirt hang on Godot's `SpringBoneSimulator3D` and
follow the wind.

The models of the shelter, vending machine, car and so on are built by `demo/assets/bus_stop/source/make_props.py`
(Blender), the signs by `make_signs.py`. The surfaces were made in Material Maker.

`light_room.tscn` next to it is a small room for testing ambient light. `1`–`5` switch between no bounced light,
reflection probes, a baked lightmap, VoxelGI and SDFGI, `C` shows the ordinary material, `P` stops the character. The room
comes from `demo/assets/light_room/source/make_light_room.gd`.

### Your own character

Put a folder with `<name>.glb`, `textures/` and `setup.json` into `demo/assets/`, or into `demo/private/`, which git
ignores. The demo picks up the first two characters it finds; `B` switches between them. See
`demo/assets/shino/setup.json` for the format: materials, pose, springs and blinking.

## Limits

- Ambient light is measured at one point per character. Someone standing half in a doorway is lit evenly, not half dark.
- The measuring needs the Forward+ renderer. Up to 128 characters and things in the scene get a reading. The rest use the
  engine's ambient light directly, as do lightmapped meshes and the editor's viewport. It looks alike but has no limit.
- A character that the camera does not draw keeps its last reading until it is seen again.
- Characters right behind each other on screen take turns, so a dense crowd follows changes of light more slowly.
- With multisampling, a character whose middle has empty background right behind a gap may miss readings.
- Two lamps on opposite sides leave a bright stripe down a face with `face_round`, where both reach.
- Outlines need smooth normals. Hard edges tear them open.
- Volumetric clouds do not work with multisampling: it paints over them. The demo uses SMAA instead.
- Not there yet: painted face shadow maps, eyes and brows through the hair, matcaps, gloss, glitter, dissolve, fur.

## Measurements

RTX 5070, Ryzen 5 9600X, December 2026, medians of 150 frames, V-sync off. GPU time of the whole frame.

| Case, 1920 × 1080, one character | GPU |
| :--- | :---: |
| Noon, whole stop / portrait | 4.1 / 4.1 ms |
| Golden hour, whole stop | 5.8 ms |
| Rainy evening, through the glass | 6.6 ms |
| Rainy night, whole stop / portrait | 5.9 / 6.7 ms |

Most of that is scenery and weather. With two characters in the portrait view, switching both from the ordinary
material to this one (with outlines) added 0.1 to 0.2 ms at 1080p and about 0.3 ms at 3360 × 1410.

### Ambient light, compared with an ordinary white material

A white ball in the same spot, first with an ordinary material, then with this one. Linear colour, 1 is white.

| Source | Result |
| :--- | :--- |
| Ambient colour, plain background | equal to three decimals |
| Sky in one or two colours | within 0.005 |
| Reflection probe with a colour of its own | equal at the centre of the ball, from inside, outside and off centre |
| Reflection probe that shows a room | equal at the centre, 0.07 on average over the ball |
| Lightmap on the mesh itself | equal |
| Light probes of a baked lightmap | within 0.003 at the centre, up to 0.05 at the edge |
| VoxelGI | 0.03 brighter on average |
| SDFGI | the same average brightness in one view, about 15 % brighter in another |

The differences come from measuring at one point: the ordinary ball shows the coarse pattern of the GI across its surface.
Readings were the same with TAA, 4x MSAA, FSR 2 and a lower render scale, with and without glass in front. With
temporal anti-aliasing off, not one pixel of the picture differed with the meter on.

Cost of the meter at 1920 × 1080, bus stop portrait, switched on and off three times, medians of 250 frames: on the GPU
it disappears in the noise (6.2 to 6.6 ms with it, 6.3 to 6.7 ms without). The CPU time of a frame rose by about 0.4 ms,
from 8.0 to 8.4 ms.
In a test scene of 20,000 nodes the script part took 0.05 ms per frame with one character and 0.11 ms with 128. GPU time
rose from 0.11 to 0.12 ms.
