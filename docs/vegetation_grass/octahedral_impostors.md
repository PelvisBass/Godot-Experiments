# Trees and octahedral impostors

Near trees are meshes. Between 28 and 40 m they dissolve into impostors: one quad each that shows the tree from the
nearest of 144 baked directions, with the current sun. After Ryan Brucks' octahedral impostors.

## Baking

`OctahedralImpostorBaker.load_or_bake()` renders a tree scene from 12 x 12 directions, from straight above to 10
degrees below the horizon, at 192 x 192 pixels. A compute pass (`impostor_finish.glsl`) then fills the empty space
around each view with the nearest tree colours, so mipmaps never mix in the background, and adds ambient occlusion.

The result is one `.res` file per tree (12 to 15 MB for the demo trees) that loads in exported games. Ship it: baking
takes 432 rendered frames per tree and needs Forward+.

## Drawing

- The three nearest views are blended; beyond 185 m only the nearest is used. Each is moved by its baked depth, which
  gives parallax inside the crown.
- `LIGHT_VERTEX` is set to the baked surface point. The quad is flat, but shadows fall on it as on the real tree, and
  without a depth write hidden trees are still rejected early.
- Shadows are cast by a second, shadow-only quad that faces the sun and writes the baked depth. The shadow starts at
  the foot of the trunk. Directional lights only.
- Beyond the shadow map the crown shades itself: two steps through the baked depth towards the sun.
- Mesh and impostor use the same normals, the same light function and complementary dither patterns, so the change is
  hard to see even when standing still.

| Shader | Use |
| :--- | :--- |
| `octahedral_impostor.gdshaderinc` | The impostor itself |
| `octahedral_impostor_forest.gdshader` | For many trees, no depth write |
| `octahedral_impostor.gdshader` | For a single tree seen up close, writes depth |
| `octahedral_impostor_shadow.gdshader` | The shadow quad |
| `hero_tree_wind.gdshader` | The mesh |

## Use

```gdscript
var pine: PackedScene = load("res://trees/pine.glb")
var baked: OctahedralImpostorData = await OctahedralImpostorBaker.load_or_bake(self, pine, "pine", "res://trees/baked")
var forest := TreeForestField.new()
add_child(forest)
forest.add_species_forest("Pine", pine, baked, transforms)
```

The tree scene must hold one mesh. Materials with transparency, or named leaf, twig, needle or foliage, count as
leaves.

## Known limitations

- Closer than about 15 m an impostor looks smeared: a view has only 192 pixels for the whole tree.
- Wind shifts the baked picture; branches do not move on their own.
- Below 10 degrees under the horizon the lowest view is used.
- Trees are fixed once added; there is no streaming.

## Demo

`demo/forest_impostor_demo.tscn`: 12 000 trees of two species, with mesh and impostor side by side in the clearing.
Right mouse and WASD fly, `1`–`6` views, `F1`–`F7` or `G` debug views, `R` orbit, `T` moving sun, `P` atlas panel.

## Measured

Same machine as in the [overview](overview.md), 1920x1080, uncapped, including grass at medium quality:

| View | GPU | 
| :--- | ---: |
| Clearing | 4.66 ms |
| Valley panorama | 4.56 ms |
| From high above | 2.99 ms |

Video memory 411 MB for the whole scene.
