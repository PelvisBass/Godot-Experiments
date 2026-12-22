shader_type spatial;
render_mode cull_disabled, depth_draw_opaque;

// Tree mesh near the camera. Sways like its impostor, is lit by the same function, and dissolves
// into it with the exact complement of its dither pattern.

#include "../../shaders/foliage_light.gdshaderinc"

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform vec4 albedo_tint : source_color = vec4(1.0);
uniform float use_albedo_tex = 1.0;
uniform float use_alpha_scissor = 0.0;
uniform float alpha_scissor = 0.42;
uniform float roughness_val = 0.76;
uniform float is_leaf_surface = 0.0;
uniform float tree_height = 8.5;
uniform vec3 crown_center = vec3(0.0, 4.0, 0.0);
uniform vec4 sss_color : source_color = vec4(0.58, 0.76, 0.18, 1.0);
uniform float sss_strength = 0.65;

// Cross-fade distance range (set fade_out_end <= 0.0 for always-visible turntable hero tree)
uniform float fade_out_start = 0.0;
uniform float fade_out_end = 0.0;
uniform vec3 player_camera_pos = vec3(0.0);

// Unified GlobalWindField
uniform sampler2D wind_field_tex : filter_linear, repeat_disable;
uniform vec2 wind_origin_xz = vec2(-80.0, -80.0);
uniform float wind_extent = 160.0;
uniform float wind_enabled = 0.0;
uniform float sim_time = 0.0;
uniform float wind_sway_strength = 0.35;

uniform int debug_mode = 0;

varying float v_hero_vis;
varying vec3 v_world_nrm;
varying vec3 v_from_crown;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float ign_dither(vec2 frag_coord) {
	return fract(52.9829189 * fract(dot(frag_coord, vec2(0.06711056, 0.00583715))));
}

void vertex() {
	vec3 root_world = MODEL_MATRIX[3].xyz;
	float h_norm = clamp(VERTEX.y / max(tree_height, 1.0), 0.0, 1.0);
	float tree_hash = hash12(root_world.xz * 0.37);

	float vis = 1.0;
	if (fade_out_end > 0.1) {
		float p_dist = length(root_world.xz - player_camera_pos.xz);
		vis = 1.0 - smoothstep(fade_out_start, fade_out_end, p_dist);
	}
	v_hero_vis = vis;

	v_from_crown = mat3(MODEL_MATRIX) * (VERTEX - crown_center);
	if (vis <= 0.005) {
		VERTEX = vec3(0.0);
		v_world_nrm = vec3(0.0, 1.0, 0.0);
	} else {
		// Unified GlobalWindField sway (0 movement when wind is 0, smooth constant-frequency pendulum!)
		if (wind_enabled > 0.5 && wind_sway_strength > 0.001) {
			vec2 w_uv = (root_world.xz - wind_origin_xz) / max(wind_extent, 1.0);
			if (w_uv.x >= 0.0 && w_uv.x <= 1.0 && w_uv.y >= 0.0 && w_uv.y <= 1.0) {
				vec4 ws = textureLod(wind_field_tex, w_uv, 0.0);
				vec2 w_xz = ws.rg;
				float w_spd = length(w_xz);
				float w_act = smoothstep(0.05, 1.2, w_spd);
				if (w_act > 0.001) {
					float sway_osc = 0.72 + 0.28 * sin(sim_time * 1.45 + tree_hash * 6.2831853);
					vec2 disp_w = w_xz * (w_act * sway_osc * wind_sway_strength * 0.055 * h_norm * h_norm);

					// Gentle high-level leaf branch rustle (constant frequency — zero phase-spin jitter!)
					if (is_leaf_surface > 0.5) {
						float lf_phase = sim_time * 2.6 + VERTEX.x * 1.7 + VERTEX.z * 1.5 + tree_hash * 6.28;
						float lf_amp = w_act * clamp(w_spd * 0.07, 0.0, 1.0) * 0.09 * h_norm;
						disp_w += vec2(sin(lf_phase), cos(lf_phase * 0.87)) * lf_amp;
					}

					// Convert world XZ displacement into tree local space (handles per-instance Y-rotation!)
					float sx = length(MODEL_MATRIX[0].xyz);
					float sz = length(MODEL_MATRIX[2].xyz);
					vec3 ux = MODEL_MATRIX[0].xyz / max(sx, 1e-4);
					vec3 uz = MODEL_MATRIX[2].xyz / max(sz, 1e-4);
					vec3 disp3 = vec3(disp_w.x, 0.0, disp_w.y);
					VERTEX.x += dot(disp3, ux) / max(sx, 1e-4);
					VERTEX.z += dot(disp3, uz) / max(sz, 1e-4);
				}
			}
		}
		v_world_nrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	}
}

void fragment() {
	if (v_hero_vis <= 0.005) {
		discard;
	}
	// Exact complement of impostor dither threshold so 3D + Impostor cross-fade seamlessly with zero hole!
	if (v_hero_vis < 0.995 && ign_dither(FRAGCOORD.xy) <= (1.0 - v_hero_vis)) {
		discard;
	}

	// Negative mip bias preserves fine alpha-cutout needles & leaves at medium distances (matches baked impostor!)
	vec4 tc = (use_albedo_tex > 0.5) ? texture(albedo_tex, UV, -1.2) : vec4(1.0);
	if (use_alpha_scissor > 0.5 && (tc.a * albedo_tint.a) < alpha_scissor) {
		discard;
	}

	// Same normal as in the impostor bake: towards the viewer, leaves bent outwards from the crown
	// FRONT_FACING is the wrong way round in reflection probes, so take the side from the geometry.
	vec3 face = cross(dFdx(VERTEX), dFdy(VERTEX));
	face *= sign(dot(face, VIEW));
	vec3 n_world = normalize(dot(mat3(VIEW_MATRIX) * v_world_nrm, face) < 0.0 ? -v_world_nrm : v_world_nrm);
	n_world = normalize(mix(n_world, normalize(v_from_crown), is_leaf_surface * 0.42));
	NORMAL = normalize((VIEW_MATRIX * vec4(n_world, 0.0)).xyz);

	if (debug_mode == 4) {
		vec3 nc = n_world * 0.5 + 0.5;
		ALBEDO = vec3(0.0);
		EMISSION = nc;
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
	} else if (debug_mode == 6) {
		vec3 lod_col = (v_hero_vis < 0.98) ? vec3(1.0, 0.92, 0.12) : vec3(0.16, 0.92, 0.28);
		ALBEDO = vec3(0.0);
		EMISSION = lod_col;
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
	} else {
		ALBEDO = tc.rgb * albedo_tint.rgb;
		ROUGHNESS = roughness_val;
		SPECULAR = 0.2;
	}
}

void light() {
	if (debug_mode != 4 && debug_mode != 6) {
		float facing_sun = clamp(dot(-LIGHT, VIEW), 0.0, 1.0);
		DIFFUSE_LIGHT += foliage_diffuse(dot(NORMAL, LIGHT), facing_sun, is_leaf_surface, sss_color.rgb, sss_strength) * ATTENUATION * LIGHT_COLOR / PI;
		SPECULAR_LIGHT += vec3(foliage_specular(NORMAL, LIGHT, VIEW)) * ATTENUATION * LIGHT_COLOR / PI;
	}
}
