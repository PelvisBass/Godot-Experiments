shader_type spatial;
// Water that collects on a roof edge, hangs, and falls.
render_mode skip_vertex_transform, blend_mix, depth_draw_never, cull_disabled, ambient_light_disabled, shadows_disabled;

#include "weather_particles.gdshaderinc"
#include "roof_edge.gdshaderinc"

uniform float flow = 1.0;          // 0..1, keeps going for a while after the rain
uniform float opacity = 0.75;

varying float fade;

void vertex() {
	vec3 r = wx_hash3(uvec3(uint(INSTANCE_ID), 91u, 13u));
	vec3 outward;
	vec4 e = wx_edge(INSTANCE_ID, r, outward);
	float period = mix(3.5, 0.75, flow) * (0.7 + 0.8 * r.y);
	float clock = wx_rates.w / period + r.z * 9.0;
	float t = fract(clock) * period;
	float hang = period * 0.35;
	float falling = max(t - hang, 0.0);
	float dropped = 4.9 * falling * falling;
	vec3 centre = e.xyz + outward * 0.012 + vec3(0.0, -dropped - 0.01, 0.0);
	centre += vec3(wx_wind.x, 0.0, wx_wind.z) * falling * falling * 0.25;
	vec3 to_eye = CAMERA_POSITION_WORLD - centre;
	float dist = length(to_eye);
	float pixel = wx_pixel(dist, PROJECTION_MATRIX[1][1], VIEWPORT_SIZE.y);
	float w = 0.0055 * (falling > 0.0 ? 1.0 : smoothstep(0.0, hang, t));
	float drawn = max(w, pixel * 1.2);
	float len = max(9.8 * falling * 0.02, drawn);
	bool good = e.w > 0.0 && dropped < e.w && r.y < 0.25 + flow;
	fade = good ? opacity * pow(w / drawn, 0.7) * smoothstep(20.0, 14.0, dist) : 0.0;
	vec3 side = normalize(cross(vec3(0.0, 1.0, 0.0), to_eye));
	vec3 world = centre + (side * VERTEX.x * drawn + vec3(0.0, VERTEX.y * len, 0.0)) * (good ? 1.0 : 0.0);
	VERTEX = (VIEW_MATRIX * vec4(world, 1.0)).xyz;
	NORMAL = normalize((VIEW_MATRIX * vec4(to_eye, 0.0)).xyz);
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	ALPHA = clamp(smoothstep(1.0, 0.5, length(p)) * fade, 0.0, 1.0);
	ALBEDO = vec3(1.0);
	EMISSION = wx_sky.rgb * 1.3;
}

void light() {
	DIFFUSE_LIGHT += LIGHT_COLOR * ATTENUATION * wx_scatter(LIGHT, VIEW, 0.08, 1.4, 8.0);
}
