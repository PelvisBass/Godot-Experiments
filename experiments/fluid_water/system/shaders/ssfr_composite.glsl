#[compute]
#version 450

// Pass 4 of Narrow-Range SSFR: rebuilds view-space normals from the smoothed depth and shades the
// airborne water. Clear water refracts and absorbs; the air it has dragged in scatters light, so the
// optical depth of that air decides how white it is. Light comes from the scene's sun and sky colours.
// Shadows on the spray are not available here.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(rgba32f, set = 0, binding = 0) uniform readonly image2D ssfr_smooth;  // (lin_z, thick, foam, valid)
layout(set = 0, binding = 1) uniform sampler2D scene_color_copy;
layout(rgba16f, set = 0, binding = 2) uniform restrict writeonly image2D dst_scene_color;

layout(std140, set = 0, binding = 3) uniform CompositeUBO {
	mat4 view_mat;
	mat4 proj_mat;
	ivec4 sizes;            // xy = full_size, zw = half_size
	vec4 sun_dir;         // toward the sun, world space
	vec4 sun_color;       // linear, times energy
	vec4 absorption_refr; // 1/m; w = refraction strength
	vec4 scatter_color;   // linear
	vec4 sky_horizon;     // linear radiance; w = proj_y_sign
	vec4 sky_zenith;      // linear radiance; w = optical depth of 1 m of fully aerated water
} u;

vec3 view_pos_from_uv(vec2 uv, float lin_z) {
	float fx = abs(u.proj_mat[0][0]);
	float fy = abs(u.proj_mat[1][1]);
	float vx = (uv.x * 2.0 - 1.0) * lin_z / max(fx, 1e-4);
	float vy = (1.0 - uv.y * 2.0) * lin_z / max(fy, 1e-4);
	return vec3(vx, vy, -lin_z);
}

vec4 sample_ssfr_smooth(vec2 uv) {
	vec2 hf = uv * vec2(u.sizes.zw) - 0.5;
	ivec2 b = ivec2(floor(hf));
	vec2 f = clamp(hf - vec2(b), vec2(0.0), vec2(1.0));

	vec4 c00 = imageLoad(ssfr_smooth, clamp(b + ivec2(0, 0), ivec2(0), u.sizes.zw - ivec2(1)));
	vec4 c10 = imageLoad(ssfr_smooth, clamp(b + ivec2(1, 0), ivec2(0), u.sizes.zw - ivec2(1)));
	vec4 c01 = imageLoad(ssfr_smooth, clamp(b + ivec2(0, 1), ivec2(0), u.sizes.zw - ivec2(1)));
	vec4 c11 = imageLoad(ssfr_smooth, clamp(b + ivec2(1, 1), ivec2(0), u.sizes.zw - ivec2(1)));

	// Depth-aware bilinear interpolation so fluid edges stay crisp without haloing
	float w00 = (1.0 - f.x) * (1.0 - f.y) * c00.w;
	float w10 = f.x * (1.0 - f.y) * c10.w;
	float w01 = (1.0 - f.x) * f.y * c01.w;
	float w11 = f.x * f.y * c11.w;
	float wsum = w00 + w10 + w01 + w11;
	if (wsum < 0.05) {
		return vec4(1000.0, 0.0, 0.0, 0.0);
	}
	vec3 val = (c00.xyz * w00 + c10.xyz * w10 + c01.xyz * w01 + c11.xyz * w11) / wsum;
	return vec4(val, wsum);
}

void main() {
	ivec2 id = ivec2(gl_GlobalInvocationID.xy);
	if (id.x >= u.sizes.x || id.y >= u.sizes.y) {
		return;
	}

	vec2 uv = (vec2(id) + 0.5) / vec2(u.sizes.xy);
	vec4 s = sample_ssfr_smooth(uv);
	if (s.w < 0.15) {
		return; // Untouched scene pixel
	}

	float z_c = s.x;
	float thick = max(s.y, 0.0);
	float foam_acc = max(s.z, 0.0);
	float coverage = smoothstep(0.15, 0.65, s.w);

	// Reconstruct smooth 3D view-space normal using minimum-difference edge derivatives
	vec2 texel = 1.0 / vec2(u.sizes.zw);
	vec4 sL = sample_ssfr_smooth(uv - vec2(texel.x, 0.0));
	vec4 sR = sample_ssfr_smooth(uv + vec2(texel.x, 0.0));
	vec4 sU = sample_ssfr_smooth(uv - vec2(0.0, texel.y));
	vec4 sD = sample_ssfr_smooth(uv + vec2(0.0, texel.y));

	vec3 pC = view_pos_from_uv(uv, z_c);
	vec3 ddx = vec3(texel.x * z_c, 0.0, 0.0);
	if (sR.w > 0.3 && sL.w > 0.3) {
		vec3 pR = view_pos_from_uv(uv + vec2(texel.x, 0.0), sR.x);
		vec3 pL = view_pos_from_uv(uv - vec2(texel.x, 0.0), sL.x);
		vec3 dR = pR - pC;
		vec3 dL = pC - pL;
		ddx = (abs(dR.z) < abs(dL.z)) ? dR : dL;
	} else if (sR.w > 0.3) {
		ddx = view_pos_from_uv(uv + vec2(texel.x, 0.0), sR.x) - pC;
	} else if (sL.w > 0.3) {
		ddx = pC - view_pos_from_uv(uv - vec2(texel.x, 0.0), sL.x);
	}

	vec3 ddy = vec3(0.0, -texel.y * z_c, 0.0);
	if (sD.w > 0.3 && sU.w > 0.3) {
		vec3 pD = view_pos_from_uv(uv + vec2(0.0, texel.y), sD.x);
		vec3 pU = view_pos_from_uv(uv - vec2(0.0, texel.y), sU.x);
		vec3 dD = pD - pC;
		vec3 dU = pC - pU;
		ddy = (abs(dD.z) < abs(dU.z)) ? dD : dU;
	} else if (sD.w > 0.3) {
		ddy = view_pos_from_uv(uv + vec2(0.0, texel.y), sD.x) - pC;
	} else if (sU.w > 0.3) {
		ddy = pC - view_pos_from_uv(uv - vec2(0.0, texel.y), sU.x);
	}

	vec3 n_view = normalize(cross(ddy, ddx));
	vec3 view_dir = normalize(-pC);
	if (dot(n_view, view_dir) < 0.0) {
		n_view = -n_view;
	}

	// Refract background scene color through the 3D liquid sheet
	vec2 refr_uv = clamp(uv + n_view.xy * u.absorption_refr.w * clamp(thick * 2.0, 0.02, 0.5), vec2(0.002), vec2(0.998));
	vec3 bg_refr = texture(scene_color_copy, refr_uv).rgb;
	vec3 bg_orig = texture(scene_color_copy, uv).rgb;

	vec3 transmittance = exp(-u.absorption_refr.xyz * min(thick, 1.5));
	vec3 sun_v = normalize(mat3(u.view_mat) * u.sun_dir.xyz);
	vec3 up_v = normalize(mat3(u.view_mat) * vec3(0.0, 1.0, 0.0));
	float ndotv = clamp(dot(n_view, view_dir), 0.0, 1.0);
	float fresnel = 0.02 + 0.98 * pow(1.0 - ndotv, 5.0);

	vec3 refl_v = reflect(-view_dir, n_view);
	float refl_up = dot(refl_v, up_v);
	vec3 sky_refl = mix(u.sky_horizon.rgb, u.sky_zenith.rgb, pow(clamp(refl_up, 0.0, 1.0), 0.6));
	sky_refl *= mix(0.25, 1.0, smoothstep(-0.4, 0.05, refl_up)); // below the horizon: dimmer ground

	vec3 ambient = mix(u.sky_horizon.rgb, u.sky_zenith.rgb, 0.4) * (0.7 + 0.3 * dot(n_view, up_v));
	vec3 half_v = normalize(sun_v + view_dir);
	float gloss = pow(clamp(dot(n_view, half_v), 0.0, 1.0), 220.0) * 18.0 * step(0.0, dot(n_view, sun_v));

	vec3 clear_water = bg_refr * transmittance * (1.0 - fresnel);
	clear_water += u.scatter_color.rgb * (1.0 - transmittance) * (u.sun_color.rgb + ambient);
	clear_water += sky_refl * fresnel + u.sun_color.rgb * gloss * (0.02 + fresnel);

	// White water: many bubbles and drops, so light wraps round it and some comes through from behind.
	float white = 1.0 - exp(-foam_acc * u.sky_zenith.w);
	vec3 n_soft = normalize(n_view + 0.9 * view_dir); // light diffuses through the clump, softening its shape
	float front_lit = clamp((dot(n_soft, sun_v) + 0.6) / 2.56, 0.0, 1.0);
	float back_lit = pow(clamp(dot(-view_dir, sun_v), 0.0, 1.0), 4.0) * exp(-foam_acc * 30.0) * 0.5;
	vec3 white_water = 0.86 * (u.sun_color.rgb * (front_lit + back_lit) + ambient);

	vec3 final_col = mix(clear_water, white_water, white);
	float alpha = coverage * (1.0 - exp(-thick * 160.0));
	imageStore(dst_scene_color, id, vec4(mix(bg_orig, final_col, alpha), 1.0));
}
