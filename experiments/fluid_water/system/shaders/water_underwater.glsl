#[compute]
#version 450

// Underwater volume & Split-Waterline Lens Compositor Shader
// Features:
//  - Exact per-pixel near-plane waterline test against live SWE render_state_tex
//    (real undulating waves slosh across the camera lens when half-submerged!)
//  - Physical Beer-Lambert underwater depth absorption & marine turbidity fog
//  - Volumetric raymarched sunlit God-Rays streaming from the rippling surface
//  - Subtle suspended sunlit bubbles / marine particulates

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D scene_depth_tex;
layout(set = 0, binding = 1) uniform sampler2D render_state_tex; // live SWE (eta, h, u, v)
layout(rgba16f, set = 0, binding = 2) uniform image2D scene_color;

layout(std140, set = 0, binding = 3) uniform UnderwaterUBO {
	mat4 cam_world_mat;  // view -> world
	mat4 inv_proj_mat;
	ivec4 sizes;         // xy = full_size, z = has_swe_tex, w = pad
	vec4 domain_info;    // xy = origin_xz, zw = domain_size
	vec4 ocean_params;   // x = ocean_level, y = unused, z = sim_time, w = proj_y_sign
	vec4 sun_dir_energy; // xyz = toward sun (world), w = sun intensity
	vec4 fog_color_dens; // rgb = deep marine scatter color, w = fog density
	vec4 outside_plane;  // open-sea surface at the camera: xy = position, zw = slope
	vec4 outside_height; // x = height there
} u;

// Integer hash. The usual fract(p * 127.1) puts every tenth cell exactly on the wrap, where rounding gives
// neighbouring cells different values and cuts straight edges into the noise.
float hash21(vec2 p) {
	uvec2 q = uvec2(ivec2(floor(p)) + 1000000);
	uint n = (q.x * 747796405u) ^ (q.y * 2891336453u);
	n = ((n >> 15u) ^ n) * 277803737u;
	return float((n >> 13u) ^ n) / 4294967295.0;
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 w = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(hash21(i), hash21(i + vec2(1.0, 0.0)), w.x),
		mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), w.x),
		w.y
	);
}

// Evaluate exact water surface elevation eta(x, z) at any world point (SWE cove or open ocean)
float sample_water_eta(vec2 xz, out float water_h) {
	vec2 uv = (xz - (u.domain_info.xy - u.domain_info.zw * 0.5)) / max(u.domain_info.zw, vec2(0.01));
	if (u.sizes.z != 0 && uv.x >= 0.0 && uv.x <= 1.0 && uv.y >= 0.0 && uv.y <= 1.0) {
		vec4 sw = textureLod(render_state_tex, uv, 0.0);
		water_h = sw.g;
		if (water_h > 0.005) {
			return sw.r;
		}
		return -1000.0;
	}
	water_h = 2.0;
	return u.outside_height.x + dot(xz - u.outside_plane.xy, u.outside_plane.zw);
}

void main() {
	ivec2 id = ivec2(gl_GlobalInvocationID.xy);
	if (id.x >= u.sizes.x || id.y >= u.sizes.y) {
		return;
	}

	vec2 uv = (vec2(id) + 0.5) / vec2(u.sizes.xy);
	float raw_d = texelFetch(scene_depth_tex, id, 0).r;

	// Reconstruct view ray & scene linear distance
	vec3 ndc_near = vec3(uv.x * 2.0 - 1.0, (1.0 - uv.y * 2.0) * u.ocean_params.w, 1.0);
	vec4 vp_near = u.inv_proj_mat * vec4(ndc_near, 1.0);
	vp_near.xyz /= max(abs(vp_near.w), 1e-6);

	vec3 view_dir_v = normalize(vp_near.xyz);
	vec3 ray_dir_w = normalize((u.cam_world_mat * vec4(view_dir_v, 0.0)).xyz);
	vec3 cam_pos_w = (u.cam_world_mat * vec4(0.0, 0.0, 0.0, 1.0)).xyz;

	// Exact lens point ~0.18m in front of camera sensor for split-waterline wave sloshing
	vec3 lens_pt = cam_pos_w + ray_dir_w * 0.18;
	float lens_h;
	float eta_lens = sample_water_eta(lens_pt.xz, lens_h);
	float sub_signed = eta_lens - lens_pt.y;

	// Meniscus waterline highlight band right at the air-water lens crossing
	float meniscus = exp(-abs(sub_signed) * 115.0) * step(0.005, lens_h);
	if (sub_signed <= -0.025) {
		return; // Strictly above water
	}

	float uw_mask = smoothstep(-0.012, 0.014, sub_signed) * step(0.005, lens_h);
	if (uw_mask <= 0.001 && meniscus <= 0.01) {
		return;
	}

	// Reconstruct true scene linear depth for Beer-Lambert underwater fog
	float scene_dist = 80.0;
	if (raw_d > 1e-6) {
		vec3 ndc_d = vec3(uv.x * 2.0 - 1.0, (1.0 - uv.y * 2.0) * u.ocean_params.w, raw_d);
		vec4 vp_d = u.inv_proj_mat * vec4(ndc_d, 1.0);
		vp_d.xyz /= max(abs(vp_d.w), 1e-6);
		scene_dist = length(vp_d.xyz);
	}

	vec4 orig = imageLoad(scene_color, id);
	vec3 col = orig.rgb;

	// 1. Physical Beer-Lambert exponential absorption + deep marine depth fog
	float dens = u.fog_color_dens.w;
	vec3 uw_absorb = vec3(0.32, 0.105, 0.058) * dens;
	vec3 trans = exp(-uw_absorb * scene_dist);

	// Depth-tinted ambient marine scatter (brighter looking upward toward sunlit surface)
	vec3 sun_d = normalize(u.sun_dir_energy.xyz);
	float up_t = clamp(ray_dir_w.y * 0.5 + 0.5, 0.0, 1.0);
	float sun_phase = pow(clamp(dot(ray_dir_w, sun_d), 0.0, 1.0), 5.0);
	vec3 deep_scatter = mix(u.fog_color_dens.rgb * 0.55, u.fog_color_dens.rgb * 1.45, up_t);
	deep_scatter += vec3(0.18, 0.42, 0.46) * sun_phase * 0.55;

	vec3 uw_col = col * trans + deep_scatter * (1.0 - trans);

	// 2. Volumetric Sunlit God-Rays (10-step raymarch streaming downward from undulating waves)
	float march_max = min(scene_dist, 18.0);
	float shafts = 0.0;
	float t_now = u.ocean_params.z;
	for (int s = 0; s < 10; s++) {
		float dist_s = march_max * (float(s) + 0.5) / 10.0;
		vec3 p_s = cam_pos_w + ray_dir_w * dist_s;
		// Trace sample upward along sun direction to the water surface
		float depth_below = max(0.0, eta_lens - p_s.y);
		vec2 surf_hit = p_s.xz + (sun_d.xz / max(sun_d.y, 0.25)) * depth_below;
		float c1 = vnoise(surf_hit * 0.72 + vec2(t_now * 0.42, -t_now * 0.28));
		float c2 = vnoise(surf_hit * 1.25 - vec2(t_now * 0.35, t_now * 0.48));
		float ray_focus = pow(clamp(1.0 - abs(c1 - c2) * 3.2, 0.0, 1.0), 2.8);
		float depth_atten = exp(-depth_below * 0.35) * exp(-dist_s * 0.08);
		shafts += ray_focus * depth_atten;
	}
	shafts = (shafts / 10.0) * (0.45 + 0.85 * sun_phase) * u.sun_dir_energy.w * 0.42;
	uw_col += vec3(0.28, 0.72, 0.82) * shafts;

	// 3. Suspended specks: a few shells of drifting round dots, fixed in direction and not on the screen
	float specks = 0.0;
	vec2 sphere = vec2(atan(ray_dir_w.x, ray_dir_w.z), asin(clamp(ray_dir_w.y, -1.0, 1.0)));
	for (int layer = 0; layer < 3; layer++) {
		float range = 0.8 + 1.1 * float(layer);
		if (range > scene_dist) {
			break;
		}
		vec2 q = sphere * (14.0 + 11.0 * float(layer)) + cam_pos_w.xz / range + vec2(t_now * 0.06, -t_now * 0.09 + float(layer) * 7.3);
		q.y += cam_pos_w.y / range * 3.0;
		vec2 cell = floor(q);
		float r1 = hash21(cell + float(layer) * 31.0);
		if (r1 > 0.8) {
			vec2 off = fract(q) - 0.25 - 0.5 * vec2(hash21(cell + 5.1), hash21(cell + 9.7));
			specks += smoothstep(0.055, 0.0, length(off)) * (r1 - 0.8) * 5.0 / range;
		}
	}
	uw_col += vec3(0.55, 0.88, 0.96) * specks * 0.3;

	// 4. Blend cleanly across the split-waterline meniscus band
	vec3 final_col = mix(col, uw_col, uw_mask);
	final_col += vec3(0.32, 0.62, 0.72) * meniscus * 0.55;
	imageStore(scene_color, id, vec4(final_col, orig.a));
}
