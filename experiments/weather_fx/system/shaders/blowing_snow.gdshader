shader_type spatial;
// Loose snow that the wind carries.
// kind 0: single grains that skim the surface and stream off the edges of roofs.
// kind 1: low ribbons that snake over the ground.
// kind 2: veils in the air when a gust passes.
// Grains and ribbons live for a few seconds on a curved path that is fixed in the world. The ground is
// read at a few points of that path, the same ones for the whole life, so nothing jumps with the relief.
render_mode skip_vertex_transform, blend_mix, depth_draw_never, cull_disabled, ambient_light_disabled, shadows_disabled;

#include "weather_particles.gdshaderinc"

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform int kind = 0;
uniform vec3 focus;
uniform vec3 box = vec3(24.0, 1.0, 24.0);
uniform vec3 phase[4];          // veils: how far the wind has carried each speed class, in boxes
uniform vec2 steady;            // the wind without its quick changes (m/s)
uniform vec2 carried;           // how far the wind has carried the gusts (m)
uniform float strength = 0.0;   // 0..1
uniform float opacity = 1.0;

varying float fade;
varying flat vec2 seed;
varying float soft;             // metres over which it fades where it meets something

const int KNOTS = 7;

// Patches of stronger wind that travel with it, bent so that they do not line up.
float gust_at(vec2 xz, vec2 along) {
	vec2 moved = xz - carried;
	vec2 bend = vec2(wx_noise(moved * 0.13 + 90.0), wx_noise(moved * 0.13 + 170.0)) - 0.5;
	moved += bend * 7.0;
	vec2 q = vec2(dot(moved, along), dot(moved, vec2(-along.y, along.x)));
	return wx_noise(q * vec2(0.13, 0.34) + 300.0) * 0.6 + wx_noise(q * vec2(0.36, 0.9) + 700.0) * 0.4;
}

// A point `s` metres down the path that starts at `from`.
vec2 path(vec2 from, vec2 along, float s, vec2 id) {
	vec2 q = id * vec2(97.0, 53.0);
	float wide = wx_noise(vec2(s * 0.33 + q.x, q.y)) - wx_noise(q);
	float small = wx_noise(vec2(s * 1.1 + q.y, q.x + 9.0)) - wx_noise(vec2(q.y, q.x + 9.0));
	return from + along * s + vec2(-along.y, along.x) * (wide * 1.7 + small * 0.4);
}

vec2 surface(vec2 xz) {
	return textureLod(wx_snow_tex, wx_uv(xz), 0.0).rg;
}

// The height of the path at `s`, and whether it is still free there. Low things are climbed, drops are left
// in a slow glide, and at a wall the path ends.
vec2 glide(vec2 from, vec2 along, vec2 id, float s, float s0, float s1, out float powder) {
	float y[KNOTS];
	float open[KNOTS];
	float gap = (s1 - s0) / float(KNOTS - 1);
	vec2 first = surface(path(from, along, s0, id));
	powder = smoothstep(0.004, 0.03, first.g);
	y[0] = first.r;
	open[0] = 1.0;
	for (int i = 1; i < KNOTS; i++) {
		float h = surface(path(from, along, s0 + gap * float(i), id)).r;
		float rise = h - y[i - 1];
		float steep = 0.30 + 0.35 * gap;
		open[i] = open[i - 1] * (1.0 - smoothstep(steep, steep * 1.5, rise));
		y[i] = open[i] > 0.0 ? max(h, y[i - 1] - (0.10 + 0.32 * gap)) : y[i - 1];
	}
	float at = clamp((s - s0) / gap, 0.0, float(KNOTS - 1) - 0.001);
	int k = int(at);
	float f = at - float(k);
	float a = y[max(k - 1, 0)];
	float b = y[k];
	float c = y[k + 1];
	float d = y[min(k + 2, KNOTS - 1)];
	float height = b + 0.5 * f * (c - a + f * (2.0 * a - 5.0 * b + 4.0 * c - d + f * (3.0 * (b - c) + d - a)));
	return vec2(height, mix(open[k], open[k + 1], f));
}

void vertex() {
	vec3 r = wx_hash3(uvec3(uint(INSTANCE_ID), 91u + uint(kind), 6u));
	vec3 r2 = wx_hash3(uvec3(uint(INSTANCE_ID), 15u, 47u + uint(kind)));
	float t = wx_rates.w;
	float speed = length(steady);
	vec2 along = speed > 0.05 ? steady / speed : vec2(1.0, 0.0);
	vec3 centre;
	vec3 to_eye;
	if (kind == 2) {
		seed = r2.xy;
		vec3 rel = fract(r + phase[INSTANCE_ID & 3]) - 0.5;
		centre = focus + rel * box;
		float turn = (wx_noise(vec2(r.x * 60.0, t * 0.12)) - 0.5) * 1.3;
		along = wx_turned(along, turn);
		to_eye = CAMERA_POSITION_WORLD - centre;
		float dist = length(to_eye);
		vec3 axis = normalize(vec3(along.x, -0.10 + 0.22 * (r2.z - 0.5), along.y));
		vec3 side = normalize(cross(axis, to_eye));
		float size = mix(1.4, 5.5, r2.x * r2.x);
		fade = opacity * (1.0 - smoothstep(0.7, 1.0, max(abs(rel.x), abs(rel.z)) * 2.0));
		fade *= smoothstep(0.48, 0.78, gust_at(centre.xz, along)) * smoothstep(size * 0.8, size * 2.6, dist) * mix(0.35, 1.0, r2.y)
				* smoothstep(1.0, 0.7, abs(rel.y) * 2.0);
		float open = 0.0;
		for (int i = 0; i < 5; i++) {
			open += wx_rain_open(centre + (i == 4 ? vec3(0.0) : axis * (float(i) - 1.5) * size * 0.5), 0.3) / 5.0;
		}
		fade *= open * open * smoothstep(0.80, 0.45, abs(dot(axis, to_eye / dist)));
		float curl = wx_noise(vec2(VERTEX.x * 2.2 + r.y * 70.0 - t * 0.35, r.z * 40.0)) - 0.5;
		centre += axis * VERTEX.x * size * mix(2.0, 3.6, r2.z) + side * (VERTEX.y * (0.4 + 0.4 * r.z) + curl * 0.45) * size;
		soft = 1.3;
	} else {
		float life = kind == 0 ? mix(1.1, 2.8, r.z) : mix(2.2, 4.5, r.z);
		float clock = t / life + r.x * 19.0;
		float cycle = floor(clock);
		float age = clock - cycle;
		uint turn_id = uint(int(cycle) & 0xffff);
		vec3 place = wx_hash3(uvec3(uint(INSTANCE_ID), turn_id, 33u + uint(kind)));
		vec3 own = wx_hash3(uvec3(turn_id, uint(INSTANCE_ID), 71u + uint(kind)));
		seed = own.xy;
		// Neighbours turn the same way, places further off another.
		float pace = speed * mix(0.28, 0.85, own.x) * (kind == 0 ? 1.0 : 0.7);
		float travel = pace * life;
		// Every one repeats in a square of its own size, so they are densest near the camera yet fixed in the world.
		float square = box.x * (kind == 0 ? mix(0.35, 1.3, r2.z) : mix(0.6, 1.2, r2.z));
		vec2 middle = focus.xz - along * travel * 0.5;
		vec2 rel = fract(place.xy - middle / square) - 0.5;
		vec2 from = middle + rel * square;
		float turn = (wx_noise(from * 0.11 + 210.0) - 0.5) * 1.2 + (own.y - 0.5) * 0.45;
		along = wx_turned(along, turn);
		vec2 id = own.yz;
		float s = travel * age;
		float half_length = kind == 0 ? 0.0 : mix(0.9, 3.6, own.x * own.x);
		float here = s + (kind == 0 ? 0.0 : VERTEX.x * 2.0 * half_length);
		float powder;
		vec2 g = glide(from, along, id, here, -half_length, max(travel, 0.5) + half_length, powder);
		vec2 at = path(from, along, here, id);
		vec2 ahead = path(from, along, here + 0.05, id);
		vec3 axis = normalize(vec3(ahead.x - at.x, 0.0, ahead.y - at.y));
		centre = vec3(at.x, g.x, at.y);
		fade = opacity * powder * g.y * (1.0 - smoothstep(0.7, 1.0, max(abs(rel.x), abs(rel.y)) * 2.0));
		fade *= smoothstep(0.0, 0.2, age) * smoothstep(1.0, 0.65, age) * wx_inside(at);
		float gust = gust_at(path(from, along, s, id), along);
		if (kind == 0) {
			// Most of them creep. A few are lifted once, in one long low arc.
			float lift = 0.012 + (0.03 + 0.45 * own.z * own.z * own.z * own.z) * (0.25 + strength);
			float arc = sin(age * PI);
			centre.y += 0.006 + lift * arc * arc;
			float local = surface(at).r + 0.004;
			centre.y += clamp(local - centre.y, 0.0, 0.1) * smoothstep(0.2, 0.1, local - centre.y);
			to_eye = CAMERA_POSITION_WORLD - centre;
			float dist = length(to_eye);
			float pixel = wx_pixel(dist, PROJECTION_MATRIX[1][1], VIEWPORT_SIZE.y);
			float size = mix(0.0018, 0.0066, place.z * place.z);
			float wide = max(size, pixel * 0.9);
			// In a light breeze only a few go, in little runs. More wind lifts more of them.
			fade *= smoothstep(0.64 - 0.34 * strength, 0.84 - 0.24 * strength, gust + (r2.y - 0.5) * 0.2) * pow(size / wide, 1.2);
			fade *= smoothstep(0.15, 0.4, dist);
			vec3 side = normalize(cross(axis, to_eye));
			centre += side * VERTEX.x * wide * 2.0 + axis * VERTEX.y * (wide * 2.0 + pace * 0.006);
			soft = 0.0;
		} else {
			float tall = mix(0.14, 0.62, own.z * own.z) * (0.5 + 0.7 * strength);
			tall *= 0.55 + 0.9 * wx_noise(vec2(here * 0.9 + own.x * 31.0, own.y * 47.0));
			centre.y += tall * 0.34;
			to_eye = CAMERA_POSITION_WORLD - centre;
			float dist = length(to_eye);
			vec3 side = normalize(cross(axis, to_eye));
			// Seen along the wind a ribbon would be a sliver.
			fade *= smoothstep(0.42 - 0.14 * strength, 0.80, gust) * smoothstep(0.94, 0.68, abs(dot(axis, to_eye / dist)))
					* smoothstep(1.2, 4.0, dist) * mix(0.4, 1.2, place.z);
			centre += side * VERTEX.y * tall;
			soft = 0.18;
		}
	}
	VERTEX = fade < 0.004 ? vec3(0.0) : (VIEW_MATRIX * vec4(centre, 1.0)).xyz;
	NORMAL = normalize((VIEW_MATRIX * vec4(to_eye, 0.0)).xyz);
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float a;
	if (kind == 0) {
		a = smoothstep(1.0, 0.25, length(p));
	} else {
		// Torn smoke: noise bent by noise, streaming a little faster than the sheet itself moves.
		vec2 q = vec2(p.x * (kind == 1 ? 2.6 : 1.3) - wx_rates.w * (0.35 + 0.4 * seed.x), p.y * 1.6) + seed * 83.0;
		vec2 bend = vec2(wx_noise(q * 1.3 + 11.0), wx_noise(q * 1.3 + 47.0)) - 0.5;
		float n = wx_noise(q * 1.7 + bend * 1.6) * 0.5 + wx_noise(q * 3.9 + bend * 2.4 + 5.0) * 0.3 + wx_noise(q * 9.0 + bend * 3.0) * 0.2;
		vec2 far = vec2(p.x, p.y + (bend.x) * 0.5);
		float body = smoothstep(1.0, 0.15, length(far));
		a = smoothstep(0.22, 1.0, n * (0.5 + 0.7 * body)) * body;
		float raw = textureLod(depth_tex, SCREEN_UV, 0.0).r;
		vec4 behind = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, raw, 1.0);
		a *= smoothstep(0.0, soft, VERTEX.z - behind.z / behind.w);
	}
	ALPHA = clamp(a * fade, 0.0, 1.0);
	ALBEDO = vec3(0.95, 0.97, 1.0);
	EMISSION = wx_sky.rgb * 1.25;
}

void light() {
	DIFFUSE_LIGHT += LIGHT_COLOR * ATTENUATION * wx_scatter(LIGHT, VIEW, 0.32, 0.9, 6.0) * (LIGHT_IS_DIRECTIONAL ? 0.6 : 1.0);
}
