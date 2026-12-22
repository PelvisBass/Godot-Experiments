shader_type spatial;
// Wetness and a dusting of snow over any other material, as GeometryInstance3D.material_overlay.
// The surface below stays as it is, so this can only darken it, add gloss and cover it.
render_mode blend_premul_alpha, depth_draw_never, cull_back;

#include "weather_surface.gdshaderinc"

uniform float porosity : hint_range(0.0, 1.0) = 0.7;

varying vec3 world_pos;
varying vec3 world_normal;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize(mat3(MODEL_MATRIX) * NORMAL);
}

void fragment() {
	vec3 n = normalize(world_normal);
	WxSurface s;
	s.albedo = vec3(1.0);
	s.roughness = 0.35 + 0.5 * porosity;
	s.metallic = 0.0;
	s.specular = 0.0;
	s.normal = n;
	s.height = 0.5;
	float rough_before = s.roughness;
	wx_weather_surface(s, world_pos, n, length(VERTEX), FRAGCOORD.xy);
	float gloss = clamp((rough_before - s.roughness) / 0.45, 0.0, 1.0);
	float white = smoothstep(0.6, 0.8, s.roughness) * step(0.25, s.specular);
	ALBEDO = vec3(0.86, 0.89, 0.93) * white;
	ALPHA = max(white, gloss * mix(0.12, 0.42, porosity));
	PREMUL_ALPHA_FACTOR = 1.0;
	ROUGHNESS = s.roughness;
	SPECULAR = mix(s.specular * gloss, 0.3, white);
	NORMAL = normalize((VIEW_MATRIX * vec4(s.normal, 0.0)).xyz);
}
