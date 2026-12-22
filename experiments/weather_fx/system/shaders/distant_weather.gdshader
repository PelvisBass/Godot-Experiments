shader_type spatial;
// Far weather on a dome around the camera: shafts of rain or snow below the clouds, and a rainbow.
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

#include "weather_common.gdshaderinc"

uniform vec3 to_sun = vec3(0.0, 1.0, 0.0);
uniform float shafts = 0.0;
uniform float bow = 0.0;
uniform float cloud_angle = 0.35;    // sine of the angle at which the shafts leave the clouds
uniform vec3 shaft_colour : source_color = vec3(0.4, 0.44, 0.5);
uniform vec3 sun_colour = vec3(1.0);

varying vec3 dir;

void vertex() {
	dir = VERTEX;
}

// One rainbow band: wave 0 is red, 1 is violet.
vec3 spectrum(float wave) {
	vec3 c = vec3(smoothstep(0.62, 0.0, abs(wave - 0.10)), smoothstep(0.42, 0.0, abs(wave - 0.45)), smoothstep(0.40, 0.0, abs(wave - 0.80)));
	return c * smoothstep(-0.12, 0.08, wave) * smoothstep(1.15, 0.85, wave);
}

void fragment() {
	vec3 d = normalize(dir);
	float around = atan(d.z, d.x);
	vec3 glow = vec3(0.0);
	float cover = 0.0;
	if (shafts > 0.0 && d.y > -0.02) {
		float drift = wx_rates.w * 0.0025;
		vec2 at = vec2(cos(around + drift), sin(around + drift)) * 2.6;
		float cell = smoothstep(0.50, 0.78, wx_noise(at * 1.3 + 20.0) * 0.65 + wx_noise(at * 3.1 + 57.0) * 0.35);
		float lean = d.y * 1.4;
		vec2 streak_at = vec2(cos(around + lean * 0.35), sin(around + lean * 0.35));
		float streaks = wx_noise(streak_at * 34.0 + 90.0) * 0.6 + wx_noise(streak_at * 95.0 + 7.0) * 0.4;
		float tall = smoothstep(-0.02, 0.02, d.y) * smoothstep(cloud_angle, cloud_angle * 0.45, d.y);
		cover = cell * tall * mix(0.55, 1.0, streaks) * shafts;
		glow = shaft_colour * cover;
	}
	if (bow > 0.0) {
		float angle = degrees(acos(clamp(dot(d, -to_sun), -1.0, 1.0)));
		vec3 first = spectrum((42.4 - angle) / 2.1);
		vec3 second = spectrum((angle - 50.2) / 3.4) * 0.28;
		float inside = smoothstep(42.0, 38.0, angle) * 0.07;
		float dark_band = smoothstep(42.4, 43.5, angle) * smoothstep(50.5, 49.0, angle) * 0.05;
		glow += (first * 0.5 + second * 0.5 + inside) * sun_colour * bow * smoothstep(-0.03, 0.06, d.y);
		cover += dark_band * bow;
	}
	ALBEDO = glow;
	ALPHA = clamp(cover, 0.0, 1.0);
	PREMUL_ALPHA_FACTOR = 1.0;
}
