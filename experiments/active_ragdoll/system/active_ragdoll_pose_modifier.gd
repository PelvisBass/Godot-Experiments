class_name ActiveRagdollPoseModifier
extends SkeletonModifier3D
## Takes the animated pose as the goal of the simulation and replaces it with the simulated pose.

var ragdoll: ActiveRagdoll

func _process_modification_with_delta(_delta: float) -> void:
	if not is_instance_valid(ragdoll) or not ragdoll.built: return
	ragdoll.read_pose()
	ragdoll.write_pose()
