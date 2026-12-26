#[compute]
#version 450

// Ground shadow map: for each texel of a camera-centred square on the cloud-BASE plane, march the
// sun ray up through the layer and store its transmittance. Any point below the base reads the
// texel where its own sun ray crosses the base, so one 2D map serves every ground height.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

#include "cloud_params.glslinc"
#include "cloud_common.glslinc"

layout(r16f, set = 0, binding = 4) uniform writeonly image2D out_shadow;

void main() {
	ivec2 id = ivec2(gl_GlobalInvocationID.xy);
	int sz = imageSize(out_shadow).x;
	if (id.x >= sz || id.y >= sz) {
		return;
	}
	vec3 L = normalize(P.sun_dir.xyz);
	if (L.y < 0.02) {
		imageStore(out_shadow, id, vec4(1.0));
		return;
	}
	vec2 uv = (vec2(id) + 0.5) / float(sz);
	vec2 xz = P.shadow_map.xy + uv * P.shadow_map.z;
	// Start on the base plane (flat approximation: the map is local, a few tens of km).
	vec3 p0 = vec3(xz.x, P.layer.z + P.layer.x, xz.y);
	float thickness = P.layer.y - P.layer.x;
	float len = min(thickness / L.y, thickness * 4.0);
	const int N = 16;
	float ds = len / float(N);
	float tau = 0.0;
	for (int i = 0; i < N; i++) {
		vec3 p = p0 + L * (ds * (float(i) + 0.5));
		float h01;
		tau += cloud_density(p, false, h01) * P.light.x * ds;
	}
	imageStore(out_shadow, id, vec4(exp(-tau)));
}
