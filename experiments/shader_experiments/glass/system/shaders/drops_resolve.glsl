#[compute]
#version 450
// Adds the thin film that running drops leave behind, and turns heights into what glass.gdshader reads:
// slope * cover, cover, slope squared * cover. Multiplied by the cover so that they average correctly in mipmaps.

layout(local_size_x = 8, local_size_y = 8) in;
layout(set = 0, binding = 0, rgba16f) uniform restrict readonly image2D heights;
layout(set = 0, binding = 1, r16f) uniform restrict readonly image2D film_before;
layout(set = 0, binding = 2, r16f) uniform restrict writeonly image2D film_after;
layout(set = 0, binding = 3, rgba16f) uniform restrict writeonly image2D result;
layout(push_constant, std430) uniform Params {
	float texel; // mm
	float keep; // share of the film that is left after this frame
	float dry; // mm lost everywhere in this frame
	float unused;
};

const float FILM = 0.08; // mm

float hash(ivec2 p) {
	uvec2 q = uvec2(p) * uvec2(1597334673u, 3812015801u);
	uint n = (q.x ^ q.y) * 1597334673u;
	return float(n >> 8) / 16777215.0;
}

// Wraps with the map, which is a multiple of `cell` wide.
float noise(ivec2 p, int cell, ivec2 size) {
	ivec2 wrap = size / cell;
	ivec2 i = p / cell;
	vec2 f = (vec2(p % cell) + 0.5) / float(cell);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i % wrap), hash((i + ivec2(1, 0)) % wrap), f.x),
			mix(hash((i + ivec2(0, 1)) % wrap), hash((i + ivec2(1, 1)) % wrap), f.x), f.y);
}

// The film is thicker where the glass holds water better, which makes it uneven like old glass.
float uneven(ivec2 p, ivec2 size) {
	p = (p + size) % size;
	return 0.7 * noise(p, 16, size) + 0.3 * noise(p, 8, size);
}

float film(ivec2 p, ivec2 size) {
	return imageLoad(film_before, (p + size) % size).r;
}

void main() {
	ivec2 p = ivec2(gl_GlobalInvocationID.xy);
	ivec2 size = imageSize(heights);
	vec4 drops = imageLoad(heights, p);

	float here = film(p, size);
	float left = film(p - ivec2(1, 0), size);
	float right = film(p + ivec2(1, 0), size);
	float up = film(p - ivec2(0, 1), size);
	float below = film(p + ivec2(0, 1), size);
	// Surface tension evens the film out; it tears first where the glass is least clean.
	float next = mix(here, 0.25 * (left + right + up + below), 0.12);
	float dirt = 0.65 * noise(p, 16, size) + 0.35 * noise(p, 4, size);
	next = max(next * keep - dry * (0.3 + 2.2 * dirt), 0.0);
	next = max(next, min(drops.w * 0.4, FILM));
	imageStore(film_after, p, vec4(next));

	float level = uneven(p, size);
	vec2 rise = vec2(uneven(p + ivec2(1, 0), size), uneven(p + ivec2(0, 1), size)) - level;
	vec2 slope = drops.xy + (vec2(right - left, below - up) * 0.5 * (0.4 + 1.2 * level) + here * 6.0 * rise) / texel;
	float cover = clamp(drops.z / (0.22 * texel), 0.0, 1.0);
	cover = max(cover, smoothstep(0.0, FILM * 0.5, here));
	slope = clamp(slope, vec2(-1.6), vec2(1.6));
	imageStore(result, p, vec4(slope * cover, cover, dot(slope, slope) * cover));
}
