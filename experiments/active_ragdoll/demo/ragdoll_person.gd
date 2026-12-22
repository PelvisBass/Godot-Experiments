class_name RagdollPerson
extends Node3D
## Demo character: a mannequin, its animations and an ActiveRagdoll. Can stand around or follow a closed route.

const MODEL: String = "assets/universal_mannequin.glb"
## Ground speed in m/s that each clip was animated for.
const CLIPS: Dictionary = {"Walk": 1.05, "Jog_Fwd": 3.0, "Sprint": 5.6}

var ragdoll: ActiveRagdoll
var profile: ActiveRagdollProfile
var route: PackedVector3Array = []
var speed: float = 0.0
var tint: Color = Color(0.9, 0.62, 0.2)
var idle_clip: String = "Idle"
## Steered directly by the visitor instead of following a route.
var steer: Vector3 = Vector3.ZERO
var steered: bool = false

var _player: AnimationPlayer
var _model: Node3D
var _next: int = 0
var _pause: float = 0.6
var _going: bool = false

func _ready() -> void:
	var folder: String = (get_script() as Script).resource_path.get_base_dir()
	_model = (load(folder.path_join(MODEL)) as PackedScene).instantiate() as Node3D
	add_child(_model)
	_player = _model.find_children("*", "AnimationPlayer", true, false)[0] as AnimationPlayer
	_player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_PHYSICS
	_player.playback_default_blend_time = 0.25
	_player.play(idle_clip); _player.advance(0.0); _player.seek(randf() * 2.0, true)
	for node: Node in _model.find_children("*", "MeshInstance3D", true, false):
		var mesh: MeshInstance3D = node as MeshInstance3D
		for s: int in mesh.get_surface_override_material_count():
			var m := StandardMaterial3D.new(); m.roughness = 0.62
			m.albedo_color = tint if s == 0 else tint.darkened(0.72)
			mesh.set_surface_override_material(s, m)
	ragdoll = ActiveRagdoll.new(); ragdoll.profile = profile if profile != null else ActiveRagdollProfile.new()
	add_child(ragdoll)
	ragdoll.skeleton = _model.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	ragdoll.setup()
	ragdoll.follow_root = ragdoll.get_path_to(_model)
	if not route.is_empty(): _next = 1 % route.size()

func _physics_process(delta: float) -> void:
	if not ragdoll.built: return
	var guided: bool = ragdoll.state == ActiveRagdoll.State.GUIDED
	if _going and not guided: # something interrupted the walk
		_going = false; _pause = 1.4
		_player.play(idle_clip)
	var wish: Vector3 = _wish()
	_pause = maxf(0.0, _pause - delta) if ragdoll.state == ActiveRagdoll.State.STANDING and ragdoll.balance.alarm < 0.05 else maxf(_pause, 0.3)
	if wish != Vector3.ZERO and not guided and _pause == 0.0: _going = ragdoll.guide.start()
	if not guided: return
	ragdoll.guide.velocity = ragdoll.guide.velocity.move_toward(wish, delta * (6.0 if wish != Vector3.ZERO else 9.0))
	var now: float = ragdoll.guide.velocity.length()
	var clip: String = idle_clip
	if now > 4.3: clip = "Sprint"
	elif now > 1.9: clip = "Jog_Fwd"
	elif now > 0.15: clip = "Walk"
	if _player.current_animation != clip: _player.play(clip)
	_player.speed_scale = clampf(now / float(CLIPS[clip]), 0.5, 1.5) if CLIPS.has(clip) else 1.0

func _wish() -> Vector3:
	if steered: return steer
	if route.size() < 2 or speed <= 0.0: return Vector3.ZERO
	var to: Vector3 = ActiveRagdoll.flat(route[_next] - ragdoll.com)
	if to.length() < 0.5: _next = (_next + 1) % route.size()
	return to.normalized() * speed
