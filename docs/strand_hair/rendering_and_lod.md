# Hair rendering, Continuous LOD & Debug Views

## 1. Zero-Readback GPU Hair Rendering (`hair_strand.gdshader`)

Each `StrandHairGroom` renders **one `MultiMeshInstance3D`** using a cached static unit ribbon template mesh (`UV.y = t ∈ [0..1]`, `UV.x = side ∈ {-1, +1}`). Every render strand (`INSTANCE_ID`) fetches its static binding metadata from four `RGBAF` lookup textures generated once at groom build time:

- `strand_guides_tex`: `(g0, g1, g2, clump_weight_or_flyaway)` — 3 nearest guide indices found via a `12×12` spherical spatial hash on the scalp, plus signed clumping weight (negative flags sunlit flyaway strands).
- `strand_weights_tex`: `(w0, w1, length_scale, random_seed)` — barycentric weights (`w2 = 1 - w0 - w1`), per-strand length jitter, and coherent phase seed.
- `strand_root_tex`: `(root_offset.xyz, width_scale)` — exact offset from the interpolated guide root to this strand's follicle on the real 3D head surface.
- `strand_normal_tex`: `(macro_normal.xyz, melanin_jitter)` — outward scalp normal for soft volumetric ambient shading and per-strand pigment variation.

Short cuts and beards add `strand_tuft_tex` (lean of each strand), see [short_hair.md](short_hair.md).

### Vertex Stage Highlights
1. **3-Guide Catmull-Rom Cubic Interpolation**: Samples `guide_pos_tex` from the 256-wide packed atlas (`ivec2((guide_idx & 15) * 16 + cv, guide_idx >> 4)`) and evaluates analytical Catmull-Rom position + first-derivative tangent, producing silky smooth curves even from 16 simulated CVs.
2. **Delayed Progressive Clumping (`clump_start_t`)**: Keeps `clump_w = 0` near the scalp (`t < clump_start_t`) so follicles stay 100% dense and gap-free across the crown and hairline, then progressively gathers into sculpted locks toward mid-lengths and tips.
3. **Hair-Tie Pinch (`tie_pinch_t`)**: For ponytails and pigtails, applies a Gaussian pinch envelope `exp(-((t - tie_pinch_t) / 0.095)²)` that pulls all strands smoothly through the elastic band without crossing or exploding.
4. **Coherent Macro-Lock Ringlets & Flyaways**: Blends per-strand phase with primary guide lock phase (`fract(g0 * 0.6180339)`) so curly locks spiral together as cohesive ringlets, with gentle tip calming (`tip_calm`). A guide has 16 points and can carry about 4 turns; finer coils are added here, and the tangent includes their slope so that the highlight follows the curl.
5. **Body contact**: strands between the guides are pushed out of the skin, and follow only their own guide where neighbouring guides part. Both are approximations for drawing only; from the third distance level on, the simple skull guard replaces the push-out, see [physics_and_collisions.md](physics_and_collisions.md#strands-between-the-guides).
6. **Camera-Facing Ribbon Expansion + Min-Pixel-Width Coverage AA**: Expands ribbons in view space (supporting both perspective cameras and orthographic directional shadow maps!) and enforces a minimum screen-space width (`min_pixel_width`):
   $$w_{\text{render}} = \max(w_{\text{phys}},\; 0.5 \cdot w_{\text{min\_px}} \cdot \text{pixel\_world})$$
   Sub-pixel fibers widen to avoid aliasing shimmer while attenuating stochastic `ALPHA` (`ALPHA_HASH_SCALE`) analytically via `pow(w_phys / w_render, 0.62)`. Combined with Godot 4.8 **TAA** and `depth_prepass_alpha`, this produces clean, sorting-free transparency with full shadow casting and receiving.

---

## 2. Physically Based Hair Shading (Marschner, Karis, dual scattering)

Inside `light()`, `hair_strand.gdshader` follows **Marschner (2003)** in the real-time form of **Karis (2016)**:

- **Absorption**: transmitted light has crossed many fibres, so `TT` and `TRT` are tinted by powers of the head's colour (after Karis 2016). A single-fibre absorption coefficient left them almost white, and backlit brown hair turned blond.
- **Highlight breakup**: the cuticle tilt varies per strand; with one value the highlight is a smooth sheet.
- **Cuticle Scale Tilt Shifts**: Models tilted keratin cuticle scales ($\alpha \approx 2.8^\circ$) so primary and secondary highlights separate cleanly along the strand (`alpha_r = -2α`, `alpha_tt = +α`, `alpha_trt = +4α`).
- **Four Scattering Lobes**:
  1. **`R` (Primary Reflection)**: Crisp neutral/white specular band shifted toward the root, modulated by dielectric Schlick Fresnel (`IOR = 1.55`).
  2. **`TT` (Primary Transmission)**: Vibrant backlit golden halo peaking when light is behind the hair (`cos_phi → -1`), using Karis's azimuthal fit `exp(-3.65 * cos_phi - 3.98)`.
  3. **`TRT` (Secondary Internal Reflection)**: Deeply saturated, colored secondary sheen shifted toward the tips after traversing the fiber cortex twice.
  4. **Dual Scattering Multi-Bounce Fill**: Combines cylindrical diffuse (`cos_theta_l`) with macro scalp normal shading (`N_macro`) and translucent backlit shadow bleed (`shadow_trans`), preventing dense hair from turning muddy or flat in self-shadow.

> **Godot 4 `light()` Pitfall Avoided**: In Godot 4 spatial shaders, `DIFFUSE_LIGHT` is automatically multiplied by `ALBEDO` *after* `light()` returns. Because our `R`, `TT`, `TRT`, and Dual Scattering lobes already compute physically calibrated absorption colors, `hair_strand.gdshader` accumulates the complete direct BCSDF into `SPECULAR_LIGHT` so Godot does not double-multiply melanin absorption, while `ALBEDO` remains accurate for sky/IBL ambient illumination!

---

> **Normals**: the ribbon normal is built to face the camera, and Godot reverses `NORMAL` on back faces when culling is off. `fragment()` undoes that; otherwise ambient light comes from the wrong side and the cel rim covers the whole head.

## 3. Continuous Distance LOD (Every-NPC Scaling)

`StrandHairGroom.update_lod_state()` scales both rendering and physics seamlessly with camera distance without ever reallocating GPU buffers:

| Tier | Default Distance | Visible Strands | Width Compensation | Ribbon Segments | Physics substeps at 60 fps | Update Cadence | Eulerian Grid |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **LOD 0 (Hero)** | `0 – 3.2 m` | `100%` | `1.00×` | `24` | `3` | Every frame (`1`) | Enabled (closest 8) |
| **LOD 1 (Mid)** | `3.2 – 7.5 m` | `52%` (lerped) | `1.38×` (lerped) | `12` | `2` | Every frame (`1`) | Enabled (closest 8) |
| **LOD 2 (Far)** | `7.5 – 15.0 m` | `24%` (lerped) | `2.05×` (lerped) | `6` | `1` | Every 2nd frame (`2`) | Off |
| **LOD 3 (Crowd)** | `> 15.0 m` | `10%` (lerped) | `3.10×` (lerped) | `4` | `1` | Every 4th frame (`4`) | Off |

Because `StrandHairGenerator` shuffles render-strand indices in **stratified progressive order** across the scalp, reducing `MultiMesh.visible_instance_count` drops strands uniformly across the entire head (never leaving patchy sides!), while widening `width_lod_scale` preserves full visual silhouette volume. On staggered skip frames, `hair_simulate.glsl` still applies rigid head-transform delta so distant NPC hair never detaches while walking.

---

Segment counts are the profile default. Curly uses 40 / 20 / 10 / 5 and afro 36 / 18 / 8 / 4, because each coil turn needs several segments.

## 4. Diagnostic Views & 3D Overlays

### 7 Shader Debug Modes (`debug_shader_mode` / Hotkey `O`)
| ID | Name | What It Visualizes |
| :---: | :--- | :--- |
| `0` | **Physically Based Hair** | `R`, `TT` and `TRT` lobes plus dual scattering |
| `1` | **LOD Tier Colors** | Instant crowd LOD inspection: Green (`L0`), Yellow (`L1`), Orange (`L2`), Red (`L3`), shaded root-to-tip |
| `2` | **Strand Tangents** | View-space analytical Catmull-Rom strand tangents mapped to RGB (`T * 0.5 + 0.5`) |
| `3` | **Eulerian Density AO** | Dynamic self-shadowing written by the `16³` density grid (navy = dense interior, gold = exposed surface) |
| `4` | **Macro-Clump Locks** | Distinct golden-ratio hash color per primary guide lock + root-to-tip gradient; flyaways highlighted in hot magenta |
| `5` | **Velocity Heatmap** | Live GPU particle speed from `guide_frame_tex.a` via thermal ramp (navy = still → cyan → gold → red = fast hand sweep / whip) |
| `6` | **Sub-Pixel Coverage AA** | Emerald green = physical strand width; amber/red = min-pixel-width AA actively clamping width & attenuating alpha coverage |

### 3 Live 3D Overlays
- **Show Colliders (`K`)**: body colliders in green, hands in amber. Fields are drawn as the surface on which hair stops.
- **Show GPU Guides (`U`)**: `hair_guide_debug.gdshader` renders all simulated 16-CV guide curves directly from the 256-wide compute atlas with zero CPU readback (cyan roots → lime tips → hot orange/red when moving fast).
- **Show Eulerian Grid (`I`)**: Wireframe bounding cube showing the exact `16×16×16` density grid world bounds around the actor's hair volume.
