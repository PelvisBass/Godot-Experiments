# Fluid water: open issues

Coupling, spray rendering, open sea and time stepping were reworked on 2026-12-21; see `docs/fluid_water/overview.md`.

- [ ] Airborne water has no shadows (a compositor effect cannot read the shadow atlas).
- [ ] Swell comes in at the +X side only. The other sides can be opened, but only let waves out.
- [ ] About a tenth of a wave's height still comes back from an open side.
- [ ] One `FluidSSFRCompositorEffect` serves one domain; two domains with particles in a scene need merged pools.
