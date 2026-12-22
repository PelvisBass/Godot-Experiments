// Mapping between view directions and baked views, shared by the impostor shaders.
// OctahedralImpostorBaker holds the same functions in GDScript; change both together.

const float EXT_MIN_ELEV = -0.18; // -10.3 deg below horizon for ground-level upward views
const float HALF_PI = 1.57079632679;

vec2 hemi_octa_encode(vec3 d) {
	float ext_elev = asin(clamp(d.y, EXT_MIN_ELEV, 1.0));
	float elev = clamp((ext_elev - EXT_MIN_ELEV) / (HALF_PI - EXT_MIN_ELEV), 0.0, 1.0) * HALF_PI;
	vec2 horiz = (length(d.xz) > 1e-5) ? normalize(d.xz) : vec2(1.0, 0.0);
	vec3 hemi = vec3(horiz.x * cos(elev), max(sin(elev), 0.0001), horiz.y * cos(elev));
	hemi /= (abs(hemi.x) + abs(hemi.y) + abs(hemi.z));
	vec2 e = vec2(hemi.x + hemi.z, hemi.x - hemi.z);
	return clamp(e * 0.5 + 0.5, vec2(0.0), vec2(1.0));
}

vec3 hemi_octa_decode(vec2 uv) {
	vec2 e = uv * 2.0 - 1.0;
	vec2 t = vec2(e.x + e.y, e.x - e.y) * 0.5;
	float y_oct = max(1.0 - abs(t.x) - abs(t.y), 0.0);
	vec3 hemi = normalize(vec3(t.x, y_oct, t.y));
	float elev = asin(clamp(hemi.y, 0.0, 1.0));
	float ext_elev = mix(EXT_MIN_ELEV, HALF_PI, elev / HALF_PI);
	vec2 horiz = (length(hemi.xz) > 1e-5) ? normalize(hemi.xz) : vec2(1.0, 0.0);
	float ce = cos(ext_elev);
	return normalize(vec3(horiz.x * ce, sin(ext_elev), horiz.y * ce));
}

void compute_frame_basis(vec3 d, out vec3 right, out vec3 up) {
	vec3 up_ref = (abs(d.y) > 0.999) ? vec3(0.0, 0.0, 1.0) : vec3(0.0, 1.0, 0.0);
	right = normalize(cross(up_ref, d));
	up = normalize(cross(d, right));
}

void compute_octa_barycentric(
		vec2 grid_pos,
		float gs_f,
		out vec2 c0,
		out vec2 c1,
		out vec2 c2,
		out float w0,
		out float w1,
		out float w2
) {
	vec2 cell0 = min(floor(grid_pos), vec2(gs_f - 2.0));
	vec2 frac = clamp(grid_pos - cell0, vec2(0.0), vec2(1.0));
	c0 = cell0;
	c2 = cell0 + vec2(1.0, 1.0);
	if (frac.x > frac.y) {
		c1 = cell0 + vec2(1.0, 0.0);
		w0 = 1.0 - frac.x;
		w1 = frac.x - frac.y;
		w2 = frac.y;
	} else {
		c1 = cell0 + vec2(0.0, 1.0);
		w0 = 1.0 - frac.y;
		w1 = frac.y - frac.x;
		w2 = frac.x;
	}
}

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float ign_dither(vec2 frag_coord) {
	return fract(52.9829189 * fract(dot(frag_coord, vec2(0.06711056, 0.00583715))));
}
