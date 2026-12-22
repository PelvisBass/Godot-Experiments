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

**Foam and bubbles.** Foam is an opaque layer on the surface that grows when shaken and drains. Bubbles are
rising spheres tested along the ray, with the bright ring that total reflection gives them.

## What is real and what is not

| Part | Status |
| :--- | :--- |
| Refraction, total reflection, absorption | Traced, one path per pixel. The weaker branch at each boundary only adds a blurred environment colour |
| Volume | Conserved at every angle; worst error measured 0.7% of the bottle |
| Slosh | First mode only: the surface tilts and ripples but never breaks, splashes or pours |
| Foam, bubbles | Procedural. No bubble is tracked |
| Light through the bottle onto the table | Dithered shadow only, no caustics |

## Known limitations

- **Bottles do not see each other through liquid.** What is behind a bottle comes from the screen texture, which
  holds opaque objects only. Through thin or barely bending glass the framebuffer blends through, so other
  bottles stay visible there; through the liquid they vanish.
- Reflections inside the glass use what is on screen, blurred. Godot does not let a spatial shader read the sky.
- The first bottle of each shape takes 60 to 120 ms to bake. Create one during loading.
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
| `Space`, `B`, `F` | Shake, auto-rock, drop a physics bottle |
| `1`–`6`, `V`, `R`, `H` | Liquid, line-up view, reset, hide panel |

## Measured

RTX 5070, Ryzen 5 9600X, Godot 4.8 stable, December 2026.

| What | Result |
| :--- | :--- |
| Six bottles, 1920x1080, line-up view (scene with minus without them) | 0.47 ms GPU |
| One bottle filling most of the frame, whole demo, 1600x900 | 2.2 ms GPU |
| Solving the liquid plane once | 0.06 to 0.07 ms CPU, only when the tilt changes |
| Same shake at 30, 60, 144 and 700 fps | Agitation 0.06 to 0.10, no foam difference |

## References

- J. C. Hart, *Sphere Tracing* (1996), for marching through distance fields.
- F. T. Dodge, *The New Dynamic Behavior of Liquids in Moving Containers* (SwRI, 2000), for the slosh modes.
- Matthew Wilde's bottle shader for *Half-Life: Alyx*, which started this experiment. It fakes the interior with
  parallax on the shell; this version traces it.
