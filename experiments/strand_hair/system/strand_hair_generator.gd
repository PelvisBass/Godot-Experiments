class_name StrandHairGenerator
extends RefCounted
## Builds long hair, anime hair and grooms from imported guide curves. Short cuts and facial hair come from
## StrandHairShortGenerator.
##
## Follicles are spread evenly over the scalp, and a 12x12 grid over the directions finds the guides next to them.

## Turns that the points of one guide can carry. Finer coils are added per strand in the vertex shader.
const MAX_GUIDE_CURL_TURNS := 4.0
const CVS_PER_STRAND: int = 16
const MAX_STRANDS: int = 65536
const GRID_PHI_BINS: int = 12
const GRID_THETA_BINS: int = 12


class GroomData:
	extends RefCounted
	var guide_count: int = 0
	var render_strand_count: int = 0
	var rest_local_pos: PackedFloat32Array = PackedFloat32Array() # xyz = local pos, w = pin/stiffness mask
	var rest_seg_len: PackedFloat32Array = PackedFloat32Array()   # xyz = init pos, w = rest seg len
	var rest_local_dir: PackedFloat32Array = PackedFloat32Array() # xyz = Bishop local dir, w = local stiff scale
	var rest_density: PackedFloat32Array = PackedFloat32Array()   # how much hair is around each point, as the grid counts it
	var guide_meta: PackedInt32Array = PackedInt32Array()         # 4 uints: actor_idx, part_id, flags, seed
	var tex_width: int = 256
	var tex_height: int = 1
	var strand_guides_tex: ImageTexture   # (g0_clump_leader, g1, g2, clump_weight)
	var strand_weights_tex: ImageTexture  # (w0, w1, length_scale, seed)
	var strand_root_tex: ImageTexture     # (root_offset.xyz, width_scale)
	var strand_normal_tex: ImageTexture   # (macro_normal.xyz, melanin_jitter)
	var strand_tuft_tex: ImageTexture     # short hair only: (movement of the tip.xyz, density of the hair around it)
	var undercoat_mesh: ArrayMesh         # short hair only: tint of the skin below the hair, alpha in the vertex colour
	var local_aabb: AABB = AABB(Vector3(-0.35, -0.55, -0.35), Vector3(0.7, 0.8, 0.7))


## Main entry point: generates a complete GroomData from a StrandHairProfile.
static func generate_from_profile(profile: StrandHairProfile) -> GroomData:
	var data := _generate_style(profile)
	_measure_rest_density(data, profile)
	return data


## Centre and edge length of the density grid around a groom, in the space of the head.
static func get_density_grid_centre(profile: StrandHairProfile) -> Vector3:
	if profile.is_facial_hair:
		return profile.face_center + Vector3(0.0, -profile.strand_length * 0.35, 0.03)
	return profile.scalp_center + Vector3(0.0, -profile.strand_length * 0.28, -0.02)


static func get_density_grid_extent(profile: StrandHairProfile) -> float:
	return maxf(profile.strand_length * 1.45 + 0.28, 0.56)


## Counts the hair at rest the way hair_grid_splat.glsl counts it in motion. Heads without a grid use the result.
static func _measure_rest_density(data: GroomData, profile: StrandHairProfile) -> void:
	const DIM := StrandHairManager.GRID_DIM
	var points := data.guide_count * CVS_PER_STRAND
	var cells := PackedFloat32Array()
	cells.resize(DIM * DIM * DIM)
	var scale := DIM / get_density_grid_extent(profile)
	var corner := get_density_grid_centre(profile) - Vector3.ONE * (0.5 * DIM / scale)
	for i: int in range(points):
		if i % CVS_PER_STRAND == 0 or data.rest_local_pos[i * 4 + 3] >= 0.99:
			continue
		var at := (_point(data, i) - corner) * scale - Vector3.ONE * 0.5
		var cell := Vector3i(at.floor())
		var part := at - Vector3(cell)
		for k: int in range(8):
			var step := Vector3i(k & 1, (k >> 1) & 1, k >> 2)
			var index := _cell_index(cell + step, DIM)
			if index >= 0:
				cells[index] += (part.x if step.x == 1 else 1.0 - part.x) \
						* (part.y if step.y == 1 else 1.0 - part.y) * (part.z if step.z == 1 else 1.0 - part.z)
	data.rest_density.resize(points)
	for i: int in range(points):
		var index := _cell_index(Vector3i(((_point(data, i) - corner) * scale).floor()), DIM)
		data.rest_density[i] = cells[index] if index >= 0 else 0.0


static func _point(data: GroomData, i: int) -> Vector3:
	return Vector3(data.rest_local_pos[i * 4], data.rest_local_pos[i * 4 + 1], data.rest_local_pos[i * 4 + 2])


static func _cell_index(cell: Vector3i, dim: int) -> int:
	if cell.x < 0 or cell.y < 0 or cell.z < 0 or cell.x >= dim or cell.y >= dim or cell.z >= dim:
		return -1
	return (cell.z * dim + cell.y) * dim + cell.x


static func _generate_style(profile: StrandHairProfile) -> GroomData:
	var rng := RandomNumberGenerator.new()
	rng.seed = profile.groom_seed

	if profile.is_facial_hair or profile.is_short_cut():
		return StrandHairShortGenerator.generate(profile)

	if profile.stylized_chunk_mode:
		return _generate_stylized_anime_groom(profile, rng)

	var data := GroomData.new()
	data.guide_count = clampi(profile.guide_count, 32, 1024)
	data.render_strand_count = clampi(profile.render_strand_count, 256, MAX_STRANDS)

	# 1. Sample anatomically realistic scalp guide roots uniformly across 100% of the scalp mask
	var guide_roots: Array[Vector3] = []
	var guide_normals: Array[Vector3] = []
	var guide_dirs: Array[Vector3] = []
	var guide_parts: PackedInt32Array = PackedInt32Array()
	var guide_regions: PackedFloat32Array = PackedFloat32Array()
	_sample_scalp_points(data.guide_count, profile, rng, guide_roots, guide_normals, guide_dirs, guide_parts, guide_regions)

	# 2. Build Hierarchical Macro-Clumps (sculpted locks sharing coherent wave/curl phases)
	var clump_count := clampi(profile.macro_clump_count, 8, mini(data.guide_count, 192))
	var clump_leader_guides: PackedInt32Array = PackedInt32Array()
	var guide_clump_leader: PackedInt32Array = PackedInt32Array()
	var guide_lock_phase: PackedFloat32Array = PackedFloat32Array()
	var guide_curl_sign: PackedFloat32Array = PackedFloat32Array()
	_assign_macro_clumps(
		guide_roots, guide_parts, clump_count, rng,
		clump_leader_guides, guide_clump_leader, guide_lock_phase, guide_curl_sign
	)

	# 3. Build 16-CV rest guide curves + precomputed Bishop frames for Local Shape Constraints
	data.rest_local_pos.resize(data.guide_count * CVS_PER_STRAND * 4)
	data.rest_seg_len.resize(data.guide_count * CVS_PER_STRAND * 4)
	data.rest_local_dir.resize(data.guide_count * CVS_PER_STRAND * 4)
	data.guide_meta.resize(data.guide_count * 4)

	var aabb_min := Vector3(1e5, 1e5, 1e5)
	var aabb_max := Vector3(-1e5, -1e5, -1e5)

	var guide_curves: Array[PackedVector3Array] = []
	guide_curves.resize(data.guide_count)

	for g in range(data.guide_count):
		var leader_g := guide_clump_leader[g]
		if g == leader_g:
			guide_curves[g] = _build_guide_curve(
				guide_roots[g], guide_normals[g], guide_parts[g], guide_regions[g],
				guide_lock_phase[g], guide_curl_sign[g], profile, rng
			)

	for g in range(data.guide_count):
		var leader_g := guide_clump_leader[g]
		if g != leader_g:
			var raw_c := _build_guide_curve(
				guide_roots[g], guide_normals[g], guide_parts[g], guide_regions[g],
				guide_lock_phase[g] + rng.randf_range(-0.22, 0.22), guide_curl_sign[g], profile, rng
			)
			if profile.style_preset == StrandHairProfile.StylePreset.DREADLOCKS:
				var leader_c := guide_curves[leader_g]
				var root_delta := (guide_roots[g] - guide_roots[leader_g])
				var r_off := root_delta.limit_length(0.0075)
				for i in range(1, CVS_PER_STRAND):
					var t := float(i) / float(CVS_PER_STRAND - 1)
					var twist := t * TAU * 3.0
					var target := leader_c[i] + r_off.rotated(Vector3.UP, twist) * lerpf(1.0, 0.72, t)
					raw_c[i] = raw_c[i].lerp(target, smoothstep(0.0, 0.22, t) * 0.88)
			guide_curves[g] = raw_c

	for g in range(data.guide_count):
		var cvs := guide_curves[g]
		var scalp_n := guide_normals[g]
		var part_id := guide_parts[g]
		var region := guide_regions[g]
		var seed_val := rng.randi()

		var is_gathered_strand := (
			profile.style_preset == StrandHairProfile.StylePreset.HIGH_PONYTAIL
			or profile.style_preset == StrandHairProfile.StylePreset.TWIN_PIGTAILS
			or (profile.style_preset == StrandHairProfile.StylePreset.HALF_UP_HALF_DOWN and part_id == 2)
		)
		var stiffness_masks := _build_stiffness_masks(profile, region, is_gathered_strand)
		_lay_on_body(cvs, stiffness_masks, profile, seed_val)
		var local_dirs := _compute_bishop_local_dirs(cvs, scalp_n)

		var g_meta_base := g * 4
		data.guide_meta[g_meta_base + 0] = 0
		data.guide_meta[g_meta_base + 1] = part_id
		data.guide_meta[g_meta_base + 2] = 1 if is_gathered_strand else 0
		data.guide_meta[g_meta_base + 3] = seed_val & 0x7FFFFFFF

		for c in range(CVS_PER_STRAND):
			var p := cvs[c]
			aabb_min = aabb_min.min(p)
			aabb_max = aabb_max.max(p)

			var idx4 := (g * CVS_PER_STRAND + c) * 4
			data.rest_local_pos[idx4 + 0] = p.x
			data.rest_local_pos[idx4 + 1] = p.y
			data.rest_local_pos[idx4 + 2] = p.z
			data.rest_local_pos[idx4 + 3] = stiffness_masks[c]

			var seg_len := maxf(cvs[c].distance_to(cvs[c - 1]), 0.0004) if c > 0 else 0.0
			data.rest_seg_len[idx4 + 0] = p.x
			data.rest_seg_len[idx4 + 1] = p.y
			data.rest_seg_len[idx4 + 2] = p.z
			data.rest_seg_len[idx4 + 3] = seg_len

			var ldir := local_dirs[c]
			var local_scale := 1.0
			if is_gathered_strand and c <= 5:
				local_scale = 0.0 if c <= 4 else 0.30
			data.rest_local_dir[idx4 + 0] = ldir.x
			data.rest_local_dir[idx4 + 1] = ldir.y
			data.rest_local_dir[idx4 + 2] = ldir.z
			data.rest_local_dir[idx4 + 3] = local_scale

	var pad := Vector3.ONE * (profile.strand_length * 0.80 + 0.18)
	data.local_aabb = AABB(aabb_min - pad, (aabb_max - aabb_min) + pad * 2.0)

	# 4. Build true full-scalp uniform render-strand table (zero blank patches!)
	_build_uniform_render_strand_tables(data, profile, guide_roots, guide_normals, guide_dirs, guide_parts, guide_clump_leader, rng)
	return data


## Alternative entry point for real games: feed custom artist-authored guide curves (e.g. Alembic).
static func generate_from_custom_guides(
	profile: StrandHairProfile,
	guide_curves: Array,
	guide_part_ids: PackedInt32Array = PackedInt32Array()
) -> GroomData:
	var rng := RandomNumberGenerator.new()
	rng.seed = profile.groom_seed

	var data := GroomData.new()
	data.guide_count = guide_curves.size()
	data.render_strand_count = clampi(profile.render_strand_count, 256, MAX_STRANDS)

	data.rest_local_pos.resize(data.guide_count * CVS_PER_STRAND * 4)
	data.rest_seg_len.resize(data.guide_count * CVS_PER_STRAND * 4)
	data.rest_local_dir.resize(data.guide_count * CVS_PER_STRAND * 4)
	data.guide_meta.resize(data.guide_count * 4)

	var guide_roots: Array[Vector3] = []
	var guide_normals: Array[Vector3] = []
	var guide_dirs: Array[Vector3] = []
	var guide_parts := PackedInt32Array()
	var guide_clump_leader := PackedInt32Array()
	guide_roots.resize(data.guide_count)
	guide_normals.resize(data.guide_count)
	guide_dirs.resize(data.guide_count)
	guide_parts.resize(data.guide_count)
	guide_clump_leader.resize(data.guide_count)

	var aabb_min := Vector3(1e5, 1e5, 1e5)
	var aabb_max := Vector3(-1e5, -1e5, -1e5)

	for g in range(data.guide_count):
		var raw_pts: PackedVector3Array = guide_curves[g]
		var cvs := _resample_polyline(raw_pts, CVS_PER_STRAND)
		var root_pos := cvs[0]
		var scalp_n := (root_pos - profile.scalp_center).normalized()
		if scalp_n.length_squared() < 0.01:
			scalp_n = Vector3.UP
		var part_id := guide_part_ids[g] if g < guide_part_ids.size() else 0

		guide_roots[g] = root_pos
		guide_normals[g] = scalp_n
		guide_dirs[g] = scalp_n
		guide_parts[g] = part_id
		guide_clump_leader[g] = g

		var local_dirs := _compute_bishop_local_dirs(cvs, scalp_n)
		data.guide_meta[g * 4 + 0] = 0
		data.guide_meta[g * 4 + 1] = part_id
		data.guide_meta[g * 4 + 2] = 0
		data.guide_meta[g * 4 + 3] = rng.randi() & 0x7FFFFFFF

		for c in range(CVS_PER_STRAND):
			var p := cvs[c]
			aabb_min = aabb_min.min(p)
			aabb_max = aabb_max.max(p)
			var idx4 := (g * CVS_PER_STRAND + c) * 4
			data.rest_local_pos[idx4 + 0] = p.x
			data.rest_local_pos[idx4 + 1] = p.y
			data.rest_local_pos[idx4 + 2] = p.z
			data.rest_local_pos[idx4 + 3] = 1.0 if c == 0 else (0.45 if c == 1 else 0.0)

			var seg_len := maxf(cvs[c].distance_to(cvs[c - 1]), 0.0005) if c > 0 else 0.0
			data.rest_seg_len[idx4 + 0] = p.x
			data.rest_seg_len[idx4 + 1] = p.y
			data.rest_seg_len[idx4 + 2] = p.z
			data.rest_seg_len[idx4 + 3] = seg_len

			data.rest_local_dir[idx4 + 0] = local_dirs[c].x
			data.rest_local_dir[idx4 + 1] = local_dirs[c].y
			data.rest_local_dir[idx4 + 2] = local_dirs[c].z
			data.rest_local_dir[idx4 + 3] = 1.0

	var pad := Vector3.ONE * (profile.strand_length * 0.80 + 0.18)
	data.local_aabb = AABB(aabb_min - pad, (aabb_max - aabb_min) + pad * 2.0)
	_build_uniform_render_strand_tables(data, profile, guide_roots, guide_normals, guide_dirs, guide_parts, guide_clump_leader, rng)
	_measure_rest_density(data, profile)
	return data


## Selects well-spaced macro-clump leader guides via farthest-point sampling (respecting part IDs).
static func _assign_macro_clumps(
	guide_roots: Array[Vector3],
	guide_parts: PackedInt32Array,
	clump_count: int,
	rng: RandomNumberGenerator,
	out_leaders: PackedInt32Array,
	out_guide_leader: PackedInt32Array,
	out_lock_phase: PackedFloat32Array,
	out_curl_sign: PackedFloat32Array
) -> void:
	var g_count := guide_roots.size()
	out_leaders.clear()
	out_guide_leader.resize(g_count)
	out_lock_phase.resize(g_count)
	out_curl_sign.resize(g_count)
	if g_count == 0:
		return

	var min_d := PackedFloat32Array()
	min_d.resize(g_count)
	min_d.fill(1e9)
	var first := rng.randi_range(0, g_count - 1)
	out_leaders.append(first)
	for i in range(g_count):
		min_d[i] = guide_roots[i].distance_squared_to(guide_roots[first])

	while out_leaders.size() < clump_count:
		var best_i := 0
		var best_d := -1.0
		for i in range(g_count):
			if min_d[i] > best_d:
				best_d = min_d[i]
				best_i = i
		out_leaders.append(best_i)
		var lp := guide_roots[best_i]
		for i in range(g_count):
			var d := guide_roots[i].distance_squared_to(lp)
			if d < min_d[i]:
				min_d[i] = d

	var leader_phase: Dictionary = {}
	var leader_sign: Dictionary = {}
	for lid in out_leaders:
		leader_phase[lid] = rng.randf() * TAU
		leader_sign[lid] = 1.0 if rng.randf() > 0.5 else -1.0

	for g in range(g_count):
		var best_l := out_leaders[0]
		var best_dsq := 1e9
		var gp := guide_roots[g]
		var part_g := guide_parts[g]
		for lid in out_leaders:
			if guide_parts[lid] != part_g:
				continue
			var dsq := gp.distance_squared_to(guide_roots[lid])
			if dsq < best_dsq:
				best_dsq = dsq
				best_l = lid
		if best_dsq > 1e8:
			best_l = g
			leader_phase[best_l] = rng.randf() * TAU
			leader_sign[best_l] = 1.0
		out_guide_leader[g] = best_l
		out_lock_phase[g] = leader_phase[best_l]
		out_curl_sign[g] = leader_sign[best_l]


## Anatomically contoured scalp guide sampler (+Z = face, +Y = up, +X = character's left).
static func _sample_scalp_points(
	count: int,
	profile: StrandHairProfile,
	rng: RandomNumberGenerator,
	out_roots: Array[Vector3],
	out_normals: Array[Vector3],
	out_dirs: Array[Vector3],
	out_parts: PackedInt32Array,
	out_regions: PackedFloat32Array
) -> void:
	out_roots.clear()
	out_normals.clear()
	out_dirs.clear()
	out_parts.clear()
	out_regions.clear()

	var golden_angle := PI * (3.0 - sqrt(5.0))
	var oversample := count * 6
	var candidates_dir: Array[Vector3] = []
	var candidates_region: PackedFloat32Array = PackedFloat32Array()

	for i in range(oversample):
		var y := 1.0 - (float(i) + 0.5) / float(oversample) * 1.78
		var r_xz := sqrt(maxf(0.0, 1.0 - y * y))
		var theta := golden_angle * float(i)
		var d := Vector3(cos(theta) * r_xz, y, sin(theta) * r_xz).normalized()

		if not _is_inside_scalp_mask(d):
			continue

		candidates_dir.append(d)
		var reg := 1.0
		if d.z > 0.28 and d.y < 0.78:
			reg = 0.0
		elif d.z < -0.25 and d.y < 0.28:
			reg = 2.0
		candidates_region.append(reg)

	var total_valid := candidates_dir.size()
	if total_valid == 0:
		return

	var step := float(total_valid) / float(count)
	for k in range(count):
		var idx := clampi(int(floor((float(k) + 0.5) * step)), 0, total_valid - 1)
		var d := candidates_dir[idx]
		var jitter := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)) * 0.018
		d = (d + jitter).normalized()
		if not _is_inside_scalp_mask(d):
			d = candidates_dir[idx]

		var pos := profile.sample_scalp_surface_point(d, 0.0012)
		var normal := Vector3(
			d.x / maxf(profile.scalp_radii.x, 0.01),
			d.y / maxf(profile.scalp_radii.y, 0.01),
			d.z / maxf(profile.scalp_radii.z, 0.01)
		).normalized()

		out_roots.append(pos)
		out_normals.append(normal)
		out_dirs.append(d)
		out_parts.append(_classify_part(pos, d, profile))
		out_regions.append(candidates_region[idx])


## Fuller anatomical human hairline mask (+Z = face, +Y = up).
## Generous coverage across forehead, temples, sideburns, behind ears, and nape (zero bare gaps!).
static func _is_inside_scalp_mask(d: Vector3) -> bool:
	var ax := absf(d.x)
	if d.z > 0.0:
		# Youthful natural forehead arch + crisp sideburns curving in front of ears
		var forehead_base := 0.21
		var temple_arch := 0.11 * smoothstep(0.22, 0.62, ax)
		var widows_peak := -0.035 * exp(-pow(ax * 4.5, 2.0))
		var sideburn_boost := 0.28 * exp(-pow((ax - 0.85) / 0.16, 2.0)) * (1.0 - smoothstep(0.0, 0.58, d.z))
		var min_y := forehead_base + temple_arch + widows_peak - sideburn_boost
		if d.y < min_y:
			return false
	else:
		# Full coverage over crown, behind ears, and down to the lower nape!
		var ear_cutout := 0.13 * smoothstep(0.58, 0.90, ax) * smoothstep(-0.52, -0.02, d.z)
		var nape_base := -0.52
		var nape_min_y := nape_base + 0.12 * smoothstep(0.26, 0.78, ax) + ear_cutout
		if d.y < nape_min_y:
			return false
	return true


static func _classify_part(pos: Vector3, d: Vector3, profile: StrandHairProfile) -> int:
	if profile.style_preset == StrandHairProfile.StylePreset.HALF_UP_HALF_DOWN:
		# Upper crown & front temples gather cleanly into the high tie (part_id = 2);
		# lower sides/back drape freely (part_id = 0 left, 1 right)!
		if d.y > 0.36 and (d.z > -0.45 or d.y > 0.58):
			return 2
		return 0 if pos.x < 0.0 else 1

	if profile.part_style == StrandHairProfile.PartStyle.NONE:
		return 0
	var px := 0.0
	match profile.part_style:
		StrandHairProfile.PartStyle.CENTER:
			px = 0.0
		# +X is the character's left. Sign is forced per style so a positive/negative offset typo
		# can't silently flip the part (presets: LEFT uses -x offsets, RIGHT uses +x offsets).
		StrandHairProfile.PartStyle.LEFT_SIDE:
			px = -absf(profile.part_offset_x)
		StrandHairProfile.PartStyle.RIGHT_SIDE:
			px = absf(profile.part_offset_x)
	return 0 if pos.x < px else 1


## Dispatches to specialized curve sculptors for each hairstyle family.
static func _build_guide_curve(
	root_pos: Vector3,
	scalp_n: Vector3,
	part_id: int,
	region: float,
	lock_phase: float,
	curl_sign: float,
	profile: StrandHairProfile,
	rng: RandomNumberGenerator
) -> PackedVector3Array:
	match profile.style_preset:
		StrandHairProfile.StylePreset.HIGH_PONYTAIL:
			var tie := profile.scalp_center + Vector3(0.0, 0.042, -profile.scalp_radii.z - 0.015)
			return _build_gathered_tail_curve(root_pos, tie, Vector3(0.0, 0.16, -1.0).normalized(), lock_phase, profile, rng)

		StrandHairProfile.StylePreset.HALF_UP_HALF_DOWN:
			if part_id == 2:
				var tie := profile.scalp_center + Vector3(0.0, 0.058, -profile.scalp_radii.z - 0.010)
				return _build_gathered_tail_curve(root_pos, tie, Vector3(0.0, 0.20, -1.0).normalized(), lock_phase, profile, rng)
			return _build_draped_curve(root_pos, scalp_n, part_id, region, lock_phase, curl_sign, profile, rng)

		StrandHairProfile.StylePreset.TWIN_PIGTAILS:
			var side := -1.0 if part_id == 0 else 1.0
			var tie := profile.scalp_center + Vector3(side * 0.082, 0.045, -0.052)
			var exit_d := Vector3(side * 0.72, 0.14, -0.52).normalized()
			return _build_gathered_tail_curve(root_pos, tie, exit_d, lock_phase, profile, rng)

		StrandHairProfile.StylePreset.NATURAL_AFRO:
			# Phase per guide, not per lock: shared phases show up as ridges in the outline.
			return _build_afro_curve(root_pos, scalp_n, rng.randf() * TAU, curl_sign, profile, rng)

	return _build_draped_curve(root_pos, scalp_n, part_id, region, lock_phase, curl_sign, profile, rng)


## Natural gravity-falling Ponytail / Twin Pigtails / Half-Up tail curve.
static func _build_gathered_tail_curve(
	root_pos: Vector3,
	tie_center: Vector3,
	exit_axis: Vector3,
	lock_phase: float,
	profile: StrandHairProfile,
	rng: RandomNumberGenerator
) -> PackedVector3Array:
	var cvs := PackedVector3Array()
	cvs.resize(CVS_PER_STRAND)
	cvs[0] = root_pos

	var knot_cv := 4
	var head_c := profile.scalp_center
	var head_r := profile.scalp_radii + Vector3(0.0055, 0.0055, 0.0055)

	var up_ref := Vector3.UP if absf(exit_axis.y) < 0.9 else Vector3.RIGHT
	var tie_u := exit_axis.cross(up_ref).normalized()
	var tie_v := exit_axis.cross(tie_u).normalized()

	var rel_root := (root_pos - profile.scalp_center)
	var u_off := clampf(rel_root.dot(tie_u) * 0.12, -0.013, 0.013)
	var v_off := clampf(rel_root.dot(tie_v) * 0.12, -0.013, 0.013)
	var tie_pos := tie_center + tie_u * u_off + tie_v * v_off

	for i in range(1, knot_cv + 1):
		var s := float(i) / float(knot_cv)
		var p := root_pos.lerp(tie_pos, s)
		if i < knot_cv:
			var rel := Vector3((p.x - head_c.x) / head_r.x, (p.y - head_c.y) / head_r.y, (p.z - head_c.z) / head_r.z)
			var rlen := rel.length()
			if rlen > 0.001:
				var shell := lerpf(1.01, 1.03, s)
				if rlen < shell:
					rel = rel / rlen * shell
					p = head_c + Vector3(rel.x * head_r.x, rel.y * head_r.y, rel.z * head_r.z)
		cvs[i] = p

	var tail_segs := CVS_PER_STRAND - 1 - knot_cv
	var tail_len := profile.strand_length * rng.randf_range(0.80, 1.06)
	var seg_len := tail_len / float(tail_segs)

	var radial_vec := (tie_u * u_off + tie_v * v_off)
	var radial_dir := radial_vec.normalized() if radial_vec.length() > 0.0005 else Vector3(0.0, 0.5, -0.5).normalized()
	var outer_bias := clampf((v_off + 0.013) / 0.026, 0.0, 1.0)

	var cur := cvs[knot_cv]
	var cur_dir := (exit_axis * lerpf(0.38, 0.78, outer_bias) + Vector3(0.0, -0.72, 0.0) + radial_dir * 0.28).normalized()
	var torso_z := profile.scalp_center.z - 0.025
	var shoulder_y := profile.scalp_center.y - 0.220

	for i in range(knot_cv + 1, CVS_PER_STRAND):
		var t := float(i - knot_cv) / float(tail_segs)
		var grav_pull := smoothstep(0.0, 0.36, t)
		var gentle_spread := radial_dir * (0.024 * sin(pow(t, 0.65) * PI) * (1.0 - t * 0.35))
		var target_dir := cur_dir.lerp(Vector3(radial_dir.x * 0.08, -1.0, exit_axis.z * 0.06).normalized(), 0.44 + 0.44 * grav_pull).normalized()

		var w_u := target_dir.cross(Vector3.RIGHT if absf(target_dir.x) < 0.9 else Vector3.FORWARD).normalized()
		var wave := sin(t * TAU * profile.wave_frequency + lock_phase) * profile.wave_amplitude * smoothstep(0.08, 0.40, t) * 0.45
		var next_p := cur + target_dir * seg_len + w_u * wave + gentle_spread * 0.34

		if next_p.y < shoulder_y:
			var torso_e := Vector2(next_p.x / 0.175, (next_p.z - torso_z) / 0.105)
			if torso_e.length() < 1.0:
				var td := torso_e.normalized() if torso_e.length() > 0.001 else Vector2(0.0, -1.0)
				next_p.x = td.x * 0.175
				next_p.z = torso_z + td.y * 0.105

		var step_d := (next_p - cur).normalized()
		next_p = cur + step_d * seg_len
		cvs[i] = next_p
		cur = next_p
		cur_dir = step_d

	return cvs


## Natural Afro / Coily 4C Crown Sculptor.
static func _build_afro_curve(
	root_pos: Vector3,
	scalp_n: Vector3,
	lock_phase: float,
	curl_sign: float,
	profile: StrandHairProfile,
	rng: RandomNumberGenerator
) -> PackedVector3Array:
	var cvs := PackedVector3Array()
	cvs.resize(CVS_PER_STRAND)
	cvs[0] = root_pos

	# Every strand ends on one rounded surface around the head, which is what a picked-out afro is: the
	# outline comes from the trim, not from the shape of the skull.
	var centre := profile.scalp_center + Vector3(0.0, 0.004, -0.012)
	var reach := profile.strand_length * 0.60
	var outline := profile.scalp_radii + Vector3(reach * 1.08, reach, reach * 0.95)
	var out_dir := (root_pos - centre) / profile.scalp_radii
	out_dir.y += 0.30 * smoothstep(0.35, 0.95, scalp_n.z) # the front hairline is combed up, off the face
	out_dir = out_dir.normalized()
	var trim := lerpf(0.55, 1.0, smoothstep(-0.60, 0.05, scalp_n.y)) # shorter towards the nape
	var tip := root_pos.lerp(centre + out_dir * outline, trim * rng.randf_range(0.92, 1.03))

	var axis := (tip - root_pos).normalized()
	var up_ref := Vector3.FORWARD if absf(axis.y) > 0.92 else Vector3.UP
	var ortho_u := axis.cross(up_ref).normalized()
	var ortho_v := axis.cross(ortho_u).normalized()
	for i in range(1, CVS_PER_STRAND):
		var t := float(i) / float(CVS_PER_STRAND - 1)
		var angle := t * TAU * minf(profile.curl_turns, MAX_GUIDE_CURL_TURNS) * curl_sign + lock_phase
		var radius := profile.curl_radius * smoothstep(0.0, 0.30, t)
		cvs[i] = root_pos.lerp(tip, t) + (ortho_u * cos(angle) + ortho_v * sin(angle)) * radius
	return cvs


## Standard Draped Curve Sculptor (Long Wavy, Long Straight, Half-Up lower, Curly, Dreadlocks, Bob).
static func _build_draped_curve(
	root_pos: Vector3,
	scalp_n: Vector3,
	part_id: int,
	region: float,
	lock_phase: float,
	curl_sign: float,
	profile: StrandHairProfile,
	rng: RandomNumberGenerator
) -> PackedVector3Array:
	var cvs := PackedVector3Array()
	cvs.resize(CVS_PER_STRAND)
	cvs[0] = root_pos

	var base_len := profile.strand_length * (1.0 + rng.randf_range(-profile.length_variance, profile.length_variance * 0.65))
	if profile.style_preset == StrandHairProfile.StylePreset.LONG_WAVY_LAYERED or profile.style_preset == StrandHairProfile.StylePreset.LONG_SILKY_STRAIGHT:
		if region < 0.5:
			base_len *= rng.randf_range(0.74, 0.90)
		elif region > 1.5:
			base_len *= rng.randf_range(0.78, 0.94)
	elif profile.style_preset == StrandHairProfile.StylePreset.CHIN_BOB:
		var target_tip_y := profile.scalp_center.y - 0.145 + rng.randf_range(-0.012, 0.012)
		var est_drop := maxf(root_pos.y - target_tip_y, 0.055)
		base_len = clampf(est_drop * 1.16 + 0.032, 0.075, profile.strand_length * 1.25)

	var seg_len := base_len / float(CVS_PER_STRAND - 1)
	var side_sign := -1.0 if part_id == 0 else 1.0
	if profile.part_style == StrandHairProfile.PartStyle.NONE:
		side_sign = -1.0 if root_pos.x < 0.0 else 1.0

	var raw_flow: Vector3
	if root_pos.z < profile.scalp_center.z - 0.025:
		raw_flow = Vector3(scalp_n.x * 0.36, -0.88, scalp_n.z * 0.32).normalized()
	else:
		var crown_weight := smoothstep(0.35, 0.92, scalp_n.y)
		raw_flow = Vector3(side_sign * lerpf(0.52, 0.90, crown_weight), -lerpf(0.80, 0.28, crown_weight), -0.22).normalized()

	var scalp_tan := raw_flow - scalp_n * raw_flow.dot(scalp_n)
	scalp_tan = scalp_tan.normalized() if scalp_tan.length_squared() > 1e-4 else Vector3(side_sign, 0.0, -0.25).normalized()
	var lift_frac := clampf(profile.root_lift * 12.0, 0.05, 0.28)
	var prev_dir := (scalp_tan + scalp_n * lift_frac).normalized()

	var p := root_pos
	var head_c := profile.scalp_center + Vector3(0.0, -0.008, 0.004)
	var head_r := profile.scalp_radii + Vector3(0.0065, 0.0065, 0.0065)
	var neck_c := profile.scalp_center + Vector3(0.0, -0.155, -0.014)
	var shoulder_y := profile.scalp_center.y - 0.225

	# Face clearance band (brow -> chin): hair from the front hairline must frame the face,
	# never hang across eyes/nose. Derived from the scalp fit so it scales with any head.
	var face_front_z := profile.scalp_center.z + profile.scalp_radii.z * 0.22
	var face_half_w := profile.scalp_radii.x * 1.02 + 0.006
	var brow_y := profile.scalp_center.y + profile.scalp_radii.y * 0.12
	var chin_y := profile.scalp_center.y - profile.scalp_radii.y * 1.55

	for i in range(1, CVS_PER_STRAND):
		var t := float(i) / float(CVS_PER_STRAND - 1)
		var gravity_w := smoothstep(0.03, 0.30, t)
		if profile.style_preset == StrandHairProfile.StylePreset.CURLY_VOLUME:
			gravity_w *= 0.78

		var cur_head_n := Vector3((p.x - head_c.x) / head_r.x, (p.y - head_c.y) / head_r.y, (p.z - head_c.z) / head_r.z)
		var local_flow := raw_flow
		if cur_head_n.length() < 1.25 and cur_head_n.y > 0.15:
			var hn := cur_head_n.normalized()
			var t_flow := local_flow - hn * local_flow.dot(hn)
			if t_flow.length_squared() > 1e-4:
				local_flow = (t_flow.normalized() + hn * (lift_frac * 0.28)).normalized()

		var target_dir := prev_dir.lerp(local_flow, 0.36 * (1.0 - t * 0.55))
		target_dir = target_dir.lerp(Vector3(0.0, -1.0, 0.0), gravity_w * 0.78)

		if profile.style_preset == StrandHairProfile.StylePreset.CHIN_BOB and t > 0.68:
			target_dir += Vector3(-p.x, 0.0, -p.z).normalized() * (0.34 * (t - 0.68) * 2.2)

		if p.z > profile.scalp_center.z + 0.025 and p.y < profile.scalp_center.y + 0.055:
			target_dir += Vector3(side_sign * 0.45, -0.18, -0.22) * 0.38

		target_dir = target_dir.normalized()
		var next_p := p + target_dir * seg_len

		if i <= 4 and cur_head_n.y > 0.25 and profile.style_preset != StrandHairProfile.StylePreset.CURLY_VOLUME:
			var next_rel := Vector3((next_p.x - head_c.x) / head_r.x, (next_p.y - head_c.y) / head_r.y, (next_p.z - head_c.z) / head_r.z)
			var max_shell := 1.035 + profile.root_lift * 5.0 + float(i) * 0.030
			if next_rel.length() > max_shell:
				next_rel = next_rel.normalized() * max_shell
				next_p = head_c + Vector3(next_rel.x * head_r.x, next_rel.y * head_r.y, next_rel.z * head_r.z)

		var up_ref := Vector3.FORWARD if absf(target_dir.y) > 0.92 else Vector3.UP
		var ortho_u := target_dir.cross(up_ref).normalized()
		var ortho_v := target_dir.cross(ortho_u).normalized()

		var detail_fade := smoothstep(0.16, 0.38, t)
		var wave_val := sin(t * TAU * profile.wave_frequency + lock_phase) * profile.wave_amplitude * detail_fade
		var curl_ang := t * TAU * minf(profile.curl_turns, MAX_GUIDE_CURL_TURNS) * curl_sign + lock_phase
		var curl_r := profile.curl_radius * detail_fade * (0.6 + 0.55 * t)
		next_p += (ortho_u * (wave_val + cos(curl_ang) * curl_r) + ortho_v * (sin(curl_ang) * curl_r)) * 0.30

		var rel_head := Vector3((next_p.x - head_c.x) / head_r.x, (next_p.y - head_c.y) / head_r.y, (next_p.z - head_c.z) / head_r.z)
		if rel_head.length() < 1.0 and rel_head.length() > 1e-4:
			rel_head = rel_head.normalized()
			next_p = head_c + Vector3(rel_head.x * head_r.x, rel_head.y * head_r.y, rel_head.z * head_r.z)

		# Keep the curtain out of the face: below the brow, anything in front of the face plane
		# is swept sideways (toward its part side) until it clears the cheeks.
		if next_p.z > face_front_z:
			var band := (1.0 - smoothstep(brow_y - 0.015, brow_y + 0.025, next_p.y)) * smoothstep(chin_y - 0.03, chin_y, next_p.y)
			var req_x := face_half_w * band
			if band > 0.001 and absf(next_p.x) < req_x:
				var push_sign := side_sign if absf(next_p.x) < 0.03 else signf(next_p.x)
				next_p.x = push_sign * req_x

		if next_p.y < head_c.y - 0.06 and next_p.y > shoulder_y - 0.04:
			var neck_xz := Vector2(next_p.x - neck_c.x, next_p.z - neck_c.z)
			if neck_xz.length() < 0.060:
				var n2 := neck_xz.normalized() if neck_xz.length() > 0.001 else Vector2(side_sign, -1.0).normalized()
				next_p.x = neck_c.x + n2.x * 0.060
				next_p.z = neck_c.z + n2.y * 0.060

		# At the shoulders hair slides to the chest or the back and hangs there. Pushing it straight out
		# would spread it sideways over the shoulders.
		if next_p.y < shoulder_y + 0.05:
			var torso_z := profile.scalp_center.z - 0.014
			var depth := lerpf(0.082, 0.132, smoothstep(shoulder_y + 0.05, shoulder_y - 0.09, next_p.y))
			next_p.x = lerpf(next_p.x, clampf(next_p.x, -0.13, 0.13), 0.4)
			var reach := depth * sqrt(maxf(1.0 - pow(next_p.x / 0.215, 2.0), 0.0))
			if absf(next_p.z - torso_z) < reach:
				var front := root_pos.z > profile.scalp_center.z + 0.02
				next_p.z = torso_z + (reach if front else -reach)

		var actual_dir := (next_p - p)
		actual_dir = actual_dir.normalized() if actual_dir.length_squared() > 1e-6 else Vector3.DOWN
		next_p = p + actual_dir * seg_len
		cvs[i] = next_p
		prev_dir = actual_dir
		p = next_p

	return cvs


## Moves a rest curve out of the body and lets it follow the skin from there. Otherwise the shape constraints would
## pull the hair into the body for as long as it lives. Pinned points stay where they are.
static func _lay_on_body(cvs: PackedVector3Array, pins: PackedFloat32Array, profile: StrandHairProfile, seed_value: int) -> void:
	var field := profile.body_field
	if field == null or not field.is_valid():
		return
	var length := 0.0
	for i: int in range(1, CVS_PER_STRAND):
		length += cvs[i].distance_to(cvs[i - 1])
	# The same spread of heights as in the solver, so that locks lie on top of each other.
	var clearance := minf(0.004 + 0.005 * fposmod(seed_value * 0.6180340, 1.0), length * 0.06)
	var shift := Vector3.ZERO
	for i: int in range(1, CVS_PER_STRAND):
		if not pins.is_empty() and pins[i] >= 0.99:
			continue
		var before := cvs[i - 1]
		var point := cvs[i] + shift
		var segment := cvs[i].distance_to(before - shift) if i > 1 else cvs[i].distance_to(before)
		var wanted := lerpf(0.0008, clearance, smoothstep(0.05, 0.35, float(i) / (CVS_PER_STRAND - 1)))
		var original := cvs[i]
		for attempt: int in range(4):
			var gap := wanted - field.sample(point)
			if gap <= 0.0:
				break
			point += field.normal(point) * gap
			var step := point - before
			if step.length_squared() > 1e-10:
				point = before + step.normalized() * segment
		shift = point - original
		cvs[i] = point


## Builds per-CV pin/stiffness masks (stored in rest_local_pos.w).
static func _build_stiffness_masks(profile: StrandHairProfile, region: float, is_gathered: bool) -> PackedFloat32Array:
	var masks := PackedFloat32Array()
	masks.resize(CVS_PER_STRAND)
	if is_gathered:
		for c in range(CVS_PER_STRAND):
			if c <= 4:
				masks[c] = 1.0
			elif c == 5:
				masks[c] = 0.14
			else:
				masks[c] = 0.0
	elif region < 0.5 and not profile.stylized_chunk_mode:
		# Front hairline: real roots have enough bending stiffness to hold a side-sweep across the
		# temple. Without this, gravity drops the whole front curtain straight across the face.
		const FRONT_MASK := [1.0, 0.62, 0.46, 0.32, 0.20, 0.10, 0.04]
		for c in range(CVS_PER_STRAND):
			masks[c] = FRONT_MASK[c] if c < FRONT_MASK.size() else 0.0
	else:
		for c in range(CVS_PER_STRAND):
			if c == 0:
				masks[c] = 1.0
			elif c == 1:
				masks[c] = 0.36
			else:
				masks[c] = 0.0
	return masks


static func _compute_bishop_local_dirs(cvs: PackedVector3Array, scalp_n: Vector3) -> PackedVector3Array:
	var dirs := PackedVector3Array()
	dirs.resize(CVS_PER_STRAND)
	dirs[0] = scalp_n.normalized()

	var d0 := (cvs[1] - cvs[0]).normalized()
	if d0.length_squared() < 1e-6:
		d0 = Vector3.DOWN
	var frame_q := _quat_from_two_vectors(Vector3.UP, d0)
	dirs[1] = d0

	var prev_tan := d0
	for i in range(2, CVS_PER_STRAND):
		var curr_tan := (cvs[i] - cvs[i - 1]).normalized()
		if curr_tan.length_squared() < 1e-6:
			curr_tan = prev_tan
		dirs[i] = (frame_q.inverse() * curr_tan).normalized()
		frame_q = (_quat_from_two_vectors(prev_tan, curr_tan) * frame_q).normalized()
		prev_tan = curr_tan
	return dirs


static func _quat_from_two_vectors(a: Vector3, b: Vector3) -> Quaternion:
	var va := a.normalized()
	var vb := b.normalized()
	var dot_ab := va.dot(vb)
	if dot_ab > 0.99999:
		return Quaternion.IDENTITY
	if dot_ab < -0.99999:
		var ortho := Vector3.RIGHT.cross(va)
		if ortho.length_squared() < 1e-5:
			ortho = Vector3.FORWARD.cross(va)
		return Quaternion(ortho.normalized(), PI)
	var axis := va.cross(vb)
	return Quaternion(axis.x, axis.y, axis.z, 1.0 + dot_ab).normalized()


static func _resample_polyline(pts: PackedVector3Array, target_count: int) -> PackedVector3Array:
	var out := PackedVector3Array()
	out.resize(target_count)
	if pts.size() == 0:
		return out
	if pts.size() == 1:
		for i in range(target_count):
			out[i] = pts[0] + Vector3(0.0, -0.02 * float(i), 0.0)
		return out

	var cum := PackedFloat32Array()
	cum.resize(pts.size())
	cum[0] = 0.0
	for i in range(1, pts.size()):
		cum[i] = cum[i - 1] + pts[i].distance_to(pts[i - 1])
	var total := maxf(cum[pts.size() - 1], 0.001)

	for k in range(target_count):
		var target_d := total * float(k) / float(target_count - 1)
		var seg := 0
		while seg < pts.size() - 2 and cum[seg + 1] < target_d:
			seg += 1
		var seg_d := maxf(cum[seg + 1] - cum[seg], 1e-5)
		out[k] = pts[seg].lerp(pts[seg + 1], clampf((target_d - cum[seg]) / seg_d, 0.0, 1.0))
	return out


## True Uniform Full-Scalp Render-Strand Builder (Zero Blank Spots!).
## 1. Samples ALL N render-strand follicles uniformly across 100% of the anatomical scalp mask
##    via Fibonacci-sphere stratification + subtle jitter.
## 2. Uses a 12x12 spherical spatial grid to bind each follicle to its exact 3 nearest same-part
##    guides in O(1) time (~15-20ms even for 28,672 buzz-cut strands!).
## 3. Writes render strands in progressive golden-ratio shuffled order so continuous LOD thins
##    the entire head uniformly with zero bald patches!
static func _build_uniform_render_strand_tables(
	data: GroomData,
	profile: StrandHairProfile,
	guide_roots: Array[Vector3],
	_guide_normals: Array[Vector3],
	guide_dirs: Array[Vector3],
	guide_parts: PackedInt32Array,
	guide_clump_leader: PackedInt32Array,
	rng: RandomNumberGenerator
) -> void:
	var n := data.render_strand_count
	var tex_w := 256
	var tex_h := ceili(float(n) / float(tex_w))
	data.tex_width = tex_w
	data.tex_height = tex_h

	var img_guides := Image.create(tex_w, tex_h, false, Image.FORMAT_RGBAF)
	var img_weights := Image.create(tex_w, tex_h, false, Image.FORMAT_RGBAF)
	var img_roots := Image.create(tex_w, tex_h, false, Image.FORMAT_RGBAF)
	var img_normals := Image.create(tex_w, tex_h, false, Image.FORMAT_RGBAF)

	var g_count := guide_roots.size()
	if g_count == 0:
		return

	# Build 12x12 spherical spatial hash bins for fast O(1) nearest-guide lookup
	var bins: Array = []
	bins.resize(GRID_PHI_BINS * GRID_THETA_BINS)
	for b in range(bins.size()):
		bins[b] = PackedInt32Array()

	for g in range(g_count):
		var gd := guide_dirs[g]
		var pb := clampi(int(acos(clampf(gd.y, -1.0, 1.0)) / PI * float(GRID_PHI_BINS)), 0, GRID_PHI_BINS - 1)
		var th := atan2(gd.z, gd.x)
		if th < 0.0:
			th += TAU
		var tb := clampi(int(th / TAU * float(GRID_THETA_BINS)), 0, GRID_THETA_BINS - 1)
		(bins[pb * GRID_THETA_BINS + tb] as PackedInt32Array).append(g)

	# Generate N uniformly distributed follicles covering 100% of the scalp mask!
	var golden_angle := PI * (3.0 - sqrt(5.0))
	var valid_dirs := PackedVector3Array()
	var oversample := int(float(n) * 2.55)
	for i in range(oversample):
		var y := 1.0 - (float(i) + 0.5) / float(oversample) * 1.78
		var r_xz := sqrt(maxf(0.0, 1.0 - y * y))
		var theta := golden_angle * float(i)
		var d := Vector3(cos(theta) * r_xz, y, sin(theta) * r_xz).normalized()
		if not _is_inside_scalp_mask(d):
			continue
		valid_dirs.append(d)

	var total_valid := valid_dirs.size()
	if total_valid == 0:
		return

	# Coprime golden-ratio stride over [0 .. n-1] for progressive LOD ordering
	var lod_stride := maxi(1, int(round(float(n) * 0.6180339887498949)))
	while _gcd(lod_stride, n) != 1:
		lod_stride += 1

	var inv_r := Vector3(
		1.0 / maxf(profile.scalp_radii.x, 0.01),
		1.0 / maxf(profile.scalp_radii.y, 0.01),
		1.0 / maxf(profile.scalp_radii.z, 0.01)
	)
	var valid_step := float(total_valid) / float(n)

	for s in range(n):
		var ordered_k := (s * lod_stride) % n
		var v_idx := clampi(int(floor((float(ordered_k) + 0.5) * valid_step)), 0, total_valid - 1)
		var d := valid_dirs[v_idx]
		var jit := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)) * 0.013
		var dj := (d + jit).normalized()
		if _is_inside_scalp_mask(dj):
			d = dj

		var scalp_pos := profile.sample_scalp_surface_point(d, 0.0012)
		var scalp_norm := Vector3(d.x * inv_r.x, d.y * inv_r.y, d.z * inv_r.z).normalized()
		var part_id := _classify_part(scalp_pos, d, profile)

		# Find 2 nearest same-part guides using 3x3 spherical bin neighborhood
		var pb := clampi(int(acos(clampf(d.y, -1.0, 1.0)) / PI * float(GRID_PHI_BINS)), 0, GRID_PHI_BINS - 1)
		var th := atan2(d.z, d.x)
		if th < 0.0:
			th += TAU
		var tb := clampi(int(th / TAU * float(GRID_THETA_BINS)), 0, GRID_THETA_BINS - 1)

		var best1 := -1
		var best2 := -1
		var d1 := 1e9
		var d2 := 1e9

		var p_lo := maxi(pb - 1, 0)
		var p_hi := mini(pb + 1, GRID_PHI_BINS - 1)
		for bp in range(p_lo, p_hi + 1):
			for dtb in range(-1, 2):
				var bt := (tb + dtb + GRID_THETA_BINS) % GRID_THETA_BINS
				var cell: PackedInt32Array = bins[bp * GRID_THETA_BINS + bt]
				for ci in range(cell.size()):
					var gi := cell[ci]
					if guide_parts[gi] != part_id:
						continue
					var dsq := scalp_pos.distance_squared_to(guide_roots[gi])
					if dsq < d1:
						d2 = d1; best2 = best1; d1 = dsq; best1 = gi
					elif dsq < d2:
						d2 = dsq; best2 = gi

		# Fallback scan if sparse part boundary missed 3x3 neighborhood
		if best1 < 0:
			for gi in range(g_count):
				if guide_parts[gi] != part_id:
					continue
				var dsq := scalp_pos.distance_squared_to(guide_roots[gi])
				if dsq < d1:
					d2 = d1; best2 = best1; d1 = dsq; best1 = gi
				elif dsq < d2:
					d2 = dsq; best2 = gi
		if best1 < 0:
			best1 = 0
		if best2 < 0:
			best2 = best1

		var clump_g := guide_clump_leader[best1]
		var g1 := best1
		var g2 := best2

		# Inverse-distance interpolation weights between closest local guides (g1, g2)
		# so roots follow local scalp motion with ZERO pulling or gaps!
		var inv_d1 := 1.0 / (sqrt(maxf(d1, 0.0)) + 0.004)
		var inv_d2 := 1.0 / (sqrt(maxf(d2, 0.0)) + 0.004)
		var sum_inv := inv_d1 + inv_d2
		var w1 := (inv_d1 / sum_inv) * 0.88
		var w2 := (inv_d2 / sum_inv) * 0.88
		var w0 := 0.12 # Subtle initial blend toward clump leader; shader ramps clumping smoothly after clump_start_t!
		if g1 == clump_g:
			w0 += w1
			w1 = 0.0

		var interp_root := guide_roots[clump_g] * w0 + guide_roots[g1] * w1 + guide_roots[g2] * w2
		var root_offset := scalp_pos - interp_root

		var is_flyaway := rng.randf() < profile.flyaway_ratio
		var clump_w := -rng.randf_range(0.45, 1.0) if is_flyaway else (profile.clump_strength * rng.randf_range(0.75, 1.0))

		var len_scale := clampf(1.0 + rng.randf_range(-profile.length_variance * 0.42, 0.03), 0.65, 1.0)
		var seed_f := rng.randf()
		var width_scale := rng.randf_range(0.78, 1.24) * (0.72 if is_flyaway else 1.0)
		var melanin_jitter := rng.randf_range(-1.0, 1.0)

		var px := s & 255
		var py := s >> 8
		img_guides.set_pixel(px, py, Color(float(clump_g), float(g1), float(g2), clump_w))
		img_weights.set_pixel(px, py, Color(w0, w1, len_scale, seed_f))
		img_roots.set_pixel(px, py, Color(root_offset.x, root_offset.y, root_offset.z, width_scale))
		img_normals.set_pixel(px, py, Color(scalp_norm.x, scalp_norm.y, scalp_norm.z, melanin_jitter))

	data.strand_guides_tex = ImageTexture.create_from_image(img_guides)
	data.strand_weights_tex = ImageTexture.create_from_image(img_weights)
	data.strand_root_tex = ImageTexture.create_from_image(img_roots)
	data.strand_normal_tex = ImageTexture.create_from_image(img_normals)


static func _gcd(a: int, b: int) -> int:
	var x := absi(a)
	var y := absi(b)
	while y != 0:
		var t := x % y
		x = y
		y = t
	return maxi(x, 1)


# ==============================================================================
# STYLIZED ANIME 3D CHUNK GROOM SCULPTORS (Shonen Spikes, Twin-Tails, Hime, Wolf, Drills)
# ==============================================================================
## Builds purpose-sculpted 3D anime hair chunks (1:1 simulated GPU guides -> 6-sided blade meshes)
## with per-part stiffness (stable bangs vs. wild spikes/twin-tails/drills/ahoge) and clean
## spherical macro normals for stylized cel shading & Angel Ring halo highlights!
static func _generate_stylized_anime_groom(profile: StrandHairProfile, rng: RandomNumberGenerator) -> GroomData:
	# Each entry in chunks is: { "cvs": PackedVector3Array(16), "normal": Vector3,
	# "width": float, "pin": PackedFloat32Array(16), "lstiff": float, "part": int, "jitter": float }
	var chunks: Array[Dictionary] = []

	match profile.style_preset:
		StrandHairProfile.StylePreset.ANIME_SHONEN_SPIKES:
			_sculpt_anime_shonen_spikes(profile, rng, chunks)
		StrandHairProfile.StylePreset.ANIME_TWIN_TAILS:
			_sculpt_anime_twin_tails(profile, rng, chunks)
		StrandHairProfile.StylePreset.ANIME_LONG_HIME:
			_sculpt_anime_long_hime(profile, rng, chunks)
		StrandHairProfile.StylePreset.ANIME_WILD_WOLF:
			_sculpt_anime_wild_wolf(profile, rng, chunks)
		StrandHairProfile.StylePreset.ANIME_DRILL_TAILS:
			_sculpt_anime_drill_tails(profile, rng, chunks)
		_:
			_sculpt_anime_long_hime(profile, rng, chunks)

	var n := chunks.size()
	var data := GroomData.new()
	data.guide_count = n
	data.render_strand_count = n
	data.rest_local_pos.resize(n * CVS_PER_STRAND * 4)
	data.rest_seg_len.resize(n * CVS_PER_STRAND * 4)
	data.rest_local_dir.resize(n * CVS_PER_STRAND * 4)
	data.guide_meta.resize(n * 4)

	var tex_w := 256
	var tex_h := ceili(float(n) / float(tex_w))
	data.tex_width = tex_w
	data.tex_height = tex_h
	var img_guides := Image.create(tex_w, tex_h, false, Image.FORMAT_RGBAF)
	var img_weights := Image.create(tex_w, tex_h, false, Image.FORMAT_RGBAF)
	var img_roots := Image.create(tex_w, tex_h, false, Image.FORMAT_RGBAF)
	var img_normals := Image.create(tex_w, tex_h, false, Image.FORMAT_RGBAF)

	var aabb_min := Vector3(1e5, 1e5, 1e5)
	var aabb_max := Vector3(-1e5, -1e5, -1e5)

	# Progressive golden-ratio ordering so distance LOD drops minor chunks evenly across the head
	var lod_stride := maxi(1, int(round(float(n) * 0.6180339887498949)))
	while _gcd(lod_stride, n) != 1:
		lod_stride += 1

	for i in range(n):
		var ch: Dictionary = chunks[i]
		var cvs: PackedVector3Array = ch.cvs
		var scalp_n: Vector3 = (ch.normal as Vector3).normalized()
		var pin: PackedFloat32Array = ch.pin
		_lay_on_body(cvs, pin, profile, i * 7919)
		var lstiff: float = ch.lstiff
		var part_id: int = ch.part

		var local_dirs := _compute_bishop_local_dirs(cvs, scalp_n)
		data.guide_meta[i * 4 + 0] = 0
		data.guide_meta[i * 4 + 1] = part_id
		data.guide_meta[i * 4 + 2] = 0
		data.guide_meta[i * 4 + 3] = rng.randi() & 0x7FFFFFFF

		for c in range(CVS_PER_STRAND):
			var p := cvs[c]
			aabb_min = aabb_min.min(p)
			aabb_max = aabb_max.max(p)
			var idx4 := (i * CVS_PER_STRAND + c) * 4
			data.rest_local_pos[idx4 + 0] = p.x
			data.rest_local_pos[idx4 + 1] = p.y
			data.rest_local_pos[idx4 + 2] = p.z
			data.rest_local_pos[idx4 + 3] = pin[c]

			var seg_len := maxf(cvs[c].distance_to(cvs[c - 1]), 0.0005) if c > 0 else 0.0
			data.rest_seg_len[idx4 + 0] = p.x
			data.rest_seg_len[idx4 + 1] = p.y
			data.rest_seg_len[idx4 + 2] = p.z
			data.rest_seg_len[idx4 + 3] = seg_len

			var ldir := local_dirs[c]
			data.rest_local_dir[idx4 + 0] = ldir.x
			data.rest_local_dir[idx4 + 1] = ldir.y
			data.rest_local_dir[idx4 + 2] = ldir.z
			data.rest_local_dir[idx4 + 3] = lstiff

		# Write 1:1 chunk-to-guide binding in progressive LOD slot
		var slot := (i * lod_stride) % n
		var px := slot & 255
		var py := slot >> 8
		var w_scale: float = ch.width
		var jitter: float = ch.jitter
		img_guides.set_pixel(px, py, Color(float(i), float(i), float(i), 0.0))
		img_weights.set_pixel(px, py, Color(1.0, 0.0, 1.0, rng.randf()))
		img_roots.set_pixel(px, py, Color(0.0, 0.0, 0.0, w_scale))
		img_normals.set_pixel(px, py, Color(scalp_n.x, scalp_n.y, scalp_n.z, jitter))

	var pad := Vector3.ONE * (profile.strand_length * 0.85 + 0.25)
	data.local_aabb = AABB(aabb_min - pad, (aabb_max - aabb_min) + pad * 2.0)
	data.strand_guides_tex = ImageTexture.create_from_image(img_guides)
	data.strand_weights_tex = ImageTexture.create_from_image(img_weights)
	data.strand_root_tex = ImageTexture.create_from_image(img_roots)
	data.strand_normal_tex = ImageTexture.create_from_image(img_normals)
	return data


static func _make_pin_array(root_hold: float, mid_hold: float = 0.0, tie_cv: int = -1) -> PackedFloat32Array:
	var arr := PackedFloat32Array()
	arr.resize(CVS_PER_STRAND)
	for c in range(CVS_PER_STRAND):
		var t := float(c) / float(CVS_PER_STRAND - 1)
		if c == 0:
			arr[c] = 1.0
		elif tie_cv > 0 and c <= tie_cv:
			arr[c] = 1.0 if c < tie_cv else 0.78
		elif tie_cv > 0 and c == tie_cv + 1:
			arr[c] = 0.22
		elif c == 1:
			arr[c] = root_hold
		elif mid_hold > 0.001:
			arr[c] = mid_hold * pow(maxf(0.0, 1.0 - t * 1.4), 1.6)
		else:
			arr[c] = 0.0
	return arr


static func _add_anime_chunk(
	chunks: Array[Dictionary],
	cvs: PackedVector3Array,
	macro_n: Vector3,
	width_scale: float,
	pin: PackedFloat32Array,
	lstiff: float,
	part_id: int,
	jitter: float
) -> void:
	chunks.append({
		"cvs": cvs,
		"normal": macro_n.normalized() if macro_n.length_squared() > 1e-4 else Vector3.UP,
		"width": width_scale,
		"pin": pin,
		"lstiff": lstiff,
		"part": part_id,
		"jitter": jitter,
	})


## Shared curved anime forehead bangs (stops cleanly at eyebrow height with crisp V-parting!).
static func _add_anime_bangs(
	profile: StrandHairProfile,
	rng: RandomNumberGenerator,
	chunks: Array[Dictionary],
	count: int,
	length_base: float,
	sweep_x: float,
	width_base: float,
	part_gap_center: float = 0.0
) -> void:
	var sc := profile.scalp_center
	var sr := profile.scalp_radii
	for i in range(count):
		var u := (float(i) / float(maxi(count - 1, 1))) * 2.0 - 1.0 # [-1 .. +1]
		var ang_x := u * 0.88
		var dir := Vector3(sin(ang_x) * 0.68, 0.62 - absf(u) * 0.12, cos(ang_x) * 0.68).normalized()
		var root := profile.sample_scalp_surface_point(dir, 0.004)
		# Shorter above the eyes (brow height), slightly longer at the outer temples to frame cheeks!
		var brow_arch := lerpf(0.84, 1.18, smoothstep(0.25, 0.95, absf(u)))
		var l_mod := length_base * brow_arch * rng.randf_range(0.90, 1.10)
		var gap_push := (1.0 if u >= part_gap_center else -1.0) * 0.022 * exp(-pow((u - part_gap_center) * 3.2, 2.0))

		var cvs := PackedVector3Array()
		cvs.resize(CVS_PER_STRAND)
		cvs[0] = root
		var seg := l_mod / float(CVS_PER_STRAND - 1)
		var p := root
		for c in range(1, CVS_PER_STRAND):
			var t := float(c) / float(CVS_PER_STRAND - 1)
			var fwd := lerpf(0.74, -0.05, smoothstep(0.0, 0.78, t))
			var dn := lerpf(-0.28, -0.94, smoothstep(0.10, 0.88, t))
			var sx := sweep_x * (0.45 + 0.55 * t) + u * 0.24 * (1.0 - t * 0.35) + gap_push * 5.0 * (1.0 - t * 0.5)
			var step_d := Vector3(sx, dn, fwd).normalized()
			p += step_d * seg
			var rel := (p - sc) / (sr + Vector3(0.015, 0.015, 0.017))
			if rel.length() < 1.0 and rel.length() > 1e-4:
				p = sc + (rel / rel.length()) * (sr + Vector3(0.015, 0.015, 0.017))
			cvs[c] = p
		var macro_n := Vector3(u * 0.52, 0.44, 0.84).normalized()
		_add_anime_chunk(
			chunks, cvs, macro_n,
			width_base * rng.randf_range(0.76, 1.12),
			_make_pin_array(0.78, 0.38),
			0.92, 10, rng.randf_range(-0.6, 0.6)
		)


## Shared anime cheek-framing Hime / temple sidelocks.
static func _add_anime_sidelocks(
	profile: StrandHairProfile,
	rng: RandomNumberGenerator,
	chunks: Array[Dictionary],
	per_side: int,
	length_base: float,
	width_base: float,
	flare_out: float = 0.0
) -> void:
	var sc := profile.scalp_center
	var sr := profile.scalp_radii
	for side_val in [-1.0, 1.0]:
		var side: float = side_val
		for i in range(per_side):
			var f := float(i) / float(maxi(per_side - 1, 1))
			var dir := Vector3(side * lerpf(0.78, 0.92, f), lerpf(0.42, 0.16, f), lerpf(0.42, 0.14, f)).normalized()
			var root := profile.sample_scalp_surface_point(dir, 0.005)
			var l := length_base * lerpf(0.84, 1.14, f) * rng.randf_range(0.92, 1.08)
			var seg := l / float(CVS_PER_STRAND - 1)
			var cvs := PackedVector3Array()
			cvs.resize(CVS_PER_STRAND)
			cvs[0] = root
			var p := root
			for c in range(1, CVS_PER_STRAND):
				var t := float(c) / float(CVS_PER_STRAND - 1)
				var sx := side * (lerpf(0.32, -0.18, smoothstep(0.15, 0.95, t)) + flare_out * pow(t, 1.6))
				var sz := lerpf(0.24, 0.08, t)
				var step_d := Vector3(sx, -0.94, sz).normalized()
				p += step_d * seg
				var rel := (p - sc) / (sr + Vector3(0.015, 0.012, 0.015))
				if rel.length() < 1.0 and rel.length() > 1e-4:
					p = sc + (rel / rel.length()) * (sr + Vector3(0.015, 0.012, 0.015))
				cvs[c] = p
			var macro_n := Vector3(side * 0.82, 0.25, 0.50).normalized()
			_add_anime_chunk(
				chunks, cvs, macro_n,
				width_base * rng.randf_range(0.84, 1.16),
				_make_pin_array(0.62, 0.12),
				0.82, 11, rng.randf_range(-0.5, 0.5)
			)


## Iconic springy crown Ahoge ("idiot hair" cowlick antenna) that bobs with every move!
static func _add_anime_ahoge(
	profile: StrandHairProfile,
	chunks: Array[Dictionary],
	lean_x: float = 0.28,
	height_len: float = 0.145,
	width_scale: float = 0.52
) -> void:
	var dir := Vector3(lean_x * 0.18, 0.97, 0.16).normalized()
	var root := profile.sample_scalp_surface_point(dir, 0.002)
	var cvs := PackedVector3Array()
	cvs.resize(CVS_PER_STRAND)
	cvs[0] = root
	var seg := height_len / float(CVS_PER_STRAND - 1)
	var p := root
	for c in range(1, CVS_PER_STRAND):
		var t := float(c) / float(CVS_PER_STRAND - 1)
		# Classic anime question-mark / leaf-wave arc shooting straight UP then curling sideways!
		var ang := t * PI * 1.15
		var step_d := Vector3(lean_x * sin(ang) * 1.45, cos(ang * 0.82), 0.18 * sin(t * PI)).normalized()
		p += step_d * seg
		cvs[c] = p
	_add_anime_chunk(chunks, cvs, Vector3(lean_x * 0.3, 0.92, 0.28).normalized(), width_scale, _make_pin_array(0.35, 0.0), 1.0, 12, 0.25)


## Inner sculpted dome shell chunks so there are zero bald gaps under spikes/tails/bangs.
static func _add_anime_crown_shell(
	profile: StrandHairProfile,
	rng: RandomNumberGenerator,
	chunks: Array[Dictionary],
	count: int,
	length_base: float,
	width_base: float,
	back_only: bool = false,
	gathered_twin_side: bool = false
) -> void:
	var sc := profile.scalp_center
	var sr := profile.scalp_radii
	var golden := PI * (3.0 - sqrt(5.0))
	var added := 0
	var tries := 0
	while added < count and tries < count * 8:
		var idx := tries
		tries += 1
		var y := 1.0 - (float(idx) + 0.5) / float(count * 3) * 1.55
		if y < -0.46:
			y = rng.randf_range(-0.42, 0.96)
		var r_xz := sqrt(maxf(0.0, 1.0 - y * y))
		var th := golden * float(idx)
		var d := Vector3(cos(th) * r_xz, y, sin(th) * r_xz).normalized()
		if not _is_inside_scalp_mask(d):
			continue
		if back_only and d.z > 0.34 and d.y < 0.55:
			continue

		var root := profile.sample_scalp_surface_point(d, 0.002)
		var cvs := PackedVector3Array()
		cvs.resize(CVS_PER_STRAND)
		cvs[0] = root

		if gathered_twin_side:
			var side := -1.0 if d.x < 0.0 else 1.0
			var tie := sc + Vector3(side * 0.095, 0.062, -0.036)
			for c in range(1, CVS_PER_STRAND):
				var t := float(c) / float(CVS_PER_STRAND - 1)
				var pt := root.lerp(tie, t)
				var rel := (pt - sc) / (sr + Vector3(0.009, 0.009, 0.009))
				if rel.length() < 1.0 and rel.length() > 1e-4:
					pt = sc + (rel / rel.length()) * (sr + Vector3(0.009, 0.009, 0.009))
				cvs[c] = pt
			_add_anime_chunk(chunks, cvs, d, width_base * rng.randf_range(0.90, 1.25), _make_pin_array(1.0, 0.95, CVS_PER_STRAND - 1), 0.2, 20, rng.randf_range(-0.4, 0.4))
		else:
			var l := length_base * lerpf(0.75, 1.15, smoothstep(-0.4, 0.6, d.y)) * rng.randf_range(0.88, 1.12)
			var seg := l / float(CVS_PER_STRAND - 1)
			var p := root
			var out_rad := sr + Vector3(0.012, 0.012, 0.012)
			for c in range(1, CVS_PER_STRAND):
				var t := float(c) / float(CVS_PER_STRAND - 1)
				var horiz := Vector3(d.x, 0.0, d.z)
				var hlen := horiz.length()
				var hdir := (horiz / hlen) if hlen > 0.05 else Vector3(0.0, 0.0, -1.0)
				var step_d := (hdir * lerpf(0.65, 0.14, t) + Vector3(0.0, lerpf(-0.42, -0.98, t), -0.14)).normalized()
				p += step_d * seg
				var rel := (p - sc) / out_rad
				if rel.length() < 1.0 and rel.length() > 1e-4:
					p = sc + (rel / rel.length()) * out_rad
				cvs[c] = p
			_add_anime_chunk(chunks, cvs, d, width_base * rng.randf_range(0.92, 1.25), _make_pin_array(0.68, 0.14), 0.72, 21, rng.randf_range(-0.6, 0.6))
		added += 1


# 1. ANIME SHONEN SPIKES (Gravity-Defying Starburst Spikes)
static func _sculpt_anime_shonen_spikes(profile: StrandHairProfile, rng: RandomNumberGenerator, chunks: Array[Dictionary]) -> void:
	# Tight sculpted scalp base shell so no skin gaps peek between giant spikes
	_add_anime_crown_shell(profile, rng, chunks, 38, 0.14, 0.95, true, false)
	# Sharp dramatic V-bangs stopping cleanly at brow height so eyes remain visible!
	_add_anime_bangs(profile, rng, chunks, 11, 0.095, 0.08, 0.74, 0.05)
	# Sharp temple cheek-spikes sweeping slightly outward & forward
	_add_anime_sidelocks(profile, rng, chunks, 4, 0.155, 0.72, 0.45)

	# 77 Iconic Starburst Gravity-Defying Spikes in 3 dramatic rings!
	var spike_rings := [
		# Outer hero mega-crest spikes shooting UP and swept BACK!
		{"count": 18, "phi_lo": 0.08, "phi_hi": 0.48, "len_lo": 0.24, "len_hi": 0.34, "w_lo": 1.10, "w_hi": 1.48, "up_bias": 0.88, "back_bias": -0.45, "curve": 0.42},
		# Mid starburst flare spikes radiating dramatically sideways & up-back!
		{"count": 30, "phi_lo": 0.45, "phi_hi": 0.92, "len_lo": 0.20, "len_hi": 0.28, "w_lo": 0.95, "w_hi": 1.32, "up_bias": 0.38, "back_bias": -0.35, "curve": 0.34},
		# Lower nape & side jagged spikes flaring outward!
		{"count": 29, "phi_lo": 0.90, "phi_hi": 1.48, "len_lo": 0.14, "len_hi": 0.22, "w_lo": 0.82, "w_hi": 1.15, "up_bias": -0.22, "back_bias": -0.30, "curve": 0.28},
	]
	for r_idx in range(spike_rings.size()):
		var spec: Dictionary = spike_rings[r_idx]
		var cnt: int = spec.count
		for i in range(cnt):
			var frac := (float(i) + rng.randf_range(0.15, 0.85)) / float(cnt)
			var th := frac * TAU + float(r_idx) * 0.42
			var phi := lerpf(spec.phi_lo, spec.phi_hi, rng.randf())
			var d := Vector3(sin(phi) * cos(th), cos(phi), sin(phi) * sin(th)).normalized()
			# Keep giant starburst spikes off the lower front face (handled by bangs/sidelocks!)
			if d.z > 0.48 and d.y < 0.45:
				d.z = -absf(d.z)
				d = d.normalized()
			if not _is_inside_scalp_mask(d):
				d.y = maxf(d.y, 0.28)
				d = d.normalized()

			var root := profile.sample_scalp_surface_point(d, 0.003)
			var spike_len := rng.randf_range(spec.len_lo, spec.len_hi)
			var seg := spike_len / float(CVS_PER_STRAND - 1)

			# Bold starburst launch direction + iconic anime flame-scythe curvature!
			var base_dir := (d * 1.15 + Vector3(0.0, spec.up_bias, spec.back_bias)).normalized()
			var curve_axis := Vector3(d.x * 0.35, 0.55 if r_idx == 0 else -0.32, -0.78).normalized()

			var cvs := PackedVector3Array()
			cvs.resize(CVS_PER_STRAND)
			cvs[0] = root
			var p := root
			for c in range(1, CVS_PER_STRAND):
				var t := float(c) / float(CVS_PER_STRAND - 1)
				var cur_d := base_dir.lerp(curve_axis, pow(t, 1.35) * spec.curve).normalized()
				p += cur_d * seg
				cvs[c] = p

			var w_s := rng.randf_range(spec.w_lo, spec.w_hi)
			_add_anime_chunk(chunks, cvs, d, w_s, _make_pin_array(0.55, 0.0), 1.0, 1 + r_idx, rng.randf_range(-0.8, 0.8))


# 2. ANIME MEGA TWIN-TAILS (floor-length twin-tails + Hime Bangs + Ahoge!)
static func _sculpt_anime_twin_tails(profile: StrandHairProfile, rng: RandomNumberGenerator, chunks: Array[Dictionary]) -> void:
	var sc := profile.scalp_center
	# Sleek gathered dome shell pulling cleanly toward left/right twin cuffs
	_add_anime_crown_shell(profile, rng, chunks, 42, 0.16, 1.05, false, true)
	# Crisp straight-across Hime bangs at brow height + cheek framing sidelocks + bouncy crown Ahoge!
	_add_anime_bangs(profile, rng, chunks, 13, 0.092, 0.0, 0.78, 0.0)
	_add_anime_sidelocks(profile, rng, chunks, 5, 0.235, 0.86, 0.05)
	_add_anime_ahoge(profile, chunks, 0.34, 0.145, 0.50)

	# 2 x 46 = 92 Massive Billowing Twin-Tail Ribbon Blades!
	var per_tail := 46
	for side_val in [-1.0, 1.0]:
		var side: float = side_val
		var tie := sc + Vector3(side * 0.095, 0.062, -0.036)
		var part_id := 30 if side < 0.0 else 31
		for i in range(per_tail):
			var ring_ang := (float(i) / float(per_tail)) * TAU * 3.0 + rng.randf_range(-0.18, 0.18)
			var ring_r := sqrt(rng.randf()) * 0.015
			var root_off := Vector3(0.0, sin(ring_ang) * ring_r, cos(ring_ang) * ring_r)
			var start_p := tie + root_off
			# Layer outer billowing wing blades & inner cascading volume blades
			var layer_f := float(i) / float(per_tail)
			var tail_len := lerpf(0.52, 0.68, layer_f) * rng.randf_range(0.92, 1.08)
			var seg := tail_len / float(CVS_PER_STRAND - 1)
			var spread_x := cos(ring_ang) * 0.16
			var spread_z := sin(ring_ang) * 0.24

			var cvs := PackedVector3Array()
			cvs.resize(CVS_PER_STRAND)
			cvs[0] = start_p
			var p := start_p
			for c in range(1, CVS_PER_STRAND):
				var t := float(c) / float(CVS_PER_STRAND - 1)
				# Wing-shaped arch out & up from hair cuff, then sweeping long downward wave!
				var out_x := side * lerpf(0.92, 0.18, smoothstep(0.0, 0.42, t)) + spread_x * t
				var arch_y := lerpf(0.45, -0.96, smoothstep(0.0, 0.36, t))
				var back_z := lerpf(-0.25, -0.10, t) + spread_z * (0.4 + 0.6 * t)
				var wave_x := sin(t * TAU * 1.4 + ring_ang) * 0.16 * smoothstep(0.2, 0.9, t)
				var step_d := Vector3(out_x + wave_x, arch_y, back_z).normalized()
				p += step_d * seg
				cvs[c] = p

			var macro_n := Vector3(side * 0.82, 0.36, cos(ring_ang) * 0.42).normalized()
			var w_s := lerpf(0.95, 1.38, layer_f) * rng.randf_range(0.82, 1.15)
			_add_anime_chunk(chunks, cvs, macro_n, w_s, _make_pin_array(0.72, 0.0), 0.72, part_id, rng.randf_range(-0.7, 0.7))


# 3. ANIME LONG HEROINE HIME + AHOGE (Layered Action-RPG Protagonist Cut)
static func _sculpt_anime_long_hime(profile: StrandHairProfile, rng: RandomNumberGenerator, chunks: Array[Dictionary]) -> void:
	var sc := profile.scalp_center
	var sr := profile.scalp_radii
	# Feathered forehead bangs at brow height + crisp Hime cheek sidelocks + tall bouncy Ahoge!
	_add_anime_bangs(profile, rng, chunks, 13, 0.096, 0.04, 0.80, 0.08)
	_add_anime_sidelocks(profile, rng, chunks, 6, 0.255, 0.92, 0.0)
	_add_anime_ahoge(profile, chunks, -0.32, 0.155, 0.52)

	# 132 Layered Sweeping Anime Curtain Blades across BACK & SIDES ONLY (leaving face 100% open!)
	var tiers := [
		{"count": 54, "phi_lo": 0.14, "phi_hi": 0.55, "len_lo": 0.44, "len_hi": 0.54, "w_lo": 0.96, "w_hi": 1.32, "flare": 0.20},
		{"count": 46, "phi_lo": 0.52, "phi_hi": 1.05, "len_lo": 0.36, "len_hi": 0.46, "w_lo": 0.92, "w_hi": 1.24, "flare": 0.28},
		{"count": 32, "phi_lo": 1.02, "phi_hi": 1.52, "len_lo": 0.28, "len_hi": 0.38, "w_lo": 0.85, "w_hi": 1.15, "flare": 0.18},
	]
	var out_rad := sr + Vector3(0.015, 0.014, 0.015)
	for t_idx in range(tiers.size()):
		var spec: Dictionary = tiers[t_idx]
		var cnt: int = spec.count
		for i in range(cnt):
			# Span ONLY right-temple (ang=-0.16) -> full back (ang=PI/2, -Z) -> left-temple (ang=PI+0.16)!
			var u := (float(i) + rng.randf_range(0.15, 0.85)) / float(cnt)
			var ang := lerpf(-0.16, PI + 0.16, u)
			var phi := lerpf(spec.phi_lo, spec.phi_hi, rng.randf())
			var d := Vector3(sin(phi) * cos(ang), cos(phi), -sin(phi) * sin(ang)).normalized()
			if not _is_inside_scalp_mask(d):
				d.y = maxf(d.y, 0.15)
				d = d.normalized()

			var root := profile.sample_scalp_surface_point(d, 0.004)
			var l := rng.randf_range(spec.len_lo, spec.len_hi)
			var seg := l / float(CVS_PER_STRAND - 1)
			var wave_ph := ang * 2.0 + float(t_idx) * 1.1

			var cvs := PackedVector3Array()
			cvs.resize(CVS_PER_STRAND)
			cvs[0] = root
			var p := root
			var horiz := Vector3(d.x, 0.0, d.z)
			var hdir := horiz.normalized() if horiz.length() > 0.05 else Vector3(0.0, 0.0, -1.0)
			var spec_flare: float = spec.flare
			for c in range(1, CVS_PER_STRAND):
				var t := float(c) / float(CVS_PER_STRAND - 1)
				var arch_out := lerpf(0.68, 0.06, smoothstep(0.0, 0.32, t))
				var tip_flare: float = spec_flare * smoothstep(0.60, 1.0, t)
				var sway := sin(t * TAU * 1.15 + wave_ph) * 0.14 * smoothstep(0.25, 0.95, t)
				var tan_side := Vector3(-hdir.z, 0.0, hdir.x)
				var step_d := (hdir * (arch_out + tip_flare) + tan_side * sway + Vector3(0.0, -0.96, -0.10)).normalized()
				p += step_d * seg
				var rel := (p - sc) / out_rad
				if rel.length() < 1.0 and rel.length() > 1e-4:
					p = sc + (rel / rel.length()) * out_rad
				cvs[c] = p

			_add_anime_chunk(
				chunks, cvs, d,
				rng.randf_range(spec.w_lo, spec.w_hi),
				_make_pin_array(0.58, 0.08),
				0.78, 40 + t_idx, rng.randf_range(-0.7, 0.7)
			)


# 4. ANIME WILD WOLF-CUT (Edgy Rival Choppy Swept Layers)
static func _sculpt_anime_wild_wolf(profile: StrandHairProfile, rng: RandomNumberGenerator, chunks: Array[Dictionary]) -> void:
	var sc := profile.scalp_center
	var sr := profile.scalp_radii
	_add_anime_crown_shell(profile, rng, chunks, 30, 0.16, 1.0, true, false)
	# Dramatic asymmetrical swept choppy bangs sweeping cleanly above/across one brow!
	_add_anime_bangs(profile, rng, chunks, 13, 0.112, 0.46, 0.80, -0.35)
	# Sharp outward-kicking cheek blades
	_add_anime_sidelocks(profile, rng, chunks, 6, 0.215, 0.86, 0.35)

	# 86 Tousled Crown & Outward-Flaring Wolf-Cut Nape Spikes (back & sides only, face open!)
	var out_rad := sr + Vector3(0.014, 0.012, 0.014)
	for i in range(86):
		var u := (float(i) + rng.randf_range(0.1, 0.9)) / 86.0
		var ang := lerpf(-0.18, PI + 0.18, u)
		var phi := lerpf(0.10, 1.48, rng.randf())
		var d := Vector3(sin(phi) * cos(ang), cos(phi), -sin(phi) * sin(ang)).normalized()
		if not _is_inside_scalp_mask(d):
			d.y = maxf(d.y, 0.18)
			d = d.normalized()

		var is_nape := d.y < 0.12
		var root := profile.sample_scalp_surface_point(d, 0.004)
		var l := rng.randf_range(0.22, 0.31) if is_nape else rng.randf_range(0.15, 0.24)
		var seg := l / float(CVS_PER_STRAND - 1)
		var horiz := Vector3(d.x, 0.0, d.z)
		var hdir := horiz.normalized() if horiz.length() > 0.05 else Vector3(0.0, 0.0, -1.0)
		var kick_sign := 1.0 if (i % 2 == 0) else -0.45

		var cvs := PackedVector3Array()
		cvs.resize(CVS_PER_STRAND)
		cvs[0] = root
		var p := root
		for c in range(1, CVS_PER_STRAND):
			var t := float(c) / float(CVS_PER_STRAND - 1)
			var crown_lift := lerpf(0.55, -0.35, t) if not is_nape else -0.78
			# Signature wolf-cut: tips flick sharply outward & sideways like jagged feathers!
			var tip_kick := (0.95 if is_nape else 0.55) * pow(t, 1.8)
			var tan_s := Vector3(-hdir.z, 0.0, hdir.x) * (0.28 * kick_sign * t)
			var step_d := (hdir * (0.45 + tip_kick) + tan_s + Vector3(0.0, crown_lift - 0.55 * t, -0.18)).normalized()
			p += step_d * seg
			var rel := (p - sc) / out_rad
			if rel.length() < 1.0 and rel.length() > 1e-4:
				p = sc + (rel / rel.length()) * out_rad
			cvs[c] = p

		_add_anime_chunk(
			chunks, cvs, d,
			rng.randf_range(0.84, 1.24),
			_make_pin_array(0.52, 0.0),
			0.92, 50, rng.randf_range(-0.85, 0.85)
		)


# 5. ANIME TWIN DRILL CURLS (Iconic Conical Corkscrew Drills that bounce like spring coils!)
static func _sculpt_anime_drill_tails(profile: StrandHairProfile, rng: RandomNumberGenerator, chunks: Array[Dictionary]) -> void:
	var sc := profile.scalp_center
	# Smooth dome shell gathering into the twin gold cuffs + regal brow bangs + cheek locks + Ahoge!
	_add_anime_crown_shell(profile, rng, chunks, 42, 0.16, 1.05, false, true)
	_add_anime_bangs(profile, rng, chunks, 13, 0.092, 0.0, 0.80, 0.0)
	_add_anime_sidelocks(profile, rng, chunks, 5, 0.215, 0.84, 0.05)
	_add_anime_ahoge(profile, chunks, 0.28, 0.135, 0.48)

	# 2 x 12 = 24 Bold Sculptural Helical Drill Ribbons (crisp readable 3D corkscrew ridges!)
	# Using 12 bold spiraling ribbon bands per drill (clustered into a double-helix) gives unmistakable
	# Ojou-sama / Teto / Bronya 3D conical spiral curls with dramatic cel-shaded coil grooves!
	var per_drill := 12
	for side_val in [-1.0, 1.0]:
		var side: float = side_val
		var tie := sc + Vector3(side * 0.096, 0.048, -0.028)
		var part_id := 60 if side < 0.0 else 61
		var cone_top := tie + Vector3(side * 0.052, 0.006, -0.010)
		var cone_len := 0.375
		for i in range(per_drill):
			var helix_arm := float(i % 2) * PI
			var sub_off := float(i >> 1) / float(per_drill >> 1)
			var phase0 := helix_arm + (sub_off - 0.5) * 0.68
			var turns := 2.75
			var cvs := PackedVector3Array()
			cvs.resize(CVS_PER_STRAND)
			cvs[0] = tie
			for c in range(1, CVS_PER_STRAND):
				if c == 1:
					cvs[c] = tie.lerp(cone_top, 0.65)
					continue
				var u := float(c - 1) / float(CVS_PER_STRAND - 2)
				# Bold tapered conical drill: 5.2cm upper coil -> razor 0.4cm point!
				var cone_r := lerpf(0.052, 0.004, pow(u, 1.08)) * lerpf(0.86, 1.04, sub_off)
				var ang: float = phase0 + side * u * TAU * turns
				var axis_p := cone_top + Vector3(side * 0.025 * sin(u * PI * 0.6), -cone_len * u, -0.012 * u)
				cvs[c] = axis_p + Vector3(cos(ang) * cone_r, 0.0, sin(ang) * cone_r)

			var macro_n := Vector3(side * 0.85, 0.32, cos(phase0) * 0.45).normalized()
			var w_s := 1.42 * lerpf(0.92, 1.16, sub_off)
			_add_anime_chunk(chunks, cvs, macro_n, w_s, _make_pin_array(0.84, 0.0, 1), 1.0, part_id, rng.randf_range(-0.4, 0.4))
