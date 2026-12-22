shader_type spatial;
// Lying snow with real depth: nested rings of a grid around the camera, laid over the height that
// ground_memory.glsl worked out. It needs nothing from the meshes below it.
render_mode skip_vertex_transform, cull_back, diffuse_burley;

#include "weather_common.gdshaderinc"

uniform vec2 centre;               // snapped to twice the cell size of this ring
uniform float cell = 0.05;
uniform float half_cells = 64.0;
uniform vec3 colour : source_color = vec3(0.93, 0.95, 0.975);
uniform float sparkle = 1.0;
uniform bool under = false;        // draws the snow that lies below roofs instead

const float THIN = 0.032;          // up to this depth the snow is only painted on the surfaces

varying vec3 world_pos;
varying float base;                // height of what the snow lies on

// Height of the snow surface and its depth, on top or below roofs.
vec2 snow_at(vec2 uv) {
	vec4 s = textureLod(wx_snow_tex, uv, 0.0);
	return under ? s.ba : s.rg;
}

bool near_roof(vec2 uv, float reach) {
	return textureLod(wx_look_tex, uv, 0.0).a > 1.0 - min(reach / NEAR_ROOF, 0.98);
}

// How far from a roof the snow below it is drawn (m).
float under_reach() {
	return max(6.5 * wx_rect.z / float(textureSize(wx_snow_tex, 0).x), cell * 2.5);
}

// Cubic B-spline, so prints and drifts stay round at any distance.
float smooth_height(vec2 xz) {
	float n = float(textureSize(wx_snow_tex, 0).x);
	vec2 p = wx_uv(xz) * n - 0.5;
	vec2 i = floor(p);
	vec2 f = p - i;
	vec2 w0 = (1.0 - f) * (1.0 - f) * (1.0 - f) / 6.0;
	vec2 w1 = (4.0 - 6.0 * f * f + 3.0 * f * f * f) / 6.0;
	vec2 w3 = f * f * f / 6.0;
	vec2 w2 = 1.0 - w0 - w1 - w3;
	vec2 g0 = w0 + w1;
	vec2 g1 = w2 + w3;
	vec2 a = (i - 0.5 + w1 / g0) / n;
	vec2 b = (i + 1.5 + w3 / g1) / n;
	return g0.y * (g0.x * snow_at(vec2(a.x, a.y)).r + g1.x * snow_at(vec2(b.x, a.y)).r)
			+ g1.y * (g0.x * snow_at(vec2(a.x, b.y)).r + g1.x * snow_at(vec2(b.x, b.y)).r);
}

void vertex() {
	vec2 g = VERTEX.xz;
	vec2 xz = centre + g * cell;
	// Near the rim of a ring, odd vertices slide onto the coarser grid outside it.
	float rim = max(abs(g.x), abs(g.y)) / half_cells;
	float morph = clamp((rim - 0.8) / 0.15, 0.0, 1.0);
	vec2 odd = fract(g * 0.5) * 2.0;
	xz -= odd * cell * morph;
	vec2 uv = wx_uv(xz);
	vec2 s = snow_at(uv);
	if (!under) {
		// Beside a drop, filtering would invent a height halfway down. Take one side or the other.
		vec4 h = textureGather(wx_cover_tex, uv);
		if (max(max(h.x, h.y), max(h.z, h.w)) - min(min(h.x, h.y), min(h.z, h.w)) > 0.24) {
			float n = float(textureSize(wx_snow_tex, 0).x);
			s = snow_at((floor(uv * n) + 0.5) / n);
		}
	}
	base = s.r - s.g;
	// The surface rises out of the ground where the painted snow has become closed, so no edge shows.
	float y = s.r - THIN * (1.0 - smoothstep(THIN, THIN * 4.0, s.g));
	world_pos = vec3(xz.x, y, xz.y);
	VERTEX = (VIEW_MATRIX * vec4(world_pos, 1.0)).xyz;
	if (under && !near_roof(uv, under_reach() + cell * 3.0)) {
		VERTEX = vec3(0.0 / 0.0); // Most of these rings are not needed. The GPU drops triangles without a place.
	}
	NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
}

void fragment() {
	if (wx_inside(world_pos.xz) < 0.3) {
		discard;
	}
	vec2 uv = wx_uv(world_pos.xz);
	vec2 s = snow_at(uv);
	// Beside a roof the upper surface jumps up to it, so there the other set of rings draws the ground too.
	// smooth_height() sees the jump from three texels away, more across corners.
	float map_texel = wx_rect.z / float(textureSize(wx_snow_tex, 0).x);
	if (under) {
		if (!near_roof(uv, under_reach())) {
			discard;
		}
	} else if (abs(world_pos.y - textureLod(wx_snow_tex, uv, 0.0).b) < 0.25 && near_roof(uv, 4.5 * map_texel)) {
		discard;
	}
	// Triangles that would hang between a roof and the ground.
	vec3 on_base = vec3(world_pos.x, base, world_pos.z);
	vec3 face = cross(dFdy(on_base), dFdx(on_base));
	float steepness = length(face.xz) / max(abs(face.y), 1e-9);
	if (steepness * cell > 0.22 + cell * 0.9) {
		discard;
	}
	float dist = length(VERTEX);
	if (s.g < THIN + wx_patches(world_pos) * 0.014) {
		discard;
	}
	float e = max(map_texel, dist * 0.002);
	float c = smooth_height(world_pos.xz);
	float hx = smooth_height(world_pos.xz + vec2(e, 0.0)) - c;
	float hz = smooth_height(world_pos.xz + vec2(0.0, e)) - c;
	vec2 slope = clamp(vec2(hx, hz) / e, vec2(-1.6), vec2(1.6));
	// Wind-packed ripples and grain.
	vec2 wind_dir = vec2(cos(wx_settled.w), sin(wx_settled.w)); // chosen when the snow began, or the pattern would swim
	vec2 along = vec2(dot(world_pos.xz, wind_dir), dot(world_pos.xz, vec2(-wind_dir.y, wind_dir.x)));
	vec2 q = vec2(along.x * 5.0, along.y * 1.6);
	float r0 = wx_noise(q);
	slope += wind_dir * (wx_noise(q + vec2(0.35, 0.0)) - r0) * 0.22 * smoothstep(THIN, 0.12, s.g) * (1.0 - smoothstep(12.0, 45.0, dist));
	slope += wx_snow_grain(world_pos.xz, dist);
	vec3 n = normalize(vec3(-slope.x, 1.0, -slope.y));
	vec4 look = textureLod(wx_look_tex, uv, 0.0);
	float packed_snow = under && textureLod(wx_cover_tex, uv, 0.0).r - world_pos.y > 0.4 ? 0.0 : look.b;
	float melting = smoothstep(0.3, 1.0, look.r) * 0.35;

	vec3 tint = mix(vec3(0.86, 0.89, 0.93), colour, smoothstep(THIN, 0.12, s.g)) * mix(1.0, 0.86, packed_snow) * mix(1.0, 0.8, melting);
	// Hollows gather blue light that has travelled through snow.
	float hollow = clamp((s.r - c) * -14.0, 0.0, 1.0);
	tint *= mix(vec3(1.0), vec3(0.80, 0.90, 1.0), max(hollow, packed_snow * 0.55));
	ALBEDO = tint;
	ROUGHNESS = mix(0.78, 0.5, max(packed_snow * 0.6, melting * 2.0));
	SPECULAR = 0.35;
	BACKLIGHT = vec3(0.10, 0.13, 0.17) * smoothstep(THIN, 0.16, s.g);
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);

	// Crystals that catch the light one at a time.
	if (dist < 14.0) {
		vec2 k = world_pos.xz * 210.0;
		vec3 h = wx_hash3(uvec3(ivec3(ivec2(floor(k)), 3)));
		vec3 facet = normalize(vec3(h.x - 0.5, 0.55, h.y - 0.5));
		vec3 view = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);
		float glint = pow(clamp(dot(reflect(-view, facet), normalize(vec3(0.35, 0.8, 0.2))), 0.0, 1.0), 220.0);
		float dot_mask = smoothstep(0.4, 0.1, length(fract(k) - 0.5)) * step(0.72, h.z);
		EMISSION = wx_sky.rgb * glint * dot_mask * 9.0 * sparkle * (1.0 - smoothstep(6.0, 14.0, dist));
	}
}
