#[compute]
#version 450
// One level of the mipmap chain.

layout(local_size_x = 8, local_size_y = 8) in;
layout(set = 0, binding = 0, rgba16f) uniform restrict readonly image2D finer;
layout(set = 0, binding = 1, rgba16f) uniform restrict writeonly image2D coarser;

void main() {
	ivec2 p = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(p, imageSize(coarser)))) {
		return;
	}
	ivec2 q = p * 2;
	imageStore(coarser, p, 0.25 * (imageLoad(finer, q) + imageLoad(finer, q + ivec2(1, 0))
			+ imageLoad(finer, q + ivec2(0, 1)) + imageLoad(finer, q + ivec2(1, 1))));
}
