class_name VegetationTerrainMap
extends RefCounted
## Automatic float32 terrain height, normal, slope & biome/density baker.
## Bakes any Godot/Blender MeshInstance3D hierarchy into GPU ImageTextures + fast CPU height/normal queries
## so grass (and future flowers/trees) snap accurately to arbitrary meshes with zero manual painting.

const DEFAULT_RES: int = 512

var resolution: int = DEFAULT_RES
var domain_origin_xz: Vector2 = Vector2(-70.0, -70.0)
var domain_size_xz: Vector2 = Vector2(140.0, 140.0)

var height_normal_texture: ImageTexture = null
var biome_texture: ImageTexture = null

var _heights: PackedFloat32Array = PackedFloat32Array()
var _normals_x: PackedFloat32Array = PackedFloat32Array()
var _normals_z: PackedFloat32Array = PackedFloat32Array()
var _density: PackedFloat32Array = PackedFloat32Array()
var _species_height: PackedFloat32Array = PackedFloat32Array()
var _dry_factor: PackedFloat32Array = PackedFloat32Array()
var _path_mask: PackedFloat32Array = PackedFloat32Array()

var min_height: float = 0.0
var max_height: float = 10.0


## Bakes all MeshInstance3D terrain surfaces under `terrain_root` (matching optional name filter).
## Vertex color convention (optional; graceful defaults if absent):
##   R = grass density (0 on paths/rocks, 1 on meadows)
##   G = species tallness factor (0..1)
##   B = dry/golden biome variation (0..1)
##   A = path mask (1 = dirt footpath, 0 = natural meadow)
func bake_from_meshes(
		meshes: Array[MeshInstance3D],
		origin_xz: Vector2,
		size_xz: Vector2,
		res: int = DEFAULT_RES,
		min_slope_normal_y: float = 0.68
) -> void:
	resolution = maxi(res, 64)
	domain_origin_xz = origin_xz
	domain_size_xz = Vector2(maxf(size_xz.x, 1.0), maxf(size_xz.y, 1.0))

	var count: int = resolution * resolution
	_heights.resize(count)
	_normals_x.resize(count)
	_normals_z.resize(count)
	_density.resize(count)
	_species_height.resize(count)
	_dry_factor.resize(count)
	_path_mask.resize(count)

	_heights.fill(-1.0e9)
	_normals_x.fill(0.0)
	_normals_z.fill(0.0)
	_density.fill(0.0)
	_species_height.fill(0.55)
	_dry_factor.fill(0.25)
	_path_mask.fill(0.0)

	var inv_dx: float = float(resolution - 1) / domain_size_xz.x
	var inv_dz: float = float(resolution - 1) / domain_size_xz.y
	var ox: float = domain_origin_xz.x
	var oz: float = domain_origin_xz.y
	var max_idx: int = resolution - 1

	for mi: MeshInstance3D in meshes:
		if not is_instance_valid(mi) or mi.mesh == null:
			continue
		var xf: Transform3D = mi.global_transform if mi.is_inside_tree() else mi.transform
		var mesh: Mesh = mi.mesh
		for surf_i: int in range(mesh.get_surface_count()):
			var arrays: Array = mesh.surface_get_arrays(surf_i)
			if arrays.size() <= Mesh.ARRAY_VERTEX or arrays[Mesh.ARRAY_VERTEX] == null:
				continue
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR] if arrays[Mesh.ARRAY_COLOR] != null else PackedColorArray()
			var has_colors: bool = colors.size() == verts.size()
			var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()

			@warning_ignore("integer_division")
			var tri_count: int = indices.size() / 3 if not indices.is_empty() else verts.size() / 3
			for t: int in range(tri_count):
				var i0: int = indices[t * 3] if not indices.is_empty() else t * 3
				var i1: int = indices[t * 3 + 1] if not indices.is_empty() else t * 3 + 1
				var i2: int = indices[t * 3 + 2] if not indices.is_empty() else t * 3 + 2

				var v0: Vector3 = xf * verts[i0]
				var v1: Vector3 = xf * verts[i1]
				var v2: Vector3 = xf * verts[i2]

				# Project triangle into grid texel coordinates
				var gx0: float = (v0.x - ox) * inv_dx
				var gz0: float = (v0.z - oz) * inv_dz
				var gx1: float = (v1.x - ox) * inv_dx
				var gz1: float = (v1.z - oz) * inv_dz
				var gx2: float = (v2.x - ox) * inv_dx
				var gz2: float = (v2.z - oz) * inv_dz

				var area: float = (gx1 - gx0) * (gz2 - gz0) - (gx2 - gx0) * (gz1 - gz0)
				if absf(area) < 1e-6:
					continue
				var inv_area: float = 1.0 / area

				var min_x: int = maxi(int(floorf(minf(gx0, minf(gx1, gx2)))), 0)
				var max_x: int = mini(int(ceilf(maxf(gx0, maxf(gx1, gx2)))), max_idx)
				var min_z: int = maxi(int(floorf(minf(gz0, minf(gz1, gz2)))), 0)
				var max_z: int = mini(int(ceilf(maxf(gz0, maxf(gz1, gz2)))), max_idx)
				if min_x > max_x or min_z > max_z:
					continue

				var c0: Color = colors[i0] if has_colors else Color(1.0, 0.55, 0.25, 0.0)
				var c1: Color = colors[i1] if has_colors else Color(1.0, 0.55, 0.25, 0.0)
				var c2: Color = colors[i2] if has_colors else Color(1.0, 0.55, 0.25, 0.0)

				for iz: int in range(min_z, max_z + 1):
					var pz: float = float(iz)
					for ix: int in range(min_x, max_x + 1):
						var px: float = float(ix)
						var w0: float = ((gx1 - px) * (gz2 - pz) - (gx2 - px) * (gz1 - pz)) * inv_area
						var w1: float = ((gx2 - px) * (gz0 - pz) - (gx0 - px) * (gz2 - pz)) * inv_area
						var w2: float = 1.0 - w0 - w1
						if w0 >= -0.002 and w1 >= -0.002 and w2 >= -0.002:
							var h: float = w0 * v0.y + w1 * v1.y + w2 * v2.y
							var idx: int = iz * resolution + ix
							if h > _heights[idx]:
								_heights[idx] = h
								_density[idx] = clampf(w0 * c0.r + w1 * c1.r + w2 * c2.r, 0.0, 1.0)
								_species_height[idx] = clampf(w0 * c0.g + w1 * c1.g + w2 * c2.g, 0.0, 1.0)
								_dry_factor[idx] = clampf(w0 * c0.b + w1 * c1.b + w2 * c2.b, 0.0, 1.0)
								_path_mask[idx] = clampf(w0 * c0.a + w1 * c1.a + w2 * c2.a, 0.0, 1.0)

	# Fill any missed border texels cleanly by nearest neighbor dilation
	var fallback_h: float = 0.0
	var valid_found: bool = false
	for i: int in range(count):
		if _heights[i] > -1.0e8:
			fallback_h = _heights[i]
			valid_found = true
			break
	if valid_found:
		for _pass: int in range(4):
			for iz: int in range(resolution):
				for ix: int in range(resolution):
					var idx: int = iz * resolution + ix
					if _heights[idx] > -1.0e8:
						continue
					var sum_h: float = 0.0
					var n_cnt: int = 0
					if ix > 0 and _heights[idx - 1] > -1.0e8:
						sum_h += _heights[idx - 1]
						n_cnt += 1
					if ix < max_idx and _heights[idx + 1] > -1.0e8:
						sum_h += _heights[idx + 1]
						n_cnt += 1
					if iz > 0 and _heights[idx - resolution] > -1.0e8:
						sum_h += _heights[idx - resolution]
						n_cnt += 1
					if iz < max_idx and _heights[idx + resolution] > -1.0e8:
						sum_h += _heights[idx + resolution]
						n_cnt += 1
					if n_cnt > 0:
						_heights[idx] = sum_h / float(n_cnt)
	for i: int in range(count):
		if _heights[i] <= -1.0e8:
			_heights[i] = fallback_h

	# Compute smooth world-space normals via central differences & apply steep-slope rock culling
	var step_x: float = domain_size_xz.x / float(resolution - 1)
	var step_z: float = domain_size_xz.y / float(resolution - 1)
	min_height = 1.0e9
	max_height = -1.0e9

	for iz: int in range(resolution):
		var z_prev: int = maxi(iz - 1, 0)
		var z_next: int = mini(iz + 1, max_idx)
		var dz: float = float(z_next - z_prev) * step_z
		for ix: int in range(resolution):
			var x_prev: int = maxi(ix - 1, 0)
			var x_next: int = mini(ix + 1, max_idx)
			var dx: float = float(x_next - x_prev) * step_x
			var idx: int = iz * resolution + ix
			var h: float = _heights[idx]
			min_height = minf(min_height, h)
			max_height = maxf(max_height, h)

			var dhdx: float = (_heights[iz * resolution + x_next] - _heights[iz * resolution + x_prev]) / maxf(dx, 1e-4)
			var dhdz: float = (_heights[z_next * resolution + ix] - _heights[z_prev * resolution + ix]) / maxf(dz, 1e-4)
			var n: Vector3 = Vector3(-dhdx, 1.0, -dhdz).normalized()
			_normals_x[idx] = n.x
			_normals_z[idx] = n.z

			# Steep rocky cliffs automatically suppress grass density
			var slope_mask: float = clampf((n.y - min_slope_normal_y) / maxf(0.92 - min_slope_normal_y, 0.05), 0.0, 1.0)
			_density[idx] *= slope_mask

	_build_height_bounds()
	_upload_textures()


## Carves out circular rock / prop exclusion zones from grass density after terrain baking.
func carve_exclusion_circles(circles: Array[Vector4]) -> void:
	if _heights.is_empty():
		return
	var step_x: float = domain_size_xz.x / float(resolution - 1)
	var step_z: float = domain_size_xz.y / float(resolution - 1)
	for c: Vector4 in circles:
		var cx: float = c.x
		var cz: float = c.y
		var inner_r: float = maxf(c.z, 0.1)
		var feather: float = maxf(c.w, 0.25)
		var outer_r: float = inner_r + feather
		var min_ix: int = maxi(int(floorf((cx - outer_r - domain_origin_xz.x) / step_x)), 0)
		var max_ix: int = mini(int(ceilf((cx + outer_r - domain_origin_xz.x) / step_x)), resolution - 1)
		var min_iz: int = maxi(int(floorf((cz - outer_r - domain_origin_xz.y) / step_z)), 0)
		var max_iz: int = mini(int(ceilf((cz + outer_r - domain_origin_xz.y) / step_z)), resolution - 1)
		for iz: int in range(min_iz, max_iz + 1):
			var wz: float = domain_origin_xz.y + float(iz) * step_z
			for ix: int in range(min_ix, max_ix + 1):
				var wx: float = domain_origin_xz.x + float(ix) * step_x
				var d: float = Vector2(wx - cx, wz - cz).length()
				if d < outer_r:
					var keep: float = clampf((d - inner_r) / feather, 0.0, 1.0)
					keep = keep * keep * (3.0 - 2.0 * keep)
					var idx: int = iz * resolution + ix
					_density[idx] *= keep
					_species_height[idx] *= lerpf(0.45, 1.0, keep)
	_upload_textures()


func _upload_textures() -> void:
	# Pack height_normal_texture: RGBAF (R=height, G=normal.x, B=normal.z, A=density)
	var hn_floats := PackedFloat32Array()
	hn_floats.resize(resolution * resolution * 4)
	var bio_bytes := PackedByteArray()
	bio_bytes.resize(resolution * resolution * 4)

	for i: int in range(resolution * resolution):
		var o: int = i * 4
		hn_floats[o + 0] = _heights[i]
		hn_floats[o + 1] = _normals_x[i]
		hn_floats[o + 2] = _normals_z[i]
		hn_floats[o + 3] = _density[i]

		bio_bytes[o + 0] = clampi(int(roundf(_density[i] * 255.0)), 0, 255)
		bio_bytes[o + 1] = clampi(int(roundf(_species_height[i] * 255.0)), 0, 255)
		bio_bytes[o + 2] = clampi(int(roundf(_dry_factor[i] * 255.0)), 0, 255)
		bio_bytes[o + 3] = clampi(int(roundf(_path_mask[i] * 255.0)), 0, 255)

	var hn_img: Image = Image.create_from_data(resolution, resolution, false, Image.FORMAT_RGBAF, hn_floats.to_byte_array())
	if height_normal_texture == null:
		height_normal_texture = ImageTexture.create_from_image(hn_img)
	else:
		height_normal_texture.update(hn_img)

	var bio_img: Image = Image.create_from_data(resolution, resolution, false, Image.FORMAT_RGBA8, bio_bytes)
	if biome_texture == null:
		biome_texture = ImageTexture.create_from_image(bio_img)
	else:
		biome_texture.update(bio_img)


## Bilinear CPU terrain height sample for placing characters, boulders, cameras, and explosions.
func sample_height(world_x: float, world_z: float) -> float:
	if _heights.is_empty():
		return 0.0
	var fx: float = clampf((world_x - domain_origin_xz.x) / domain_size_xz.x, 0.0, 1.0) * float(resolution - 1)
	var fz: float = clampf((world_z - domain_origin_xz.y) / domain_size_xz.y, 0.0, 1.0) * float(resolution - 1)
	var x0: int = mini(int(floorf(fx)), resolution - 2)
	var z0: int = mini(int(floorf(fz)), resolution - 2)
	var tx: float = fx - float(x0)
	var tz: float = fz - float(z0)
	var h00: float = _heights[z0 * resolution + x0]
	var h10: float = _heights[z0 * resolution + x0 + 1]
	var h01: float = _heights[(z0 + 1) * resolution + x0]
	var h11: float = _heights[(z0 + 1) * resolution + x0 + 1]
	return lerpf(lerpf(h00, h10, tx), lerpf(h01, h11, tx), tz)


func sample_normal(world_x: float, world_z: float) -> Vector3:
	if _normals_x.is_empty():
		return Vector3.UP
	var fx: float = clampf((world_x - domain_origin_xz.x) / domain_size_xz.x, 0.0, 1.0) * float(resolution - 1)
	var fz: float = clampf((world_z - domain_origin_xz.y) / domain_size_xz.y, 0.0, 1.0) * float(resolution - 1)
	var ix: int = clampi(int(roundf(fx)), 0, resolution - 1)
	var iz: int = clampi(int(roundf(fz)), 0, resolution - 1)
	var idx: int = iz * resolution + ix
	var nx: float = _normals_x[idx]
	var nz: float = _normals_z[idx]
	var ny: float = sqrt(maxf(1.0 - nx * nx - nz * nz, 0.01))
	return Vector3(nx, ny, nz).normalized()


const BOUNDS_BLOCK: int = 8

var _bounds_dim: int = 0
var _bounds_min: PackedFloat32Array = PackedFloat32Array()
var _bounds_max: PackedFloat32Array = PackedFloat32Array()


## Lowest and highest ground in blocks of texels, so tile bounds cannot miss a peak between samples.
func _build_height_bounds() -> void:
	_bounds_dim = ceili(float(resolution) / float(BOUNDS_BLOCK))
	_bounds_min.resize(_bounds_dim * _bounds_dim)
	_bounds_max.resize(_bounds_dim * _bounds_dim)
	_bounds_min.fill(1.0e9)
	_bounds_max.fill(-1.0e9)
	for iz: int in resolution:
		@warning_ignore("integer_division")
		var row: int = (iz / BOUNDS_BLOCK) * _bounds_dim
		for ix: int in resolution:
			@warning_ignore("integer_division")
			var b: int = row + ix / BOUNDS_BLOCK
			var h: float = _heights[iz * resolution + ix]
			_bounds_min[b] = minf(_bounds_min[b], h)
			_bounds_max[b] = maxf(_bounds_max[b], h)


## Lowest (x) and highest (y) ground under a square tile, for its culling box.
func get_tile_y_bounds(tile_x: float, tile_z: float, tile_size: float) -> Vector2:
	if _bounds_dim == 0:
		return Vector2(-2.0, 4.0)
	var to_block := Vector2(resolution - 1, resolution - 1) / domain_size_xz / float(BOUNDS_BLOCK)
	var from: Vector2 = (Vector2(tile_x, tile_z) - domain_origin_xz) * to_block
	var to: Vector2 = from + Vector2(tile_size, tile_size) * to_block
	var result := Vector2(1.0e9, -1.0e9)
	for bz: int in range(clampi(floori(from.y - 0.13), 0, _bounds_dim - 1), clampi(floori(to.y + 0.13), 0, _bounds_dim - 1) + 1):
		for bx: int in range(clampi(floori(from.x - 0.13), 0, _bounds_dim - 1), clampi(floori(to.x + 0.13), 0, _bounds_dim - 1) + 1):
			result.x = minf(result.x, _bounds_min[bz * _bounds_dim + bx])
			result.y = maxf(result.y, _bounds_max[bz * _bounds_dim + bx])
	return result
