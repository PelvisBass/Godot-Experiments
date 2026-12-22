# Real-Time GPU Strand Hair System (Godot 4.8)

A self-contained, game-ready **strand-based hair simulation and physically based rendering system** inspired by GTA VI's scalable every-NPC strand hair, built from industry GDC/SIGGRAPH architectures:

- **AMD TressFX 4/5**: Global Shape Constraints (GSC), Quaternion Parallel-Transport Bishop-Frame Local Shape Constraints (LSC), Velocity Shock Propagation (VSP), Dynamic Follow-The-Leader (DFTL), and Screen-Space Minimum Pixel Width Coverage Anti-Aliasing.
- **EA Frostbite (Tafuri, SIGGRAPH 2019; Valdés & Taillandier, Frostbite blog)**: Hybrid Eulerian-Lagrangian 3D Density & Velocity Grid (`16x16x16` per nearby actor) for volume preservation, cohesive inter-strand friction, and dynamic density ambient occlusion.
- **Unreal Engine Groom & PBR Hair (Marschner 2003, Chiang 2016, Brian Karis SIGGRAPH 2016, Zinke Dual Scattering)**: Physically based R + TT + TRT single-fiber lobes, melanin-to-absorption pigment mapping, backlit forward transmission halo, and dual-scattering multiple-scattering fill.
- **Zero-CPU-Readback Batched Multi-Actor GPU Pipeline**: All active NPCs simulate in **one Vulkan compute submission** per frame, exporting Actor-Local guide CVs straight into shared `Texture2DRD` atlases sampled by Catmull-Rom cubic interpolation in `hair_strand.gdshader`.
- **Full-Scalp Uniform Follicle Coverage, 19 Scalp + 8 Facial Hair Styles**: 14 realistic scalp styles (Long Wavy Layered, Long Silky Straight, High Ponytail, Half-Up Half-Down, Curly Volume, Natural Afro, Dreadlocks / Locs, Twin Pigtails, Chin-Length Bob, Layered Pixie Cut, Swept Pompadour Fade, Classic Crew Cut, High & Tight Skin Fade, and Buzz Cut), 5 stylized anime styles (3D sculpted blade chunks, cel shading, Angel Ring halo, inverted-hull ink outlines), plus 8 simultaneous facial hair styles (heavy stubble, mustaches, goatee, boxed beard, mutton chops, lumberjack & Viking beards). See [`docs/strand_hair/`](../../docs/strand_hair/overview.md) for full documentation and benchmarks.
- **Headwear**: hats, helmets, bands and crowns press the hair down; it keeps its length and comes out below the rim. See [`headwear.md`](../../docs/strand_hair/headwear.md).

## Dropping into a Fresh Godot 4.8 Project

The `system/` folder has **zero external dependencies** and requires **no autoloads** or hardcoded paths:

1. Copy `experiments/strand_hair/system/` anywhere into your fresh Godot 4.8 Forward+ project (e.g., `res://addons/strand_hair/` or `res://strand_hair/`).
2. Attach a `StrandHairGroom` node to your character's head (or a `BoneAttachment3D` targeting the head bone).
3. Assign a `StrandHairProfile` resource (or call `StrandHairProfile.create_preset(...)` in code). For exact collisions, bake a `StrandHairBodyField` from the character's mesh (see the integration guide); without one, a rough head shape is created automatically.
4. *(Optional)* Add a `StrandHairManager` node to customize global wind speed/turbulence/gusts, and drop `StrandHairWindZone` nodes for fans, explosions, or rotor wash. If you don't add a manager, `StrandHairGroom` spawns a shared one automatically.
5. *(Recommended for crisp thin-strand AA)* Enable TAA (`rendering/anti_aliasing/quality/use_taa = true`) in Project Settings.

### Using Custom Artist-Authored Guide Curves (Blender / Alembic)
Pass an array of `PackedVector3Array` guide curves (in head-local space) directly into:
```gdscript
hair_groom.rebuild_groom(custom_guide_curves, custom_part_ids)
```
The system automatically resamples to 16 CVs, precomputes Bishop local frames for Local Shape Constraints, and builds progressively ordered render-strand interpolation tables for continuous LOD.
