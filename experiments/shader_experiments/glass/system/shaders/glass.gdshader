shader_type spatial;
// Flat window glass in one pass: both surfaces reflect, the body absorbs, frosting blurs, rain bends the view.
//
// The part of the light that all three colours share passes through ordinary blending. Only what a tint adds on
// top of that comes from the screen texture. So rain, smoke or another window behind this one stays visible,
// which it would not if everything were read from the screen texture.
render_mode blend_premul_alpha, depth_draw_never, cull_disabled, fog_disabled, diffuse_lambert, specular_schlick_ggx;

uniform vec3 transmission = vec3(1.0); // what the glass body lets through, looking straight at it
uniform float frost : hint_range(0.0, 1.0) = 0.0;
uniform float waviness : hint_range(0.0, 1.0) = 0.15; // unevenness of the sheet, seen in reflections
uniform vec2 surface_size = vec2(1.0); // metres covered by UV 0..1
uniform bool double_sided = true; // off for closed meshes, or every pane counts twice

group_uniforms rain;
uniform sampler2D drop_map : repeat_enable, filter_linear_mipmap_anisotropic, hint_default_transparent;
uniform float rain_amount : hint_range(0.0, 1.0) = 0.0; // 0 dry, 1 wet
uniform float drop_tile = 0.8; // metres covered by the drop map
uniform vec2 drop_offset = vec2(0.0); // metres; give neighbouring panes different ones

uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear_mipmap;
uniform sampler2D depth_texture : hint_depth_texture, repeat_disable, filter_nearest;

const float GLASS_IOR = 1.52;
const float WATER_IOR = 1.333;

varying vec3 view_across;
varying vec3 view_down;

void vertex() {
	view_across = (MODELVIEW_MATRIX * vec4(TANGENT, 0.0)).xyz;
	view_down = (MODELVIEW_MATRIX * vec4(-BINORMAL, 0.0)).xyz;
}

// One surface, unpolarised light.
float fresnel(float cos_in, float ior) {
	float c = sqrt(max(1.0 - (1.0 - cos_in * cos_in) / (ior * ior), 0.0));
	float s = (cos_in - ior * c) / (cos_in + ior * c);
	float p = (ior * cos_in - c) / (ior * cos_in + c);
	return 0.5 * (s * s + p * p);
}

float luma(vec3 c) {
	return dot(c, vec3(0.2126, 0.7152, 0.0722));
}

vec4 cubic(float x) {
	vec4 n = vec4(1.0, 2.0, 3.0, 4.0) - x;
	vec4 s = n * n * n;
	vec3 w = vec3(s.x, s.y - 4.0 * s.x, s.z - 4.0 * s.y + 6.0 * s.x);
	return vec4(w, 6.0 - w.x - w.y - w.z) / 6.0;
}

// The blurred levels of the screen texture are coarse; plain filtering shows their pixels as squares.
vec3 smooth_level(vec2 uv, float level, vec2 viewport) {
	vec2 size = max(viewport / exp2(level), vec2(1.0));
	vec2 at = uv * size - 0.5;
	vec2 f = fract(at);
	at -= f;
	vec4 x = cubic(f.x);
	vec4 y = cubic(f.y);
	vec4 c = at.xxyy + vec2(-0.5, 1.5).xyxy;
	vec4 s = vec4(x.xz + x.yw, y.xz + y.yw);
	vec4 o = (c + vec4(x.yw, y.yw) / s) / size.xxyy;
	float sx = s.x / (s.x + s.y);
	float sy = s.z / (s.z + s.w);
	return mix(
		mix(textureLod(screen_texture, o.yw, level).rgb, textureLod(screen_texture, o.xw, level).rgb, sx),
		mix(textureLod(screen_texture, o.yz, level).rgb, textureLod(screen_texture, o.xz, level).rgb, sx), sy);
}

vec3 blurred(vec2 uv, float level, vec2 viewport) {
	float low = floor(level);
	return mix(smooth_level(uv, low, viewport), smooth_level(uv, low + 1.0, viewport), level - low);
}

float scene_z(vec2 uv, mat4 inv_projection) {
	vec4 p = inv_projection * vec4(uv * 2.0 - 1.0, textureLod(depth_texture, uv, 0.0).r, 1.0);
	return max(p.z / p.w, -4000.0);
}

// Where on the screen a ray that leaves the pane at `from` meets the scene.
vec2 meet_scene(vec3 from, vec3 ray, vec2 uv, mat4 projection, mat4 inv_projection) {
	ray.z = min(ray.z, -0.15);
	vec2 found = uv;
	float z = scene_z(uv, inv_projection);
	for (int i = 0; i < 2; i++) {
		vec4 clip = projection * vec4(from + ray * (max(from.z - z, 0.02) / -ray.z), 1.0);
		found = clip.xy / clip.w * 0.5 + 0.5;
		found = 1.0 - abs(1.0 - abs(found)); // past the edge of the picture: mirror it
		z = scene_z(found, inv_projection);
	}
	// Something in front of the pane is not behind it.
	return z > from.z ? uv : clamp(found, vec2(0.001), vec2(0.999));
}

float sheet_height(vec2 p) {
	return sin(p.x * 5.1 + 1.7 * sin(p.y * 2.3)) + 0.6 * sin(p.y * 7.7 + 2.1 * sin(p.x * 3.1)) + 0.35 * sin(dot(p, vec2(13.0, 9.0)));
}

void fragment() {
	if (!double_sided && !FRONT_FACING) {
		discard;
	}
	vec3 into = normalize(VERTEX);
	vec3 facing = normalize(NORMAL);
	vec3 outside = FRONT_FACING ? facing : -facing; // the rain side
	vec3 across = normalize(view_across);
	vec3 down = normalize(view_down);
	vec2 metres = UV * surface_size;

	// The dry pane: two surfaces, light bouncing between them.
	float cos_in = clamp(-dot(into, facing), 0.02, 1.0);
	float path = 1.0 / sqrt(1.0 - (1.0 - cos_in * cos_in) / (GLASS_IOR * GLASS_IOR));
	vec3 body = pow(max(transmission, vec3(0.0001)), vec3(path));
	float r = fresnel(cos_in, GLASS_IOR);
	vec3 through = (1.0 - r) * (1.0 - r) * body / (1.0 - r * r * body * body);
	float level = frost * 6.0;
	vec3 behind = vec3(0.0);
	float opacity;
	if (frost > 0.001) {
		behind = blurred(SCREEN_UV, level, VIEWPORT_SIZE) * through;
		opacity = 1.0;
	} else {
		float shared = min(through.r, min(through.g, through.b));
		behind = textureLod(screen_texture, SCREEN_UV, 0.0).rgb * (through - shared);
		opacity = 1.0 - shared;
	}

	vec3 bump = vec3(0.0);
	if (waviness > 0.0) {
		float h = sheet_height(metres);
		vec2 slope = vec2(sheet_height(metres + vec2(0.01, 0.0)) - h, sheet_height(metres + vec2(0.0, 0.01)) - h);
		bump = (across * slope.x + down * slope.y) * waviness * 0.08;
	}
	vec3 mirror = normalize(facing - bump);

	float water = 0.0;
	if (rain_amount > 0.0) {
		vec4 drops = texture(drop_map, (metres + drop_offset) / drop_tile);
		water = clamp(drops.b * rain_amount, 0.0, 1.0);
		if (water > 0.004) {
			vec2 slope = drops.rg / max(drops.b, 0.02);
			vec3 skin = normalize(outside - across * slope.x - down * slope.y);
			// Flat layers do not turn a ray, so the glass drops out and only the water's two sides are left.
			vec3 ray;
			float loss;
			if (FRONT_FACING) {
				ray = refract(refract(into, skin, 1.0 / WATER_IOR), outside, WATER_IOR);
				loss = 0.04;
			} else {
				vec3 inside = refract(into, facing, 1.0 / WATER_IOR);
				ray = refract(inside, -skin, WATER_IOR);
				loss = fresnel(clamp(dot(ray, skin), 0.02, 1.0), WATER_IOR) + 0.04;
			}
			if (dot(ray, ray) < 0.01) {
				// Total reflection at the rim: light from inside the drop, which is dark.
				ray = into;
				loss = 0.75;
			}
			// A drop squeezes a wide view into a few pixels. Blur by what one pixel spans: the bend within a
			// drop, or the spread of all drops in the pixel when they are too small to see.
			float pixel_angle = 2.0 / (PROJECTION_MATRIX[1][1] * VIEWPORT_SIZE.y);
			float spread = sqrt(max(drops.a / max(drops.b, 0.02) - dot(slope, slope), 0.0));
			float bend = max(length(fwidth(slope)), spread) * (WATER_IOR - 1.0) / pixel_angle;
			float drop_level = clamp(log2(1.0 + bend) - 0.5, frost * 4.0, 6.0);
			vec2 uv = meet_scene(VERTEX, normalize(ray), SCREEN_UV, PROJECTION_MATRIX, INV_PROJECTION_MATRIX);
			vec3 bent = blurred(uv, drop_level, VIEWPORT_SIZE) * body * (1.0 - clamp(loss, 0.0, 1.0));
			behind = mix(behind, bent, water);
			opacity = mix(opacity, 1.0, water);
			if (FRONT_FACING) {
				mirror = normalize(mix(mirror, skin, water));
			}
		}
	}

	// Godot adds the reflections, with F0 = 0.16 * SPECULAR^2 rising to 1 at grazing angles. Two surfaces reflect
	// more than that curve in between, so ask for the F0 that gives the right amount at this angle.
	float body_luma = luma(body);
	float both = r + r * (1.0 - r) * (1.0 - r) * body_luma * body_luma / (1.0 - r * r * body_luma * body_luma);
	float grazing = pow(1.0 - cos_in, 5.0);
	float f0 = clamp((both - grazing) / max(1.0 - grazing, 0.01), 0.02, 0.6);
	ALBEDO = vec3(0.0);
	METALLIC = 0.0;
	NORMAL = mirror;
	ROUGHNESS = max(mix(0.02 + 0.6 * frost, 0.04, water), 0.02);
	SPECULAR = sqrt(f0 / 0.16);
	EMISSION = behind;
	ALPHA = opacity;
}
