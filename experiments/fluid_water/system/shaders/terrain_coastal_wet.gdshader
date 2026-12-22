shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back;

// Portable Coastal Terrain Shader with Live GPU Wetness Memory & Soft Physical Caustics
// Driven directly by FluidWaterDomain's render_state_tex and wetness_tex:
//  - Sand & rock darken and become glossy wet dynamically as waves wash up and recede
//  - Soft, physically refracted caustics dance on submerged seabeds (derived from live SWE wave curvature)

uniform sampler2D render_state_tex : filter_linear, repeat_disable; // (eta, h, u, v)
uniform sampler2D wetness_tex : filter_linear, repeat_disable;      // persistent [0..1] wetness

uniform vec2 domain_origin_xz = vec2(0.0, 0.0);
uniform vec2 domain_size = vec2(40.0, 40.0);
uniform ivec2 grid_size = ivec2(384, 384);
uniform vec3 sun_dir = vec3(0.42, 0.76, 0.49);

uniform vec3 sand_color : source_color = vec3(0.76, 0.67, 0.50);
uniform vec3 seabed_color : source_color = vec3(0.46, 0.43, 0.35);
uniform vec3 grass_color : source_color = vec3(0.24, 0.36, 0.18);
uniform vec3 rock_color : source_color = vec3(0.26, 0.28, 0.30);
uniform float caustic_strength = 0.26;
uniform float force_rock = 0.0;

varying vec3 v_world_pos;
varying vec3 v_world_nrm;
varying vec4 v_vcol;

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
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(hash21(i), hash21(i + vec2(1.0, 0.0)), u.x),
		mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), u.x),
		u.y
	);
}

float hash31(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

// Value (x) and gradient (yzw) of 3D value noise.
vec4 noise3_grad(vec3 p) {
	vec3 i = floor(p);
	vec3 f = p - i;
	vec3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	vec3 du = 30.0 * f * f * (f * (f - 2.0) + 1.0);
	float a = hash31(i);
	float b = hash31(i + vec3(1, 0, 0));
	float c = hash31(i + vec3(0, 1, 0));
	float d = hash31(i + vec3(1, 1, 0));
	float e = hash31(i + vec3(0, 0, 1));
	float g = hash31(i + vec3(1, 0, 1));
	float h = hash31(i + vec3(0, 1, 1));
	float k = hash31(i + vec3(1, 1, 1));
	float k1 = b - a;
	float k2 = c - a;
	float k3 = e - a;
	float k4 = a - b - c + d;
	float k5 = a - c - e + h;
	float k6 = a - b - e + g;
	float k7 = -a + b + c - d + e - g - h + k;
	return vec4(a + k1 * u.x + k2 * u.y + k3 * u.z + k4 * u.x * u.y + k5 * u.y * u.z + k6 * u.z * u.x + k7 * u.x * u.y * u.z,
		du * vec3(k1 + k4 * u.y + k6 * u.z + k7 * u.y * u.z, k2 + k5 * u.z + k4 * u.x + k7 * u.z * u.x, k3 + k6 * u.x + k5 * u.y + k7 * u.x * u.y));
}

// Four octaves; each fades out before it gets smaller than a pixel.
vec4 rock_detail(vec3 p, float footprint) {
	vec4 sum = vec4(0.0);
	float amp = 0.5;
	float freq = 1.6;
	for (int i = 0; i < 5; i++) {
		float seen = 1.0 - smoothstep(0.25, 0.8, footprint * freq);
		vec4 n = noise3_grad(p * freq + float(i) * 19.7);
		sum.x += amp * mix(0.5, n.x, seen);
		sum.yzw += amp * freq * n.yzw * seen;
		amp *= 0.5;
		freq *= 2.1;
	}
	return sum;
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_nrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_vcol = COLOR;
}

void fragment() {
	// Rotated multi-octave grain prevents any axis-aligned value-noise grid pattern on seabed sand
	vec2 wp = v_world_pos.xz;
	mat2 rot1 = mat2(vec2(0.80, -0.60), vec2(0.60, 0.80));
	mat2 rot2 = mat2(vec2(0.54, 0.84), vec2(-0.84, 0.54));
	float n_macro = vnoise(rot1 * wp * 0.48) * 0.6 + vnoise(rot2 * wp * 1.45) * 0.4;
	float n_fine = vnoise(rot2 * wp * 7.5) * 0.6 + vnoise(rot1 * wp * 19.0) * 0.4;
	float footprint = length(fwidth(v_world_pos));
	vec4 rock = rock_detail(v_world_pos * vec3(1.0, 1.7, 1.0), footprint);
	float strata = noise3_grad(vec3(wp * 0.25, v_world_pos.y * 3.0 + rock.x * 1.5)).x;

	// Compute crisp natural coastal biomes directly from world elevation & surface slope
	// (100% portable to any mesh without requiring custom vertex color exports!)
	float slope = 1.0 - clamp(v_world_nrm.y, 0.0, 1.0);
	float rock_w = smoothstep(0.14, 0.34, slope + (n_macro - 0.5) * 0.08);
	// Force granite/basalt shading on sculpted sea stacks & boulders when force_rock > 0.5
	rock_w = max(rock_w, force_rock);
	float grass_w = smoothstep(1.15, 2.35, v_world_pos.y + (n_macro - 0.5) * 0.45) * (1.0 - rock_w);
	float sand_w = max(0.0, 1.0 - rock_w - grass_w);

	vec3 c_sand = mix(sand_color * 0.88, sand_color * 1.10, n_fine * 0.7 + n_macro * 0.3);
	vec3 c_grass = mix(grass_color * 0.76, grass_color * 1.24, n_macro * 0.65 + n_fine * 0.35);
	vec3 c_rock = mix(rock_color * 0.65, rock_color * 1.22, clamp(strata * 0.45 + (rock.x - 0.5) * 1.6 + 0.3, 0.0, 1.0));

	vec3 base_albedo = c_sand * sand_w + c_grass * grass_w + c_rock * rock_w;
	float base_rough = 0.88 * sand_w + 0.92 * grass_w + 0.76 * rock_w;

	// Sample live SWE domain state & GPU wetness memory
	vec2 dom_uv = (wp - (domain_origin_xz - domain_size * 0.5)) / domain_size;
	float in_dom = step(0.0, dom_uv.x) * step(dom_uv.x, 1.0) * step(0.0, dom_uv.y) * step(dom_uv.y, 1.0);

	float wet = 0.0;
	float sub_depth = 0.0;
	float caustics = 0.0;

	if (in_dom > 0.5) {
		vec4 sw = texture(render_state_tex, dom_uv);
		float eta = sw.r;
		float h = sw.g;
		wet = texture(wetness_tex, dom_uv).r;

		// Smoothly wet vertical rock faces right at the waterline too
		float near_water = smoothstep(0.28, -0.05, v_world_pos.y - eta) * smoothstep(0.002, 0.03, h);
		wet = max(wet, near_water);

		sub_depth = max(0.0, eta - v_world_pos.y) * smoothstep(0.005, 0.03, h);

		// Soft physically refracted underwater caustics from live SWE surface curvature!
		if (sub_depth > 0.02 && sub_depth < 3.6 && caustic_strength > 0.001) {
			vec3 sdir = normalize(sun_dir);
			// Offset UV along refracted sun ray proportional to water depth
			vec2 sun_off = (sdir.xz / max(sdir.y, 0.25)) * sub_depth * 0.45 / domain_size;
			vec2 cuv = clamp(dom_uv + sun_off, vec2(0.005), vec2(0.995));
			vec2 texel = 1.0 / vec2(grid_size);

			// Live wave focusing: positive concave curvature focuses sunlight into soft caustic webs
			float e0 = texture(render_state_tex, cuv).r;
			float eL = texture(render_state_tex, cuv - vec2(texel.x, 0.0)).r;
			float eR = texture(render_state_tex, cuv + vec2(texel.x, 0.0)).r;
			float eD = texture(render_state_tex, cuv - vec2(0.0, texel.y)).r;
			float eU = texture(render_state_tex, cuv + vec2(0.0, texel.y)).r;
			float focus = clamp((e0 * 4.0 - (eL + eR + eD + eU)) * 26.0, 0.0, 1.0);

			// Delicate soft animated capillary shimmer blended with physical SWE wave focus
			vec2 c_wp = wp + sdir.xz * sub_depth * 0.4;
			float w1 = vnoise(c_wp * 2.2 + vec2(TIME * 0.45, -TIME * 0.32));
			float w2 = vnoise(c_wp * 3.1 - vec2(TIME * 0.38, TIME * 0.51));
			float web = pow(clamp(1.0 - abs(w1 - w2) * 3.8, 0.0, 1.0), 2.4);

			float depth_fade = smoothstep(0.02, 0.28, sub_depth) * smoothstep(3.4, 0.65, sub_depth);
			float up_fade = clamp(dot(v_world_nrm, sdir), 0.0, 1.0);
			caustics = (focus * 0.55 + web * 0.45) * depth_fade * up_fade * caustic_strength;
		}
	}

	// Wet darkening + glossy specular wet sheen (real porous sand/rock optical behavior!)
	float wet_darken = mix(1.0, 0.46, wet);
	vec3 final_albedo = mix(base_albedo, seabed_color, smoothstep(0.05, 0.55, sub_depth) * sand_w * 0.52) * wet_darken;
	float final_rough = mix(base_rough, mix(0.16, 0.34, rock_w), wet * 0.88);

	// Relief: rough rock, faint ripples and grain on sand, tufts on grass.
	vec3 bump = rock.yzw * vec3(1.0, 1.7, 1.0) * (0.16 * rock_w + 0.07 * grass_w + 0.02 * sand_w);
	vec3 n_world = normalize(v_world_nrm);
	n_world = normalize(n_world - (bump - n_world * dot(bump, n_world)));
	NORMAL = normalize((VIEW_MATRIX * vec4(n_world, 0.0)).xyz);

	ALBEDO = final_albedo;
	ROUGHNESS = final_rough;
	METALLIC = 0.0;
	SPECULAR = mix(0.4, 0.5, wet);
	EMISSION = vec3(0.75, 0.94, 1.0) * caustics;
}
