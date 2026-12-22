# Strand-Based Hair System — Architecture & Overview

## Design Goal

The idea came from the every-NPC strand hair shown for *Grand Theft Auto VI*: **simulate and render tens of thousands of strands across dozens of animated characters**, with realistic short cuts (buzz cuts, skin fades, pompadours), long flowing hairstyles, and direct physical interaction (such as a character running their hand through their hair).

---

## Industry References Mapped to Implementation

| Paper / Talk | Concept Adopted | Where Implemented |
| :--- | :--- | :--- |
| **Frostbite hair**: Tafuri, *Strand-based Hair Rendering in Frostbite* (SIGGRAPH 2019); Valdés and Taillandier, Frostbite blog | `16×16×16` per-actor Eulerian density & velocity grid for volume preservation, inter-strand friction, and dynamic self-shadow AO; progressive strand-count LOD with width compensation | `hair_grid_clear.glsl`, `hair_grid_splat.glsl`, `hair_simulate.glsl`, `strand_hair_groom.gd` |
| **AMD TressFX 4 / 5** (GDC / GPUOpen) | Single-thread-per-strand local-memory solver (`16` CVs/guide), Velocity Shock Propagation (VSP), Global Shape Constraints (GSC), Quaternion Local Shape Constraints (LSC), screen-space min-pixel-width coverage AA | `hair_simulate.glsl`, `hair_strand.gdshader` |
| **Dynamic Follow-The-Leader (DFTL)** (Müller et al.) | Fast root-to-tip inextensible length enforcement with velocity impulse damping to eliminate elastic rubber-banding | `hair_simulate.glsl` |
| **Marschner (2003), Karis (SIGGRAPH 2016)**; Chiang (2016) for the melanin colour | Physically based hair BCSDF (`R` primary cuticle specular, `TT` backlit transmission halo, `TRT` colored internal sheen), absorption taken from the colour of the whole head, dual scattering multiple-scattering fill | `hair_strand.gdshader` (`light()`) |
| **Barber / Grooming Photography & Real Anatomy** | Even follicle distribution, crown whorl, skin fades, `64×32` spherical cranium surface maps baked from real CC0/CC-BY 3D head scans | `strand_hair_generator.gd`, `strand_hair_short_generator.gd`, `strand_hair_profile.gd`, `demo/assets/heads/` |

---

## End-to-End Frame Pipeline

```mermaid
flowchart LR
    subgraph CPU["CPU Main Thread"]
        A["StrandHairGroom\nUpdate LOD & Pack Actor/Colliders"] --> B["StrandHairManager\nPack Global Interactors (Hands)\n& Wind Zones into Byte Snapshots"]
    end

    subgraph GPU_Compute["Vulkan Compute (Render Thread — 1 Batch for ALL Actors)"]
        C["1. hair_grid_clear.glsl\nClear 8×16³ Eulerian Grids"] --> D["2. hair_grid_splat.glsl\nAtomic Splat Density & Velocity"]
        D --> E["3. hair_simulate.glsl\n1 Thread = 1 Guide (16 CVs)\nVSP + Wind + Grid + GSC + Bishop LSC\n+ Skin and Hand Collisions + DFTL"]
    end

    subgraph GPU_Atlas["Zero-Readback GPU Textures"]
        F["out_guide_pos_tex (RGBA32F)\n256 × ceil(Guides/16)\nxyz=local pos, a=density AO"]
        G["out_guide_frame_tex (RGBA16F)\n256 × ceil(Guides/16)\nxyz=tangent, a=live speed"]
    end

    subgraph GPU_Render["Godot Forward+ Rendering (MultiMesh per Groom)"]
        H["hair_strand.gdshader\n3-Guide Catmull-Rom + Delayed Clumping\nCamera Ribbons + Min-Pixel-Width AA\nMarschner R/TT/TRT + Dual Scattering"]
        I["hair_guide_debug.gdshader\nOptional Live GPU Guide Overlay"]
    end

    B -->|call_on_render_thread| C
    E --> F
    E --> G
    F --> H
    G --> H
    F --> I
    G --> I
```

---

## Core Modules (`experiments/strand_hair/system/`)

- **`StrandHairManager`** (`strand_hair_manager.gd`): Singleton-free batched Vulkan `RenderingDevice` orchestrator. Manages all registered grooms in one contiguous SSBO + one `256`-wide `Texture2DRD` output atlas, allocates up to 8 Eulerian density grid slots to the closest actors, and collects global world-space interactors (`strand_hair_global_colliders`) and wind zones (`strand_hair_wind_zones`).
- **`StrandHairGroom`** (`strand_hair_groom.gd`): Drop-in `Node3D` component attached to any character head or `BoneAttachment3D`. Owns the `MultiMeshInstance3D` (progressive stratified strand instances), feathered vertex-alpha `_ScalpUnderCap`, visible hair-tie rings, continuous distance LOD controller, and live 3D debug overlays (GPU guides + Eulerian volume wireframe).
- **`StrandHairProfile`** (`strand_hair_profile.gd`): `Resource` holding 19 scalp + 8 facial hairstyle presets, physical melanin/redness/dye pigment calibration, simulation stiffness/drag/VSP/grid parameters, LOD tables, stylized anime NPR parameters, and optional `64×32` real-head `scalp_radius_map` / lower-face maps.
- **`StrandHairGenerator`** (`strand_hair_generator.gd`): Procedural groom compiler producing guide curves, parallel-transport rest frames, farthest-point macro-clump clusters, and `12×12` spherical spatial-hash 3-guide render-strand interpolation tables (plus `generate_from_custom_guides()` for external Blender/Alembic curves).
- **`StrandHairCollider`** (`strand_hair_collider.gd`): Sphere, tapered capsule, ellipsoid or baked field. Passes its exact motion to the solver; can act on every groom nearby (hands, props).
- **`StrandHairBodyField`** (`strand_hair_body_field.gd`): signed distance field baked from the real skin, used by the solver, the hair shader and the generator.
- **`StrandHairShortGenerator`** (`strand_hair_short_generator.gd`): short cuts, stubble and beards, see [short_hair.md](short_hair.md).
- **`StrandHairHeadwear`** (`strand_hair_headwear.gd`): hats, helmets and bands that press the hair down, see [headwear.md](headwear.md).
- **`StrandHairWindZone`** (`strand_hair_wind_zone.gd`): Localized `RADIAL_BLAST`, `DIRECTIONAL_FAN`, and `VORTEX_SWIRL` force volumes sampled directly inside `hair_simulate.glsl`.

---

## Included Hairstyle Presets (19)

| Category | Presets |
| :--- | :--- |
| **Long & Medium** | `LONG_WAVY_LAYERED`, `LONG_SILKY_STRAIGHT`, `HALF_UP_HALF_DOWN`, `CHIN_BOB` |
| **Tied / Anchored** | `HIGH_PONYTAIL`, `TWIN_PIGTAILS` (with pinned tie-root zones, shader `tie_pinch_t`, and visible elastic rings) |
| **Textured & Curly** | `CURLY_VOLUME`, `NATURAL_AFRO`, `DREADLOCKS` |
| **Short & Barber Cuts** | `LAYERED_PIXIE`, `SWEPT_POMPADOUR`, `CLASSIC_CREW_CUT`, `HIGH_TIGHT_FADE`, `BUZZ_CUT` |
| **Stylized / Anime (3D Chunks + Cel + Ink Outline)** | `ANIME_SHONEN_SPIKES`, `ANIME_TWIN_TAILS`, `ANIME_LONG_HIME`, `ANIME_WILD_WOLF`, `ANIME_DRILL_TAILS` (see [stylized_anime.md](stylized_anime.md)) |
| **Facial Hair (8 Simultaneous Styles)** | `STUBBLE_HEAVY`, `CHEVRON_MUSTACHE`, `HANDLEBAR_MUSTACHE`, `GOATEE_VAN_DYKE`, `SHORT_BOXED_BEARD`, `MUTTON_CHOPS`, `FULL_LUMBERJACK`, `VIKING_LONG_BEARD` (see [facial_hair.md](facial_hair.md)) |

---

## Realistic Base Assets (`experiments/strand_hair/demo/assets/heads/`)

To validate real cranial geometry, hairlines, fades, and hand interaction across ages and genders, the demo includes normalized `.glb` assets with baked `64×32` spherical scalp surface maps (`heads_meta.json`):

- **Young Woman (25)**, **Young Man (26)**, **Senior Woman (65+)**, **Youth / Teen (15)**, and **Realistic Right Hand** — Blender Studio *Human Base Meshes v1.4.1* (**CC0 Public Domain**).
- **Mature Man Photogrammetry Scan (40s)** — Lee Perry-Smith Infinite 3D Head Scan (**CC BY 3.0**).

See `experiments/strand_hair/demo/assets/heads/CREDITS.md` for full attribution.

---

## Interactive Demo Controls (`strand_hair_demo.tscn`)

| Input | Action |
| :--- | :--- |
| **Left-Drag** (Normal) / **Right-Drag** (Manual Hand) | Orbit camera around head/crowd |
| **Right-Drag** / **Middle-Drag** / **Scroll** | Pan camera / Zoom |
| **Left-Drag** (Manual Hand mode) / **Shift + Scroll** | Move 3D hand directly through the hair / adjust depth |
| `←` / `→` or `1`–`9`, `0` | Switch across all 19 hairstyles (`0` = Buzz Cut) |
| `N` | Cycle all 8 Facial Hair styles (simultaneous dual-groom with any scalp hairstyle!) |
| `E` | Cycle headwear (beanie, cap, wide-brim hat, three helmets, headband, crown) |
| `Y` / `T` | Cycle the 5 Stylized Anime presets / Toggle Cel Shading + Angel Ring on any style |
| `J` | Toggle Godot's TAA Motion-Vector debug overlay |
| `B` | Cycle all 5 realistic base heads (auto-refits hair & colliders) |
| `G` | Cycle Hand-Through-Hair modes (*Off*, *Tuck Behind Ear*, *Rake & Toss*, *Curtain Sweep*, *Manual Brush*) |
| `C` | Cycle Crowd Stress Tiers (*1 Hero*, *15 NPCs*, *32 NPCs*, *50 NPCs*) |
| `O` | Cycle all 7 Shader Debug Views |
| `K` / `U` / `I` | Toggle 3D Colliders / Live GPU Guides / Eulerian Grid Volume |
| `M` / `F` / `V` / `P` / `H` | Cycle head motion / Fan blower / Camera presets / Pause sim / Toggle HUD |

The demo opens in neutral studio light with a 0.8 m/s breeze. Sunset and midday are in the Lighting list.
The head models lost their eye positions on export; they were recovered by fitting a sphere to each socket and
are now stored in the `.glb` files. `bust_skin.gdshader` and `eye.gdshader` belong to the demo only.

## Shared Wind

`StrandHairManager` soft-binds to the shared `"wind_provider"` group (see
[weather/overview.md](../weather/overview.md)). With `use_shared_wind` (default on) and a provider
present, each groom adds `sample_wind(groom root) × shared_wind_scale` to its actor wind and the
manager's own gust model is switched off, so hair moves with the same gusts as grass and trees.
Without a provider the manager's own `wind_velocity` / gust settings apply as before. The demo's
"Wind Speed" slider controls only that local model, so it does not reflect shared wind.
