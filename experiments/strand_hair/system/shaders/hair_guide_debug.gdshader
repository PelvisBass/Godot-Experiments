shader_type spatial;
render_mode unshaded, cull_disabled;

// =============================================================================
// Live GPU Simulated Guide-Strand Debug Overlay (Zero CPU Readback)
// =============================================================================
// Reads directly from StrandHairManager's 256-wide Texture2DRD guide atlas
// (16 guides per row x 16 CVs) to visualize the exact simulated guide physics!

uniform sampler2D guide_pos_tex : filter_nearest, repeat_disable;
uniform sampler2D guide_frame_tex : filter_nearest, repeat_disable;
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
uniform float guide_radius = 0.0019;

varying float v_t;
varying float v_speed;

const int GUIDE_CVS = 16;

void vertex() {
	float t = clamp(UV.y, 0.0, 1.0);
	float side = UV.x;

	int guide_idx = guide_row_offset + INSTANCE_ID;
	int ax = (guide_idx & 15) * GUIDE_CVS;
	int ay = guide_idx >> 4;
	float motion_parity = hair_motion_parity(MODEL_MATRIX);
	int ay_pos = int(motion_parity) * guide_slot_rows + ay;

	float f = t * float(GUIDE_CVS - 1);
	int i1 = clamp(int(floor(f)), 0, GUIDE_CVS - 2);
	int i2 = min(i1 + 1, GUIDE_CVS - 1);
	float s = clamp(f - float(i1), 0.0, 1.0);

	vec3 p1 = texelFetch(guide_pos_tex, ivec2(ax + i1, ay_pos), 0).xyz;
	vec3 p2 = texelFetch(guide_pos_tex, ivec2(ax + i2, ay_pos), 0).xyz;
	vec4 fr1 = texelFetch(guide_frame_tex, ivec2(ax + i1, ay), 0);
	vec4 fr2 = texelFetch(guide_frame_tex, ivec2(ax + i2, ay), 0);

	vec3 local_pos = mix(p1, p2, s);
	vec3 local_tan = normalize(mix(fr1.xyz, fr2.xyz, s) + vec3(0.0, -1e-5, 0.0));

	vec3 world_pos = (MODEL_MATRIX * vec4(local_pos, 1.0)).xyz;
	vec3 world_tan = normalize((MODEL_MATRIX * vec4(local_tan, 0.0)).xyz);
	vec3 view_pos = (VIEW_MATRIX * vec4(world_pos, 1.0)).xyz;
	vec3 view_tan = normalize((VIEW_MATRIX * vec4(world_tan, 0.0)).xyz);

	vec3 view_dir = normalize(-view_pos);
	vec3 right_v = cross(view_tan, view_dir);
	float rlen = length(right_v);
	right_v = rlen > 1e-5 ? (right_v / rlen) : vec3(1.0, 0.0, 0.0);

	vec3 right_w = (INV_VIEW_MATRIX * vec4(right_v, 0.0)).xyz;
	vec3 right_local = (inverse(MODEL_MATRIX) * vec4(right_w, 0.0)).xyz;

	// Slight outward camera pull (3mm) so guides read clearly above dense rendered strands
	vec3 cam_pull_w = (INV_VIEW_MATRIX * vec4(view_dir * 0.003, 0.0)).xyz;
	vec3 cam_pull_l = (inverse(MODEL_MATRIX) * vec4(cam_pull_w, 0.0)).xyz;

	VERTEX = local_pos + cam_pull_l + right_local * (side * guide_radius);
	VERTEX.x /= 1.0 + HAIR_PARITY_EPS * motion_parity;
	v_t = t;
	v_speed = mix(fr1.a, fr2.a, s);
}

void fragment() {
	// Root = bright cyan, Tip = crisp yellow-lime, High velocity = glowing hot orange-red!
	vec3 rest_col = mix(vec3(0.08, 0.92, 1.0), vec3(0.85, 1.0, 0.18), v_t);
	vec3 fast_col = vec3(1.0, 0.25, 0.12);
	ALBEDO = mix(rest_col, fast_col, smoothstep(0.18, 0.78, v_speed));
}
