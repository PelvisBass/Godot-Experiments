// Octahedral impostor: a camera-facing quad that shows a tree from the three nearest of N x N baked views.
// The including shader may define IMPOSTOR_WRITES_DEPTH (exact depth, costs early depth testing).

#include "octahedral_common.gdshaderinc"
#include "../../shaders/foliage_light.gdshaderinc"

uniform sampler2D albedo_alpha_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D normal_depth_tex : filter_linear_mipmap, repeat_disable;
uniform sampler2D orm_sss_tex : filter_linear_mipmap, repeat_disable;

uniform int grid_size = 12;
uniform vec3 bounding_center = vec3(0.0, 4.0, 0.0);
uniform float bounding_radius = 5.0;
uniform float parallax_strength = 0.35;
uniform float alpha_cutoff = 0.28;
uniform float sss_strength = 0.65;
uniform vec4 sss_color : source_color = vec4(0.58, 0.76, 0.18, 1.0);
// Beyond this distance there is no shadow map; the crown is shaded from its baked depth instead.
uniform float shadow_map_range = 115.0;

// Fades in between these distances. fade_in_end = 0: always visible.
uniform float fade_in_start = 0.0;
uniform float fade_in_end = 0.0;
uniform vec3 player_camera_pos = vec3(0.0);

uniform sampler2D wind_field_tex : filter_linear, repeat_disable;
uniform vec2 wind_origin_xz = vec2(-80.0, -80.0);
uniform float wind_extent = 160.0;
uniform float wind_enabled = 0.0;
uniform float sim_time = 0.0;
uniform float wind_sway_strength = 0.35;

uniform int debug_mode = 0;

const float BLEND_RANGE = 185.0;    // three views blended up to here, one beyond
const float PARALLAX_RANGE = 95.0;

varying vec2 v_quad_uv;
varying vec3 v_quad_pos;      // point on the quad, tree space, bounding radius = 1
varying vec3 v_cam_pos;       // camera, same space
varying vec3 v_view_dir;
varying float v_cam_dist;
varying float v_radius;
varying vec3 v_center;
varying vec3 v_axis_x;
varying vec3 v_axis_y;
varying vec3 v_axis_z;
varying float v_visible;
varying vec2 v_wind_shift;
// Handed from fragment() to light()
varying vec2 v_lit_cell;
varying vec2 v_lit_uv;
varying float v_lit_depth;
varying float v_lit_leaf;

void vertex() {
	float scale = length(MODEL_MATRIX[1].xyz);
	v_axis_x = normalize(MODEL_MATRIX[0].xyz);
	v_axis_y = MODEL_MATRIX[1].xyz / scale;
	v_axis_z = normalize(MODEL_MATRIX[2].xyz);
	mat3 to_tree = transpose(mat3(v_axis_x, v_axis_y, v_axis_z));

	v_radius = bounding_radius * scale;
	v_center = (MODEL_MATRIX * vec4(bounding_center, 1.0)).xyz;
	vec3 to_cam = INV_VIEW_MATRIX[3].xyz - v_center;
	v_cam_dist = length(to_cam);
	v_cam_pos = to_tree * to_cam / v_radius;
	v_view_dir = normalize(v_cam_pos);

	vec3 right = normalize(INV_VIEW_MATRIX[0].xyz);
	vec3 up = normalize(INV_VIEW_MATRIX[1].xyz);
	// Perspective makes a sphere look larger than its radius up close
	v_quad_uv = VERTEX.xy * mix(1.26, 1.02, smoothstep(10.0, 40.0, v_cam_dist));

	v_wind_shift = vec2(0.0);
	if (wind_enabled > 0.5 && v_cam_dist < 220.0) {
		vec2 w_uv = (v_center.xz - wind_origin_xz) / max(wind_extent, 1.0);
		if (all(greaterThan(w_uv, vec2(0.0))) && all(lessThan(w_uv, vec2(1.0)))) {
			vec2 wind = textureLod(wind_field_tex, w_uv, 0.0).rg;
			float phase = hash12(v_center.xz * 0.37) * 6.2831853;
			float sway = smoothstep(0.05, 1.2, length(wind)) * (0.72 + 0.28 * sin(sim_time * 1.45 + phase));
			vec3 push = vec3(wind.x, 0.0, wind.y) * sway * wind_sway_strength * 0.012;
			v_wind_shift = clamp(vec2(dot(push, right), dot(push, up)), vec2(-0.10, -0.04), vec2(0.10, 0.04));
		}
	}

	v_visible = 1.0;
	if (fade_in_end > 0.1) {
		v_visible = smoothstep(fade_in_start, fade_in_end, distance(v_center.xz, player_camera_pos.xz));
	}
	if (v_visible <= 0.005) {
		VERTEX = vec3(0.0);
		v_quad_pos = vec3(0.0);
	} else {
		vec3 offset = (right * v_quad_uv.x + up * v_quad_uv.y) * v_radius;
		v_quad_pos = to_tree * offset / v_radius;
		VERTEX = to_tree * (v_center + offset - MODEL_MATRIX[3].xyz) / scale;
	}
	NORMAL = v_view_dir;
}

struct View {
	vec4 albedo;
	vec4 normal_depth;
	vec3 orm;
	vec2 uv;
	vec3 hit;   // surface point, tree space, bounding radius = 1
};

View sample_view(vec2 cell, vec3 ray, float grid, bool parallax) {
	vec3 dir = hemi_octa_decode(cell / (grid - 1.0));
	vec3 right;
	vec3 up;
	compute_frame_basis(dir, right, up);
	float along = max(dot(ray, dir), 0.25);
	float to_plane = -dot(v_quad_pos, dir);

	vec3 p = v_quad_pos + ray * (to_plane / along);
	vec2 uv = vec2(dot(p, right), -dot(p, up)) * 0.5 + 0.5;
	float crown = 1.0 - clamp(uv.y, 0.0, 1.0);
	uv -= v_wind_shift * crown * crown;

	const float PAD = 0.006;
	if (parallax && parallax_strength > 0.01) {
		vec2 at = (cell + clamp(uv, vec2(PAD), vec2(1.0 - PAD))) / grid;
		float relief = (1.0 - 2.0 * texture(normal_depth_tex, at).a) * parallax_strength * 0.72;
		relief *= smoothstep(0.05, 0.65, texture(albedo_alpha_tex, at).a);
		vec3 shift = ray * (relief / along) - dir * relief;
		uv += clamp(vec2(dot(shift, right), -dot(shift, up)) * 0.5, vec2(-0.036), vec2(0.036));
	}

	View v;
	v.uv = clamp(uv, vec2(PAD), vec2(1.0 - PAD));
	vec2 atlas = (cell + v.uv) / grid;
	v.albedo = texture(albedo_alpha_tex, atlas);
	v.normal_depth = texture(normal_depth_tex, atlas);
	v.orm = texture(orm_sss_tex, atlas).rgb;
	if (any(lessThan(uv, vec2(0.004))) || any(greaterThan(uv, vec2(0.996)))) {
		v.albedo.a = 0.0;
	}
	v.hit = v_quad_pos + ray * ((to_plane + 1.0 - 2.0 * v.normal_depth.a) / along);
	return v;
}

void fragment() {
	if (v_visible < 0.995 && ign_dither(FRAGCOORD.xy) >= v_visible) {
		discard;
	}

	float grid = float(max(grid_size, 4));
	vec2 grid_pos = hemi_octa_encode(normalize(v_view_dir)) * (grid - 1.0);
	vec3 ray = normalize(v_cam_pos - v_quad_pos);
	vec2 c0, c1, c2;
	float w0, w1, w2;
	compute_octa_barycentric(grid_pos, grid, c0, c1, c2, w0, w1, w2);

	// Averaging alpha in mipmaps makes sparse crowns vanish; this keeps their coverage about constant.
	vec2 texels = v_quad_uv * 0.5 * vec2(textureSize(albedo_alpha_tex, 0)) / grid;
	float mip = max(0.0, 0.5 * log2(max(dot(dFdx(texels), dFdx(texels)), dot(dFdy(texels), dFdy(texels)))));
	float keep = 1.0 + mip * 0.25;

	View v;
	vec3 normal_tree;
	if (debug_mode == 1 || v_cam_dist > BLEND_RANGE) {
		v_lit_cell = round(grid_pos);
		v = sample_view(v_lit_cell, ray, grid, debug_mode == 1);
		v.albedo.a *= keep;
		normal_tree = v.normal_depth.rgb * 2.0 - 1.0;
	} else {
		bool parallax = v_cam_dist < PARALLAX_RANGE;
		View a = sample_view(c0, ray, grid, parallax);
		View b = sample_view(c1, ray, grid, parallax);
		View c = sample_view(c2, ray, grid, parallax);
		// A clearly dominant view keeps its own outline, otherwise thin parts fade in the average
		vec3 own = vec3(a.albedo.a, b.albedo.a, c.albedo.a) * smoothstep(vec3(0.42), vec3(0.78), vec3(w0, w1, w2));
		float alpha = max(a.albedo.a * w0 + b.albedo.a * w1 + c.albedo.a * w2, max(own.x, max(own.y, own.z)) * 0.85) * keep;

		vec3 w = vec3(w0 * a.albedo.a, w1 * b.albedo.a, w2 * c.albedo.a);
		w /= max(w.x + w.y + w.z, 1e-4);
		v.albedo = vec4(a.albedo.rgb * w.x + b.albedo.rgb * w.y + c.albedo.rgb * w.z, alpha);
		v.normal_depth = a.normal_depth * w.x + b.normal_depth * w.y + c.normal_depth * w.z;
		v.orm = a.orm * w.x + b.orm * w.y + c.orm * w.z;
		v.hit = a.hit * w.x + b.hit * w.y + c.hit * w.z;
		normal_tree = v.normal_depth.rgb * 2.0 - 1.0;
		// Shade from the heaviest view
		bool first = w0 >= w1 && w0 >= w2;
		bool second = !first && w1 >= w2;
		v_lit_cell = first ? c0 : (second ? c1 : c2);
		v.uv = first ? a.uv : (second ? b.uv : c.uv);
		v.normal_depth.a = first ? a.normal_depth.a : (second ? b.normal_depth.a : c.normal_depth.a);
	}
	if (v.albedo.a < alpha_cutoff) {
		discard;
	}
	v_lit_uv = v.uv;
	v_lit_depth = v.normal_depth.a;
	v_lit_leaf = v.orm.b;

	mat3 to_world = mat3(v_axis_x, v_axis_y, v_axis_z);
	vec3 n_world = normalize(to_world * normal_tree);
	NORMAL = normalize((VIEW_MATRIX * vec4(n_world, 0.0)).xyz);

	vec4 hit_view = VIEW_MATRIX * vec4(v_center + to_world * v.hit * v_radius, 1.0);
#ifdef IMPOSTOR_WRITES_DEPTH
	vec4 hit_clip = PROJECTION_MATRIX * hit_view;
	DEPTH = hit_clip.z / hit_clip.w;
#endif
	// Shadows are looked up where the bark or leaf really is, not on the flat quad
	LIGHT_VERTEX = hit_view.xyz;

	ALBEDO = v.albedo.rgb;
	AO = v.orm.r;
	AO_LIGHT_AFFECT = 0.4;
	ROUGHNESS = clamp(v.orm.g, 0.35, 0.96);
	SPECULAR = 0.2;

	if (debug_mode >= 2) {
		ALBEDO = vec3(0.0);
		SPECULAR = 0.0;
		ROUGHNESS = 1.0;
		if (debug_mode == 2) {
			EMISSION = vec3(w0, w1, w2);
		} else if (debug_mode == 3) {
			vec2 cell = round(grid_pos);
			EMISSION = vec3(hash12(cell + vec2(1.7, 9.2)), hash12(cell + vec2(8.3, 2.8)), hash12(cell + vec2(4.1, 6.5)));
		} else if (debug_mode == 4) {
			EMISSION = n_world * 0.5 + 0.5;
		} else if (debug_mode == 5) {
			EMISSION = vec3(1.0 - v.normal_depth.a);
		} else {
			EMISSION = v_visible < 0.98 ? vec3(1.0, 0.92, 0.12) : vec3(0.08, 0.82, 0.96);
		}
	}
}

// Shadow of the crown on itself: two steps from the baked surface towards the light.
float shade_from_depth(vec3 light_world) {
	float grid = float(max(grid_size, 4));
	vec3 dir = hemi_octa_decode(v_lit_cell / (grid - 1.0));
	vec3 right;
	vec3 up;
	compute_frame_basis(dir, right, up);
	vec3 light = vec3(dot(light_world, v_axis_x), dot(light_world, v_axis_y), dot(light_world, v_axis_z));
	vec3 march = vec3(dot(light, right), -dot(light, up), -dot(light, dir)) * 0.5;

	float shade = 0.0;
	for (int i = 0; i < 2; i++) {
		vec3 p = vec3(v_lit_uv, v_lit_depth) + march * (i == 0 ? 0.06 : 0.16);
		if (all(greaterThan(p.xy, vec2(0.01))) && all(lessThan(p.xy, vec2(0.99)))) {
			vec2 atlas = (v_lit_cell + p.xy) / grid;
			float solid = smoothstep(0.22, 0.60, textureLod(albedo_alpha_tex, atlas, 1.0).a);
			shade += 0.5 * solid * smoothstep(0.02, 0.08, p.z - textureLod(normal_depth_tex, atlas, 1.0).a);
		}
	}
	return 1.0 - 0.8 * shade;
}

void light() {
	if (debug_mode < 2) {
		float lit = ATTENUATION;
		float beyond = smoothstep(shadow_map_range * 0.8, shadow_map_range, v_cam_dist);
		if (beyond > 0.0 && LIGHT_IS_DIRECTIONAL) {
			float shade = 0.7; // average of a crown, for trees too small to resolve it
			if (v_cam_dist < 190.0) {
				vec3 light_world = (INV_VIEW_MATRIX * vec4(LIGHT, 0.0)).xyz;
				shade = mix(shade_from_depth(light_world), shade, smoothstep(150.0, 190.0, v_cam_dist));
			}
			lit *= mix(1.0, shade, beyond);
		}
		float facing_sun = clamp(dot(-LIGHT, VIEW), 0.0, 1.0);
		DIFFUSE_LIGHT += foliage_diffuse(dot(NORMAL, LIGHT), facing_sun, v_lit_leaf, sss_color.rgb, sss_strength) * lit * LIGHT_COLOR / PI;
		SPECULAR_LIGHT += vec3(foliage_specular(NORMAL, LIGHT, VIEW)) * lit * LIGHT_COLOR / PI;
	}
}
