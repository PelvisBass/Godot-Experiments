shader_type spatial;
render_mode blend_mix, depth_draw_always, cull_disabled;

// Open sea around a FluidWaterDomain, out to the horizon.
//
// A sum of waves drawn from a wind-sea spectrum plus the swell that drives the domain's open boundary.
// At the seam the mesh takes its height from the simulation's own edge cells, so there is no gap.

#include "water_common.gdshaderinc"

uniform sampler2D render_state_tex : filter_linear, repeat_disable; // eta, h, u, v
uniform vec2 domain_origin_xz = vec2(0.0);
uniform vec2 domain_size = vec2(40.0);
uniform vec2 grid_size = vec2(256.0);
uniform float ocean_level = 0.0;
uniform float seam_width = 9.0;
uniform float stylized_mode = 0.0;
uniform vec3 scatter_color : source_color = vec3(0.012, 0.075, 0.115);
uniform vec3 foam_color : source_color = vec3(0.92, 0.95, 0.97);
uniform float whitecaps = 0.5;

varying vec2 rest_xz; // where this water would be without the horizontal displacement
varying float crest;

void vertex() {
	vec3 rest = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	rest_xz = rest.xz;
	vec3 d = ocean_displacement(rest.xz, UV2.x);
	vec2 outside = abs(rest.xz - domain_origin_xz) - domain_size * 0.5;
	float away = length(max(outside, vec2(0.0)));
	float w = smoothstep(0.0, seam_width, away);
	vec2 edge_uv = (rest.xz - domain_origin_xz) / domain_size + 0.5;
	edge_uv = clamp(edge_uv, vec2(0.0), vec2(1.0));
	vec4 edge = textureLod(render_state_tex, clamp(edge_uv, 0.5 / grid_size, 1.0 - 0.5 / grid_size), 0.0);
	// Against dry land there is nothing to join up with.
	float joined = smoothstep(0.02, 0.1, edge.g);
	float height = mix(mix(ocean_level + d.y, edge.r, joined), ocean_level + d.y, w);
	VERTEX = vec3(rest.x + d.x * w, height, rest.z + d.z * w) - NODE_POSITION_WORLD;
	crest = d.y * w;
}

void fragment() {
	float lost;
	float fold;
	vec2 slope = ocean_slope(rest_xz, dFdx(rest_xz), dFdy(rest_xz), 0.0, lost, fold);
	vec3 n_world = normalize(vec3(-slope.x, 1.0, -slope.y));
	n_world = lean_to_viewer(n_world, (INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz, lost);
	vec3 n_view = normalize((VIEW_MATRIX * vec4(n_world, 0.0)).xyz);
	// At grazing angles only the wave faces turned to the viewer are seen.
	if (FRONT_FACING && dot(n_view, VIEW) < 0.02) {
		n_view = normalize(n_view + VIEW * (0.02 - dot(n_view, VIEW)));
	}

	METALLIC = 0.0;
	ALPHA = 1.0;
	if (!FRONT_FACING) {
		NORMAL = -n_view;
		float ndv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
		float window = smoothstep(0.58, 0.74, ndv); // Snell's window
		vec3 inner = scatter_color * 1.4;
		ALBEDO = inner;
		EMISSION = mix(inner * 0.5, vec3(0.45, 0.68, 0.84), window * 0.75);
		ROUGHNESS = 0.06;
	} else {
		NORMAL = n_view;
		float foam = 0.0;
		float close = 1.0 - smoothstep(25.0, 140.0, -VERTEX.z);
		float breaking = smoothstep(0.30, -0.15, fold) * whitecaps;
		if (breaking > 0.001) {
			foam = smoothstep(1.0 - breaking, 1.35 - breaking, mix(0.55, foam_cells(rest_xz * 2.2), close));
		}
		if (stylized_mode > 0.5) {
			vec3 cel = mix(vec3(0.04, 0.28, 0.56), vec3(0.14, 0.58, 0.74), step(0.12, crest));
			ALBEDO = mix(cel, vec3(0.98), step(0.4, foam));
			EMISSION = cel * 0.22;
			ROUGHNESS = 0.14;
		} else {
			// Light that entered through the thin back of a crest.
			vec3 body = scatter_color * (1.15 + 0.9 * clamp(crest * 1.2, 0.0, 1.0));
			ALBEDO = mix(body, foam_color, foam);
			// Beckmann alpha^2 = 2 x slope variance per axis; `lost` holds both axes.
			float alpha2 = 0.0011 + lost;
			ROUGHNESS = mix(clamp(pow(alpha2, 0.25), 0.03, 0.30), 0.62, foam);
			SPECULAR = mix(0.255, 0.25, foam); // F0 = 0.02
		}
	}
}
