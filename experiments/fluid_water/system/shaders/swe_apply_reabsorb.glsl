#[compute]
#version 450

// Applies atomic particle re-absorption (mass, momentum, foam) back into
// the SWE state AND handles continuous recirculation fluid sources / level drains.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(rgba32f, set = 0, binding = 0) uniform image2D state_tex;
layout(r32f, set = 0, binding = 1) uniform readonly image2D bed_tex;

layout(std430, set = 0, binding = 2) buffer ReabsorbBuffer {
	int accum[];
};

struct FluidSourceData {
	vec4 pos_rad_rate;  // xy = world XZ, z = radius (m), w = inflow height rate (m/s) OR target_eta if negative flag
	vec4 vel_mode;      // xy = target velocity (m/s), z = foam, w = mode (0=inflow, 1=level_regulator)
};

layout(std430, set = 0, binding = 3) readonly buffer SourceBuffer {
	FluidSourceData sources[8];
};

layout(push_constant, std430) uniform Params {
	ivec2 grid_size;
	vec2 domain_size;
	vec2 domain_origin_xz;
	int source_count;
	float dt;
} p;

void main() {
	ivec2 id = ivec2(gl_GlobalInvocationID.xy);
	if (id.x >= p.grid_size.x || id.y >= p.grid_size.y) {
		return;
	}

	vec4 s = imageLoad(state_tex, id);
	float b = imageLoad(bed_tex, id).r;
	float h = max(s.x, 0.0);
	vec2 q = s.yz;
	float foam = s.w;

	// 1. Apply and clear atomic 3D particle re-absorption
	int base = (id.y * p.grid_size.x + id.x) * 4;
	int a_dh = accum[base + 0];
	int a_qx = accum[base + 1];
	int a_qz = accum[base + 2];
	int a_fm = accum[base + 3];

	if (a_dh != 0 || a_qx != 0 || a_qz != 0 || a_fm != 0) {
		const float INV_FP = 1.0 / 1048576.0;
		float dh = float(a_dh) * INV_FP;
		vec2 dq = vec2(float(a_qx) * INV_FP, float(a_qz) * INV_FP);
		float dfm = float(a_fm) * INV_FP;

		h += dh;
		q += dq;
		foam = clamp(foam + dfm, 0.0, 2.0);

		accum[base + 0] = 0;
		accum[base + 1] = 0;
		accum[base + 2] = 0;
		accum[base + 3] = 0;
	}

	// 2. Apply continuous sources / recirculation level regulators
	if (p.source_count > 0) {
		vec2 cell_sz = p.domain_size / vec2(p.grid_size);
		vec2 world_xz = p.domain_origin_xz - p.domain_size * 0.5 + (vec2(id) + 0.5) * cell_sz;

		for (int i = 0; i < p.source_count && i < 8; i++) {
			vec2 src_xz = sources[i].pos_rad_rate.xy;
			float rad = max(sources[i].pos_rad_rate.z, 0.1);
			float rate = sources[i].pos_rad_rate.w;
			vec2 tvel = sources[i].vel_mode.xy;
			float sfoam = sources[i].vel_mode.z;
			float mode = sources[i].vel_mode.w;

			float d = length(world_xz - src_xz);
			if (d >= rad) {
				continue;
			}
			float w = smoothstep(rad, rad * 0.25, d);

			if (mode < 0.5) {
				// Mode 0: Continuous Inflow Source (e.g. upper waterfall headwater)
				// Smoothly tops up target depth & accelerates flow downstream without over-piling
				float target_h = max(rate, 0.02);
				float add_h = max(0.0, target_h - h) * min(1.0, p.dt * 7.5 * w);
				h += add_h;
				q = mix(q, h * tvel, clamp(p.dt * 6.0 * w, 0.0, 0.65));
				foam = clamp(foam + sfoam * p.dt * w, 0.0, 2.0);
			} else {
				// Mode 1: Gentle Recirculation Level Regulator (prevents lower pool from overfilling)
				float target_eta = rate;
				float cur_eta = b + h;
				if (cur_eta > target_eta && h > 0.08) {
					float drain = (cur_eta - target_eta) * min(0.35, p.dt * 0.85 * w);
					float h_new = max(0.05, h - drain);
					q *= (h_new / max(h, 1e-5));
					h = h_new;
				}
			}
		}
	}

	imageStore(state_tex, id, vec4(h, q.x, q.y, foam));
}
