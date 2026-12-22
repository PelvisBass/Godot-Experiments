#[compute]
#version 450

// Full-resolution composite: depth-aware upsample of the accumulated clouds, cloud shadows on
// opaque geometry, clouds over the scene, optional stylized ink outline.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

#include "cloud_params.glslinc"

layout(set = 0, binding = 4) uniform sampler2D scene_depth;
layout(set = 0, binding = 5) uniform sampler2D clouds;     // accumulated, trace resolution
layout(set = 0, binding = 6) uniform sampler2D cloud_depth; // r cloud dist, g scene dist
layout(set = 0, binding = 7) uniform sampler2D shadow_tex;
layout(rgba16f, set = 0, binding = 8) uniform image2D scene_color;

vec4 upsample(ivec2 px, float scene_dist) {
	vec2 tpos = (vec2(px) + 0.5) * (vec2(P.sizes.zw) / vec2(P.sizes.xy)) - 0.5;
	ivec2 b = ivec2(floor(tpos));
	vec2 f = tpos - vec2(b);
	ivec2 tsz = P.sizes.zw;
	vec4 acc = vec4(0.0);
	float wsum = 0.0;
	float lsd = log(max(scene_dist, 0.05));
	for (int y = 0; y <= 1; y++) {
		for (int x = 0; x <= 1; x++) {
			ivec2 c = clamp(b + ivec2(x, y), ivec2(0), tsz - 1);
			float bw = (x == 1 ? f.x : 1.0 - f.x) * (y == 1 ? f.y : 1.0 - f.y);
			float sd = texelFetch(cloud_depth, c, 0).g;
			// Joint-bilateral weight on scene depth so clouds do not bleed over silhouettes.
			float dw = exp(-abs(log(max(sd, 0.05)) - lsd) * 6.0);
			float w = bw * dw + 1e-4 * bw;
			acc += texelFetch(clouds, c, 0) * w;
			wsum += w;
		}
	}
	return acc / max(wsum, 1e-6);
}

void main() {
	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
	if (px.x >= P.sizes.x || px.y >= P.sizes.y) {
		return;
	}
	vec2 uv = (vec2(px) + 0.5) / vec2(P.sizes.xy);
	float raw = texelFetch(scene_depth, px, 0).r;
	vec4 vp = P.inv_proj * vec4(uv * 2.0 - 1.0, raw, 1.0);
	vp.xyz /= vp.w;
	bool is_sky = raw <= 1e-7;
	float scene_dist = is_sky ? 1e7 : length(vp.xyz);

	vec4 col = imageLoad(scene_color, px);

	// Cloud shadows on geometry below the cloud base.
	if (!is_sky && P.shadow_map.w > 0.0) {
		vec3 wp = (P.cam_to_world * vec4(vp.xyz, 1.0)).xyz;
		vec3 L = normalize(P.sun_dir.xyz);
		float h = wp.y - P.layer.z;
		if (L.y > 0.02 && h < P.layer.x) {
			vec2 base_xz = wp.xz + L.xz * ((P.layer.x - h) / L.y);
			vec2 suv = (base_xz - P.shadow_map.xy) / P.shadow_map.z;
			if (all(greaterThan(suv, vec2(0.0))) && all(lessThan(suv, vec2(1.0)))) {
				float ts = textureLod(shadow_tex, suv, 0.0).r;
				// Fade out with sun height (low sun: long, soft, mostly scattered light).
				float k = P.shadow_map.w * smoothstep(0.02, 0.25, L.y);
				// Fade out toward the map border so its square footprint never shows.
				float e = min(min(suv.x, 1.0 - suv.x), min(suv.y, 1.0 - suv.y));
				k *= smoothstep(0.0, 0.15, e);
				col.rgb *= mix(1.0, ts, k);
			}
		}
	}

	vec4 c = upsample(px, scene_dist);
	if (P.frame.w != 0 && (P.frame.w < 4 || P.frame.w == 6)) {
		imageStore(scene_color, px, vec4(c.rgb, 1.0));
		return;
	}
	vec3 outc = col.rgb * c.a + c.rgb;

	// Stylized ink outline on cloud silhouettes (alpha gradient of the upsampled clouds).
	if (P.outline.w > 0.001) {
		float a0 = 1.0 - c.a;
		float ax = 1.0 - upsample(px + ivec2(2, 0), scene_dist).a;
		float ay = 1.0 - upsample(px + ivec2(0, 2), scene_dist).a;
		float g = length(vec2(ax - a0, ay - a0));
		float edge = smoothstep(0.06, 0.22, g) * smoothstep(0.02, 0.2, max(a0, max(ax, ay)));
		outc = mix(outc, P.outline.rgb, edge * P.outline.w);
	}
	imageStore(scene_color, px, vec4(outc, col.a));
}
