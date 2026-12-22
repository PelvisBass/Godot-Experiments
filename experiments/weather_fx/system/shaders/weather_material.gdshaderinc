// A plain PBR material that reacts to the weather. weather_surface.gdshader and weather_foliage.gdshader use it.
#include "weather_surface.gdshaderinc"

uniform vec4 albedo : source_color = vec4(1.0);
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, hint_default_white;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D orm_tex : hint_default_white, filter_linear_mipmap_anisotropic;  // r occlusion, g roughness, b metallic
uniform sampler2D height_tex : hint_default_white, filter_linear_mipmap_anisotropic;
uniform float roughness = 1.0;
uniform float metallic = 0.0;
uniform float specular = 0.5;
uniform float normal_strength = 1.0;
uniform float relief = 1.0;        // how much height_tex keeps stones out of puddles
uniform vec4 emission : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform float emission_energy = 1.0;
uniform vec3 uv_scale = vec3(1.0);
uniform vec3 uv_offset = vec3(0.0);
uniform bool world_uv = false;     // triplanar in world space, uv_scale.x repeats per metre

varying vec3 world_pos;
varying vec3 world_normal;

// Reads the textures. `n` is the surface normal and `tangent`, `bitangent` its frame, all in world space.
WxSurface wx_material(vec2 uv, vec3 n, vec3 tangent, vec3 bitangent, out float alpha, out float occlusion) {
	if (world_uv) {
		// The side it faces most. Cheaper than blending three.
		vec3 a = abs(n);
		uv = a.y > 0.7 ? world_pos.xz : (a.x > a.z ? world_pos.zy : world_pos.xy) * vec2(1.0, -1.0);
		uv = uv * uv_scale.x + uv_offset.xy;
		tangent = a.y > 0.7 || a.x <= a.z ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 0.0, 1.0);
		bitangent = a.y > 0.7 ? vec3(0.0, 0.0, -1.0) : vec3(0.0, 1.0, 0.0); // against v: green points up the texture
	}
	vec4 c = texture(albedo_tex, uv) * albedo;
	vec3 orm = texture(orm_tex, uv).rgb;
	vec3 bump = texture(normal_tex, uv).rgb * 2.0 - 1.0;
	alpha = c.a;
	occlusion = orm.r;
	WxSurface s;
	s.albedo = c.rgb;
	s.roughness = clamp(roughness * orm.g, 0.03, 1.0);
	s.metallic = metallic * orm.b;
	s.specular = specular;
	s.normal = normalize(n + (tangent * bump.x + bitangent * bump.y) * normal_strength);
	s.height = mix(0.5, texture(height_tex, uv).r, relief);
	s.snow = 0.0;
	return s;
}
