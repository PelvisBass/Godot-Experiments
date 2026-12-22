#[compute]
#version 450

// Prepares surface data for rendering and the frame statistics once per frame:
// render_tex: (eta_smooth, h, u, v)
// aux_tex:    (foam, speed, bed_elevation, wet_mask)
// Extrapolates eta across 1 dry neighbor cell so shoreline intersection
// with sloping terrain is razor-clean with zero stair-step creeping.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(rgba32f, set = 0, binding = 0) uniform readonly image2D state_tex;
layout(r32f, set = 0, binding = 1) uniform readonly image2D bed_tex;
layout(rgba32f, set = 0, binding = 2) uniform writeonly image2D render_tex;
layout(rgba16f, set = 0, binding = 3) uniform writeonly image2D aux_tex;
layout(r16f, set = 0, binding = 4) uniform image2D wetness_tex;
// 0 fastest signal (mm/s), 1 fastest flow (mm/s), 2 depth sum (1/1024 m), 3 wet cells,
// 4 highest / 5 lowest surface (mm, offset 1 km), 6 airborne particles, 7 airborne volume (1/16 ml).
layout(std430, set = 0, binding = 5) buffer Stats { uint stats[8]; };

layout(push_constant, std430) uniform Params {
	ivec2 grid_size;
	float dry_eps;
	float desing_eps;
	float dt;
	float dry_rate;
	float rain_wetness;
	float dx;
	float gravity;
	float hide_cliff_film; // 1 when particles draw the falling water
	float _pad0;
	float _pad1;
} p;

vec2 desing_vel(float h, vec2 q) {
	if (h <= p.dry_eps) {
		return vec2(0.0);
	}
	float h2 = h * h;
	float h4 = h2 * h2;
	float e4 = p.desing_eps * p.desing_eps * p.desing_eps * p.desing_eps;
	float denom = sqrt(h4 + max(h4, e4));
	return clamp((1.41421356 * h * q) / max(denom, 1e-12), vec2(-12.0), vec2(12.0));
}

void main() {
	ivec2 id = ivec2(gl_GlobalInvocationID.xy);
	if (id.x >= p.grid_size.x || id.y >= p.grid_size.y) {
		return;
	}

	vec4 s = imageLoad(state_tex, id);
	float b = imageLoad(bed_tex, id).r;
	float h = max(s.x, 0.0);
	vec2 vel = desing_vel(h, s.yz);
	float eta = b + h;
	float wet_mask = (h > p.dry_eps) ? 1.0 : 0.0;

	float speed = length(vel);
	if (h > p.dry_eps) {
		atomicMax(stats[0], uint((speed + sqrt(p.gravity * h)) * 1000.0));
		atomicMax(stats[1], uint(speed * 1000.0));
		atomicAdd(stats[3], 1u);
		atomicMax(stats[4], uint((eta + 1000.0) * 1000.0));
		atomicMin(stats[5], uint((eta + 1000.0) * 1000.0));
	}
	atomicAdd(stats[2], uint(h * 1024.0 + 0.5));

	// A thin film running down a cliff stretches the height field into a wall. Where particles draw the
	// falling water, hide film cells that stand clear above their lowest neighbour's water.
	if (p.hide_cliff_film > 0.5 && h > p.dry_eps) {
		float lowest = 1e9;
		vec2 slope = vec2(0.0);
		for (int axis = 0; axis < 2; axis++) {
			ivec2 d = axis == 0 ? ivec2(1, 0) : ivec2(0, 1);
			ivec2 ca = min(id + d, p.grid_size - 1);
			ivec2 cb = max(id - d, ivec2(0));
			float ba = imageLoad(bed_tex, ca).r;
			float bb = imageLoad(bed_tex, cb).r;
			slope[axis] = (ba - bb) / (2.0 * p.dx);
			lowest = min(lowest, min(ba + imageLoad(state_tex, ca).x, bb + imageLoad(state_tex, cb).x));
		}
		if (length(slope) > 1.5 && b - lowest > p.dx && h < p.dx * 2.0) {
			wet_mask = 0.0;
		}
	}

	// Extrapolate flat wet water level into adjacent dry cells (1-2 cell ring)
	// so the water mesh extends smoothly INTO sloping beaches and vertical piers
	// and lets the GPU hardware Z-buffer clip the waterline at sub-pixel precision!
	if (h <= p.dry_eps * 2.0) {
		float eta_sum = 0.0;
		float w_sum = 0.0;
		bool near_wet_1 = false;
		for (int dy = -2; dy <= 2; dy++) {
			for (int dx = -2; dx <= 2; dx++) {
				if (dx == 0 && dy == 0) {
					continue;
				}
				ivec2 nc = clamp(id + ivec2(dx, dy), ivec2(0), p.grid_size - ivec2(1));
				vec4 ns = imageLoad(state_tex, nc);
				if (ns.x > p.dry_eps * 4.0) {
					float nb = imageLoad(bed_tex, nc).r;
					int md = max(abs(dx), abs(dy));
					if (md == 1) {
						near_wet_1 = true;
					}
					// Strongly favour the nearest wet cells: a wide 1/d^2 kernel let crest cells two
					// cells away lift the ring above the local water, so the sheet climbed obstacle walls.
					float d2 = float(dx * dx + dy * dy);
					float wt = 1.0 / (d2 * d2 * d2);
					eta_sum += (nb + ns.x) * wt;
					w_sum += wt;
				}
			}
		}
		if (w_sum > 0.0) {
			// Keep the 1-cell border ring completely flush with the water plane
			// so hardware Z-buffer clips cleanly against piers & sloped beaches.
			eta = eta_sum / w_sum;
			wet_mask = near_wet_1 ? 1.0 : 0.0;
		} else {
			eta = b - 0.05;
			wet_mask = 0.0;
		}
	}

	// Persistent GPU surface wetness memory:
	// Instantly wets to 1.0 when submerged/splashed, then gradually dries when wave recedes!
	float prev_wet = imageLoad(wetness_tex, id).r;
	float cur_wet = prev_wet * exp(-p.dry_rate * p.dt);
	if (h > p.dry_eps * 2.0) {
		cur_wet = 1.0;
	} else if (wet_mask > 0.5) {
		cur_wet = max(cur_wet, 0.85);
	}
	cur_wet = clamp(max(cur_wet, p.rain_wetness), 0.0, 1.0);
	imageStore(wetness_tex, id, vec4(cur_wet, 0.0, 0.0, 0.0));

	imageStore(render_tex, id, vec4(eta, h, vel.x, vel.y));
	imageStore(aux_tex, id, vec4(s.w, speed, b, wet_mask));
}
