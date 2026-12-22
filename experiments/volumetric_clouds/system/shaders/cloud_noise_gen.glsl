#[compute]
#version 450

// One-time generation of the tileable 3D cloud noise volumes.
//  mode 0 -> shape volume (RGBA): R = Perlin-Worley, GBA = Worley FBM at rising frequencies
//  mode 1 -> detail volume (RGBA): RGB = Worley FBM at rising frequencies, A = 1
// All noises wrap at the volume edge so the textures tile with REPEAT sampling.

layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;
layout(rgba8, set = 0, binding = 0) uniform writeonly image3D out_vol;

layout(push_constant, std430) uniform Params {
	int size;
	int mode;
	int seed;
	int pad;
} pc;

vec3 hash33(ivec3 c) {
	uvec3 v = uvec3(c + ivec3(pc.seed * 1013));
	v = v * 1664525u + 1013904223u;
	v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
	v ^= v >> 16u;
	v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
	return vec3(v) * (1.0 / 4294967295.0);
}

ivec3 wrap_cell(ivec3 c, int period) {
	// GLSL leaves % undefined for negative operands: shift into positive range first.
	return (c + period * 1024) % period;
}

// Tileable Worley (cellular) noise, returns 1 - F1 distance (bright cell centres, like cauliflower).
float worley(vec3 p, int period) {
	vec3 cell = floor(p);
	vec3 f = fract(p);
	float d = 1e9;
	for (int z = -1; z <= 1; z++) {
		for (int y = -1; y <= 1; y++) {
			for (int x = -1; x <= 1; x++) {
				ivec3 o = ivec3(x, y, z);
				vec3 pt = vec3(o) + hash33(wrap_cell(ivec3(cell) + o, period));
				vec3 diff = pt - f;
				d = min(d, dot(diff, diff));
			}
		}
	}
	return 1.0 - clamp(sqrt(d), 0.0, 1.0);
}

float worley_fbm(vec3 p, int period) {
	return worley(p, period) * 0.625 + worley(p * 2.0, period * 2) * 0.25 + worley(p * 4.0, period * 4) * 0.125;
}

vec3 grad3(ivec3 c, int period) {
	return normalize(hash33(wrap_cell(c, period) + ivec3(71, 13, 37)) * 2.0 - 1.0);
}

// Tileable gradient (Perlin) noise in [-1, 1].
float perlin(vec3 p, int period) {
	ivec3 i = ivec3(floor(p));
	vec3 f = fract(p);
	vec3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	float n000 = dot(grad3(i + ivec3(0, 0, 0), period), f - vec3(0, 0, 0));
	float n100 = dot(grad3(i + ivec3(1, 0, 0), period), f - vec3(1, 0, 0));
	float n010 = dot(grad3(i + ivec3(0, 1, 0), period), f - vec3(0, 1, 0));
	float n110 = dot(grad3(i + ivec3(1, 1, 0), period), f - vec3(1, 1, 0));
	float n001 = dot(grad3(i + ivec3(0, 0, 1), period), f - vec3(0, 0, 1));
	float n101 = dot(grad3(i + ivec3(1, 0, 1), period), f - vec3(1, 0, 1));
	float n011 = dot(grad3(i + ivec3(0, 1, 1), period), f - vec3(0, 1, 1));
	float n111 = dot(grad3(i + ivec3(1, 1, 1), period), f - vec3(1, 1, 1));
	return mix(mix(mix(n000, n100, u.x), mix(n010, n110, u.x), u.y),
	           mix(mix(n001, n101, u.x), mix(n011, n111, u.x), u.y), u.z);
}

float perlin_fbm(vec3 p, int period) {
	float a = 1.0, sum = 0.0, norm = 0.0;
	for (int o = 0; o < 5; o++) {
		sum += perlin(p, period) * a;
		norm += a;
		a *= 0.5;
		p *= 2.0;
		period *= 2;
	}
	return sum / norm;
}

float remap(float v, float l0, float h0, float l1, float h1) {
	return l1 + (v - l0) * (h1 - l1) / (h0 - l0);
}

void main() {
	ivec3 id = ivec3(gl_GlobalInvocationID);
	if (any(greaterThanEqual(id, ivec3(pc.size)))) {
		return;
	}
	vec3 uvw = (vec3(id) + 0.5) / float(pc.size);
	vec4 o = vec4(0.0, 0.0, 0.0, 1.0);
	// Raw Perlin-Worley / Worley FBM are strongly compressed around their means (measured: PW
	// spans 0.63-0.84, Worley FBM 0.29-0.68 between the 5th and 95th percentile). Stretch each to
	// roughly [0, 1] so the coverage threshold in the march has the full range to work with.
	if (pc.mode == 0) {
		int base_p = 4;
		float pf = perlin_fbm(uvw * float(base_p), base_p) * 0.5 + 0.5;
		float wf = worley_fbm(uvw * float(base_p), base_p);
		// Perlin-Worley: Perlin "dilated" by Worley so it keeps connectivity but gains billows.
		float pw = clamp(remap(pf, 0.0, 1.0, wf, 1.0), 0.0, 1.0);
		o.r = clamp((pw - 0.60) / 0.27, 0.0, 1.0);
		o.g = clamp((worley_fbm(uvw * 4.0, 4) - 0.26) / 0.44, 0.0, 1.0);
		o.b = clamp((worley_fbm(uvw * 8.0, 8) - 0.26) / 0.44, 0.0, 1.0);
		o.a = clamp((worley_fbm(uvw * 16.0, 16) - 0.26) / 0.44, 0.0, 1.0);
	} else {
		// Detail octaves at 4/8/16 cells per tile (~225/112/56 m at the default 900 m tile).
		o.r = clamp((worley_fbm(uvw * 4.0, 4) - 0.26) / 0.44, 0.0, 1.0);
		o.g = clamp((worley_fbm(uvw * 8.0, 8) - 0.26) / 0.44, 0.0, 1.0);
		o.b = clamp((worley_fbm(uvw * 16.0, 16) - 0.26) / 0.44, 0.0, 1.0);
	}
	imageStore(out_vol, id, o);
}
