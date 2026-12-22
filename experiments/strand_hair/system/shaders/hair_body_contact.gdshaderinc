// Keeps drawn hair outside the skin. Only guides are simulated; the strands between them, and their curls and frizz,
// would still cut through the body. Used by hair_strand.gdshader and hair_stylized_outline.gdshader.

const int MAX_DRAWN_FIELDS = 3;
uniform sampler3D body_field_atlas : filter_linear, repeat_disable;
uniform int body_field_count = 0;
// Three rows per field, hair space -> cells of the field. The second half holds the other frame parity, so that the
// motion vector pass finds last frame's body.
uniform vec4 body_field_rows[18];
uniform vec4 body_field_box[3];  // xyz = cells, w = first layer in the atlas
uniform vec4 body_field_scale;   // stored distance -> metres in hair space, per field

// Depth over which strands are pressed together above the skin instead of being stopped by it.
uniform float contact_softness = 0.0025;

vec3 keep_outside_body(vec3 p, float thickness, float strength, float parity) {
	if (body_field_count == 0) {
		return p;
	}
	vec3 atlas_size = vec3(textureSize(body_field_atlas, 0));
	for (int f = 0; f < body_field_count; f++) {
		int first = (int(parity) * MAX_DRAWN_FIELDS + f) * 3;
		vec4 h = vec4(p, 1.0);
		vec3 row_x = body_field_rows[first].xyz;
		vec3 row_y = body_field_rows[first + 1].xyz;
		vec3 row_z = body_field_rows[first + 2].xyz;
		vec3 cell = vec3(dot(body_field_rows[first], h), dot(body_field_rows[first + 1], h), dot(body_field_rows[first + 2], h));
		vec4 box = body_field_box[f];
		if (any(lessThan(cell, vec3(1.0))) || any(greaterThan(cell, box.xyz - 2.0))) {
			continue;
		}
		cell += vec3(0.5, 0.5, 0.5 + box.w);
		float d = textureLod(body_field_atlas, cell / atlas_size, 0.0).r * body_field_scale[f] - thickness;
		if (d >= contact_softness) {
			continue;
		}
		vec2 k = vec2(1.0, -1.0);
		vec3 n = k.xyy * textureLod(body_field_atlas, (cell + k.xyy) / atlas_size, 0.0).r
				+ k.yyx * textureLod(body_field_atlas, (cell + k.yyx) / atlas_size, 0.0).r
				+ k.yxy * textureLod(body_field_atlas, (cell + k.yxy) / atlas_size, 0.0).r
				+ k.xxx * textureLod(body_field_atlas, (cell + k.xxx) / atlas_size, 0.0).r;
		n = n.x * row_x + n.y * row_y + n.z * row_z;
		float len = length(n);
		if (len > 1e-9) {
			// Maps every depth to a height above the skin and keeps the order of the strands.
			float target = max(contact_softness * exp((d - contact_softness) / contact_softness), 0.0003);
			p += n / len * ((target - d) * strength);
		}
	}
	return p;
}
