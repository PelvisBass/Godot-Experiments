shader_type spatial;
// Icicles along the same roof edges, grown by snow that melts and freezes again.
render_mode skip_vertex_transform, cull_back;

#include "weather_common.gdshaderinc"
#include "roof_edge.gdshaderinc"

uniform float growth = 0.0;        // 0..1
uniform float longest = 0.55;

varying float down;

void vertex() {
	vec3 r = wx_hash3(uvec3(uint(INSTANCE_ID), 17u, 57u));
	vec3 outward;
	vec4 e = wx_edge(INSTANCE_ID, r, outward);
	float grown = clamp(growth * 1.5 - r.y * 0.6, 0.0, 1.0);
	float len = min(longest * grown * (0.12 + 0.88 * r.z * r.z), e.w * 0.6);
	float thick = 0.010 + len * 0.045;
	down = 0.5 - VERTEX.y;
	vec3 local = vec3(VERTEX.x * thick, -down * len, VERTEX.z * thick);
	local.xz *= 1.0 + 0.22 * sin(down * 23.0 + r.x * 40.0) * (1.0 - down);
	bool good = e.w > 0.0 && len > 0.02;
	vec3 world = e.xyz + local * (good ? 1.0 : 0.0) + vec3(0.0, 0.01, 0.0) - outward * 0.02;
	VERTEX = (VIEW_MATRIX * vec4(world, 1.0)).xyz;
	NORMAL = normalize((VIEW_MATRIX * vec4(NORMAL.x, 0.1, NORMAL.z, 0.0)).xyz);
}

void fragment() {
	float rim = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 2.0);
	ALBEDO = mix(vec3(0.42, 0.52, 0.60), vec3(0.85, 0.92, 0.97), rim * 0.8 + 0.2 * (1.0 - down));
	ROUGHNESS = 0.08;
	SPECULAR = 0.35;
	BACKLIGHT = vec3(0.35, 0.42, 0.48);
}
