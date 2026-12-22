# Fluid water

Water that is simulated, not animated: a shallow-water solver on the GPU, with particles where water leaves the
surface (falls, breaking crests, splash), an open sea around it, and floating bodies. Copy
`experiments/fluid_water/system/` into a Godot 4.8 Forward+ project; no autoloads, no fixed paths.

The literature survey behind it is in [research_and_architecture.md](research_and_architecture.md).

## Parts

| Node or file | What it does |
| :--- | :--- |
| `FluidWaterDomain` | One rectangle of simulated water. Reads the bed from your meshes, steps the solver, draws the surface |
| `FluidOpenOceanMesh` | Sea from the domain's edge to the horizon |
| `FluidBuoyancyBody` | Child of a `RigidBody3D`: 8-point buoyancy, drag, wakes. Works in the domain and on the open sea |
| `terrain_coastal_wet.gdshader` | Optional terrain material: wetting and drying sand, caustics, rock |
| `fluid_*_effect.gd` | Compositor effects (scene capture, airborne water, underwater). Attached automatically |

## How it works

**Solver** (`swe_fvm_rk2.glsl`). Second-order finite-volume shallow water: central-upwind flux, hydrostatic
reconstruction so still water stays still over any bed, RK2, Manning friction. The number of steps per frame
follows from the fastest wave the GPU measured (`cfl`), so high frame rates cost less and deep or fast water
stays stable. If a frame would need more than `max_substeps`, the water runs in slow motion instead.

**Open sides.** `open_sea_east` brings swell in at +X. `open_west`, `open_north` and `open_south` let waves and currents
out: the solver sees a copy of the edge cell outside, with a slight pull towards sea level.

**Leaving the surface** (`swe_detach_particles.glsl`). Water becomes particles where it runs over a ledge fast
enough for its ballistic path to clear the bed, and where a wave front is too steep for a height field. It is
taken out of a cell at a physical rate, collected, and released in particles of one fixed volume. A free list
hands out slots, so a live particle is never overwritten; if none is free the water stays in the grid.

**Coming back** (`fluid_particles_sim.glsl`). Landing particles return their exact volume and momentum. About one
in six that hit water hard bounces back up as splash.

**Drawing airborne water** (`ssfr_*.glsl`). Particles are drawn as ellipsoids into a depth buffer that is smoothed
into a surface (narrow-range filter, Truong and Yuksel 2018). Thickness is scaled back to the true water volume.
Clear water refracts; the air it has dragged in scatters, and the optical depth of that air makes it white.

**Open sea** (`fluid_open_ocean.gd`). 46 waves sampled from the JONSWAP wind-sea spectrum plus the two swell waves
that drive the domain's open boundary. Each wave is dropped from the shading once it is smaller than a pixel, and
its slope goes into the roughness instead, which keeps the distance free of moire. The inner edge of the mesh
takes its height from the simulation's edge cells.

**Underwater**. Absorption, light shafts and a waterline that crosses the lens as waves pass.

## What is real and what is not

| Part | Status |
| :--- | :--- |
| Waves, currents, run-up, rivers | Simulated, depth-averaged: no vertical structure, no eddies in the vertical |
| Falls and splashes | Real volume and ballistic motion; particles do not push on each other |
| Shape of a plunging breaker | Approximate. The lip starts at the measured speed of the wave plus 10%; a height field cannot curl |
| Whiteness of water | Driven by airtime and speed, not by simulated bubbles |
| Open sea | Spectrum-based surface, not a simulation. Boats do not leave wakes there |
| Caustics on the bed | Half from the simulated surface curvature, half a noise pattern |

## Use

1. Add a `FluidWaterDomain` to a scene with a `WorldEnvironment` and a `DirectionalLight3D`.
2. Set `domain_size`, `grid_resolution`, `initial_water_level`, and point `bed_root_path` and `bed_mesh_prefixes` at
   the level meshes. The bed is read once at start.
3. For falls and breakers turn on `enable_3d_particles`. `particle_volume` sets the detail: water in the air divided
   by it must stay below `max_particles`.
4. Optional: `FluidOpenOceanMesh` with `open_sea_east` and the other `open_*` sides on; `FluidBuoyancyBody` under rigid bodies.

```gdscript
domain.add_fluid_source(Vector2(-4, 0), 1.2, 0.28, Vector2(2.3, 0))  # a spring: radius, depth, velocity
domain.queue_impulse(hit_position, 0.4, 1.5)                         # a splash
domain.sample_water_at(position)                                     # eta, depth, velocity
domain.get_diagnostics()                                             # volume, speed, airborne water; free to call
```

If a node in the `wind_provider` or `weather_provider` group exists, its wind drives surface stress (drag after
Wu 1982), ripples and the sea state, and its precipitation adds rain. See [weather](../weather/overview.md).

## Known limitations

- Airborne water receives sun and sky light but no shadows.
- Swell enters at +X only. The other sides are walls unless opened, and an open side still returns about a tenth of a
  wave's height.
- One screen-space effect serves one domain. Two domains with particles in one scene would show only the last.
- `sample_water_at` reads data that is one to three frames old.
- The cove terrain is a cut-out block; seen from far out its sides are visible.

## Demos

`experiments/fluid_water/demo/`: `lab_tank_demo.tscn` (accuracy), `waterfall_flume_demo.tscn` (falls and breakers),
`coastal_cove_demo.tscn` (everything).

Cove keys: right drag orbit, scroll zoom, arrows pan, `1`–`8` views, left drag splash, `B` raft, `G` sea state,
`V` river, `N` rain, `Y` stylised, `Q` quality, `F1`–`F6` debug views, `R` reset, `H` panel.

## Measured

RTX 5070, Ryzen 5 9600X, Godot 4.8 stable, 1920x1080, uncapped, December 2026.

| Scene | Grid | GPU, whole scene | Frame |
| :--- | :--- | ---: | ---: |
| Lab tank | 256 x 256 | 0.52 ms | 0.60 ms |
| Waterfall flume, 1.25 m fall | 256 x 256, up to 20 000 particles in the air | 0.66 ms | 0.75 ms |
| Coastal cove with sea | 384 x 384 | 1.18 ms | 1.30 ms |

At these frame rates the solver needs one step per frame. At 60 fps it needs 11 to 15 in the flume, and more GPU
time per frame: about 1 ms for the overview and 2 ms with the camera inside the fall (1600x900).

| Check | Result |
| :--- | :--- |
| Volume in the flume with the inflow off, 7.5 s, at 30, 60 and uncapped fps | Within 0.2% |
| Still water in the tank after 8 s | 0.000 m/s, level everywhere |
| Tank volume over 20 s of large waves | -0.25% |
| Echo of a 41 mm wave from a side, 0.5 m deep: wall / `open_sea_east` / other open side | 83% / 9% / 11% (+X returned 33% before December 22) |
| Splash in a 16 m pool, motion left after 20 s: walls / all sides open | 9.0 / 0.04 mm |
| Speed of a crest from the solver's state against tracking it | 3 to 7% too low; √(gh) is 5 to 17% too low |
| Twelve window resizes | Video memory returns to where it was |
