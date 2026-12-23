# Bottle liquid

A glass bottle with liquid in it, ray traced in one draw call, with a sloshing surface that keeps its volume.
Drop it on any `Node3D` or `RigidBody3D`. Copy `experiments/bottle_liquid/system/` into a Godot 4.8 Forward+
project; there are no autoloads and no fixed paths.

Rebuilt in December 2026. The first version drew the liquid as an opaque inner mesh with an invented thickness,
so it floated away from the glass and never refracted.

## How it works

```text
BottleLiquidController (Node3D)
 ├─ simulation, fixed step     slosh mode, agitation, foam head, spin, ripples
 ├─ Hull          bottle_trace.gdshader    the glass hull; everything inside it is ray traced
 ├─ ShadowCaster  bottle_shadow.gdshader   dithered shadow, denser where there is liquid
 ├─ LightPool     bottle_light_pool.gdshader   coloured, focused light on the surfaces behind the bottle
 └─ Stopper       cork, crown cap or bar top (ordinary opaque mesh)
```

**Shape.** `BottleMeshGenerator` builds each bottle from an outer and an inner profile, and bakes both into one
small signed-distance texture over (radius, height). Because a bottle is a lathe shape, that 2D texture gives the
exact distance to glass and to cavity anywhere in 3D. Results are cached per shape.

**Light path.** For every pixel the shader follows the view ray: air, glass, liquid or gas, glass, air. It
refracts at each boundary (Snell, with total internal reflection) and absorbs along the real distance travelled
(Beer-Lambert). The magnified contents, dark edges, thick bright base and the colour getting deeper with
thickness all come from that and are not drawn on.

**Slosh.** The surface is a tilting plane driven as the first slosh mode of a round tank,
`ω² = g·k·tanh(k·h)` with `k = 1.841 / R`, so small bottles slosh faster than big ones and a nearly empty one
slower than a full one. Viscosity sets the damping. The plane height is then solved so the volume is right at any tilt.

**Foam and bubbles.** Foam is an opaque, lumpy layer on the surface that grows when shaken and drains. It is visible
from every side; from below it is lit through the foam. Near it a ray steps by its real distance to the lumps, and one
that still runs out of steps while skimming along it counts as a hit. The foam keeps its volume like the liquid does:
thickness settings mean a bottle standing upright, and on its side the same foam spreads into a thinner layer (14 mm of
beer foam becomes 3.6 mm). Bubbles are
rising spheres tested along the ray, with the bright ring that total reflection gives them.

**Light through the bottle.** A round bottle of liquid is a lens. For every surface point in a box around the
shadow, the shader refracts 28 parallel rays through a cylinder of the cavity's radius at that height, tints each by
the distance it travels in the liquid, and adds up the ones that land there. That gives the coloured pool with the
bright line down its middle, and it follows tilt, fill level and liquid. The shadow map still does the darkening. The
pool uses the scene's first shadow-casting `DirectionalLight3D`, or `light_source` if set; `ambient_ratio` tells it
how bright the shadow already is, and `light_pool_strength = 0` returns to the plain grey shadow.

## What is real and what is not

| Part | Status |
| :--- | :--- |
| Refraction, total reflection, absorption | Traced, one path per pixel. The weaker branch at each boundary only adds a blurred environment colour |
| Volume | Conserved at every angle; worst error measured 0.3% of the bottle. The foam's volume is conserved too, down to a 0.4 mm film |
| Slosh | First mode only: the surface tilts and ripples but never breaks, splashes or pours |
| Foam, bubbles | Procedural. No bubble is tracked |
| Light through the bottle onto the table | Refracted through a cylinder and tinted by the real path length. Base, shoulders and the surface do not focus; directional light only |

## Known limitations

- **Bottles do not see each other through liquid.** What is behind a bottle comes from the screen texture, which
  holds opaque objects only. Through thin or barely bending glass the framebuffer blends through, so other
  bottles stay visible there; through the liquid they vanish.
- Reflections inside the glass use what is on screen, blurred. Godot does not let a spatial shader read the sky.
- Light through the bottle also brightens surfaces that another object shades, and does not show up inside other
  bottles.
- The distance fields of the four shapes ship in `system/baked/`. After changing an outline, call
  `BottleMeshGenerator.save_baked_shapes()`; until then the changed shape is baked at first use (60 to 120 ms).
- Without foam, the surface seen from above has a slight grey haze: some rays run out of their 72 steps. 160 steps remove
  it but cost 0.4 to 0.6 ms with a whiskey or honey bottle filling the view at 1920x1080.
- Uniform scale only.

## Use

```gdscript
var bottle := BottleLiquidController.new()
bottle.bottle_shape = BottleMeshGenerator.BottleShape.BEER_BOTTLE
bottle.profile = BottleLiquidProfile.create_preset(BottleLiquidProfile.FluidPreset.CRAFT_BEER)
bottle.fill_ratio = 0.65
bottle.position.y = bottle.get_foot_offset()   # stands on y = 0
add_child(bottle)
bottle.trigger_shake_impulse(1.2)
```

Moving the node is enough to make it slosh. After editing a profile, call `apply_profile(profile)`. Liquid colour
is `transmission_color` at `transmission_depth` metres: "this colour after this much liquid".

Six liquids (beer, red wine, whiskey, lime soda, glowing elixir, honey) and four shapes (wine, beer, round flask,
decanter) are included.

## Demo

`experiments/bottle_liquid/demo/bottle_liquid_demo.tscn`

| Input | Action |
| :--- | :--- |
| Left drag / right drag / scroll | Grab and shake / orbit / zoom |
| `Q` `E`, `A` `D` | Tilt, spin |
| `Space`, `B`, `F` | Shake, rock by itself, drop a physics bottle |
| `1`–`6`, `V`, `R`, `H` | Liquid, line-up view, reset, hide panel |

## Measured

RTX 5070, Ryzen 5 9600X, Godot 4.8 stable, December 2026.

| What | Result |
| :--- | :--- |
| Six bottles, 1920x1080, line-up view (scene with minus without them) | 0.47 ms GPU |
| One bottle filling most of the frame, whole demo, 1600x900 | 2.2 ms GPU |
| Light through all six bottles, same view | 0.07 to 0.08 ms GPU |
| First bottle of a shape, baked file / no file | 1.9 to 2.8 ms / 58 to 118 ms CPU |
| Solving the liquid plane once | 0.09 to 0.11 ms CPU, only when the tilt changes |
| Solving the foam's thickness once | 0.11 to 0.13 ms CPU, only when the tilt or the foam changes |
| Same shake at 30, 60, 144 and 700 fps | Agitation 0.06 to 0.10, no foam difference |

## References

- J. C. Hart, *Sphere Tracing* (1996), for marching through distance fields.
- F. T. Dodge, *The New Dynamic Behavior of Liquids in Moving Containers* (SwRI, 2000), for the slosh modes.
- Matthew Wilde's bottle shader for *Half-Life: Alyx*, which started this experiment. It fakes the interior with
  parallax on the shell; this version traces it.
