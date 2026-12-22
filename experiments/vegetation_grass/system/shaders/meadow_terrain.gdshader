shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

// Ground under GrassField: soil and moss, packed-earth paths, rock on steep slopes.
// Takes over the colour of the grass where the blades end.

uniform sampler2D terrain_biome_tex : filter_linear, repeat_disable;
uniform vec2 terrain_origin_xz = vec2(-70.0, -70.0);
uniform vec2 terrain_size_xz = vec2(140.0, 140.0);

uniform vec4 meadow_soil_color : source_color = vec4(0.11, 0.18, 0.065, 1.0);
uniform vec4 meadow_lush_color : source_color = vec4(0.19, 0.31, 0.095, 1.0);
uniform vec4 meadow_dry_color : source_color = vec4(0.35, 0.30, 0.14, 1.0);
uniform vec4 footpath_color : source_color = vec4(0.40, 0.345, 0.265, 1.0);
uniform vec4 footpath_pebble_color : source_color = vec4(0.56, 0.52, 0.45, 1.0);
uniform vec4 cliff_rock_color : source_color = vec4(0.26, 0.25, 0.23, 1.0);
uniform float stylized_blend = 0.0;

varying vec3 v_world_pos;
varying vec3 v_world_normal;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// Value (x) and gradient (yz) of value noise.
vec3 noise_grad(vec2 p) {
	vec2 i = floor(p);
	vec2 f = p - i;
	vec2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	vec2 du = 30.0 * f * f * (f * (f - 2.0) + 1.0);
	float a = hash12(i);
	float b = hash12(i + vec2(1.0, 0.0));
	float c = hash12(i + vec2(0.0, 1.0));
	float d = hash12(i + vec2(1.0, 1.0));
	float k = a - b - c + d;
	return vec3(a + (b - a) * u.x + (c - a) * u.y + k * u.x * u.y,
		du * vec2(b - a + k * u.y, c - a + k * u.x));
}

// Rotated octaves of noise with gradient. Each fades out before it gets smaller than a pixel.
vec3 detail(vec2 p, float freq, int octaves, float footprint) {
	vec3 sum = vec3(0.0);
	float amp = 0.5;
	mat2 r = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8));
	mat2 m = mat2(1.0) * freq;
	for (int i = 0; i < octaves; i++) {
		float seen = 1.0 - smoothstep(0.25, 0.8, footprint * freq);
		vec3 n = noise_grad(m * p + float(i) * 17.3);
		sum.x += amp * mix(0.5, n.x, seen);
		sum.yz += amp * (n.yz * m) * seen;
		amp *= 0.5;
		freq *= 2.1;
		m = r * m * 2.1;
	}
	return sum;
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec2 uv = clamp((v_world_pos.xz - terrain_origin_xz) / terrain_size_xz, vec2(0.0), vec2(1.0));
	vec4 bio = texture(terrain_biome_tex, uv);
	float density = bio.r;
	float dry_f = bio.b;
	float path_mask = bio.a;

	vec2 p = v_world_pos.xz;
	float footprint = length(fwidth(v_world_pos));
	float macro_n = detail(p, 0.085, 4, footprint).x;
	vec3 soil = detail(p, 2.2, 5, footprint);
	float micro_n = clamp((soil.x - 0.5) * 1.8 + 0.5, 0.0, 1.0);
	// Pebbles: rare high spots of a finer layer
	vec3 grit = detail(p, 14.0, 3, footprint);
	float pebble = smoothstep(0.62, 0.72, grit.x);

	vec3 grass_base = mix(meadow_soil_color.rgb, meadow_lush_color.rgb, clamp(macro_n * 0.7 + density * 0.45, 0.0, 1.0));
	grass_base = mix(grass_base, meadow_dry_color.rgb, dry_f * 0.65);

	// Packed dirt & gravel footpath
	vec3 path_col = footpath_color.rgb * mix(0.78, 1.12, micro_n);
	path_col = mix(path_col, footpath_pebble_color.rgb, pebble * 0.8);

	// Steep rock outcrop tint
	float rock_slope = 1.0 - smoothstep(0.68, 0.86, v_world_normal.y);
	vec3 rock_col = cliff_rock_color.rgb * (0.78 + 0.42 * micro_n);

	// Noise in the edge breaks up the coarse mask
	float path_w = smoothstep(0.35, 0.6, path_mask + (micro_n - 0.5) * 0.4);
	vec3 col = mix(grass_base, path_col, path_w);
	col = mix(col, rock_col, rock_slope);

	// Slight painterly vibrancy boost when stylized mode is active
	vec3 styl_col = mix(col, col * vec3(0.95, 1.15, 0.92), (1.0 - path_mask) * (1.0 - rock_slope) * 0.65);
	ALBEDO = mix(col, styl_col, stylized_blend);
	ROUGHNESS = mix(0.88, 0.95, stylized_blend) - path_mask * 0.08;
	SPECULAR = 0.12;

	vec2 slope = soil.yz * 0.05 + grit.yz * 0.012 * path_w;
	vec3 n = normalize(v_world_normal);
	n = normalize(n - vec3(slope.x, 0.0, slope.y) * (1.0 - stylized_blend) * n.y);
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
}
