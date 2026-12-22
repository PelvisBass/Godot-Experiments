#[compute]
#version 450

// Anvil mask: "how much cumulonimbus is within a few km" for every point of the weather map.
// A 17-tap disc over the weather map's type channel, written to a small map with the same
// mapping (sampled with REPEAT), so the density function pays one texture read for anvils.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
layout(set = 0, binding = 0) uniform sampler2D weather_in;
layout(r8, set = 0, binding = 1) uniform writeonly image2D out_anvil;

layout(push_constant, std430) uniform Params {
	int size;
	float r1;   // inner ring radius in map UV
	float r2;   // outer ring radius in map UV
	float pad;
} pc;

float cb(vec2 uv) {
	return smoothstep(0.78, 0.93, textureLod(weather_in, uv, 0.0).g);
}

void main() {
	ivec2 id = ivec2(gl_GlobalInvocationID.xy);
	if (id.x >= pc.size || id.y >= pc.size) {
		return;
	}
	vec2 uv = (vec2(id) + 0.5) / float(pc.size);
	float s = cb(uv) * 2.0;
	for (int i = 0; i < 8; i++) {
		float a = float(i) * 0.785398;
		vec2 d = vec2(cos(a), sin(a));
		s += cb(uv + d * pc.r1);
		s += cb(uv + vec2(d.x - d.y, d.x + d.y) * 0.7071 * pc.r2);
	}
	imageStore(out_anvil, id, vec4(clamp(s / 18.0 * 2.2, 0.0, 1.0)));
}
