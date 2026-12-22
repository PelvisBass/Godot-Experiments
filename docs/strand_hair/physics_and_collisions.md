# GPU Physics Solver, Eulerian Grid & Collisions

All hair physics runs inside Godot 4.8's main `RenderingDevice` via `RenderingServer.call_on_render_thread()`, ensuring zero CPU readbacks and automatic synchronization with Godot's Forward+ render graph.

---

## 1. Batched Multi-Actor Compute Architecture

Instead of dispatching one compute shader per character, **`StrandHairManager`** concatenates every active `StrandHairGroom`'s guide strands into contiguous GPU storage buffers and simulates **all actors in a single dispatch**:

| Pass | Shader | Workgroup Layout | Purpose |
| :--- | :--- | :--- | :--- |
| **1. Clear Grids** | `hair_grid_clear.glsl` | `local_size_x = 64` over `active_grids × 4096` cells | Zeroes `16×16×16` integer atomic grid cells (`4 × uint` per cell) |
| **2. Splat Grid** | `hair_grid_splat.glsl` | `local_size_x = 64` over `total_guides` | Trilinear-style fixed-point `atomicAdd` of free-moving particle mass and velocity into the actor's assigned `16³` grid slot (skips pinned root/tie particles!) |
| **3. Simulate Guides** | `hair_simulate.glsl` | `local_size_x = 64` over `total_guides` | Runs 1 thread = 1 guide strand (`16` CVs cached in fast thread-local registers), executes substeps, resolves body, hand and prop colliders, and writes `Texture2DRD` outputs |

### 256-Wide Packed Guide Output Atlas (`Texture2DRD`)
Early prototypes stored 1 guide per texture row (`16 × total_guides`), which would exceed Vulkan's `maxImageDimension2D` on large NPC crowds. The current atlas packs **16 guides per row** into a fixed width of **`256` texels** (`16 guides × 16 CVs`), with height `ceil(total_guides / 16)`:

```glsl
int atlas_x_base = int(guide_idx & 15u) * 16;
int atlas_y      = int(guide_idx >> 4u);
ivec2 uv         = ivec2(atlas_x_base + cv_index, atlas_y);
```

- `out_guide_pos_tex` (`RGBA32F`): `xyz` = actor-local CV position, `a` = dynamic Eulerian density AO `[0.38..1.0]`.
- `out_guide_frame_tex` (`RGBA16F`): `xyz` = actor-local strand tangent, `a` = normalized live world particle speed `[0..1]` for the Velocity Heatmap and GPU guide overlays.

By calculation, 64,000 guides (500 characters with 128 each) need 4,000 rows, within the usual 16,384 texel limit. The largest crowd actually run is 50.

---

## 2. Per-Guide Substep Physics (`hair_simulate.glsl`)

Each thread keeps all 16 control vertices (`pos[16]`, `prev[16]`, `rest_w[16]`, `seg_len[16]`, `pin_mask[16]`) in GPU registers, eliminating global memory traffic inside the inner substep loop:

1. **Velocity Shock Propagation (TressFX VSP)**
   `StrandHairGroom` smooths the head's velocity and derives its acceleration. Above `vsp_accel_threshold` (a head whip, a dodge) hair follows a larger share of the head's motion rigidly, so that it does not snap through the face.
2. **Anisotropic Aerodynamic Wind + Localized Force Zones**
   Evaluates global ambient wind, multi-octave curl-like 3D spatial turbulence, slow temporal gusts, and up to **8 `StrandHairWindZone` volumes** (`RADIAL_BLAST`, `DIRECTIONAL_FAN`, `VORTEX_SWIRL`). Relative air velocity `v_rel = wind_v - vel` is decomposed along the local strand tangent `T`:
   $$F_{\text{aero}} = k_{\perp} v_{\perp} + k_{\parallel} v_{\parallel}$$
   Because hair fibers experience much higher drag perpendicular to their axis than parallel to it, locks naturally stream and flutter in wind rather than stretching rigidly.
3. **Frostbite-Style Eulerian `16×16×16` Density & Velocity Grid**
   For the closest 8 actors (`MAX_GRID_SLOTS = 8`), each particle samples trilinear density $\rho$, spatial density gradient $\nabla \rho$ (central differences), and average neighbor velocity $\bar{v}$:
   - **Volume Preservation**: Repulsive pressure $-\nabla \rho$ (attenuated vertically and near hair ties) stops hair from collapsing flat against the skull or chest.
   - **Inter-Strand Friction**: Blends particle velocity toward $\bar{v}$ proportional to local density, giving cohesive lock motion without $O(N^2)$ strand-strand checks.
   - **Dynamic Self-Shadow AO**: High local density darkens `out_guide_pos_tex.a`, automatically deepening interior shadows as hair compresses and brightening it when wind or a hand parts the strands!
4. **Global Shape Constraints (TressFX GSC)**
   Pulls root-region vertices softly toward world rest positions `rest_w[i]` with quadratic falloff over `global_shape_range`, anchoring scalp volume and hairline silhouette.
5. **Rotation-Invariant Quaternion Local Shape Constraints (Bishop Frame LSC)**
   Propagates a parallel-transport Bishop quaternion frame from root to tip starting from `quat_mul(actor_rot_q, rest_root_frame)`. Rotating each rest segment direction `local_frame_dir[i]` by the running frame preserves curly ringlets and waves accurately regardless of how the character tilts, spins, or looks down.
6. **Length-Scaled Short-Hair Stability**
   Real 1–4 cm hairs (buzz cuts, skin fades, pompadour sides) have vastly higher Euler-Bernoulli bending stiffness ($EI / L^4$) than 35 cm strands. `hair_simulate.glsl` computes `total_strand_len` per guide and scales wind, volume pressure, DFTL feedback, and GSC/LSC velocity damping via `short_wind_scale = smoothstep(0.015, 0.14, total_strand_len)`. Without it short cuts flicker.
7. **Iterative Collisions + Dynamic Follow-The-Leader (DFTL)**
   Enforces exact root-to-tip segment lengths `seg_len[i]` (`pos[i] = pos[i-1] + dir * seg_len[i]`) with damped backward velocity impulse (`prev[i-1] += corr_delta * dftl_damp * 0.6`), together with the collision tests of section 3 in every iteration and in a final length pass.

---

### Frame-rate independence
The damping, shape and friction values of a profile were tuned per solver step. The solver converts them with the
length of the actual substep (reference `1/180 s`), as compliance in XPBD does, and picks the number of substeps
from the frame time. A head whip now gives almost the same result at 30, 60 and 144 fps
([benchmarks.md](benchmarks.md)); before, the crown moved 14.4 mm at 60 fps and 5.8 mm at 144.

### Hair at rest stays in its authored shape
- **Gravity preload** (`gravity_preload`, default 1): a groom is drawn as it hangs, so gravity is already in the
  shape. The solver supports each point against the part of gravity across the fibre, and fades that support as
  the strand turns away from its rest direction.
- **Damping**: long styles use 0.14 to 0.18. Hair of this length swings at about half the rhythm of jogging steps, which drives it into resonance when damping is low: at 0.064 the tips travelled 261 mm in the jog test, now 130 mm.
- **Shielding**: air drag falls to 20 % where the density grid is full, so a breeze moves the outer layer instead
  of pushing the whole head of hair sideways. Actors without a grid slot get full drag.

---

## 3. Collisions

### Shapes
Every collider is a distance function in its own space, so all shapes go through the same tests:

| Shape | Use |
| :--- | :--- |
| Sphere, tapered capsule, ellipsoid | Quick setup, props, characters without a baked body |
| **Field** (`StrandHairBodyField`) | Real skin: a signed distance field baked from the mesh |

The demo uses one field for each bust (4 mm cells) and one for the hand (2 mm cells). They replace 8 and 6 hand-placed
shapes, which stood away from the skin in some places and lay below it in others.

**Baking** (`hair_body_field_bake.glsl`, on the GPU) takes the distance to the nearest triangle, and the sign from the
winding number, which also works for open meshes. Openings narrower than 1 cm (mouth, nostrils) are closed.
On the skin the field is off by 0.07-0.18 mm (median) for the heads and 0.10 mm for the hand; 99 % of the skin is
within 1.6 mm, the worst places being the ears. All fields in use share one 3D texture (R16F, stacked along z).

### What the solver does (`hair_simulate.glsl`)
1. **Exact motion.** A collider passes on its rigid motion since the last frame. Points are tested where the collider
   will be, so hair stays on a turning head or shoulder.
2. **Swept test**, once per substep: a point that would cross a surface stops there and slides along it. Fast hair
   does not end up on the far side of a finger or an ear.
3. **Points and segments**, in every iteration: each control point, and the segment between two points at 1/4, 1/2 and
   3/4, because fingers are thinner than the distance between points. Segments that hang on a pinned point are skipped.
4. **Layers.** Each lock keeps its own height of 0-5 mm above the body, so locks lie on each other instead of all in
   one sheet.
5. **Rest clearance.** Hair that is authored closer to the skin than the margin (fades, stubble) may stay there.
6. **Contact speed**, once per substep: no bounce, and Coulomb friction. Hair slides off a steep shoulder and stays on
   a flat one.
7. **Hands.** Hair within 22 mm of a collider with `is_interactive_brush` gradually takes on its speed (40 per second,
   times `interaction_drag`). About four times that wound hair around the fingers, a third of it let hair slip through.
   Keep a few millimetres between hand and skin: a hand that is animated through the neck traps hair between the two.
   `HairDemoHand` slides along the skin for that reason.

An actor takes up to 12 colliders of its own; up to 16 global interactors are shared by all actors. One strand tests
at most 14 of them, after a distance check.

### Strands between the guides
Only guides are simulated. Drawn strands are blended from three guides and have curls and frizz on top, so they can still
cut through the skin. Two things in the vertex shader correct that. They are **visual approximations**, not simulation:

- **Push-out** (`hair_body_contact.gdshaderinc`): moves drawn points to the outside of up to three fields. Depths are
  compressed instead of cut off, so strands keep their order. Off from the third distance level (7.5 m) on.
- **Guide parting**: where neighbouring guides separate, such as in front of and behind a shoulder, a strand follows
  only its own guide. Before, strands stretched across the gap and through the shoulder.

### Rest shape
`StrandHairGenerator` lays the authored curves on `profile.body_field`, and roots and scalp cap sit exactly on the
skin. The spherical radius map alone is 1-2 mm off in places.

### Long frames
One step covers at most 40 ms. When a frame took longer, the head has moved further than the hair can follow in that
step, which used to fling it about. Hair is now carried along rigidly for the rest of the time. With a 133 ms
frame in the middle of a head whip, the peak acceleration of the tips fell from 482 to 62 m/s²; without that frame it is 24.

### Limits
- A field is rigid. A character with a moving neck needs one field per bone (head, neck and chest), and skin that
  deforms, such as an opening mouth, is not followed.
- Around a sweeping hand, single locks can loop for a moment before they slide off.
- Hair does not collide with other hair; volume comes from the density grid.
- Tied styles: the stretch between the scalp and the hair tie is pinned to the authored shape, and up to 12 mm of it
  runs below the skin between two points. The push-out hides it.
- Without a field (default colliders), hair collides with a rough head shape, and drawn strands are only kept out of
  the skull.

Measured results: [benchmarks.md](benchmarks.md).
