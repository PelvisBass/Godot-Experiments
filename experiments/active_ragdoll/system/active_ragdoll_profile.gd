class_name ActiveRagdollProfile
extends Resource
## Everything that can be tuned on an ActiveRagdoll. Defaults were found by an automated search, see docs.

@export_group("Body")
@export_range(30.0, 160.0) var mass: float = 75.0
## Multiplies every joint's strength: 1 is an athletic adult, 0.5 a weak or tired one.
@export_range(0.1, 3.0) var strength: float = 1.0
@export_range(0.1, 2.0) var stiffness: float = 1.0
## Joint damping as a fraction of stiffness, in seconds.
@export_range(0.02, 0.2) var damping: float = 0.086
@export_range(0.02, 0.2) var swing_damping: float = 0.036
@export var foot_friction: float = 0.9
@export var body_friction: float = 0.6
@export_flags_3d_physics var collision_layer: int = 1
@export_flags_3d_physics var collision_mask: int = 1

@export_group("Balance")
## How strongly the centre of pressure leads the capture point.
@export var capture_gain: float = 1.0
@export var trunk_stiffness: float = 503.0
@export var trunk_damping: float = 110.0
## 0: the spine only holds its pose. 1: it corrects toward upright in the world.
@export_range(0.0, 1.0) var spine_upright: float = 0.1
@export var arms_help_balance: bool = true

@export_group("Stepping")
@export var step_time: float = 0.258
@export var step_reach: float = 0.758
@export var step_lift: float = 0.122
@export var step_overshoot: float = 0.0
@export var cost_residual: float = 1.466
@export var cost_growth: float = 0.572
@export var cost_travel: float = 0.383

@export_group("Falling and rising")
## Trunk tilt in radians at which balancing is given up.
@export var give_up_tilt: float = 1.05
@export var brace: bool = true
@export var get_up: bool = true
@export var down_time: float = 1.6
## Largest helper force while getting up, as a share of body weight. 0 leaves it to the muscles alone.
@export_range(0.0, 1.5) var rise_assist: float = 0.9

@export_group("Guided movement")
## Largest helper force in newtons that keeps a running body on its animation. Zero at the moment of contact.
@export var guide_force: float = 1500.0
@export var guide_torque: float = 500.0
## Relative speed in m/s of a contact that ends guided movement.
@export var release_speed: float = 1.2

@export_group("Reactions")
## Impulse in N s that takes all the strength out of the joint it hits.
@export var stun_impulse: float = 14.0
@export var stun_recovery: float = 0.9
@export var clutch_wounds: bool = true
@export var clutch_time: float = 3.5
@export var grab_supports: bool = true
@export var grab_reach: float = 0.85
@export var grip_force: float = 450.0
