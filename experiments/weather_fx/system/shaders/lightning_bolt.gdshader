shader_type spatial;
// Channels of a lightning bolt. Each segment is a quad that turns to the camera.
// NORMAL holds the direction of the segment, UV.x the side, UV.y the place along the bolt,
// COLOR.r the width and COLOR.g the brightness.
render_mode skip_vertex_transform, unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform float brightness = 0.0;
uniform float grown = 1.0;      // how far down the leader has come
uniform float core = 0.35;      // half width of the hot channel (m)
uniform vec3 colour : source_color = vec3(0.72, 0.80, 1.0);

varying float power;
varying float along;
varying float core_share;

void vertex() {
	vec3 world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 to_eye = CAMERA_POSITION_WORLD - world;
	float dist = length(to_eye);
	vec3 side = normalize(cross(NORMAL, to_eye));
	float pixel = 2.0 * dist / (PROJECTION_MATRIX[1][1] * VIEWPORT_SIZE.y);
	float hot = max(core * COLOR.r, pixel * 0.7 * mix(0.6, 1.0, COLOR.r));
	float halo = hot * 9.0;
	core_share = hot / halo;
	world += side * UV.x * halo;
	power = COLOR.g;
	along = UV.y;
	VERTEX = (VIEW_MATRIX * vec4(world, 1.0)).xyz;
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	float x = abs(UV.x);
	float hot = smoothstep(core_share * 1.5, core_share * 0.5, x);
	float halo = pow(max(1.0 - x, 0.0), 4.0) * 0.10;
	if (along > grown) {
		discard;
	}
	ALBEDO = (mix(colour, vec3(1.0), 0.6) * hot * 14.0 + colour * halo * 6.0) * brightness * power;
}
