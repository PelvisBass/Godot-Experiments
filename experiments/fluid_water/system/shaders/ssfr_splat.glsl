#[compute]
#version 450

// Pass 2 of Narrow-Range SSFR:
// Anisotropic velocity-stretched ellipsoid particle splatting into half-res
// linear-depth, optical-thickness, and aeration buffers with scene depth occlusion.

layout(local_size_x = 128, local_size_y = 1, local_size_z = 1) in;

struct FluidParticle {
	vec4 pos_mass; // xyz = world pos, w = volume (m3); 0 = free slot
	vec4 vel_age;  // xyz = velocity (m/s), w = age (s)
	vec4 meta;     // x = kind (0 overfall, 1 crest, 2 splash), y = radius (m), z = air content, w = seed
};

layout(std430, set = 0, binding = 0) readonly buffer ParticlePool {
	FluidParticle particles[];
};

layout(set = 0, binding = 1) uniform sampler2D scene_depth_tex;
layout(std430, set = 0, binding = 2) buffer DepthBuf { uint depth_uint[]; };
layout(std430, set = 0, binding = 3) buffer ThickBuf { uint thick_uint[]; };
layout(std430, set = 0, binding = 4) buffer FoamBuf  { uint foam_uint[];  };

layout(std140, set = 0, binding = 5) uniform CameraUBO {
	mat4 view_mat;
	mat4 proj_mat;
	mat4 inv_proj_mat;
	ivec4 sizes;      // xy = full_size, zw = half_size
	vec4 params;      // x = max_particles, y = radius_scale, z = proj_y_sign, w = stretch_factor
} cam;

float linearize_scene_depth(float raw_d, vec2 uv) {
	if (raw_d <= 1e-6) {
		return 1000.0;
	}
	vec3 ndc = vec3(uv.x * 2.0 - 1.0, (1.0 - uv.y * 2.0) * cam.params.z, raw_d);
	vec4 vp = cam.inv_proj_mat * vec4(ndc, 1.0);
	return -vp.z / max(abs(vp.w), 1e-6);
}

float hash12(vec2 q) {
	vec3 p3 = fract(vec3(q.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float noise2(vec2 q) {
	vec2 i = floor(q);
	vec2 f = fract(q);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash12(i), hash12(i + vec2(1.0, 0.0)), f.x),
		mix(hash12(i + vec2(0.0, 1.0)), hash12(i + vec2(1.0, 1.0)), f.x), f.y);
}

void main() {
	uint idx = gl_GlobalInvocationID.x;
	uint max_p = uint(cam.params.x);
	if (idx >= max_p) {
		return;
	}

	FluidParticle pt = particles[idx];
	if (pt.pos_mass.w <= 0.0) {
		return;
	}

	vec3 wp = pt.pos_mass.xyz;
	vec3 wv = pt.vel_age.xyz;
	float rad = pt.meta.y * cam.params.y;
	float foam_val = clamp(pt.meta.z, 0.0, 1.5);

	// View-space center & velocity
	vec4 vp = cam.view_mat * vec4(wp, 1.0);
	float lin_z = -vp.z;
	if (lin_z <= 0.12 || lin_z > 80.0) {
		return;
	}

	// Project to screen UV (Vulkan top-left = 0,0)
	vec4 clip = cam.proj_mat * vp;
	if (clip.w <= 1e-5) {
		return;
	}
	vec2 ndc = clip.xy / clip.w;
	vec2 uv = vec2(ndc.x * 0.5 + 0.5, 0.5 - 0.5 * ndc.y * cam.params.z);
	if (uv.x < -0.1 || uv.x > 1.1 || uv.y < -0.1 || uv.y > 1.1) {
		return;
	}

	vec2 half_sz = vec2(cam.sizes.zw);
	vec2 full_sz = vec2(cam.sizes.xy);
	vec2 center_px = uv * half_sz;

	// Screen-space radius in half-res pixels
	float fx = abs(cam.proj_mat[0][0]);
	float fy = abs(cam.proj_mat[1][1]);
	float r_px_x = (rad * fx / lin_z) * (half_sz.x * 0.5);
	float r_px_y = (rad * fy / lin_z) * (half_sz.y * 0.5);
	float r_true = 0.5 * (r_px_x + r_px_y);
	float r_base = max(1.0, r_true);
	// Smaller than a pixel: drawn a pixel wide, but no thicker in total.
	float shrink = clamp(r_true * r_true / (r_base * r_base), 0.02, 1.0);

	// Anisotropic velocity stretch along projected flow trajectory so waterfalls
	// and curling wave lips merge into unbroken continuous liquid sheets
	vec3 vv = (cam.view_mat * vec4(wv, 0.0)).xyz;
	vec2 v_screen = vec2(vv.x * fx, -vv.y * fy);
	float v_len = length(v_screen);
	vec2 axis_maj = (v_len > 0.05) ? (v_screen / v_len) : vec2(0.0, 1.0);
	vec2 axis_min = vec2(-axis_maj.y, axis_maj.x);

	float speed = length(wv);
	float stretch = 1.0 + clamp(speed * cam.params.w, 0.0, 2.3);
	float rx = min(r_base * stretch, 32.0);
	float ry = min(r_base * 1.15, 22.0);

	// Drawn larger than life so neighbours merge; the summed thickness must still match the real volume.
	float to_real_volume = 1.0 / (cam.params.y * cam.params.y * cam.params.y * stretch * 1.15);

	// Tight screen-space bounding box of rotated ellipse
	vec2 ext = abs(axis_maj) * rx + abs(axis_min) * ry;
	ivec2 p_min = max(ivec2(floor(center_px - ext)), ivec2(0));
	ivec2 p_max = min(ivec2(ceil(center_px + ext)), cam.sizes.zw - ivec2(1));

	float inv_rx2 = 1.0 / max(rx * rx, 1.0);
	float inv_ry2 = 1.0 / max(ry * ry, 1.0);

	for (int py = p_min.y; py <= p_max.y; py++) {
		for (int px = p_min.x; px <= p_max.x; px++) {
			vec2 d = (vec2(px, py) + 0.5) - center_px;
			float dmaj = dot(d, axis_maj);
			float dmin = dot(d, axis_min);
			float r2 = dmaj * dmaj * inv_rx2 + dmin * dmin * inv_ry2;
			if (r2 >= 1.0) {
				continue;
			}

			float sphere_z = sqrt(1.0 - r2);
			float front_lin_z = max(0.08, lin_z - rad * sphere_z);

			// Occlusion check against full-res scene depth (tank, rocks, foreground SWE waves)
			ivec2 full_px = clamp(ivec2((vec2(px, py) + 0.5) * (full_sz / half_sz)), ivec2(0), cam.sizes.xy - ivec2(1));
			float raw_sd = texelFetch(scene_depth_tex, full_px, 0).r;
			vec2 suv = (vec2(full_px) + 0.5) / full_sz;
			float scene_lin_z = linearize_scene_depth(raw_sd, suv);

			// Slight 3cm tolerance so plunging contact merges cleanly into the pool surface
			if (front_lin_z > scene_lin_z + 0.03) {
				continue;
			}

			int bidx = py * cam.sizes.z + px;
			atomicMin(depth_uint[bidx], floatBitsToUint(front_lin_z));

			float thick_contrib = rad * 2.0 * sphere_z * shrink * to_real_volume;
			// A particle stands for a clump of drops and torn sheet, so its air is streaked, not even.
			vec2 q = vec2(dmaj / rx * 1.1, dmin / ry * 3.0) + pt.meta.w * vec2(91.7, 57.3);
			float streaks = noise2(q) * 0.65 + noise2(q * 2.7 + 11.3) * 0.35;
			float clump = smoothstep(0.30, 0.72, streaks);
			if (pt.meta.x > 1.5) {
				thick_contrib *= clump * 0.7; // splash: loose drops
			}
			uint thick_fp = uint(clamp(thick_contrib * 65536.0, 0.0, 1048576.0));
			uint foam_fp = uint(clamp(thick_contrib * foam_val * (0.35 + 1.3 * clump) * 65536.0, 0.0, 1048576.0));
			atomicAdd(thick_uint[bidx], thick_fp);
			atomicAdd(foam_uint[bidx], foam_fp);
		}
	}
}
