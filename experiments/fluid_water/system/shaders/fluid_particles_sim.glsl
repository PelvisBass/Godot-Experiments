#[compute]
#version 450

// Ballistic motion of airborne water, bouncing off dry terrain and returning to the height field.
// Volume and horizontal momentum are handed back exactly; nothing is ever deleted in the air.

layout(local_size_x = 128, local_size_y = 1, local_size_z = 1) in;

struct FluidParticle {
	vec4 pos_vol;
	vec4 vel_age;
	vec4 meta;
};

layout(std430, set = 0, binding = 0) buffer ParticlePool { FluidParticle particles[]; };
layout(rgba32f, set = 0, binding = 1) uniform readonly image2D render_state_tex; // eta, h, u, v
layout(r32f, set = 0, binding = 2) uniform readonly image2D bed_tex;
// Per cell: depth, x momentum, z momentum, foam, in fixed point.
layout(std430, set = 0, binding = 3) buffer ReabsorbBuffer { int accum[]; };
layout(std430, set = 0, binding = 4) buffer FreeList { int free_count; int _pad[3]; int free_ids[]; };
layout(std430, set = 0, binding = 5) buffer Stats { uint stats[8]; };

layout(push_constant, std430) uniform Params {
	ivec2 grid_size;
	vec2 domain_size;
	vec2 domain_origin_xz;
	float dt;
	float gravity;
	uint max_particles;
	float drag;
	float max_age;
	float time;
} p;

const float FIXED = 1048576.0;

float hash13(vec3 q) {
	q = fract(q * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

void main() {
	uint idx = gl_GlobalInvocationID.x;
	if (idx >= p.max_particles || particles[idx].pos_vol.w <= 0.0) {
		return;
	}
	FluidParticle pt = particles[idx];
	float vol = pt.pos_vol.w;
	vec3 pos = pt.pos_vol.xyz;
	vec3 vel = pt.vel_age.xyz;
	float age = pt.vel_age.w + p.dt;
	float kind = pt.meta.x;
	float radius = pt.meta.y;
	float air = pt.meta.z;

	vel.y -= p.gravity * p.dt;
	vel *= exp(-p.drag * p.dt);
	pos += vel * p.dt;
	// Air is dragged in as the water falls and tumbles.
	air = min(air + p.dt * dot(vel, vel) * 0.045, 1.5);

	vec2 half_size = p.domain_size * 0.5 - 1.5 * p.domain_size / vec2(p.grid_size);
	vec2 rel = pos.xz - p.domain_origin_xz;
	if (abs(rel.x) > half_size.x) {
		rel.x = clamp(rel.x, -half_size.x, half_size.x);
		vel.x *= -0.35;
	}
	if (abs(rel.y) > half_size.y) {
		rel.y = clamp(rel.y, -half_size.y, half_size.y);
		vel.z *= -0.35;
	}
	pos.xz = p.domain_origin_xz + rel;

	vec2 cell = p.domain_size / vec2(p.grid_size);
	ivec2 c = clamp(ivec2((rel + p.domain_size * 0.5) / cell), ivec2(0), p.grid_size - 1);
	float bed = imageLoad(bed_tex, c).r;
	vec4 surface = imageLoad(render_state_tex, c);
	bool wet = surface.g > 0.01;
	float ground = wet ? bed + surface.g : bed;

	bool land = age > p.max_age;
	if (vel.y < 0.0 && pos.y <= ground + (wet ? 0.0 : radius)) {
		land = true;
		float r1 = hash13(vec3(float(idx), pos.xz * 91.0 + p.time));
		float r2 = hash13(vec3(float(idx) + 7.7, pos.zx * 57.0 + p.time));
		if (!wet) {
			vec3 n = normalize(vec3(
				(imageLoad(bed_tex, max(c - ivec2(1, 0), ivec2(0))).r - imageLoad(bed_tex, min(c + ivec2(1, 0), p.grid_size - 1)).r) / (2.0 * cell.x),
				1.0,
				(imageLoad(bed_tex, max(c - ivec2(0, 1), ivec2(0))).r - imageLoad(bed_tex, min(c + ivec2(0, 1), p.grid_size - 1)).r) / (2.0 * cell.y)));
			float hit = -dot(vel, n);
			if (hit > 1.0) {
				// Splash: most of the normal speed is lost, the rest spreads over the rock.
				vel += n * hit * 1.25;
				vel = vel * 0.7 + (vec3(r1, 0.5, r2) - 0.5) * hit * 0.5;
				pos.y = bed + radius * 1.05;
				air = min(air + 0.3, 1.5);
				kind = 2.0;
				land = age > p.max_age;
			}
		} else if (kind < 1.5 && vel.y < -1.8 && r1 < 0.16) {
			// Part of a plunging jet is thrown back up as splash.
			float up = -vel.y * mix(0.25, 0.6, r2);
			float turn = 6.2831853 * fract(r1 * 57.0);
			vel = vec3(vel.x * 0.5 + cos(turn) * up * 0.45, up, vel.z * 0.5 + sin(turn) * up * 0.45);
			pos.y = ground + 0.005;
			air = 1.0;
			kind = 2.0;
			land = age > p.max_age;
		}
	}

	if (land) {
		float dh = vol / (cell.x * cell.y);
		int base = (c.y * p.grid_size.x + c.x) * 4;
		atomicAdd(accum[base], int(round(dh * FIXED)));
		atomicAdd(accum[base + 1], int(round(dh * vel.x * FIXED)));
		atomicAdd(accum[base + 2], int(round(dh * vel.z * FIXED)));
		atomicAdd(accum[base + 3], int(round(dh * (0.6 + abs(vel.y) * 0.5) * (0.4 + air) * 4.0 * FIXED)));
		particles[idx].pos_vol.w = 0.0;
		int slot = atomicAdd(free_count, 1);
		free_ids[slot] = int(idx);
		return;
	}

	atomicAdd(stats[6], 1u);
	atomicAdd(stats[7], uint(vol * 1.6e7));
	particles[idx].pos_vol = vec4(pos, vol);
	particles[idx].vel_age = vec4(vel, age);
	particles[idx].meta = vec4(kind, radius, air, pt.meta.w);
}
