shader_type spatial;
render_mode cull_disabled, depth_prepass_alpha, diffuse_lambert;

// =============================================================================
// Real-Time Strand Hair Rendering Shader (Godot 4.8 Forward+)
// =============================================================================
// Implements:
//  - GPU 3-Guide Catmull-Rom Cubic Spline Interpolation (zero CPU readback!)
//  - Clumping, Flyaway Breakup, and Procedural Micro-Curl/Frizz Detail
//  - Camera-Facing Ribbon Expansion + Sub-Pixel Min-Pixel-Width Coverage AA
//    (continuous LOD strand-width compensation)
//  - Dual-scattering Marschner (2003) / Chiang (2016) physical hair BCSDF
//    Physically Based Hair BCSDF (R + TT + TRT + Dual Scattering)
//  - Alpha-Hash Stochastic Visibility (sorting-free, full shadows, TAA/MSAA ready)

// Shared GPU simulation output atlases (Texture2DRD bound from StrandHairManager)
uniform sampler2D guide_pos_tex : filter_nearest, repeat_disable;
uniform sampler2D guide_frame_tex : filter_nearest, repeat_disable;

// Per-groom static render-strand metadata tables (RGBAF ImageTextures)
uniform sampler2D strand_guides_tex : filter_nearest, repeat_disable;
uniform sampler2D strand_weights_tex : filter_nearest, repeat_disable;
uniform sampler2D strand_root_tex : filter_nearest, repeat_disable;
uniform sampler2D strand_normal_tex : filter_nearest, repeat_disable;

#include "hair_body_contact.gdshaderinc"
#include "hair_headwear.gdshaderinc"

uniform int guide_row_offset = 0;
// Motion-vector double buffering: the sim writes alternating atlas slots and the manager tags each
// frame's parity into this mesh's x-scale. Godot runs vertex() a second time with LAST frame's
// MODEL_MATRIX for TAA motion vectors, so that pass reads last frame's hair -> real hair motion vectors.
uniform int guide_slot_rows = 0;
const float HAIR_PARITY_EPS = 1.0 / 512.0;
float hair_motion_parity(mat4 model) {
	float r = length(model[0].xyz) / max(length(model[1].xyz), 1e-8);
	return r > 1.0 + HAIR_PARITY_EPS * 0.5 ? 1.0 : 0.0;
}
uniform int strand_tex_width = 256;
// Short hair: every strand moves by its own vector towards the tip (its tuft, its lean) instead of joining a guide.
uniform sampler2D strand_tuft_tex : filter_nearest, repeat_disable; // xyz = movement of the tip, w = density of the hair here
uniform bool tufted = false;
uniform float canopy_depth = 2.0; // optical depth of the whole layer of hair
uniform vec3 scalp_center = vec3(0.0, 0.022, -0.008);
uniform vec3 scalp_radii = vec3(0.084, 0.102, 0.098);
uniform bool disable_skull_guard = false;

// Geometry & Groom Detail Uniforms
uniform float root_radius = 0.00175;
uniform float tip_taper = 0.22;
uniform float width_lod_scale = 1.0;
uniform float min_pixel_width = 1.25;
uniform float clump_curve_power = 1.35;
uniform float clump_start_t = 0.18;
uniform float flyaway_amplitude = 0.0085;
uniform float micro_frizz = 0.0012;
uniform float strand_length = 0.3; // metres, turns the coil's change per t into a slope
uniform float curl_detail_amp = 0.003;
uniform float curl_detail_freq = 4.0;
uniform float tie_pinch_t = -1.0;

// Shading (Marschner / Chiang / Karis Dual Scattering) Uniforms — linear RGB color!
uniform vec3 base_hair_color = vec3(0.11, 0.045, 0.018);
uniform float melanin_variation = 0.14;
uniform float tip_sun_bleach = 0.12;
uniform float roughness = 0.30;
uniform float azimuthal_roughness = 0.42;
uniform float cuticle_tilt_rad = 0.0488;
uniform float hair_ior = 1.55;
uniform float specular_r_scale = 1.15;
uniform float transmission_tt_scale = 1.35;
uniform float secondary_trt_scale = 1.05;
uniform float dual_scatter_scale = 1.15;
uniform float root_ao_strength = 0.68;
uniform float density_ao_strength = 0.38;
uniform float macro_normal_blend = 0.52;
uniform float alpha_hash_scale = 1.0;

// Diagnostics:
//  0=PBR Hair, 1=LOD Tier Color, 2=Strand Tangent, 3=Eulerian Density AO,
//  4=Macro-Clump Locks, 5=Velocity Heatmap, 6=Sub-Pixel Coverage AA
uniform int debug_mode = 0;
uniform vec3 lod_debug_color = vec3(0.15, 0.90, 0.35);

// Stylized / Anime NPR Uniforms (Cel Shading, Halo Highlight & Ink Outline)
uniform bool stylized_mode = false;
uniform bool stylized_chunk_mode = false;
uniform float stylized_chunk_width = 0.024;
uniform float stylized_chunk_thickness = 0.48;
uniform float stylized_normal_blend = 0.72;
uniform float stylized_cel_threshold = 0.14;
uniform float stylized_cel_feather = 0.032;
uniform vec3 stylized_shadow_tint : source_color = vec3(0.56, 0.46, 0.72);
uniform vec3 stylized_deep_shadow_tint : source_color = vec3(0.30, 0.22, 0.46);
uniform vec3 stylized_tip_color : source_color = vec3(1.0, 0.88, 0.42);
uniform float stylized_tip_gradient = 0.35;
uniform float stylized_angel_ring_strength = 0.92;
uniform float stylized_angel_ring_height = 0.36;
uniform float stylized_angel_ring_width = 0.11;
uniform vec3 stylized_angel_ring_color : source_color = vec3(1.0, 0.98, 0.92);
uniform float stylized_rim_strength = 0.80;
uniform float stylized_inner_line_strength = 0.34;

varying vec3 v_tangent_v;
varying vec3 v_macro_normal_v;
varying float v_strand_t;
varying float v_across;
varying float v_coverage;
varying float v_density_ao;
varying float v_speed;
varying float v_clump_id;
varying float v_width_clamped;
varying vec2 v_strand_rand;
varying float v_canopy; // optical depth of the hair above this point

const int GUIDE_CVS = 16;

// Catmull-Rom cubic spline evaluation across 16 simulated guide CVs packed in 256-wide atlas (16 guides/row)
void eval_guide_catmull_rom(int guide_idx, int pos_row_base, float u, out vec3 out_pos, out vec3 out_tan, out float out_ao, out float out_speed) {
	float f = clamp(u, 0.0, 1.0) * float(GUIDE_CVS - 1);
	int i1 = clamp(int(floor(f)), 0, GUIDE_CVS - 2);
	float s = clamp(f - float(i1), 0.0, 1.0);

	int i0 = max(i1 - 1, 0);
	int i2 = min(i1 + 1, GUIDE_CVS - 1);
	int i3 = min(i1 + 2, GUIDE_CVS - 1);

	int ax = (guide_idx & 15) * GUIDE_CVS;
	int ay = guide_idx >> 4;
	int ay_pos = pos_row_base + ay;

	vec4 p0 = texelFetch(guide_pos_tex, ivec2(ax + i0, ay_pos), 0);
	vec4 p1 = texelFetch(guide_pos_tex, ivec2(ax + i1, ay_pos), 0);
	vec4 p2 = texelFetch(guide_pos_tex, ivec2(ax + i2, ay_pos), 0);
	vec4 p3 = texelFetch(guide_pos_tex, ivec2(ax + i3, ay_pos), 0);

	float s2 = s * s;
	float s3 = s2 * s;

	// Standard Catmull-Rom position
	out_pos = 0.5 * (
		(2.0 * p1.xyz) +
		(-p0.xyz + p2.xyz) * s +
		(2.0 * p0.xyz - 5.0 * p1.xyz + 4.0 * p2.xyz - p3.xyz) * s2 +
		(-p0.xyz + 3.0 * p1.xyz - 3.0 * p2.xyz + p3.xyz) * s3
	);

	// Analytical Catmull-Rom first derivative for smooth strand tangent!
	vec3 deriv = 0.5 * (
		(-p0.xyz + p2.xyz) +
		2.0 * (2.0 * p0.xyz - 5.0 * p1.xyz + 4.0 * p2.xyz - p3.xyz) * s +
		3.0 * (-p0.xyz + 3.0 * p1.xyz - 3.0 * p2.xyz + p3.xyz) * s2
	);
	float dlen = length(deriv);
	out_tan = dlen > 1e-6 ? (deriv / dlen) : vec3(0.0, -1.0, 0.0);
	out_ao = mix(p1.a, p2.a, s);

	float sp1 = texelFetch(guide_frame_tex, ivec2(ax + i1, ay), 0).a;
	float sp2 = texelFetch(guide_frame_tex, ivec2(ax + i2, ay), 0).a;
	out_speed = mix(sp1, sp2, s);
}

vec3 guide_point(int guide_idx, int cv, int pos_row_base) {
	return texelFetch(guide_pos_tex, ivec2((guide_idx & 15) * GUIDE_CVS + cv, pos_row_base + (guide_idx >> 4)), 0).xyz;
}

// 0 while a guide runs beside the strand's own guide, 1 once they are much further apart than their roots. Guides that
// part further down count from the upper half on, so that a strand leaves the other guide gradually instead of with a
// kink. "own" holds the root, a middle point and the tip of the strand's own guide.
float guides_parted(mat3 own, int other, int pos_row_base, float gap_here, float t) {
	float start = 0.015 + 2.2 * distance(own[0], guide_point(other, 0, pos_row_base));
	float gap_below = max(distance(own[1], guide_point(other, 9, pos_row_base)),
			distance(own[2], guide_point(other, 15, pos_row_base)));
	return max(smoothstep(start, start * 1.6, gap_here),
			smoothstep(start, start * 1.6, gap_below) * smoothstep(0.05, 0.45, t));
}

void vertex() {
	float t = clamp(UV.y, 0.0, 1.0);
	float side = UV.x; // -1.0 or +1.0

	int s_idx = INSTANCE_ID;
	ivec2 s_uv = ivec2(s_idx % strand_tex_width, s_idx / strand_tex_width);

	vec4 g_meta = texelFetch(strand_guides_tex, s_uv, 0);
	vec4 w_meta = texelFetch(strand_weights_tex, s_uv, 0);
	vec4 r_meta = texelFetch(strand_root_tex, s_uv, 0);
	vec4 n_meta = texelFetch(strand_normal_tex, s_uv, 0);

	int g0 = guide_row_offset + int(g_meta.x + 0.5);
	int g1 = guide_row_offset + int(g_meta.y + 0.5);
	int g2 = guide_row_offset + int(g_meta.z + 0.5);
	float clump_raw = g_meta.w;

	float w0 = w_meta.x;
	float w1 = w_meta.y;
	float w2 = max(0.0, 1.0 - w0 - w1);
	float len_scale = w_meta.z;
	float seed = w_meta.w;

	float u = t * len_scale;
	float motion_parity = hair_motion_parity(MODEL_MATRIX);
	int pos_row_base = int(motion_parity) * guide_slot_rows;

	vec3 pos0, tan0;
	float ao0, spd0;
	eval_guide_catmull_rom(g0, pos_row_base, u, pos0, tan0, ao0, spd0);

	vec3 pos1, tan1;
	float ao1, spd1;
	eval_guide_catmull_rom(g1, pos_row_base, u, pos1, tan1, ao1, spd1);

	vec3 pos2, tan2;
	float ao2, spd2;
	eval_guide_catmull_rom(g2, pos_row_base, u, pos2, tan2, ao2, spd2);

	// Hair parts. Where a neighbouring guide has gone elsewhere (over the other side of the shoulder, around a hand),
	// the strand stays with its own guide instead of spanning the gap.
	mat3 own = mat3(guide_point(g0, 0, pos_row_base), guide_point(g0, 9, pos_row_base), guide_point(g0, 15, pos_row_base));
	w1 *= 1.0 - guides_parted(own, g1, pos_row_base, distance(pos0, pos1), t);
	w2 *= 1.0 - guides_parted(own, g2, pos_row_base, distance(pos0, pos2), t);
	w0 = 1.0 - w1 - w2;

	bool below_headwear = false;
	if (headwear_on) {
		vec2 span = headwear_span(int(g_meta.x + 0.5));
		vec2 span1 = w1 > 0.15 ? headwear_span(int(g_meta.y + 0.5)) : span;
		vec2 span2 = w2 > 0.15 ? headwear_span(int(g_meta.z + 0.5)) : span;
		below_headwear = u >= min(span.x, min(span1.x, span2.x)) - 0.01 && u <= max(span.y, max(span1.y, span2.y)) + 0.01;
	}

	// Delayed progressive clumping: stays 100% full & un-gapped across the scalp (t < clump_start_t),
	// then smoothly gathers into sculpted locks along mid-lengths & tips!
	bool is_flyaway = clump_raw < 0.0;
	float clump_t = clamp((t - clump_start_t) / max(1.0 - clump_start_t, 0.05), 0.0, 1.0);
	float clump_w = is_flyaway ? 0.0 : clamp(clump_raw * pow(clump_t, clump_curve_power), 0.0, 0.94);

	// Optional hair-tie pinch (High Ponytail / Twin Pigtails):
	// Tightly gathers ALL strands cleanly through the elastic band at t == tie_pinch_t!
	float tie_envelope = 1.0;
	if (tie_pinch_t > 0.0) {
		float dist_tie = abs(t - tie_pinch_t);
		float pinch = exp(-pow(dist_tie / 0.095, 2.0));
		tie_envelope = 1.0 - pinch;
		// Suppress flyaways and force tight gathering through the scalp-to-tie zone
		if (t < tie_pinch_t + 0.06) {
			clump_w = max(clump_w, smoothstep(0.05, tie_pinch_t, t) * 0.72);
		}
	}

	float cw0 = mix(w0, 1.0, clump_w);
	float cw1 = mix(w1, 0.0, clump_w);
	float cw2 = mix(w2, 0.0, clump_w);

	vec3 local_pos = pos0 * cw0 + pos1 * cw1 + pos2 * cw2;
	vec3 local_tan = normalize(tan0 * cw0 + tan1 * cw1 + tan2 * cw2 + vec3(0.0, -1e-5, 0.0));
	float dens_ao = ao0 * cw0 + ao1 * cw1 + ao2 * cw2;
	float live_speed = spd0 * cw0 + spd1 * cw1 + spd2 * cw2;

	if (stylized_chunk_mode) {
		// ---------------------------------------------------------------------
		// STYLIZED 3D ANIME CHUNK BLADE MODE (6-sided tapered almond/diamond wedge)
		// ---------------------------------------------------------------------
		vec3 macro_n_local = normalize(n_meta.xyz);
		vec3 out_ref = macro_n_local;
		if (abs(dot(local_tan, out_ref)) > 0.92) {
			out_ref = abs(local_tan.z) < 0.9 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0);
		}
		vec3 chunk_right = normalize(cross(local_tan, out_ref));
		vec3 chunk_out = normalize(cross(chunk_right, local_tan));

		// Classic anime blade silhouette: smooth root -> full mid-belly -> razor needle point!
		float root_swell = mix(0.76, 1.0, smoothstep(0.0, 0.18, t));
		float tip_blade = pow(clamp(1.0 - t, 0.0, 1.0), 1.28);
		float blade_env = root_swell * tip_blade;

		float w_chunk = stylized_chunk_width * r_meta.w * blade_env * width_lod_scale;
		float th_chunk = w_chunk * stylized_chunk_thickness;

		local_pos = keep_outside_body(local_pos, th_chunk * 0.78, smoothstep(0.02, 0.15, t), motion_parity);

		float cross_x = UV.x;
		float cross_z = UV2.x;
		VERTEX = local_pos + chunk_right * (cross_x * w_chunk) + chunk_out * (cross_z * th_chunk);
		if (headwear_on) {
			VERTEX = keep_under_headwear(VERTEX, below_headwear, false);
		}

		vec3 surf_n_l = normalize(chunk_right * (cross_x * 0.72) + chunk_out * (cross_z * 1.0) + vec3(0.0, 1e-5, 0.0));
		// Blend physical chunk ridge normal with smooth spherical macro normal for clean cel shading
		NORMAL = normalize(mix(surf_n_l, macro_n_local, stylized_normal_blend));

		vec3 world_tan = normalize((MODEL_MATRIX * vec4(local_tan, 0.0)).xyz);
		vec3 macro_n_w = normalize((MODEL_MATRIX * vec4(macro_n_local, 0.0)).xyz);
		v_tangent_v = normalize((VIEW_MATRIX * vec4(world_tan, 0.0)).xyz);
		v_macro_normal_v = normalize((VIEW_MATRIX * vec4(macro_n_w, 0.0)).xyz);
		v_strand_t = t;
		v_across = UV2.y * 2.0 - 1.0; // [-1 .. +1] around front face for painted inner ink grooves
		v_coverage = 1.0;
		v_density_ao = dens_ao;
		v_speed = live_speed;
		v_clump_id = g_meta.x;
		v_width_clamped = 0.0;
		v_strand_rand = vec2(n_meta.w, seed);
	} else {
	// Root offset anchors follicles flush on scalp, pinching cleanly through any hair tie!
	vec3 root_off = r_meta.xyz;
	v_canopy = 0.0;
	float root_fade = (1.0 - clump_w * 0.85) * tie_envelope;
	if (tie_pinch_t > 0.0 && t > tie_pinch_t) {
		root_fade *= 0.48; // Smooth fuller upper-tail volume below the elastic band
	}
	local_pos += root_off * root_fade;
	float detail = 1.0; // curls and frizz are made for the longest hair of the groom
	if (tufted) {
		vec4 tuft = texelFetch(strand_tuft_tex, s_uv, 0);
		local_pos += tuft.xyz * pow(t, 1.3);
		float own_length = max((distance(own[0], own[1]) + distance(own[1], own[2])) * len_scale, 0.0005);
		local_tan = normalize(local_tan + tuft.xyz * (1.3 * pow(t, 0.3) / own_length));
		detail = clamp(own_length / strand_length * 2.5, 0.0, 1.0);
		// Guides are 15 % longer than the hair, so u reaches 0.87 at the surface of the layer.
		v_canopy = canopy_depth * tuft.w * clamp(1.0 - u * 1.15, 0.0, 1.0);
	}

	// Without a baked body field, at least keep strands out of the skull.
	if (!disable_skull_guard && body_field_count == 0) {
		vec3 safe_r = max(scalp_radii * 0.94, vec3(0.02));
		vec3 rel_skull = (local_pos - scalp_center) / safe_r;
		float r_skull_len = length(rel_skull);
		if (r_skull_len < 1.0 && r_skull_len > 1e-4) {
			local_pos = scalp_center + (rel_skull / r_skull_len) * safe_r;
		}
	}

	// Build local orthonormal ribbon frame for coherent lock micro-curls, frizz, and flyaways
	vec3 up_ref = abs(local_tan.y) > 0.92 ? vec3(0.0, 0.0, 1.0) : vec3(0.0, 1.0, 0.0);
	vec3 ortho_u = normalize(cross(local_tan, up_ref));
	vec3 ortho_v = normalize(cross(local_tan, ortho_u));

	// Coherent macro-lock phase so strands inside the same curly lock spiral together as defined ringlets!
	float lock_phase = fract(g_meta.x * 0.6180339) * 6.2831853;
	float strand_phase = seed * 6.2831853;
	float coherent_phase = mix(strand_phase, lock_phase, clamp(clump_raw, 0.0, 0.95));

	float detail_start = (tie_pinch_t > 0.0) ? (tie_pinch_t + 0.01) : 0.04;
	float detail_fade = smoothstep(detail_start, detail_start + 0.14, t) * tie_envelope;

	// Helical lock ringlet + subtle per-strand organic frizz
	float curl_ang = t * curl_detail_freq * 6.2831853 + coherent_phase;
	float frizz_ang = t * 14.0 + strand_phase * 2.9;
	float tip_calm = 1.0 - smoothstep(0.82, 1.0, t) * 0.45; // Keeps lock tips sleek instead of frayed!
	vec3 micro_disp =
		(ortho_u * cos(curl_ang) + ortho_v * sin(curl_ang)) * (curl_detail_amp * detail_fade * (0.45 + 0.55 * t)) +
		(ortho_u * sin(frizz_ang) + ortho_v * cos(frizz_ang * 1.37)) * (micro_frizz * detail_fade * tip_calm);

	// Delicate sunlit flyaway breakup!
	if (is_flyaway) {
		float fly_mag = abs(clump_raw) * flyaway_amplitude * pow(t, 1.25) * detail_fade;
		float fly_ang = strand_phase * 2.3 + t * 4.8;
		micro_disp += (ortho_u * cos(fly_ang) + ortho_v * sin(fly_ang)) * fly_mag;
	}
	local_pos += micro_disp * detail;
	vec3 before_skin = local_pos;
	local_pos = keep_outside_body(local_pos, 0.0, smoothstep(0.0, 0.08, t), motion_parity);
	if (headwear_on) {
		local_pos = keep_under_headwear(local_pos, below_headwear, distance(local_pos, before_skin) > 0.0002);
	}
	// The highlight has to follow the coil, so the tangent gets the slope of the displacement.
	float coil_slope = curl_detail_amp * detail_fade * (0.45 + 0.55 * t) * curl_detail_freq * 6.2831853 / strand_length;
	local_tan = normalize(local_tan + (ortho_v * cos(curl_ang) - ortho_u * sin(curl_ang)) * coil_slope);

	// Transform center position & tangent to World and View spaces
	vec3 world_pos = (MODEL_MATRIX * vec4(local_pos, 1.0)).xyz;
	vec3 world_tan = normalize((MODEL_MATRIX * vec4(local_tan, 0.0)).xyz);
	vec3 view_pos = (VIEW_MATRIX * vec4(world_pos, 1.0)).xyz;
	vec3 view_tan = normalize((VIEW_MATRIX * vec4(world_tan, 0.0)).xyz);

	// Camera-facing ribbon expansion in View Space (works cleanly for perspective & ortho shadows!)
	bool is_ortho = PROJECTION_MATRIX[3][3] > 0.5;
	vec3 view_dir = is_ortho ? vec3(0.0, 0.0, 1.0) : normalize(-view_pos);
	vec3 right_v = cross(view_tan, view_dir);
	float rlen = length(right_v);
	right_v = rlen > 1e-5 ? (right_v / rlen) : vec3(1.0, 0.0, 0.0);

	// Physical strand half-width: fuller root fill for gap-free scalp coverage, tapering to silky tips!
	float root_boost = 1.0 + 0.34 * (1.0 - smoothstep(0.0, 0.24, t));
	float taper = mix(1.0, tip_taper, smoothstep(0.16, 1.0, t));
	float w_phys = root_radius * r_meta.w * root_boost * taper * width_lod_scale;

	// Screen-space minimum pixel width clamping + analytical coverage anti-aliasing
	float proj_y = max(abs(PROJECTION_MATRIX[1][1]) * max(VIEWPORT_SIZE.y, 1.0), 1.0);
	float pixel_world = is_ortho ? (2.0 / proj_y) : ((2.0 * max(abs(view_pos.z), 0.02)) / proj_y);
	float w_min = 0.5 * min_pixel_width * pixel_world;
	float w_render = max(w_phys, w_min);
	// Keep coverage higher along tapered geometric tips so Alpha-Hash never breaks into grainy sand!
	v_coverage = clamp(pow(w_phys / max(w_render, 1e-6), 0.62), 0.36, 1.0);

	// Convert view-space ribbon offset cleanly back into Actor-Local VERTEX space
	vec3 right_w = (INV_VIEW_MATRIX * vec4(right_v, 0.0)).xyz;
	vec3 right_local = (inverse(MODEL_MATRIX) * vec4(right_w, 0.0)).xyz;
	VERTEX = local_pos + right_local * (side * w_render);

	// Cylindrical ribbon normal blended with macro scalp outward normal for volumetric IBL/ambient
	vec3 macro_n_local = normalize(n_meta.xyz);
	vec3 macro_n_w = normalize((MODEL_MATRIX * vec4(macro_n_local, 0.0)).xyz);
	vec3 macro_n_v = normalize((VIEW_MATRIX * vec4(macro_n_w, 0.0)).xyz);

	vec3 cyl_n_v = normalize(mix(view_dir, right_v * side, 0.45));
	vec3 blended_n_v = normalize(mix(cyl_n_v, macro_n_v, macro_normal_blend * 0.65));
	vec3 blended_n_w = (INV_VIEW_MATRIX * vec4(blended_n_v, 0.0)).xyz;
	NORMAL = normalize((inverse(MODEL_MATRIX) * vec4(blended_n_w, 0.0)).xyz);

	v_tangent_v = view_tan;
	v_macro_normal_v = macro_n_v;
	v_strand_t = t;
	v_across = side;
	v_density_ao = dens_ao;
	v_speed = live_speed;
	v_clump_id = is_flyaway ? -1.0 : g_meta.x;
	v_width_clamped = clamp(1.0 - (w_phys / max(w_render, 1e-6)), 0.0, 1.0);
	v_strand_rand = vec2(n_meta.w, seed);
	}
	// Undo the parity x-stretch so geometry is identical on odd/even frames.
	VERTEX.x /= 1.0 + HAIR_PARITY_EPS * motion_parity;
}

void fragment() {
	// The ribbon normal is already built to face the camera. Godot reverses NORMAL on back faces (culling is off),
	// which would light the hair from behind.
	if (!stylized_chunk_mode && !FRONT_FACING) {
		NORMAL = -NORMAL;
	}
	// Per-strand organic melanin/brightness variation + subtle sun-bleached tips
	float mel_var = v_strand_rand.x * melanin_variation;
	vec3 hair_col = base_hair_color * exp(vec3(-mel_var * 0.85, -mel_var * 1.05, -mel_var * 1.35));
	// Sun-bleached slightly warmer/lighter tips
	hair_col = mix(hair_col, pow(max(hair_col, vec3(0.004)), vec3(0.76)) * 1.18, tip_sun_bleach * pow(v_strand_t, 1.55));

	// Root Ambient Occlusion + Dynamic Eulerian Density AO
	float root_ao = mix(1.0 - root_ao_strength, 1.0, smoothstep(0.0, 0.28, v_strand_t));
	float dyn_ao = mix(1.0, clamp(v_density_ao, 0.3, 1.0), density_ao_strength);
	if (tufted) {
		root_ao = mix(0.25, 1.0, exp(-0.8 * v_canopy));
	}
	float total_ao = root_ao * dyn_ao;

	vec3 final_albedo = clamp(hair_col * total_ao, vec3(0.003), vec3(1.0));
	vec3 stylized_emissive = vec3(0.0);

	if (stylized_mode && debug_mode == 0) {
		// Vibrant anime base color + root-to-tip ombré gradient + subtle per-chunk separation
		vec3 ani_col = base_hair_color * (1.0 + v_strand_rand.x * 0.07);
		ani_col = mix(ani_col, stylized_tip_color, clamp(pow(v_strand_t, 1.32) * stylized_tip_gradient, 0.0, 1.0));
		// Soft anime root darkening (keeps crown crisp without muddy black crevices)
		float ani_ao = mix(0.76, 1.0, smoothstep(0.0, 0.24, v_strand_t));
		ani_col *= ani_ao;

		// Subtle painted hand-drawn manga inner hair-line grooves along chunk blade!
		if (stylized_inner_line_strength > 0.01) {
			float ax = abs(v_across);
			float g1 = 1.0 - smoothstep(0.02, 0.065, abs(ax - 0.36));
			float g2 = 1.0 - smoothstep(0.015, 0.055, abs(ax - 0.72));
			float line_env = smoothstep(0.08, 0.24, v_strand_t) * (1.0 - smoothstep(0.78, 0.96, v_strand_t));
			float groove = clamp((g1 * 0.7 + g2 * 0.5) * line_env * stylized_inner_line_strength, 0.0, 0.65);
			ani_col = mix(ani_col, ani_col * stylized_deep_shadow_tint * 0.85, groove);
		}
		final_albedo = clamp(ani_col, vec3(0.008), vec3(1.0));
		// Subtle vibrant floor only (prevents HDR bloom blowout while keeping shadows rich!)
		stylized_emissive = final_albedo * stylized_shadow_tint * 0.08;
	}

	if (debug_mode == 1) {
		final_albedo = lod_debug_color * (0.45 + 0.55 * v_strand_t);
	} else if (debug_mode == 2) {
		final_albedo = normalize(v_tangent_v) * 0.5 + 0.5;
	} else if (debug_mode == 3) {
		final_albedo = mix(vec3(0.05, 0.08, 0.25), vec3(1.0, 0.85, 0.2), clamp(v_density_ao, 0.0, 1.0));
	} else if (debug_mode == 4) {
		// Macro-Clump Locks + Root-to-Tip gradient (flyaways glow magenta-white)
		if (v_clump_id < 0.0) {
			final_albedo = vec3(1.0, 0.28, 0.88);
		} else {
			float h = fract(v_clump_id * 0.6180339887);
			vec3 lock_col = clamp(abs(mod(h * 6.0 + vec3(0.0, 4.0, 2.0), 6.0) - 3.0) - 1.0, 0.0, 1.0);
			lock_col = mix(vec3(0.18, 0.20, 0.24), lock_col, 0.85);
			final_albedo = lock_col * (0.35 + 0.65 * v_strand_t);
		}
	} else if (debug_mode == 5) {
		// Live GPU Velocity / Motion Heatmap (Inferno ramp: deep navy -> cyan -> gold -> hot red)
		float sp = clamp(v_speed, 0.0, 1.0);
		vec3 c0 = vec3(0.05, 0.07, 0.24);
		vec3 c1 = vec3(0.05, 0.62, 0.78);
		vec3 c2 = vec3(0.98, 0.82, 0.14);
		vec3 c3 = vec3(0.98, 0.18, 0.08);
		if (sp < 0.33) {
			final_albedo = mix(c0, c1, sp / 0.33);
		} else if (sp < 0.66) {
			final_albedo = mix(c1, c2, (sp - 0.33) / 0.33);
		} else {
			final_albedo = mix(c2, c3, (sp - 0.66) / 0.34);
		}
	} else if (debug_mode == 6) {
		// Sub-Pixel Min-Pixel-Width AA Diagnostic (Green=physical width, Amber/Red=AA clamped)
		float clamp_amt = clamp(v_width_clamped, 0.0, 1.0);
		final_albedo = mix(vec3(0.12, 0.88, 0.36), vec3(0.98, 0.24, 0.14), smoothstep(0.05, 0.75, clamp_amt));
		final_albedo *= (0.55 + 0.45 * v_coverage);
	}

	ALBEDO = stylized_mode && debug_mode == 0 ? (final_albedo * 0.34) : final_albedo;
	EMISSION = stylized_emissive;
	METALLIC = 0.0;
	ROUGHNESS = stylized_mode ? 0.92 : clamp(roughness + 0.22, 0.35, 0.90);
	SPECULAR = stylized_mode ? 0.0 : 0.22;
	AO = stylized_mode ? 1.0 : total_ao;

	if (stylized_chunk_mode) {
		// Solid opaque sculpted 3D anime chunks (zero alpha-hash grain!)
		ALPHA = 1.0;
		ALPHA_HASH_SCALE = 0.0;
	} else {
		// Crisp cylindrical ribbon coverage + razor-smooth geometric tip taper (minimal dither grain!)
		float edge_profile = sqrt(clamp(1.0 - v_across * v_across * 0.45, 0.35, 1.0));
		float tip_fade = 1.0 - smoothstep(0.92, 1.0, v_strand_t) * 0.55;
		ALPHA = clamp(v_coverage * edge_profile * tip_fade, 0.0, 1.0);
		ALPHA_HASH_SCALE = alpha_hash_scale;
	}
}

// =============================================================================
// Hair scattering after Marschner (2003) and Karis (2016)
// Physically Based Hair BCSDF + Dual Scattering Multiple-Scattering Fill
// =============================================================================
float hair_gaussian(float x, float beta) {
	float b = max(beta, 0.04);
	return exp(-0.5 * (x * x) / (b * b)) / (2.50662827 * b);
}

void light() {
	if (debug_mode != 0) {
		float ndl = clamp(dot(normalize(v_macro_normal_v), LIGHT) * 0.5 + 0.5, 0.25, 1.0);
		DIFFUSE_LIGHT += LIGHT_COLOR * ndl * mix(0.45, 1.0, ATTENUATION) / PI;
	} else if (stylized_mode) {
		// =====================================================================
		// STYLIZED ANIME NPR LIGHTING (Cel Bands, Halo Highlight & Rim Accent)
		// Energy-calibrated so multiple lights NEVER blow out vibrant cel bands!
		// =====================================================================
		vec3 N_cel = normalize(mix(NORMAL, normalize(v_macro_normal_v), 0.36));
		vec3 T = normalize(v_tangent_v);
		vec3 L = normalize(LIGHT);
		vec3 V = normalize(VIEW);

		// Recover un-dimmed anime pigment color (since ALBEDO is scaled by 0.34 to tame IBL!)
		vec3 ani_base = clamp(ALBEDO / 0.34, vec3(0.008), vec3(1.0));

		float ndl = dot(N_cel, L);
		float lit_term = min(ndl, mix(-0.32, 1.0, ATTENUATION));
		float fth = max(stylized_cel_feather, 0.005);
		float band1 = smoothstep(stylized_cel_threshold - fth, stylized_cel_threshold + fth, lit_term);
		float band2 = smoothstep(stylized_cel_threshold - 0.36 - fth, stylized_cel_threshold - 0.36 + fth, lit_term);

		vec3 shade2 = ani_base * stylized_deep_shadow_tint;
		vec3 shade1 = ani_base * stylized_shadow_tint;
		vec3 lit_col = ani_base;
		vec3 cel_col = mix(shade2, mix(shade1, lit_col, band1), band2);

		// Dynamic stylized "Angel Ring" halo highlight with crisp sawtooth peaks
		vec3 ring_add = vec3(0.0);
		if (stylized_angel_ring_strength > 0.01) {
			vec3 H = normalize(L + V);
			float az = atan(N_cel.x, N_cel.z);
			float jag = sin(az * 13.0 + v_strand_rand.y * 6.28318) * 0.045 + sin(az * 27.0 + v_across * 2.5) * 0.022;
			float ring_coord = mix(N_cel.y, dot(N_cel, H), 0.32) + dot(T, V) * 0.07;
			float dist_band = abs(ring_coord - (stylized_angel_ring_height + jag));
			float ring_w = max(stylized_angel_ring_width, 0.02);
			float ring_mask = 1.0 - smoothstep(ring_w * 0.50, ring_w, dist_band);
			float t_mask = smoothstep(0.06, 0.18, v_strand_t) * (1.0 - smoothstep(0.65, 0.88, v_strand_t));
			ring_add = stylized_angel_ring_color * (ring_mask * t_mask * smoothstep(0.18, 0.55, band1) * stylized_angel_ring_strength * 0.42);
		}

		// Crisp stepped Anime Rim Backlight (Fresnel pop along silhouette!)
		vec3 rim_add = vec3(0.0);
		if (stylized_rim_strength > 0.01) {
			float fres = pow(1.0 - clamp(dot(N_cel, V), 0.0, 1.0), 3.0);
			float rim_step = smoothstep(0.36, 0.46, fres * clamp(ndl * 0.45 + 0.65, 0.0, 1.0));
			rim_add = mix(ani_base, stylized_angel_ring_color, 0.48) * (rim_step * stylized_rim_strength * 0.28);
		}

		// Soft energy compression keeps multi-light scenes crisp & graphic without HDR whiteout
		float l_max = max(LIGHT_COLOR.r, max(LIGHT_COLOR.g, LIGHT_COLOR.b));
		vec3 soft_light = LIGHT_COLOR / (1.0 + l_max * 0.65);
		SPECULAR_LIGHT += (cel_col * 0.56 + ring_add + rim_add) * soft_light;
	} else {
		vec3 T = normalize(v_tangent_v);
		vec3 L = normalize(LIGHT);
		vec3 V = normalize(VIEW);
		vec3 N_macro = normalize(v_macro_normal_v);

		// Longitudinal inclination angles relative to strand tangent T
		float sin_theta_l = clamp(dot(T, L), -0.998, 0.998);
		float sin_theta_v = clamp(dot(T, V), -0.998, 0.998);
		float cos_theta_l = sqrt(max(1.0 - sin_theta_l * sin_theta_l, 1e-4));
		float cos_theta_v = sqrt(max(1.0 - sin_theta_v * sin_theta_v, 1e-4));

		float theta_l = asin(sin_theta_l);
		float theta_v = asin(sin_theta_v);
		float theta_h = 0.5 * (theta_l + theta_v);
		float theta_d = 0.5 * abs(theta_v - theta_l);
		float cos_theta_d = max(cos(theta_d), 0.15);

		// Azimuthal projection perpendicular to strand tangent
		vec3 Lp = L - T * sin_theta_l;
		vec3 Vp = V - T * sin_theta_v;
		float inv_norm = inversesqrt(max(dot(Lp, Lp) * dot(Vp, Vp), 1e-5));
		float cos_phi = clamp(dot(Lp, Vp) * inv_norm, -1.0, 1.0);
		float cos_half_phi = sqrt(max(0.5 + 0.5 * cos_phi, 0.0));

		// Cuticle scale shifts (Marschner / Karis 2016)
		// A little different on every strand, otherwise the highlight is one smooth sheet.
		float tilt = cuticle_tilt_rad + (v_strand_rand.y - 0.5) * 0.09;
		float alpha_r = -2.0 * tilt;
		float alpha_tt = tilt;
		float alpha_trt = 4.0 * tilt;

		float beta_r = clamp(roughness, 0.08, 0.85);
		float beta_tt = beta_r * 0.55;
		float beta_trt = beta_r * 1.95;

		// Longitudinal scattering lobes M
		float M_R = hair_gaussian(theta_h - alpha_r, beta_r);
		float M_TT = hair_gaussian(theta_h - alpha_tt, beta_tt);
		float M_TRT = hair_gaussian(theta_h - alpha_trt, beta_trt);

		// Dielectric Schlick Fresnel (IOR ~ 1.55)
		float f0_sqrt = (hair_ior - 1.0) / (hair_ior + 1.0);
		float F0 = f0_sqrt * f0_sqrt;
		float cos_gamma = clamp(cos_theta_d * cos_half_phi, 0.0, 1.0);
		float F = F0 + (1.0 - F0) * pow(1.0 - cos_gamma, 5.0);

		// 1. Primary Reflection (R): crisp white/neutral cuticle specular band
		float N_R = 0.25 * cos_half_phi;
		vec3 S_R = vec3(M_R * N_R * F) * (0.42 * specular_r_scale);

		// 2. Primary Transmission (TT): vibrant backlit halo / forward-scattering!
		// Brian Karis SIGGRAPH 2016 azimuthal fit: peaks strongly when cos_phi -> -1
		float N_TT = exp(-3.65 * cos_phi - 3.98);
		// Light that comes through a head of hair has crossed many fibres, so absorption follows the colour of
		// the whole head (Karis 2016), not of a single fibre, which is nearly clear.
		vec3 colour = max(ALBEDO, vec3(0.002));
		vec3 A_TT = pow(colour, vec3(0.6 / cos_theta_d));
		float trans_f = (1.0 - F) * (1.0 - F);
		vec3 S_TT = M_TT * N_TT * trans_f * A_TT * (0.34 * transmission_tt_scale);

		// 3. Secondary Internal Reflection (TRT): deeply saturated secondary sheen!
		float N_TRT = 0.18 + 0.82 * exp(-0.5 * pow((1.0 - cos_phi) / max(azimuthal_roughness * 1.25, 0.15), 2.0));
		vec3 A_TRT = pow(colour, vec3(0.8 / cos_theta_d));
		vec3 S_TRT = M_TRT * N_TRT * trans_f * F * A_TRT * (0.36 * secondary_trt_scale);

		// 4. Dual Scattering Multiple-Scattering Approximation (Zinke / Karis 2016)
		// Combines cylindrical diffuse + macro-volume shading + soft backlit bounce so
		// dense hair never looks flat, dark, or plastic even in self-shadow!
		float macro_ndl = clamp(dot(N_macro, L) * 0.56 + 0.44, 0.06, 1.0);
		float cyl_term = mix(cos_theta_l, macro_ndl, macro_normal_blend);
		vec3 scatter_tint = mix(ALBEDO, pow(max(ALBEDO, vec3(0.003)), vec3(0.82)), 0.35);
		vec3 S_multi = (scatter_tint * (0.42 / PI)) * cyl_term * dual_scatter_scale;

		// Shadow edges are soft for light scattered between fibres. A small share survives in full shadow; more
		// would shine through the head.
		float shadow_scatter = mix(0.06 + 0.06 * v_density_ao, 1.0, ATTENUATION);
		vec3 direct_radiance = ((S_R + S_TRT + S_TT) * ATTENUATION + S_multi * shadow_scatter) / PI;
		if (tufted) {
			// Shadow maps are too coarse for a layer of short hair, so its shadow follows from the depth in the layer
			// and the way the light has to take through it.
			direct_radiance *= exp(-0.45 * v_canopy / max(dot(N_macro, L), 0.25));
		}

		// Write full physically colored BCSDF into SPECULAR_LIGHT so Godot does NOT
		// double-multiply our absorption-colored lobes by ALBEDO!
		SPECULAR_LIGHT += direct_radiance * LIGHT_COLOR * PI;
	}
}
