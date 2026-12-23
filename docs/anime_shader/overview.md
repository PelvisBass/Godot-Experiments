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
| Ambient light | Added inside the same limit. A Godot shader cannot read it, so `AnimeAmbient` works it out from the environment |
| Face | `face_round` lights the face like a smooth ball. The nose and fringe throw no ragged shadows |
| Rim | A band of light on edges that a lamp hits from behind or the side. It respects shadows |
| Hair shine | A painted highlight that is lit like the hair and slides a little with the view |
| Outline | A second, slightly larger pass in the surface colour. Width in metres, with a limit in pixels for close-ups |

These are drawn effects, not a simulation of skin or hair.

## Using it

Copy `experiments/anime_shader/system/` anywhere into a project.

```gdscript
var skin := AnimeMaterial.new()
skin.set_shader_parameter(&"albedo_tex", preload("res://skin.png"))
skin.set_shader_parameter(&"rim_strength", 0.5)
skin.outline_width = 0.0015          # metres; 0 for no line
mesh.set_surface_override_material(0, skin)
```

- `AnimeMaterial.from_standard(material)` converts an ordinary material.
- `surface` picks opaque, cutout or blended. Blended surfaces get no outline.
- Call `refresh_outline()` after changing textures or light settings of a material that has an outline.
- For `face_round`, add an `AnimeFace` below the `Skeleton3D`, pick the head bone and list the face materials.
- `AnimeAmbient` appears by itself at the root of the running scene. After changing a sky, `refresh()` shows it at once.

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

### Your own character

Put a folder with `<name>.glb`, `textures/` and `setup.json` into `demo/assets/`, or into `demo/private/`, which git
ignores. The demo picks up the first two characters it finds; `B` switches between them. See
`demo/assets/shino/setup.json` for the format: materials, pose, springs and blinking.

## Limits

- Ambient light comes from the environment only. Reflection probes, lightmaps and real-time GI do not reach characters.
- A sky with several colours is reduced to one for above and one for below. In a two-colour test the result was within
  about 10 % of the engine's.
- `face_round` uses one head position per material. Two characters need their own copies of the face materials.
- Outlines need smooth normals. Hard edges tear them open.
- In the editor's viewport the ambient light is the engine's own and is not limited.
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
material to this one (with outlines) added 0.1 to 0.2 ms at 1080p and about 0.3 ms at 3360 × 1410. Reading the sky costs
0.2 to 1 ms of CPU time once per second.
