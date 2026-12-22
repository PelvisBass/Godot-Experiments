#[compute]
#version 450

// Near-ground wind around the camera, 256 x 256 RGBA16F:
//   RG = wind along world X and Z (m/s), B = gust strength 0..1, A = turbulence -1..1
// GlobalWindField.sample_wind() repeats this function on the CPU. Change both together.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(rgba16f, set = 0, binding = 0) uniform restrict writeonly image2D wind_field_img;

layout(set = 0, binding = 2) uniform sampler2D ground_tex; // height of the ground and of what stands on it (m)

layout(std140, set = 0, binding = 1) uniform WindParams {
	vec4 field;        // xy = world position of the first corner, z = extent in m, w = resolution
	vec4 wind;         // xy = direction, z = steady speed, w = gust strength
	vec4 pattern;      // xy = pattern offset of the gust fronts, z = along-wind offset of the eddies, w = wavelength
	vec4 counts;       // x = zones, y = shockwaves, z = turbulence, w = how much the ground shelters, below 0 without a map
	vec4 zones_a[8];   // xyz = position, w = radius
	vec4 zones_b[8];   // xy = direction in XZ, z = mode (0 radial, 1 fan, 2 vortex), w = strength
	vec4 shocks_a[8];  // xyz = origin, w = current radius
	vec4 shocks_b[8];  // x = ring width, y = strength including fade, z = fade
	vec4 ground;       // xy = world position of the first corner of ground_tex, zw = texels per metre
} u;

const float SAMPLE_HEIGHT = 0.5; // the texture holds the wind this far above the ground

// PCG2D (Jarzynski and Olano 2020). Integer arithmetic, so the CPU gets the same numbers.
vec2 gradient(ivec2 cell) {
	uvec2 v = uvec2(cell) * 1664525u + 1013904223u;
	v.x += v.y * 1664525u;
	v.y += v.x * 1664525u;
	v ^= v >> 16u;
	v.x += v.y * 1664525u;
	v.y += v.x * 1664525u;
	v ^= v >> 16u;
	return vec2(v & 0xFFFFu) / 32767.5 - 1.0;
}

float noise(vec2 p) {
	ivec2 i = ivec2(floor(p));
	vec2 f = fract(p);
	vec2 w = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	float a = dot(gradient(i), f);
	float b = dot(gradient(i + ivec2(1, 0)), f - vec2(1.0, 0.0));
	float c = dot(gradient(i + ivec2(0, 1)), f - vec2(0.0, 1.0));
	float d = dot(gradient(i + ivec2(1, 1)), f - vec2(1.0, 1.0));
	return mix(mix(a, b, w.x), mix(c, d, w.x), w.y);
}

float fbm(vec2 p) {
	return 0.55 * noise(p) + 0.264 * noise(p * 2.04 + vec2(13.7, 29.3)) + 0.127 * noise(p * 4.16 + vec2(41.3, 7.9));
}

// Bilinear by hand, so the CPU gets the same numbers.
float ground_at(vec2 xz) {
	ivec2 last = textureSize(ground_tex, 0) - 1;
	vec2 p = clamp((xz - u.ground.xy) * u.ground.zw - 0.5, vec2(0.0), vec2(last));
	ivec2 i = ivec2(p);
	vec2 f = p - vec2(i);
	ivec2 j = min(i + 1, last);
	return mix(mix(texelFetch(ground_tex, i, 0).r, texelFetch(ground_tex, ivec2(j.x, i.y), 0).r, f.x),
		mix(texelFetch(ground_tex, ivec2(i.x, j.y), 0).r, texelFetch(ground_tex, j, 0).r, f.x), f.y);
}

// What is left of the wind behind whatever rises highest above the point, looking upwind.
float exposure(vec3 p, vec2 dir) {
	float steepest = 0.0;
	float reach = 1.0;
	for (int i = 0; i < 20; i++) {
		steepest = max(steepest, (ground_at(p.xz - dir * reach) - p.y) / reach);
		reach *= 1.25;
	}
	float x = steepest * 10.0;
	return 1.0 - u.counts.w * 0.8 * x * x / (x * x + 1.1);
}

void main() {
	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(px, ivec2(u.field.w)))) {
		return;
	}
	vec2 world = u.field.xy + (vec2(px) + 0.5) / u.field.w * u.field.z;

	vec2 dir = u.wind.xy;
	vec2 across = vec2(-dir.y, dir.x);
	// Calm air is calm: gusts and turbulence disappear with the wind itself.
	float active_wind = smoothstep(0.01, 0.85, u.wind.z + u.wind.w);
	float turbulence = u.counts.z * active_wind;

	// Position in the gust pattern, in wavelengths. Fronts travel with the gusts, eddies at half that speed.
	vec2 local = vec2(dot(world, dir), dot(world, across)) / u.pattern.w;
	vec2 front = local + u.pattern.xy;
	vec2 eddy = local + u.pattern.zy;

	float warp = fbm(eddy * vec2(0.48, 0.62)) * 0.32;
	float band = 0.5 + 0.5 * sin((front.x + warp) * 6.28318531);
	band = band * band * (3.0 - 2.0 * band);
	float patches = 0.5 + 0.5 * fbm(eddy * vec2(0.8, 1.18));
	float gust = clamp(band * 0.58 + patches * 0.5 - 0.1, 0.0, 1.0) * active_wind;

	float eddy_a = noise(eddy * 2.04);
	float eddy_b = noise(eddy * 3.72 + vec2(19.3, 0.0));
	float swirl = clamp(eddy_a * 0.68 + eddy_b * 0.32, -1.0, 1.0);
	float meander = fbm(eddy * 0.91 + vec2(0.0, 7.1)) * 0.32 * turbulence;

	float speed = max(u.wind.z + gust * u.wind.w + swirl * turbulence * (0.2 + 0.5 * gust), 0.0);
	vec2 wind = normalize(dir + across * meander) * speed + across * (eddy_a * turbulence * 0.55);
	swirl *= active_wind;

	bool has_ground = u.counts.w >= 0.0;
	vec3 place = vec3(world.x, 0.0, world.y);
	if (has_ground) {
		place.y = ground_at(world) + SAMPLE_HEIGHT;
		float left = exposure(place, dir);
		wind *= left;
		gust *= left;
	}

	for (int i = 0; i < int(u.counts.x); i++) {
		vec2 offset = world - u.zones_a[i].xz;
		float radius = u.zones_a[i].w;
		float dist = length(offset);
		float push = u.zones_b[i].w * (1.0 - smoothstep(0.0, radius, dist));
		if (has_ground) {
			push *= 1.0 - smoothstep(0.5 * radius, 1.5 * radius, abs(place.y - u.zones_a[i].y));
		}
		vec2 outward = dist > 0.01 ? offset / dist : vec2(0.0);
		int mode = int(u.zones_b[i].z);
		if (mode == 2) {
			push *= clamp(dist / (radius * 0.22), 0.0, 1.0);
			wind += (vec2(-outward.y, outward.x) * 0.92 + outward * 0.28) * push;
		} else {
			wind += (mode == 1 ? u.zones_b[i].xy : outward) * push;
		}
		gust = min(gust + abs(push) * 0.045, 1.0);
	}

	for (int i = 0; i < int(u.counts.y); i++) {
		vec2 offset = world - u.shocks_a[i].xz;
		float dist = has_ground ? distance(place, u.shocks_a[i].xyz) : length(offset);
		float x = (dist - u.shocks_a[i].w) / u.shocks_b[i].x;
		float ring = exp(-x * x / 0.45);
		vec2 outward = dist > 0.01 ? offset / dist : vec2(0.0);
		wind += outward * ring * u.shocks_b[i].y;
		gust = min(gust + ring * u.shocks_b[i].z * 0.85, 1.0);
		swirl = min(swirl + ring * u.shocks_b[i].z * 0.5, 1.0);
	}

	imageStore(wind_field_img, px, vec4(wind, gust, swirl));
}
