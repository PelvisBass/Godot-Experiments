#[compute]
#version 450

// Weather map: a tiling 2D field over `extent` metres (sampled with REPEAT, scrolled by the wind).
//  R coverage, G local cloud type (0 stratus .. 1 cumulonimbus), B local density, A dome (how much of
//  its type height a column reaches).
// The underlying noise is fixed; the blended weather values only move thresholds, so a weather
// change grows and dissolves existing clouds instead of popping new ones in.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
layout(rgba8, set = 0, binding = 0) uniform writeonly image2D out_map;

layout(push_constant, std430) uniform Params {
	int size;
	int seed;
	float coverage;
	float genus;        // dominant cloud type from the weather
	float unused;
	float precipitation;
	float cell_scale;   // cloud-cluster features per map edge
	float type_variety; // how far the local cloud type wanders from the dominant type
} pc;

vec2 hash22(ivec2 c) {
	uvec2 v = uvec2(c + ivec2(pc.seed * 7919, pc.seed * 104729));
	v = v * 1664525u + 1013904223u;
	v.x += v.y * 1664525u; v.y += v.x * 1664525u;
	v ^= v >> 16u;
	v.x += v.y * 1664525u; v.y += v.x * 1664525u;
	v ^= v >> 16u;
	return vec2(v) * (1.0 / 4294967295.0);
}

ivec2 wrapc(ivec2 c, int period) {
	// GLSL leaves % undefined for negative operands: shift into positive range first.
	return (c + period * 1024) % period;
}

float vnoise(vec2 p, int period) {
	ivec2 i = ivec2(floor(p));
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash22(wrapc(i, period)).x;
	float b = hash22(wrapc(i + ivec2(1, 0), period)).x;
	float c = hash22(wrapc(i + ivec2(0, 1), period)).x;
	float d = hash22(wrapc(i + ivec2(1, 1), period)).x;
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(vec2 p, int period, int octaves) {
	float a = 0.5, s = 0.0, n = 0.0;
	for (int o = 0; o < octaves; o++) {
		s += vnoise(p, period) * a;
		n += a;
		a *= 0.5;
		p *= 2.0;
		period *= 2;
	}
	return s / n;
}

// Worley-ish cluster field so cumulus forms in groups with clear sky between.
float cells(vec2 p, int period) {
	ivec2 i = ivec2(floor(p));
	vec2 f = fract(p);
	float d = 1e9;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			ivec2 o = ivec2(x, y);
			vec2 pt = vec2(o) + hash22(wrapc(i + o, period));
			d = min(d, length(pt - f));
		}
	}
	return 1.0 - clamp(d, 0.0, 1.0);
}

void main() {
	ivec2 id = ivec2(gl_GlobalInvocationID.xy);
	if (id.x >= pc.size || id.y >= pc.size) {
		return;
	}
	vec2 uv = (vec2(id) + 0.5) / float(pc.size);
	int period = max(int(pc.cell_scale), 1);
	vec2 p = uv * float(period);
	// Every octave's frequency must equal its wrap period (in cells per map), or the map stops
	// tiling and shows straight seams in the sky where it repeats.
	int lp = max(period / 2, 1);

	float large = fbm(uv * float(lp), lp, 5);
	float clusters = cells(p, period) * 0.55 + fbm(p * 2.0, period * 2, 4) * 0.45;
	float field = mix(large, clusters, 0.55);

	// Individual cloud bodies (~2 per cluster cell, ~2.5 km) and rarer large tower cells.
	int bp = period * 2;
	float body = cells(uv * float(bp) + 0.37, bp);
	float tower_cell = cells(uv * float(period) + 0.61, period);

	float C = pc.coverage;
	// Local coverage stays a SOFT field (roughly C +/- 0.4) that only sets the threshold the 3D
	// noise must exceed; the body cells bias it toward cloud cores so clouds form as bodies.
	float cov = clamp(C + (field - 0.5) * 1.3 + (body - 0.55) * 0.7, 0.0, 1.0) * smoothstep(0.0, 0.12, C);
	// Near-overcast fills in the gaps.
	cov = mix(cov, max(cov, 0.85), smoothstep(0.8, 1.0, C));

	// Cloud TYPE varies across the sky around the weather genus: a fair-weather sky mixes
	// stratocumulus, cumulus and the odd congestus; tower cells push the type up locally.
	float type_noise = fbm(uv * float(lp) + 17.0, lp, 4) - 0.5;
	float convective = smoothstep(0.3, 0.6, pc.genus);
	float tower = smoothstep(0.45, 0.9, tower_cell) * smoothstep(0.4, 0.65, field);
	float tower_push = mix(0.3, 0.65, smoothstep(0.6, 0.75, pc.genus)) * convective;
	float g = clamp(pc.genus + type_noise * 0.7 * pc.type_variety + tower * tower_push, 0.0, 1.0);

	// Local density VARIATION only (the global density multiplier is applied in the march).
	float dens = mix(0.7, 1.25, fbm(uv * float(period * 3) + 41.0, period * 3, 3));
	// Rain cores are denser and darker.
	dens *= 1.0 + pc.precipitation * smoothstep(0.6, 0.95, field) * 0.8;

	// DOME: how much of its type's height a column reaches. Peaks at each body's core so clouds
	// round over; towers dome at the larger scale. Stratiform types stay flat.
	float dome = smoothstep(0.1, 0.85, body) * mix(0.65, 1.0, field);
	dome = max(dome, tower);
	float top = mix(1.0, dome, smoothstep(0.12, 0.35, g));

	imageStore(out_map, id, vec4(cov, g, clamp(dens * 0.5, 0.0, 1.0), top));
}
