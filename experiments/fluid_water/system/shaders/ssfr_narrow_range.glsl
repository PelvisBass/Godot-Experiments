#[compute]
#version 450

// Pass 3 of Narrow-Range SSFR (Truong & Yuksel, ACM I3D 2018):
// Separable 1D narrow-range edge-preserving depth filter (H pass then V pass).
// Smooths overlapping ellipsoids into a silky continuous liquid surface while
// preserving sharp silhouettes around waterfalls, curling wave lips, and rocks.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(std430, set = 0, binding = 0) readonly buffer DepthBufIn { uint depth_uint[]; };
layout(std430, set = 0, binding = 1) readonly buffer ThickBufIn { uint thick_uint[]; };
layout(std430, set = 0, binding = 2) readonly buffer FoamBufIn  { uint foam_uint[];  };

layout(rgba32f, set = 0, binding = 3) uniform readonly image2D ping_in;   // used on pass 1 (V)
layout(rgba32f, set = 0, binding = 4) uniform writeonly image2D ping_out; // (lin_z, thick, foam, valid)

layout(push_constant, std430) uniform Params {
	ivec2 half_size;
	ivec2 dir;          // (1,0) on pass 0 (reads atomic bufs); (0,1) on pass 1 (reads ping_in)
	int pass_idx;
	int max_radius;     // pixels
	float depth_thresh; // metres
	float radius_scale; // filter radius in pixels at 1 m; shrinks with distance
} p;

vec4 fetch_pixel(ivec2 c) {
	c = clamp(c, ivec2(0), p.half_size - ivec2(1));
	if (p.pass_idx == 0) {
		int idx = c.y * p.half_size.x + c.x;
		uint du = depth_uint[idx];
		if (du == 0x7F7FFFFFu) {
			return vec4(1000.0, 0.0, 0.0, 0.0);
		}
		float z = uintBitsToFloat(du);
		float thick = float(thick_uint[idx]) / 65536.0;
		float foam = float(foam_uint[idx]) / 65536.0;
		return vec4(z, thick, foam, 1.0);
	} else {
		return imageLoad(ping_in, c);
	}
}

void main() {
	ivec2 id = ivec2(gl_GlobalInvocationID.xy);
	if (id.x >= p.half_size.x || id.y >= p.half_size.y) {
		return;
	}

	vec4 center = fetch_pixel(id);
	if (center.w < 0.5) {
		imageStore(ping_out, id, vec4(1000.0, 0.0, 0.0, 0.0));
		return;
	}

	float z_c = center.x;
	// Narrow-Range dynamic interval (Truong & Yuksel 2018):
	// Tightly bounds accepted depths around the running filtered surface
	float thresh = p.depth_thresh;
	float lower = z_c - thresh;
	float upper = z_c + thresh;
	float mu = z_c;

	float sum_z = z_c;
	float w_sum = 1.0;

	float sum_thick = center.y;
	float sum_foam = center.z;
	float wt_sum = 1.0;

	float radius = clamp(p.radius_scale / z_c, 1.0, float(p.max_radius));
	int R = int(ceil(radius));
	float sigma = radius * 0.6;
	float inv_2sig2 = 0.5 / (sigma * sigma);

	for (int r = 1; r <= R; r++) {
		float w_s = exp(-float(r * r) * inv_2sig2);
		for (int sgn = -1; sgn <= 1; sgn += 2) {
			vec4 nb = fetch_pixel(id + p.dir * (r * sgn));
			if (nb.w < 0.5) {
				continue;
			}
			float zn = nb.x;
			if (zn >= lower && zn <= upper) {
				// Inside narrow range: blend & adaptively shift narrow window
				sum_z += zn * w_s;
				w_sum += w_s;
				mu = sum_z / w_sum;
				lower = min(lower, mu - thresh);
				upper = max(upper, mu + thresh);

				sum_thick += nb.y * w_s;
				sum_foam += nb.z * w_s;
				wt_sum += w_s;
			} else if (zn > upper) {
				// Background discontinuity: clamp to upper bound (prevents edge inflation!)
				sum_z += upper * w_s * 0.25;
				w_sum += w_s * 0.25;
			}
		}
	}

	float z_out = sum_z / w_sum;
	float thick_out = sum_thick / wt_sum;
	float foam_out = sum_foam / wt_sum;
	imageStore(ping_out, id, vec4(z_out, thick_out, foam_out, 1.0));
}
