shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;
// Every glass shape of a layer, drawn in one pass over what is already on screen. The shapes are rounded boxes whose
// distances are blended, so neighbours run together like drops. The rim bends what is behind it towards the middle,
// each colour by a slightly different amount; the inside can magnify it or frost it.

const int MOST = 16;

uniform sampler2D screen : hint_screen_texture, filter_linear_mipmap, repeat_disable;
uniform int count = 0;
uniform vec4 boxes[MOST]; // centre and half size, in pixels
uniform vec4 looks[MOST]; // corner radius, frost 0 to 1, darkness 0 to 1, opacity
uniform vec4 optics[MOST]; // bend in pixels, rim width in pixels, magnification, glow 0 to 1
uniform vec2 size = vec2(1152.0, 648.0);
uniform vec2 pointer = vec2(-1000.0);
uniform float merge = 16.0; // how far apart shapes start to run together

// Distance to a rounded box (x), and the direction away from it (yz).
vec3 rounded_box(vec2 p, vec2 half_size, float radius) {
	vec2 way = vec2(p.x < 0.0 ? -1.0 : 1.0, p.y < 0.0 ? -1.0 : 1.0);
	vec2 w = abs(p) - half_size + radius;
	float inner = max(w.x, w.y);
	vec2 q = max(w, 0.0);
	float l = length(q);
	vec2 out_dir = inner > 0.0 ? q / max(l, 0.0001) : (w.x > w.y ? vec2(1.0, 0.0) : vec2(0.0, 1.0));
	return vec3((inner > 0.0 ? l : inner) - radius, way * out_dir);
}

vec3 behind(vec2 pixel, float frost, float turn) {
	vec2 uv = clamp(pixel / size, vec2(0.001), vec2(0.999));
	if (frost < 0.01) {
		return textureLod(screen, uv, 0.0).rgb;
	}
	// A spiral of blurry samples: smooth where one coarse mip level would show its blocks.
	vec3 sum = vec3(0.0);
	float radius = frost * 26.0;
	float level = frost * 4.2;
	for (int i = 0; i < 14; i++) {
		float r = sqrt((float(i) + 0.5) / 14.0) * radius;
		float a = float(i) * 2.399963 + turn;
		sum += textureLod(screen, clamp((pixel + vec2(cos(a), sin(a)) * r) / size, vec2(0.001), vec2(0.999)), level).rgb;
	}
	return sum / 14.0;
}

void fragment() {
	vec2 p = UV * size;
	float d = 1e5;
	vec2 g = vec2(0.0);
	vec4 look = vec4(0.0);
	vec4 optic = vec4(0.0, 1.0, 1.0, 0.0);
	vec2 centre = p;
	for (int i = 0; i < count; i++) {
		vec3 shape = rounded_box(p - boxes[i].xy, boxes[i].zw, min(looks[i].x, min(boxes[i].z, boxes[i].w)));
		float h = clamp(0.5 + 0.5 * (shape.x - d) / merge, 0.0, 1.0);
		if (i == 0) {
			h = 0.0;
		}
		d = i == 0 ? shape.x : mix(shape.x, d, h) - merge * h * (1.0 - h);
		g = mix(shape.yz, g, h);
		look = mix(looks[i], look, h);
		optic = mix(optics[i], optic, h);
		centre = mix(boxes[i].xy, centre, h);
	}
	if (d > 34.0 || look.a < 0.004) {
		discard;
	}

	float pixel_size = size.y * SCREEN_PIXEL_SIZE.y;
	float inside = smoothstep(0.6, -0.6, d / pixel_size);
	float shadow = d > -2.0 ? 0.34 * exp(-max(d, 0.0) / 11.0) * (0.55 + 0.45 * g.y) * (1.0 - smoothstep(20.0, 34.0, d)) : 0.0;
	vec3 glass = vec3(0.0);

	if (inside > 0.0) {
		float depth = max(-d, 0.0);
		float t = clamp(depth / optic.y, 0.0, 1.0);
		float steep = 1.0 - t;
		float bend = optic.x * steep * steep * steep;
		vec2 seen = centre + (p - centre) / optic.z;
		float turn = fract(sin(dot(floor(FRAGCOORD.xy), vec2(12.9898, 78.233))) * 43758.5453) * 0.6;
		vec2 push = -g * bend;
		glass.r = behind(seen + push * 0.84, look.y, turn).r;
		glass.g = behind(seen + push, look.y, turn).g;
		glass.b = behind(seen + push * 1.18, look.y, turn).b;

		float grey = dot(glass, vec3(0.2126, 0.7152, 0.0722));
		glass = max(mix(vec3(grey), glass, 1.0 + 0.35 * look.y), 0.0);
		glass = mix(glass, vec3(0.035, 0.04, 0.055), look.z);

		// Light from the upper left, leaning towards the pointer when it is close.
		vec2 to_pointer = pointer - p;
		float close = exp(-dot(to_pointer, to_pointer) / 26000.0);
		vec2 light = normalize(mix(normalize(vec2(-0.55, -0.83)), to_pointer / max(length(to_pointer), 1.0), close * 0.75));
		float facing = dot(g, light);
		float lit = pow(max(facing, 0.0), 2.0) + 0.45 * pow(max(-facing, 0.0), 3.0);
		float line = 1.0 - smoothstep(0.7, 1.9, depth);
		glass += vec3(1.0) * line * (0.13 + 0.72 * lit);
		glass += vec3(0.86, 0.93, 1.0) * pow(steep, 3.0) * (0.05 + 0.17 * lit);
		glass += vec3(0.9, 0.95, 1.0) * (0.02 + optic.w * 0.13 + close * 0.07);
		glass *= 1.0 - 0.16 * pow(steep, 2.0) * max(-facing, 0.0);
	}
	float alpha = inside + shadow * (1.0 - inside);
	COLOR = vec4(glass * inside, alpha) * look.a;
}
