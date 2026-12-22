# Glass and rain: open issues

- [ ] The drop pattern repeats every 0.8 m (`tile_size`). On one large sheet of glass you can find the same drop twice.
- [ ] All panes share one gravity and wind. A slanted windscreen next to an upright window needs its own `GlassRain`.
- [ ] Drops do not know the edge of the pane: none gather at the bottom or run off the frame.
- [ ] Drops bend what the camera already sees. Past the edge of the picture they show a mirrored copy.
- [ ] Transparent things behind the glass are missing inside drops and frosted glass, and lose colour behind strongly
      coloured glass. Clear and grey glass shows them correctly.
- [ ] Tinted glass does not colour the sunlight that falls through it.
- [ ] Only flat panes with a simple 0..1 UV have been tested. Curved car windows have not.
- [ ] Depth of field uses the scene behind the glass, so drops blur along with it.
- [ ] The Mobile renderer, and Direct3D 12 on Windows, have not been tested.
- [ ] Surfaces with the wet-weather material of `weather_fx` come out black in reflection probes. The demo leaves its
      indoor materials alone for that reason. The cause is in `weather_fx` and has not been looked into.
