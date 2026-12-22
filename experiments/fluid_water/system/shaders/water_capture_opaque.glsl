#[compute]
#version 450

// Snapshots the pre-water opaque depth and color buffers during POST_OPAQUE
// so water shaders can write hardware Z-depth (depth_draw_always) for exact
// self-occlusion while reading unpolluted seabed depth and refracted color.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D src_depth;
layout(set = 0, binding = 1) uniform sampler2D src_color;
layout(r32f, set = 0, binding = 2) uniform restrict writeonly image2D dst_depth;
layout(rgba16f, set = 0, binding = 3) uniform restrict writeonly image2D dst_color;

layout(push_constant, std430) uniform Params {
	ivec2 size;
	ivec2 _pad;
} params;

void main() {
	ivec2 id = ivec2(gl_GlobalInvocationID.xy);
	if (id.x >= params.size.x || id.y >= params.size.y) {
		return;
	}
	float d = texelFetch(src_depth, id, 0).r;
	vec4 c = texelFetch(src_color, id, 0);
	imageStore(dst_depth, id, vec4(d, 0.0, 0.0, 0.0));
	imageStore(dst_color, id, c);
}
