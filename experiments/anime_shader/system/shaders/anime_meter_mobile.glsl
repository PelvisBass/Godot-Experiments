#[compute]
#version 450
// TAKE copies the readings of the characters in view out of the tiny picture. BLEND, in every frame, moves the light of
// each character towards its last reading. What is in `light` is written down in anime_meter.glsl.
//
// One row of `raw` per character: 0-5 the six directions, 6 x sunlight, w 1 once there is a reading.

layout(local_size_x = 1, local_size_y = 1, local_size_z = 1) in;
layout(set = 0, binding = 0) uniform sampler2D picture;
layout(rgba32f, set = 0, binding = 1) uniform image2D light;
layout(std430, set = 0, binding = 2) readonly buffer Points { vec4 points[]; }; // w: 0 unused, 1 in use, 2 new
layout(rgba32f, set = 0, binding = 3) uniform image2D raw;
layout(push_constant, std430) uniform Push {
	int step; // 0 take, 1 blend
	float blend;
	float under_sun;
	float brightness; // what the renderer has divided the picture by
} push;

const vec3 LUMA = vec3(0.299, 0.587, 0.114);

vec3 cell(int row, int index) {
	ivec2 corner = ivec2(row % 16, row / 16) * ivec2(5, 4);
	return texelFetch(picture, corner + ivec2(index % 5, index / 5), 0).rgb;
}

void main() {
	int row = int(gl_GlobalInvocationID.x);
	if (push.step == 0) {
		vec3 proof = cell(row, 0);
		if (points[row].w < 0.5 || proof.r < 8.0 || proof.b < 8.0 || proof.g > 1.0) {
			return; // not in view
		}
		for (int i = 0; i < 6; i++) {
			vec3 side = vec3(cell(row, 1 + i * 3).r, cell(row, 2 + i * 3).g, cell(row, 3 + i * 3).b);
			imageStore(raw, ivec2(i, row), vec4(side * push.brightness, 1.0));
		}
		imageStore(raw, ivec2(6, row), vec4(min(cell(row, 19).r * push.brightness, 1.0), 0.0, 0.0, 1.0));
		return;
	}
	if (points[row].w < 0.5 || points[row].w > 1.5) {
		for (int i = 0; i < 9; i++) {
			imageStore(light, ivec2(i, row), vec4(0.0));
		}
		imageStore(raw, ivec2(6, row), vec4(0.0));
		return;
	}
	vec4 sunlight = imageLoad(raw, ivec2(6, row));
	if (sunlight.w < 0.5) {
		return;
	}
	float blend = imageLoad(light, ivec2(1, row)).w > 0.5 ? push.blend : 1.0;
	float sun = mix(imageLoad(light, ivec2(7, row)).w, sunlight.x, blend);
	float keep = mix(1.0, push.under_sun, sun);
	vec3 side[6];
	vec3 average = vec3(0.0);
	for (int i = 0; i < 6; i++) {
		side[i] = mix(imageLoad(light, ivec2(i + 1, row)).rgb, imageLoad(raw, ivec2(i, row)).rgb * keep, blend);
		imageStore(light, ivec2(i + 1, row), vec4(side[i], 1.0));
		average += side[i] / 6.0;
	}
	imageStore(light, ivec2(7, row), vec4(average, sun));
	vec3 pull = vec3(dot(side[0] - side[1], LUMA), dot(side[2] - side[3], LUMA), dot(side[4] - side[5], LUMA)) * 0.5;
	float amount = length(pull);
	imageStore(light, ivec2(8, row), vec4(amount > 1e-5 ? pull / amount : vec3(0.0, 1.0, 0.0), amount / max(dot(average, LUMA), 1e-4)));
}
