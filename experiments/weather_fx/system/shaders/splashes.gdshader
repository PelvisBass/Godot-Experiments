shader_type spatial;
// Splashes of rain, and bouncing hail, on whatever the rain map says is there.
render_mode skip_vertex_transform, blend_mix, depth_draw_never, cull_disabled, ambient_light_disabled, shadows_disabled;

#include "weather_particles.gdshaderinc"

uniform bool hail = false;
uniform vec3 focus;
uniform float radius = 14.0;       // furthest from the camera
uniform float size = 0.075;
uniform float opacity = 0.75;

varying float fade;
varying float age;
varying flat vec3 seed;
varying flat float from_above;      // 1: a ring that lies on the ground, for looking down

vec3 landing(vec3 p) {
	vec3 m = (wx_rain_matrix * vec4(p, 1.0)).xyz;
	float d = textureLod(wx_rain_tex, m.xy, 0.0).r;
	vec3 hit = p + wx_settled.xyz * (d - m.z);
	// The rain map moves with the camera. The cover map keeps its texels in place, so take the height from there.
	float h = textureLod(wx_cover_tex, wx_uv(hit.xz), 0.0).r;
	return abs(h - hit.y) < 0.2 && wx_inside(hit.xz) > 0.0 ? hit + wx_settled.xyz * (h - hit.y) / min(wx_settled.y, -0.2) : hit;
}

void vertex() {
	vec3 r = wx_hash3(uvec3(uint(INSTANCE_ID), 3u, hail ? 8u : 2u));
	float life = hail ? 0.55 : 0.24 + 0.14 * r.y;
	float clock = wx_rates.w / life + r.x * 17.0;
	float cycle = floor(clock);
	age = clock - cycle;
	vec3 place = wx_hash3(uvec3(uint(INSTANCE_ID), uint(int(cycle) & 0xffff), 41u));
	seed = wx_hash3(uvec3(uint(int(cycle) & 0xffff), uint(INSTANCE_ID), 7u));
	// Each one repeats in a square of its own size. That makes them densest near the camera, yet every splash
	// stays where it fell. The plane they start from may only change in steps, or slanted rain would shift them.
	float square = radius * mix(0.35, 2.0, r.z);
	vec2 rel = fract(place.xy - focus.xz / square) - 0.5;
	float level = (floor(focus.y / 4.0 + r.x) - r.x) * 4.0;
	vec3 start = vec3(focus.x + rel.x * square, level, focus.z + rel.y * square);
	float rim = max(abs(rel.x), abs(rel.y)) * 2.0;
	vec3 hit = landing(start);
	vec3 a = landing(start + vec3(0.09, 0.0, 0.0)) - hit;
	vec3 b = landing(start + vec3(0.0, 0.0, 0.09)) - hit;
	vec3 n = normalize(cross(b, a) + vec3(0.0, 1e-5, 0.0));
	bool good = distance(hit, start) < 60.0 && n.y > 0.25;
	float s = size * (0.45 + 0.9 * place.z * place.z + 0.15);
	vec3 centre = hit;
	if (hail) {
		vec3 out_dir = normalize(vec3(seed.x - 0.5, 0.0, seed.y - 0.5) + n * 0.4);
		float up = 1.4 + 1.8 * seed.z;
		float t = age * life;
		centre += out_dir * t * 0.9 + vec3(0.0, max(up * t - 4.9 * t * t, 0.0) + 0.006, 0.0);
		s = 0.011 * (0.7 + 0.8 * seed.x);
	}
	vec3 to_eye = CAMERA_POSITION_WORLD - centre;
	float dist = length(to_eye);
	float pixel = wx_pixel(dist, PROJECTION_MATRIX[1][1], VIEWPORT_SIZE.y);
	vec3 side = normalize(cross(vec3(0.0, 1.0, 0.0), to_eye) + vec3(1e-4, 0.0, 0.0));
	from_above = !hail && to_eye.y / dist > 0.62 + 0.2 * seed.z ? 1.0 : 0.0;
	vec3 up = hail ? normalize(cross(to_eye, side)) : normalize(mix(vec3(0.0, 1.0, 0.0), normalize(cross(to_eye, side)), 0.35));
	float drawn = max(s, pixel * (hail ? 1.5 : 5.0));
	fade = opacity * min(s / drawn * 1.2, 1.0) * smoothstep(1.0, 0.7, rim) * smoothstep(0.3, 0.8, dist);
	vec3 world = centre + (side * VERTEX.x + up * (VERTEX.y + (hail ? 0.0 : 0.38))) * drawn * (good && fade > 0.0 ? 1.0 : 0.0);
	if (from_above > 0.5) {
		vec3 flat_x = normalize(cross(n, vec3(cos(seed.x * TAU), 0.0, sin(seed.x * TAU))));
		world = centre + n * 0.012 + (flat_x * VERTEX.x + cross(n, flat_x) * VERTEX.y) * drawn * 1.3 * (good && fade > 0.0 ? 1.0 : 0.0);
	}
	VERTEX = (VIEW_MATRIX * vec4(world, 1.0)).xyz;
	NORMAL = normalize((VIEW_MATRIX * vec4(to_eye, 0.0)).xyz);
}

void fragment() {
	vec2 p = vec2(UV.x * 2.0 - 1.0, 1.0 - UV.y); // y 0 at the ground
	float a = 0.0;
	if (hail) {
		a = smoothstep(1.0, 0.75, length(UV * 2.0 - 1.0)) * smoothstep(1.0, 0.8, age) * 1.4;
	} else if (from_above > 0.5) {
		// The crown from above: a torn ring that opens, and droplets that fly out of it.
		vec2 q = UV * 2.0 - 1.0;
		float reach = length(q);
		float angle = atan(q.y, q.x);
		float ragged = 0.7 + 0.5 * wx_noise(vec2(cos(angle), sin(angle)) * 2.5 + seed.xy * 50.0);
		float ring = 0.10 + 0.42 * sqrt(age);
		float torn = smoothstep(0.25, 0.75, wx_noise(vec2(cos(angle), sin(angle)) * 3.1 + seed.yz * 70.0));
		float off = (reach - ring * ragged) / (0.10 + 0.14 * age);
		a = exp(-off * off * 3.0) * torn * smoothstep(0.7, 0.05, age) * 0.42;
		a += smoothstep(ring, 0.0, reach) * smoothstep(0.3, 0.0, age) * 0.35;
		for (int i = 0; i < 6; i++) {
			vec3 h = wx_hash3(uvec3(uint(i), uint(seed.x * 65535.0), uint(seed.y * 65535.0)));
			vec2 at = vec2(cos(h.x * TAU), sin(h.x * TAU)) * (0.08 + (0.35 + 0.5 * h.y) * age);
			a += smoothstep((0.05 + 0.04 * h.z) * (1.0 - 0.4 * age), 0.0, length(q - at)) * 1.1;
		}
		a *= smoothstep(1.0, 0.6, age);
	} else {
		// A few droplets on arcs, smaller as they fly.
		for (int i = 0; i < 6; i++) {
			vec3 h = wx_hash3(uvec3(uint(i), uint(seed.x * 65535.0), uint(seed.y * 65535.0)));
			vec2 v = vec2((h.x - 0.5) * 1.5, 1.2 + 1.4 * h.y);
			vec2 at = vec2(v.x * age, 0.06 + v.y * age - 2.4 * age * age);
			float rr = (0.03 + 0.03 * h.z) * (1.0 - 0.4 * age);
			a += smoothstep(rr, 0.0, length(p - at)) * 1.3;
		}
		// The crown: a thin ragged sheet, gone before the droplets land.
		float w = 0.08 + 0.30 * sqrt(age);
		float ragged = 0.75 + 0.5 * wx_noise(vec2(p.x * 9.0 + seed.x * 50.0, seed.y * 50.0));
		float tall = 0.42 * ragged * sin(min(age * 1.9, 1.0) * PI);
		float sheet = smoothstep(1.0, 0.55, abs(p.x) / w) * smoothstep(tall, tall * 0.35, p.y) * smoothstep(0.0, 0.03, p.y);
		a += sheet * 0.55 * smoothstep(0.55, 0.2, age);
		a *= smoothstep(1.0, 0.6, age);
	}
	ALPHA = clamp(a * fade, 0.0, 1.0);
	ALBEDO = vec3(1.0);
	EMISSION = wx_sky.rgb * (hail ? 1.6 : 1.15);
}

void light() {
	DIFFUSE_LIGHT += LIGHT_COLOR * ATTENUATION * wx_scatter(LIGHT, VIEW, 0.1, 0.9, 6.0) * (LIGHT_IS_DIRECTIONAL ? 0.45 : 1.0);
}
