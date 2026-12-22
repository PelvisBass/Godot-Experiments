#[compute]
#version 450

// Orthographic reversed-Z depth to metres (distance along the view, or world height).

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
layout(set = 0, binding = 0) uniform sampler2D depth_tex;
layout(r32f, set = 0, binding = 1) uniform restrict writeonly image2D target;
layout(push_constant, std430) uniform Push {
	float near;
	float far;
	float camera_height;
	float store_height;
} push;

void main() {
	ivec2 p = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(p, imageSize(target)))) {
		return;
	}
	float raw = texelFetch(depth_tex, p, 0).r;
	float dist = push.near + (1.0 - raw) * (push.far - push.near);
	float value = push.store_height > 0.5 ? push.camera_height - dist : dist;
	if (raw <= 0.0) {
		value = push.store_height > 0.5 ? -10000.0 : 10000.0;
	}
	imageStore(target, p, vec4(value));
}
