# Fluid water: research and architecture

> The literature survey and design decisions written before the December 2026 rework. For what the code does
> today see [overview.md](overview.md).

## 1. What the first version got wrong

Five failures made the first version look like a shader instead of a simulation:

| # | v1 Failure | Root Cause | v2 Architectural Fix |
|---|---|---|---|
| **1** | **Broken depth & self-occlusion** ("seeing water through water" in storms & estuary seams) | Sampling `hint_depth_texture` places a Godot 4 spatial shader into `RENDER_LIST_ALPHA`, where `depth_draw_opaque` disables depth writes. Separate overlapping river and ocean meshes also lacked a unified depth/domain handoff. | **`CompositorEffect` (`POST_OPAQUE`)** snapshots opaque-only depth & color into shared `Texture2DRD` textures *before* water renders. Water shaders write depth (`depth_draw_always`) for exact hardware Z-buffer self-occlusion while sampling the clean pre-water opaque depth/color snapshot. |
| **2** | **Waves never physically folded over themselves; waterfall looked like a sprite** | A 2.5D heightfield $h(x,z)$ is mathematically single-valued and can never represent overhanging barrels, plunging sheets, or detached 3D liquid. The v1 waterfall was a static scrolling-noise mesh. | **True Hybrid SWE ↔ 3D Coupling** (*Chentanez & Müller SCA 2010*, *Thürey et al. PG 2007*): mass & momentum detach from SWE into 3D Lagrangian particles/sheets at cliff drops and steep breaking crests, render as continuous liquid via **Narrow-Range SSFR** (*Truong & Yuksel I3D 2018*) / dynamic 3D ribbons, and re-absorb into SWE on impact. |
| **3** | **Beach felt like an analytic shader, not a real simulation** | Beach waves were computed analytically in the ocean shader instead of simulated by a fluid solver interacting with terrain slopes and obstacles. | **Live Coastline FVM-SWE Domain** (*Fluid Flux* architecture): incoming ocean wave energy drives real physical water mass up the beach slope, around rocks, and back down with true wet-dry front tracking. |
| **4** | **Jittering riverbanks & wet-dry instability** | Virtual Pipe SWE without hydrostatic reconstruction violates the *lake-at-rest* steady state on sloped beds and oscillates at thin wet-dry boundaries. | **Well-Balanced 2nd-Order Finite Volume SWE** (*Kurganov & Petrova 2007* central-upwind + *Audusse et al. 2004* Hydrostatic Reconstruction + TVD RK2 + semi-implicit Manning friction + Kurganov velocity desingularization). |
| **5** | **Persistent surface grid pattern** | Stacked clipmap + 4-cascade FFT + UV Hermite warping + bathymetry + seabed terrain + SSAO/TAA simultaneously before proving a single clean water surface. | **Single-variable incremental verification**: prove 100% grid-free rendering on a small uniform tank first; reject any later layer that introduces grid/aliasing artifacts before continuing. |

---

## 2. Literature & Studio Reference Survey

### A. Real-Time 2.5D Shallow Water Solvers (Pools, Rivers, Coastlines)
1. **Audusse, Bouchut, Bristeau, Klein & Perthame (SIAM 2004)** — *A Fast and Stable Well-Balanced Scheme with Hydrostatic Reconstruction for Shallow Water Flows*
   - Reconstructs interface water depths $h_{i+1/2}^\pm = \max(0, \eta_{i+1/2}^\pm - B_{i+1/2})$ relative to the higher adjacent bed elevation $B_{i+1/2} = \max(B_{i+1/2}^-, B_{i+1/2}^+)$.
   - Mathematically preserves **exact lake-at-rest** ($\eta = h + B = \text{const} \implies u = 0$) over arbitrary bumpy terrain and guarantees strictly non-negative depth ($h \ge 0$) across moving wet-dry shorelines.
2. **Kurganov & Petrova (CMS 2007)** & **Brodtkorb, Sætra & Altinakar (2012)** — *A Second-Order Well-Balanced Positivity-Preserving Central-Upwind Scheme for the Saint-Venant System* (and GPU implementation)
   - Riemann-solver-free central-upwind numerical fluxes using local wave speeds $a^\pm = \max/\min(u^\pm \pm \sqrt{g h^\pm}, 0)$ — branch-light, strictly conservative on $(h, hu, hv)$, ideal for Vulkan compute shaders.
   - Regularized velocity desingularization $u = \frac{\sqrt{2} h (hu)}{\sqrt{h^4 + \max(h^4, \epsilon^4)}}$ eliminates explosive velocities at millimeter-thin shoreline fronts.
3. **Krystian Komisarek — *Fluid Flux* (Unreal Engine)**
   - Production proof that a GPU Shallow Water / Flux solver coupled at the open boundary to procedural/spectral ocean waves yields genuinely physical coastlines, obstacle wakes, rivers, waterfalls, and velocity-advected foam.

### B. True 3D Breaking Waves, Waterfalls & Splashes (Breaking the Heightfield Limit)
4. **Thürey, Müller-Fischer, Schirm & Gross (Pacific Graphics 2007)** — *Real-Time Breaking Waves for Shallow Water Simulations*
   - Detects over-steep SWE wave fronts ($\nabla \eta$ & local Froude/crest criteria) and spawns connected 3D Lagrangian fluid sheets/particles that curl forward into true overturning barrels, then re-absorb mass & momentum into the SWE heightfield upon plunging impact while emitting spray/foam.
5. **Chentanez & Müller (SCA 2010)** — *Real-Time Simulation of Large Bodies of Water with Small Scale Details* (and **Tall Cell Grid**, SIGGRAPH 2011)
   - Couples a 2.5D heightfield solver with 3D ballistic/SPH particles across cliffs, waterfalls, and rigid-body impacts with strict two-way mass/momentum transfer.
6. **Macklin & Müller (SIGGRAPH 2013)** — *Position Based Fluids (PBF)*
   - Iterative density-constraint projection on GPU spatial hash grids for unconditionally stable 3D cohesive liquid volumes (50k–128k particles at 60+ FPS on modern GPUs) when full 3D liquid interaction is needed.
7. **Truong & Yuksel (ACM I3D 2018)** — *A Narrow-Range Filter for Screen-Space Fluid Rendering* (building on van der Laan et al. I3D 2009 & Simon Green NVIDIA GDC 2010)
   - Replaces standard bilateral depth smoothing with a narrow-range edge-preserving depth filter + thickness buffer + normal reconstruction so 3D liquid particles (waterfalls, curling wave lips, heavy splashes) render as **continuous, sharp-edged refractive liquid** rather than blobby spheres or billboard sprites.
8. **Hugh Malan / Guerrilla Games (SIGGRAPH 2022)** — *Rendering Water in Horizon Forbidden West*
   - Shows how AAA open-world coastlines combine continuous heightfields with dedicated 3D overhanging breaking wave cross-sections generated in compute shaders along active wavefronts.

### C. Rapids, Interactive Wakes & Open-Ocean Scaling (Later Stages)
9. **Carlos Gonzalez-Ochoa / Naughty Dog (SIGGRAPH 2016)** — *Rendering Rapids in Uncharted 4* & **Cem Yuksel (SIGGRAPH 2007)** — *Wave Particles*
   - Stackable localized wave particles for crisp, zero-CFL-limit wakes, rapids, and standing obstacle waves; flow-aligned multi-phase advection to prevent foam/normal stretching.
10. **Horvath (SIGGRAPH 2015)** — *Empirical Directional Wave Spectra for Computer Graphics* & **Jeschke & Wojtan (SIGGRAPH 2018)** — *Water Surface Wavelets*
    - Physically calibrated TMA/JONSWAP directional spectra for deep-to-shallow open ocean swells feeding boundary conditions into coastal SWE domains.

---

## 3. Core Godot 4.8 Forward+ Rendering Pipeline

```mermaid
flowchart LR
    A["1. Opaque Pass\n(Terrain, Tank, Props)"] --> B["2. CompositorEffect\n(POST_OPAQUE)\nCopy Resolved Depth + Color\ninto Shared Texture2DRD"]
    B --> C["3. Water Surface Pass\n(depth_draw_always)\nHardware Z-buffer self-occlusion\nReads Pre-Water Depth/Color"]
    C --> D["4. Coupled 3D Liquid Pass\n(Waterfalls / Curling Waves)\nNarrow-Range SSFR / 3D Sheets"]
    D --> E["5. CompositorEffect\n(POST_TRANSPARENT)\nUnderwater Fog, God-Rays,\nSnell's Window & Lens Split"]
```

### Key Godot 4.8 Engineering Rules for v2
- **Zero Autoloads / Portable `system/`**: Everything reusable lives in `experiments/fluid_water/system/` with script-relative shader paths and zero references to `demo/`.
- **No `hint_depth_texture` Self-Pollution**: Because step 2 (`CompositorEffect` at `EFFECT_CALLBACK_TYPE_POST_OPAQUE`) captures opaque-only depth and color *before* water renders, our water surface can safely use `depth_draw_always` for rock-solid self-occlusion across steep waves and overlapping features while computing exact underwater path lengths for Beer-Lambert absorption and refraction.
- **Blender-authored test scenes**: the basins, flume and cove are modelled in Blender and exported as `.glb`, so the
  solver is tested against real geometry.
