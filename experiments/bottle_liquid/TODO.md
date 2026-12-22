# Bottle liquid: open issues

The renderer, generator and simulation were rebuilt on 2026-12-21; see `docs/bottle_liquid/overview.md`.

- [ ] A bottle standing behind another bottle's liquid is invisible (the screen texture holds opaque objects only).
- [ ] No caustics: the shadow is tinted by density, not colour.
- [ ] The signed-distance bake (60 to 120 ms per shape) runs at first use; it could be saved as a resource.
- [ ] No pouring. That needs a stream and a way to remove volume while the neck is below the surface.
