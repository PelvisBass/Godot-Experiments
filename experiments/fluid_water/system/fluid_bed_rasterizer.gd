class_name FluidBedRasterizer
extends RefCounted

## Synchronous float32 triangle rasterizer that bakes exact world-space bed
## elevation B(x, z) from any set of MeshInstance3D nodes (imported GLB levels,
## procedural meshes, obstacles/piers) onto a 2D SWE grid on Frame 0.


static func bake_bed_heights(
	meshes: Array[MeshInstance3D],
	origin_xz: Vector2,
	domain_size: Vector2,
	grid_size: Vector2i,
	min_y: float = -2.0,
	max_y: float = 10.0,
	default_floor_y: float = 0.0
) -> PackedFloat32Array:
	var nx: int = maxi(grid_size.x, 2)
	var nz: int = maxi(grid_size.y, 2)
	var total: int = nx * nz
	var heights := PackedFloat32Array()
	heights.resize(total)
	var unset_val: float = -1e20
	for i in range(total):
		heights[i] = unset_val

	var half_x: float = domain_size.x * 0.5
	var half_z: float = domain_size.y * 0.5
	var min_x: float = origin_xz.x - half_x
	var min_z: float = origin_xz.y - half_z
	var inv_dx: float = float(nx) / maxf(domain_size.x, 1e-4)
	var inv_dz: float = float(nz) / maxf(domain_size.y, 1e-4)
	var dx: float = domain_size.x / float(nx)
	var dz: float = domain_size.y / float(nz)

	for mi in meshes:
		if not is_instance_valid(mi) or mi.mesh == null:
			continue
		var xform: Transform3D = mi.global_transform
		var mesh: Mesh = mi.mesh
		var surf_count: int = mesh.get_surface_count()
		for s in range(surf_count):
			var arrays: Array = mesh.surface_get_arrays(s)
			if arrays.is_empty():
				continue
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			if verts.is_empty():
				continue
			var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
			@warning_ignore("integer_division")
			var tri_count: int = (indices.size() / 3) if not indices.is_empty() else (verts.size() / 3)

			for t in range(tri_count):
				var i0: int = indices[t * 3] if not indices.is_empty() else t * 3
				var i1: int = indices[t * 3 + 1] if not indices.is_empty() else t * 3 + 1
				var i2: int = indices[t * 3 + 2] if not indices.is_empty() else t * 3 + 2

				var v0: Vector3 = xform * verts[i0]
				var v1: Vector3 = xform * verts[i1]
				var v2: Vector3 = xform * verts[i2]

				# Ignore strictly downward-facing underside triangles
				var normal: Vector3 = (v2 - v0).cross(v1 - v0)
				if normal.y <= 1e-6:
					continue

				# Quick vertical reject
				var tri_min_y: float = minf(v0.y, minf(v1.y, v2.y))
				var tri_max_y: float = maxf(v0.y, maxf(v1.y, v2.y))
				if tri_max_y < min_y or tri_min_y > max_y:
					continue

				# 2D XZ bounding box in grid coordinates
				var tx0: float = minf(v0.x, minf(v1.x, v2.x))
				var tx1: float = maxf(v0.x, maxf(v1.x, v2.x))
				var tz0: float = minf(v0.z, minf(v1.z, v2.z))
				var tz1: float = maxf(v0.z, maxf(v1.z, v2.z))

				var ix0: int = clampi(int(floor((tx0 - min_x) * inv_dx)) - 1, 0, nx - 1)
				var ix1: int = clampi(int(ceil((tx1 - min_x) * inv_dx)) + 1, 0, nx - 1)
				var iz0: int = clampi(int(floor((tz0 - min_z) * inv_dz)) - 1, 0, nz - 1)
				var iz1: int = clampi(int(ceil((tz1 - min_z) * inv_dz)) + 1, 0, nz - 1)

				var denom: float = (v1.z - v2.z) * (v0.x - v2.x) + (v2.x - v1.x) * (v0.z - v2.z)
				if absf(denom) < 1e-10:
					continue
				var inv_denom: float = 1.0 / denom

				for iz in range(iz0, iz1 + 1):
					var pz: float = min_z + (float(iz) + 0.5) * dz
					var row_off: int = iz * nx
					for ix in range(ix0, ix1 + 1):
						var px: float = min_x + (float(ix) + 0.5) * dx
						var w0: float = ((v1.z - v2.z) * (px - v2.x) + (v2.x - v1.x) * (pz - v2.z)) * inv_denom
						if w0 < -1e-4:
							continue
						var w1: float = ((v2.z - v0.z) * (px - v2.x) + (v0.x - v2.x) * (pz - v2.z)) * inv_denom
						if w1 < -1e-4:
							continue
						var w2: float = 1.0 - w0 - w1
						if w2 < -1e-4:
							continue
						var y_val: float = w0 * v0.y + w1 * v1.y + w2 * v2.y
						if y_val >= min_y and y_val <= max_y:
							var idx: int = row_off + ix
							if y_val > heights[idx]:
								heights[idx] = y_val

	# Fill any missed border cells cleanly with nearest valid value or default_floor_y
	for iz in range(nz):
		for ix in range(nx):
			var idx: int = iz * nx + ix
			if heights[idx] <= unset_val * 0.5:
				var sum_h: float = 0.0
				var cnt: int = 0
				for dz_i in range(-1, 2):
					var nz_i: int = clampi(iz + dz_i, 0, nz - 1)
					for dx_i in range(-1, 2):
						var nx_i: int = clampi(ix + dx_i, 0, nx - 1)
						var nh: float = heights[nz_i * nx + nx_i]
						if nh > unset_val * 0.5:
							sum_h += nh
							cnt += 1
				heights[idx] = (sum_h / float(cnt)) if cnt > 0 else default_floor_y

	return heights


static func collect_meshes_under(root: Node, name_prefixes: PackedStringArray = PackedStringArray()) -> Array[MeshInstance3D]:
	var result: Array[MeshInstance3D] = []
	if not is_instance_valid(root):
		return result
	_collect_recursive(root, name_prefixes, result)
	return result


static func _collect_recursive(node: Node, prefixes: PackedStringArray, out_list: Array[MeshInstance3D]) -> void:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if prefixes.is_empty():
			out_list.append(mi)
		else:
			for pref in prefixes:
				if mi.name.begins_with(pref):
					out_list.append(mi)
					break
	for child in node.get_children():
		_collect_recursive(child, prefixes, out_list)
