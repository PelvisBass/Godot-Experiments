shader_type spatial;
render_mode blend_mix, depth_draw_always, cull_disabled;

// Water surface of the shallow-water simulation
// - Uses pre-water opaque depth/color snapshots from FluidSceneCaptureEffect (POST_OPAQUE)
//   so hardware depth_draw_always provides exact wave-over-wave self-occlusion without
//   polluting seabed depth reconstruction.
// - Uses C2-continuous cubic B-spline derivative filtering on the heightfield to
//   eliminate bilinear texel-grid normal creases at every camera zoom.

#include "water_common.gdshaderinc"

uniform sampler2D render_state_tex : filter_linear, repeat_disable; // (eta, h, u, v)
uniform sampler2D aux_state_tex : filter_linear, repeat_disable;    // (foam, speed, bed, wet)
uniform sampler2D opaque_depth_tex : filter_nearest, repeat_disable;
uniform sampler2D opaque_color_tex : filter_linear, repeat_disable;

uniform vec2 domain_size = vec2(8.0, 8.0);
uniform ivec2 grid_size = ivec2(256, 256);

uniform vec3 absorption_rgb = vec3(0.55, 0.16, 0.075);
uniform vec3 scatter_color : source_color = vec3(0.015, 0.085, 0.125);
uniform vec3 foam_color : source_color = vec3(0.92, 0.95, 0.97);
uniform float refraction_strength = 0.055;
uniform float micro_ripple_strength = 0.018;
// Wind over the water (m/s, XZ), fed from the shared wind provider by FluidWaterDomain.
uniform vec2 wind_xz = vec2(0.0);
uniform float wind_ripple_strength = 0.06;
uniform float foam_threshold = 0.06;
uniform float foam_scale = 5.5; // raft cells per metre
uniform float stylized_mode = 0.0;
// 1 when an open ocean continues beyond the domain: its short waves fade in towards the edges and the bed
// fades out, so neither ends in a line.
uniform float open_ocean = 0.0;
uniform float seam_width = 9.0;
uniform int debug_mode = 0;

varying vec2 v_grid_uv;
varying float v_depth_h;
varying float v_eta;

// Cubic B-spline basis value & first derivative for C2-smooth heightfield gradients
vec4 bspline_w(float f) {
	float f2 = f * f;
	float f3 = f2 * f;
	return vec4(
		(1.0 - 3.0 * f + 3.0 * f2 - f3) / 6.0,
		(4.0 - 6.0 * f2 + 3.0 * f3) / 6.0,
		(1.0 + 3.0 * f + 3.0 * f2 - 3.0 * f3) / 6.0,
		f3 / 6.0
	);
}

vec4 bspline_dw(float f) {
	float f2 = f * f;
	return vec4(
		(-3.0 + 6.0 * f - 3.0 * f2) / 6.0,
		(-12.0 * f + 9.0 * f2) / 6.0,
		(3.0 + 6.0 * f - 9.0 * f2) / 6.0,
		(3.0 * f2) / 6.0
	);
}

// Reconstruct C2-continuous surface normal from render_state_tex.r (eta)
vec3 sample_bicubic_normal(vec2 uv) {
	vec2 tex_size = vec2(grid_size);
	vec2 pos = uv * tex_size - 0.5;
	ivec2 base = ivec2(floor(pos));
	vec2 frac = pos - vec2(base);

	vec4 wx = bspline_w(frac.x);
	vec4 dwx = bspline_dw(frac.x);
	vec4 wy = bspline_w(frac.y);
	vec4 dwy = bspline_dw(frac.y);

	float dh_dx = 0.0;
	float dh_dz = 0.0;

	for (int j = 0; j < 4; j++) {
		int iy = clamp(base.y + j - 1, 0, grid_size.y - 1);
		float row_val = 0.0;
		float row_dx = 0.0;
		for (int i = 0; i < 4; i++) {
			int ix = clamp(base.x + i - 1, 0, grid_size.x - 1);
			float eta_ij = texelFetch(render_state_tex, ivec2(ix, iy), 0).r;
			row_val += eta_ij * wx[i];
			row_dx += eta_ij * dwx[i];
		}
		dh_dx += row_dx * wy[j];
		dh_dz += row_val * dwy[j];
	}

	vec2 cell_size = domain_size / tex_size;
	dh_dx /= cell_size.x;
	dh_dz /= cell_size.y;
	return normalize(vec3(-dh_dx, 1.0, -dh_dz));
}

// Carries surface detail along with the flow. Two copies, each reset before it stretches too far, fade
// into each other. x, y = seconds each copy has been carried, z = weight of the second.
vec3 flow_phase(float period, float offset) {
	float t = TIME / period + offset;
	return vec3((fract(t) - 0.5) * period, (fract(t + 0.5) - 0.5) * period, abs(2.0 * fract(t) - 1.0));
}

float ripple_height(vec2 p) {
	return vnoise(p * 9.0) * 0.65 + vnoise(p * 17.0 + 5.3) * 0.35;
}

float linearize_depth(float raw_depth, vec2 screen_uv, mat4 inv_proj) {
	vec3 ndc = vec3(screen_uv * 2.0 - 1.0, raw_depth);
	vec4 view_pos = inv_proj * vec4(ndc, 1.0);
	return -view_pos.z / max(view_pos.w, 1e-6);
}

void vertex() {
	// UV maps [0, 1] cleanly across the simulation domain
	v_grid_uv = UV;
	vec4 state = textureLod(render_state_tex, UV, 0.0);
	v_eta = state.r;
	v_depth_h = state.g;
	VERTEX.y = state.r;
}

void fragment() {
	vec4 state = texture(render_state_tex, v_grid_uv);
	vec4 aux = texture(aux_state_tex, v_grid_uv);
	float h = state.g;
	vec2 vel = state.ba;
	float foam_raw = aux.r;
	float speed = aux.g;
	float bed_y = aux.b;
	float wet_mask = aux.a;

	if (debug_mode == 0 && wet_mask < 0.05) {
		discard;
	}

	// Smooth C2 surface normal from SWE heightfield
	vec3 n_world = sample_bicubic_normal(v_grid_uv);

	// Tiny velocity-weighted capillary detail so moving water catches realistic glints
	// while still water (lake-at-rest) remains a dead-smooth mirror
	float motion_w = smoothstep(0.04, 0.45, speed);
	if (motion_w > 0.001 && micro_ripple_strength > 0.0) {
		vec2 wp = v_grid_uv * domain_size;
		vec3 ph = flow_phase(1.1, 0.0);
		vec2 grad = vec2(0.0);
		for (int k = 0; k < 2; k++) {
			vec2 q = wp - vel * (k == 0 ? ph.x : ph.y) + float(k) * 13.7;
			const float e = 0.004;
			float n0 = ripple_height(q);
			grad += vec2(ripple_height(q + vec2(e, 0.0)) - n0, ripple_height(q + vec2(0.0, e)) - n0)
				/ (e * 13.0) * (k == 0 ? 1.0 - ph.z : ph.z);
		}
		n_world = normalize(n_world + vec3(-grad.x, 0.0, -grad.y) * (micro_ripple_strength * motion_w));
	}

	// Wind-driven capillary ripples ("cat's paws"): crests run across the wind and drift downwind,
	// in patches that follow gusts. Appear from ~1 m/s, saturate near 9 m/s. Shoals stay calmer.
	float wind_spd = length(wind_xz);
	if (wind_spd > 0.3 && wind_ripple_strength > 0.0) {
		vec2 wdir = wind_xz / wind_spd;
		vec2 wperp = vec2(-wdir.y, wdir.x);
		vec2 wp = v_grid_uv * domain_size;
		vec2 local = vec2(dot(wp, wdir), dot(wp, wperp));
		float drift = TIME * (0.23 + 0.035 * wind_spd);
		// Patchiness advects at roughly the wind speed (gust footprints racing across the surface).
		float patch = smoothstep(0.25, 0.75, vnoise(vec2(local.x - TIME * wind_spd * 0.6, local.y) * 0.35));
		float amp = wind_ripple_strength * smoothstep(0.8, 9.0, wind_spd) * mix(0.35, 1.0, patch)
			* smoothstep(0.01, 0.12, h);
		vec2 q1 = vec2((local.x - drift) * 14.0, local.y * 3.5);
		vec2 q2 = vec2((local.x - drift * 1.3) * 23.0 + 3.1, local.y * 6.0 - 1.7);
		float e = 0.04;
		float r0 = vnoise(q1) * 0.6 + vnoise(q2) * 0.4;
		float rx = vnoise(q1 + vec2(e, 0.0)) * 0.6 + vnoise(q2 + vec2(e * 1.64, 0.0)) * 0.4;
		float ry = vnoise(q1 + vec2(0.0, e)) * 0.6 + vnoise(q2 + vec2(0.0, e * 1.71)) * 0.4;
		vec2 g_local = vec2((rx - r0) * 14.0, (ry - r0) * 3.5) / e;
		vec2 g_world = wdir * g_local.x + wperp * g_local.y;
		n_world = normalize(n_world + vec3(-g_world.x, 0.0, -g_world.y) * amp * 0.06);
	}

	float near_edge = 0.0;
	float lost_slope = 0.0;
	if (open_ocean > 0.5) {
		vec2 to_edge = (0.5 - abs(v_grid_uv - 0.5)) * domain_size;
		near_edge = 1.0 - smoothstep(0.0, seam_width, min(to_edge.x, to_edge.y));
		near_edge *= smoothstep(0.1, 0.8, h);
		if (near_edge > 0.001) {
			vec2 world_xz = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xz;
			float fold;
			// The simulation carries the long waves itself.
			vec2 slope = ocean_slope(world_xz, dFdx(world_xz), dFdy(world_xz), 14.0, lost_slope, fold);
			n_world = normalize(n_world + vec3(-slope.x, 0.0, -slope.y) * near_edge);
			lost_slope *= near_edge;
			n_world = lean_to_viewer(n_world, (INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz, lost_slope);
		}
	}

	// Debug diagnostic views
	if (debug_mode != 0) {
		ROUGHNESS = 0.85;
		METALLIC = 0.0;
		ALPHA = 1.0;
		if (debug_mode == 1) {
			// Water depth h heatmap (black = dry, cyan = shallow, deep blue = deep)
			float t = clamp(h / 0.85, 0.0, 1.0);
			vec3 c = (h < 0.001) ? vec3(0.08, 0.06, 0.05) : mix(vec3(0.1, 0.85, 0.85), vec3(0.04, 0.16, 0.72), t);
			ALBEDO = c;
			EMISSION = c * 0.35;
		} else if (debug_mode == 2) {
			// Velocity vector encoding (RG = direction, B = speed)
			vec3 c = vec3(vel.x * 0.5 + 0.5, vel.y * 0.5 + 0.5, clamp(speed * 0.5, 0.0, 1.0));
			if (h < 0.001) {
				c = vec3(0.05);
			}
			ALBEDO = c;
			EMISSION = c * 0.35;
		} else if (debug_mode == 3) {
			// World-space surface normals (reveals any grid creases immediately!)
			vec3 c = n_world * 0.5 + 0.5;
			ALBEDO = c;
			EMISSION = c * 0.35;
		} else if (debug_mode == 4) {
			// Pre-water opaque depth reconstruction check
			float raw_d = texture(opaque_depth_tex, SCREEN_UV).r;
			float bg_z = linearize_depth(raw_d, SCREEN_UV, INV_PROJECTION_MATRIX);
			float self_z = -VERTEX.z;
			float thick = max(0.0, bg_z - self_z);
			vec3 c = vec3(clamp(thick / 1.5, 0.0, 1.0), clamp(thick / 0.4, 0.0, 1.0) * 0.6, 0.15);
			ALBEDO = c;
			EMISSION = c * 0.4;
		} else if (debug_mode == 5) {
			// Rasterized Bed elevation B(x, z)
			float t = clamp(bed_y / 1.45, 0.0, 1.0);
			vec3 c = vec3(t, 0.25 + 0.55 * (1.0 - abs(t - 0.5) * 2.0), 1.0 - t);
			ALBEDO = c;
			EMISSION = c * 0.35;
		}
	} else {
		// Transform world normal cleanly into view space for Godot PBR + refraction
		vec3 n_view = normalize((VIEW_MATRIX * vec4(n_world, 0.0)).xyz);

		// ---------- UNDERSIDE SURFACE (SNELL'S WINDOW & TOTAL INTERNAL REFLECTION) ----------
		if (!FRONT_FACING) {
			vec3 n_under = -n_view;
			NORMAL = n_under;
			float ndotv_u = clamp(dot(n_under, VIEW), 0.0, 1.0);
			// Snell's critical angle for water -> air (n = 1.333): cos(48.6 deg) ~= 0.661
			float snell_window = smoothstep(0.58, 0.74, ndotv_u);
			vec2 refr_u = clamp(SCREEN_UV + n_under.xy * 0.06, vec2(0.002), vec2(0.998));
			vec3 above_col = texture(opaque_color_tex, refr_u).rgb;
			vec3 tir_col = vec3(0.02, 0.14, 0.19) * (0.6 + 0.4 * ndotv_u);
			ALBEDO = mix(tir_col, vec3(0.18, 0.48, 0.62), snell_window * 0.35);
			EMISSION = mix(tir_col * 0.85, above_col * vec3(0.82, 0.96, 1.0), snell_window);
			ROUGHNESS = 0.06;
			METALLIC = 0.0;
			SPECULAR = 0.65;
			ALPHA = 1.0;
		} else {
			NORMAL = n_view;

			// Pre-water opaque depth & color from FluidSceneCaptureEffect (POST_OPAQUE)
			float water_view_z = -VERTEX.z;
			float base_raw_d = texture(opaque_depth_tex, SCREEN_UV).r;
			float base_bg_z = linearize_depth(base_raw_d, SCREEN_UV, INV_PROJECTION_MATRIX);
			float base_thickness = max(0.0, base_bg_z - water_view_z);

			// Physically grounded Snell's law screen-space refraction (IOR 1.333 => 1 - 1/1.333 = 0.25 apparent shift)
			// Smooth depth guard blends seamlessly around floating buoys & piers with zero halo cutouts.
			vec3 refr_dir = refract(-VIEW, n_view, 0.75);
			float refr_dist = min(base_thickness, 0.85) * (refraction_strength * 5.8);
			vec3 refr_view_pt = VERTEX + refr_dir * refr_dist;
			vec4 refr_clip = PROJECTION_MATRIX * vec4(refr_view_pt, 1.0);
			vec2 proj_uv = (refr_clip.xy / max(refr_clip.w, 1e-5)) * 0.5 + 0.5;

			// Softly taper offset near viewport edges to prevent screen-border clamping artifacts
			vec2 edge_fade_v = smoothstep(vec2(0.0), vec2(0.055), min(SCREEN_UV, vec2(1.0) - SCREEN_UV));
			float edge_fade = edge_fade_v.x * edge_fade_v.y;
			vec2 refr_uv = clamp(mix(SCREEN_UV, proj_uv, edge_fade), vec2(0.002), vec2(0.998));

			float refr_raw_d = texture(opaque_depth_tex, refr_uv).r;
			float refr_bg_z = linearize_depth(refr_raw_d, refr_uv, INV_PROJECTION_MATRIX);
			float refr_thickness = refr_bg_z - water_view_z;

			// Smooth guard: if refracted ray nears an above-water obstacle/pier/buoy, blend cleanly back to SCREEN_UV
			float refr_valid = smoothstep(0.002, 0.075, refr_thickness);
			vec2 final_uv = mix(SCREEN_UV, refr_uv, refr_valid);
			float path_len = mix(base_thickness, max(0.0, refr_thickness), refr_valid);

			path_len += 90.0 * near_edge * near_edge;
			vec3 bg_color = texture(opaque_color_tex, final_uv).rgb;

			// Physical Beer-Lambert exponential light attenuation through water column
			vec3 transmittance = exp(-absorption_rgb * path_len);

			// Schlick Fresnel (F0 = 0.02 for air-water interface, IOR = 1.333)
			float ndotv = clamp(dot(n_view, VIEW), 0.0, 1.0);
			float fresnel = 0.02 + 0.98 * pow(1.0 - ndotv, 5.0);

			// Foam breaks up as it thins: a full sheet, then a net of rafts, then threads.
			vec2 foam_pos = v_grid_uv * domain_size;
			vec3 fp = flow_phase(1.7, 0.31);
			float cells = mix(foam_cells((foam_pos - vel * fp.x) * foam_scale),
				foam_cells((foam_pos - vel * fp.y) * foam_scale + 41.0), fp.z);
			float amount = 1.0 - exp(-max(foam_raw - foam_threshold, 0.0) * 1.6);
			float foam_mask = smoothstep(1.0 - amount, 1.35 - amount, cells) * mix(0.75, 0.95, amount);
			foam_mask *= smoothstep(0.004, 0.03, h);

			// Optional Stylized Cel/NPR Mode (driven by the exact same physical SWE simulation!)
			if (stylized_mode > 0.5) {
				float depth_band = floor(clamp(path_len / 2.2, 0.0, 0.99) * 4.0) / 3.0;
				vec3 cel_shallow = vec3(0.18, 0.78, 0.86);
				vec3 cel_deep = vec3(0.04, 0.28, 0.56);
				vec3 cel_col = mix(cel_shallow, cel_deep, depth_band);
				float cel_foam = step(0.28, foam_mask + smoothstep(0.16, 0.02, path_len) * 0.32);
				float cel_spec = step(0.88, 1.0 - ndotv);
				ALBEDO = mix(cel_col, vec3(0.98, 0.99, 1.0), clamp(cel_foam + cel_spec * 0.35, 0.0, 1.0));
				EMISSION = bg_color * (1.0 - depth_band * 0.72) * (1.0 - cel_foam) * 0.45 + cel_col * 0.22;
				ROUGHNESS = mix(0.12, 0.85, cel_foam);
				METALLIC = 0.0;
				SPECULAR = 0.5;
				ALPHA = smoothstep(0.0, 0.012, max(base_thickness, h));
			} else {
				// Refracted underwater scene passes directly via EMISSION (already lit in opaque pass)
				// while ALBEDO + ROUGHNESS receive Godot's native PBR specular, sky IBL, and shadows.
				vec3 transmitted = bg_color * transmittance;
				vec3 vol_scatter = scatter_color * (1.0 - transmittance);

				// Smooth shore edge feathering over the thinnest 8mm of true optical path depth
				float shore_alpha = smoothstep(0.0, 0.015, max(base_thickness, h));

				ALBEDO = mix(vol_scatter * 1.15, foam_color, foam_mask);
				EMISSION = transmitted * (1.0 - fresnel) * (1.0 - foam_mask);
				ROUGHNESS = mix(clamp(pow(0.000001 + 0.0011 * near_edge + lost_slope, 0.25), 0.032, 0.30), 0.62, foam_mask);
				METALLIC = 0.0;
				SPECULAR = 0.255; // F0 = 0.02
				ALPHA = shore_alpha;
			}
		}
	}
}
