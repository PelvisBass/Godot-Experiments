#[compute]
#version 450

// Pass 1 of Narrow-Range Screen-Space Fluid Rendering (SSFR):
// Clears half-res atomic depth/thickness/foam buffers and snapshots current
// post-transparent scene color into a scratch texture for race-free refraction.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D src_color;
layout(rgba16f, set = 0, binding = 1) uniform restrict writeonly image2D dst_color_copy;

// Flat SSFR half-res atomic buffers:
// depth_uint: floatBitsToUint(linear_view_z), init = 0x7F7FFFFFu (+FLT_MAX)
// thick_uint: fixed-point optical thickness (scale 65536)
// foam_uint:  fixed-point foam/aeration weight (scale 65536)
layout(std430, set = 0, binding = 2) writeonly buffer DepthBuf { uint depth_uint[]; };
layout(std430, set = 0, binding = 3) writeonly buffer ThickBuf { uint thick_uint[]; };
layout(std430, set = 0, binding = 4) writeonly buffer FoamBuf  { uint foam_uint[];  };

layout(push_constant, std430) uniform Params {
	ivec2 full_size;
	ivec2 half_size;
} p;

void main() {
	ivec2 id = ivec2(gl_GlobalInvocationID.xy);
	if (id.x < p.full_size.x && id.y < p.full_size.y) {
		vec4 c = texelFetch(src_color, id, 0);
		imageStore(dst_color_copy, id, c);
	}
	if (id.x < p.half_size.x && id.y < p.half_size.y) {
		int idx = id.y * p.half_size.x + id.x;
		depth_uint[idx] = 0x7F7FFFFFu;
		thick_uint[idx] = 0u;
		foam_uint[idx] = 0u;
	}
}
