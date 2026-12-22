#[compute]
#version 450

// Bakes a signed distance field from a triangle soup.
//  mode 0  accumulate: closest triangle distance and winding number (solid angle) for a batch of triangles
//  mode 1  inside/outside from the winding number, which also closes holes such as the open edge of a bust
//  mode 2  squared distance to the nearest cell of the other side, one axis per dispatch (exact, separable)
//  mode 3  final distance: triangles near the outer surface, the cell distance elsewhere. Triangles inside the
//          body (eye sockets) and the closed holes then behave like a solid body.
//  mode 4  start of the reachable space: the border of the box
//  mode 5  reachable space grows along one axis, only where a ball of the closing radius fits
//  mode 6  the reachable space as the only outside cells, for another round of mode 2
//  mode 7  whatever that ball cannot touch is inside: mouth, nostrils, ear canals

layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;

layout(set = 0, binding = 0, std430) readonly buffer Triangles { vec4 corners[]; };
layout(set = 0, binding = 1, std430) buffer Accumulated { vec2 acc[]; };  // squared distance, winding
layout(set = 0, binding = 2, std430) buffer CellsA { vec2 cells_a[]; };   // squared distance to inside, to outside
layout(set = 0, binding = 3, std430) buffer CellsB { vec2 cells_b[]; };
layout(set = 0, binding = 4, std430) buffer Result { float result[]; };

layout(push_constant, std430) uniform Params {
	ivec4 size;    // xyz = cells, w = mode
	vec4 origin;   // xyz = centre of cell 0, w = cell size
	ivec4 range;   // x = first triangle, y = end triangle, z = axis, w = read from B
	vec4 closing;  // x = closing radius
} pc;

const float FAR = 1e9;

int cell_index(ivec3 c) {
	return c.x + pc.size.x * (c.y + pc.size.y * c.z);
}

float triangle_distance_sq(vec3 p, vec3 a, vec3 b, vec3 c) {
	vec3 ba = b - a, pa = p - a, cb = c - b, pb = p - b, ac = a - c, pc_ = p - c;
	vec3 n = cross(ba, ac);
	float outside = sign(dot(cross(ba, n), pa)) + sign(dot(cross(cb, n), pb)) + sign(dot(cross(ac, n), pc_));
	if (outside < 2.0) {
		vec3 e0 = ba * clamp(dot(ba, pa) / max(dot(ba, ba), 1e-20), 0.0, 1.0) - pa;
		vec3 e1 = cb * clamp(dot(cb, pb) / max(dot(cb, cb), 1e-20), 0.0, 1.0) - pb;
		vec3 e2 = ac * clamp(dot(ac, pc_) / max(dot(ac, ac), 1e-20), 0.0, 1.0) - pc_;
		return min(dot(e0, e0), min(dot(e1, e1), dot(e2, e2)));
	}
	return dot(n, pa) * dot(n, pa) / max(dot(n, n), 1e-20);
}

float solid_angle(vec3 a, vec3 b, vec3 c) {
	float la = length(a), lb = length(b), lc = length(c);
	return 2.0 * atan(dot(a, cross(b, c)), la * lb * lc + dot(a, b) * lc + dot(b, c) * la + dot(c, a) * lb);
}

vec2 read_cells(int i) {
	return pc.range.w == 0 ? cells_a[i] : cells_b[i];
}

void main() {
	ivec3 cell = ivec3(gl_GlobalInvocationID);
	if (any(greaterThanEqual(cell, pc.size.xyz))) {
		return;
	}
	int i = cell_index(cell);
	int mode = pc.size.w;
	if (mode == 0) {
		vec3 p = pc.origin.xyz + vec3(cell) * pc.origin.w;
		vec2 sum = pc.range.x == 0 ? vec2(FAR, 0.0) : acc[i];
		for (int t = pc.range.x; t < pc.range.y; t++) {
			vec3 a = corners[t * 3].xyz;
			vec3 b = corners[t * 3 + 1].xyz;
			vec3 c = corners[t * 3 + 2].xyz;
			sum.x = min(sum.x, triangle_distance_sq(p, a, b, c));
			sum.y += solid_angle(a - p, b - p, c - p);
		}
		acc[i] = sum;
	} else if (mode == 1) {
		bool inside = abs(acc[i].y) > 6.2831853; // half of the full sphere, either triangle orientation
		cells_a[i] = inside ? vec2(0.0, FAR) : vec2(FAR, 0.0);
	} else if (mode == 2) {
		int axis = pc.range.z;
		vec2 best = vec2(FAR);
		ivec3 other = cell;
		for (int k = 0; k < pc.size[axis]; k++) {
			other[axis] = k;
			float step_distance = float(k - cell[axis]) * pc.origin.w;
			best = min(best, read_cells(cell_index(other)) + step_distance * step_distance);
		}
		if (pc.range.w == 0) {
			cells_b[i] = best;
		} else {
			cells_a[i] = best;
		}
	} else if (mode == 4) {
		acc[i].y = any(equal(cell, ivec3(0))) || any(equal(cell, pc.size.xyz - 1)) ? 1.0 : 0.0;
	} else if (mode == 5) {
		int axis = pc.range.z;
		if (acc[i].y > 0.5 || result[i] < pc.closing.x) {
			return;
		}
		for (int dir = -1; dir <= 1; dir += 2) {
			ivec3 other = cell;
			for (other[axis] += dir; other[axis] >= 0 && other[axis] < pc.size[axis]; other[axis] += dir) {
				int o = cell_index(other);
				if (result[o] < pc.closing.x) {
					break;
				}
				if (acc[o].y > 0.5) {
					acc[i].y = 1.0;
					return;
				}
			}
		}
	} else if (mode == 6) {
		cells_a[i] = vec2(FAR, acc[i].y > 0.5 ? 0.0 : FAR);
	} else if (mode == 7) {
		bool inside = result[i] < 0.0 || sqrt(read_cells(i).y) > pc.closing.x + 0.5 * pc.origin.w;
		cells_a[i] = inside ? vec2(0.0, FAR) : vec2(FAR, 0.0);
	} else {
		vec2 cells = sqrt(read_cells(i));
		bool inside = cells.x <= 0.0;
		float h = pc.origin.w;
		float by_cells = max((inside ? cells.y : cells.x) - 0.5 * h, 0.0);
		float by_triangles = sqrt(acc[i].x);
		float d = by_triangles > by_cells - 1.5 * h ? min(by_triangles, by_cells + 0.5 * h) : by_cells;
		result[i] = inside ? -d : d;
	}
}
