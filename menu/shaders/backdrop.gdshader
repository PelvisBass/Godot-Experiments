shader_type canvas_item;
render_mode unshaded;
// A demo's picture filling the screen. Its depth map lets near things move more than far ones, and a new picture
// arrives behind an expanding ring of liquid that bends both.

uniform sampler2D picture_a : source_color, filter_linear, repeat_disable;
uniform sampler2D depth_a : filter_linear, repeat_disable, hint_default_black;
uniform sampler2D picture_b : source_color, filter_linear, repeat_disable;
uniform sampler2D depth_b : filter_linear, repeat_disable, hint_default_black;

uniform vec2 size = vec2(1152.0, 648.0);
uniform vec2 look = vec2(0.0); // where the visitor leans, -1 to 1
uniform float parallax = 0.019;
uniform float zoom = 1.07;

uniform vec2 origin = vec2(0.0); // where the ring starts, in pixels of this control
uniform float progress : hint_range(0.0, 1.0) = 0.0; // 0 shows a, 1 shows b
uniform float dissolve : hint_range(0.0, 1.0) = 0.0; // the ring uncovers what lies behind this control instead

uniform float shade : hint_range(0.0, 1.0) = 1.0; // darkening that keeps the text readable
uniform float opacity : hint_range(0.0, 1.0) = 1.0;

const float RING = 150.0;

vec2 cover(vec2 uv, vec2 picture_size) {
	float ratio = (size.x / size.y) / (picture_size.x / picture_size.y);
	vec2 fit = ratio > 1.0 ? vec2(1.0, 1.0 / ratio) : vec2(ratio, 1.0);
	return (uv - 0.5) * fit / zoom + 0.5;
}

// The point that ends up at uv once everything has moved by its nearness: a few rounds of looking it up again.
vec2 lean(sampler2D depth_map, vec2 uv) {
	vec2 found = uv;
	for (int i = 0; i < 4; i++) {
		float near = textureLod(depth_map, found, 0.0).r;
		found = uv + look * parallax * (near - 0.45);
	}
	return found;
}

vec3 show(sampler2D picture, sampler2D depth_map, vec2 pixel, vec2 split) {
	vec2 picture_size = vec2(textureSize(picture, 0));
	vec2 uv = lean(depth_map, cover(pixel / size, picture_size));
	vec2 fringe = split / size;
	return vec3(textureLod(picture, uv - fringe, 0.0).r, textureLod(picture, uv, 0.0).g, textureLod(picture, uv + fringe, 0.0).b);
}

void fragment() {
	vec2 pixel = UV * size;
	vec2 from_origin = pixel - origin;
	float away = length(from_origin);
	vec2 outward = from_origin / max(away, 0.001);
	float reach = length(max(origin, size - origin)) + RING * 2.0;
	// A ragged edge, so that it reads as liquid and not as a circle.
	float angle = atan(from_origin.y, from_origin.x);
	float wobble = sin(angle * 3.0 + progress * 5.0) * 14.0 + sin(angle * 7.0 - progress * 9.0) * 6.0;
	float front = progress * reach - RING * 0.5 + wobble * smoothstep(0.0, 0.2, progress);
	float behind = front - away; // positive once the ring has passed

	float crest = progress > 0.0 && progress < 1.0 ? exp(-pow(behind / (RING * 0.42), 2.0)) : 0.0;
	float slope = -behind / (RING * 0.42) * crest;
	vec2 bent = pixel + outward * slope * 62.0;
	vec2 split = outward * crest * 5.0;
	float arrived = smoothstep(-1.5, 1.5, behind);

	vec3 color;
	float alpha = 1.0;
	if (dissolve > 0.5) {
		color = show(picture_a, depth_a, bent, split);
		alpha = 1.0 - smoothstep(-30.0, 60.0, behind);
	} else if (progress <= 0.0) {
		color = show(picture_a, depth_a, pixel, vec2(0.0));
	} else if (progress >= 1.0) {
		color = show(picture_b, depth_b, pixel, vec2(0.0));
	} else {
		color = arrived > 0.5 ? show(picture_b, depth_b, bent, split) : show(picture_a, depth_a, bent, split);
	}

	// Dark on the left and along the bottom, where the text and the cards are.
	vec2 at = UV;
	float text_side = 1.0 - smoothstep(0.0, min(820.0 / size.x, 0.8), at.x);
	float low = smoothstep(0.45, 1.0, at.y);
	float high = 1.0 - smoothstep(0.0, 0.2, at.y);
	float dark = 1.0 - (1.0 - 0.74 * text_side) * (1.0 - 0.72 * low) * (1.0 - 0.4 * high) * 0.9;
	vec3 night = vec3(0.012, 0.014, 0.022);
	color = mix(color, night, dark * shade);

	// Light caught by the crest.
	color += vec3(0.75, 0.88, 1.0) * crest * crest * max(dot(outward, normalize(vec2(-0.6, -0.8))), 0.0) * 0.28;
	color += (fract(sin(dot(FRAGCOORD.xy, vec2(12.9898, 78.233))) * 43758.5453) - 0.5) / 255.0;
	COLOR = vec4(color, alpha * opacity);
}
