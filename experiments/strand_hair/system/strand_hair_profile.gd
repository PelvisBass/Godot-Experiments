@tool
class_name StrandHairProfile
extends Resource
## Reusable artist-facing configuration for a strand-based hair groom.
## Combines full-scalp hierarchical grooming, XPBD/DFTL + Eulerian GPU physics,
## Marschner/Chiang physically-based shading, and scalable every-NPC distance LOD tiers.

enum StylePreset {
	LONG_WAVY_LAYERED,
	LONG_SILKY_STRAIGHT,
	HIGH_PONYTAIL,
	HALF_UP_HALF_DOWN,
	CURLY_VOLUME,
	NATURAL_AFRO,
	DREADLOCKS,
	TWIN_PIGTAILS,
	CHIN_BOB,
	LAYERED_PIXIE,
	SWEPT_POMPADOUR,
	CLASSIC_CREW_CUT,
	HIGH_TIGHT_FADE,
	BUZZ_CUT,
	ANIME_SHONEN_SPIKES,
	ANIME_TWIN_TAILS,
	ANIME_LONG_HIME,
	ANIME_WILD_WOLF,
	ANIME_DRILL_TAILS,
}

enum FacialStyle {
	NONE,
	STUBBLE_HEAVY,
	CHEVRON_MUSTACHE,
	HANDLEBAR_MUSTACHE,
	GOATEE_VAN_DYKE,
	SHORT_BOXED_BEARD,
	MUTTON_CHOPS,
	FULL_LUMBERJACK,
	VIKING_LONG_BEARD,
}

enum PartStyle {
	NONE,
	CENTER,
	LEFT_SIDE,
	RIGHT_SIDE,
}

# ==============================================================================
# GROOM & STYLE
# ==============================================================================
@export_group("Groom & Style")
@export var style_preset: StylePreset = StylePreset.LONG_WAVY_LAYERED
@export var part_style: PartStyle = PartStyle.LEFT_SIDE
@export_range(-0.08, 0.08, 0.002) var part_offset_x: float = -0.020
@export_range(64, 512, 16) var guide_count: int = 256
@export_range(1024, 65536, 256) var render_strand_count: int = 18432
@export_range(8, 192, 2) var macro_clump_count: int = 40
@export_range(0.005, 0.75, 0.005) var strand_length: float = 0.42
@export_range(0.0, 0.35, 0.01) var length_variance: float = 0.14
@export_range(0.00004, 0.005, 0.00001) var root_radius: float = 0.00118
@export_range(0.04, 0.85, 0.01) var tip_taper: float = 0.10
@export_range(0.0, 0.08, 0.001) var wave_amplitude: float = 0.015
@export_range(0.5, 10.0, 0.1) var wave_frequency: float = 2.0
@export_range(0.0, 0.05, 0.001) var curl_radius: float = 0.003
@export_range(0.5, 16.0, 0.2) var curl_turns: float = 1.6
@export_range(0.0, 1.0, 0.02) var clump_strength: float = 0.72
@export_range(0.25, 4.0, 0.05) var clump_curve_power: float = 1.35
@export_range(0.0, 0.45, 0.02) var clump_start_t: float = 0.18 ## Delay clumping off scalp so crown stays 100% full!
@export_range(0.0, 0.25, 0.01) var flyaway_ratio: float = 0.05
@export_range(0.0, 0.04, 0.001) var flyaway_amplitude: float = 0.0085
@export_range(0.0, 0.025, 0.0005) var micro_frizz: float = 0.0010
@export_range(0.0, 0.06, 0.002) var root_lift: float = 0.007
@export_range(-1.0, 0.6, 0.01) var tie_pinch_t: float = -1.0 ## >= 0 pinches gathered strands cleanly through hair tie
@export var scalp_radii: Vector3 = Vector3(0.084, 0.102, 0.098)
@export var scalp_center: Vector3 = Vector3(0.0, 0.022, -0.008)
## Optional baked spherical cranium radius map (width x height) from any real 3D head mesh.
## When populated, every guide root, render follicle, and scalp cap vertex snaps flush to the
## actual 3D head surface with sub-millimeter precision!
@export var scalp_radius_map: PackedFloat32Array = PackedFloat32Array()
## Distance field of the head and shoulders in the space of the groom. The generator lays the hair on it, and a
## groom without colliders of its own collides with it.
@export var body_field: StrandHairBodyField
@export var scalp_map_w: int = 64
@export var scalp_map_h: int = 32
@export var groom_seed: int = 4217

# ==============================================================================
# SHORT CUTS & FACIAL HAIR
# ==============================================================================
@export_group("Short Hair & Beards")
## Small bundles that the strands gather in.
@export_range(1, 6000, 50) var tuft_count: int = 2600
## How far the tips move to the middle of their tuft.
@export_range(0.0, 1.0, 0.02) var tuft_pull: float = 0.45
## Random lean of whole tufts and of single strands, in radians.
@export_range(0.0, 0.8, 0.01) var tuft_lean: float = 0.12
@export_range(0.0, 0.8, 0.01) var strand_lean: float = 0.12
## How much light a full layer of this hair keeps from its roots, as optical depth.
@export_range(0.0, 6.0, 0.1) var canopy_depth: float = 2.0
## Tint of the skin below the hair where it is densest.
@export_range(0.0, 1.0, 0.02) var undercoat_strength: float = 0.8

# ==============================================================================
# GPU PHYSICS SIMULATION (XPBD / DFTL / Eulerian Hybrid)
# ==============================================================================
@export_group("Physics Simulation")
@export_range(0.0, 2.5, 0.05) var gravity_scale: float = 1.18
## Share of gravity already contained in the authored shape. 1 keeps the style in place while the head is
## still; 0 lets it sag from there. Hair that swings away from its rest direction always falls freely.
@export_range(0.0, 1.0, 0.05) var gravity_preload: float = 1.0
## Long hair needs about 0.15 or more: jogging steps come at twice its swing frequency and drive it into
## resonance when it is damped less.
@export_range(0.01, 0.5, 0.005) var velocity_damping: float = 0.18
@export_range(0.0, 1.0, 0.02) var global_shape_stiffness: float = 0.12
@export_range(0.05, 1.0, 0.02) var global_shape_range: float = 0.30
@export_range(0.0, 1.0, 0.02) var local_shape_stiffness: float = 0.07
@export_range(0.0, 1.0, 0.02) var dftl_damping: float = 0.78
## Velocity Shock Propagation (VSP): fraction of the head's rigid motion applied to the
## whole strand (positions AND velocity) once the head accelerates past vsp_accel_threshold.
@export_range(0.0, 1.0, 0.02) var vsp_coefficient: float = 0.62
## Head acceleration (m/s^2, angular accel converted at hair radius) where shock propagation kicks in.
@export_range(5.0, 300.0, 1.0) var vsp_accel_threshold: float = 45.0
## Local-space simulation: fraction of the head's
## translation / rotation the hair always follows rigidly, so it doesn't inherit 100% of the head's inertia.
@export_range(0.0, 0.9, 0.02) var inertia_follow_linear: float = 0.12
@export_range(0.0, 0.9, 0.02) var inertia_follow_angular: float = 0.22
@export_range(0.0, 2.0, 0.05) var volume_preservation: float = 0.24
@export_range(0.0, 1.0, 0.02) var inter_strand_friction: float = 0.32
@export_range(0.0, 4.0, 0.05) var aero_drag_perpendicular: float = 1.35
@export_range(0.0, 2.0, 0.05) var aero_drag_parallel: float = 0.28
@export_range(0.0, 1.0, 0.02) var collider_friction: float = 0.30
@export_range(1, 5, 1) var base_substeps: int = 3
@export_range(1, 5, 1) var base_constraint_iterations: int = 3

# ==============================================================================
# SHADING (Marschner / Chiang / Karis Dual Scattering)
# ==============================================================================
@export_group("Shading (Marschner PBR)")
@export_range(0.0, 1.0, 0.01) var melanin: float = 0.50
@export_range(0.0, 1.0, 0.01) var melanin_redness: float = 0.26
@export var dye_color: Color = Color(0.95, 0.28, 0.52, 1.0)
@export_range(0.0, 1.0, 0.01) var dye_blend: float = 0.0
@export_range(0.0, 0.35, 0.01) var melanin_variation: float = 0.14
@export_range(0.0, 0.4, 0.01) var tip_sun_bleach: float = 0.10
@export_range(0.08, 0.85, 0.01) var roughness: float = 0.24
@export_range(0.10, 0.90, 0.01) var azimuthal_roughness: float = 0.40
@export_range(-10.0, 10.0, 0.2) var cuticle_tilt_deg: float = 2.8
@export_range(1.2, 1.9, 0.01) var ior: float = 1.55
@export_range(0.0, 3.0, 0.05) var specular_r_scale: float = 1.15
@export_range(0.0, 3.0, 0.05) var transmission_tt_scale: float = 0.95
@export_range(0.0, 3.0, 0.05) var secondary_trt_scale: float = 0.95
@export_range(0.0, 3.0, 0.05) var dual_scatter_scale: float = 0.95
@export_range(0.0, 1.0, 0.02) var root_ao_strength: float = 0.50
@export_range(0.0, 1.0, 0.02) var density_ao_strength: float = 0.34
@export_range(0.0, 1.0, 0.02) var macro_normal_blend: float = 0.54
@export_range(0.5, 3.0, 0.05) var min_pixel_width: float = 1.05
@export_range(0.15, 2.0, 0.05) var alpha_hash_scale: float = 0.46

# ==============================================================================
# SCALABILITY & DISTANCE LOD (Every-NPC Tiering)
# ==============================================================================
@export_group("Scalability & LOD")
@export var lod_distances: PackedFloat32Array = PackedFloat32Array([3.2, 7.5, 15.0, 32.0])
@export var lod_strand_ratios: PackedFloat32Array = PackedFloat32Array([1.0, 0.52, 0.24, 0.10])
@export var lod_width_scales: PackedFloat32Array = PackedFloat32Array([1.0, 1.38, 2.05, 3.10])
@export var lod_segment_counts: PackedInt32Array = PackedInt32Array([24, 12, 6, 4])
@export var lod_sim_substeps: PackedInt32Array = PackedInt32Array([3, 2, 1, 1])
@export var lod_sim_intervals: PackedInt32Array = PackedInt32Array([1, 1, 2, 4])
@export var lod_enable_density_grid: Array[bool] = [true, true, false, false]

# ==============================================================================
# STYLIZED / ANIME NPR (Cel Shading, Angel Ring Halo & Ink Outline)
# ==============================================================================
@export_group("Stylized / Anime NPR")
@export var stylized_enabled: bool = false
@export var stylized_chunk_mode: bool = false
@export_range(0.004, 0.055, 0.001) var stylized_chunk_width: float = 0.024
@export_range(0.15, 1.0, 0.02) var stylized_chunk_thickness: float = 0.48
@export_range(0.0, 1.0, 0.02) var stylized_normal_blend: float = 0.72
@export_range(-0.4, 0.6, 0.02) var stylized_cel_threshold: float = 0.14
@export_range(0.005, 0.25, 0.005) var stylized_cel_feather: float = 0.032
## Defaults keep the hair's own colour, so any style can be switched to cel shading. The anime presets set theirs.
@export var stylized_shadow_tint: Color = Color(0.66, 0.56, 0.54, 1.0)
@export var stylized_deep_shadow_tint: Color = Color(0.38, 0.29, 0.29, 1.0)
@export var stylized_tip_color: Color = Color(1.0, 0.88, 0.42, 1.0)
@export_range(0.0, 1.0, 0.02) var stylized_tip_gradient: float = 0.0
@export_range(0.0, 2.0, 0.05) var stylized_angel_ring_strength: float = 0.92
@export_range(-0.3, 0.8, 0.02) var stylized_angel_ring_height: float = 0.36
@export_range(0.03, 0.30, 0.01) var stylized_angel_ring_width: float = 0.11
@export var stylized_angel_ring_color: Color = Color(1.0, 0.98, 0.92, 1.0)
@export_range(0.0, 2.0, 0.05) var stylized_rim_strength: float = 0.80
@export_range(0.0, 0.008, 0.0002) var stylized_outline_width: float = 0.0024
@export var stylized_outline_color: Color = Color(0.12, 0.07, 0.16, 1.0)
@export_range(0.0, 1.0, 0.02) var stylized_inner_line_strength: float = 0.34

# ==============================================================================
# FACIAL HAIR & ANATOMICAL FACE FITTING (Beards, Mustaches, Goatees, Stubble)
# ==============================================================================
@export_group("Facial Hair & Face Fitting")
@export var is_facial_hair: bool = false
@export var facial_style: FacialStyle = FacialStyle.NONE
@export var face_center: Vector3 = Vector3(0.0, -0.086, 0.026)
@export var face_radii: Vector3 = Vector3(0.062, 0.068, 0.074)
@export var face_radius_map: PackedFloat32Array = PackedFloat32Array()
@export var face_map_w: int = 64
@export var face_map_h: int = 32
@export var face_nose_base_y: float = -0.062
@export var face_lip_top_y: float = -0.072
@export var face_mouth_y: float = -0.083
@export var face_lip_bot_y: float = -0.094
@export var face_chin_y: float = -0.128
@export var face_cheek_top_y: float = -0.036
@export var face_neck_cut_y: float = -0.140
@export var face_mouth_half_w: float = 0.027
@export var face_jaw_back_z: float = -0.016


## Samples the exact 3D lower-face skin surface point in unit direction `d` from `face_center`.
## Uses baked 64x32 `face_radius_map` if present, otherwise falls back cleanly to `face_radii`.
func sample_face_surface_point(d: Vector3, radial_offset: float = 0.0) -> Vector3:
	var dir := d.normalized()
	if face_radius_map.size() == face_map_w * face_map_h and face_map_w > 0 and face_map_h > 0:
		var r := sample_face_radius(dir) + radial_offset
		return _snap_to_body(face_center + dir * r, dir, radial_offset)
	return face_center + Vector3(
		dir.x * (face_radii.x + radial_offset),
		dir.y * (face_radii.y + radial_offset),
		dir.z * (face_radii.z + radial_offset)
	)


func sample_face_radius(dir: Vector3) -> float:
	if face_radius_map.size() != face_map_w * face_map_h or face_map_w <= 0 or face_map_h <= 0:
		var e := Vector3(dir.x * face_radii.x, dir.y * face_radii.y, dir.z * face_radii.z)
		return e.length()
	var phi := acos(clampf(dir.y, -1.0, 1.0))
	var theta := atan2(dir.z, dir.x)
	if theta < 0.0:
		theta += TAU
	var fy := clampf(phi / PI * float(face_map_h) - 0.5, 0.0, float(face_map_h - 1))
	var fx := theta / TAU * float(face_map_w) - 0.5
	if fx < 0.0:
		fx += float(face_map_w)
	var y0 := clampi(int(floorf(fy)), 0, face_map_h - 1)
	var y1 := mini(y0 + 1, face_map_h - 1)
	var x0 := int(floorf(fx)) % face_map_w
	var x1 := (x0 + 1) % face_map_w
	var ty: float = fy - float(y0)
	var tx: float = fx - floorf(fx)
	var r00 := face_radius_map[y0 * face_map_w + x0]
	var r10 := face_radius_map[y0 * face_map_w + x1]
	var r01 := face_radius_map[y1 * face_map_w + x0]
	var r11 := face_radius_map[y1 * face_map_w + x1]
	return lerpf(lerpf(r00, r10, tx), lerpf(r01, r11, tx), ty)


## Estimates true outward skin surface normal at direction `d` via central differences on face_radius_map.
func sample_face_surface_normal(d: Vector3) -> Vector3:
	var dir := d.normalized()
	var up_ref := Vector3.UP if absf(dir.y) < 0.92 else Vector3.FORWARD
	var t1 := dir.cross(up_ref).normalized()
	var t2 := dir.cross(t1).normalized()
	var eps := 0.04
	var p_a := sample_face_surface_point((dir + t1 * eps).normalized())
	var p_b := sample_face_surface_point((dir - t1 * eps).normalized())
	var p_c := sample_face_surface_point((dir + t2 * eps).normalized())
	var p_d := sample_face_surface_point((dir - t2 * eps).normalized())
	var n := (p_a - p_b).cross(p_c - p_d)
	if n.length_squared() < 1e-10:
		return dir
	n = n.normalized()
	if n.dot(dir) < 0.0:
		n = -n
	return n


## Short cuts are generated from a map of the skin, see StrandHairShortGenerator.
func is_short_cut() -> bool:
	return style_preset in [
		StylePreset.LAYERED_PIXIE, StylePreset.SWEPT_POMPADOUR, StylePreset.CLASSIC_CREW_CUT,
		StylePreset.HIGH_TIGHT_FADE, StylePreset.BUZZ_CUT,
	]


## Draws at most this many strands and makes them wider in return, for characters in the background.
func limit_strands(count: int) -> void:
	if render_strand_count <= count:
		return
	var ratio := float(render_strand_count) / count
	if is_facial_hair or is_short_cut():
		root_radius *= ratio
		tuft_count = maxi(int(tuft_count / ratio), 200)
	render_strand_count = count


func is_anime_preset() -> bool:
	return (
		style_preset == StylePreset.ANIME_SHONEN_SPIKES
		or style_preset == StylePreset.ANIME_TWIN_TAILS
		or style_preset == StylePreset.ANIME_LONG_HIME
		or style_preset == StylePreset.ANIME_WILD_WOLF
		or style_preset == StylePreset.ANIME_DRILL_TAILS
	)


## Samples the exact 3D skull surface point in direction `d` (unit vector in actor-local space)
## plus `radial_offset` meters. Uses `scalp_radius_map` if baked from a real head mesh, otherwise
## falls back cleanly to the analytic `scalp_radii` ellipsoid.
func sample_scalp_surface_point(d: Vector3, radial_offset: float = 0.0) -> Vector3:
	var dir := d.normalized()
	if scalp_radius_map.size() == scalp_map_w * scalp_map_h and scalp_map_w > 0 and scalp_map_h > 0:
		var r := sample_scalp_radius(dir) + radial_offset
		return _snap_to_body(scalp_center + dir * r, dir, radial_offset)
	return scalp_center + Vector3(
		dir.x * (scalp_radii.x + radial_offset),
		dir.y * (scalp_radii.y + radial_offset),
		dir.z * (scalp_radii.z + radial_offset)
	)


## The radius maps are up to a millimetre or two off the skin, enough to hide short hair under it. The body field
## corrects that. Larger differences are something else, such as an ear, and are left alone.
func _snap_to_body(point: Vector3, dir: Vector3, height: float) -> Vector3:
	if body_field == null:
		return point
	var missing := height - body_field.sample(point)
	return point + dir * missing if absf(missing) < 0.004 else point


## Bilinear lookup into the baked spherical cranium radius map (matches standard DCC export convention).
func sample_scalp_radius(dir: Vector3) -> float:
	if scalp_radius_map.size() != scalp_map_w * scalp_map_h or scalp_map_w <= 0 or scalp_map_h <= 0:
		var e := Vector3(dir.x * scalp_radii.x, dir.y * scalp_radii.y, dir.z * scalp_radii.z)
		return e.length()
	var phi := acos(clampf(dir.y, -1.0, 1.0)) # [0, PI]
	var theta := atan2(dir.z, dir.x)
	if theta < 0.0:
		theta += TAU
	var fy := clampf(phi / PI * float(scalp_map_h) - 0.5, 0.0, float(scalp_map_h - 1))
	var fx := theta / TAU * float(scalp_map_w) - 0.5
	if fx < 0.0:
		fx += float(scalp_map_w)
	var y0 := clampi(int(floorf(fy)), 0, scalp_map_h - 1)
	var y1 := mini(y0 + 1, scalp_map_h - 1)
	var x0 := int(floorf(fx)) % scalp_map_w
	var x1 := (x0 + 1) % scalp_map_w
	var ty: float = fy - float(y0)
	var tx: float = fx - floorf(fx)
	var r00 := scalp_radius_map[y0 * scalp_map_w + x0]
	var r10 := scalp_radius_map[y0 * scalp_map_w + x1]
	var r01 := scalp_radius_map[y1 * scalp_map_w + x0]
	var r11 := scalp_radius_map[y1 * scalp_map_w + x1]
	return lerpf(lerpf(r00, r10, tx), lerpf(r01, r11, tx), ty)


## Computes linear physical base albedo from Chiang melanin + redness + optional dye.
func compute_base_hair_color() -> Color:
	var c := melanin_to_color(melanin, melanin_redness)
	if dye_blend > 0.001:
		var dye_lin := dye_color.srgb_to_linear()
		c = c.lerp(dye_lin, dye_blend)
	return c


## Returns optional hair-tie anchor descriptors (in actor-local space) for gathered styles.
func get_hair_tie_anchors() -> Array[Dictionary]:
	match style_preset:
		StylePreset.HIGH_PONYTAIL:
			return [{
				"position": scalp_center + Vector3(0.0, 0.042, -scalp_radii.z - 0.015),
				"axis": Vector3(0.0, 0.18, -1.0).normalized(),
				"radius": 0.017,
			}]
		StylePreset.HALF_UP_HALF_DOWN:
			return [{
				"position": scalp_center + Vector3(0.0, 0.058, -scalp_radii.z - 0.010),
				"axis": Vector3(0.0, 0.22, -1.0).normalized(),
				"radius": 0.013,
			}]
		StylePreset.TWIN_PIGTAILS:
			return [
				{
					"position": scalp_center + Vector3(-0.082, 0.045, -0.052),
					"axis": Vector3(-0.78, 0.15, -0.58).normalized(),
					"radius": 0.014,
				},
				{
					"position": scalp_center + Vector3(0.082, 0.045, -0.052),
					"axis": Vector3(0.78, 0.15, -0.58).normalized(),
					"radius": 0.014,
				},
			]
		StylePreset.ANIME_TWIN_TAILS:
			return [
				{
					"position": scalp_center + Vector3(-0.095, 0.062, -0.036),
					"axis": Vector3(-0.88, 0.25, -0.35).normalized(),
					"radius": 0.021,
					"color": Color(0.95, 0.18, 0.45),
				},
				{
					"position": scalp_center + Vector3(0.095, 0.062, -0.036),
					"axis": Vector3(0.88, 0.25, -0.35).normalized(),
					"radius": 0.021,
					"color": Color(0.95, 0.18, 0.45),
				},
			]
		StylePreset.ANIME_DRILL_TAILS:
			return [
				{
					"position": scalp_center + Vector3(-0.096, 0.048, -0.028),
					"axis": Vector3(-0.85, 0.18, -0.35).normalized(),
					"radius": 0.019,
					"color": Color(0.96, 0.78, 0.20),
				},
				{
					"position": scalp_center + Vector3(0.096, 0.048, -0.028),
					"axis": Vector3(0.85, 0.18, -0.35).normalized(),
					"radius": 0.019,
					"color": Color(0.96, 0.78, 0.20),
				},
			]
	return []


## Calibrated physical melanin pigment mapping in LINEAR RGB space (Chiang 2016 hair model).
static func melanin_to_color(p_melanin: float, p_redness: float) -> Color:
	var m := clampf(p_melanin, 0.0, 1.0)
	var r := clampf(p_redness, 0.0, 1.0)
	var conc := -log(maxf(1.0 - pow(m, 1.15) * 0.996, 0.004)) * 3.4
	var eumelanin := conc * (1.0 - r * 0.72)
	var pheomelanin := conc * (r * 0.88)
	var sigma_r := eumelanin * 0.419 + pheomelanin * 0.187
	var sigma_g := eumelanin * 0.697 + pheomelanin * 0.400
	var sigma_b := eumelanin * 1.370 + pheomelanin * 1.050
	return Color(
		clampf(exp(-sigma_r), 0.006, 0.92),
		clampf(exp(-sigma_g), 0.005, 0.88),
		clampf(exp(-sigma_b), 0.005, 0.84),
		1.0
	)


## Factory helper creating 14 diverse, anatomically tuned hairstyle presets
## spanning buzz cuts, fades, crew cuts, pixie, locs, afro, curls, ponytails, and long hair.
static func create_preset(preset: StylePreset, p_melanin: float = 0.50, p_redness: float = 0.25) -> StrandHairProfile:
	var p := StrandHairProfile.new()
	p.style_preset = preset
	p.melanin = p_melanin
	p.melanin_redness = p_redness

	match preset:
		StylePreset.LONG_WAVY_LAYERED:
			# Soft, fluid gravity-driven long waves (low curl stiffness = natural flowing drape!)
			p.part_style = PartStyle.LEFT_SIDE
			p.part_offset_x = -0.020
			p.guide_count = 256
			p.render_strand_count = 28672
			p.macro_clump_count = 40
			p.strand_length = 0.42
			p.length_variance = 0.14
			p.root_radius = 0.0008
			p.tip_taper = 0.09
			p.wave_amplitude = 0.026
			p.wave_frequency = 2.0
			p.curl_radius = 0.0028
			p.curl_turns = 1.5
			p.clump_strength = 0.72
			p.clump_curve_power = 1.35
			p.clump_start_t = 0.18
			p.flyaway_ratio = 0.05
			p.flyaway_amplitude = 0.008
			p.micro_frizz = 0.0009
			p.root_lift = 0.016
			p.gravity_scale = 1.18
			p.velocity_damping = 0.18
			p.global_shape_stiffness = 0.11
			p.global_shape_range = 0.30
			p.local_shape_stiffness = 0.07 # Natural silky flow (not stiff/hairsprayed!)
			p.volume_preservation = 0.22
			p.inter_strand_friction = 0.32
			p.roughness = 0.23

		StylePreset.LONG_SILKY_STRAIGHT:
			# Sleek center-parted long straight hair with glassy specular sheen & ultra-fluid drape
			p.part_style = PartStyle.CENTER
			p.part_offset_x = 0.0
			p.guide_count = 256
			p.render_strand_count = 28672
			p.macro_clump_count = 44
			p.strand_length = 0.46
			p.length_variance = 0.09
			p.root_radius = 0.0008
			p.tip_taper = 0.08
			p.wave_amplitude = 0.003
			p.wave_frequency = 1.2
			p.curl_radius = 0.0008
			p.curl_turns = 1.0
			p.clump_strength = 0.66
			p.clump_curve_power = 1.45
			p.clump_start_t = 0.22
			p.flyaway_ratio = 0.035
			p.flyaway_amplitude = 0.006
			p.micro_frizz = 0.0004
			p.root_lift = 0.012
			p.gravity_scale = 1.25
			p.velocity_damping = 0.18
			p.global_shape_stiffness = 0.10
			p.global_shape_range = 0.28
			p.local_shape_stiffness = 0.04
			p.volume_preservation = 0.18
			p.inter_strand_friction = 0.36
			p.roughness = 0.19

		StylePreset.HIGH_PONYTAIL:
			p.part_style = PartStyle.NONE
			p.part_offset_x = 0.0
			p.guide_count = 240
			p.render_strand_count = 18432
			p.macro_clump_count = 28
			p.strand_length = 0.44
			p.length_variance = 0.12
			p.root_radius = 0.00116
			p.tip_taper = 0.08
			p.wave_amplitude = 0.011
			p.wave_frequency = 1.8
			p.curl_radius = 0.0025
			p.curl_turns = 1.4
			p.clump_strength = 0.78
			p.clump_curve_power = 1.05
			p.clump_start_t = 0.28
			p.flyaway_ratio = 0.04
			p.flyaway_amplitude = 0.007
			p.micro_frizz = 0.0008
			p.root_lift = 0.004
			p.tie_pinch_t = 4.0 / 15.0
			p.gravity_scale = 1.30
			p.velocity_damping = 0.16
			p.global_shape_stiffness = 0.025
			p.global_shape_range = 0.26
			p.local_shape_stiffness = 0.05
			p.volume_preservation = 0.14
			p.inter_strand_friction = 0.32
			p.roughness = 0.22

		StylePreset.HALF_UP_HALF_DOWN:
			# Top crown gathered into a high mini-ponytail; lower back/sides flow freely!
			p.part_style = PartStyle.NONE
			p.part_offset_x = 0.0
			p.guide_count = 256
			p.render_strand_count = 18432
			p.macro_clump_count = 36
			p.strand_length = 0.42
			p.length_variance = 0.13
			p.root_radius = 0.00116
			p.tip_taper = 0.09
			p.wave_amplitude = 0.013
			p.wave_frequency = 2.0
			p.curl_radius = 0.003
			p.curl_turns = 1.6
			p.clump_strength = 0.74
			p.clump_curve_power = 1.25
			p.clump_start_t = 0.18
			p.flyaway_ratio = 0.045
			p.flyaway_amplitude = 0.0075
			p.micro_frizz = 0.0009
			p.root_lift = 0.006
			p.gravity_scale = 1.20
			p.velocity_damping = 0.18
			p.global_shape_stiffness = 0.08
			p.global_shape_range = 0.28
			p.local_shape_stiffness = 0.07
			p.volume_preservation = 0.20
			p.inter_strand_friction = 0.30
			p.roughness = 0.23

		StylePreset.CURLY_VOLUME:
			p.part_style = PartStyle.CENTER
			p.part_offset_x = 0.0
			p.guide_count = 256
			p.render_strand_count = 22528
			p.macro_clump_count = 120
			p.strand_length = 0.32
			p.length_variance = 0.15
			p.root_radius = 0.0008
			p.tip_taper = 0.18
			p.wave_amplitude = 0.008
			p.wave_frequency = 2.6
			p.curl_radius = 0.020
			p.curl_turns = 5.5
			p.clump_strength = 1.0
			p.clump_curve_power = 0.45
			p.clump_start_t = 0.03
			p.flyaway_ratio = 0.05
			p.flyaway_amplitude = 0.012
			p.micro_frizz = 0.0012
			p.root_lift = 0.022
			p.gravity_scale = 1.02
			p.velocity_damping = 0.18
			p.global_shape_stiffness = 0.14
			p.global_shape_range = 0.38
			p.local_shape_stiffness = 0.56
			p.volume_preservation = 0.58
			p.inter_strand_friction = 0.30
			p.roughness = 0.33
			p.lod_segment_counts = PackedInt32Array([40, 20, 10, 5])

		StylePreset.NATURAL_AFRO:
			p.part_style = PartStyle.NONE
			p.part_offset_x = 0.0
			p.guide_count = 288
			p.render_strand_count = 28672
			p.macro_clump_count = 88
			p.strand_length = 0.155
			p.length_variance = 0.13
			p.root_radius = 0.0008
			p.tip_taper = 0.50
			p.wave_amplitude = 0.005
			p.wave_frequency = 4.0
			p.curl_radius = 0.0050
			p.curl_turns = 9.0
			p.clump_strength = 0.10
			p.clump_curve_power = 1.10
			p.clump_start_t = 0.22
			p.flyaway_ratio = 0.12
			p.flyaway_amplitude = 0.013
			p.micro_frizz = 0.0045
			p.root_lift = 0.045
			p.gravity_scale = 0.30
			p.velocity_damping = 0.14
			p.global_shape_stiffness = 0.38
			p.global_shape_range = 0.78
			p.local_shape_stiffness = 0.80
			p.volume_preservation = 0.85
			p.inter_strand_friction = 0.36
			p.aero_drag_perpendicular = 0.82
			p.roughness = 0.46
			p.azimuthal_roughness = 0.56
			p.lod_segment_counts = PackedInt32Array([36, 18, 8, 4])

		StylePreset.DREADLOCKS:
			p.part_style = PartStyle.CENTER
			p.part_offset_x = 0.0
			p.guide_count = 256
			p.render_strand_count = 18432
			p.macro_clump_count = 36
			p.strand_length = 0.39
			p.length_variance = 0.13
			p.root_radius = 0.00130
			p.tip_taper = 0.42
			p.wave_amplitude = 0.005
			p.wave_frequency = 1.5
			p.curl_radius = 0.004
			p.curl_turns = 6.0
			p.clump_strength = 0.95
			p.clump_curve_power = 0.45
			p.clump_start_t = 0.06
			p.flyaway_ratio = 0.03
			p.flyaway_amplitude = 0.004
			p.micro_frizz = 0.0016
			p.root_lift = 0.010
			p.gravity_scale = 1.38
			p.velocity_damping = 0.14
			p.global_shape_stiffness = 0.06
			p.global_shape_range = 0.20
			p.local_shape_stiffness = 0.12
			p.volume_preservation = 0.28
			p.inter_strand_friction = 0.22
			p.aero_drag_perpendicular = 0.80
			p.roughness = 0.42

		StylePreset.TWIN_PIGTAILS:
			p.part_style = PartStyle.CENTER
			p.part_offset_x = 0.0
			p.guide_count = 240
			p.render_strand_count = 18432
			p.macro_clump_count = 30
			p.strand_length = 0.38
			p.length_variance = 0.11
			p.root_radius = 0.00116
			p.tip_taper = 0.09
			p.wave_amplitude = 0.012
			p.wave_frequency = 1.9
			p.curl_radius = 0.0035
			p.curl_turns = 1.6
			p.clump_strength = 0.78
			p.clump_curve_power = 1.05
			p.clump_start_t = 0.28
			p.flyaway_ratio = 0.045
			p.flyaway_amplitude = 0.007
			p.micro_frizz = 0.0009
			p.root_lift = 0.005
			p.tie_pinch_t = 4.0 / 15.0
			p.gravity_scale = 1.28
			p.velocity_damping = 0.16
			p.global_shape_stiffness = 0.025
			p.global_shape_range = 0.26
			p.local_shape_stiffness = 0.06
			p.volume_preservation = 0.14
			p.inter_strand_friction = 0.30
			p.roughness = 0.22

		StylePreset.CHIN_BOB:
			p.part_style = PartStyle.RIGHT_SIDE
			p.part_offset_x = 0.024
			p.guide_count = 224
			p.render_strand_count = 18432
			p.macro_clump_count = 36
			p.strand_length = 0.22
			p.length_variance = 0.07
			p.root_radius = 0.00118
			p.tip_taper = 0.16
			p.wave_amplitude = 0.005
			p.wave_frequency = 1.4
			p.curl_radius = 0.0018
			p.curl_turns = 1.0
			p.clump_strength = 0.70
			p.clump_curve_power = 1.30
			p.clump_start_t = 0.20
			p.flyaway_ratio = 0.035
			p.flyaway_amplitude = 0.006
			p.micro_frizz = 0.0007
			p.root_lift = 0.006
			p.gravity_scale = 1.15
			p.velocity_damping = 0.18
			p.global_shape_stiffness = 0.16
			p.global_shape_range = 0.42
			p.local_shape_stiffness = 0.22
			p.volume_preservation = 0.22
			p.inter_strand_friction = 0.30
			p.roughness = 0.21
			p.lod_segment_counts = PackedInt32Array([12, 8, 5, 3])

		StylePreset.LAYERED_PIXIE:
			# Close to the head, side-swept over the forehead, tapered at the nape.
			p.guide_count = 320
			p.render_strand_count = 45056
			p.strand_length = 0.062
			p.length_variance = 0.18
			p.root_radius = 0.00011
			p.tip_taper = 0.35
			p.wave_amplitude = 0.0016
			p.curl_radius = 0.0008
			p.micro_frizz = 0.0004
			p.flyaway_ratio = 0.03
			p.tuft_count = 1100
			p.tuft_pull = 0.62
			p.tuft_lean = 0.2
			p.strand_lean = 0.07
			p.canopy_depth = 2.6
			p.undercoat_strength = 0.92
			p.lod_segment_counts = PackedInt32Array([9, 6, 4, 3])
			p.part_style = PartStyle.LEFT_SIDE
			p.part_offset_x = -0.036
			p.wave_frequency = 1.2
			p.curl_turns = 1.0
			p.flyaway_amplitude = 0.0035
			p.gravity_scale = 0.72
			p.velocity_damping = 0.12
			p.global_shape_stiffness = 0.42
			p.global_shape_range = 0.72
			p.local_shape_stiffness = 0.52
			p.volume_preservation = 0.12
			p.inter_strand_friction = 0.24
			p.roughness = 0.24

		StylePreset.SWEPT_POMPADOUR:
			# Volume rolled up and back from the forehead, short tapered sides.
			p.guide_count = 320
			p.render_strand_count = 45056
			p.strand_length = 0.08
			p.length_variance = 0.14
			p.root_radius = 0.00011
			p.tip_taper = 0.35
			p.wave_amplitude = 0.0
			p.curl_radius = 0.0007
			p.micro_frizz = 0.0004
			p.flyaway_ratio = 0.02
			p.tuft_count = 2000
			p.tuft_pull = 0.6
			p.tuft_lean = 0.07
			p.strand_lean = 0.06
			p.canopy_depth = 2.6
			p.undercoat_strength = 0.9
			p.lod_segment_counts = PackedInt32Array([10, 6, 4, 3])
			p.part_style = PartStyle.LEFT_SIDE
			p.part_offset_x = -0.044
			p.wave_frequency = 1.2
			p.curl_turns = 1.0
			p.flyaway_amplitude = 0.003
			p.gravity_scale = 0.48
			p.velocity_damping = 0.16
			p.global_shape_stiffness = 0.56
			p.global_shape_range = 0.85
			p.local_shape_stiffness = 0.72
			p.volume_preservation = 0.14
			p.inter_strand_friction = 0.26
			p.roughness = 0.21

		StylePreset.CLASSIC_CREW_CUT:
			# Tapered sides, top graduated from 14 mm at the crown to 28 mm at the brushed-up front.
			p.guide_count = 320
			p.render_strand_count = 53248
			p.strand_length = 0.028
			p.length_variance = 0.22
			p.root_radius = 0.0001
			p.tip_taper = 0.45
			p.wave_amplitude = 0.0004
			p.curl_radius = 0.0004
			p.micro_frizz = 0.0003
			p.flyaway_ratio = 0.03
			p.flyaway_amplitude = 0.0015
			p.tuft_count = 2800
			p.tuft_pull = 0.55
			p.tuft_lean = 0.2
			p.strand_lean = 0.13
			p.canopy_depth = 2.4
			p.undercoat_strength = 0.84
			p.min_pixel_width = 0.9
			p.lod_segment_counts = PackedInt32Array([5, 4, 3, 2])
			p.part_style = PartStyle.NONE
			p.part_offset_x = 0.0
			p.wave_frequency = 1.2
			p.curl_turns = 0.9
			p.gravity_scale = 0.12
			p.velocity_damping = 0.24
			p.global_shape_stiffness = 0.78
			p.global_shape_range = 0.96
			p.local_shape_stiffness = 0.86
			p.volume_preservation = 0.04
			p.inter_strand_friction = 0.14
			p.roughness = 0.34

		StylePreset.HIGH_TIGHT_FADE:
			# 18 mm on top, faded down to a shadow of stubble above the ears.
			p.guide_count = 320
			p.render_strand_count = 57344
			p.strand_length = 0.018
			p.length_variance = 0.2
			p.root_radius = 9e-05
			p.tip_taper = 0.5
			p.wave_amplitude = 0.0
			p.curl_radius = 0.0003
			p.micro_frizz = 0.0003
			p.flyaway_ratio = 0.02
			p.tuft_count = 3400
			p.tuft_pull = 0.5
			p.tuft_lean = 0.2
			p.strand_lean = 0.15
			p.canopy_depth = 2.2
			p.undercoat_strength = 0.78
			p.min_pixel_width = 0.9
			p.lod_segment_counts = PackedInt32Array([4, 3, 2, 2])
			p.part_style = PartStyle.NONE
			p.part_offset_x = 0.0
			p.wave_frequency = 1.2
			p.curl_turns = 0.9
			p.flyaway_amplitude = 0.0012
			p.gravity_scale = 0.08
			p.velocity_damping = 0.28
			p.global_shape_stiffness = 0.86
			p.global_shape_range = 1.0
			p.local_shape_stiffness = 0.90
			p.volume_preservation = 0.02
			p.inter_strand_friction = 0.10
			p.roughness = 0.38

		StylePreset.BUZZ_CUT:
			# 7 mm all over, a little shorter towards the neck.
			p.guide_count = 320
			p.render_strand_count = 61440
			p.strand_length = 0.007
			p.length_variance = 0.2
			p.root_radius = 0.0001
			p.tip_taper = 0.6
			p.flyaway_ratio = 0.0
			p.flyaway_amplitude = 0.0
			p.micro_frizz = 0.0002
			p.tuft_count = 5200
			p.tuft_pull = 0.25
			p.tuft_lean = 0.18
			p.strand_lean = 0.22
			p.canopy_depth = 1.5
			p.undercoat_strength = 0.9
			p.min_pixel_width = 0.9
			p.lod_segment_counts = PackedInt32Array([3, 2, 2, 1])
			p.part_style = PartStyle.NONE
			p.part_offset_x = 0.0
			p.wave_amplitude = 0.0
			p.wave_frequency = 1.0
			p.curl_radius = 0.0
			p.curl_turns = 0.5
			p.gravity_scale = 0.04
			p.velocity_damping = 0.32
			p.global_shape_stiffness = 0.92
			p.global_shape_range = 1.0
			p.local_shape_stiffness = 0.94
			p.volume_preservation = 0.0
			p.inter_strand_friction = 0.08
			p.aero_drag_perpendicular = 0.20
			p.roughness = 0.44
			p.root_ao_strength = 0.26

		StylePreset.ANIME_SHONEN_SPIKES:
			# Gravity-defying stylized hero starburst spikes:
			# Bold sculpted 3D diamond spikes radiating up/back + sharp forehead V-bangs + snappy spring bounce!
			p.stylized_enabled = true
			p.stylized_chunk_mode = true
			p.part_style = PartStyle.NONE
			p.guide_count = 136
			p.render_strand_count = 136
			p.macro_clump_count = 32
			p.strand_length = 0.26
			p.length_variance = 0.18
			p.stylized_chunk_width = 0.032
			p.stylized_chunk_thickness = 0.56
			p.stylized_normal_blend = 0.62
			p.stylized_cel_threshold = 0.12
			p.stylized_cel_feather = 0.025
			p.stylized_shadow_tint = Color(0.72, 0.44, 0.22)
			p.stylized_deep_shadow_tint = Color(0.42, 0.20, 0.14)
			p.stylized_tip_color = Color(1.0, 0.98, 0.72)
			p.stylized_tip_gradient = 0.42
			p.stylized_angel_ring_strength = 0.78
			p.stylized_angel_ring_height = 0.40
			p.stylized_angel_ring_width = 0.12
			p.stylized_angel_ring_color = Color(1.0, 1.0, 0.88)
			p.stylized_rim_strength = 1.05
			p.stylized_outline_width = 0.0020
			p.stylized_outline_color = Color(0.16, 0.08, 0.05)
			p.stylized_inner_line_strength = 0.36
			p.dye_color = Color(1.0, 0.84, 0.16)
			p.dye_blend = 1.0
			p.gravity_scale = 0.14
			p.velocity_damping = 0.14
			p.global_shape_stiffness = 0.48
			p.global_shape_range = 0.92
			p.local_shape_stiffness = 0.78
			p.dftl_damping = 0.72
			p.vsp_coefficient = 0.50
			p.volume_preservation = 0.10
			p.inter_strand_friction = 0.18
			p.aero_drag_perpendicular = 1.15
			p.lod_strand_ratios = PackedFloat32Array([1.0, 0.88, 0.68, 0.48])
			p.lod_width_scales = PackedFloat32Array([1.0, 1.08, 1.22, 1.42])
			p.lod_segment_counts = PackedInt32Array([14, 10, 6, 4])

		StylePreset.ANIME_TWIN_TAILS:
			# Floor-length twin-tails + crisp Hime bangs + bouncy crown Ahoge!
			p.stylized_enabled = true
			p.stylized_chunk_mode = true
			p.part_style = PartStyle.CENTER
			p.guide_count = 160
			p.render_strand_count = 160
			p.macro_clump_count = 28
			p.strand_length = 0.62
			p.length_variance = 0.12
			p.stylized_chunk_width = 0.024
			p.stylized_chunk_thickness = 0.46
			p.stylized_normal_blend = 0.76
			p.stylized_cel_threshold = 0.14
			p.stylized_cel_feather = 0.028
			p.stylized_shadow_tint = Color(0.28, 0.56, 0.78)
			p.stylized_deep_shadow_tint = Color(0.14, 0.28, 0.52)
			p.stylized_tip_color = Color(0.45, 0.98, 1.0)
			p.stylized_tip_gradient = 0.40
			p.stylized_angel_ring_strength = 1.10
			p.stylized_angel_ring_height = 0.36
			p.stylized_angel_ring_width = 0.11
			p.stylized_angel_ring_color = Color(0.88, 1.0, 1.0)
			p.stylized_rim_strength = 0.95
			p.stylized_outline_width = 0.0018
			p.stylized_outline_color = Color(0.06, 0.14, 0.22)
			p.stylized_inner_line_strength = 0.32
			p.dye_color = Color(0.16, 0.86, 0.84)
			p.dye_blend = 1.0
			p.gravity_scale = 0.95
			p.velocity_damping = 0.13
			p.global_shape_stiffness = 0.14
			p.global_shape_range = 0.35
			p.local_shape_stiffness = 0.22
			p.dftl_damping = 0.74
			p.vsp_coefficient = 0.52
			p.volume_preservation = 0.28
			p.inter_strand_friction = 0.26
			p.aero_drag_perpendicular = 1.65
			p.lod_strand_ratios = PackedFloat32Array([1.0, 0.86, 0.64, 0.45])
			p.lod_width_scales = PackedFloat32Array([1.0, 1.10, 1.25, 1.48])
			p.lod_segment_counts = PackedInt32Array([24, 12, 6, 4])

		StylePreset.ANIME_LONG_HIME:
			# Stylized RPG heroine cut: lush layered blade curtains, blunt Hime cheek sidelocks,
			# feathered forehead bangs, luminous Angel Ring, and tall springy crown Ahoge!
			p.stylized_enabled = true
			p.stylized_chunk_mode = true
			p.part_style = PartStyle.CENTER
			p.guide_count = 160
			p.render_strand_count = 160
			p.macro_clump_count = 32
			p.strand_length = 0.48
			p.length_variance = 0.12
			p.stylized_chunk_width = 0.025
			p.stylized_chunk_thickness = 0.44
			p.stylized_normal_blend = 0.78
			p.stylized_cel_threshold = 0.15
			p.stylized_cel_feather = 0.032
			p.stylized_shadow_tint = Color(0.68, 0.42, 0.66)
			p.stylized_deep_shadow_tint = Color(0.38, 0.20, 0.44)
			p.stylized_tip_color = Color(0.86, 0.68, 1.0)
			p.stylized_tip_gradient = 0.48
			p.stylized_angel_ring_strength = 1.15
			p.stylized_angel_ring_height = 0.34
			p.stylized_angel_ring_width = 0.12
			p.stylized_angel_ring_color = Color(1.0, 0.94, 0.98)
			p.stylized_rim_strength = 0.90
			p.stylized_outline_width = 0.0017
			p.stylized_outline_color = Color(0.22, 0.09, 0.18)
			p.stylized_inner_line_strength = 0.30
			p.dye_color = Color(0.98, 0.56, 0.74)
			p.dye_blend = 1.0
			p.gravity_scale = 1.02
			p.velocity_damping = 0.15
			p.global_shape_stiffness = 0.18
			p.global_shape_range = 0.40
			p.local_shape_stiffness = 0.26
			p.dftl_damping = 0.76
			p.vsp_coefficient = 0.56
			p.volume_preservation = 0.24
			p.inter_strand_friction = 0.28
			p.aero_drag_perpendicular = 1.48
			p.lod_strand_ratios = PackedFloat32Array([1.0, 0.86, 0.64, 0.45])
			p.lod_width_scales = PackedFloat32Array([1.0, 1.10, 1.25, 1.48])
			p.lod_segment_counts = PackedInt32Array([24, 12, 6, 4])

		StylePreset.ANIME_WILD_WOLF:
			# Edgy stylized rival choppy wolf-cut: sweeping asymmetrical bangs,
			# outward-flaring nape spikes, jagged dynamic silhouette!
			p.stylized_enabled = true
			p.stylized_chunk_mode = true
			p.part_style = PartStyle.LEFT_SIDE
			p.guide_count = 144
			p.render_strand_count = 144
			p.macro_clump_count = 32
			p.strand_length = 0.25
			p.length_variance = 0.20
			p.stylized_chunk_width = 0.026
			p.stylized_chunk_thickness = 0.50
			p.stylized_normal_blend = 0.68
			p.stylized_cel_threshold = 0.14
			p.stylized_cel_feather = 0.025
			p.stylized_shadow_tint = Color(0.44, 0.18, 0.34)
			p.stylized_deep_shadow_tint = Color(0.20, 0.08, 0.18)
			p.stylized_tip_color = Color(0.14, 0.10, 0.18)
			p.stylized_tip_gradient = 0.52
			p.stylized_angel_ring_strength = 0.85
			p.stylized_angel_ring_height = 0.38
			p.stylized_angel_ring_width = 0.10
			p.stylized_angel_ring_color = Color(1.0, 0.78, 0.82)
			p.stylized_rim_strength = 1.00
			p.stylized_outline_width = 0.0019
			p.stylized_outline_color = Color(0.10, 0.04, 0.08)
			p.stylized_inner_line_strength = 0.38
			p.dye_color = Color(0.88, 0.16, 0.28)
			p.dye_blend = 1.0
			p.gravity_scale = 0.58
			p.velocity_damping = 0.15
			p.global_shape_stiffness = 0.34
			p.global_shape_range = 0.68
			p.local_shape_stiffness = 0.58
			p.dftl_damping = 0.74
			p.vsp_coefficient = 0.55
			p.volume_preservation = 0.18
			p.inter_strand_friction = 0.24
			p.aero_drag_perpendicular = 1.35
			p.lod_strand_ratios = PackedFloat32Array([1.0, 0.86, 0.64, 0.45])
			p.lod_width_scales = PackedFloat32Array([1.0, 1.10, 1.25, 1.48])
			p.lod_segment_counts = PackedInt32Array([14, 10, 6, 4])

		StylePreset.ANIME_DRILL_TAILS:
			# Iconic Ojou-sama / Teto / Bronya Twin Helical Drill Curls:
			# Crisp anime bangs + twin giant conical corkscrew drills that bounce like coiled springs!
			p.stylized_enabled = true
			p.stylized_chunk_mode = true
			p.part_style = PartStyle.CENTER
			p.guide_count = 144
			p.render_strand_count = 144
			p.macro_clump_count = 24
			p.strand_length = 0.44
			p.length_variance = 0.08
			p.stylized_chunk_width = 0.027
			p.stylized_chunk_thickness = 0.62
			p.stylized_normal_blend = 0.64
			p.stylized_cel_threshold = 0.12
			p.stylized_cel_feather = 0.028
			p.stylized_shadow_tint = Color(0.56, 0.34, 0.76)
			p.stylized_deep_shadow_tint = Color(0.28, 0.14, 0.46)
			p.stylized_tip_color = Color(1.0, 0.86, 0.96)
			p.stylized_tip_gradient = 0.36
			p.stylized_angel_ring_strength = 1.05
			p.stylized_angel_ring_height = 0.35
			p.stylized_angel_ring_width = 0.11
			p.stylized_angel_ring_color = Color(1.0, 0.96, 1.0)
			p.stylized_rim_strength = 0.95
			p.stylized_outline_width = 0.0019
			p.stylized_outline_color = Color(0.14, 0.06, 0.22)
			p.stylized_inner_line_strength = 0.35
			p.dye_color = Color(0.76, 0.34, 0.96)
			p.dye_blend = 1.0
			p.gravity_scale = 0.46
			p.velocity_damping = 0.13
			p.global_shape_stiffness = 0.28
			p.global_shape_range = 0.55
			p.local_shape_stiffness = 0.76
			p.dftl_damping = 0.72
			p.vsp_coefficient = 0.54
			p.volume_preservation = 0.16
			p.inter_strand_friction = 0.22
			p.aero_drag_perpendicular = 1.20
			p.lod_strand_ratios = PackedFloat32Array([1.0, 0.86, 0.64, 0.45])
			p.lod_width_scales = PackedFloat32Array([1.0, 1.10, 1.25, 1.48])
			p.lod_segment_counts = PackedInt32Array([16, 12, 8, 5])

	return p


## Factory helper creating 8 realistic, anatomically calibrated facial hair presets
## (stubble, chevron & handlebar mustaches, goatee/Van Dyke, boxed beard, mutton chops, lumberjack & Viking beards).
static func create_facial_preset(style: FacialStyle, p_melanin: float = 0.50, p_redness: float = 0.28) -> StrandHairProfile:
	var p := StrandHairProfile.new()
	p.is_facial_hair = true
	p.facial_style = style
	p.melanin = p_melanin
	p.melanin_redness = p_redness
	p.groom_seed = 9103 + int(style) * 211
	# Facial hair fibers are naturally coarser, slightly rougher, and have richer curl/frizz than scalp hair
	p.roughness = 0.36
	p.azimuthal_roughness = 0.48
	p.melanin_variation = 0.20
	p.tip_sun_bleach = 0.06
	p.root_ao_strength = 0.42
	p.density_ao_strength = 0.32
	p.macro_normal_blend = 0.48
	p.min_pixel_width = 0.92
	p.alpha_hash_scale = 0.52
	p.inertia_follow_linear = 0.35
	p.inertia_follow_angular = 0.45

	match style:
		FacialStyle.STUBBLE_HEAVY:
			# A few days of growth.
			p.guide_count = 224
			p.render_strand_count = 20480
			p.strand_length = 0.0028
			p.length_variance = 0.35
			p.root_radius = 7e-05
			p.tip_taper = 0.65
			p.micro_frizz = 0.0001
			p.flyaway_ratio = 0.0
			p.tuft_count = 3000
			p.tuft_pull = 0.0
			p.tuft_lean = 0.18
			p.strand_lean = 0.28
			p.canopy_depth = 0.5
			p.undercoat_strength = 0.34
			p.wave_amplitude = 0.0
			p.curl_radius = 0.0
			p.gravity_scale = 0.04
			p.velocity_damping = 0.34
			p.global_shape_stiffness = 0.94
			p.global_shape_range = 1.0
			p.local_shape_stiffness = 0.94
			p.volume_preservation = 0.0
			p.inter_strand_friction = 0.06
			p.aero_drag_perpendicular = 0.15
			p.roughness = 0.44
			p.root_ao_strength = 0.22
			p.min_pixel_width = 0.80
			p.lod_segment_counts = PackedInt32Array([3, 3, 2, 2])

		FacialStyle.CHEVRON_MUSTACHE:
			# Thick mustache, combed down over the upper lip.
			p.guide_count = 128
			p.render_strand_count = 8192
			p.strand_length = 0.015
			p.length_variance = 0.22
			p.root_radius = 0.0001
			p.tip_taper = 0.45
			p.wave_amplitude = 0.0004
			p.curl_radius = 0.0004
			p.micro_frizz = 0.0003
			p.flyaway_ratio = 0.03
			p.flyaway_amplitude = 0.0015
			p.tuft_count = 240
			p.tuft_pull = 0.35
			p.tuft_lean = 0.12
			p.strand_lean = 0.12
			p.canopy_depth = 2.2
			p.undercoat_strength = 0.6
			p.wave_frequency = 1.1
			p.curl_turns = 0.8
			p.gravity_scale = 0.16
			p.velocity_damping = 0.26
			p.global_shape_stiffness = 0.84
			p.global_shape_range = 0.95
			p.local_shape_stiffness = 0.88
			p.volume_preservation = 0.04
			p.inter_strand_friction = 0.15
			p.lod_segment_counts = PackedInt32Array([6, 4, 3, 2])

		FacialStyle.HANDLEBAR_MUSTACHE:
			# Waxed to both sides, with tips that curl up.
			p.guide_count = 160
			p.render_strand_count = 8192
			p.strand_length = 0.056
			p.length_variance = 0.05
			p.root_radius = 0.0001
			p.tip_taper = 0.35
			p.wave_amplitude = 0.0
			p.curl_radius = 0.0003
			p.micro_frizz = 0.0002
			p.flyaway_ratio = 0.0
			p.flyaway_amplitude = 0.0015
			p.tuft_count = 160
			p.tuft_pull = 0.3
			p.tuft_lean = 0.0
			p.strand_lean = 0.012
			p.canopy_depth = 2.0
			p.undercoat_strength = 0.6
			p.wave_frequency = 1.2
			p.curl_turns = 1.0
			p.gravity_scale = 0.10
			p.velocity_damping = 0.22
			p.global_shape_stiffness = 0.72
			p.global_shape_range = 0.92
			p.local_shape_stiffness = 0.90
			p.volume_preservation = 0.05
			p.inter_strand_friction = 0.20
			p.lod_segment_counts = PackedInt32Array([10, 7, 4, 3])

		FacialStyle.GOATEE_VAN_DYKE:
			# Mustache and chin in one rounded outline, bare cheeks.
			p.guide_count = 192
			p.render_strand_count = 14336
			p.strand_length = 0.02
			p.length_variance = 0.24
			p.root_radius = 0.00011
			p.tip_taper = 0.4
			p.wave_amplitude = 0.001
			p.curl_radius = 0.0007
			p.micro_frizz = 0.0005
			p.flyaway_ratio = 0.04
			p.flyaway_amplitude = 0.002
			p.tuft_count = 480
			p.tuft_pull = 0.4
			p.tuft_lean = 0.18
			p.strand_lean = 0.14
			p.canopy_depth = 2.2
			p.undercoat_strength = 0.62
			p.wave_frequency = 1.4
			p.curl_turns = 1.0
			p.gravity_scale = 0.22
			p.velocity_damping = 0.24
			p.global_shape_stiffness = 0.78
			p.global_shape_range = 0.92
			p.local_shape_stiffness = 0.84
			p.volume_preservation = 0.06
			p.inter_strand_friction = 0.18
			p.lod_segment_counts = PackedInt32Array([6, 5, 3, 2])

		FacialStyle.SHORT_BOXED_BEARD:
			# 18 mm at the chin, 5 mm at the cheek line.
			p.guide_count = 288
			p.render_strand_count = 32768
			p.strand_length = 0.018
			p.length_variance = 0.26
			p.root_radius = 0.0001
			p.tip_taper = 0.4
			p.wave_amplitude = 0.001
			p.curl_radius = 0.0007
			p.micro_frizz = 0.0005
			p.flyaway_ratio = 0.04
			p.flyaway_amplitude = 0.002
			p.tuft_count = 1500
			p.tuft_pull = 0.42
			p.tuft_lean = 0.2
			p.strand_lean = 0.15
			p.canopy_depth = 2.2
			p.undercoat_strength = 0.6
			p.wave_frequency = 1.6
			p.curl_turns = 1.3
			p.gravity_scale = 0.24
			p.velocity_damping = 0.24
			p.global_shape_stiffness = 0.76
			p.global_shape_range = 0.90
			p.local_shape_stiffness = 0.82
			p.volume_preservation = 0.08
			p.inter_strand_friction = 0.20
			p.lod_segment_counts = PackedInt32Array([6, 5, 3, 2])

		FacialStyle.MUTTON_CHOPS:
			# Flared sideburns that run into the mustache, bare chin.
			p.guide_count = 224
			p.render_strand_count = 26624
			p.strand_length = 0.034
			p.length_variance = 0.26
			p.root_radius = 0.00011
			p.tip_taper = 0.35
			p.wave_amplitude = 0.0018
			p.curl_radius = 0.0012
			p.micro_frizz = 0.0008
			p.flyaway_ratio = 0.05
			p.flyaway_amplitude = 0.003
			p.tuft_count = 800
			p.tuft_pull = 0.45
			p.tuft_lean = 0.2
			p.strand_lean = 0.14
			p.canopy_depth = 2.4
			p.undercoat_strength = 0.62
			p.wave_frequency = 1.8
			p.curl_turns = 1.5
			p.gravity_scale = 0.42
			p.velocity_damping = 0.18
			p.global_shape_stiffness = 0.54
			p.global_shape_range = 0.78
			p.local_shape_stiffness = 0.68
			p.volume_preservation = 0.16
			p.inter_strand_friction = 0.24
			p.lod_segment_counts = PackedInt32Array([8, 6, 4, 3])

		FacialStyle.FULL_LUMBERJACK:
			# Full, wavy, 10 cm at the chin.
			p.guide_count = 288
			p.render_strand_count = 32768
			p.strand_length = 0.095
			p.length_variance = 0.24
			p.root_radius = 0.00011
			p.tip_taper = 0.3
			p.wave_amplitude = 0.004
			p.curl_radius = 0.0022
			p.micro_frizz = 0.0014
			p.flyaway_ratio = 0.06
			p.flyaway_amplitude = 0.006
			p.tuft_count = 620
			p.tuft_pull = 0.7
			p.tuft_lean = 0.3
			p.strand_lean = 0.16
			p.canopy_depth = 2.4
			p.undercoat_strength = 0.7
			p.wave_frequency = 2.2
			p.curl_turns = 2.4
			p.gravity_scale = 0.85
			p.velocity_damping = 0.12
			p.global_shape_stiffness = 0.30
			p.global_shape_range = 0.55
			p.local_shape_stiffness = 0.44
			p.volume_preservation = 0.06
			p.inter_strand_friction = 0.32
			p.aero_drag_perpendicular = 1.25
			p.lod_segment_counts = PackedInt32Array([12, 8, 5, 3])

		FacialStyle.VIKING_LONG_BEARD:
			# 25 cm, gathered into two tails.
			p.guide_count = 288
			p.render_strand_count = 32768
			p.strand_length = 0.255
			p.length_variance = 0.18
			p.root_radius = 0.00011
			p.tip_taper = 0.3
			p.wave_amplitude = 0.006
			p.curl_radius = 0.003
			p.micro_frizz = 0.0016
			p.flyaway_ratio = 0.05
			p.flyaway_amplitude = 0.008
			p.tuft_count = 480
			p.tuft_pull = 0.8
			p.tuft_lean = 0.3
			p.strand_lean = 0.14
			p.canopy_depth = 2.4
			p.undercoat_strength = 0.7
			p.wave_frequency = 2.4
			p.curl_turns = 2.6
			p.gravity_scale = 1.08
			p.velocity_damping = 0.085
			p.global_shape_stiffness = 0.18
			p.global_shape_range = 0.36
			p.local_shape_stiffness = 0.26
			p.volume_preservation = 0.06
			p.inter_strand_friction = 0.30
			p.aero_drag_perpendicular = 1.45
			p.lod_segment_counts = PackedInt32Array([24, 12, 6, 4])

	return p
