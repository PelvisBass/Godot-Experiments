shader_type spatial;
render_mode cull_front, unshaded, depth_draw_opaque;

// =============================================================================
// Stylized Anime Inverted-Hull 2D Ink Outline Shader (next_pass)
// =============================================================================
// Evaluates the exact same GPU Catmull-Rom guide curves & 6-sided chunk blade
// geometry as hair_strand.gdshader, then extrudes back-faces outward along the
// chunk normal with distance-clamped screen-space thickness for crisp anime ink!

uniform sampler2D guide_pos_tex : filter_nearest, repeat_disable;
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
uniform float width_lod_scale = 1.0;
uniform float stylized_chunk_width = 0.024;
uniform float stylized_chunk_thickness = 0.48;
uniform float outline_width = 0.0024;
uniform vec3 outline_color : source_color = vec3(0.12, 0.07, 0.16);

const int GUIDE_CVS = 16;

void eval_guide_catmull_rom(int guide_idx, int pos_row_base, float u, out vec3 out_pos, out vec3 out_tan) {
	float f = clamp(u, 0.0, 1.0) * float(GUIDE_CVS - 1);
	int i1 = clamp(int(floor(f)), 0, GUIDE_CVS - 2);
	float s = clamp(f - float(i1), 0.0, 1.0);

	int i0 = max(i1 - 1, 0);
	int i2 = min(i1 + 1, GUIDE_CVS - 1);
	int i3 = min(i1 + 2, GUIDE_CVS - 1);

	int ax = (guide_idx & 15) * GUIDE_CVS;
	int ay = pos_row_base + (guide_idx >> 4);

	vec3 p0 = texelFetch(guide_pos_tex, ivec2(ax + i0, ay), 0).xyz;
	vec3 p1 = texelFetch(guide_pos_tex, ivec2(ax + i1, ay), 0).xyz;
	vec3 p2 = texelFetch(guide_pos_tex, ivec2(ax + i2, ay), 0).xyz;
	vec3 p3 = texelFetch(guide_pos_tex, ivec2(ax + i3, ay), 0).xyz;

	float s2 = s * s;
	float s3 = s2 * s;

	out_pos = 0.5 * (
		(2.0 * p1) +
		(-p0 + p2) * s +
		(2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * s2 +
		(-p0 + 3.0 * p1 - 3.0 * p2 + p3) * s3
	);

	vec3 deriv = 0.5 * (
		(-p0 + p2) +
		2.0 * (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * s +
		3.0 * (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * s2
	);
	float dlen = length(deriv);
	out_tan = dlen > 1e-6 ? (deriv / dlen) : vec3(0.0, -1.0, 0.0);
}

void vertex() {
	float t = clamp(UV.y, 0.0, 1.0);
	int s_idx = INSTANCE_ID;
	ivec2 s_uv = ivec2(s_idx % strand_tex_width, s_idx / strand_tex_width);

	vec4 g_meta = texelFetch(strand_guides_tex, s_uv, 0);
	vec4 w_meta = texelFetch(strand_weights_tex, s_uv, 0);
	vec4 r_meta = texelFetch(strand_root_tex, s_uv, 0);
	vec4 n_meta = texelFetch(strand_normal_tex, s_uv, 0);

	int g0 = guide_row_offset + int(g_meta.x + 0.5);
	float u = t * w_meta.z;
	float motion_parity = hair_motion_parity(MODEL_MATRIX);
	int pos_row_base = int(motion_parity) * guide_slot_rows;

	vec3 local_pos, local_tan;
	eval_guide_catmull_rom(g0, pos_row_base, u, local_pos, local_tan);

	vec3 macro_n_local = normalize(n_meta.xyz);
	vec3 out_ref = macro_n_local;
	if (abs(dot(local_tan, out_ref)) > 0.92) {
		out_ref = abs(local_tan.z) < 0.9 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0);
	}
	vec3 chunk_right = normalize(cross(local_tan, out_ref));
	vec3 chunk_out = normalize(cross(chunk_right, local_tan));

	float root_swell = mix(0.76, 1.0, smoothstep(0.0, 0.18, t));
	float tip_blade = pow(clamp(1.0 - t, 0.0, 1.0), 1.28);
	float blade_env = root_swell * tip_blade;

	float w_chunk = stylized_chunk_width * r_meta.w * blade_env * width_lod_scale;
	float th_chunk = w_chunk * stylized_chunk_thickness;

	local_pos = keep_outside_body(local_pos, th_chunk * 0.78, smoothstep(0.02, 0.15, t), motion_parity);

	float cross_x = UV.x;
	float cross_z = UV2.x;
	vec3 base_vert = local_pos + chunk_right * (cross_x * w_chunk) + chunk_out * (cross_z * th_chunk);
	if (headwear_on) {
		vec2 span = headwear_span(int(g_meta.x + 0.5));
		base_vert = keep_under_headwear(base_vert, u >= span.x - 0.01 && u <= span.y + 0.01, false);
	}
	vec3 surf_n_l = normalize(chunk_right * (cross_x * 0.72) + chunk_out * (cross_z * 1.0) + vec3(0.0, 1e-5, 0.0));

	// Distance-compensated ink line width so outlines stay crisp both close-up & at crowd distance!
	vec3 world_pos = (MODEL_MATRIX * vec4(base_vert, 1.0)).xyz;
	vec3 view_pos = (VIEW_MATRIX * vec4(world_pos, 1.0)).xyz;
	float cam_dist = max(abs(view_pos.z), 0.35);
	float dist_scale = clamp(cam_dist / 0.95, 0.72, 2.8);
	// Taper outline cleanly to zero at scalp root and sharp needle tip
	float end_taper = smoothstep(0.0, 0.06, t) * (1.0 - smoothstep(0.92, 1.0, t));
	float extrude = outline_width * dist_scale * end_taper;

	VERTEX = base_vert + surf_n_l * extrude;
	VERTEX.x /= 1.0 + HAIR_PARITY_EPS * motion_parity;
}

void fragment() {
	ALBEDO = outline_color;
}
