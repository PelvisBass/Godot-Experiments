#[compute]
#version 450

// Finds the best roof edge in every 8 x 8 block of the cover map. Drips and icicles hang there.
// xyz position on the edge, w how far it is to whatever lies below, plus 1000 times
// the side it faces (+x, -x, +z, -z). 0 means no edge in this block.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
layout(set = 0, binding = 0) uniform sampler2D cover_tex;
layout(rgba32f, set = 0, binding = 1) uniform restrict writeonly image2D edges;
layout(push_constant, std430) uniform Push {
	vec2 origin;
	float texel;
	float min_drop;
} push;

float cover_at(ivec2 p) {
	return texelFetch(cover_tex, clamp(p, ivec2(0), textureSize(cover_tex, 0) - 1), 0).r;
}

void main() {
	ivec2 block = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(block, imageSize(edges)))) {
		return;
	}
	vec4 best = vec4(0.0);
	float score = 1e9;
	for (int i = 0; i < 64; i++) {
		ivec2 p = block * 8 + ivec2(i & 7, i >> 3);
		float h = cover_at(p);
		if (h < -9000.0) {
			continue;
		}
		for (int k = 0; k < 4; k++) {
			ivec2 dir = ivec2(k == 0 ? 1 : (k == 1 ? -1 : 0), k == 2 ? 1 : (k == 3 ? -1 : 0));
			float below = cover_at(p + dir);
			float drop = h - below;
			// A real eave is level along its length and flat behind the edge.
			float level = abs(cover_at(p + dir.yx) - h) + abs(cover_at(p - dir.yx) - h);
			float behind = abs(cover_at(p - dir) - h);
			if (drop > push.min_drop && below > -9000.0 && level < 0.25 && behind < 0.25) {
				float s = level + h * 0.02 + float(i) * 1e-4;
				if (s < score) {
					score = s;
					vec2 xz = push.origin + (vec2(p) + 0.5 + vec2(dir) * 0.55) * push.texel;
					best = vec4(xz.x, h, xz.y, min(drop, 900.0) + 1000.0 * float(k));
				}
			}
		}
	}
	imageStore(edges, block, best);
}
