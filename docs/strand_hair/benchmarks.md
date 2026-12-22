# Strand hair: measurements

Measured in `strand_hair_demo.tscn` on 2026-12-21, and on 2026-12-22 for crowds, collisions and motion: Godot 4.8
Forward+, RTX 5070, Ryzen 5 9600X, 1920 x 1080, vsync off, TAA on, studio lighting, interface hidden unless noted.
GPU times cover the whole frame, not only hair.

## One head, default close-up

| Style | GPU frame | Drawing the hair (frame minus hidden hair) |
| :--- | :---: | :---: |
| hair hidden | 1.22 ms | - |
| Long wavy | 3.96 ms | 2.7 ms |
| Long straight | 4.11 ms | 2.9 ms |
| High ponytail | 3.48 ms | 2.3 ms |
| Curly | 3.89 ms | 2.7 ms |
| Afro | 3.92 ms | 2.7 ms |
| Crew cut (before the rewrite, see below) | 1.86 ms | 0.6 ms |
| Stylised spikes | 1.72 ms | 0.5 ms |

Hidden hair is still simulated, so the last column covers drawing and shadows but not the simulation.
This table was measured before collisions used the real skin. That costs 0.4-0.6 ms per head in close-up, see below.

## Crowds

| Heads | GPU frame | Video memory |
| :---: | :---: | :---: |
| 15 | 9.1 ms | 388 MB |
| 32 | 5.8 ms | 402 MB |
| 50 | 4.1 ms | 437 MB |

Measured on 2026-12-22 with the interface visible and the demo's own crowd camera, so do not compare them with the
one-head table above. For the same scene before and after the collision change, see the cost table below.

Larger tiers are cheaper because the camera stands further back and most heads fall into the far LOD tiers.
This does not say that 50 heads close to the camera would cost 4 ms.

Generating a long style takes 270-470 ms at full strand count and 55-60 ms with the crowd budget (96 guides,
8192 strands), on one thread. The demo generates crowds on worker threads and all 49 extra heads stand after about 4.5 s; the longest frame while 49 heads
appear is about 0.1 s, the same as in a run without a crowd. It was 6.3 s when done on the main thread.

Changing the style of one head, longest frame, at 3-6 ms per normal frame:

| Change | On the main thread | `generate_in_background` |
| :--- | :--- | :--- |
| Long silky straight | 347 ms | 13 ms |
| Layered pixie cut | 215 ms | 20 ms |
| Long wavy layered | 373 ms | 16 ms |
| Beard | - | 11 ms |

Below headwear the hair is still pressed down on the main thread: 61 ms for a new style, 70-213 ms for putting
something on.

## Wind on heads without a density grid

Only near heads, at most 8, have a grid that tells how much hair shields each point from the wind. The others use the
density of the hair at rest, counted once when the groom is generated (9 ms of 361 ms). Mean distance of the tips from
their rest position, head still, long wavy hair:

| Wind | With a grid | Without, before | Without, now |
| :--- | :--- | :--- | :--- |
| 2.4 m/s | 27 mm | 111 mm | 25 mm |
| 8 m/s | 79 mm | 274 mm | 78 mm |

Two other styles agree with their grid version to within 3 mm as well. In a head whip the difference stays: 111 mm with
a grid, 118 mm before, 126 mm now. The cost of 40 heads did not change (5.8 against 5.9 ms GPU).
Reproduce with `tools/run_motion_metrics.sh <label> 0 5 60 wind=8 nogrid=1`.

## Short hair and beards

2026-12-22, young man, whole frame. Long wavy hair in the same run: 3.86 ms.

| Style | GPU frame | Building |
| :--- | :---: | :---: |
| Layered pixie | 2.26 ms | 125 ms |
| Pompadour | 2.40 ms | 126 ms |
| Crew cut | 1.75 ms | 129 ms |
| Skin fade | 1.52 ms | 135 ms |
| Buzz cut | 1.47 ms | 136 ms |
| Crew cut and stubble | 1.94 ms | 129 + 185 ms |
| Crew cut and boxed beard | 2.31 ms | 129 + 198 ms |
| Crew cut and long beard | 4.45 ms | 139 + 196 ms |

During a head whip 0.17 % or less of the drawn strands of a crew cut, buzz cut or beard are inside the skin.

## Headwear

2026-12-22, young woman. "Putting on" includes building the demo's mesh; "hair only" is `refresh_headwear()`.

| Hair and headwear | GPU frame without | GPU frame with | Putting on | Hair only |
| :--- | :---: | :---: | :---: | :---: |
| Long wavy, beanie | 3.81 ms | 3.94 ms | 154 ms | 70 ms |
| Long wavy, wide-brim hat | 3.81 ms | 4.00 ms | 116 ms | 52 ms |
| Curly, steel helmet | 3.69 ms | 3.92 ms | 90 ms | 54 ms |
| Crew cut, baseball cap | 1.72 ms | 1.72 ms | 92 ms | 61 ms |

Crowds with every third head wearing something: 15 heads 8.3 ms, 32 heads 5.0 ms (interface visible).

## Collisions

From `tools/collision_metrics.gd`, 60 fps: share of points more than 1 mm inside the real skin, and the largest depth.
"Drawn" are the strands between the guides **without** the correction in the shader, so it shows what the solver leaves
to the shader. "Before" are the hand-placed spheres and capsules.

| Style, motion | Guides before | Guides now | Drawn before | Drawn now |
| :--- | :---: | :---: | :---: | :---: |
| Long wavy, still | 17.9 % | 0 % | 19.2 %, 38 mm | 1.2 %, 10 mm |
| Long wavy, head whip | 11.1 % | 0 % | 12.9 %, 53 mm | 1.1 %, 20 mm |
| Long straight, jog | 14.9 % | 0 % | 15.6 %, 47 mm | 0.7 %, 25 mm |
| Curly, head whip | 6.5 % | 0 % | 6.4 %, 39 mm | 0.1 %, 13 mm |
| Long wavy, idle, hand tucking hair | 17.1 % | 0 % | 18.9 %, 42 mm | 1.7 %, 14 mm |
| High ponytail, head whip | - | 0.3 %, 1 mm | - | 2.8 %, 14 mm |

Halfway between two control points the result is also 0 %, except for tied styles (ponytail 4.5 %, up to 12 mm). Of the
drawn strands 0.17 % (up to 14 mm) were inside the hand while it tucks hair or sweeps through, 0 % while it rakes. That
is more than the 0.02 % before, when the capsules were thicker than the hand and hair kept its distance from the fingers.

Cost, GPU frame of the whole scene with the interface visible, both versions measured on the same day:

| Scene | Before | Now |
| :--- | :---: | :---: |
| One head, long wavy | 3.96 ms | 4.51 ms |
| 15 heads | 7.64 ms | 9.15 ms |
| 32 heads | 4.83 ms | 5.87 ms |
| 50 heads | 3.78 ms | 3.9-4.2 ms |

With 15 heads the push-out in the vertex shader is about 0.8 ms of that and the guide parting 0.35 ms.
Baking a field takes 0.25-0.9 s. It is done once, in the editor.

## Motion

From `tools/run_motion_metrics.sh`: mean over 2.8 s, distance from the authored shape. "Longest segment" is the
largest single value.

| Style, motion | Rate | Crown | Tips | Longest segment |
| :--- | :---: | :---: | :---: | :---: |
| Long wavy, idle | 60 | 3.2 mm | 21 mm | 1.00 |
| Long wavy, head whip | 30 | 10.2 mm | 113 mm | 1.13 |
| Long wavy, head whip | 60 | 9.6 mm | 111 mm | 1.15 |
| Long wavy, head whip | 144 | 9.3 mm | 108 mm | 1.16 |
| Long wavy, jog | 60 | 17.4 mm | 134 mm | 1.01 |
| Long wavy, jog | 144 | 15.5 mm | 117 mm | 1.03 |
| High ponytail, jog | 60 | 0 mm | 188 mm | 1.01 |
| Curly, head whip | 60 | 6.9 mm | 136 mm | 1.00 |
| Afro, head whip | 60 | 4.7 mm | 62 mm | 1.03 |
| Bob, head whip | 60 | 5.9 mm | 89 mm | 1.05 |

Segments stretch for a moment where hair is whipped against the shoulder: staying outside the body has priority over
the exact length.
