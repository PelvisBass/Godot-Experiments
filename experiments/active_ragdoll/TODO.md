# Active ragdoll: open issues

- [ ] Getting up needs outside help (`rise_assist`). With 0, none of 30 got up. It needs a planned sequence: roll over, kneel, stand.
- [ ] Getting up on stairs takes two attempts on average, and one fall in 30 was still down after 30 s, with a leg caught in the railing.
- [ ] The demo runs with the default of 10 solver steps, because the setting counts for the whole repository. 40 steps make
      balance work at 60 ticks and steadier at 120 (numbers in the overview).
- [ ] At 120 ticks and 10 solver steps, 80 N s to the chest still knocks over about one in three.
- [ ] Guided walking has no foot placement, so it cannot climb stairs or follow slopes properly.
- [ ] A trapped foot can pull its joint open for a moment, up to about 20 cm. The drawn skeleton hides it; the collision shape does not.
- [ ] In guided jogging and sprinting the arms trail the clip by 17-25 degrees, summed over all joints. Aiming ahead of
      the clip gains 2-4 degrees, but made the jogger of the demo fall 30 % more often, so it was dropped.
- [ ] Clips turn the hand by up to 1.7 rad at the wrist, which allows 0.45. The forearm should take that turn.
- [ ] Only one skeleton has been tested.
- [ ] Balance torques and stepping are GDScript. Large crowds would gain from C++ or from simpler control at a distance.
- [ ] Next showcase: football-style tackles between two or more simulated characters.
