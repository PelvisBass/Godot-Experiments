#[compute]
#version 450

// What the weather has left behind on the topmost surface around the camera.
// The maps wrap around: a texel belongs to the same place in the world for as long as that place is in reach,
// so nothing has to be moved when the camera does and everything is updated in place.
//
// field: r wetness 0..1, g water collected 0..1, b snow depth (m), a how far the snow is pressed down 0..1
// cover: height of the surface the field belongs to
// under: the same for the floor below roofs. r snow blown in (m, -1 = not under a roof), g its depth with the
//        slope down from the snow outside, b how far the floor is below the cover (m), a pressed 0..1
// The rest is only for drawing:
// snow:  r height of the snow surface, g visible depth (m), ba the same when roofs are looked through
// look:  r wetness, g puddle depth, b pressed, a how near a roof is, 1 below it and 0 from NEAR_ROOF metres on

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

struct Stamp {
	vec4 a;   // xyz start, w radius
	vec4 b;   // xyz end, w pressure 0..1
};

layout(set = 0, binding = 0, std430) restrict readonly buffer Params {
	mat4 rain_matrix;
	vec4 window;    // xy the first texel in reach, counted from the world origin, zw the same in the last pass
	vec4 grid;      // x texel (m), y texel of the rain map (uv), z stamp count, w deepest snow (m)
	vec4 falling;   // x rain 0..1, y snow (m/s), z dt, w unused
	vec4 climate;   // open-ground values: x wetness, y water, z snow (m), w unused
	vec4 rates;     // per second: x soak, y dry, z puddle fill, w puddle drain
	vec4 rates2;    // x melt (m/s), y how long prints last, z puddle scale, w puddle amount
	vec4 wind;      // xy direction, z drift strength, w unused
	Stamp stamps[64];
} P;

layout(set = 0, binding = 1) uniform sampler2D cover_tex;
layout(set = 0, binding = 2) uniform sampler2D rain_tex;
// 32 bits: what falls in one frame is less than a half float can add to deep snow.
layout(rgba32f, set = 0, binding = 3) uniform image2D field;
layout(r32f, set = 0, binding = 4) uniform image2D cover;
layout(rgba32f, set = 0, binding = 5) uniform image2D under;
layout(rgba32f, set = 0, binding = 6) uniform restrict writeonly image2D snow;
layout(rgba8, set = 0, binding = 7) uniform image2D look;

const float ROOF = 0.6;        // higher above its neighbour than this, a texel covers a floor
const float NEAR_ROOF = 4.0;   // as in weather_common.gdshaderinc
const float EMPTY = -9000.0;   // the cover map is below this where there is nothing
const float UNKNOWN = -15000.0; // and the cover is below this where the map holds nothing yet

ivec2 wrap(ivec2 texel, int size) {
	return ivec2(mod(vec2(texel), float(size)));
}

bool within(ivec2 p, int size) {
	return all(greaterThanEqual(p, ivec2(0))) && all(lessThan(p, ivec2(size)));
}

// The same noise is in weather_common.gdshaderinc, for ground beyond this map.
float hash(vec2 p) {
	uvec2 q = uvec2(ivec2(p)) * uvec2(1597334673u, 3812015801u);
	uint n = (q.x ^ q.y) * 1597334673u;
	n ^= n >> 15;
	return float(n * 2246822519u >> 8) / 16777215.0;
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = p - i;
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}

float hollow_noise(vec2 xz) {
	vec2 q = xz / P.rates2.z;
	float n = vnoise(q) * 0.55 + vnoise(q * 2.13 + 17.3) * 0.28 + vnoise(q * 4.7 + 5.1) * 0.17;
	return clamp((n - 0.28) / 0.44, 0.0, 1.0);
}

float cover_at(ivec2 p) {
	return texelFetch(cover_tex, clamp(p, ivec2(0), textureSize(cover_tex, 0) - 1), 0).r;
}

// Does precipitation get to this place? 1 outside the rain map.
float reached(vec3 p, vec2 offset) {
	vec3 m = (P.rain_matrix * vec4(p, 1.0)).xyz;
	if (any(lessThan(m.xy, vec2(0.0))) || any(greaterThan(m.xy, vec2(1.0)))) {
		return 1.0;
	}
	return step(m.z - 0.18, textureLod(rain_tex, m.xy + offset, 0.0).r);
}

float rain_reaches(vec3 p) {
	float open = 0.0;
	for (int i = 0; i < 4; i++) {
		open += reached(p, (vec2(i & 1, i >> 1) - 0.5) * 2.0 * P.grid.y);
	}
	return open * 0.25;
}

// The share of the snow that gets to a floor, soft because real wind never blows from one side only.
float blown_in(vec3 p) {
	float open = 0.0;
	for (int i = 0; i < 12; i++) {
		float a = float(i) * 2.399963;
		float r = sqrt((float(i) + 0.5) / 12.0) * 0.95;
		open += reached(p + vec3(cos(a) * r, 0.08, sin(a) * r), vec2(0.0));
	}
	return open / 12.0;
}

// Pressed snow keeps a white floor if there was enough of it.
float pressed_depth(float depth, float pressed) {
	float left = max(depth * 0.16, min(depth, 0.045 * smoothstep(0.035, 0.09, depth)));
	return mix(depth, left, pressed);
}

// How far the stamps press at a place, and the rim they push up.
vec2 stamp_at(vec3 here, float depth, float texel) {
	vec2 result = vec2(0.0);
	for (int i = 0; i < int(P.grid.z); i++) {
		vec3 a = P.stamps[i].a.xyz;
		vec3 b = P.stamps[i].b.xyz;
		float radius = max(P.stamps[i].a.w, texel * 1.7); // or the map could not hold it
		vec2 ab = b.xz - a.xz;
		float t = clamp(dot(here.xz - a.xz, ab) / max(dot(ab, ab), 1e-6), 0.0, 1.0);
		vec3 c = mix(a, b, t);
		if (c.y - here.y > depth + radius || c.y < here.y - 0.6) {
			continue;
		}
		float dist = distance(here.xz, c.xz) / radius;
		result.x = max(result.x, P.stamps[i].b.w * (1.0 - smoothstep(0.72, 1.0, dist)));
		result.y = max(result.y, smoothstep(0.85, 1.05, dist) * (1.0 - smoothstep(1.05, 1.5, dist)));
	}
	return result;
}

vec2 around(int i) {
	return vec2(cos(float(i) * 0.7853982), sin(float(i) * 0.7853982));
}

// How far the wind heaps snow up at a place: more in the lee of tall things, unevenly in the open.
float drifting(ivec2 p, float h, vec2 xz, float texel) {
	float lee = 0.0;
	for (int k = 1; k <= 4; k++) {
		float reach = float(k * k) * 0.22;
		float rise = cover_at(p - ivec2(round(P.wind.xy * reach / texel))) - h;
		lee = max(lee, smoothstep(0.15, 1.2, rise) * (1.0 - reach / 4.5));
	}
	float bank = cover_at(p + ivec2(round(P.wind.xy * 0.7 / texel))) - h;
	return 1.0 + P.wind.z * (lee * 1.3 + smoothstep(0.2, 1.0, bank) * 0.6 + (vnoise(xz * 0.35 + 31.0) - 0.5) * 0.7);
}

// Snow rounds off towards an edge that drops away: no deeper than it can stand this close to one.
float edge_limit(ivec2 p, float h, float texel) {
	float limit = 1e3;
	for (int i = 0; i < 8; i++) {
		vec2 dir = around(i) / texel;
		for (float away = texel; away < 0.40; away += texel) {
			if (h - cover_at(p + ivec2(round(dir * away))) > 0.22) {
				limit = min(limit, max(away - 0.062, 0.2 * texel) * 1.1);
				break;
			}
		}
	}
	return limit;
}

// How much lower a place is than what is around it, and the mean height close by.
vec2 lie_of_land(ivec2 p, float h, float texel) {
	float dip = 0.0;
	float mean_h = 0.0;
	for (int i = 0; i < 8; i++) {
		dip += clamp(cover_at(p + ivec2(round(around(i) * 1.3 / texel))) - h, -0.06, 0.06);
		float near_h = cover_at(p + ivec2(round(around(i) * max(0.2 / texel, 1.0))));
		mean_h += abs(near_h - h) < 0.2 ? near_h : h;
	}
	return vec2(dip, mean_h) / 8.0;
}

void main() {
	ivec2 p = ivec2(gl_GlobalInvocationID.xy);
	int size = imageSize(field).x;
	if (!within(p, size)) {
		return;
	}
	float texel = P.grid.x;
	ivec2 place = p + ivec2(P.window.xy);
	ivec2 moved = ivec2(P.window.xy - P.window.zw);
	ivec2 slot = wrap(place, size);
	vec2 xz = (vec2(place) + 0.5) * texel;
	float h = cover_at(p);
	float dt = P.falling.z;
	float fresh = P.falling.y * dt;

	// Slope from the gentler side of each axis, so the ground beside a wall still counts as flat.
	float l = cover_at(p - ivec2(1, 0)), r = cover_at(p + ivec2(1, 0));
	float u = cover_at(p - ivec2(0, 1)), d = cover_at(p + ivec2(0, 1));
	float gx = abs(h - l) < abs(r - h) ? h - l : r - h;
	float gz = abs(h - u) < abs(d - h) ? h - u : d - h;
	float flatness = 1.0 / sqrt(1.0 + (gx * gx + gz * gz) / (texel * texel));
	float holds_snow = smoothstep(0.55, 0.8, flatness);
	float open = rain_reaches(vec3(xz.x, h, xz.y));

	vec4 f = vec4(0.0);
	vec4 un = vec4(-1.0, 0.0, 0.0, 0.0);
	float was = UNKNOWN - 1.0;
	if (within(p + moved, size)) {
		was = imageLoad(cover, slot).r;
	}
	bool known = was > UNKNOWN;
	if (known) {
		f = imageLoad(field, slot);
		un = imageLoad(under, slot);
	}
	bool fresh_start = !known || (was < EMPTY && h > EMPTY);
	bool white = f.b > 0.0 || un.r > 0.0 || fresh > 0.0 || P.climate.z > 0.0;
	float drift = white ? drifting(p, h, xz, texel) : 1.0;
	if (fresh_start) {
		f = vec4(P.climate.xy * open, P.climate.z * holds_snow * drift, 0.0);
	} else if (abs(was - h) > 0.25) {
		f = vec4(0.0); // Something came or went. What it leaves was sheltered: dry and bare.
	}

	float rain = P.falling.x * open;
	float melt_speed = P.rates2.x * dt * (1.0 + 2.0 * P.falling.x);
	float melt = min(melt_speed, f.b);
	f.b = max(f.b - melt, 0.0);
	// The limit stops growth. It must not take away what lies there when the wind turns.
	f.b = max(f.b, min(f.b + fresh * holds_snow * drift, P.grid.w * clamp(drift, 0.6, 1.6)));
	f.r += rain * P.rates.x * dt + melt * 25.0;
	f.r -= rain > 0.02 ? 0.0 : P.rates.y * dt * (1.0 - 0.6 * f.g);
	f.r = clamp(f.r, 0.0, 1.0);
	f.g += rain * P.rates.z * dt + melt * 4.0;
	f.g -= rain > 0.05 ? 0.0 : P.rates.w * dt;
	f.g = clamp(f.g, 0.0, 1.0);

	vec2 lie = lie_of_land(p, h, texel);
	float hollow = clamp(hollow_noise(xz) + lie.x * 9.0, 0.0, 1.0);
	float puddle = smoothstep(0.0, 0.3, f.g * P.rates2.w - (1.0 - hollow)) * smoothstep(0.985, 0.998, flatness);

	vec4 surfaces = vec4(h, 0.0, h, 0.0);
	float near_roof = 0.0;
	if (white) {
		// New snow has to fill a print before it is gone.
		f.a = max(f.a - fresh / (P.rates2.y * max(0.86 * f.b, 0.05)), 0.0);
		vec2 stamp = stamp_at(vec3(xz.x, h, xz.y), f.b, texel);
		f.a = max(f.a, stamp.x);
		f.b += stamp.y * min(f.b, 0.12) * 0.05;
		float depth = pressed_depth(min(f.b, edge_limit(p, h, texel)), f.a);
		surfaces.xy = vec2(mix(h, lie.y, smoothstep(0.02, 0.15, depth)) + depth, depth);

		// Is this a roof? The height of the floor spreads inwards from its edge, a texel or more in every pass.
		float floor_sum = 0.0;
		float floors = 0.0;
		float slope_in = 0.0;
		for (int i = 0; i < 8; i++) {
			ivec2 way = ivec2(round(around(i)));
			if (!within(p + way, size) || !within(p + way + moved, size)) {
				continue;
			}
			ivec2 n = wrap(place + way, size);
			float n_cover = imageLoad(cover, n).r;
			if (n_cover < EMPTY) {
				continue;
			}
			float away = length(vec2(way)) * texel;
			near_roof = max(near_roof, imageLoad(look, n).a - away / NEAR_ROOF);
			vec4 n_under = imageLoad(under, n);
			float n_floor = n_cover < h - ROOF ? n_cover : n_cover - n_under.b;
			if (n_floor < h - ROOF) {
				floor_sum += n_floor;
				floors += 1.0;
				// Snow outside slopes down to the floor instead of ending in a cliff.
				slope_in = max(slope_in, n_under.g - away * (0.06 + 2.0 * n_under.g));
			}
		}
		if (floors > 0.0) {
			float ground = floor_sum / floors;
			float share = blown_in(vec3(xz.x, ground, xz.y)) * 0.85;
			un.r = un.r < 0.0 ? P.climate.z * share : max(un.r - melt_speed, 0.0);
			un.r = max(un.r, min(un.r + fresh * share, P.grid.w * share));
			un.g = max(un.r, slope_in);
			un.b = h - ground;
			un.a = max(un.a - fresh * share / (P.rates2.y * max(0.86 * un.g, 0.05)), 0.0);
			un.a = max(un.a, stamp_at(vec3(xz.x, ground, xz.y), un.g, texel).x);
			float visible = pressed_depth(un.g, un.a);
			surfaces.zw = vec2(ground + visible, visible);
			near_roof = 1.0;
		} else {
			un = vec4(-1.0, depth, 0.0, 0.0);
			surfaces.zw = surfaces.xy;
		}
	}

	imageStore(field, slot, f);
	imageStore(cover, slot, vec4(h));
	imageStore(under, slot, un);
	imageStore(snow, slot, surfaces);
	imageStore(look, slot, vec4(f.r, puddle, f.a, near_roof));
}
