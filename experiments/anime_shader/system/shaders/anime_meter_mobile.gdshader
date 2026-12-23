shader_type spatial;
// The Mobile renderer's version of anime_meter.gdshader. Its picture cannot carry extra readings, so AnimeMobileProbe
// draws the meters into a tiny picture of their own: 16 x 8 blocks of 5 x 4 pixels, one block per character. There the
// colour itself is the reading, since nothing else is in it.
render_mode cull_disabled, fog_disabled, depth_test_disabled, depth_draw_never; // drawn after everything else

instance uniform int meter = 0;
instance uniform float sun_height = 1.0; // metres above the character where the sunlight is measured

const vec2 SIZE = vec2(80.0, 32.0); // the same numbers stand in anime_meter_mobile.glsl and AnimeMobileProbe

varying flat ivec2 v_place;
varying flat float v_sun_height;

void vertex() {
	v_place = ivec2(meter % 16, meter / 16) * ivec2(5, 4);
	v_sun_height = sun_height;
	VERTEX = vec3(0.0);
	vec2 corner = vec2(float(VERTEX_ID & 1), float(VERTEX_ID >> 1));
	vec2 spot = (vec2(v_place) + corner * vec2(5.0, 4.0)) / SIZE * 2.0 - 1.0;
	// Every other camera sees nothing.
	POSITION = VIEWPORT_SIZE == SIZE ? vec4(spot, 0.9999, 1.0) : vec4(2.0, 2.0, 0.5, 1.0);
}

void fragment() {
	ivec2 cell = ivec2(FRAGCOORD.xy) - v_place;
	int index = cell.x + cell.y * 5;
	vec3 toward = vec3(0.0, 1.0, 0.0);
	ALBEDO = vec3(0.0);
	LIGHT_VERTEX = VERTEX;
	if (index == 0) {
		EMISSION = vec3(64.0, 0.0, 64.0); // proves that the block was drawn
	} else if (index <= 18) {
		int side = (index - 1) / 3;
		toward = vec3(0.0);
		toward[side / 2] = (side & 1) == 0 ? 1.0 : -1.0;
		ALBEDO[(index - 1) % 3] = 1.0;
	} else {
		ALBEDO = vec3(1.0);
		AO = 0.0; // light() adds the sun, nothing else shall be in it
		LIGHT_VERTEX = VERTEX + (VIEW_MATRIX * vec4(0.0, v_sun_height, 0.0, 0.0)).xyz;
	}
	NORMAL = normalize((VIEW_MATRIX * vec4(toward, 0.0)).xyz);
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	METALLIC = 0.0;
}

void light() {
	ivec2 cell = ivec2(FRAGCOORD.xy) - v_place;
	if (LIGHT_IS_DIRECTIONAL && cell == ivec2(4, 3)) {
		DIFFUSE_LIGHT = max(DIFFUSE_LIGHT, vec3(dot(LIGHT_COLOR / PI, vec3(0.299, 0.587, 0.114)) * ATTENUATION));
	}
}
