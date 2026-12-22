# Retroreflection: open issues

- [ ] Only direct lamps are returned. Emissive surfaces, baked light, global illumination and reflections are not.
- [ ] Area lights and the Mobile renderer have not been tested. Reduced precision could show as bands in the beam.
- [ ] Lamps are treated as points. A wide lamp close to a sign, or the sun, would blur the beam and the rainbow.
- [ ] 19% too dim at 30° and 0.2°. Real sheets tilt their prisms to do better there.
- [ ] The rainbow's strength is about right in line with a prism edge, and too high some 20° away from it.
- [ ] The rainbow has not been compared with a photograph of real sheeting.
- [ ] No diffraction from the prism pitch, which adds faint colour very close to the lamp.
- [ ] Water, frost and dirt, which dull real signs, are missing. `retro_mask` can stand in for them.
