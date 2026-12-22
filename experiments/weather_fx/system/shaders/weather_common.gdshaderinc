// Shared state of WeatherFX for spatial shaders. WeatherFX registers these globals when it starts,
// so nothing has to be added to the project settings.

// Ground maps. They wrap around the world: read them at wx_uv(xz), and only where wx_inside(xz) > 0.
global uniform sampler2D wx_cover_tex : filter_nearest, repeat_enable; // height of what is on top (m)
global uniform sampler2D wx_snow_tex : filter_linear, repeat_enable;   // r height of the snow surface, g its depth (m), ba the same with roofs looked through
global uniform sampler2D wx_look_tex : filter_linear, repeat_enable;   // r wetness, g puddle, b pressed snow, a how near a roof is
global uniform vec4 wx_rect;     // xy world xz of the map corner, z extent (m), w 1 / extent
// The view along falling rain: distance to the first thing hit (m).
global uniform sampler2D wx_rain_tex : filter_nearest, repeat_disable;
global uniform mat4 wx_rain_matrix;
global uniform sampler2D wx_ripple_tex : filter_linear, repeat_enable;
global uniform vec4 wx_ground;   // open ground: x wetness, y water, z snow depth (m), w ice
global uniform vec4 wx_rates;    // x rain, y snow, z hail (0..1), w weather clock (s)
global uniform vec4 wx_fall;     // xyz direction rain falls in, w speed (m/s)
global uniform vec4 wx_wind;     // xyz wind at the camera (m/s), w puddle amount
global uniform vec4 wx_settled;  // xyz wx_fall without gusts, the direction of the rain map; w heading of the snow ripples
global uniform vec4 wx_sky;      // rgb light from the sky on falling water and snow, w puddle scale (m)

const float NEAR_ROOF = 4.0;     // metres over which wx_look_tex.a fades, as in ground_memory.glsl

// True while the scene is drawn for the maps, where only its shape counts. Pass CAMERA_VISIBLE_LAYERS.
// Those cameras are the ones that leave out Precipitation.FX_LAYER.
bool wx_capturing(uint visible_layers) {
	return (visible_layers & (1u << 19u)) == 0u;
}

float wx_hash(vec2 p) {
	uvec2 q = uvec2(ivec2(p)) * uvec2(1597334673u, 3812015801u);
	uint n = (q.x ^ q.y) * 1597334673u;
	n = n ^ (n >> 15u);
	return float((n * 2246822519u) >> 8u) / 16777215.0;
}

float wx_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = p - i;
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(wx_hash(i), wx_hash(i + vec2(1.0, 0.0)), f.x),
			mix(wx_hash(i + vec2(0.0, 1.0)), wx_hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

// Same function as hollow_noise() in ground_memory.glsl.
float wx_hollow(vec2 xz) {
	vec2 q = xz / wx_sky.w;
	float n = wx_noise(q) * 0.55 + wx_noise(q * 2.13 + 17.3) * 0.28 + wx_noise(q * 4.7 + 5.1) * 0.17;
	return clamp((n - 0.28) / 0.44, 0.0, 1.0);
}

vec3 wx_hash3(uvec3 v) {
	v = v * 1664525u + 1013904223u;
	v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
	v = v ^ (v >> uvec3(16u));
	v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
	return vec3(v & uvec3(0xffffu)) / 65535.0;
}

// Slope of the grain and lumps in a snow surface. Painted and raised snow share it, so they match.
vec2 wx_snow_grain(vec2 xz, float dist) {
	vec2 grain = vec2(wx_noise(xz * 160.0), wx_noise(xz * 160.0 + 57.0)) - 0.5;
	vec2 lumps = vec2(wx_noise(xz * 38.0), wx_noise(xz * 38.0 + 23.0)) - 0.5;
	return (grain * 0.45 * (1.0 - smoothstep(1.5, 7.0, dist)) + lumps * 0.20) * (1.0 - smoothstep(4.0, 22.0, dist));
}

// Where the first thin snow lies and deeper snow begins, 0..1.
float wx_patches(vec3 world) {
	return wx_noise(world.xz * 3.1 + world.y * 2.0) * 0.45 + wx_noise(world.xz * 11.0 - world.y * 7.0) * 0.3
			+ wx_noise(world.xz * 41.0 + world.y * 31.0) * 0.25;
}

vec2 wx_uv(vec2 xz) {
	return xz * wx_rect.w;
}

// 1 inside a map, 0 at its border.
float wx_border(vec2 uv) {
	vec2 e = min(uv, 1.0 - uv);
	return smoothstep(0.0, 0.06, min(e.x, e.y));
}

// 1 inside the ground maps around the camera, 0 at their border and beyond.
float wx_inside(vec2 xz) {
	return wx_border((xz - wx_rect.xy) * wx_rect.w);
}

// Can falling rain get here? One tap, for things in the air.
float wx_rain_open(vec3 world, float bias) {
	vec3 m = (wx_rain_matrix * vec4(world, 1.0)).xyz;
	if (any(lessThan(m.xy, vec2(0.0))) || any(greaterThan(m.xy, vec2(1.0)))) {
		return 1.0;
	}
	return step(m.z - bias, textureLod(wx_rain_tex, m.xy, 0.0).r);
}

// The same with a soft edge, for surfaces. `dither` 0..1 turns the kernel.
float wx_rain_open_soft(vec3 world, float dither) {
	vec3 m = (wx_rain_matrix * vec4(world, 1.0)).xyz;
	float inside = wx_border(m.xy);
	if (inside <= 0.0) {
		return 1.0;
	}
	float reach = 3.2 / float(textureSize(wx_rain_tex, 0).x);
	float open = 0.0;
	for (int i = 0; i < 8; i++) {
		float a = (float(i) + dither) * 2.399963;
		float r = sqrt((float(i) + 0.5) / 8.0) * reach;
		open += step(m.z - 0.10, textureLod(wx_rain_tex, m.xy + vec2(cos(a), sin(a)) * r, 0.0).r);
	}
	return mix(1.0, open / 8.0, inside);
}
