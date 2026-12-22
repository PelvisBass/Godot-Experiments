# Weather effects: open issues

- [ ] Nobody has listened to the sounds yet. They are synthesized; recordings can replace them through `overrides`.
- [ ] The snow edge on small round things (balls, pots) is toothed. Put them on `NO_BLANKET_LAYER` for now.
- [ ] Seen from below, the snow on a box or stall shows a thin gap at its edge, because the snow surface has no sides.
- [ ] Far roof snow is a little detached at the eaves, where the grid rings are coarse.
- [ ] Distant fine streaks can look dotted in still frames.
- [ ] A lamp's glint in a near puddle is still very bright.
- [ ] Unlit ground at night and heavy daytime rain are dark. `WeatherLighting` colours and exposure are the place to tune.
- [ ] Blowing snow can pass through things thinner than about 2 m along the wind, such as posts and fences.
- [ ] Blowing snow does not carry snow away or build drifts.
- [ ] A shallow straight dip can show in deep snow along the edge of a roof.
- [ ] Puddles do not flow, and rain does not run down roofs into gutters.
- [ ] Clouds are missing from the sky reflection (needs a cloud cubemap from `volumetric_clouds`).
- [ ] Deep drifts vanish at once when the snow on open ground has melted to 2 mm.
- [ ] The showcase borrows its trees from `vegetation_grass`. Only the demo needs them, not `system/`.
- [ ] Only tested on one NVIDIA card.
