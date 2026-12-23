# Bottle liquid: open issues

The renderer, generator and simulation were rebuilt on 2026-12-21; see `docs/bottle_liquid/overview.md`.

- [ ] A bottle standing behind another bottle's liquid is invisible (the screen texture holds opaque objects only).
- [ ] The light through a bottle is focused sideways only (the bottle counts as a cylinder), falls on surfaces that
      something else shades, and is not seen through another bottle.
- [ ] No pouring. That needs a stream and a way to remove volume while the neck is below the surface.
- [ ] Without foam, whiskey and honey seen from above have a slight grey haze on the surface, because rays run out of
      steps. 160 instead of 72 steps fix it for 0.4-0.6 ms close up. Letting rays that move away from the surface go
      straight to the glass was tried and left hard-edged patches.
