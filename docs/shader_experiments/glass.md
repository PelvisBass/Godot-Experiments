# Glass and rain

Flat window glass with any tint, and rain that lands on it, sticks, runs down and dries.

![Close to a wet window at dusk, a lit room from outside, every kind of glass, and the window from inside](../images/glass.jpg)

*Top: close to the glass at dusk; a lit room seen from the garden. Bottom: all kinds of glass with three strong tints;
the window from inside the room.*

## Use

Copy `experiments/shader_experiments/glass/system/` into a Godot 4.8 Forward+ project and let the editor scan it.

```gdscript
var glass := GlassMaterial.create(GlassMaterial.Kind.CLEAR, Vector2(0.95, 1.5)) # size in metres
glass.tint = Color(0.44, 0.65, 0.80) # optional: any colour
window.material_override = glass
window.sorting_offset = 20.0 # draw it after rain and smoke

var rain := GlassRain.get_or_create(get_tree())
rain.wet(glass)
rain.intensity = 0.4
```

In the inspector: put a `GlassMaterial` on a `QuadMesh`, add a `GlassRain` node and list the material in it.

- The front of the quad (+Z) is the rainy side. The mesh needs tangents, which `QuadMesh` has.
- For a closed mesh such as a thin slab, turn off `double_sided`, or the pane counts twice.
- Rain shows in the running game, not in the editor.
- For a window to reflect its room, put a `ReflectionProbe` in the room with a small `blend_distance`; the default of
  1 m fades it out just where the window is.

| Kind | Light through, rendered | Published, 6 mm glass |
| :--- | :---: | :---: |
| `CLEAR` | 89.1% | 88.9% |
| `GREY` | 43.9% | 44% |
| `BRONZE` | 52.9% | 53% |
| `GREEN` | 74.8% | 75% |
| `BLUE` | 56.6% | chosen by eye |
| `PRIVACY` | 18.2% | chosen by eye |
| `FROSTED` | 87.7% | chosen by eye |

`tint`, `tint_strength` and `frost` can be changed freely after picking a kind.

| `GlassRain` | |
| :--- | :--- |
| `intensity` | 0 dry, 0.3 steady rain, 1 a storm straight at the glass |
| `use_weather_provider` | Take it from the shared weather instead |
| `wind_along` | Air along the glass. Sideways wind slants the tracks; from about 15 m/s upwards drops climb |
| `seconds_to_dry`, `start_wet` | Drying time, and how wet the glass is at the start |
| `advancing_angle`, `receding_angle` | How water sits on the surface. Closer together: smaller drops run |
| `quality`, `tile_size` | Sharpness of the drops, and the size of the simulated square of glass |

## How it works

**Glass.** One pass. The reflection is that of a real pane with two surfaces, and the tint absorbs more at a slant. The
share of light that all three colours have in common goes through ordinary blending, and only the coloured remainder is
read from the screen texture. That keeps rain, smoke and other windows visible behind the glass.

**Drops.** `GlassRain` simulates one square of glass, 0.8 m wide, and every pane shows a different part of it. A pane
larger than that is patched together from randomly shifted parts, whose drops fade into each other along winding
borders. A drop rests until its
weight and the wind exceed what surface tension can hold (Furmidge's law with ElSherbini and Jacobi's factor of 24/π³).
For the default contact angles that happens at a radius of 2.46 mm. Then it runs as fast as friction in the thin rim of
water allows, swallows drops in its way, bends around places that hold water better, and leaves a film and small beads.
When it has lost enough it stops.

**Drawing them.** The GPU draws all drops into a map of slopes, adds the film, and builds mipmaps that also store how
much the slopes vary. The glass shader bends the view through the water with Snell's law, twice, and looks up where the
ray meets the scene. That is why a drop shows the street upside down. Drops too small to see blur the view instead.
Water also collects in an uneven bead on the lower frame. The bead is drawn, not simulated: it follows how hard it
rains, and stays away when wind drives the drops upwards.

## What is real and what is not

| Part | Status |
| :--- | :--- |
| Reflection and tint of the pane | Real, for flat glass |
| When a drop lets go, merging, amount of water in a merge | Simulated |
| Speed of running drops | Estimated from viscous friction, not compared with measurements |
| Bending of the view | Real angles, but only of what is already on screen |
| Water on the lower frame | Drawn, not simulated |
| Outline of drops, film thickness, size and spacing of beads, wandering | Chosen by eye |
| Shape of a drop | Simplified; it does not deform freely |
| Frosting | A blur, not scattering from a rough surface |

## Measured

Reflection of a clear pane against the exact result for two surfaces:

| Angle | 0° | 45° | 60° | 75° |
| :--- | :---: | :---: | :---: | :---: |
| Rendered | 7.9% | 9.7% | 16.4% | 39.6% |
| Exact | 7.9% | 9.8% | 16.5% | 39.9% |

Drops placed at 40 random spots: none of 2.0 mm let go, 13 of 2.4 mm, 39 of 2.8 mm and all of 3.2 mm. The spread is the
uneven surface. 3000 merging hits kept the amount of water exact to seven digits.

A 6.4 x 3.6 m sheet, only its water rendered, compared with itself shifted by the 0.8 m of the drop map: correlation
0.995 without patches, at most 0.004 with them, sideways, down and diagonally. The patches cost less than the noise
of the timing (0.03 ms).

RTX 5070, Ryzen 5 9600X, 1920 x 1080, December 2026, rain at 0.4 with about 13 000 drops:

| | Cost |
| :--- | :---: |
| Simulation, CPU | 0.2 to 0.5 ms (1.2 ms in a full storm) |
| Drop map, once for all panes, 2048 / 1024 | 0.41 / 0.13 ms |
| Glass with drops on screen, GPU, three views | 0.1 to 0.5 ms |
| Everything together, frame time | 0.6 to 1.0 ms |
| Texture memory, 2048 / 1024 | 91 / 23 MB |

Once the rain has stopped and the glass is dry, the simulation and the map cost nothing.

## Demo

`experiments/shader_experiments/glass/demo/glass_demo.tscn`. The falling rain and wet street come from
[weather effects](../weather_fx/overview.md); the module itself does not need them.

| Input | Action |
| :--- | :--- |
| `1` `2` `3` | By the window, close to the glass, from the garden |
| `4` `5` `6` | All kinds of glass, along the window, through two panes |
| `T`, tint slider | Kind of glass in the window, strength of the tint |
| Rain slider, `C` | How hard it rains, wipe dry |
| `V` | No wind, side wind, driving speed |
| `N` `G` `H` | Day, dusk, night; map size; hide panel |
| `WASD` `QE`, `Shift`, right mouse | Move, faster, look |

The street and the room are plain boxes with 20 procedural materials made in Material Maker: brick, dressed stone,
road, flagstones, lawn, bark, oak, parquet, rug, leather, books and more. They belong to the demo only.
`demo/textures/sources.json` lists the Material Maker file, preset and slider changes behind each one.
`glass_demo_surfaces.gd` builds boxes with UVs in metres, so a brick or a road lane has its real size. Outdoors the
weather effects make them wet, and puddles fill the joints first.

Open problems are in [TODO.md](../../experiments/shader_experiments/glass/TODO.md).

## References

- A. ElSherbini, A. Jacobi, *Retention forces and contact angles for critical liquid drops on non-horizontal surfaces*
  (J. Colloid Interface Sci., 2006). The factor was checked by integrating their contact angle profile.
- K.-C. Chen et al., [*A heuristic approach to the simulation of water drops and flows on glass panes*](https://ir.lib.nycu.edu.tw/bitstream/11536/23427/1/000329541800004.pdf) (2013), for drops as particles over a height map
- Visible transmittance: [LBNL](https://windows.lbl.gov/sites/default/files/2023-11/new_style_tables_and_graphsv95.pdf) (clear),
  [Vitro Solargray](https://www.vitroglazings.com/media/ku3ndivf/vitro-solargray-vitro-technical-pds.pdf),
  [Vitro Solarbronze](https://www.vitroglazings.com/media/er0mhmut/vitro-solarbronze-vitro-technical-pds.pdf),
  [Viridian](https://www.viridianglass.com/wp-content/uploads/2024/04/Viridian-Product-Card-Essential-VFloat™.pdf) (green)
