#[compute]
#version 450

// Fills the maps of ground_memory.glsl from a set with another texel size, once, when the quality changes.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
layout(set = 0, binding = 0) uniform sampler2D cover_tex;
layout(set = 0, binding = 1) uniform sampler2D old_field;
layout(set = 0, binding = 2) uniform sampler2D old_cover;
layout(set = 0, binding = 3) uniform sampler2D old_under;
layout(set = 0, binding = 4) uniform sampler2D old_look;
layout(rgba32f, set = 0, binding = 5) uniform restrict writeonly image2D field;
layout(r32f, set = 0, binding = 6) uniform restrict writeonly image2D cover;
layout(rgba32f, set = 0, binding = 7) uniform restrict writeonly image2D under;
layout(rgba8, set = 0, binding = 8) uniform restrict writeonly image2D look;
layout(push_constant, std430) uniform Push {
	vec2 first;       // the first texel in reach, counted from the world origin
	vec2 old_first;
	float texel;      // metres
	float old_texel;
	vec2 pad;
} push;

ivec2 wrap(ivec2 texel, int size) {
	return ivec2(mod(vec2(texel), float(size)));
}

void main() {
	ivec2 p = ivec2(gl_GlobalInvocationID.xy);
	int size = imageSize(field).x;
	if (any(greaterThanEqual(p, ivec2(size)))) {
		return;
	}
	ivec2 slot = wrap(p + ivec2(push.first), size);
	int old_size = textureSize(old_field, 0).x;
	float h = texelFetch(cover_tex, p, 0).r;
	vec2 at = (push.first + vec2(p) + 0.5) * push.texel / push.old_texel;
	ivec2 q = ivec2(floor(at)) - ivec2(push.old_first);

	vec4 sum = vec4(0.0);
	float total = 0.0;
	float pressed = 0.0;
	if (all(greaterThanEqual(q, ivec2(1))) && all(lessThan(q, ivec2(old_size - 1)))) {
		// Blend the old texels that belong to the same surface. From a fine map to a coarse one, take in
		// every texel, and let prints win over what is around them.
		ivec2 corner = ivec2(floor(at - 0.5));
		vec2 part = fract(at - 0.5);
		float wide = max(push.texel / push.old_texel, 1.0);
		int span = int(ceil(wide));
		for (int y = 1 - span; y <= span; y++) {
			for (int x = 1 - span; x <= span; x++) {
				ivec2 t = wrap(corner + ivec2(x, y), old_size);
				vec2 off = abs(vec2(x, y) - part);
				float weight = max(1.0 - off.x / wide, 0.0) * max(1.0 - off.y / wide, 0.0) + 1e-4 / (1.0 + dot(off, off));
				weight *= step(abs(texelFetch(old_cover, t, 0).r - h), 0.25);
				vec4 one = texelFetch(old_field, t, 0);
				pressed = max(pressed, one.a * step(1e-3, weight) * step(max(off.x, off.y), 0.5 * wide));
				sum += one * weight;
				total += weight;
			}
		}
		sum /= max(total, 1e-6);
		sum.a = wide > 1.0 ? max(sum.a, pressed) : sum.a;
	}
	bool known = total > 0.0;
	ivec2 nearest = wrap(ivec2(floor(at)), old_size);
	imageStore(field, slot, sum);
	imageStore(cover, slot, vec4(known ? h : -20000.0));
	imageStore(under, slot, known ? texelFetch(old_under, nearest, 0) : vec4(-1.0, 0.0, 0.0, 0.0));
	imageStore(look, slot, known ? texelFetch(old_look, nearest, 0) : vec4(0.0));
}
