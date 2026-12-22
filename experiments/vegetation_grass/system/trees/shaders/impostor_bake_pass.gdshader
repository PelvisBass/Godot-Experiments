shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_opaque;

// Multi-Pass Orthographic Bake Helper Shader for OctahedralImpostorBaker
// pass_mode = 0: Albedo RGB + Alpha Cutout
// pass_mode = 1: Object-Space Normal RGB (0..1) + Alpha Cutout
// pass_mode = 2: Orthographic Depth (R), Roughness (G), Leaf SSS Mask (B) + Alpha Cutout

uniform int pass_mode = 0;
uniform vec4 albedo_tint : source_color = vec4(1.0);
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform float use_albedo_tex = 0.0;
uniform float alpha_scissor = 0.42;
uniform float use_alpha_scissor = 0.0;
uniform float roughness_val = 0.72;
uniform float sss_mask_val = 0.0;

uniform vec3 bake_bounds_center = vec3(0.0);
uniform float bake_bounds_radius = 5.0;
uniform vec3 bake_cam_dir = vec3(0.0, 0.0, 1.0); // Unit vector from bounds center toward ortho camera

varying vec3 v_obj_pos;
varying vec3 v_obj_normal;

void vertex() {
	// MODEL_MATRIX here transforms from sub-mesh into the bake root's object space
	// (bake root is placed at world origin with identity transform during baking)
	v_obj_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_obj_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	// Sample mip 0 during orthographic bake so alpha-cutout leaves never erode away via mip averaging!
	vec4 tex_col = (use_albedo_tex > 0.5) ? textureLod(albedo_tex, UV, 0.0) : vec4(1.0);
	float alpha_val = tex_col.a * albedo_tint.a;
	if (use_alpha_scissor > 0.5 && alpha_val < alpha_scissor) {
		discard;
	}

	if (pass_mode == 0) {
		// Pass 0: Pure linear albedo (SubViewport writes sRGB/linear consistently)
		ALBEDO = tex_col.rgb * albedo_tint.rgb;
	} else if (pass_mode == 1) {
		// Pass 1: Object-space surface normal packed into [0, 1]
		vec3 n = normalize(v_obj_normal);
		if (!FRONT_FACING) {
			n = -n;
		}
		// Gently bias leaf normals outward from canopy center so dense foliage lights volumetrically
		vec3 from_center = normalize(v_obj_pos - bake_bounds_center + vec3(0.0, 0.001, 0.0));
		n = normalize(mix(n, from_center, sss_mask_val * 0.42));
		ALBEDO = clamp(n * 0.5 + 0.5, vec3(0.0), vec3(1.0));
	} else {
		// Pass 2: R = normalized orthographic depth [0 = front +R, 0.5 = center, 1 = back -R]
		//         G = roughness
		//         B = subsurface translucency mask (1 = leaf, 0 = bark)
		vec3 rel = v_obj_pos - bake_bounds_center;
		float depth_norm = clamp(0.5 - dot(rel, normalize(bake_cam_dir)) / max(2.0 * bake_bounds_radius, 0.01), 0.01, 0.99);
		ALBEDO = vec3(depth_norm, clamp(roughness_val, 0.05, 1.0), clamp(sss_mask_val, 0.0, 1.0));
	}
	ALPHA = 1.0;
}
