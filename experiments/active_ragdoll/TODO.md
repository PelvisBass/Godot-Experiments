# Active ragdoll: open issues

- [ ] Getting up needs outside help (`rise_assist`). With 0, none of 30 got up. It needs a planned sequence: roll over, kneel, stand.
- [ ] Getting up on stairs takes two attempts on average, and one fall in 30 was still down after 30 s, with a leg caught in the railing.
- [ ] Balance fails at 60 physics ticks per second.
- [ ] At 120 ticks, 80 N s to the chest still knocks over about one in three.
- [ ] Guided walking has no foot placement, so it cannot climb stairs or follow slopes properly.
- [ ] A trapped foot can pull its joint open for a moment: 23 cm once in eight one-minute runs of the street, usually under 7 cm. The drawn skeleton hides it; the collision shape does not.
- [ ] The elbow limit is tighter than the jog and sprint clips want (up to 0.9 rad).
- [ ] Only one skeleton has been tested.
- [ ] Balance torques and stepping are GDScript. Large crowds would gain from C++ or from simpler control at a distance.
- [ ] Next showcase: football-style tackles between two or more simulated characters.
