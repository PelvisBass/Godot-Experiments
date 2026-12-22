#[compute]
#version 450

// One tile of expanding rain rings. rg slope, b height. Repeats every tile without a seam.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
layout(rgba16f, set = 0, binding = 0) uniform restrict writeonly image2D target;
layout(push_constant, std430) uniform Push {
	float time;
	float rain;
	float size;
	float pad;
} push;

vec3 hash3(uvec3 v) {
	v = v * 1664525u + 1013904223u;
	v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
	v ^= v >> 16u;
	v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
	return vec3(v & 0xffffu) / 65535.0;
}

void main() {
	ivec2 p = ivec2(gl_GlobalInvocationID.xy);
	vec2 uv = (vec2(p) + 0.5) / push.size;
	vec3 sum = vec3(0.0);
	const int LAYERS = 2;
	for (int layer = 0; layer < LAYERS; layer++) {
		int cells = 4 + layer * 3;
		vec2 g = uv * float(cells);
		ivec2 cell = ivec2(floor(g));
		for (int y = -1; y <= 1; y++) {
			for (int x = -1; x <= 1; x++) {
				ivec2 c = cell + ivec2(x, y);
				ivec2 w = ivec2((c + cells) % cells);
				vec3 seed = hash3(uvec3(w, layer * 7 + 3));
				float clock = push.time * (0.9 + 0.35 * seed.z) + seed.x * 11.0;
				float cycle = floor(clock);
				float age = clock - cycle;
				vec3 r = hash3(uvec3(w, uint(int(cycle) & 1023) * 13u + uint(layer)));
				if (r.z > push.rain * 0.42) {
					continue;
				}
				vec2 to = g - (vec2(c) + 0.2 + 0.6 * r.xy);
				float dist = length(to);
				float radius = age * 0.95;
				float x1 = (dist - radius) * 24.0;
				float envelope = exp(-x1 * x1 * 0.10) * (1.0 - age) * (1.0 - age) * smoothstep(0.0, 0.05, age) * 1.6;
				float slope = cos(x1) * envelope;
				sum.xy += to / max(dist, 1e-3) * slope;
				sum.z += sin(x1) * envelope;
			}
		}
	}
	imageStore(target, p, vec4(sum, 0.0));
}
