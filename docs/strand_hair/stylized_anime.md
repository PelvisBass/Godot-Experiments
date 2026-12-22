# Stylized & Anime Hair Extension (NPR / Cel / Angel Ring / Ink Outlines)

This document explains how the GPU strand-hair pipeline adapts seamlessly from photorealistic GTA VI–style hair to **bold, gravity-defying stylized / anime hair** (*Guilty Gear Strive*, *Genshin Impact*, *Dragon Ball FighterZ*, *Hatsune Miku*–style mega twin-tails, and helical twin drill curls) while reusing **100% of the existing Vulkan compute solver, hand-through-hair collisions, debug views, and 50-NPC crowd batching**.

---

## Why Naive Cel-Shading Fails on Realistic Hair — and How We Solved It

Simply quantizing lighting on 18,000 thin alpha-hashed ribbons produces noisy, grainy "cel-shaded spaghetti." Studio anime pipelines (Arc System Works GDC talks, HoYoverse *Genshin Impact* / *Honkai: Star Rail* breakdowns, Unity Toon Shader) rely on four pillars that we built directly into our GPU groom architecture:

| Pillar | Studio Reference | Our Implementation |
| :--- | :--- | :--- |
| **1. Sculpted 3D Blade Chunks** | *Guilty Gear* / *Genshin* solid tapered ribbon meshes | `StrandHairGroom._get_or_create_stylized_chunk_mesh()` builds a cached **6-sided almond/diamond wedge tube** (`UV = (cross_x, t)`, `UV2 = (cross_z, across_u)`) with verified Godot CW outward front-face winding, swelling cleanly off the scalp and tapering to a razor needle point (`pow(1 - t, 1.28)`). A chunk hairstyle needs far fewer triangles than strands (about 1.4 million for a long style). |
| **2. Spherical Custom Macro Normals + 3-Tone Hue-Shifted Cel Shading** | *Guilty Gear Xrd/Strive* custom vertex normal editing | `hair_strand.gdshader` blends chunk ridge normals with outward spherical scalp normals (`stylized_normal_blend = 0.62–0.78`) so cel shadows form broad, graphic 2D shapes. Shadows shift into artistic hue-tinted 1st and 2nd shade colors (`stylized_shadow_tint`, `stylized_deep_shadow_tint`) with energy-calibrated multi-light compression so HDR bloom never blows out cel bands. |
| **3. Dynamic *Genshin* / *UTS* "Angel Ring" Halo** | *Genshin Impact* / *Unity Toon Shader* view-dependent crown halo | Evaluates view-and-light-responsive crown elevation (`mix(N_cel.y, dot(N_cel, H), 0.32) + dot(T, V) * 0.07`) perturbed by dual-frequency azimuthal sawtooth waves (`sin(az * 13)` + `sin(az * 27)`), creating crisp jagged anime light-tooth peaks that glide naturally as the camera orbits or the head nods. |
| **4. Inverted-Hull 2D Ink Outlines** | *Guilty Gear* / classic manga contour pass | `hair_stylized_outline.gdshader` attaches automatically as `_material.next_pass` ONLY when `stylized_enabled && stylized_chunk_mode`. It evaluates the exact same GPU Catmull-Rom guide curve, flips face culling (`cull_front`), and extrudes outward along chunk normals with distance-clamped ink thickness tapering cleanly to zero at roots and razor tips. |

---

## Gravity-Defying Anime Physics (Zero Solver Hacks!)

Because `hair_simulate.glsl` already implements **Rotation-Invariant Bishop-Frame Quaternion LSC**, per-CV `pin_mask`, and configurable `gravity_scale`, stylized anime physics emerges naturally from profile + per-chunk parameter tuning:

- **Front Bangs**: Higher root-to-mid `pin_mask` (`0.78`, `0.38`) + `lstiff = 0.92` keeps brow-height bangs framing the eyes cleanly while still bouncing on jumps or brushing aside under the 3D hand.
- **Gravity-Defying Shonen Spikes**: Low `gravity_scale = 0.14`, strong `global_shape_stiffness = 0.48`, high `local_shape_stiffness = 0.78`, and moderate `velocity_damping = 0.14` let giant `24–34 cm` starburst spikes hold their dramatic upward silhouette while recoiling springily on head whips, fan blasts, and hand sweeps.
- **Springy Crown Ahoge**: Pinned only at `CV 0` (`pin = [1.0, 0.35, 0...]`) with `lstiff = 1.0`, making the question-mark cowlick antenna bob playfully on every breath and turn.
- **Conical Helical Drill Curls**: 12 bold double-helix spiraling ribbon blades per drill with `local_shape_stiffness = 0.76` hold their 3D corkscrew coils while bouncing vertically like metal springs!

---

## Included Stylized Anime Presets (5)

| Preset | Signature Silhouette | Default Palette |
| :--- | :--- | :--- |
| **`ANIME_SHONEN_SPIKES`** | Gravity-defying 3-tier starburst crest spikes + brow V-bangs + temple cheek-spikes | *Anime Gold* |
| **`ANIME_TWIN_TAILS`** | Crisp Hime brow bangs + cheek locks + bouncy Ahoge + twin `65 cm` wing-arched mega ribbon tails with crimson cuffs | *Anime Cyan* |
| **`ANIME_LONG_HIME`** | Feathered bangs + classic Hime cheek sidelocks + tall Ahoge + 3-tier sweeping back/side curtains + luminous Angel Ring | *Anime Pink* |
| **`ANIME_WILD_WOLF`** | Asymmetrical swept choppy bangs + tousled crown + outward-flaring jagged nape/collar spikes | *Anime Shonen Crimson* |
| **`ANIME_DRILL_TAILS`** | Regal brow bangs + cheek locks + Ahoge + twin double-helix conical corkscrew drill curls with gold cuffs | *Anime Royal Violet* |

---

## Using Stylized Mode in Your Own Project

### Option A — Use a Built-In Sculpted Anime Preset
```gdscript
var profile := StrandHairProfile.create_preset(StrandHairProfile.StylePreset.ANIME_SHONEN_SPIKES)
# Optional custom palette override:
profile.dye_color = Color(0.18, 0.65, 1.0)
profile.stylized_shadow_tint = Color(0.24, 0.32, 0.76)
profile.stylized_tip_color = Color(0.75, 0.96, 1.0)
profile.stylized_outline_color = Color(0.06, 0.08, 0.22)
$HeadBoneAttachment/StrandHairGroom.set_profile(profile)
```

### Option B — Hybrid Cel-Shaded Realistic Strands
You can set `profile.stylized_enabled = true` while leaving `profile.stylized_chunk_mode = false` on any of the 14 realistic presets (press **`T`** in the demo) to render dense strand hair with 3-tone cel shading, Angel Ring sheen, and its own pigment. Set `stylized_tip_color` and `stylized_tip_gradient` for coloured tips.

### Option C — Custom Artist-Sculpted Anime Guide Curves (Blender)
Pass Blender curves for each sculpted anime lock directly into `groom.rebuild_groom(curves)` with `profile.stylized_enabled = true` and `profile.stylized_chunk_mode = true` — every curve automatically becomes a 6-sided GPU-simulated anime blade with inverted-hull ink outlines and Angel Ring shading.

Sculpted chunks need far fewer triangles than strands, and one stylised head costs about 0.5 ms against 2.3 to 2.9 ms for
long strand hair ([benchmarks.md](benchmarks.md)).
