// What the shaders of falling and blowing things share.
#include "weather_common.gdshaderinc"

// The size of a pixel at a distance (m). Pass PROJECTION_MATRIX[1][1] and VIEWPORT_SIZE.y.
float wx_pixel(float dist, float zoom, float height) {
	return 2.0 * dist / (zoom * height);
}

vec2 wx_turned(vec2 v, float angle) {
	float c = cos(angle);
	float s = sin(angle);
	return vec2(c * v.x - s * v.y, s * v.x + c * v.y);
}

// Light that a cloud of small things sends on to the eye: some evenly, most of it straight on.
float wx_scatter(vec3 light, vec3 view, float even, float onwards, float focus_power) {
	return (even + onwards * pow(clamp(dot(-light, view), 0.0, 1.0), focus_power)) / PI;
}
