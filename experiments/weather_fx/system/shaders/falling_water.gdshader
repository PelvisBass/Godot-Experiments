shader_type spatial;
// Rain and hail in the air. Every instance finds its own place from its number: a box that wraps
// around the camera, scrolled by how far the rain has fallen. Nothing is simulated or stored.
render_mode skip_vertex_transform, blend_mix, depth_draw_never, cull_disabled, ambient_light_disabled, shadows_disabled;

#include "weather_particles.gdshaderinc"

uniform int kind = 0;              // 0 one drop, 1 a tuft of drops, 2 a far curtain, 3 hail
uniform vec3 focus;
uniform vec3 box = vec3(14.0, 10.0, 14.0);
uniform vec3 phase[4];             // how far each speed class has fallen, in boxes
uniform vec3 camera_velocity;
uniform float shutter = 0.022;
uniform float width = 0.0022;
uniform vec2 card = vec2(0.5, 0.8);
uniform float opacity = 0.5;
uniform float bias = 0.05;

varying float fade;
varying flat float seed;
varying vec3 world_pos;

void vertex() {
	vec3 r = wx_hash3(uvec3(uint(INSTANCE_ID), uint(kind) + 11u, 5u));
	vec3 r2 = wx_hash3(uvec3(uint(INSTANCE_ID), uint(kind) + 3u, 77u));
	int group = INSTANCE_ID & 3;
	vec3 rel = fract(r + phase[group]) - 0.5;
	vec3 centre = focus + rel * box;
	seed = r2.x;
	float speed = wx_fall.w * (0.82 + 0.12 * float(group));
	vec3 velocity = wx_fall.xyz * speed;
	vec3 streak = (velocity - camera_velocity) * shutter;
	vec3 to_eye = CAMERA_POSITION_WORLD - centre;
	float dist = length(to_eye);
	float len = max(length(streak), 0.004);
	vec3 axis = streak / len;
	float w = width * (0.7 + 0.7 * r2.y);
	float edge = max(abs(rel.x), abs(rel.z)) * 2.0;
	fade = opacity * (1.0 - smoothstep(0.75, 1.0, edge)) * smoothstep(1.0, 0.8, abs(rel.y) * 2.0);
	if (kind == 0 || kind == 3) {
		// Never thinner than a pixel: fade instead, or thin streaks shimmer.
		float pixel = wx_pixel(dist, PROJECTION_MATRIX[1][1], VIEWPORT_SIZE.y);
		float drawn = max(w, pixel * 1.15);
		fade *= pow(w / drawn, 0.75) * smoothstep(0.25, 0.8, dist);
		w = drawn;
		len = kind == 3 ? max(len * 0.35, w) : len;
	} else {
		axis = -wx_fall.xyz;
		w = card.x;
		len = card.y;
		fade *= smoothstep(card.x * 2.0, card.x * 6.0, dist);
	}
	vec3 side = normalize(cross(axis, to_eye));
	world_pos = centre + side * VERTEX.x * w + axis * VERTEX.y * len;
	// Under a roof there is no rain. Drops test once, wide cards test every pixel.
	if (fade <= 0.0 || ((kind == 0 || kind == 3) && wx_rain_open(centre, bias) < 0.5)) {
		world_pos = centre;
	}
	VERTEX = (VIEW_MATRIX * vec4(world_pos, 1.0)).xyz;
	NORMAL = normalize((VIEW_MATRIX * vec4(to_eye, 0.0)).xyz);
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float a;
	if (kind == 0) {
		a = (1.0 - p.x * p.x) * smoothstep(1.0, 0.55, abs(p.y));
	} else if (kind == 3) {
		a = smoothstep(1.0, 0.7, length(p)) * 1.6;
	} else {
		// Many thin streaks on one card, each with its own length and place.
		float lanes = kind == 1 ? 84.0 : 150.0;
		float x = UV.x * lanes;
		float id = floor(x);
		float h = wx_hash(vec2(id, floor(seed * 4096.0)));
		float rows = kind == 1 ? 3.0 : 7.0;
		float y = UV.y * rows + h * 9.0;
		float g = wx_hash(vec2(id + floor(y) * 57.0, floor(seed * 911.0)));
		float part = fract(y);
		a = smoothstep(0.5, 0.1, abs(fract(x) - 0.5)) * smoothstep(0.0, 0.2, part) * smoothstep(0.75, 0.4, part);
		a *= smoothstep(0.62, 0.9, g);
		// Streaks finer than a pixel become an even veil instead of dots.
		a = mix(a, 0.07, smoothstep(0.35, 0.9, max(fwidth(UV.x) * lanes, fwidth(UV.y) * rows * 2.0)));
		if (kind == 2) {
			a = a * 0.6 + 0.16 * wx_noise(vec2(UV.x * 6.0 + seed * 91.0, UV.y * 1.7));
		}
		a *= smoothstep(1.0, 0.45, abs(p.x)) * smoothstep(1.0, 0.4, abs(p.y));
		a *= wx_rain_open(world_pos, bias);
	}
	ALPHA = clamp(a * fade, 0.0, 1.0);
	ALBEDO = vec3(1.0);
	EMISSION = wx_sky.rgb * (kind == 3 ? 1.5 : 1.0);
}

void light() {
	// Water sends most light onwards, so rain shows best against a lamp.
	float through = clamp(dot(-LIGHT, VIEW), 0.0, 1.0);
	float phase_value = 0.045 + 0.85 * pow(through, 10.0) + 0.10 * through;
	DIFFUSE_LIGHT += LIGHT_COLOR * ATTENUATION * phase_value * (LIGHT_IS_DIRECTIONAL ? 0.35 : 1.0) / PI;
}
