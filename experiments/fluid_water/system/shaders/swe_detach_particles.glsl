#[compute]
#version 450

// Turns water that leaves the height field into 3D particles.
//
//  - Free overfall: flow runs over a ledge fast enough that its ballistic path clears the bed.
//  - Plunging crest: the front of a wave has become too steep for a height field to represent.
//
// Volume is conserved exactly. Water is taken out of a cell at a physical rate into that cell's
// `pending` volume, and leaves as particles of one fixed size once there is enough of it, so the result
// does not depend on frame rate. If no particle is free, the water goes back into the cell.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(rgba32f, set = 0, binding = 0) uniform image2D state_tex;
layout(r32f, set = 0, binding = 1) uniform readonly image2D bed_tex;

struct FluidParticle {
	vec4 pos_vol;  // xyz = world position, w = volume (m3); 0 = free slot
	vec4 vel_age;  // xyz = velocity (m/s), w = age (s)
	vec4 meta;     // x = kind (0 overfall, 1 crest, 2 splash), y = radius (m), z = air content, w = seed
};

layout(std430, set = 0, binding = 2) buffer ParticlePool { FluidParticle particles[]; };
layout(std430, set = 0, binding = 3) buffer FreeList { int free_count; int _pad[3]; int free_ids[]; };
layout(std430, set = 0, binding = 4) buffer PendingVolume { float pending[]; };

layout(push_constant, std430) uniform Params {
	ivec2 grid_size;
	vec2 domain_size;
	vec2 domain_origin_xz;
	float dt;
	float time;
	float particle_volume;
	float ledge_drop;
	float breaker_slope;
	float breaker_speed;
	float gravity;
	float _pad0;
	float _pad1;
	float _pad2;
} p;

const float LOOK_AHEAD = 0.3; // metres
const int MAX_PER_CELL = 8;

float hash13(vec3 q) {
	q = fract(q * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

bool emit_particle(vec3 pos, vec3 vel, float kind, float air, float seed) {
	int slot = atomicAdd(free_count, -1) - 1;
	if (slot < 0) {
		atomicAdd(free_count, 1);
		return false;
	}
	int idx = free_ids[slot];
	float radius = pow(p.particle_volume * 0.2387324, 1.0 / 3.0); // sphere of that volume
	particles[idx].pos_vol = vec4(pos, p.particle_volume);
	particles[idx].vel_age = vec4(vel, 0.0);
	particles[idx].meta = vec4(kind, radius, air, seed);
	return true;
}

void main() {
	ivec2 id = ivec2(gl_GlobalInvocationID.xy);
	if (id.x >= p.grid_size.x || id.y >= p.grid_size.y) {
		return;
	}
	int cell_index = id.y * p.grid_size.x + id.x;
	float pend = pending[cell_index];
	vec4 s = imageLoad(state_tex, id);
	float h = max(s.x, 0.0);
	bool inside = all(greaterThan(id, ivec2(1))) && all(lessThan(id, p.grid_size - 2));
	if (pend <= 0.0 && (h < 0.008 || !inside)) {
		return;
	}

	vec2 cell = p.domain_size / vec2(p.grid_size);
	float area = cell.x * cell.y;
	vec2 vel = s.yz / max(h, 0.008);
	float speed = length(vel);
	vec2 dir = speed > 1e-3 ? vel / speed : vec2(0.0);
	float b0 = imageLoad(bed_tex, id).r;

	float taken = 0.0; // metres of depth removed this frame
	float kind = 0.0;
	vec3 launch = vec3(0.0);
	float air = clamp(s.w * 0.12, 0.0, 0.25);

	if (inside && h >= 0.008 && speed > 0.15) {
		vec2 grad_b = vec2(
			imageLoad(bed_tex, id + ivec2(1, 0)).r - imageLoad(bed_tex, id - ivec2(1, 0)).r,
			imageLoad(bed_tex, id + ivec2(0, 1)).r - imageLoad(bed_tex, id - ivec2(0, 1)).r) / (2.0 * cell);

		// Free overfall. What matters is the drop to whatever is downstream, bed or water.
		ivec2 ahead = clamp(id + ivec2(round(dir * LOOK_AHEAD / cell)), ivec2(0), p.grid_size - 1);
		float below = imageLoad(bed_tex, ahead).r + max(imageLoad(state_tex, ahead).x, 0.0);
		float drop = b0 - below;
		float ballistic = 0.5 * p.gravity * LOOK_AHEAD * LOOK_AHEAD / (speed * speed);
		if (drop > max(p.ledge_drop, ballistic * 1.2)) {
			taken = h * (1.0 - exp(-p.dt * speed / (1.5 * min(cell.x, cell.y))));
			launch = vec3(vel.x, clamp(dot(grad_b, vel), -3.0, 0.0), vel.y);
		} else if (h > 0.04 && speed > p.breaker_speed && drop < 0.15) {
			float eE = imageLoad(bed_tex, id + ivec2(1, 0)).r + max(imageLoad(state_tex, id + ivec2(1, 0)).x, 0.0);
			float eW = imageLoad(bed_tex, id - ivec2(1, 0)).r + max(imageLoad(state_tex, id - ivec2(1, 0)).x, 0.0);
			float eN = imageLoad(bed_tex, id + ivec2(0, 1)).r + max(imageLoad(state_tex, id + ivec2(0, 1)).x, 0.0);
			float eS = imageLoad(bed_tex, id - ivec2(0, 1)).r + max(imageLoad(state_tex, id - ivec2(0, 1)).x, 0.0);
			vec2 grad_eta = vec2(eE - eW, eN - eS) / (2.0 * cell);
			float crest = (b0 + h) - 0.25 * (eE + eW + eN + eS);
			float front = -dot(grad_eta, dir);
			if (front > p.breaker_slope && crest > 0.0014 && dot(grad_b, dir) > 0.03 && length(grad_b) < 0.8) {
				float strength = clamp((front - p.breaker_slope) * 1.9, 0.08, 0.6);
				taken = h * min(6.0 * strength * p.dt, 0.3);
				kind = 1.0;
				// Speed of the wave form itself: the surface here rises by -div(h u), and a front of this slope
				// that rises so fast must be moving at the ratio of the two. The lip runs a little ahead.
				float outflow = (imageLoad(state_tex, id + ivec2(1, 0)).y - imageLoad(state_tex, id - ivec2(1, 0)).y) / (2.0 * cell.x)
						+ (imageLoad(state_tex, id + ivec2(0, 1)).z - imageLoad(state_tex, id - ivec2(0, 1)).z) / (2.0 * cell.y);
				float wave_speed = clamp(-outflow / front, speed, 2.0 * sqrt(p.gravity * h) + speed);
				float forward = wave_speed * 1.1;
				launch = vec3(dir.x * forward, clamp(0.25 + 0.6 * front, 0.25, 1.1), dir.y * forward);
			}
		}
	}

	if (pend > p.particle_volume * float(MAX_PER_CELL)) {
		taken = 0.0; // cannot emit fast enough; leave the rest in the grid
	}
	float h_new = h - taken;
	pend += taken * area;

	if (length(launch) > 0.0) {
		vec2 centre = p.domain_origin_xz - p.domain_size * 0.5 + (vec2(id) + 0.5) * cell;
		for (int i = 0; i < MAX_PER_CELL; i++) {
			vec3 key = vec3(vec2(id), fract(p.time * 0.731) * 977.0 + float(i) * 17.0);
			float r1 = hash13(key);
			// Between one and two particles' worth, so neighbouring cells do not fire in step.
			if (pend < p.particle_volume * (1.0 + r1)) {
				break;
			}
			float r2 = hash13(key + 31.7);
			float r3 = hash13(key + 73.1);
			float r4 = hash13(key + 113.9);
			vec3 v = launch * (0.94 + 0.12 * r1);
			v += (vec3(r2, r3, r4) - 0.5) * 0.10 * length(launch);
			vec3 pos = vec3(centre.x + (r3 - 0.5) * cell.x, b0 + h * r2, centre.y + (r4 - 0.5) * cell.y);
			pos += v * p.dt * r1; // spread emission over the frame
			if (!emit_particle(pos, v, kind, air + (kind > 0.5 ? 0.2 : 0.0), r4)) {
				h_new += pend / area;
				pend = 0.0;
				break;
			}
			pend -= p.particle_volume;
		}
	} else if (pend > 0.0) {
		h_new += pend / area;
		pend = 0.0;
	}

	pending[cell_index] = pend;
	float keep = h > 1e-5 ? min(h_new / h, 1.0) : 0.0;
	float foam = s.w + (taken > 0.0 ? p.dt * (kind > 0.5 ? 5.0 : 1.5) : 0.0);
	imageStore(state_tex, id, vec4(h_new, s.yz * keep, min(foam, 2.0)));
}
