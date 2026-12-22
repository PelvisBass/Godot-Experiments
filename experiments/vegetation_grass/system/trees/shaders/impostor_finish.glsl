#[compute]
#version 450

// Last step of an impostor bake, on the whole atlas:
//   0 seed     every covered texel points at itself
//   1 spread   jump flooding inside each view: every empty texel finds the nearest covered one
//   2 resolve  empty texels take that texel's colour, normal and depth (alpha stays 0), so filtering and
//              mipmaps never mix in the background; depth moves into the normal's alpha; ambient occlusion

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(rgba8, set = 0, binding = 0) uniform restrict image2D albedo_img;
layout(rgba8, set = 0, binding = 1) uniform restrict image2D normal_img;
layout(rgba8, set = 0, binding = 2) uniform readonly restrict image2D surface_img; // depth, roughness, leaf
layout(rgba8, set = 0, binding = 3) uniform writeonly restrict image2D orm_img;
layout(rg16i, set = 0, binding = 4) uniform restrict readonly iimage2D nearest_in;
layout(rg16i, set = 0, binding = 5) uniform restrict writeonly iimage2D nearest_out;

layout(push_constant, std430) uniform Params {
	int stage;
	int stride;
	int cell;
	int pad;
} p;

const float COVERED = 0.05;

float ambient(ivec2 px, ivec2 view, float depth) {
	float blocked = 0.0;
	for (int i = 0; i < 24; i++) {
		float r = float(p.cell) * 0.09 * sqrt((float(i) + 0.5) / 24.0);
		float a = float(i) * 2.39996;
		ivec2 q = px + ivec2(round(vec2(cos(a), sin(a)) * r));
		if (q / p.cell != view || any(lessThan(q, ivec2(0))) || imageLoad(albedo_img, q).a < 0.3) {
			continue;
		}
		float in_front = depth - imageLoad(surface_img, q).r;
		blocked += smoothstep(0.004, 0.05, in_front) * (1.0 - smoothstep(0.12, 0.35, in_front));
	}
	return 1.0 - 0.75 * blocked / 24.0 * 1.6;
}

void main() {
	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(px, imageSize(albedo_img)))) {
		return;
	}
	ivec2 view = px / p.cell;

	if (p.stage == 0) {
		bool covered = imageLoad(albedo_img, px).a > COVERED;
		imageStore(nearest_out, px, ivec4(covered ? px : ivec2(-1), 0, 0));
	} else if (p.stage == 1) {
		ivec2 best = ivec2(-1);
		float best_d = 1e20;
		for (int y = -1; y <= 1; y++) {
			for (int x = -1; x <= 1; x++) {
				ivec2 q = px + ivec2(x, y) * p.stride;
				if (any(lessThan(q, view * p.cell)) || any(greaterThanEqual(q, (view + 1) * p.cell))) {
					continue;
				}
				ivec2 candidate = imageLoad(nearest_in, q).xy;
				if (candidate.x < 0) {
					continue;
				}
				vec2 d = vec2(candidate - px);
				if (dot(d, d) < best_d) {
					best_d = dot(d, d);
					best = candidate;
				}
			}
		}
		imageStore(nearest_out, px, ivec4(best, 0, 0));
	} else {
		ivec2 from = imageLoad(nearest_in, px).xy;
		float alpha = imageLoad(albedo_img, px).a;
		if (from.x < 0) {
			imageStore(normal_img, px, vec4(0.5, 1.0, 0.5, 0.5));
			imageStore(orm_img, px, vec4(1.0, 0.8, 0.0, 1.0));
			return;
		}
		vec4 surface = imageLoad(surface_img, from);
		// Covered texels are never written here with other values, so neighbours can read them in any order.
		if (from != px) {
			imageStore(albedo_img, px, vec4(imageLoad(albedo_img, from).rgb, alpha > COVERED ? alpha : 0.0));
		}
		imageStore(normal_img, px, vec4(imageLoad(normal_img, from).rgb, surface.r));
		imageStore(orm_img, px, vec4(ambient(from, view, surface.r), surface.g, surface.b, 1.0));
	}
}
