# Strand hair: open issues

- [ ] Curly is the weakest style: the coils are visible up close, but from further away it reads as a rough
      surface and lacks volume.
- [ ] Putting on headwear, or changing the hair below it, lays the hair out on the main thread and stalls for
      60-210 ms. Changing the base head in the demo still generates there too.
- [ ] Collision fields are rigid: a neck that bends needs one field per bone (not tried yet), and deforming skin is
      not followed.
- [ ] Tied styles: between the scalp and the hair tie, guides run up to 12 mm below the skin between two points. The
      shader hides it.
- [ ] Hair on a moving hand still cuts into it for moments (0.17 % of points, up to 14 mm), and single locks can loop
      around it before they slide off.
- [ ] The rake gesture of the demo hand glides over the hair and hardly lifts it.
- [ ] The push-out of drawn strands costs about 0.8 ms with 15 heads near the camera.
- [ ] Heads without a density grid (far away, or beyond the closest 8) take wind shielding from the hair at rest, so
      in a head whip, where the hair leaves that shape, they still move differently from heads with a grid.
- [ ] With gravity, drag, volume and colliders all switched off, hair keeps wobbling slightly.
- [ ] Hair passing over the shoulder of the demo bust can hang past its cut edge.
- [ ] Buzz cuts: where the hair points at the camera the scalp shows a little grey between the strands.
- [ ] Beards: a few single hairs stand off beside the ear.
- [ ] Beards: during a head whip 1.6-2.4 % of the control points are up to 5 mm inside the skin, below a full-face
      helmet 8 %, up to 7 mm. The shader pushes the drawn strands out.
- [ ] Short cuts: a light spot at the crown whorl. Handlebar moustache: the tips look dusty. Mutton chops and the long
      beard: the skin tint reaches the lips.
- [ ] Hair pressed flat beside a tight hat lets the tip of the ear show through.
- [ ] Headwear is measured from the middle of the head, so a shape that folds back over itself counts as one thick
      layer.
- [ ] Headwear is not a collider in the solver: hair swinging against a wide brim is corrected when drawn only. It cannot be pulled off or pushed around while the hair reacts.
- [ ] Cel shading on short realistic cuts gives a frosty highlight. It is meant for the stylised styles.
- [ ] Exporting a project with this module has not been tested (no export templates on the development machine).
