# Active ragdoll

A humanoid that is simulated the whole time and keeps itself upright with its own muscles. Push it and it takes
catching steps; push harder and it falls, braces with its hands, lies still for a moment and gets up. It holds a
wound, grabs a railing and is knocked over by whatever really hits it.

![Six moments: a shove, stairs, a roof edge, a car, a crate, a shot in the leg](../images/active_ragdoll.jpg)

Copy `experiments/active_ragdoll/system/` into a Godot 4.8 project that uses **Jolt Physics** at **120 physics ticks
per second**. There are no autoloads and no fixed paths. Set `physics/jolt_physics_3d/simulation/velocity_steps` to 40
in the project settings if you can: balance gets steadier, and 60 ticks are then enough. Jolt reads it at the start only.

- [Research and architecture](research_and_architecture.md): sources, controller, what the engine does and does not do
- [Open issues](../../experiments/active_ragdoll/TODO.md)

## What is real and what is not

| Part | Status |
| :--- | :--- |
| Body | 16 rigid bodies with human mass proportions, joined by Jolt joints with angular limits |
| Muscles | Joint drives with a torque limit per joint. Every pose, step and reach goes through them |
| Balancing, stumbling, falling, bracing, lying | **No outside force.** `helper_force` is zero |
| Reactions to hits | Impulses and contacts from the solver. A hit also weakens the joints near it for a moment |
| Walking and running | The joints follow an animation clip, and a **helper force** on the trunk (at most 1500 N and 500 N m) keeps the body on it. It drops to zero at the moment of contact |
| Getting up | The legs and arms work, but a **helper force** (at most 0.9 of body weight) and a torque (at most about 200 N m) lift the trunk. Without them nobody got up in 30 falls |
| Holding on | The hand is tied to the railing by a spring of at most 450 N and slips off when overloaded; fingers are not simulated |
| Choice of behaviour | Hand-written rules, not machine learning |

`ActiveRagdoll.helper_force` reports the force in newtons for every tick, and the demo shows it.

## Using it

The character needs a `Skeleton3D` with a humanoid rig that faces +Z and an `AnimationPlayer` that updates in the
physics step.

```gdscript
var player: AnimationPlayer = $Model/AnimationPlayer
player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_PHYSICS
player.play("Idle")

var ragdoll := ActiveRagdoll.new()
ragdoll.profile = ActiveRagdollProfile.new()   # share one resource between characters if you like
add_child(ragdoll)
ragdoll.skeleton = $Model/Armature/Skeleton3D
ragdoll.setup()
```

In a scene, set `skeleton_path` on an `ActiveRagdoll` node instead; it then sets itself up.

Bones are found by name: Godot's humanoid profile, Blender's `DEF-` names and the usual game rigs, with or without a
prefix such as `rig:`. If one is missing, `setup()` reports which. Add names to `BONES` in `active_ragdoll_rig.gd`.

| To do this | Use |
| :--- | :--- |
| Hit it | `hit(segment, impulse_in_newton_seconds, world_position, wound)` |
| Find what a ray hit | `body.get_meta(&"active_ragdoll")` and `body.get_meta(&"segment")`; test `has_meta` first |
| Move it | `guide.start()`, set `guide.velocity` each tick and play a matching clip; `guide.release()` stops helping |
| Make something to hold | an `ActiveRagdollSupport` with `from` and `to` along the railing or edge |
| Switch the muscles off | `set_limp(true)` |
| Follow it with a camera | `com` or `follow_root` |
| React in game code | signals `state_changed`, `stepped`, `was_hit` |

Everything tunable is in `ActiveRagdollProfile`. The settings that change the character most:

| Setting | Effect |
| :--- | :--- |
| `strength` | 1 is an athletic adult; lower is weaker, and goes down sooner |
| `give_up_tilt` | How far the trunk leans before the character stops fighting for balance |
| `stun_impulse`, `stun_recovery` | How much a hit takes out of a joint, and for how long |
| `rise_assist` | Cap of the help while getting up. 0 leaves the character on the ground |
| `down_time`, `get_up` | How long it lies there, and whether it rises at all |

## Demo

`experiments/active_ragdoll/demo/street_reactions_demo.tscn`

| Key | Action |
| :--- | :--- |
| `1`–`6` | shove, stairs and railing, roof edge, traffic, hit while jogging, shot in the leg |
| Left / right click | shoot / shove |
| `E` (hold) | grab and drag |
| `F` | throw a crate |
| `Tab` | take over the last character touched: `WASD` run, `Shift` sprint, `Space` dive |
| `T` / `G` | slow motion / balance overlay |
| `J` / `K` | help while getting up / muscles, on and off |
| `R` / `H` | reset / hide the keys |

The overlay shows the support area under the feet, the capture point, the planned step and weakened joints. The demo
sets the physics rate to 120 itself and puts it back when it closes.

## Measurements

Ryzen 5 9600X, RTX 5070, Godot 4.8 stable, December 2026.

**Cost.** Script and physics together, without a window, five seconds after everyone was shoved:

| Characters | Per tick | Per character |
| :---: | :---: | :---: |
| 1 | 0.17 ms | 0.17 ms |
| 10 | 1.01 ms | 0.10 ms |
| 25 | 2.38 ms | 0.10 ms |
| 50 | 4.58 ms | 0.09 ms |

At 120 ticks and 60 frames per second there are two ticks per frame. The street demo, with nine characters, held the
display's 144 fps: 0.94 ms of physics time per frame, of which the ragdoll scripts took 0.60 ms, and 0.72 ms of GPU
time (1804 × 1014 window, from the profiler).

**Staying up.** Shoves to the chest from eight directions, four sets each, 75 kg:

| Physics rate | 40 N s | 60 N s | 80 N s |
| :---: | :---: | :---: | :---: |
| 60 Hz | 5 of 32 | 5 of 32 | 0 of 32 |
| **120 Hz** | 27 of 32 | 29 of 32 | 20 of 32 |
| 240 Hz | 32 of 32 | 31 of 32 | 28 of 32 |

The survivors took 5.4 steps on average. The difference between 40 and 60 N s at 120 Hz is noise.

These are for the engine's default of 10 solver steps. What fails at 60 Hz is the solver, not the balance: too few steps
leave the joints soft. Measured later, same test:

| Physics rate | Solver steps | 40 and 60 N s | 80 N s |
| :---: | :---: | :---: | :---: |
| 60 Hz | 10 | 2 of 64 | - |
| **60 Hz** | **40** | 62 of 64 | 18 of 32 |
| 60 Hz | 60 | 63 of 64 | 19 of 32 |
| 120 Hz | 10 | 58 of 64 | 21 of 32 |
| 120 Hz | 40 | 63 of 64 | 25 of 32 |
| 120 Hz | 60 | - | 28 of 32 |

(The 120 Hz row with 40 steps also had 4 instead of 2 position steps.) At 60 Hz with 40 steps all 59 that fell after
100 and 150 N s got up again. 40 steps cost 0.090 instead of 0.088 ms per tick and character, with 48 standing, so
60 Hz halves the cost per second.

**Getting up.** On flat ground 29 of 29 were up again after shoves of 100 and 150 N s. After falling down the demo's
stairs 29 of 30 were up within 30 seconds, but that took two attempts on average.

**Solver.** In eight one-minute runs of the whole street, the widest joint gap per tick had a median of about 2 mm or
less and stayed under 54 mm in 99.9 % of ticks. The largest was 23 cm, once, in the foot of the person crossing the
road. The drawn skeleton shows at most 1.5 cm of a gap. Nobody got permanently stuck or fell through the ground.
In 24 such runs with 40 solver steps, the worst 0.1 % of ticks started at 11 to 55 mm, against 20 to 75 mm in 36 runs
with 10 steps, and the walker fell once in all, against 17 times. Single large gaps remain, up to 14 cm.

The tools behind these numbers are in `experiments/active_ragdoll/tools/`; each explains its options at the top.

## Limits

- **60 Hz needs more solver steps** than the engine's default of 10; the component warns when they are missing. The
  street demo itself has only been run at 120 Hz.
- Tested with one skeleton. Other proportions are measured from the rig, but have not been tried.
- Strong shoves at 120 Hz still knock over about one in three; a real person would save some of those.
- Guided walking has no foot placement: it follows the clip over flat ground and does not climb stairs.
- Elbows bend about one axis. Clips that bend them sideways, by up to 1.2 rad in the jog and sprint clips, are
  corrected by rolling the upper arm, which keeps the direction of both limbs. A death, a roll and a sword swing in
  the test set still leave the limits.
- While jogging and sprinting, the arms trail the clip by 17 to 25 degrees.
- Characters do not avoid each other or plan ahead, and hands only hold `ActiveRagdollSupport` lines.
- Local only: nothing is synchronised over a network.
