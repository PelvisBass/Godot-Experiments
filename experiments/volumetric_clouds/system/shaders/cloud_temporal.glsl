#[compute]
#version 450

// Temporal accumulation at trace resolution.
// Reprojects the history with this frame's transmittance-weighted cloud depth, clamps it to the
// current 3x3 neighbourhood (rejects stale clouds after fast camera moves or flying through), and
// blends. Together with the rotating 2x2 trace jitter this resolves a quarter-res trace.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

#include "cloud_params.glslinc"

layout(set = 0, binding = 4) uniform sampler2D cur_cloud;
layout(set = 0, binding = 5) uniform sampler2D cur_depth;
layout(set = 0, binding = 6) uniform sampler2D history;
layout(rgba16f, set = 0, binding = 7) uniform writeonly image2D out_history;

void main() {
	ivec2 id = ivec2(gl_GlobalInvocationID.xy);
	ivec2 tsz = P.sizes.zw;
	if (id.x >= tsz.x || id.y >= tsz.y) {
		return;
	}
	vec4 cur = texelFetch(cur_cloud, id, 0);
	// Variable-rate texels skipped by the trace (alpha -1) take the sample of the texel of their
	// 2x2 block that was traced this frame, and its cloud depth for reprojection.
	ivec2 src = id;
	if (cur.a < 0.0) {
		ivec2 phase = ivec2(P.frame.x & 1, (P.frame.x >> 1) & 1);
		src = min((id & ~1) + phase, tsz - 1);
		cur = texelFetch(cur_cloud, src, 0);
		if (cur.a < 0.0) {
			cur = vec4(0.0, 0.0, 0.0, 1.0); // should not happen; keep the clamp box sane
		}
	}
	if (P.jitter.w > 0.5) {
		imageStore(out_history, id, cur);
		return;
	}

	vec4 mn = cur, mx = cur;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			if (x == 0 && y == 0) {
				continue;
			}
			vec4 n = texelFetch(cur_cloud, clamp(id + ivec2(x, y), ivec2(0), tsz - 1), 0);
			if (n.a < 0.0) {
				continue; // skipped this frame
			}
			mn = min(mn, n);
			mx = max(mx, n);
		}
	}

	// Reproject the centre of this trace texel using its cloud depth.
	vec2 uv = (vec2(id) + 0.5) / vec2(tsz);
	vec4 vn = P.inv_proj * vec4(uv * 2.0 - 1.0, 1.0, 1.0);
	vec3 dir = normalize((P.cam_to_world * vec4(normalize(vn.xyz / vn.w), 0.0)).xyz);
	float d = texelFetch(cur_depth, src, 0).r;
	d = min(d, 2e6);
	vec4 prev_clip = P.prev_world_to_clip * vec4(P.cam_pos.xyz + dir * d, 1.0);
	float blend = P.jitter.z;
	vec4 hist = cur;
	if (prev_clip.w > 1e-4) {
		vec2 prev_uv = (prev_clip.xy / prev_clip.w) * 0.5 + 0.5;
		if (all(greaterThanEqual(prev_uv, vec2(0.0))) && all(lessThanEqual(prev_uv, vec2(1.0)))) {
			hist = textureLod(history, prev_uv, 0.0);
			// Widen the box slightly: the jittered quarter-res samples are noisy by design.
			vec4 pad = (mx - mn) * 0.25;
			hist = clamp(hist, mn - pad, mx + pad);
		} else {
			blend = 1.0;
		}
	} else {
		blend = 1.0;
	}
	imageStore(out_history, id, mix(hist, cur, blend));
}
