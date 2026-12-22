# Retroreflection

Road signs, studs, reflector posts, cones and safety clothing that send light back to the lamp it came from. You see
them light up when your eye is close to the lamp. If someone else's headlights are on a sign and you stand off to the
side, it stays dark for you. At a steep angle the sheeting splits light into a rainbow.

The idea comes from *Grand Theft Auto VI*. How that game does it has not been published; this is an independent
implementation built from the optics of real sheeting.

![Driving, the rainbow, another car's light seen from the side, and seen from beside that car](../images/retroreflection.jpg)

*Top: from the driver's seat; the rainbow at a steep angle. Bottom: another car lights the stop sign, seen from 18°
off its lamps and from right beside them.*

## Use

Copy `experiments/shader_experiments/retroreflection/system/` into a Godot 4.8 Forward+ project and let the editor
scan it. There is nothing to add to a scene and no per-frame script.

```gdscript
var sheeting := RetroreflectiveMaterial.create(RetroreflectiveMaterial.Grade.PRISMATIC_WIDE)
sheeting.set_shader_parameter(&"albedo_texture", sign_texture)
sheeting.set_shader_parameter(&"surface_size", Vector2(0.75, 0.75)) # metres covered by UV 0..1
sign_mesh.material_override = sheeting
```

Or create a `RetroreflectiveMaterial` in the inspector and pick a grade. Values changed after that are saved with it.
The mesh needs tangents. `retro_mask` limits the effect to part of a texture, such as the strips on a jacket.

To add the effect to a shader of your own, include `retroreflection.gdshaderinc` and call `retro_light()` from
`light()`; `retro_sheeting.gdshader` shows how.

**Lamps.** Put headlights where the headlights are and the flashlight a hand's width from the camera. Use
`spot_attenuation = 2` (inverse square). Low beams need a cut-off, or every sign burns out: the demo makes one as a
`light_projector` texture.

**Chase cameras.** A camera behind the car is far from the headlights, so in reality it would see little. Raise
`viewer_spread` while it is active (the demo uses 5).

**Exposure.** Real sheeting is hundreds of times brighter than white paint in the same light. `glare_limit`
compresses that and keeps the hue. Set it to suit your exposure; 0 is off.

**Dirt, frost and water.** `dirt`, `frost` and `wetness` go from 0 to 1 on any grade. Frost blots out patches, dirt dulls
the lower part most, and water puts out road paint and safety tape but hardly touches signs (`water_loss`).

| Grade | For |
| :--- | :--- |
| `PRISMATIC_LONG_RANGE` | Bright, narrow return |
| `PRISMATIC_WIDE` | Modern signs; wider beam |
| `GLASS_BEAD` | Older signs; dimmer, no rainbow |
| `FABRIC_TAPE` | Silver strips on clothing |
| `MOULDED_REFLECTOR` | Studs, posts, tail reflectors |
| `ROAD_PAINT` | Lane markings |

## How it works

Everything happens in `light()`, which Godot runs once per lamp and pixel. That is what makes it depend on the viewer:
each lamp's light goes back towards that lamp only, and shadows apply as usual.

**The return beam.** The back-vector microfacet model: a GGX lobe around the half vector between the light and the
mirrored view direction. The angles are fractions of a degree, so it is computed from the difference of the two
directions and not from a dot product, which would run out of precision. Strength is the coefficient of
retroreflection that sheeting is sold by, in cd/lx/m².

**Steep light.** The return falls linearly to zero at 65.5°. That line was fitted to a ray trace of a sheet of corner
cubes. Light that hits a facet too steeply also leaks out of the back, which depends on how the prisms are turned.

**The rainbow.** A corner cube returns light after three bounces, and then the colours cancel out. The ray trace showed
one other strong path: at 60 to 80° from the sign's normal, in line with a prism edge, light misses the third facet and
leaves after two. It comes back a few degrees from the lamp, with 0.45 to 0.65 µm spread over 3 to 5°. That path has a
closed form, so the shader solves it for the wavelength that reaches the eye and turns it into a colour. No gradient
texture is involved.

**Weather on the sheet.** The beam crosses a film of dirt twice, so it loses the square of what one crossing lets
through, while the daytime colour only fades towards `dirt_color`. Frost scatters light by far more than the width of the
beam, so frosted patches return nothing. Water matters where glass beads lie open to the air and no longer focus.

## What is real and what is not

| Part | Status |
| :--- | :--- |
| Dependence on lamp and eye | Real, per lamp |
| Beam strength and width, long-range grade | Fitted to published minimums |
| Position and order of rainbow colours | Computed from the refractive index of polycarbonate |
| Rainbow strength | 35% of a perfect sheet by default. Chosen by eye |
| Width across the rainbow streak | Chosen by eye; makes the spot easier to find than on a perfect sheet |
| Beam width of the other grades, and strength of all but `PRISMATIC_WIDE` | Plausible values, not measured |
| Dirt crossed twice, frost scattering the beam | The mechanism is real; thickness and patches are chosen by eye |
| `water_loss` of each grade | Plausible values, not measured |
| `viewer_spread`, `glare_limit`, `brightness` | Artistic controls |

## Measured

`demo/calibration_check.tscn` renders a panel at known angles, reads the pixels back and prints the result.
Published values are the minimums for white sheeting in US rail rule 49 CFR 224.

| Lamp to normal | Eye to lamp | Rendered | Published |
| :---: | :---: | :---: | :---: |
| 0° (published: −4°) | 0.2° | 594 | 600 |
| 0° (published: −4°) | 0.5° | 159 | 160 |
| 30° | 0.2° | 283 | 350 |
| 30° | 0.5° | 76 | 75 |
| 0° | 1.0° | 21 | |
| 0° | 3.0° | 0.35 | |

At 30° and 0.2° it is 19% too dim. For comparison, white paint on the same scale is 0.3.

Rainbow with the lamp at 70°, angles measured from the lamp towards the normal, sampled every degree:

| | Red | Green | Blue |
| :--- | :---: | :---: | :---: |
| Expected (0.65 / 0.55 / 0.45 µm) | 7.5° | 6.5° | 4.5° |
| Brightest in the render | 7° | 6° | 5° |

Share of the return left, averaged over a 1 m panel facing the lamp, 0.2° observation:

| Setting | 0.25 | 0.5 | 1.0 |
| :--- | :---: | :---: | :---: |
| `dirt` | 61% | 40% | 18% |
| `frost` | 89% | 52% | 0% |

The Mobile renderer, run on the same desktop card, gives the same beam within 0.2% and the same rainbow positions. No
phone or other mobile GPU has been tried.

`AreaLight3D` returns nothing: Godot 4.8 lights the panel with it but does not call a shader's own `light()` for area
lights. Use spot, omni or directional lights for lamps.

GPU cost, RTX 5070, December 2026. Sheeting filling the whole 2826 x 1587 frame, whole frame time:

| Lamps | Standard material | Glass bead | Prismatic |
| :---: | :---: | :---: | :---: |
| 1 | 0.77 ms | 0.84 ms | 1.01 ms |
| 8 | 1.03 ms | 1.21 ms | 1.71 ms |

In the demo's driver and rainbow views the whole frame takes 0.65 and 0.53 ms, and turning the effect off changes that
by less than 0.01 ms. With a sign close up, half dirt, frost and water together added nothing measurable (0.675 against
0.672 ms).

## Demo

`experiments/shader_experiments/retroreflection/demo/retroreflection_demo.tscn`

| Input | Action |
| :--- | :--- |
| `1` `2` `3` | Driver, chase camera, flashlight |
| `4` `5` | Another car's light from the side, and from beside its lamp |
| `6` | Rainbow. Step sideways and it moves across the sign |
| `WASD`, `Shift`, right mouse, `C` | Drive or walk, run, look, change view |
| `L` `B` `F` `N` | Headlights, high beam, flashlight, other car |
| `R` `M` `H` | Effect on or off, moonlight, hide panel |

The panel shows the two angles that matter for the sign you look at.

Open problems are in [TODO.md](../../experiments/shader_experiments/retroreflection/TODO.md).

## References

- J. Portsmouth, M. Raab, L. Belcour, F. Liu, [*The Minimal Retroreflective Microfacet Model*](https://arxiv.org/abs/2606.08739) (JCGT, 2026)
- [49 CFR 224, subpart B, table 1](https://www.law.cornell.edu/cfr/text/49/appendix-Table_1_to_subpart_B_of_part_224), minimum retroreflection
- Avery Dennison, [*Specifications*](https://reflectives.averydennison.com/en/home/learn/learn-sheeting/6-specifications.html), for the 580 cd/lx/m² of type XI sheeting
- C. Wyman, P.-P. Sloan, P. Shirley, *Simple Analytic Approximations to the CIE XYZ Color Matching Functions* (JCGT, 2013)
