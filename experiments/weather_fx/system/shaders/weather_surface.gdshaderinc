// Makes a surface wet, puddled and dusted with snow. Include it after `shader_type spatial;` and
// call wx_weather_surface() at the end of fragment(). See docs/weather_fx/overview.md.
#include "weather_common.gdshaderinc"

struct WxSurface {
	vec3 albedo;
	float roughness;
	float metallic;
	float specular;
	vec3 normal;   // world space
	float height;  // relief of the material, 0 in the joints, 1 on top
	float snow;    // result: how much of the material the snow hides, 0..1
};

float wx_dither(vec2 pixel) {
	return fract(52.9829189 * fract(dot(pixel, vec2(0.06711056, 0.00583715))));
}

vec2 wx_ripple(vec2 xz, float fade) {
	vec2 a = textureLod(wx_ripple_tex, xz * 0.47, 0.0).rg;
	vec2 b = textureLod(wx_ripple_tex, vec2(xz.y, -xz.x) * 0.31 + 0.37, 0.0).rg;
	return (a + vec2(-b.y, b.x) * 0.3) * fade;
}

// `geometry_normal` is the unbent surface normal in world space, `pixel` is FRAGCOORD.xy.
void wx_weather_surface(inout WxSurface s, vec3 world, vec3 geometry_normal, float view_distance, vec2 pixel) {
	float inside = wx_inside(world.xz);
	float dither = wx_dither(pixel);
	float facing_up = clamp(geometry_normal.y, 0.0, 1.0);
	float on_top = 1.0;           // 0 below something
	float wetness = wx_ground.x;
	float pressed = 0.0;
	float puddle_depth = 0.0;
	float lying = wx_ground.z;    // depth of the snow
	vec2 snow_slope = vec2(0.0);
	if (inside > 0.0) {
		vec2 uv = wx_uv(world.xz);
		vec4 look = textureLod(wx_look_tex, uv, 0.0);
		on_top = mix(1.0, smoothstep(0.45, 0.2, textureLod(wx_cover_tex, uv, 0.0).r - world.y), inside);
		wetness = mix(wetness, look.r, inside * on_top);
		pressed = look.b * inside * on_top;
		puddle_depth = look.g * inside * on_top;
		vec4 snow = textureLod(wx_snow_tex, uv, 0.0);
		float below = snow.a * smoothstep(0.9, 0.6, abs(world.y - snow.b + snow.a)) * inside; // blown in under a roof
		lying = mix(below, mix(lying, snow.g, inside * on_top), on_top);
		if (lying > 0.0 && view_distance < 30.0) {
			// Raised snow is lit by its slope. This has to match where that begins.
			float e = 1.5 / float(textureSize(wx_snow_tex, 0).x);
			vec4 across = textureLod(wx_snow_tex, uv + vec2(e, 0.0), 0.0) - textureLod(wx_snow_tex, uv - vec2(e, 0.0), 0.0);
			vec4 along = textureLod(wx_snow_tex, uv + vec2(0.0, e), 0.0) - textureLod(wx_snow_tex, uv - vec2(0.0, e), 0.0);
			bool upper = on_top > 0.5 && abs(snow.r - snow.b) > 0.3;
			vec2 rise = upper ? vec2(across.g, along.g) : vec2(across.a, along.a);
			snow_slope = clamp(rise / (2.0 * e * wx_rect.z), vec2(-0.8), vec2(0.8)) * inside * smoothstep(30.0, 20.0, view_distance);
		}
	}
	if (inside < 1.0) {
		float far_puddle = smoothstep(0.0, 0.3, wx_ground.y * wx_wind.w - (1.0 - wx_hollow(world.xz)))
				* smoothstep(0.985, 0.998, facing_up);
		puddle_depth = mix(far_puddle, puddle_depth, inside);
	}

	// Rain wets what it can hit. The top of things also remembers, through the field.
	float open = wx_rain_open_soft(world + geometry_normal * 0.05, dither);
	float hit = clamp(dot(geometry_normal, -wx_settled.xyz) * 2.2 + 0.25, 0.0, 1.0);
	float wet = wx_ground.x * open * hit;
	// Water creeps a little way in from the edge of a dry patch, unevenly.
	float ragged = wx_noise(world.xz * 5.0 + world.y * 3.0) * 0.5 + wx_noise(world.xz * 17.0 - world.y * 9.0) * 0.5;
	wet = max(wet, wetness * on_top * smoothstep(0.35, 0.75, facing_up) * open);
	wet = clamp(smoothstep(0.0, 0.75, wet * 1.35 - (1.0 - wet) * ragged * 0.55), 0.0, 1.0);

	// Rough things are porous: water fills the pores, darkens them and adds saturation.
	float porosity = clamp((s.roughness - 0.35) / 0.5, 0.0, 1.0) * (1.0 - s.metallic);
	vec3 soaked = s.albedo * mix(vec3(1.0), s.albedo * 0.55 + 0.34, porosity);
	s.albedo = mix(s.albedo, soaked, wet);
	float film = wet * mix(0.55, 1.0, s.height * 0.4 + 0.6);
	s.roughness = mix(s.roughness, mix(0.16, 0.34, porosity), film);
	s.specular = mix(s.specular, 0.32, film * (1.0 - s.metallic));

	// Runs of water down steep faces.
	float steep = (1.0 - smoothstep(0.35, 0.75, facing_up)) * wet * clamp(wx_rates.x * 2.0, 0.0, 1.0);
	if (steep > 0.01 && view_distance < 25.0) {
		vec3 side = normalize(cross(geometry_normal, vec3(0.0, 1.0, 0.0)) + 1e-4);
		float across = dot(world, side);
		float wander = (wx_noise(vec2(across * 2.0, world.y * 1.6)) - 0.5) * 0.16;
		float lane = (across + wander) * 22.0;
		float id = floor(lane);
		float speed = 0.35 + wx_hash(vec2(id, 7.0)) * 0.9;
		float run = wx_noise(vec2(id * 13.1, world.y * 2.6 + wx_rates.w * speed));
		float body = smoothstep(0.58, 0.8, run) * steep * (1.0 - smoothstep(12.0, 25.0, view_distance));
		float x = fract(lane) - 0.5;
		s.normal = normalize(s.normal + side * x * 1.7 * body * smoothstep(0.5, 0.25, abs(x)));
		s.roughness = mix(s.roughness, 0.05, body * smoothstep(0.5, 0.2, abs(x)));
	}

	// Standing water covers the joints first and the tops of stones last.
	float level = puddle_depth * (0.55 + 0.75 * open) - s.height * 0.42;
	float puddle = smoothstep(0.02, 0.16, level) * smoothstep(0.93, 0.985, facing_up) * on_top;
	if (puddle > 0.001) {
		float deep = smoothstep(0.1, 0.75, level);
		float ice = wx_ground.w;
		vec2 slope = vec2(0.0);
		float ripple_fade = 1.0 - smoothstep(9.0, 26.0, view_distance);
		if (ripple_fade > 0.0 && wx_rates.x > 0.0) {
			slope = wx_ripple(world.xz, 0.34 * ripple_fade * open * (1.0 - ice));
		}
		// The wind roughens open water a little.
		float t = wx_rates.w;
		vec2 along = wx_wind.xz * 0.16;
		vec2 w = vec2(wx_noise(world.xz * 7.0 - along * t * 7.0), wx_noise(world.xz * 7.0 - along * t * 6.0 + 41.0)) - 0.5;
		slope += w * 0.005 * clamp(length(wx_wind.xz) * 0.2, 0.0, 1.5) * (1.0 - ice) * (1.0 - smoothstep(8.0, 30.0, view_distance));
		vec3 water_normal = normalize(vec3(-slope.x, 1.0, -slope.y));
		s.normal = normalize(mix(s.normal, water_normal, puddle));
		s.albedo *= mix(1.0, mix(0.72, 0.34, deep), puddle);
		s.albedo = mix(s.albedo, mix(s.albedo, vec3(0.50, 0.58, 0.63), 0.35 + 0.25 * ragged), puddle * ice);
		s.roughness = mix(s.roughness, mix(0.09, 0.13 + 0.16 * ragged, ice), puddle);
		s.specular = mix(s.specular, 0.72, puddle); // more mirror than real water: it reads better
		s.metallic *= 1.0 - puddle;
	}

	// The first snow lies in patches. Deeper snow is geometry (SnowBlanket) on top of this.
	// Nothing here may follow the gusts, or the edges of the snow would crawl.
	float blown = clamp(dot(geometry_normal, -wx_settled.xyz), 0.0, 1.0);
	float stuck = wx_ground.z * 0.10 * smoothstep(0.35, 0.9, blown) * smoothstep(0.02, 0.10, wx_ground.z) * open;
	float snow_depth = max(lying * smoothstep(0.45, 0.75, facing_up), stuck);
	s.snow = 0.0;
	if (snow_depth <= 0.0) {
		return;
	}
	// It fills the joints first, and thins out into single grains instead of ending at a line.
	float near = 1.0 - smoothstep(5.0, 16.0, view_distance);
	float grains = mix(0.5, wx_noise(world.xz * 170.0 + world.y * 130.0), near);
	float white = smoothstep(-0.002, 0.012, snow_depth - wx_patches(world) * 0.018 - s.height * 0.007 - (grains - 0.5) * 0.012)
			* smoothstep(0.0, 0.003, snow_depth);
	s.albedo = mix(s.albedo, vec3(0.86, 0.89, 0.93) * mix(1.0, 0.87, pressed), white);
	s.roughness = mix(s.roughness, 0.78, white);
	s.metallic *= 1.0 - white;
	s.specular = mix(s.specular, 0.35, white);
	// The stones show through the first centimetres as relief, then not at all.
	s.snow = white * smoothstep(0.012, 0.032, snow_depth);
	vec2 grain = (wx_snow_grain(world.xz, view_distance) + snow_slope) * facing_up;
	vec3 snow_normal = normalize(geometry_normal - vec3(grain.x, 0.0, grain.y));
	s.normal = normalize(mix(s.normal, snow_normal, max(white * 0.6, s.snow)));
}
