# Vegetation: open issues

Grass light, density and rings, and the impostor shaders and baker, were reworked on 2026-12-21; see
`docs/vegetation_grass/`.

- [ ] Shadow casting in the near rings costs about 1.3 ms at Ultra. A simpler shadow mesh could halve it.
- [ ] No streaming: the terrain map and the forest are fixed after start.
- [ ] Oak and pine are the only species, with plain leaf textures.
