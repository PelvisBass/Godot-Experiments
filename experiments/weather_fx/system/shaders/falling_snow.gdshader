shader_type spatial;
// Snowflakes, placed the same way as falling_water.gdshader and stirred by the air.
render_mode skip_vertex_transform, blend_mix, depth_draw_never, cull_disabled, ambient_light_disabled, shadows_disabled;

#include "weather_particles.gdshaderinc"

uniform bool cards = false;        // a card of many small flakes, for the distance
uniform vec3 focus;
uniform vec3 box = vec3(16.0, 10.0, 16.0);
uniform vec3 phase[4];
uniform vec3 camera_velocity;
uniform float shutter = 0.012;
uniform float flake_size = 0.009;
uniform float card_size = 3.0;
uniform float opacity = 0.9;
uniform float bias = 0.1;

varying float fade;
varying flat vec2 seed;
varying vec3 world_pos;
varying float sharpness;

void vertex() {
	vec3 r = wx_hash3(uvec3(uint(INSTANCE_ID), 21u, cards ? 9u : 4u));
	vec3 r2 = wx_hash3(uvec3(uint(INSTANCE_ID), 5u, 31u));
	int group = INSTANCE_ID & 3;
	vec3 rel = fract(r + phase[group]) - 0.5;
	float t = wx_rates.w;
	vec3 sway = vec3(sin(t * (0.7 + r2.x) + r2.y * 40.0), 0.4 * sin(t * (1.1 + r2.y) + r2.z * 31.0),
			cos(t * (0.6 + r2.z) + r2.x * 27.0));
	vec3 centre = focus + rel * box + sway * (cards ? 0.5 : 0.22);
	seed = r2.xy;
	if (cards) {
		centre += wx_fall.xyz * (r2.z - 0.5) * 2.0;
	}
	vec3 to_eye = CAMERA_POSITION_WORLD - centre;
	float dist = length(to_eye);
	float edge = max(abs(rel.x), abs(rel.z)) * 2.0;
	fade = opacity * (1.0 - smoothstep(0.75, 1.0, edge)) * smoothstep(1.0, 0.8, abs(rel.y) * 2.0);
	float pixel = wx_pixel(dist, PROJECTION_MATRIX[1][1], VIEWPORT_SIZE.y);
	float size;
	if (cards) {
		size = card_size * (0.7 + 0.6 * r2.x);
		fade *= smoothstep(card_size, card_size * 2.5, dist);
		// Some of the card may be under a roof. A test per pixel would draw the texels of the rain map.
		float open = 0.0;
		for (int i = 0; i < 7; i++) {
			float a = float(i) * 1.0472;
			vec3 off = i == 6 ? vec3(0.0) : vec3(cos(a), 0.5 * sin(a * 2.0), sin(a)) * size * 0.75;
			open += wx_rain_open(centre + off, bias) / 7.0;
		}
		fade *= open * open;
		sharpness = 1.0;
	} else {
		float s = flake_size * (0.45 + 1.1 * r2.z * r2.z);
		// Close flakes are out of focus: larger and fainter.
		float blur = s * smoothstep(1.6, 0.4, dist) * 1.4;
		size = max(s + blur, pixel * 1.3);
		fade *= pow(s / size, 1.4) * smoothstep(0.35, 1.0, dist);
		sharpness = s / (s + blur * 1.5);
	}
	vec3 streak = (wx_fall.xyz * wx_fall.w - camera_velocity) * shutter;
	float len = length(streak);
	vec3 axis = len > 1e-5 ? streak / len : vec3(0.0, 1.0, 0.0);
	vec3 side = normalize(cross(axis, to_eye));
	vec3 up = normalize(cross(to_eye, side));
	world_pos = centre + side * VERTEX.x * size + up * VERTEX.y * (cards ? size : size + len);
	if (fade < 0.004 || (!cards && wx_rain_open(centre, bias) < 0.5)) {
		world_pos = centre;
	}
	VERTEX = (VIEW_MATRIX * vec4(world_pos, 1.0)).xyz;
	NORMAL = normalize((VIEW_MATRIX * vec4(to_eye, 0.0)).xyz);
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float a;
	if (cards) {
		// Two loose layers of flakes of all sizes, turned differently on every card.
		vec2 q = wx_turned(p, seed.x * TAU);
		a = 0.0;
		for (int i = 0; i < 2; i++) {
			vec2 g = q * (i == 0 ? 9.0 : 15.0) + seed * (57.0 + float(i) * 31.0);
			ivec2 cell = ivec2(floor(g));
			vec3 h = wx_hash3(uvec3(uvec2(cell + 4096), uint(seed.y * 9973.0) + uint(i) * 77u));
			vec3 h2 = wx_hash3(uvec3(uvec2(cell + 9000), uint(seed.x * 9973.0)));
			float r = mix(0.035, 0.13, h.z * h.z);
			vec2 at = fract(g) - 0.5 - (h.xy - 0.5) * (1.0 - 2.0 * r);
			// Finer than a pixel: fainter, not flickering.
			float wide = max(r, fwidth(g.x) * 0.9);
			a += smoothstep(wide, wide * 0.3, length(at)) * step(h2.x, 0.34) * mix(0.35, 1.0, h2.y) * min(r * r / (wide * wide) * 1.6, 1.0);
		}
		a *= smoothstep(1.0, 0.55, length(p));
	} else {
		// Clumped crystals: a ragged disc that softens as it leaves the focus.
		float angle = atan(p.y, p.x) + seed.x * TAU;
		float ragged = 0.72 + 0.16 * sin(angle * 3.0 + seed.y * 9.0) + 0.12 * sin(angle * 7.0 + seed.x * 23.0);
		ragged = mix(0.95, ragged, smoothstep(0.55, 0.95, sharpness));
		a = smoothstep(ragged, ragged * mix(0.0, 0.6, sharpness), length(p));
	}
	ALPHA = clamp(a * fade, 0.0, 1.0);
	ALBEDO = vec3(0.95, 0.97, 1.0);
	EMISSION = wx_sky.rgb * 1.25;
}

void light() {
	DIFFUSE_LIGHT += LIGHT_COLOR * ATTENUATION * wx_scatter(LIGHT, VIEW, 0.32, 0.9, 6.0) * (LIGHT_IS_DIRECTIONAL ? 0.6 : 1.0);
}
