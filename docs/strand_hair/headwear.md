# Headwear

`StrandHairHeadwear` is a `Node3D` with the meshes of a hat, helmet, headband or crown below it. The hair is laid out
again underneath, without hiding or shortening any of it.

```gdscript
var hat := StrandHairHeadwear.new()
hat.add_child(hat_mesh_instance)
head_bone_attachment.add_child(hat) # it has to move with the head, like the grooms
hair_groom.headwear = hat
beard_groom.headwear = hat
# hair_groom.headwear = null takes it off again; refresh_headwear() after changing its meshes
```

Meshes with and without thickness work.

## How it works

1. **Measure** (20-90 ms): rays from the middle of the head find the inner and outer distance of the headwear in 128 x 128
   directions. The engine's ray test misses triangles of about a millimetre, so the meshes are enlarged for this.
2. **Press** (about 10 ms): each guide is followed from its root. Where it would leave through the headwear it is turned
   along the head, down and to the side where the style has its tips, and keeps its length, so long hair comes out below. Guides lie at different
   heights in the gap. `droop` sets how much the hair hangs once it is out.
3. **Hold**: control points where the headwear is closer to the skin than `holding_gap` are pinned. Hair below a wide
   brim or in a loose place stays free. Raise it for helmets, whose padding fills the gap.
4. **Draw**: the shader keeps the strands between the guides below the inner side. Hair that swings into the material
   from below goes back below it.
   Next to the edge the limit rises gradually, because a tight band also pinches the hair beside it.

## What is simulated and what is not

- Hair that comes out below the rim is simulated as always: it swings, collides and reacts to wind.
- Hair that is held does not move relative to the head. The headwear is not a collider in the solver. Free hair that swings
  into it is corrected when drawn, not when simulated.
- The headwear is rigid. It can be put on and taken off, but not pulled off while the hair reacts.
- It is seen from the middle of the head, so folds behind folds count as one thick layer.

## Measurements

2026-12-22, head whip, `tools/collision_metrics.gd <style> 2 headwear=<kind>`. "In the material" are simulated points
that swing into the headwear; "in the skin" are drawn strands more than 1 mm deep. The shader corrects both, so this
shows how much is left to it.

| Hair and headwear | In the material | In the skin | In the skin, bare head |
| :--- | :---: | :---: | :---: |
| Curly, steel helmet | 1.1 %, 3 mm | 0.1 % | 0.1 % |
| Long straight, headband | 3.5 %, 2 mm | 1.1 % | 1.1 % |
| Long wavy, wide-brim hat | 15.2 %, 13 mm | 1.2 % | 1.2 % |
| Long wavy, beanie | 0.1 %, 1 mm | 2.0 % | 1.2 % |
| Long wavy, full-face helmet | 0.6 %, 3 mm | 3.9 % | 1.2 % |
| Long beard, full-face helmet | 7.3 %, 3 mm | 6.3 % | 0.1 % |

Long hair swings against the wide brim, which the solver does not know. Points that are held are at rest by definition
and say nothing, so they are left out. Close-up captures during whips and spins (beanie, steel helmet, wide-brim hat; near
and at the third distance level) showed no hair through the headwear.

Frame time and the time to put it on are in [benchmarks.md](benchmarks.md#headwear).

## Demo

`E` or the Headwear list: beanie, baseball cap, wide-brim hat, steel helmet, nasal helm, full-face helmet, headband and
crown. They are built in code around the measured head (`demo/hair_demo_headwear.gd`), so they fit all five heads. Every
third head of a crowd wears one.
