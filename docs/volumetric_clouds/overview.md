# Volumetric Clouds (`experiments/volumetric_clouds/`)

![Cloud types: fair cumulus, partly cloudy, thunderheads and overcast, from the ground and from above](cloud_types.jpg)

*The first version is kept as `showcase_sheet.png`.*

Ray-marched, weather-driven volumetric clouds the player can fly up to and through, with a
style layer that goes from physically based to cel-shaded. Driven by the shared wind and weather
module (`experiments/weather/`), but runs standalone with its own exported settings.

## Goals

- **Reachable:** real-altitude layer (≈ 0.7 – 8 km) on a curved planet shell. The camera can be
  below, inside or above the layer; flying through a cloud works because the march starts at the
  camera and near steps are short.
- **Many cloud types, big bodies:** a volumetric low/convective layer whose type varies across
  the sky (stratus, stratocumulus, cumulus, congestus, cumulonimbus with anvils), plus a thin
  altocumulus/altostratus sheet (~5 km) and a cirrus layer (~9.5 km). See *Cloud types* below.
- **Weather-driven:** coverage, genus (stratus → cumulus → cumulonimbus), density, base/top
  altitude, erosion and precipitation all come from `WeatherSystem.get_weather()` and blend over
  time when the weather changes.
- **Shared wind:** the weather map is advected by `get_mean_wind(altitude)` from the shared
  `wind_provider`, the cloud tops lean downwind with the provider's shear, and detail noise
  billows faster than the bulk.
- **Stylizable:** `CloudStyleProfile` exposes physically meaningful knobs plus a stylized branch
  (banded light ramp, tinted shadow/lit/rim colors, hard silhouettes, ink outlines).

## References actually read

- Hillaire, *A Scalable and Production Ready Sky and Atmosphere Rendering Technique*, SIGGRAPH 2020
  PBS course slides (clouds section). Used here:
  - Multiple scattering as several octaves of single scattering (Wrenninge 13): octave *i* scales
    extinction by aⁱ, contribution by bⁱ, phase eccentricity by cⁱ.
  - Energy-conserving segment integration (Hillaire 15): `Sint = (S − S·e^(−σt·d)) / σt`.
  - "Dark edges": prefer lowering albedo where density is low over the Beer-Powder hack, and keep it
    subtle to avoid a dirty-cotton look (we expose both, powder off by default in Realistic).
  - Beer Shadow Map for cloud occlusion (front depth, mean extinction, max optical depth) instead of
    ESM, which over-darkens with distance. Our ground shadow map is a simplified transmittance map
    keyed on the cloud-base plane.
  - Temporal strategies compared: 1 pixel per 4×4 tile with 16-frame latency (Schneider 15/17) vs
    quarter-res trace + TAA upsampling, instant but softer (Bauer 19). We use a quarter-res trace
    with temporal accumulation (or a full-res trace on Ultra), because a player flying through
    clouds cannot tolerate 16-frame latency.
- Schneider, *Nubis: Authoring Real-Time Volumetric Cloudscapes* (SIGGRAPH 2017 Advances) and the
  2015 deck: per-type height gradients (stratus → stratocumulus → cumulus), the anvil coverage
  power `pow(coverage, remap(h, 0.7, 0.8, 1, lerp(1, 0.5, anvil_bias)))`, and a 2D cirrus texture
  above the volumetric layer.
- Schneider, *Nubis, Evolved* (SIGGRAPH 2022) and *Nubis³* (2023): the **envelope / dimensional
  profile model** used by the cloud-types pass. The vertical profile × coverage forms an
  outside→inside gradient, noise is eroded by its inverse, and a low power sharpens the result
  (`pow(saturate(noise − (1 − profile)), 0.27)`), which gives dense interiors and well-defined
  billowy surfaces. Wispy Perlin-Worley at the base blends to billowy Worley on top. Ambient is
  approximated from the profile (`pow(1 − profile, 0.5)`), so creases and cores darken. Nubis³
  also moved hero clouds to voxels with SDF-accelerated marching; that is still out of scope.
- Bauer, *Creating the Atmospheric World of Red Dead Redemption 2* (SIGGRAPH 2019 Advances, PPTX
  slides and notes): two cloud layers in one weather map, a per-weather height LUT for cloud
  types, a back-scatter floor on the phase function so clouds facing away from the sun are not
  grey (`max(phase, k)`), and a cheap high cirrus layer at ~8 km as a single 2D lookup with the
  same lighting model.

## Cloud types (envelope model)

The low layer is one volumetric shell from the weather's base altitude to its **ceiling**
(`cloud_top_altitude`, up to ~11.5 km in thunderstorms). How tall each column grows is set by the
weather map, not by the shell:

- **Type (weather map G)** varies across the sky around the weather's dominant `cloud_type`
  (FBM ± 0.35 × `type_variety`). Large "tower cells" push it up locally in convective weather, so a
  fair sky mixes stratocumulus, cumulus and the odd congestus, and a thunderhead sky gets isolated
  cumulonimbus.
- **Type → height** (`CloudStyleProfile`): stratus 250 m, stratocumulus 600 m, cumulus 1.6 km,
  congestus 4.8 km, cumulonimbus the full layer. The thicknesses are in metres, so they do not
  stretch when the ceiling changes.
- **Dome (weather map A)** falls off from each cloud body's core (cells ~2.5 km across), and a column
  reaches 30–100 % of its type height. Clouds therefore round over instead of being extruded
  footprints.
- **Profile:** short base ramp, full body, then a taper over the top 25 % (stratiform) to 60 %
  (convective) of the column. An earlier `pow(1 − h, 1.25)` top let the noise threshold cut every
  column off at about half height. That was found with a side-on view and a cloud-top altitude
  debug view, and it is why the first slice looked flat.
- **Anvil:** in the top 28 % of the layer, a 128² anvil mask (`cloud_anvil.glsl`, a 17-tap disc
  of the weather map's type channel at 1.8 and 3.4 km radius) says how much cumulonimbus is nearby
  and grows a flat sheet well past the tower footprint (`anvil_spread`). The Nubis coverage power on
  its own made no visible difference, because it cannot widen a cloud past its own column.
  Verified with an isolated A/B in the cloud-surface altitude view: with `anvil_spread` 0.6 a sheet
  appears at ~10 km, and with 0 it is gone.
- The anvil still uses the billowy noise, so it reads lumpy rather than as a smooth sheet.
- **Density:** `pow(saturate(noise − (1 − profile)), surface_sharpness = 0.35)`, with wispy
  Perlin-Worley shape and inverted detail at the base and billowy Worley shape and detail above.
- **Lighting additions:** light-march steps in absolute metres (35 m growing, then a 1.4 km
  cone-tail sample) so billow-scale self-shadowing stays crisp in a 10 km layer. A back-scatter
  phase floor (`back_scatter_floor`). Crease/core ambient occlusion,
  `pow(1 − profile, 0.5) × mix(0.3, 1, e^(−0.12·τ_sun))` (`crease_darkening`).
- **Seeping light** (`seeping_light`): the octaves fade exponentially, so the underside of a thick deck went nearly
  black. Light scattered very many times falls off with one over the optical depth instead (diffusion, two-stream
  approximation), which is a floor under the octaves: `seeping_light × max(sun height, 0.15) / (1 + 0.11·τ_sun)`.
  0.05 suits the demo; around 0.14 an overcast sky is bright, but clouds seen from above lose their shading.
- **Upper layers** (`upper_layer()` in `cloud_trace.glsl`) are lit 2D slabs on their own shells,
  composited **inside the march** at the step where the ray crosses each slab. The volume now
  spans their altitudes, so "camera above the slab" cannot decide the order. That first version
  drew altocumulus crisply over a whiteout when the camera was inside a storm tower at 7 km. They are one intersection and 3–5 texture reads each:
  - Altocumulus/altostratus (`alto_coverage`, 5.2 km): rounded cells inside large patches, merging
    into a sheet as coverage rises.
  - Cirrus (`cirrus_coverage`, 9.5 km): domain-warped streaks stretched along the mean wind and
    advected with the provider's mean wind at their altitudes. The streak direction eases toward
    the upper wind with a ~90 s time constant, so a wind change swings the deck slowly instead of
    snapping it.

Weather presets now carry `alto_coverage` and `cirrus_coverage` and much higher ceilings. A new
**Thunderheads** preset (F7) is fair cumulus with a few cumulonimbus growing into anvils.

## Sunset

![The same clouds from 17:42 to 18:12](sunset.jpg)

With `atmosphere_sunlight = 1` the light on a cloud is worked out from the air between it and the sun, for every sample
of the march: Rayleigh scattering, haze (scaled by the weather) and ozone, with the clear-air coefficients of
Hillaire 2020 and Schüler's approximation of the air mass over a curved planet. Low clouds turn gold, then red, then
fall into the shadow of the ground, while altocumulus and cirrus are still lit.

- Set `noon_sun_energy` to what the sun light has at noon; the light's own colour and energy are then not used for the
  clouds. The default is 0, which takes the light as it is.
- The air mass is within 15% of a numeric integration from the zenith to 2° below the horizon, at altitudes from 0 to
  9.5 km. The error is largest at the horizon end.
- It costs 0.07 ms in the first demo view at noon (2.99 against 3.06 ms GPU).
- Sky light on the clouds still comes from the simple `auto_ambient` colours, and the demo's sky is a plain gradient,
  so the sky itself gets dark sooner than it should.

## Pipeline (one `CompositorEffect`, `POST_SKY`)

1. **Noise (once):** 128³ Perlin-Worley + Worley FBM shape texture, 64³ Worley FBM detail texture (octaves ≈225/112/56 m), each channel stretched to ~[0, 1].
2. **Weather map (per frame, 512²):** coverage / local type / density / dome field, tiling over a configurable
   extent, generated from FBM and the blended weather values; scrolled by integrated wind.
   Then a 128² **anvil mask** (cumulonimbus within ~1.8 / 3.4 km), built from it by `cloud_anvil.glsl`.
3. **Shadow map (per frame, 512² over 40 km):** sun-ray transmittance from the cloud-base plane (16 steps; with 10 km storm layers this
   is coarse, and ground-shadow crawl under drift was not separately checked),
   centred on the camera, texel-snapped, faded toward its border.
4. **Trace (half resolution per axis, or full resolution on Ultra):** spherical-shell intersection, distance-adaptive steps,
   cheap-sample empty-space skipping, 6+1 cone light samples, octave multiple scattering, dual-lobe
   HG phase, height-graded ambient, aerial perspective. Rotating 2×2 sub-pixel jitter plus
   interleaved-gradient start offset.
5. **Temporal (trace resolution):** reprojection with the transmittance-weighted cloud depth,
   neighbourhood clamp, history blend. History is stored at trace resolution, so this **denoises
   but does not recover full-res detail**: the rotating 2×2 jitter only changes which sub-pixel each
   trace texel samples. Low and Medium use this half-res path. **High and Ultra trace every pixel**
   (since the cloud-types pass: the half-res path visibly blurred the billow detail).
6. **Composite (full res):** depth-aware 4-tap upsample, cloud over scene, cloud shadows on opaque
   pixels, optional ink outline.

## Files

```text
experiments/volumetric_clouds/
├── system/
│   ├── volumetric_clouds.gd          # VolumetricClouds node: weather/wind/sun gathering, attaches the effect
│   ├── volumetric_clouds_effect.gd   # VolumetricCloudsEffect (CompositorEffect): GPU resources + 6 passes
│   ├── cloud_style_profile.gd        # CloudStyleProfile: shape, light, stylize, quality (4 presets, 4 tiers)
│   └── shaders/
│       ├── cloud_params.glslinc      # shared UBO + shell math (included by every kernel)
│       ├── cloud_common.glslinc      # density model + phase helpers (trace and shadow)
│       ├── cloud_noise_gen.glsl, cloud_weather.glsl, cloud_anvil.glsl, cloud_shadow.glsl,
│       └── cloud_trace.glsl, cloud_temporal.glsl, cloud_composite.glsl
└── demo/
    ├── volumetric_clouds_demo.tscn   # 30 km terrain with a massif that reaches the cloud base
    └── cloud_demo_controller.gd
```

## Integration

```gdscript
# Needs a WorldEnvironment and a DirectionalLight3D somewhere in the tree.
var clouds := VolumetricClouds.new()
clouds.style = CloudStyleProfile.from_preset(CloudStyleProfile.Preset.REALISTIC)
add_child(clouds)
# Optional: a WeatherSystem (experiments/weather) drives coverage, genus, altitudes and wind.
```

Copy `system/` anywhere (e.g. `res://addons/clouds/`); shaders load relative to the scripts.
Without a weather or wind provider, the node's exported Weather/Wind values are used.

**Lightning:** a node in the group `"lightning_provider"` with `get_cloud_flash() -> Vector4` (xyz world position,
w strength) lights the clouds from inside during the march. `LightningStorm` in `experiments/weather_fx/` is one.
With no such node, or strength 0, the term is skipped.

**Stylizing:** every knob is on `CloudStyleProfile`. `stylize` (0–1) cross-fades the physical
lighting into a banded ramp (`light_bands`, `band_softness`) mapped onto `shadow_tint`,
`lit_tint` and `rim_color`. `edge_hardness` turns wispy falloff into crisp silhouettes, and
`outline_strength` adds an ink line on silhouettes. Presets: Realistic, Soft Painterly, Cel Shaded, Ink Outline.

## Demo controls

RMB + mouse look, WASD fly, Q/E down/up, Shift ×10, Ctrl ×0.1, wheel = base speed.
1–6 views (ground, under the base, inside, above, peak in the clouds, high wide).
F1–F7 weather (Clear, Fair Cumulus, Partly Cloudy, Overcast, Rain, Storm, Thunderheads; 12 s blends),
Y style, G quality, U debug view (step count, world-space weather map, depth/segment bands,
direct light only, ambient only, cloud-surface altitude). Variable-rate tracing is switched off
in debug views (step-count views would otherwise mix two rates);
T / Shift+T time of day, P pause drift, H panel.

## Bugs found during verification (kept here because they are easy to reintroduce)

- **Double depth correction.** In 4.8, `RenderSceneDataRD.get_cam_projection()` already returns the
  device projection (y flipped, reversed Z in [0, 1]). Pre-multiplying
  `Projection.create_depth_correction(true)` made every scene distance tiny, so clouds vanished
  over terrain and only appeared against the sky. Verified by printing the matrix.
- **Undefined negative `%` in GLSL.** `((c % p) + p) % p` is undefined for negative `c`; Worley
  cell lookups at offset −1 broke tiling and drew straight seams in the sky along world x=0 / z=0.
  Use `(c + p * 1024) % p`. Found by reading the weather map back and comparing opposite edges.
- **Octave frequency vs wrap period.** Every tiling-noise octave must sample at exactly its wrap
  period (e.g. `uv * 3` with period 3), not `p * 0.5` with period `7 / 2`.
- **Noise contrast.** Raw Perlin-Worley measured 0.63–0.84 (5th–95th percentile), so any
  coverage threshold filled the sky. The generator now stretches every channel to about [0, 1], and the
  base shape is `0.65·PW + 0.35·WorleyFBM`. The measured filled fraction then tracks coverage
  (0.34 → 0.26, 0.5 → 0.52, 0.7 → 0.83).
- **Extruded footprints.** A weather map whose coverage saturates to 1 inside blobs produces
  prism-shaped clouds (flat tops, vertical walls). Local coverage is now a soft field
  (`C ± 0.4`) that only sets the 3D noise threshold.
- **Shadows of clouds that are not there.** The shadow map used the cheap density, which leaves out the erosion by
  detail noise, so shadows were much larger than the clouds. Measured in another project at noon with coverage 0.34, the
  sun reached 34% of the ground instead of 49%. It uses the full density now, for about 0.1 ms.
- **Stale shaders after a change to a `.glslinc`.** Godot does not import the `.glsl` files that include it again. If
  bindings changed, they fail with "All the shader bindings for the given set must be covered". Reimport every `.glsl` file.
- **Offset wrapping.** Wind offsets accumulate in 64-bit GDScript floats and are wrapped per texture
  at that texture's own tile size, so nothing pops when an offset wraps. `Vector2` is 32-bit, so it
  is not used for the accumulators.

## Measured performance

RTX 5070, Linux, Godot 4.8 Forward+, 1920×1080 internal, vsync off. Mean of 90 frames after 50
warm-up frames. GPU time from `RenderingServer.viewport_get_measured_render_time_gpu`; wall-clock
frame time agreed within 0.05 ms. Total frame GPU ms; "Off" = the same view with the effect
disabled. Measured after the cloud-types pass (High is now a full-res trace).

| Weather / view | Off | Low | Medium | High | Ultra |
| :--- | :---: | :---: | :---: | :---: | :---: |
| Fair, 1 ground | 0.92 | 1.46 | 1.57 | 2.99 | 3.91 |
| Fair, 3 inside | 0.96 | 1.30 | 1.35 | 2.41 | 3.34 |
| Fair, 4 above (4.3 km) | 0.97 | 1.71 | 1.88 | 4.56 | 6.34 |
| Fair, 6 high wide (7.5 km) | 1.38 | 2.04 | 2.14 | 3.96 | 5.00 |
| Storm, 1 ground | 0.92 | 1.38 | 1.46 | 2.59 | 3.40 |
| Storm, 3 inside | 0.96 | 1.22 | 1.29 | 1.81 | 2.22 |
| Storm, 4 above | 0.97 | 1.59 | 1.73 | 3.96 | 6.34 |
| Storm, 6 high wide | 1.37 | 2.15 | 2.23 | 4.86 | 6.60 |
| Thunderheads, 1 ground | 0.94 | 1.51 | 1.58 | 2.85 | 3.72 |
| Thunderheads, 3 inside | 0.96 | 1.27 | 1.34 | 2.31 | 3.09 |
| Thunderheads, 4 above | 0.97 | 1.70 | 1.92 | 4.56 | 6.47 |
| Thunderheads, 6 high wide | 1.37 | 2.05 | 2.50 | 4.89 | 6.66 |
| Overcast, 1 ground | 0.95 | 1.32 | 1.33 | 2.14 | 2.69 |
| Overcast, 4 above | 0.98 | 1.37 | 1.40 | 2.22 | 2.54 |

So the clouds now cost **≈0.3–1.1 ms at Low/Medium** (half-res trace), **≈0.9–3.6 ms at High**
and **≈1.3–5.5 ms at Ultra** at 1080p on this GPU. The worst cases look down on, or across, the
10 km-thick convective layer from above. The first slice cost 0.25–0.5 ms at High because High was
half-res, the layer was 1.7 km thick and the light march was shorter. Medium is the budget tier;
High is for "the clouds are the show".

**Anvil cost (A/B, High, `anvil_spread` 0.6 vs 0):** Storm from 7.5 km 5.18 vs 4.01 ms; Thunderheads
from 7.5 km 5.22 vs 4.47 ms; from the ground ≤ 0.05 ms. The first version sampled a 10-tap weather
ring per density sample. It measured the same as the precomputed 128² anvil mask (`cloud_anvil.glsl`)
that replaced it, so the cost is marching and lighting the anvil volume itself, not the lookups.

**Variable-rate trace (`reduced_rate_cone_up_deg`, default 40°; `reduced_rate_cone_down_deg`,
default off).** Rays within the cone of straight up (or down) are traced one frame in four,
rotating through each 2×2 block of trace texels. The temporal pass fills the skipped texels from
the block's traced texel and accumulates them over four frames, so that region runs at a quarter
rate while the horizon, where players actually look, keeps the full rate.
- **First version wasted its savings.** It skipped per thread, so every 8×8 wave still had busy
  threads and cost the same (0.1–0.6 ms saved).
- **Workgroup-coherent version.** A reduced 16×16 tile is handled by one of its four workgroups,
  which traces the active texel of every 2×2 block; the other three exit at once. The tile decision
  uses the tile-centre ray, so tiles change mode as one block.
- **Measured (High / Ultra GPU ms, cone off → 40°):**
  - Looking straight up from the ground: Fair 3.23 → 2.34 / 4.65 → 3.21; Thunderheads
    3.76 → 2.71 / 5.37 → 3.43.
  - A 50° tilt or a high horizontal view: no change (≤ 0.1 ms), as expected, since those rays are
    outside the cone.
  - It caps the cost of looking up rather than the worst case, which is high-altitude views
    across the convective layer.
- **Looks:** straight up, cone on and off look the same at the default 12% history blend. Panning
  across the cone edge showed no tile seams in the captures. Fast motion inside the cone converges
  over ~4 frames instead of 1.
- **On the reference:** the published decks describe a *depth* split instead (Nubis³:
  lower resolution near the camera, higher far away; 4 ms → 2.1 ms in their example), not a
  zenith cone. The cone here is our own design, following the observation that players rarely
  look straight up.

**Light-march LOD (`light_lod_distance`, default 15 km):** samples beyond it use half the light
steps. Measured savings are small (0.05–0.15 ms at High/Ultra, within noise in some views),
because distant samples are a minority of the work.

**Medium vs High (looked at, not measured):** at the same view, High's billow edges are visibly
crisper; Medium is softer. A cheaper route to most of that sharpness is a full-res temporal
history (reconstruct full res from the jittered half-res traces) instead of a full-res trace.
That is not implemented.

**Temporal stability (measured):** static camera, drift paused, view 1. The mean absolute change
between consecutive frames is 0.04–0.09 of 255. About 50 pixels per frame (0.005%) change by more
than 8/255, all along the terrain/sky silhouette, where the depth-aware upsample switches between
cloud and terrain. Re-measured after the cloud-types pass at High (full-res): 0.09–0.14 of 255,
with 12–28 pixels per frame above 8/255.

**Motion after the cloud-types pass (measured, 1280×720, per-frame mean change of a 160×90
downscale):**
- 100× wind time-lapse, 1500 frames from the ground, looking up through the low layer and both
  upper layers:
  - Thunderheads: median 1.13, max 2.47, no frame above 3× the
    median.
  - Storm: median 0.73, max 2.86; a cluster of ~2.8 frames while a dark cell crossed the view, not
    isolated one-frame jumps.
- Fair → Storm 12 s blend: median 0.11, max 0.29, no spikes.
- Wrap seams: the upper layers have their own 64-bit offsets, wrapped at common multiples of every
  noise period they sample (altocumulus 720 km; cirrus 180 km along its streaks and 8 190 km
  across). Rendering at offset 0 and at period − 1 cm gave the same image as frame noise (mean
  0.17/255). A control at a non-multiple offset changed it by a mean of 3.4/255.
- Flying at 180 m/s (Medium) through cloud: one two-frame change of ~16/255 when the camera enters
  a cloud, which is what crossing a cloud edge at that speed looks like. Reprojection itself
  showed no streaking in this run, but that is not an exhaustive test. In a 100× wind time-lapse, frame-to-frame differences stayed in a narrow band
(mean 0.91, max 1.28) across about four detail-noise wraps: no popping.

**Weather blending (observed):** Fair → Storm over the default 12 s, from the ground and from
9.5 km. Coverage grows and merges and the base lowers, with no pops.

## Honest visual assessment

- **Improved by the cloud-types pass:** cumulus now have real height (domes up to ~1.6 km,
  congestus to ~5 km), defined billowy surfaces with darker creases, and sit in a sky with
  altocumulus patches and cirrus. Thunderheads rise to ~10 km, and the anvil spreads into a sheet.
- **Rain**: a dark low deck, with occasional sunlit towers seen through holes in the thin
  stratocumulus. That is plausible, but a bright puff under a grey sky can look odd.
- **Storm** is a mature system: a dark low ceiling from below and a near-continuous anvil deck
  from above. That is plausible, but individual towers are best seen in Thunderheads.
- **Towers have steep, pillar-like sides** below the cauliflower tops. Real towering cumulus do,
  but there is no horizontal widening with height except the anvil.
- **Cirrus** reads as feathered streaks, also near the zenith since its domain warp became wider and weaker (it
  showed as marbled swirls before). The upper layers are 2D, so they do not cast or receive shadows and ignore the
  stylized branch.
- **Grey band at the horizon** from high altitude, where the trace reaches its maximum distance
  and haze takes over. This predates the cloud-types pass.
- Edges are billowy but lack film-quality fine wisps (64³ detail, finest octave ~56 m).
- At sunset, backlit edges get strong silver-lining rims.
- Stylized presets now darken creases in their shadow band, but Cel Shaded and Ink Outline still
  read mostly as bright flat shapes under a big cumulus sky; Ink Outline is close to a white cutout.

## Godot 4.8 limitations and trade-offs (honest list)

- **Compositor-only clouds.** Godot has no engine cloud system, so clouds live in a compositor
  pass. They are *not* seen by the sky radiance/irradiance cubemap, reflection probes, SSR, or
  Godot's volumetric fog. Ambient light on the scene does not dim under overcast skies unless the
  weather module also lowers sun/ambient energy (the demo does this).
- **Transparent sorting.** Clouds composite after opaque + sky and before transparents. Transparent
  surfaces (water, alpha-hashed hair is opaque so unaffected) draw on top of clouds. That is correct
  from the ground, but wrong when a transparent surface is *behind* a cloud (e.g. looking down at
  the sea through a cloud from above). Acceptable for this slice.
- **Cloud shadows are a screen-space multiply** on the already-lit opaque colour. Godot gives no
  hook into the directional light's shadow term, so the multiply also darkens some indirect light.
  Strength is exposed.
- **Procedural shape model (2.5D).** Clouds are noise-eroded density inside a weather-mapped shell,
  not authored voxel clouds; individual hero clouds cannot be sculpted yet.
- **No Mie phase LUT:** dual-lobe Henyey-Greenstein, so no fogbow / glory.

## Future work

- Voxel hero clouds with SDF-accelerated marching (Nubis³ direction).
- Feed a low-res cloud cubemap into the sky so reflections and ambient see the clouds.
- Light shafts using the shadow map, rain shafts from precipitation.
- Upper layers that cast shadows onto the low layer and the ground, and use the stylized branch.
- Widening with height for towers (a "mushroom" coverage term below the anvil).
- Distance-based step growth tuned for 10 km layers, to bring Storm-from-above at High under 3 ms.
- The depth-split resolution from Nubis³ (lower resolution near the camera), which targets the
  expensive in-cloud and close views that the zenith cone does not touch.
