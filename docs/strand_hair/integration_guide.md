# Integration & Portability Guide

The entire strand hair system under `experiments/strand_hair/system/` is self-contained and has **zero dependencies** on `demo/`, autoloads, or project-specific paths.

---

## Step 1: Copy the Module into Your Godot 4.8+ Project

1. Copy the folder:
   ```text
   experiments/strand_hair/system/  ──►  <YourProject>/addons/strand_hair/  (or any path!)
   ```
2. Ensure your project uses the **Forward+** renderer (`rendering/renderer/rendering_method="forward_plus"`) and enable **TAA** for clean alpha-hashed strands:
   ```ini
   [rendering]
   anti_aliasing/quality/use_taa=true
   ```
3. Re-scan the filesystem in Godot so the global `class_name` scripts (`StrandHairManager`, `StrandHairGroom`, `StrandHairProfile`, `StrandHairGenerator`, `StrandHairCollider`, `StrandHairBodyField`, `StrandHairWindZone`) register.

---

## Step 2: Attach Hair to a Rigged Character (`Skeleton3D`)

1. Add a **`BoneAttachment3D`** to your character's `Skeleton3D` and bind it to the **`Head`** bone.
2. Add a **`StrandHairGroom`** node as a child of the `BoneAttachment3D`.
3. Assign a `StrandHairProfile` in the Inspector (or create one from a preset in code):

```gdscript
var profile := StrandHairProfile.create_preset(
    StrandHairProfile.StylePreset.LONG_WAVY_LAYERED,
    0.45, # melanin (0=platinum blonde .. 1=jet black)
    0.30  # redness / pheomelanin
)
$Skeleton3D/HeadBoneAttachment/StrandHairGroom.set_profile(profile)
```

4. Give the hair a body to collide with. Bake the mesh once and save the result:

```gdscript
# In the space of the node you pass; 4 mm cells suit a head, 2 mm a hand.
var field := StrandHairBodyField.bake_from_node(head_model, 0.004)
ResourceSaver.save(field, "res://characters/head_field.res", ResourceSaver.FLAG_COMPRESS)
```

   Then add a `StrandHairCollider` with the shape `FIELD` where that node sits, and set
   `groom.colliders = [collider]` and `groom.auto_create_default_colliders = false`. If the field is in head space, also
   assign it to `profile.body_field`: roots and the authored shape are then laid exactly on the skin.

   - A field is rigid. If the neck bends, bake head, neck and chest separately (`keep` selects triangles) and attach
     one collider to each bone. The shader corrects drawn strands for the first three fields only.
   - Baking needs a rendering device, so do it in the editor or a tool script, not with `--headless`.
     `tools/bake_body_fields.gd` is an example.
   - Spheres, capsules and ellipsoids still work and need no baking. Drawn strands are then not pushed out of them.

> **Zero Autoload Needed**: When the first `StrandHairGroom` enters the `SceneTree`, `StrandHairManager.get_or_create(get_tree())` automatically spawns a shared manager node. If you want Inspector control over global wind speed, gusts, or turbulence, simply drop a `StrandHairManager` node directly into your level scene — all grooms will discover and share it automatically.

---

## Step 3: Fit Hair Flush to Any Custom 3D Head Mesh

Analytic ellipsoids work well for stylized heads, but realistic scanned or sculpted heads have brow ridges, temples, cheekbones, and occipital curvature. `StrandHairProfile` supports an optional **`64×32` spherical radius map** (`scalp_radius_map`) sampled bilinearly by both `StrandHairGenerator` (follicle placement) and `_ScalpUnderCap`:

1. Choose an origin `scalp_center` inside your character's cranium (in `Head` bone local space).
2. Raycast outward from `scalp_center` across a `64` (azimuth $\theta \in [0, 2\pi)$) $\times$ `32` (polar $\phi \in [0, \pi]$) spherical grid against your head mesh and record each hit distance into a `PackedFloat32Array` of length `2048`.
3. Assign `profile.scalp_center`, `profile.scalp_radii` (used as fallback & collider scale), `profile.scalp_map_w = 64`, `profile.scalp_map_h = 32`, and `profile.scalp_radius_map = radii`.
4. With `profile.body_field` set, roots are then moved onto the exact skin; the map only has to be roughly right.

*(See `HairDemoCharacter.apply_head_fit_to_profile()` in `demo/hair_demo_character.gd` for a working reference loading pre-baked maps from `heads_meta.json`.)*

---

## Step 4: Import Artist-Groomed Guide Curves (Blender / Alembic / Houdini)

Instead of procedural presets, you can pass artist-authored guide polylines directly into `StrandHairGroom.rebuild_groom()`:

```gdscript
# Each guide is a PackedVector3Array in Head-bone local space (root -> tip).
# The generator automatically resamples every curve to 16 uniform CVs!
var guides: Array = load_my_blender_hair_curves()
var part_ids: PackedInt32Array = load_optional_part_ids() # e.g. 0=left, 1=right
groom.rebuild_groom(guides, part_ids)
```

`StrandHairGenerator.generate_from_custom_guides()` builds the parallel-transport Bishop frames, macro-clumps, and `12×12` spatial-hash 3-guide render-strand tables automatically, so your custom groom uses the same physics, shading and LOD. Unlike the presets, custom guides are not moved out of the body: author them outside the skin.

---

## Step 5: Wire Hand-Through-Hair & Interactive Props

To let a character's hands, hats, weapons, or world props brush physically through *any* nearby character's hair:

1. Attach `StrandHairCollider` nodes to the hand or prop: one field for a stiff hand (as in the demo), or a capsule per finger bone if the fingers move.
2. Enable two flags on each collider:
   ```gdscript
   collider.is_global_interactor = true  # Auto-joins "strand_hair_global_colliders"
   collider.is_interactive_brush = true  # Hair within 22 mm is taken along
   collider.interaction_drag = 0.85      # How strongly it is taken along
   ```
3. Toggle `collider.enabled = false` whenever the hand is idle far from the head if you want to save global interactor slots (`MAX_GLOBAL_COLLIDERS = 16` active simultaneously).

---

## Step 6: Add Localized Wind Zones (Fans, Explosions, Helicopters)

Drop a **`StrandHairWindZone`** anywhere in your scene (up to 8 active simultaneously):

- `ZoneMode.DIRECTIONAL_FAN` — oriented along `-Z`, ideal for open car windows, AC vents, or stage fans.
- `ZoneMode.RADIAL_BLAST` — outward shockwave from explosions or gunshots.
- `ZoneMode.VORTEX_SWIRL` — helicopter rotor downwash or magical whirlwinds.

---

## Step 7: Spawn many characters without a stall

Generating a groom takes tens to hundreds of milliseconds. The simplest way around it is

```gdscript
groom.generate_in_background = true
```

`_ready()` and `set_profile()` then generate on a worker thread. The old hair stays until the new one is ready, and
`rebuilt` is emitted when it is; `profile` changes at that moment too. A groom that is new to the scene is bald until
then. To avoid that, generate first and hand over the result:

```gdscript
# `job` is an object of yours with a `data` member: a lambda cannot assign to a captured local variable.
var task := WorkerThreadPool.add_task(func() -> void: job.data = StrandHairGenerator.generate_from_profile(profile))
# ... once WorkerThreadPool.is_task_completed(task):
WorkerThreadPool.wait_for_task_completion(task)
groom.profile = profile
groom.prepared_data = job.data # used by the next rebuild, also the one in _ready()
add_child(groom)
```

---

## Tuning Checklist for Target Hardware

These are starting points. Only the desktop in [benchmarks.md](benchmarks.md) has been measured.

| Target Platform | Recommended Hero Budget | Recommended Crowd NPC Budget | Key Levers |
| :--- | :--- | :--- | :--- |
| **High-End Desktop (60–144 FPS)** | `256` guides / `18k–28k` strands | `96–128` guides / `8k–12k` strands | Default LOD distances (`3.2 / 7.5 / 15 / 32 m`), `MAX_GRID_SLOTS = 8` |
| **Mid-Range Desktop / Steam Deck (60 FPS)** | `160` guides / `10k–12k` strands | `64` guides / `4k–6k` strands | Tighten `lod_distances` to `[2.2, 5.0, 10.0, 22.0]`, disable `cast_shadows` on LOD 2/3 NPCs, `MAX_GRID_SLOTS = 4` |
| **Dense Open-World Crowds (50–100+ NPCs)** | `192` guides / `14k` strands | `64–96` guides / `6k–8k` strands | Keep staggered `lod_sim_intervals = [1, 1, 2, 4]`, reuse shared `StrandHairProfile` + `GroomData` per archetype |
