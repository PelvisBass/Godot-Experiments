shader_type spatial;
// Measures the light around a character with the engine's own lighting code. AnimeLightMeter draws this as a block of
// 5 x 4 pixels on top of the character, and AnimeLightEffect reads the block back and repairs the picture.
//
// A shader never gets to see its ambient light, but shadow_to_opacity makes the engine write the length of
// ambient * ALBEDO to the alpha channel, which nothing else needs. With ALBEDO on one channel that is an exact reading.
// blend_mul leaves the colour behind it multiplied by a known factor close to 1, which can be undone.
render_mode blend_mul, shadow_to_opacity, depth_test_disabled, depth_draw_never, cull_disabled, fog_disabled;

uniform sampler2D anime_light : filter_nearest, repeat_disable;
instance uniform int meter = 0;
instance uniform float sun_height = 1.0; // metres above the character where the sunlight is measured

const float SCALE = 0.125;   // the same numbers stand in anime_meter.glsl
const float SUN_SCALE = 4.0;

varying flat ivec2 v_place;
varying flat float v_sun_height;

void vertex() {
	vec4 place = texelFetch(anime_light, ivec2(0, meter), 0);
	v_place = ivec2(place.xy);
	v_sun_height = sun_height;
	VERTEX = vec3(0.0);
	vec2 corner = vec2(float(VERTEX_ID & 1), float(VERTEX_ID >> 1));
	vec2 spot = (place.xy + corner * vec2(5.0, 4.0)) / VIEWPORT_SIZE * 2.0 - 1.0;
	// The place is only set while the effect of the same view waits for it. Mirrors and other cameras draw nothing.
	POSITION = place.w > 0.5 ? vec4(spot, 0.5, 1.0) : vec4(2.0, 2.0, 0.5, 1.0);
}

void fragment() {
	ivec2 cell = ivec2(FRAGCOORD.xy) - v_place;
	int index = cell.x + cell.y * 5;
	vec3 toward = vec3(0.0, 1.0, 0.0);
	EMISSION = vec3(1.0);
	ALBEDO = vec3(0.0);
	ALPHA = index == 0 ? 0.0 : 1.0; // cell 0 proves that the block was drawn
	LIGHT_VERTEX = VERTEX;
	if (index >= 1 && index <= 18) {
		int side = (index - 1) / 3;
		toward = vec3(0.0);
		toward[side / 2] = (side & 1) == 0 ? 1.0 : -1.0;
		ALBEDO[(index - 1) % 3] = SCALE;
	} else if (index == 19) {
		ALBEDO = vec3(SUN_SCALE);
		ALPHA = 0.0; // light() adds the sun
		LIGHT_VERTEX = VERTEX + (VIEW_MATRIX * vec4(0.0, v_sun_height, 0.0, 0.0)).xyz;
	}
	NORMAL = normalize((VIEW_MATRIX * vec4(toward, 0.0)).xyz);
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	METALLIC = 0.0;
}

void light() {
	if (LIGHT_IS_DIRECTIONAL && ALPHA < 1.0) {
		ALPHA = min(max(ALPHA, dot(LIGHT_COLOR / PI, vec3(0.299, 0.587, 0.114)) * ATTENUATION), 0.999);
	}
}
