// Shared by the simulated water surface and the open ocean around it.

// Integer hash. The usual fract(p * 127.1) puts every tenth cell exactly on the wrap, where rounding gives
// neighbouring cells different values and cuts straight edges into the noise.
float hash21(vec2 p) {
	uvec2 q = uvec2(ivec2(floor(p)) + 1000000);
	uint n = (q.x * 747796405u) ^ (q.y * 2891336453u);
	n = ((n >> 15u) ^ n) * 277803737u;
	return float((n >> 13u) ^ n) / 4294967295.0;
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// Foam as a mesh of bubble rafts: high along the cell walls. Two octaves.
float foam_cells(vec2 p) {
	float result = 0.0;
	float weight = 0.62;
	for (int o = 0; o < 2; o++) {
		vec2 base = floor(p);
		float d1 = 8.0;
		float d2 = 8.0;
		for (int i = 0; i < 9; i++) {
			vec2 cell = base + vec2(float(i % 3) - 1.0, float(i / 3) - 1.0);
			vec2 r = cell + vec2(hash21(cell), hash21(cell + 37.2)) - p;
			float d = dot(r, r);
			if (d < d1) { d2 = d1; d1 = d; } else if (d < d2) { d2 = d; }
		}
		result += weight * (1.0 - smoothstep(0.0, 0.55, sqrt(d2) - sqrt(d1)));
		p = p * 2.3 + 17.1;
		weight = 0.38;
	}
	return result;
}

// --- Open-ocean waves, set by FluidOpenOceanMesh ---------------------------------------------------

const int OCEAN_WAVES = 48;
uniform vec4 ocean_waves[48];  // k.x, k.z (rad/m), amplitude (m), angular frequency (rad/s)
uniform float ocean_phases[48];
uniform float ocean_time = 0.0;
uniform float ocean_choppiness = 0.8;

// Slope of the sea surface at `xz`. Waves smaller than a pixel are dropped, each by its own size, and
// the slope variance they would have added is returned in `lost` so it can go into the roughness: that
// is what keeps the distant sea free of moire. `fold` drops below 0 where crests overturn.
vec2 ocean_slope(vec2 xz, vec2 px, vec2 pz, float shortest_only, out float lost, out float fold) {
	vec2 slope = vec2(0.0);
	vec3 jacobian = vec3(0.0); // xx, zz, xz
	lost = 0.0;
	for (int i = 0; i < OCEAN_WAVES; i++) {
		vec4 w = ocean_waves[i];
		float k = length(w.xy);
		// shortest_only: 0 = every wave, otherwise only those shorter than this many metres.
		float use = shortest_only > 0.0 ? 1.0 - smoothstep(0.6, 1.0, 6.2832 / (k * shortest_only)) : 1.0;
		vec2 per_pixel = vec2(dot(px, w.xy), dot(pz, w.xy));
		float keep = exp(-0.35 * dot(per_pixel, per_pixel));
		float phase = dot(xz, w.xy) - w.w * ocean_time + ocean_phases[i];
		float a = w.z * use;
		slope -= w.xy * (a * keep * sin(phase));
		float c = a * keep * cos(phase) * ocean_choppiness / k;
		jacobian += vec3(w.x * w.x, w.y * w.y, w.x * w.y) * c;
		lost += 0.5 * a * a * k * k * (1.0 - keep * keep);
	}
	fold = (1.0 - jacobian.x) * (1.0 - jacobian.y) - jacobian.z * jacobian.z;
	return slope / max(vec2(1.0) - jacobian.xy, vec2(0.35));
}

// Displacement of the surface; `spacing` is the mesh's vertex distance there.
vec3 ocean_displacement(vec2 xz, float spacing) {
	vec3 sum = vec3(0.0);
	for (int i = 0; i < OCEAN_WAVES; i++) {
		vec4 w = ocean_waves[i];
		float k = length(w.xy);
		float amp = w.z * (1.0 - smoothstep(0.8, 1.9, k * spacing));
		float phase = dot(xz, w.xy) - w.w * ocean_time + ocean_phases[i];
		sum.y += amp * cos(phase);
		sum.xz -= w.xy * (amp * ocean_choppiness / k * sin(phase));
	}
	return sum;
}

// Normal and roughness for water whose smallest waves were filtered out (`lost` = their slope variance).
// Seen at a shallow angle, wave backs are hidden and only faces tilted towards the viewer show, so the
// mean visible normal leans that way. Without this the far sea mirrors the horizon and goes dark.
vec3 lean_to_viewer(vec3 n_world, vec3 to_viewer, float lost) {
	float spread = sqrt(0.5 * lost);
	float shallow = 1.0 - smoothstep(0.0, 4.0 * spread + 0.02, abs(to_viewer.y));
	vec2 toward = normalize(to_viewer.xz + vec2(1e-5));
	return normalize(n_world + vec3(toward.x, 0.0, toward.y) * spread * 1.2 * shallow);
}
