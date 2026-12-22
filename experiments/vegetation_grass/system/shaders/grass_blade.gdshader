shader_type spatial;
render_mode cull_disabled, diffuse_lambert, specular_schlick_ggx;

// Grass blades as opaque tapered strips on a cubic Bezier spine.
// Each blade finds its place from its number in the tile and the tile position, so nothing is uploaded per frame.
// Blades group into tufts (Voronoi cells), thin out with distance while the rest widen, bend with the wind
// field and lie down in the interaction field.

#include "foliage_light.gdshaderinc"

// --- Tile & Continuous LOD parameters (per tier material) ---
uniform int tile_grid_dim = 60;
uniform int blades_per_instance = 1; // VERTEX.z numbers the blades of one instance
uniform float tile_size = 10.0;
uniform float lod_min_dist = 0.0;
uniform float lod_max_dist = 28.0;
uniform float lod_fade_in_band = 0.0;
uniform float lod_fade_out_band = 8.0;
uniform float lod_thin_start = 10.0;
uniform float lod_thin_end = 24.0;
uniform float lod_thin_keep_ratio = 0.37;
uniform float lod_width_start = 1.0;
uniform float lod_width_end = 1.62;
uniform float density_scale = 1.0;
uniform vec3 camera_world_pos = vec3(0.0);
uniform float sim_time = 0.0;
uniform float debug_shadow_view = 0.0;

// --- Terrain Height / Normal / Biome Maps ---
uniform sampler2D terrain_height_normal_tex : filter_linear, repeat_disable;
uniform sampler2D terrain_biome_tex : filter_linear, repeat_disable;
uniform vec2 terrain_origin_xz = vec2(-70.0, -70.0);
uniform vec2 terrain_size_xz = vec2(140.0, 140.0);

// --- Unified Global Wind Field (Texture2DRD from GlobalWindField) ---
uniform sampler2D wind_field_tex : filter_linear, repeat_disable;
uniform vec2 wind_origin_xz = vec2(-80.0, -80.0);
uniform float wind_extent = 160.0;
uniform float wind_enabled = 0.0;

// --- Interactive Trample / Explosion Field (Texture2DRD from VegetationInteractionField) ---
uniform sampler2D interaction_field_tex : filter_linear, repeat_disable;
uniform vec2 interaction_origin_xz = vec2(-32.0, -32.0);
uniform float interaction_extent = 64.0;
uniform float interaction_enabled = 0.0;

// --- Blade Geometry & Voronoi Clumping ---
uniform float blade_height = 0.68;
uniform float height_variation = 0.44;
uniform float blade_width = 0.056;
uniform float width_taper = 0.72;
uniform float natural_bend = 0.36;
uniform float droop_curve = 0.24;
uniform float view_thickening = 0.70;
uniform float clump_scale = 1.45;
uniform float clump_pull = 0.40;
uniform float clump_height_influence = 0.50;
uniform float clump_facing_cohesion = 0.55;

// --- Wind & Elasticity ---
uniform float wind_flexibility = 1.05;
uniform float flutter_strength = 0.26;
uniform float flutter_frequency = 2.6;
uniform float gust_highlight_strength = 0.30;

// --- Shading & Stylization ---
uniform vec4 root_color : source_color = vec4(0.065, 0.125, 0.028, 1.0);
uniform vec4 mid_color : source_color = vec4(0.185, 0.345, 0.068, 1.0);
uniform vec4 tip_color : source_color = vec4(0.455, 0.595, 0.145, 1.0);
uniform vec4 dry_tip_color : source_color = vec4(0.685, 0.555, 0.195, 1.0);
uniform vec4 translucency_color : source_color = vec4(0.68, 0.85, 0.16, 1.0);
uniform float translucency_strength = 0.90;
uniform float blade_roughness = 0.48;
uniform float specular_strength = 0.42;
uniform float root_ao = 0.20;
uniform float ao_power = 1.18;
uniform float curved_normal_strength = 0.64;
uniform float terrain_normal_blend = 0.40;

uniform float stylized_blend = 0.0;
uniform vec4 cel_shadow_tint : source_color = vec4(0.11, 0.26, 0.36, 1.0);
uniform vec4 cel_gust_streak_color : source_color = vec4(0.82, 0.96, 0.46, 1.0);
uniform float cel_shadow_threshold = 0.24;
uniform float cel_shadow_softness = 0.08;

varying float v_blade_t;
varying float v_blade_side;
varying float v_gust;
varying float v_dry_mix;
varying float v_clump_tint;
varying float v_trample_flat;

uint pcg_hash(uint v) {
	uint state = v * 747796405u + 2891336453u;
	uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
	return (word >> 22u) ^ word;
}

vec4 hash_ivec2(ivec2 p) {
	uint x = uint(p.x + 1000000);
	uint y = uint(p.y + 1000000);
	uint h0 = pcg_hash(x ^ pcg_hash(y));
	uint h1 = pcg_hash(h0 ^ 0x9e3779b9u);
	uint h2 = pcg_hash(h1 ^ 0x85ebca6bu);
	uint h3 = pcg_hash(h2 ^ 0xc2b2ae35u);
	const float inv = 1.0 / 4294967295.0;
	return vec4(float(h0) * inv, float(h1) * inv, float(h2) * inv, float(h3) * inv);
}

void eval_voronoi_clump(vec2 world_xz, float scale, out vec2 out_center, out vec4 out_hash, out float out_inside) {
	vec2 p = world_xz / max(scale, 0.25);
	ivec2 base_cell = ivec2(floor(p));
	float best_d2 = 1e9;
	float second_d2 = 1e9;
	vec2 best_pt = p;
	vec4 best_h = vec4(0.5);

	for (int dz = -1; dz <= 1; dz++) {
		for (int dx = -1; dx <= 1; dx++) {
			ivec2 c = base_cell + ivec2(dx, dz);
			vec4 ch = hash_ivec2(c + ivec2(417, -913));
			vec2 pt = vec2(c) + vec2(0.15 + ch.x * 0.70, 0.15 + ch.y * 0.70);
			vec2 diff = pt - p;
			float d2 = dot(diff, diff);
			if (d2 < best_d2) {
				second_d2 = best_d2;
				best_d2 = d2;
				best_pt = pt;
				best_h = ch;
			} else {
				second_d2 = min(second_d2, d2);
			}
		}
	}
	out_center = best_pt * max(scale, 0.25);
	out_hash = best_h;
	out_inside = smoothstep(0.0, 0.6, sqrt(second_d2) - sqrt(best_d2));
}

float cell_hash(vec2 c) {
	uvec2 q = uvec2(ivec2(c) + 1000000);
	return float(pcg_hash(q.x ^ (q.y * 1597334677u))) / 4294967295.0;
}

float smooth_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = p - i;
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(cell_hash(i), cell_hash(i + vec2(1.0, 0.0)), f.x),
		mix(cell_hash(i + vec2(0.0, 1.0)), cell_hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

// Slow variation over tens of metres.
float meadow_patches(vec2 xz) {
	vec2 rotated = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * xz;
	return smooth_noise(xz * 0.055) * 0.65 + smooth_noise(rotated * 0.13 + 71.0) * 0.35;
}

vec3 eval_cubic_bezier(vec3 p0, vec3 p1, vec3 p2, vec3 p3, float t) {
	float u = 1.0 - t;
	return (u * u * u) * p0 + (3.0 * u * u * t) * p1 + (3.0 * u * t * t) * p2 + (t * t * t) * p3;
}

vec3 eval_cubic_bezier_deriv(vec3 p0, vec3 p1, vec3 p2, vec3 p3, float t) {
	float u = 1.0 - t;
	return 3.0 * u * u * (p1 - p0) + 6.0 * u * t * (p2 - p1) + 3.0 * t * t * (p3 - p2);
}

void vertex() {
	float side = VERTEX.x;
	float t = clamp(VERTEX.y, 0.0, 1.0);
	v_blade_t = t;
	v_blade_side = side;

	int grid_dim = max(tile_grid_dim, 1);
	int blade = INSTANCE_ID * blades_per_instance + int(VERTEX.z + 0.5);
	int gx = blade % grid_dim;
	int gz = blade / grid_dim;

	vec2 tile_origin = MODEL_MATRIX[3].xz;
	float cell_size = tile_size / float(grid_dim);

	ivec2 world_cell = ivec2(round(tile_origin / cell_size)) + ivec2(gx, gz);
	vec4 rnd = hash_ivec2(world_cell);
	vec4 rnd2 = hash_ivec2(world_cell + ivec2(7919, -3571));

	vec2 local_xz = (vec2(float(gx), float(gz)) + 0.5 + (rnd.xy - 0.5) * 0.90) * cell_size;
	vec2 blade_xz = tile_origin + local_xz;

	// Distance first: most of the work below is skipped for blades that this ring does not show.
	float cam_dist = length(blade_xz - camera_world_pos.xz);

	// Thin out inside the ring until the density matches the next one
	float lod_fade = gz < grid_dim ? 1.0 : 0.0; // the last instance can hold more blades than the tile needs
	if (lod_thin_keep_ratio < 0.999 && rnd.z > lod_thin_keep_ratio) {
		float drop_frac = (rnd.z - lod_thin_keep_ratio) / max(1.0 - lod_thin_keep_ratio, 0.01);
		float drop_dist = mix(lod_thin_start, lod_thin_end, drop_frac);
		lod_fade = 1.0 - smoothstep(drop_dist - 2.4, drop_dist + 2.4, cam_dist);
	}
	// Hand over to the neighbouring rings at a different distance for each blade
	if (lod_min_dist > 0.1) {
		float in_d = lod_min_dist + (rnd2.w - 0.5) * lod_fade_in_band;
		lod_fade *= smoothstep(in_d - 2.2, in_d + 2.2, cam_dist);
	}
	float out_d = lod_max_dist + (rnd2.w - 0.5) * lod_fade_out_band;
	lod_fade *= 1.0 - smoothstep(out_d - 2.5, out_d + 2.5, cam_dist);

	vec2 clump_center = blade_xz;
	vec4 clump_h = vec4(0.5);
	vec4 hn = vec4(0.0);
	float terrain_y = 0.0;
	float dry_biome = 0.0;
	float species_tall = 1.0;
	float final_vis = 0.0;
	if (lod_fade > 0.01) {
		float inside;
		eval_voronoi_clump(blade_xz, clump_scale, clump_center, clump_h, inside);
		// Blades at the border of a tuft stay put, or bare lines would open between the tufts.
		blade_xz = mix(blade_xz, clump_center, clump_pull * 0.38 * inside);

		vec2 terrain_uv = (blade_xz - terrain_origin_xz) / terrain_size_xz;
		if (all(greaterThan(terrain_uv, vec2(0.004))) && all(lessThan(terrain_uv, vec2(0.996)))) {
			hn = textureLod(terrain_height_normal_tex, terrain_uv, 0.0);
			vec4 bio = textureLod(terrain_biome_tex, terrain_uv, 0.0);
			terrain_y = hn.r;
			dry_biome = bio.b;
			float density = smoothstep(0.25, 0.9, bio.r) * density_scale;
			// Sparse ground also grows shorter grass, so patches end in a soft edge.
			species_tall = mix(0.68, 1.36, bio.g) * mix(0.35, 1.0, smoothstep(0.1, 0.9, density));
			final_vis = lod_fade * smoothstep(rnd2.x * 0.85, rnd2.x * 0.85 + 0.18, density);
		}
	}

	if (final_vis <= 0.01) {
		VERTEX = vec3(0.0);
		NORMAL = vec3(0.0, 1.0, 0.0);
		v_gust = 0.0;
		v_dry_mix = 0.0;
		v_clump_tint = 0.5;
		v_trample_flat = 0.0;
	} else {
		vec3 terrain_normal = normalize(vec3(hn.g, sqrt(max(1.0 - hn.g * hn.g - hn.b * hn.b, 0.04)), hn.b));

		// Smoothly grow surviving blade width across the progressive thinning band so visual coverage stays 100% constant!
		float thin_prog = smoothstep(lod_thin_start, lod_thin_end, cam_dist);
		float dyn_width_mult = mix(lod_width_start, lod_width_end, thin_prog);

		// When fading out a thinned blade, taper WIDTH to 0 while keeping height mostly full (eliminates "shrinking posts" pop!)
		float width_vis = smoothstep(0.0, 0.85, final_vis);
		float height_vis = mix(0.55, 1.0, smoothstep(0.0, 0.70, final_vis));
		// Still sink far-horizon outer fade gently into the ground
		if (lod_thin_keep_ratio > 0.99) {
			height_vis = smoothstep(0.0, 0.95, final_vis);
		}

		float clump_h_bias = mix(1.0 - clump_height_influence * 0.5, 1.0 + clump_height_influence * 0.5, clump_h.z);
		float blade_h_bias = mix(1.0 - height_variation * 0.5, 1.0 + height_variation * 0.5, rnd.w);
		float h_blade = blade_height * species_tall * clump_h_bias * blade_h_bias * height_vis;
		float w_base = blade_width * mix(0.80, 1.26, rnd2.y) * dyn_width_mult * width_vis;

		// Facing yaw: blend clump coherence + radial tuft fan + per-blade randomness
		vec2 from_clump = blade_xz - clump_center;
		float radial_yaw = (length(from_clump) > 0.01) ? atan(from_clump.y, from_clump.x) : (rnd.z * 6.2831853);
		float clump_yaw = clump_h.w * 6.2831853;
		float rand_yaw = rnd2.z * 6.2831853;
		vec2 face_dir = normalize(
			vec2(cos(rand_yaw), sin(rand_yaw)) * (1.0 - clump_facing_cohesion * 0.72)
			+ vec2(cos(clump_yaw), sin(clump_yaw)) * (clump_facing_cohesion * 0.42)
			+ vec2(cos(radial_yaw), sin(radial_yaw)) * (clump_facing_cohesion * 0.34)
		);

		// Sample Unified Global Wind Field
		vec2 wind_xz = vec2(0.0);
		float gust_val = 0.0;
		float turb_val = 0.0;
		if (wind_enabled > 0.5) {
			vec2 w_uv = (blade_xz - wind_origin_xz) / max(wind_extent, 1.0);
			if (w_uv.x >= 0.0 && w_uv.x <= 1.0 && w_uv.y >= 0.0 && w_uv.y <= 1.0) {
				vec4 w_sample = textureLod(wind_field_tex, w_uv, 0.0);
				wind_xz = w_sample.rg;
				gust_val = clamp(w_sample.b, 0.0, 1.0);
				turb_val = w_sample.a;
			}
		}

		// Sample Toroidal Interactive Trample / Explosion Field
		vec2 trample_xz = vec2(0.0);
		float trample_flat = 0.0;
		float shock_pulse = 0.0;
		if (interaction_enabled > 0.5) {
			vec2 i_uv = (blade_xz - interaction_origin_xz) / max(interaction_extent, 1.0);
			float edge_i = smoothstep(0.0, 0.08, i_uv.x) * smoothstep(1.0, 0.92, i_uv.x)
				* smoothstep(0.0, 0.08, i_uv.y) * smoothstep(1.0, 0.92, i_uv.y);
			if (edge_i > 0.001) {
				vec4 i_sample = textureLod(interaction_field_tex, clamp(i_uv, vec2(0.0), vec2(1.0)), 0.0);
				trample_xz = i_sample.rg * edge_i;
				trample_flat = clamp(i_sample.b * edge_i, 0.0, 1.0);
				shock_pulse = clamp(i_sample.a * edge_i, 0.0, 1.0);
			}
		}

		// Natural rest lean
		float rest_tilt = natural_bend * mix(0.65, 1.38, rnd2.w) * h_blade;
		vec2 lean_xz = face_dir * rest_tilt;

		// Smooth aerodynamic wind bending + constant-frequency pendulum sway (ZERO jitter, ZERO motion at 0 wind!)
		float w_spd = length(wind_xz);
		float wind_active = smoothstep(0.04, 1.10, w_spd);
		float sway_damp = 1.0 - trample_flat * 0.65;

		if (wind_active > 0.0001) {
			vec2 w_dir = wind_xz / max(w_spd, 0.0001);
			vec2 w_perp = vec2(-w_dir.y, w_dir.x);

			// Smooth aerodynamic drag bend
			float bend_scale = 0.115 * wind_flexibility * mix(0.84, 1.18, clump_h.x);
			float wind_bend_frac = (1.0 - exp(-w_spd * bend_scale)) * 0.88;
			lean_xz += w_dir * (h_blade * wind_bend_frac * sway_damp);

			// Natural resonant pendulum sway: CONSTANT frequency per clump/blade (NEVER sim_time * w_spd!)
			// Taller blades (like reeds) naturally oscillate SLOWER with heavier inertia!
			float height_freq = clamp(0.76 / sqrt(max(h_blade, 0.28)), 0.52, 1.30);
			float omega = flutter_frequency * height_freq;
			float clump_phase = sim_time * (omega * 0.74) + clump_h.y * 6.2831853 + dot(clump_center, vec2(0.18, 0.14));
			float blade_phase = sim_time * (omega * mix(0.88, 1.12, rnd.z)) + rnd.x * 6.2831853;

			float osc_along = sin(clump_phase) * 0.72 + sin(blade_phase) * 0.28;
			float osc_perp  = cos(clump_phase * 0.78 + 1.15) * 0.68 + cos(blade_phase * 0.84) * 0.32;

			// Amplitude scales smoothly with wind speed & gust energy (strictly 0 at 0 wind)
			float sway_amp = flutter_strength * wind_active * (0.20 + 0.80 * clamp(w_spd * 0.08, 0.0, 1.0)) * h_blade * sway_damp * 0.20;
			lean_xz += (w_dir * osc_along + w_perp * osc_perp * 0.50) * sway_amp;
		}

		// External interaction push (characters, animals, boulders, shockwaves)
		float trample_mag = length(trample_xz);
		if (trample_mag > 0.001) {
			vec2 t_dir = trample_xz / trample_mag;
			float t_push = (1.0 - exp(-trample_mag * 1.45)) * h_blade * 0.94;
			lean_xz = mix(lean_xz, t_dir * t_push, clamp(trample_mag * 0.85 + trample_flat * 0.45, 0.0, 0.95));
		}

		// C-infinity smooth saturation preserves physical blade length without hard clamping kinks
		float max_lean = h_blade * 0.92;
		float lean_len = length(lean_xz);
		if (lean_len > 1e-5) {
			float soft_len = max_lean * tanh(lean_len / max(max_lean, 0.01));
			lean_xz = (lean_xz / lean_len) * soft_len;
			lean_len = soft_len;
		}

		float tip_y = sqrt(max(h_blade * h_blade - lean_len * lean_len * 0.84, (h_blade * 0.15) * (h_blade * 0.15)));
		tip_y *= mix(1.0, 0.24, trample_flat * 0.85);

		// 4 Cubic Bezier control points
		float arch = droop_curve * h_blade;
		vec3 p0 = vec3(0.0, 0.0, 0.0);
		vec3 p1 = vec3(lean_xz.x * 0.18, tip_y * 0.44 + arch * 0.14, lean_xz.y * 0.18);
		vec3 p2 = vec3(lean_xz.x * 0.64, tip_y * 0.86 + arch * 0.10, lean_xz.y * 0.64);
		vec3 p3 = vec3(lean_xz.x, tip_y, lean_xz.y);

		vec3 spine_pos = eval_cubic_bezier(p0, p1, p2, p3, t);
		vec3 spine_tan = normalize(eval_cubic_bezier_deriv(p0, p1, p2, p3, t) + vec3(0.0, 1e-4, 0.0));

		vec3 up_blend = normalize(mix(vec3(0.0, 1.0, 0.0), terrain_normal, 0.28 * (1.0 - t)));
		spine_pos.xz += up_blend.xz * (spine_pos.y * 0.22);

		vec2 active_face = normalize(face_dir + lean_xz * (1.6 / max(h_blade, 0.1)));
		vec3 blade_side = normalize(cross(spine_tan, vec3(active_face.x, 0.0, active_face.y)));
		if (length(blade_side) < 0.001) {
			blade_side = vec3(1.0, 0.0, 0.0);
		}
		vec3 blade_face_n = normalize(cross(blade_side, spine_tan));

		float belly = mix(1.0, sin(clamp(t * 1.35 + 0.35, 0.0, 3.14159)), 0.28);
		float taper = pow(max(1.0 - t, 0.0), width_taper) * belly;
		float half_w = 0.5 * w_base * taper;

		// View-Space Edge Thickening
		vec3 world_spine = vec3(blade_xz.x, terrain_y, blade_xz.y) + spine_pos;
		vec3 to_cam = normalize(camera_world_pos - world_spine + vec3(0.0, 1e-4, 0.0));
		float edge_on = 1.0 - abs(dot(blade_face_n, to_cam));
		float thick_mult = 1.0 + edge_on * edge_on * view_thickening;
		vec3 cam_right = normalize(cross(vec3(0.0, 1.0, 0.0), to_cam) + vec3(1e-4, 0.0, 0.0));
		if (dot(cam_right, blade_side) < 0.0) {
			cam_right = -cam_right;
		}
		vec3 final_side = normalize(mix(blade_side, cam_right, edge_on * edge_on * 0.48 * clamp(view_thickening, 0.0, 1.0)));

		vec3 world_vert = world_spine + final_side * (side * half_w * thick_mult);
		world_vert.y -= 0.025 * (1.0 - t);

		// Curved Cross-Section Normal + Terrain-Normal Blend
		float curve_amt = side * curved_normal_strength * 0.62 * (1.0 - stylized_blend * 0.65);
		vec3 n_curved = normalize(blade_face_n + final_side * curve_amt);
		if (dot(n_curved, terrain_normal) < 0.0) {
			n_curved = -n_curved;
		}
		float n_blend = clamp(terrain_normal_blend + (1.0 - t) * 0.35 + stylized_blend * 0.32, 0.0, 0.95);
		vec3 final_normal = normalize(mix(n_curved, terrain_normal, n_blend));

		VERTEX = world_vert - MODEL_MATRIX[3].xyz;
		NORMAL = final_normal;

		v_gust = clamp(gust_val + shock_pulse * 0.8, 0.0, 1.0);
		float patches = meadow_patches(blade_xz);
		v_dry_mix = clamp(dry_biome * 0.72 + rnd.x * 0.42 + clump_h.x * 0.25 - 0.38 + 0.6 * smoothstep(0.45, 0.8, patches), 0.0, 1.0);
		v_clump_tint = clamp(clump_h.y * 0.6 + (patches - 0.5) * 2.4 + 0.2, 0.0, 1.0);
		v_trample_flat = trample_flat;
	}
}

void fragment() {
	// The vertex stage already turned the normal upwards. The engine flips it on back faces: undo that.
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
	float t = clamp(v_blade_t, 0.0, 1.0);

	if (debug_shadow_view > 0.5) {
		ALBEDO = vec3(1.0);
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
		AO = 1.0;
	} else {
		vec3 col_lower = mix(root_color.rgb, mid_color.rgb, smoothstep(0.0, 0.55, t));
		vec3 col_tip = mix(tip_color.rgb, dry_tip_color.rgb, v_dry_mix * smoothstep(0.35, 1.0, t));
		vec3 base_col = mix(col_lower, col_tip, smoothstep(0.38, 0.98, t));

		vec3 clump_shift = mix(vec3(0.86, 0.98, 0.98), vec3(1.40, 1.28, 0.95), v_clump_tint);
		base_col *= clump_shift;

		float gust_mask = v_gust * smoothstep(0.25, 0.95, t);
		vec3 realistic_gust = base_col * (1.0 + gust_mask * gust_highlight_strength * 0.75);
		vec3 stylized_gust = mix(base_col, cel_gust_streak_color.rgb, gust_mask * gust_highlight_strength * 0.72);
		base_col = mix(realistic_gust, stylized_gust, stylized_blend);

		base_col *= mix(1.0, 0.82, v_trample_flat * (1.0 - t * 0.5));

		float rib = 1.0 - abs(v_blade_side) * 0.10 * (1.0 - stylized_blend);
		base_col *= rib;

		ALBEDO = base_col;
		ROUGHNESS = mix(clamp(blade_roughness + 0.14, 0.35, 0.85), 0.82, stylized_blend);
		SPECULAR = mix(specular_strength * 0.36, 0.10, stylized_blend);

		float ao_val = mix(root_ao, 1.0, pow(t, ao_power));
		AO = mix(ao_val, mix(0.55, 1.0, pow(t, 0.8)), stylized_blend);
		AO_LIGHT_AFFECT = mix(0.75, 0.35, stylized_blend);
	}
}

void light() {
	if (debug_shadow_view > 0.5) {
		// Pure ATTENUATION visualization to verify CSM + Godot 4.8 Contact Shadows directly!
		DIFFUSE_LIGHT += vec3(ATTENUATION) * 0.95;
	} else {
		float t = clamp(v_blade_t, 0.0, 1.0);
		float ndl = dot(NORMAL, LIGHT);
		float atten = ATTENUATION;

		// The engine multiplies DIFFUSE_LIGHT by ALBEDO after this function.
		// Neighbours shade the lower part of a blade, also where the shadow map is too coarse to show it.
		float lit = atten * mix(0.30, 1.0, smoothstep(0.0, 0.8, t));
		float facing_sun = clamp(dot(-LIGHT, VIEW), 0.0, 1.0);
		vec3 leaf_tint = translucency_color.rgb / max(dot(translucency_color.rgb, vec3(0.2126, 0.7152, 0.0722)), 0.01);
		vec3 real_diff = foliage_diffuse(ndl, facing_sun, 1.0, translucency_color.rgb, translucency_strength) * lit;

		vec3 h_vec = normalize(LIGHT + VIEW);
		float ndh = clamp(dot(NORMAL, h_vec), 0.0, 1.0);
		float spec_pow = mix(12.0, 60.0, 1.0 - clamp(blade_roughness, 0.05, 0.95));
		float real_spec = pow(ndh, spec_pow) * specular_strength * 0.35 * clamp(ndl + 0.3, 0.0, 1.0) * lit * t;

		// Painterly path: two flat bands
		float cel_metric = clamp((ndl * 0.65 + 0.35) * atten, 0.0, 1.0);
		float cel_band = smoothstep(cel_shadow_threshold - cel_shadow_softness, cel_shadow_threshold + cel_shadow_softness, cel_metric);
		vec3 cel_lit = vec3(0.85 + v_gust * gust_highlight_strength * 0.42);
		vec3 cel_diff = mix(cel_shadow_tint.rgb * 1.38, cel_lit, cel_band) + leaf_tint * (facing_sun * facing_sun * 0.4 * t * atten);
		float cel_spec = smoothstep(0.84, 0.92, ndh) * specular_strength * 0.2 * atten * t;

		DIFFUSE_LIGHT += mix(real_diff, cel_diff, stylized_blend) * LIGHT_COLOR / PI;
		SPECULAR_LIGHT += vec3(mix(real_spec, cel_spec, stylized_blend)) * LIGHT_COLOR / PI;
	}
}
