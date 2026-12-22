#[compute]
#version 450

// A small picture of the surroundings for the CPU: r height of what is on top, g puddle.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
layout(set = 0, binding = 0) uniform sampler2D cover_tex;
layout(set = 0, binding = 1) uniform sampler2D look_tex;
layout(rg32f, set = 0, binding = 2) uniform restrict writeonly image2D target;
layout(push_constant, std430) uniform Push {
	vec2 corner;
	float cell;
	float map_extent;
} push;

void main() {
	ivec2 p = ivec2(gl_GlobalInvocationID.xy);
	vec2 uv = (push.corner + (vec2(p) + 0.5) * push.cell) / push.map_extent;
	imageStore(target, p, vec4(textureLod(cover_tex, uv, 0.0).r, textureLod(look_tex, uv, 0.0).g, 0.0, 0.0));
}
