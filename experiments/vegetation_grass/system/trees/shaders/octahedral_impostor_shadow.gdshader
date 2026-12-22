shader_type spatial;
render_mode cull_disabled, depth_draw_opaque;

// Shadow of an impostor from a directional light: a quad facing the sun with the baked depth of the
// nearest view, so the shadow starts at the foot of the trunk.

#include "octahedral_common.gdshaderinc"

uniform sampler2D albedo_alpha_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D normal_depth_tex : filter_linear_mipmap, repeat_disable;

uniform int grid_size = 12;
uniform vec3 bounding_center = vec3(0.0, 4.0, 0.0);
uniform float bounding_radius = 5.0;
uniform float alpha_cutoff = 0.28;
uniform float shadow_depth_bias_m = 0.30; // Gentle push away from sun prevents flat-quad self-acne on main pass

uniform float fade_in_start = 0.0;
uniform float fade_in_end = 0.0;
uniform vec3 player_camera_pos = vec3(0.0);

varying vec3 v_p_quad_loc;
varying vec3 v_sun_dir_local;
varying vec3 v_sun_dir_world;
varying vec3 v_center_world;
varying vec3 v_p_quad_world;
varying float v_r_world;
varying float v_lod_fade;

void vertex() {
	float sx = length(MODEL_MATRIX[0].xyz);
	float sy = length(MODEL_MATRIX[1].xyz);
	float sz = length(MODEL_MATRIX[2].xyz);
	vec3 ux = MODEL_MATRIX[0].xyz / max(sx, 1e-4);
	vec3 uy = MODEL_MATRIX[1].xyz / max(sy, 1e-4);
	vec3 uz = MODEL_MATRIX[2].xyz / max(sz, 1e-4);

	vec3 center_world = (MODEL_MATRIX * vec4(bounding_center, 1.0)).xyz;
	v_center_world = center_world;

	float lod_f = 1.0;
	if (fade_in_end > 0.1) {
		float p_dist = length(center_world.xz - player_camera_pos.xz);
		lod_f = smoothstep(fade_in_start, fade_in_end, p_dist);
	}
	v_lod_fade = lod_f;

	if (lod_f <= 0.005) {
		VERTEX = vec3(0.0);
		v_p_quad_loc = vec3(0.0);
		v_p_quad_world = vec3(0.0);
		v_sun_dir_local = vec3(0.0, 1.0, 0.0);
		v_sun_dir_world = vec3(0.0, 1.0, 0.0);
		v_r_world = 1.0;
	} else {
		// In Godot directional shadow pass, INV_VIEW_MATRIX[2].xyz points TOWARD the sun!
		vec3 sun_dir_w = normalize(INV_VIEW_MATRIX[2].xyz);
		v_sun_dir_world = sun_dir_w;
		v_sun_dir_local = normalize(vec3(dot(sun_dir_w, ux), dot(sun_dir_w, uy), dot(sun_dir_w, uz)));

		vec3 up_ref = (abs(sun_dir_w.y) > 0.998) ? vec3(0.0, 0.0, 1.0) : vec3(0.0, 1.0, 0.0);
		vec3 bb_right_w = normalize(cross(up_ref, sun_dir_w));
		vec3 bb_up_w = normalize(cross(sun_dir_w, bb_right_w));

		float r_world = bounding_radius * sy;
		v_r_world = r_world;

		vec3 offset_w = bb_right_w * (VERTEX.x * r_world * 1.04) + bb_up_w * (VERTEX.y * r_world * 1.04);
		v_p_quad_world = offset_w;
		v_p_quad_loc = vec3(dot(offset_w, ux), dot(offset_w, uy), dot(offset_w, uz)) / max(r_world, 1e-4);

		vec3 vert_world = center_world + offset_w;
		vec3 rel_w = vert_world - MODEL_MATRIX[3].xyz;
		VERTEX = vec3(dot(rel_w, ux) / max(sx, 1e-4), dot(rel_w, uy) / max(sy, 1e-4), dot(rel_w, uz) / max(sz, 1e-4));
	}
}

void fragment() {
	if (v_lod_fade <= 0.005) {
		discard;
	}
	if (v_lod_fade < 0.995 && ign_dither(FRAGCOORD.xy) > v_lod_fade) {
		discard;
	}

	float gs_f = float(max(grid_size, 4));
	vec3 sun_loc = normalize(v_sun_dir_local);
	vec2 oct_uv = hemi_octa_encode(sun_loc);
	vec2 nearest = round(oct_uv * (gs_f - 1.0));

	vec3 f_dir = hemi_octa_decode(nearest / max(gs_f - 1.0, 1.0));
	vec3 f_right;
	vec3 f_up;
	compute_frame_basis(f_dir, f_right, f_up);

	// Exact orthographic sun-ray intersection onto the nearest sun-angle octahedral capture plane
	float denom = max(dot(sun_loc, f_dir), 0.25);
	float s0 = -dot(v_p_quad_loc, f_dir) / denom;
	vec3 p0 = v_p_quad_loc + sun_loc * s0;
	vec2 uv_s = vec2(dot(p0, f_right), -dot(p0, f_up)) * 0.5 + 0.5;
	if (uv_s.x < 0.004 || uv_s.x > 0.996 || uv_s.y < 0.004 || uv_s.y > 0.996) {
		discard;
	}

	vec2 atlas_uv = (nearest + clamp(uv_s, vec2(0.006), vec2(0.994))) / gs_f;
	float alpha_s = textureLod(albedo_alpha_tex, atlas_uv, 0.5).a;
	if (alpha_s < alpha_cutoff) {
		discard;
	}

	// Reconstruct EXACT 3D world position along the sun ray from baked orthographic depth!
	// Trunk base depth places the shadow caster right at ground (0,0,0) -> ZERO detached shadow gap!
	float depth_s = textureLod(normal_depth_tex, atlas_uv, 0.5).a;
	float along_sun_m = (0.5 - depth_s) * 2.0 * v_r_world - shadow_depth_bias_m;
	vec3 shadow_world_pos = v_center_world + v_p_quad_world + normalize(v_sun_dir_world) * along_sun_m;
	vec4 clip_s = PROJECTION_MATRIX * (VIEW_MATRIX * vec4(shadow_world_pos, 1.0));
	DEPTH = clip_s.z / max(clip_s.w, 1e-5);
	ALBEDO = vec3(0.0);
}
