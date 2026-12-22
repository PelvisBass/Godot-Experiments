class_name HairDemoCharacter
extends Node3D
## Realistic Base Character Bust loader (spanning diverse genders & ages) with articulated
## head/torso motion tests, a collider baked from the bust, and spherical cranium map binding.
##
## Base Head Assets (demo/assets/heads/):
##  - female_young_adult.glb (CC0 realistic head sculpt)
##  - male_young_adult.glb   (CC0 realistic head sculpt)
##  - male_mature_scan.glb   (Photogrammetry head scan, CC BY 3.0)
##  - senior_woman.glb       (CC0 mature head sculpt)
##  - youth_teen.glb         (CC0 youth head sculpt)

enum MotionMode {
	IDLE_BREATHE,
	LOOK_AROUND,
	HEAD_WHIP,
	JOG_BOUNCE,
	SPIN_360,
	STILL,
}

const HEAD_IDS: Array[String] = [
	"female_young_adult",
	"male_young_adult",
	"male_mature_scan",
	"senior_woman",
	"youth_teen",
]

const HEAD_LABELS: Array[String] = [
	"Young Woman (25)",
	"Young Man (26)",
	"Mature Man Scan (40s)",
	"Senior Woman (65+)",
	"Youth / Teen (15)",
]

static var _heads_meta: Dictionary = {}
static var _head_scene_cache: Dictionary = {}

var torso_pivot: Node3D
var head_pivot: Node3D
var hair_groom: StrandHairGroom
var facial_groom: StrandHairGroom
var headwear: HairDemoHeadwear
var headwear_kind: HairDemoHeadwear.Kind = HairDemoHeadwear.Kind.NONE
var head_id: String = "female_young_adult"

var motion_mode: MotionMode = MotionMode.IDLE_BREATHE
var motion_phase: float = 0.0
var is_crowd_npc: bool = false
var walk_origin: Vector3 = Vector3.ZERO
var walk_radius: float = 0.0
var walk_speed: float = 0.0

var _base_torso_y: float = 0.0
var _time: float = 0.0
var _body_collider: StrandHairCollider
var _bust_instance: Node3D
var _head_meta: Dictionary = {}


static func _ensure_meta_loaded() -> void:
	if not _heads_meta.is_empty():
		return
	var meta_path := _get_heads_dir() + "heads_meta.json"
	# Loaded as a resource, not through FileAccess, so that it is part of an exported build.
	var json := load(meta_path) as JSON
	if json == null or not json.data is Dictionary:
		push_error("HairDemoCharacter: could not read %s" % meta_path)
		return
	_heads_meta = json.data


static func _get_heads_dir() -> String:
	return (HairDemoCharacter as Script).resource_path.get_base_dir() + "/assets/heads/"


static func _get_body_field(p_head_id: String) -> StrandHairBodyField:
	return load(_get_heads_dir() + p_head_id + "_field.res") as StrandHairBodyField


static func apply_head_fit_to_profile(profile: StrandHairProfile, p_head_id: String) -> void:
	_ensure_meta_loaded()
	if not _heads_meta.has(p_head_id):
		return
	var meta: Dictionary = _heads_meta[p_head_id]
	profile.body_field = _get_body_field(p_head_id)
	var sc: Array = meta.get("scalp_center", [0.0, 0.005, -0.004])
	var sr: Array = meta.get("scalp_radii", [0.080, 0.094, 0.102])
	profile.scalp_center = Vector3(float(sc[0]), float(sc[1]), float(sc[2]))
	profile.scalp_radii = Vector3(float(sr[0]), float(sr[1]), float(sr[2]))
	profile.scalp_map_w = int(meta.get("map_w", 64))
	profile.scalp_map_h = int(meta.get("map_h", 32))
	var raw_map: Array = meta.get("radius_map", [])
	var packed := PackedFloat32Array()
	packed.resize(raw_map.size())
	for i in range(raw_map.size()):
		packed[i] = float(raw_map[i])
	profile.scalp_radius_map = packed

	# Populate lower-face 64x32 surface map & exact anatomical landmarks for facial hair!
	if meta.has("face_center"):
		var fc: Array = meta["face_center"]
		profile.face_center = Vector3(float(fc[0]), float(fc[1]), float(fc[2]))
	profile.face_map_w = int(meta.get("face_map_w", 64))
	profile.face_map_h = int(meta.get("face_map_h", 32))
	var raw_fmap: Array = meta.get("face_radius_map", [])
	var fpacked := PackedFloat32Array()
	fpacked.resize(raw_fmap.size())
	for i in range(raw_fmap.size()):
		fpacked[i] = float(raw_fmap[i])
	profile.face_radius_map = fpacked
	if meta.has("face_landmarks"):
		var lm: Dictionary = meta["face_landmarks"]
		profile.face_nose_base_y = float(lm.get("nose_base_y", -0.062))
		profile.face_lip_top_y = float(lm.get("lip_top_y", -0.072))
		profile.face_mouth_y = float(lm.get("mouth_y", -0.083))
		profile.face_lip_bot_y = float(lm.get("lip_bot_y", -0.094))
		profile.face_chin_y = float(lm.get("chin_y", -0.128))
		profile.face_cheek_top_y = float(lm.get("cheek_top_y", -0.036))
		profile.face_neck_cut_y = float(lm.get("neck_cut_y", -0.140))
		profile.face_mouth_half_w = float(lm.get("mouth_half_w", 0.027))
		profile.face_jaw_back_z = float(lm.get("jaw_back_z", -0.016))


func setup(
	profile: StrandHairProfile,
	p_head_id: String = "female_young_adult",
	stand_color: Color = Color(0.14, 0.16, 0.22),
	p_motion: MotionMode = MotionMode.IDLE_BREATHE,
	p_phase: float = 0.0,
	prepared: StrandHairGenerator.GroomData = null
) -> void:
	_ensure_meta_loaded()
	head_id = p_head_id if _heads_meta.has(p_head_id) else "female_young_adult"
	_head_meta = _heads_meta.get(head_id, {})
	motion_mode = p_motion
	motion_phase = p_phase

	# Fit hair profile flush to this specific realistic head mesh!
	apply_head_fit_to_profile(profile, head_id)

	torso_pivot = Node3D.new()
	torso_pivot.name = "TorsoPivot"
	add_child(torso_pivot)

	head_pivot = Node3D.new()
	head_pivot.name = "HeadPivot"
	head_pivot.position = Vector3(0.0, 1.56, 0.0)
	torso_pivot.add_child(head_pivot)

	# Clean studio pedestal column supporting the realistic mid-chest bust
	var stand_mat := StandardMaterial3D.new()
	stand_mat.albedo_color = stand_color
	stand_mat.roughness = 0.72
	stand_mat.metallic = 0.12
	var col_mi := MeshInstance3D.new()
	col_mi.name = "BustStand"
	var cm := CylinderMesh.new()
	cm.top_radius = 0.045
	cm.bottom_radius = 0.06
	cm.height = 1.24
	cm.radial_segments = 28
	col_mi.mesh = cm
	col_mi.position = Vector3(0.0, 0.62, -0.022)
	col_mi.material_override = stand_mat
	torso_pivot.add_child(col_mi)

	_mount_head_glb(head_id)
	_setup_body_collider()

	hair_groom = StrandHairGroom.new()
	hair_groom.name = "StrandHairGroom"
	hair_groom.profile = profile
	hair_groom.prepared_data = prepared
	hair_groom.auto_create_default_colliders = false
	hair_groom.colliders = [_body_collider]
	head_pivot.add_child(hair_groom)
	hair_groom.generate_in_background = true # from here on, so that a new head is never bald


## Live-swaps the realistic base head bust and re-fits scalp + facial hair & colliders cleanly!
func set_base_head(new_head_id: String) -> void:
	_ensure_meta_loaded()
	if not _heads_meta.has(new_head_id):
		return
	head_id = new_head_id
	_head_meta = _heads_meta[head_id]
	_mount_head_glb(head_id)
	if hair_groom and hair_groom.profile:
		apply_head_fit_to_profile(hair_groom.profile, head_id)
		_setup_body_collider()
		var kind := headwear_kind
		set_headwear(HairDemoHeadwear.Kind.NONE)
		hair_groom.rebuild_groom()
		set_headwear(kind)
	if facial_groom and is_instance_valid(facial_groom) and facial_groom.profile:
		apply_head_fit_to_profile(facial_groom.profile, head_id)
		facial_groom.rebuild_groom()


## Puts on a piece of headwear or takes it off. Hair and beard are laid out again below it.
func set_headwear(kind: HairDemoHeadwear.Kind) -> void:
	var old := headwear
	headwear = null
	headwear_kind = kind
	if kind != HairDemoHeadwear.Kind.NONE and hair_groom != null:
		headwear = HairDemoHeadwear.create(kind, hair_groom.profile)
		head_pivot.add_child(headwear)
	for groom: StrandHairGroom in [hair_groom, facial_groom]:
		if groom != null and is_instance_valid(groom):
			groom.headwear = headwear
	if old != null:
		old.queue_free()


## Attaches, swaps, or removes a secondary facial-hair StrandHairGroom on this character's head.
## Shares the exact same StrandHairManager GPU compute batch with zero extra draw/pass setup!
func set_facial_hair(facial_profile: StrandHairProfile, prepared: StrandHairGenerator.GroomData = null) -> void:
	if facial_profile == null or facial_profile.facial_style == StrandHairProfile.FacialStyle.NONE:
		if facial_groom != null and is_instance_valid(facial_groom):
			facial_groom.queue_free()
			facial_groom = null
		return
	apply_head_fit_to_profile(facial_profile, head_id)
	if facial_groom == null or not is_instance_valid(facial_groom):
		facial_groom = StrandHairGroom.new()
		facial_groom.name = "FacialHairGroom"
		facial_groom.profile = facial_profile
		facial_groom.prepared_data = prepared
		facial_groom.generate_in_background = true
		facial_groom.auto_create_default_colliders = false
		facial_groom.colliders = [_body_collider]
		facial_groom.headwear = headwear
		if hair_groom != null and is_instance_valid(hair_groom):
			facial_groom.enable_lod = hair_groom.enable_lod
			facial_groom.debug_shader_mode = hair_groom.debug_shader_mode
			facial_groom.show_guide_strands = hair_groom.show_guide_strands
			facial_groom.show_eulerian_grid = hair_groom.show_eulerian_grid
		head_pivot.add_child(facial_groom)
	else:
		facial_groom.set_profile(facial_profile, true)


func _mount_head_glb(p_head_id: String) -> void:
	if _bust_instance != null and is_instance_valid(_bust_instance):
		_bust_instance.queue_free()
		_bust_instance = null

	var glb_path := _get_heads_dir() + p_head_id + ".glb"
	if not _head_scene_cache.has(glb_path):
		var loaded := load(glb_path)
		if loaded is PackedScene:
			_head_scene_cache[glb_path] = loaded
	if _head_scene_cache.has(glb_path):
		var ps: PackedScene = _head_scene_cache[glb_path]
		_bust_instance = ps.instantiate() as Node3D
		_bust_instance.name = "RealisticBust"
		head_pivot.add_child(_bust_instance)
		_apply_bust_material()


## Skin with a clean bust-shaped cut instead of the models' ragged lower edge.
func _apply_bust_material() -> void:
	for node: Node in _bust_instance.find_children("*", "MeshInstance3D", true, false):
		var part := node as MeshInstance3D
		if part.name.contains("eye"):
			_apply_eye_material(part)
			continue
		var source := part.mesh.surface_get_material(0) as BaseMaterial3D
		var skin := ShaderMaterial.new()
		skin.shader = load(_get_heads_dir().path_join("bust_skin.gdshader"))
		skin.set_shader_parameter("tone", source.albedo_color)
		skin.set_shader_parameter("photo", source.albedo_texture)
		skin.set_shader_parameter("relief", source.normal_texture)
		part.material_override = skin


func _apply_eye_material(eye: MeshInstance3D) -> void:
	var bounds := eye.mesh.get_aabb()
	var radius := bounds.size.x * 0.5
	var iris := eye.mesh.surface_get_material(eye.mesh.get_surface_count() - 1) as BaseMaterial3D
	var material := ShaderMaterial.new()
	material.shader = load(_get_heads_dir().path_join("eye.gdshader"))
	material.set_shader_parameter("iris_color", iris.albedo_color)
	material.set_shader_parameter("centre", Vector3(
			bounds.get_center().x, bounds.get_center().y, bounds.position.z + radius))
	eye.material_override = material


## One collider for the whole bust, baked from its mesh by tools/bake_body_fields.gd. A character with a moving
## neck needs one for the head and one for the chest, each on its own bone.
func _setup_body_collider() -> void:
	if _body_collider == null:
		_body_collider = StrandHairCollider.new()
		_body_collider.name = "BodyCollider"
		_body_collider.shape_type = StrandHairCollider.ShapeType.FIELD
		_body_collider.margin = 0.003
		head_pivot.add_child(_body_collider)
	_body_collider.field = _get_body_field(head_id)


func _process(delta: float) -> void:
	_time += delta
	var t := _time + motion_phase

	if is_crowd_npc and walk_radius > 0.05:
		var ang := t * walk_speed
		position = walk_origin + Vector3(cos(ang) * walk_radius, 0.0, sin(ang) * walk_radius)
		rotation.y = atan2(-sin(ang), cos(ang)) + PI * 0.5

	match motion_mode:
		MotionMode.STILL:
			torso_pivot.position.y = lerpf(torso_pivot.position.y, _base_torso_y, minf(delta * 6.0, 1.0))
			torso_pivot.rotation = torso_pivot.rotation.lerp(Vector3.ZERO, minf(delta * 6.0, 1.0))
			head_pivot.rotation = head_pivot.rotation.lerp(Vector3.ZERO, minf(delta * 6.0, 1.0))

		MotionMode.IDLE_BREATHE:
			torso_pivot.position.y = _base_torso_y + sin(t * 1.6) * 0.006
			torso_pivot.rotation = Vector3(sin(t * 0.9) * 0.015, sin(t * 0.55) * 0.06, sin(t * 0.7) * 0.02)
			head_pivot.rotation = Vector3(
				sin(t * 1.15) * 0.06,
				sin(t * 0.78) * 0.22,
				sin(t * 0.95 + 0.5) * 0.06
			)

		MotionMode.LOOK_AROUND:
			torso_pivot.position.y = _base_torso_y + sin(t * 1.9) * 0.010
			torso_pivot.rotation = Vector3(0.0, sin(t * 0.95) * 0.18, sin(t * 0.8) * 0.03)
			head_pivot.rotation = Vector3(
				sin(t * 1.5) * 0.16,
				sin(t * 1.25) * 0.68,
				sin(t * 1.05 + 1.1) * 0.14
			)

		MotionMode.HEAD_WHIP:
			var cycle := fmod(t * 0.75, 1.0)
			var snap := tanh(sin(cycle * TAU) * 3.8)
			torso_pivot.position.y = _base_torso_y + absf(sin(t * 3.2)) * 0.015
			torso_pivot.rotation = Vector3(0.02 * sin(t * 2.4), snap * 0.22, -snap * 0.06)
			head_pivot.rotation = Vector3(
				sin(t * 2.8) * 0.15,
				snap * 0.98,
				-snap * 0.24
			)

		MotionMode.JOG_BOUNCE:
			var stride := t * 7.8
			# Smooth 7 cm rise per step. An abs(sin) bounce would reverse the head's direction instantly.
			torso_pivot.position.y = _base_torso_y + (1.0 - cos(stride * 2.0)) * 0.035
			torso_pivot.rotation = Vector3(0.07 + sin(stride * 2.0) * 0.025, sin(stride) * 0.08, sin(stride) * 0.04)
			head_pivot.rotation = Vector3(
				-0.05 + sin(stride * 2.0 - 0.4) * 0.06,
				sin(stride * 0.5) * 0.12,
				-sin(stride) * 0.05
			)

		MotionMode.SPIN_360:
			torso_pivot.position.y = _base_torso_y + sin(t * 2.4) * 0.012
			torso_pivot.rotation.y = fmod(t * 2.1, TAU)
			torso_pivot.rotation.x = 0.0
			torso_pivot.rotation.z = 0.0
			head_pivot.rotation = Vector3(sin(t * 1.8) * 0.10, 0.0, sin(t * 1.5) * 0.08)


func set_colliders_visible(vis: bool) -> void:
	if _body_collider != null:
		_body_collider.debug_visible = vis
