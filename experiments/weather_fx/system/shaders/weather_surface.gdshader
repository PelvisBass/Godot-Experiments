shader_type spatial;
// A plain PBR material that reacts to the weather. WeatherFX.convert_materials() builds these from
// StandardMaterial3D. Opaque, so puddles take part in screen space reflections.
render_mode cull_back;

#include "weather_material.gdshaderinc"

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize(mat3(MODEL_MATRIX) * NORMAL);
	UV = UV * uv_scale.xy + uv_offset.xy;
}

void fragment() {
	if (!wx_capturing(CAMERA_VISIBLE_LAYERS)) {
		vec3 n = normalize(FRONT_FACING ? world_normal : -world_normal);
		float alpha;
		float occlusion;
		WxSurface s = wx_material(UV, n, mat3(INV_VIEW_MATRIX) * TANGENT, mat3(INV_VIEW_MATRIX) * BINORMAL, alpha, occlusion);
		wx_weather_surface(s, world_pos, n, length(VERTEX), FRAGCOORD.xy);
		ALBEDO = s.albedo;
		ROUGHNESS = s.roughness;
		METALLIC = s.metallic;
		SPECULAR = s.specular;
		AO = mix(occlusion, 1.0, s.snow);
		NORMAL = normalize((VIEW_MATRIX * vec4(s.normal, 0.0)).xyz);
		EMISSION = emission.rgb * emission_energy;
	}
}
