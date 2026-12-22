# Glass and rain: open issues

- [ ] Panes larger than `tile_size` (0.8 m) are patched together from parts of one drop map. Tracks of running drops fade
      out where two patches meet.
- [ ] All panes share one gravity and wind. A slanted windscreen next to an upright window needs its own `GlassRain`.
- [ ] The water standing on the lower frame is a drawn bead that follows the amount of rain. Drops do not run into it,
      it does not drip, and with wind driving the drops upwards none gathers at the top.
- [ ] Drops bend what the camera already sees. Past the edge of the picture they show a mirrored copy.
- [ ] Transparent things behind the glass are missing inside drops and frosted glass, and lose colour behind strongly
      coloured glass. Clear and grey glass shows them correctly.
- [ ] Tinted glass does not colour the sunlight that falls through it.
- [ ] Only flat panes with a simple 0..1 UV have been tested. Curved car windows have not.
- [ ] Depth of field uses the scene behind the glass, so drops blur along with it.
- [ ] The Mobile renderer, and Direct3D 12 on Windows, have not been tested.
