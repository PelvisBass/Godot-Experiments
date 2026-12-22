# Vegetation: grass and forests

Grass made of real blades, and forests that turn into two-triangle impostors with distance. Both bend in the same
wind and are lit by the same function. Copy `experiments/vegetation_grass/system/` into a Godot 4.8 Forward+ project;
no autoloads, no fixed paths. Trees have their own page: [octahedral_impostors.md](octahedral_impostors.md).

## Parts

| Node or file | What it does |
| :--- | :--- |
| `GrassField` | Grass around the camera in four rings of tiles |
| `GrassStyleProfile` | Shape, colours and wind response. Four presets: meadow, reed, autumn, painterly |
| `VegetationTerrainMap` | Reads height, normal and vertex-colour masks from terrain meshes |
| `VegetationInteractionField`, `VegetationInteractor` | Grass that is pushed aside and trampled by moving things and shockwaves |
| `TreeForestField`, `OctahedralImpostorBaker` | Forests, see the other page |
| `shaders/meadow_terrain.gdshader` | Ground that matches the grass: soil, paths, rock on slopes |
| `shaders/foliage_light.gdshaderinc` | Light on and through thin leaves |

## How the grass works

**Blades.** Each is an opaque strip of 3 to 11 vertices on a Bezier curve. No alpha test, so shadows, SSAO and depth
rejection work as for any mesh. A blade finds its position, height and direction from its number in the tile and the
tile's position. 64 blades share one instance, since GPUs are slow at instances of a few vertices. Nothing is uploaded per frame. The approach follows "Procedural Grass in Ghost of Tsushima"
(Wohllaib, GDC 2021).

**Rings.** Near the camera there are 196 blades per square metre, 2 cm wide; the next rings have 49, 13 and 4. A ring
thins out to the next one's density before it ends, and its blades widen by the square root of what was lost. All of
that follows from one short table in `_get_tier_configs()`.

**Shadows.** The two nearest rings cast shadows through separate shadow-only tiles. Those hold the same blades with 5
and 3 vertices, where the visible ones have 11 and 7.

**Tufts.** Blades belong to Voronoi cells that share height, tint and direction and pull inwards. Blades on a cell's
border stay put, otherwise bare lines open between tufts.

**Light.** Front light with a soft edge, plus light through the leaf that is strongest when looking at the sun. Lower
parts of a blade are shaded by their neighbours.

> **Two Godot details that made the first version dark.** `DIFFUSE_LIGHT` is multiplied by `ALBEDO` after `light()`,
> so multiplying it there squares the colour. And with `cull_disabled` the engine flips `NORMAL` on back faces, which
> undoes a normal that the vertex stage already oriented.

## Use

```gdscript
var ground := VegetationTerrainMap.new()
ground.bake_from_meshes([terrain_mesh], Vector2(-70, -70), Vector2(140, 140), 512)

var grass := GrassField.new()
grass.style_profile = GrassStyleProfile.create_lush_meadow()
add_child(grass)
grass.set_terrain_map(ground)

var trampling := VegetationInteractionField.get_or_create(get_tree())
trampling.terrain_map = ground          # lets jumping characters clear the grass
grass.set_interaction_field(trampling)
player.add_child(VegetationInteractor.new())
```

Terrain vertex colours are optional: R density, G height, B dryness, A path.
`style_profile.apply_to_ground(material)` gives the ground shader matching colours; without it single blades stand out.
Wind comes from the first node in the `wind_provider` group, see [weather](../weather/overview.md).

## Known limitations

- The terrain map is one fixed square, read once on the CPU.
- Distant rings cast no shadows; the shading inside a blade stands in for them.
- Blades do not collide with each other or with objects. They follow the interaction field, a height-less 64 m square.
- Motion vectors of the blades do not include wind, so temporal anti-aliasing softens fast sway slightly.

## Demo

`demo/grass_demo.tscn`: right mouse and WASD fly, `1`–`6` views, `F1`–`F4` styles, `G` next quality tier, left click or
`X` shockwave, `V` whirlwind, `C` contact shadows, `B` shadow view.

## Measured

RTX 5070, Ryzen 5 9600X, Godot 4.8 stable, 1920x1080, uncapped, December 2026. Whole scene, first view;
without grass it is 1.01 ms. *Before* is one instance per blade, with full blades in the shadow map.

| Quality | GPU | Before |
| :--- | ---: | ---: |
| Low | 1.41 ms | 1.45 ms |
| Medium | 1.81 ms | 1.98 ms |
| High (default) | 2.39 ms | 2.93 ms |
| Ultra | 2.93 ms | 3.66 ms |

Down in the grass, casting shadows costs 0.64 ms at Ultra and 0.45 ms at High; before, 1.57 and 1.05 ms.
