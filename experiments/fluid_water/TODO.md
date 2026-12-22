# Fluid water: open issues

Coupling, spray rendering, open sea and time stepping were reworked on 2026-12-21; see `docs/fluid_water/overview.md`.

- [ ] Airborne water has no shadows (a compositor effect cannot read the shadow atlas).
- [ ] Only the +X side can be an open boundary; the others reflect waves.
- [ ] One `FluidSSFRCompositorEffect` serves one domain; two domains with particles in a scene need merged pools.
- [ ] Plunging lips are launched at an estimated speed. Measuring the crest speed would be better.
- [ ] Cove seabed shows faint straight edges close up under water; the cause has not been isolated.
