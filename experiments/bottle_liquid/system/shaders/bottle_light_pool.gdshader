shader_type spatial;
render_mode unshaded, blend_mul, depth_draw_never, depth_test_disabled, cull_front, shadows_disabled, fog_disabled;

// Coloured light that a bottle throws on whatever is behind it, focused by the round liquid.
//
// Drawn as a box around the bottle's shadow. For every visible surface point in it, the parallel light
// that reaches the point is worked out from the lens the liquid forms: rays are refracted through a
// cylinder of the cavity's radius at that height, tinted by the distance they travel in the liquid, and
// added up where they land. The shadow map has already darkened the surface, so the result is multiplied
// on as (ambient + shadowed light + light through the bottle) / (ambient + shadowed light).
//
// Approximations, on purpose:
//  - The bottle bends light as a cylinder, sideways only. Base, shoulders and surface do not focus.
//  - A point that another object shades is lit anyway: a spatial shader cannot ask the shadow map.

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform sampler2D shape_sdf : filter_linear, repeat_disable;
uniform vec4 shape_rect;
uniform vec2 shape_y_range = vec2(-0.1, 0.1);
uniform mat4 world_to_bottle;
uniform vec3 to_light = vec3(0.0, 1.0, 0.0);   // in bottle space, normalised
uniform float unit = 1.0;                      // metres per bottle-space unit

uniform vec3 liquid_extinction = vec3(4.0, 1.0, 0.5);
uniform float turbidity = 0.0;
uniform vec3 glass_extinction = vec3(4.0, 1.5, 2.5);
uniform float liquid_ior = 1.333;
uniform vec4 surface_plane = vec4(0.0, 1.0, 0.0, 0.0);
uniform float liquid_opacity = 0.7;
uniform float glass_opacity = 0.28;
uniform float shadow_width = 0.86;

uniform float strength = 1.0;
uniform float ambient_ratio = 0.3;             // indirect light, as a fraction of the direct light
uniform float reach = 0.6;

const int RAYS = 28;

// Radii of the hull and of the cavity at a height, from the distance to the wall on the axis.
vec2 radii(float y) {
	vec2 d = textureLod(shape_sdf, (vec2(0.0, y) - shape_rect.xy) * shape_rect.zw, 0.0).rg;
	// Near the mouth and the base the nearest wall is above or below, not beside.
	d = max(-d, vec2(0.0));
	return vec2(d.x, min(d.y, d.x * 0.95));
}

void fragment() {
	ALBEDO = vec3(1.0);
	float depth = textureLod(depth_tex, SCREEN_UV, 0.0).r;
	vec4 v = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
	vec3 world = (INV_VIEW_MATRIX * vec4(v.xyz / v.w, 1.0)).xyz;
	vec3 p = (world_to_bottle * vec4(world, 1.0)).xyz;
	vec3 facing = cross(dFdx(p), dFdy(p));
	facing *= sign(dot(facing, (world_to_bottle * vec4(CAMERA_POSITION_WORLD, 1.0)).xyz - p));

	float flat_part = length(to_light.xz);
	if (depth > 0.0 && dot(facing, to_light) > 0.0 && flat_part > 0.05) {
		// Seen along the bottle's axis: how far behind the axis, and how far to the side.
		vec2 back = -to_light.xz / flat_part;
		float behind = dot(p.xz, back);
		float side = dot(p.xz, vec2(back.y, -back.x));
		// The light that arrives here crossed the axis at this height.
		float y = p.y + behind / flat_part * to_light.y;
		vec2 r = radii(y);
		float inside = step(shape_y_range.x, y) * step(y, shape_y_range.y);
		if (behind > r.x * 0.98 && r.y > 0.002 && inside > 0.5) {
			float wet = smoothstep(0.0015, -0.0015, y * surface_plane.y - surface_plane.w);
			// A tilted ray sees a cylinder of a higher index (Bravais).
			float ior = sqrt(liquid_ior * liquid_ior - to_light.y * to_light.y) / flat_part;
			float slant = 1.0 / sqrt(1.0 - to_light.y * to_light.y / (liquid_ior * liquid_ior));
			vec3 extinction = (liquid_extinction + vec3(turbidity)) * unit;
			vec3 focused = vec3(0.0);
			float spacing = 2.0 * r.y / float(RAYS);
			// The sun is half a degree wide and glass is never perfect.
			float blur = 0.0010 + behind * 0.018;
			for (int i = 0; i < RAYS; i++) {
				float h = (float(i) + 0.5) * spacing - r.y;
				float s = h / r.y;
				float inner = s / ior;
				float bend = 2.0 * (asin(s) - asin(inner));
				if (abs(bend) > 1.4) {
					continue;
				}
				// By symmetry a ray leaves as far from the axis as it came in, turned by `bend`.
				float lands = h / cos(bend) - behind * tan(bend);
				// How far apart neighbouring rays land, so few rays still make a smooth pool.
				float ds = r.y * sqrt(max(1.0 - s * s, 0.02));
				float turn = 2.0 * (1.0 / ds - 1.0 / (r.y * ior * sqrt(1.0 - inner * inner)));
				float c = cos(bend);
				float spread = abs(1.0 / c + (h * sin(bend) - behind) / (c * c) * turn) * spacing;
				float width = sqrt(blur * blur + spread * spread * 0.5);
				float x = (side - lands) / width;
				if (abs(x) < 3.0) {
					float path = 2.0 * r.y * sqrt(1.0 - inner * inner) * slant;
					// Grazing rays reflect off instead of going in.
					float enter = 1.0 - pow(abs(s), 8.0);
					focused += exp(-extinction * path) * exp(-x * x) * enter * spacing / (width * 1.7725);
				}
			}
			float edge = smoothstep(r.x, r.y * 0.9, abs(side));
			vec3 walls = exp(-glass_extinction * unit * (r.x - r.y) * 2.5 / flat_part) * 0.88;
			vec3 through_gas = walls * glass_opacity * edge;
			vec3 passed = mix(through_gas, focused * walls, wet);
			float shade = smoothstep(r.x * shadow_width + 0.001, r.x * shadow_width - 0.001, abs(side));
			float left = 1.0 - shade * mix(glass_opacity, liquid_opacity, wet);
			float fade = strength * (1.0 - smoothstep(reach * 0.6, reach, behind / flat_part));
			ALBEDO = vec3(1.0) + passed * fade / (ambient_ratio + left);
		}
	}
}
