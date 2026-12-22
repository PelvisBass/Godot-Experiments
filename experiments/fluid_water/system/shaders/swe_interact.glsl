#[compute]
#version 450

// Applies interactive user/rigid-body impulses to the conservative SWE state
// while preserving total fluid mass cleanly (momentum & dipole displacement).

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(rgba32f, set = 0, binding = 0) uniform image2D state_tex;
layout(r32f, set = 0, binding = 1) uniform readonly image2D bed_tex;

struct Impulse {
	vec4 pos_rad_str; // xy = grid UV (0..1), z = radius in meters, w = radial push strength (m/s)
	vec4 vel_foam;    // xy = directional velocity push (m/s), z = foam inject, w = height delta (optional)
};

layout(std430, set = 0, binding = 2) readonly buffer ImpulseBuffer {
	Impulse impulses[32];
};

layout(push_constant, std430) uniform Params {
	ivec2 grid_size;
	float domain_size_x;
	float domain_size_z;
	int impulse_count;
	float dt;
	float dry_eps;
	float rain_intensity;
	float sim_time;
	float _pad0;
	float _pad1;
	float _pad2;
} p;

float hash13(vec3 q) {
	q = fract(q * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

void main() {
	ivec2 id = ivec2(gl_GlobalInvocationID.xy);
	if (id.x >= p.grid_size.x || id.y >= p.grid_size.y) {
		return;
	}
	if (p.impulse_count <= 0 && p.rain_intensity <= 0.001) {
		return;
	}

	vec4 s = imageLoad(state_tex, id);
	float h = max(s.x, 0.0);
	vec2 q = s.yz;
	float foam = s.w;

	// Physical GPU raindrop ripple injection across wet cells (zero CPU overhead)
	if (p.rain_intensity > 0.001 && h > p.dry_eps * 4.0) {
		float frame_bucket = floor(p.sim_time * 32.0);
		float r = hash13(vec3(vec2(id), frame_bucket));
		float drop_prob = p.rain_intensity * 0.0022;
		if (r < drop_prob) {
			float ang = hash13(vec3(vec2(id) + 19.7, frame_bucket)) * 6.2831853;
			float drop_kick = (0.35 + 0.55 * p.rain_intensity) * min(h, 0.25);
			q += vec2(cos(ang), sin(ang)) * drop_kick;
		}
	}

	vec2 uv = (vec2(id) + 0.5) / vec2(p.grid_size);
	vec2 world_p = uv * vec2(p.domain_size_x, p.domain_size_z);

	for (int i = 0; i < p.impulse_count && i < 32; i++) {
		vec2 center = impulses[i].pos_rad_str.xy * vec2(p.domain_size_x, p.domain_size_z);
		float rad = max(impulses[i].pos_rad_str.z, 0.05);
		float radial_str = impulses[i].pos_rad_str.w;
		vec2 dir_vel = impulses[i].vel_foam.xy;
		float foam_add = impulses[i].vel_foam.z;
		float h_delta = impulses[i].vel_foam.w;

		vec2 delta = world_p - center;
		float dist = length(delta);
		if (dist >= rad * 1.6) {
			continue;
		}

		// Smooth bell kernel
		float t = dist / rad;
		float w = exp(-t * t * 2.2);

		// Optional mass injection/drain (only if explicitly requested)
		if (abs(h_delta) > 1e-6) {
			h = max(0.0, h + h_delta * w);
		}

		if (h <= p.dry_eps) {
			continue;
		}

		// Radial outward wave splash (conserves mass: pushes momentum outward from impact center)
		if (abs(radial_str) > 1e-5 && dist > 1e-4) {
			float ring = t * exp(-t * t * 1.6); // Zero at center, peaks at r ~ 0.56*rad
			vec2 rdir = delta / dist;
			q += rdir * (radial_str * ring * h * p.dt * 24.0);
		}

		// Directional wake / drag impulse
		if (length(dir_vel) > 1e-5) {
			q += dir_vel * (w * h * p.dt * 12.0);
		}

		if (foam_add > 1e-5) {
			foam = clamp(foam + foam_add * w * p.dt * 6.0, 0.0, 2.0);
		}
	}

	imageStore(state_tex, id, vec4(h, q.x, q.y, foam));
}
