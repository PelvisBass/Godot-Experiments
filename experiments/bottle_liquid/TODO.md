# Bottle liquid: open issues

The renderer, generator and simulation were rebuilt on 2026-12-21; see `docs/bottle_liquid/overview.md`.

- [ ] A bottle standing behind another bottle's liquid is invisible (the screen texture holds opaque objects only).
- [ ] The light through a bottle is focused sideways only (the bottle counts as a cylinder), falls on surfaces that
      something else shades, and is not seen through another bottle.
- [ ] No pouring. That needs a stream and a way to remove volume while the neck is below the surface.
