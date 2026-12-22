shader_type spatial;
// Leaves and other cut-out cards that react to the weather: weather_surface.gdshader with holes,
// both sides drawn, light coming through and a little wind.
render_mode cull_disabled;

#include "weather_material.gdshaderinc"

uniform float cutoff = 0.5;
uniform float sway = 0.03;          // metres at 10 m/s

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize(mat3(MODEL_MATRIX) * NORMAL);
	float t = wx_rates.w;
	float gust = length(wx_wind.xz) * 0.1;
	vec3 push = vec3(wx_wind.x, 0.0, wx_wind.z) * 0.1 * (0.6 + 0.4 * sin(t * 1.7 + world_pos.x * 0.6 + world_pos.z * 0.4));
	push += vec3(sin(t * 7.0 + world_pos.x * 4.0), sin(t * 6.1 + world_pos.z * 5.0), cos(t * 6.7 + world_pos.y * 4.0)) * gust * 0.35;
	VERTEX += (inverse(MODEL_MATRIX) * vec4(push * sway * clamp(VERTEX.y * 0.4, 0.0, 3.0), 0.0)).xyz;
	UV = UV * uv_scale.xy + uv_offset.xy;
}

void fragment() {
	// The side that faces the camera. FRONT_FACING is the wrong way round in reflection probes.
	vec3 face = cross(dFdx(world_pos), dFdy(world_pos));
	face *= sign(dot(face, CAMERA_POSITION_WORLD - world_pos));
	vec3 n = normalize(dot(world_normal, face) < 0.0 ? -world_normal : world_normal);
	float alpha;
	float occlusion;
	WxSurface s = wx_material(UV, n, mat3(INV_VIEW_MATRIX) * TANGENT, mat3(INV_VIEW_MATRIX) * BINORMAL, alpha, occlusion);
	ALPHA = alpha;
	ALPHA_SCISSOR_THRESHOLD = cutoff;
	if (!wx_capturing(CAMERA_VISIBLE_LAYERS)) {
		wx_weather_surface(s, world_pos, n, length(VERTEX), FRAGCOORD.xy);
	}
	ALBEDO = s.albedo;
	ROUGHNESS = s.roughness;
	METALLIC = s.metallic;
	SPECULAR = s.specular;
	AO = occlusion;
	NORMAL = normalize((VIEW_MATRIX * vec4(s.normal, 0.0)).xyz);
	EMISSION = emission.rgb * emission_energy;
	BACKLIGHT = s.albedo * 0.22;
}
