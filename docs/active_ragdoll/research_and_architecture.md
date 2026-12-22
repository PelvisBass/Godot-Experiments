# Active ragdoll: research and architecture

## Where the idea comes from

*Backbreaker* (NaturalMotion, 2010) and several Rockstar games used NaturalMotion's Euphoria: characters that are
simulated and act, instead of playing a reaction clip. Its internals are not public. This experiment aims at the same
**visible behaviour** with published methods and contains no code, data or assets from those products.

| Source | Used for |
| :--- | :--- |
| Yin, Loken, van de Panne, [SIMBICON](https://www.cs.ubc.ca/~van/papers/2007-siggraph-simbicon.pdf), SIGGRAPH 2007 | Trunk controlled in the world frame with the stance hip taking the reaction; order of magnitude of the gains |
| Kenwright, [Watch Your Step](https://arxiv.org/abs/2210.14730) (abstract only) | Inverted pendulum with ankle feedback as a cheap base for stepping |
| [Push recovery with capture points](https://arxiv.org/abs/1710.10598) (search summary only) | Stepping to the capture point when the feet cannot hold it |
| Community documentation of the behaviours scripts can call in those games | A list of what to cover: brace, stagger, hold a wound, grab |
| Jolt's `SixDOFConstraint` and Godot's Jolt joint source | How drives, limits and torque limits really behave |

## Parts

```text
ActiveRagdoll (Node3D)            bodies, joints, muscles, senses, state
 ├─ ActiveRagdollRig              finds bones, measures the body, shapes, masses, joint limits
 ├─ ActiveRagdollPoseModifier     animated pose in, simulated pose out
 ├─ ActiveRagdollBalance          standing, stepping, arms
 ├─ ActiveRagdollGuide            walking and running with help
 └─ ActiveRagdollReactions        hits, wounds, gripping, falling, lying, rising
ActiveRagdollProfile (Resource)   every tunable value
ActiveRagdollSupport (Node3D)     a line that hands can hold
```

```text
STANDING ⇄ GUIDED        guided movement ends on contact, a trip, an edge or a hit
    ↓          ↑
FALLING → DOWN → RISING → STANDING        LIMP: muscles off
```

Each physics tick: the skeleton modifier reads the animated pose, the current state sets a target and a strength for
every joint, Jolt solves, and the modifier writes the bodies back to the skeleton.

## Muscles

Every joint is a 6DOF joint with its position locked, angular limits, and an angular spring that aims at a target
rotation. The spring's torque limit is the strength of the muscle.

Extra torque, such as holding up an arm or pushing with a leg, is not applied to the bodies. It is added by shifting
the spring's target by `torque / stiffness`. Pose and effort then share one limit, and an overloaded joint gives way.

## Balance

The **capture point** is where the body would come to rest as an inverted pendulum: `ξ = c + v / ω`, with
`ω = √(g / h)`, from the centre of mass `c`, its velocity `v` and its height `h`.

- **Inside the feet:** the centre of pressure is moved past the capture point, which pushes the body back. The force
  this needs is turned into joint torques down the supporting leg or legs (virtual model control).
- **Near the edge or outside:** take a step. The capture point is predicted for the moment of landing. Each foot is
  scored by how far its reachable spot misses that point, how far the point will have moved, and how far the foot must
  travel; the cheaper one swings along a two-bone IK path. An injured leg is trusted less with the weight.
- **Trunk:** held upright in the world, with the reaction taken by the standing hips.
- **Arms:** follow the animation when calm, spread and windmill in trouble.
- **Falling:** begins when the trunk leans past `give_up_tilt` or the hips drop. The arms reach for the ground
  where the body will land; going backwards, the head tucks in.

## Reactions

A hit removes strength from the joints near it, which recovers over about a second, so a shot leg buckles without a
special animation. A wound also brings the free hand to it. When balance is failing, a hand in reach of an
`ActiveRagdollSupport` takes hold with a force-limited spring and slips off under too much load.

## Findings about Godot 4.8 with Jolt

- `generic_6dof_joint_set_angular_target_rotation` takes the rotation of the child in the parent's frame, unchanged.
- Angular **limits** use the opposite sign to rotations: set lower to `-max` and upper to `-min`.
- Joints created through `PhysicsServer3D` leave the position **free** until the linear limits are switched on with
  0 and 0.
- The drive's torque limit holds: a joint limited to 20 N m carried 15 N m and gave way at 25 N m.
- Damping delays a moving target by `damping / stiffness` seconds. Swinging legs are aimed that much ahead.
- Contact impulses were much too small to detect a foot landing; the contact count works.
- Iterating nested constant `PackedStringArray`s crashed the engine, so bone names are stored as text.

## What the tests changed

| Change | Result |
| :--- | :--- |
| Prototype, 40 shoves: no controller / no gravity compensation / no stepping / complete | 1 / 0 / 18 / 28 stayed up |
| Automated search, 126 settings | none beat the defaults on new random seeds |
| Sinking the hips during a catching step | survival fell to 72 %, removed |
| Lifting by the shoulders while the trunk hangs down | on stairs, bodies no longer got stuck head-down |
