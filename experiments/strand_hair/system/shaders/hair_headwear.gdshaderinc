// Keeps drawn hair below a hat, or outside of it once it has come out. See strand_hair_headwear.gd.
// Used by hair_strand.gdshader and hair_stylized_outline.gdshader.

uniform bool headwear_on = false;
uniform vec3 headwear_center;
uniform sampler2D headwear_map : filter_linear, repeat_disable;       // inner and outer distance (times coverage), coverage, limit
uniform sampler2D headwear_spans : filter_nearest, repeat_disable;    // per guide: where it goes in and comes out

vec2 headwear_span(int guide) {
	return texelFetch(headwear_spans, ivec2(guide % 256, guide / 256), 0).xy;
}

// on_skin: the skin has already pushed p out. It wins beside the headwear, for example at the ears.
vec3 keep_under_headwear(vec3 p, bool held, bool on_skin) {
	vec3 away = p - headwear_center;
	float r = max(length(away), 1e-5);
	vec3 d = away / r;
	vec4 cover = textureLod(headwear_map, d.xz * (0.25 * sqrt(2.0 / max(1.0 + d.y, 1e-4))) + 0.5, 0.0);
	if (held && !(on_skin && cover.z < 0.5)) {
		return headwear_center + d * min(r, cover.w - 0.0010);
	}
	if (cover.z < 0.5) {
		return p;
	}
	vec2 wall = cover.xy / cover.z;
	// Hair inside the material has swung up from below. Hair further out lies on the headwear.
	return r < wall.y + 0.002 ? headwear_center + d * min(r, wall.x - 0.0010) : p;
}
