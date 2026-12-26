#[compute]
#version 450

// Half-resolution cloud ray march.
//  out_cloud : rgb in-scattered luminance, a = view transmittance through the clouds
//  out_depth : r = transmittance-weighted cloud distance (for reprojection), g = scene distance
// Each frame traces a different full-res pixel of every 2x2 block (rotating jitter); the temporal
// pass accumulates them, i.e. quarter-res trace + temporal upsampling.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

#include "cloud_params.glslinc"
#include "cloud_common.glslinc"

layout(set = 0, binding = 4) uniform sampler2D scene_depth;
layout(rgba16f, set = 0, binding = 5) uniform writeonly image2D out_cloud;
layout(rg32f, set = 0, binding = 6) uniform writeonly image2D out_depth;

const float FAR = 1e7;

vec3 view_ray(vec2 uv, float raw_depth, out float scene_dist) {
	vec4 v = P.inv_proj * vec4(uv * 2.0 - 1.0, raw_depth, 1.0);
	v.xyz /= v.w;
	// Reversed Z: 0 = far plane / sky.
	scene_dist = raw_depth <= 1e-7 ? FAR : length(v.xyz);
	vec4 vn = P.inv_proj * vec4(uv * 2.0 - 1.0, 1.0, 1.0);
	vec3 dir_v = normalize(vn.xyz / vn.w);
	return normalize((P.cam_to_world * vec4(dir_v, 0.0)).xyz);
}

// Air between a point and the edge of the atmosphere, relative to straight up from sea level, for a gas that
// thins out by a factor of e every `scale_height`. Follows the curve of the planet and goes on below the
// horizon, where it grows so fast that the ground's shadow follows from it. Schueler, GPU Pro 3 (2012).
float air_mass(float altitude, float mu, float scale_height) {
	float x = P.cam_pos.w / scale_height;
	float h = altitude / scale_height;
	float c = 1.2533141 * sqrt(x + h); // the value for a horizontal ray, sqrt(pi / 2 x)
	if (mu >= 0.0) {
		return c / ((c - 1.0) * mu + 1.0) * exp(-h);
	}
	float x0 = sqrt(max(1.0 - mu * mu, 0.0)) * (x + h);
	return 2.5066283 * sqrt(x0) * exp(min(x - x0, 40.0)) - c / (1.0 - (c - 1.0) * mu) * exp(-h);
}

// Sunlight left at a point, per colour, relative to a high sun seen from the ground. Coefficients of the clear
// atmosphere after Hillaire 2020: Rayleigh scattering, haze, ozone absorption.
vec3 sunlight_through_air(vec3 p, vec3 L) {
	const vec3 RAYLEIGH = vec3(5.802, 13.558, 33.1) * 1e-6 * 8000.0;
	const vec3 OZONE = vec3(0.650, 1.881, 0.085) * 1e-6 * 15000.0;
	float haze = 4.44e-6 * 1200.0 * P.air.y;
	float R = P.cam_pos.w;
	vec3 up = normalize(vec3(p.x - P.cam_pos.x, p.y - P.layer.z + R, p.z - P.cam_pos.z));
	float mu = dot(up, L);
	float alt = max(altitude_of(p), 0.0);
	// Ozone sits far above every cloud, around 25 km.
	float r = (R + alt) / (R + 25000.0);
	float ozone = 1.0 / sqrt(max(1.0 - r * r * (1.0 - mu * mu), 1e-4));
	vec3 tau = RAYLEIGH * (air_mass(alt, mu, 8000.0) - 1.0) + OZONE * (ozone - 1.0)
			+ haze * (air_mass(alt, mu, 1200.0) - 1.0);
	return exp(-tau);
}

vec3 sun_at(vec3 p, vec3 L) {
	vec3 given = P.sun_color.rgb * P.sun_dir.w;
	return P.air.x > 0.0 ? mix(given, vec3(P.air.z) * sunlight_through_air(p, L), P.air.x) : given;
}

// Optical depth toward the sun. Steps are in absolute metres so billow-scale self-shadowing stays
// crisp however thick the layer is; the step grows along the ray, then one long cone-tail sample.
float light_optical_depth(vec3 p, vec3 L, int steps) {
	float base_ds = 35.0;
	float tau = 0.0;
	float t = 0.0;
	for (int i = 0; i < steps; i++) {
		float ds = base_ds * (1.0 + float(i) * 1.1);
		t += ds;
		float h01;
		tau += cloud_density(p + L * (t - ds * 0.5), i >= 3, h01) * ds;
	}
	float far_ds = 1400.0;
	float h01f;
	tau += cloud_density(p + L * (t + far_ds * 0.5), true, h01f) * far_ds * 0.6;
	return tau * P.light.x;
}

// Thin upper layers (altocumulus sheet, cirrus) evaluated as lit 2D slabs on their own shell:
// one intersection, a few noise reads, the same phase/ambient model as the volumetric clouds.
// Returns rgb luminance and alpha; t_hit = distance to the slab (or -1).
vec4 upper_layer(vec3 ro, vec3 dir, float cam_alt, float alt, float cov, bool cirrus, float scene_dist, float cos_t, out float t_hit) {
	t_hit = -1.0;
	if (cov <= 0.001) {
		return vec4(0.0);
	}
	vec2 hit = ray_shell(cam_alt, dir, alt - P.layer.z);
	float t = cam_alt < alt - P.layer.z ? hit.y : hit.x;
	if (t <= 0.0 || t > scene_dist || t > P.layer.w * 2.0) {
		return vec4(0.0);
	}
	vec3 q = ro + dir * t;
	float d;
	if (cirrus) {
		// Long fibrous streaks stretched along the upper wind, broken up by a large-scale field.
		// The streak frame and its offsets come from the script (eased angle, wrapped offsets).
		vec2 wdir = P.shape_offset.zw;
		vec2 uv = vec2(dot(q.xz, wdir), dot(q.xz, vec2(-wdir.y, wdir.x))) + P.upper_offset.zw;
		float large = textureLod(shape_tex, vec3(uv / 45000.0, 0.21), 0.0).r;
		// Domain warp so the strands bend and fan out instead of running in parallel rows.
		vec2 warp = textureLod(shape_tex, vec3(uv / 45000.0, 0.66), 0.0).gb - 0.5;
		vec2 wuv = uv + vec2(warp.x * 1200.0, warp.y * 700.0);
		float streak = textureLod(detail_tex, vec3(wuv.x / 12000.0, 0.37, wuv.y / 1300.0), 0.0).r;
		float fine = textureLod(detail_tex, vec3(wuv.x / 4000.0, 0.71, wuv.y / 350.0), 0.0).g;
		float n = large * 0.6 + streak * 0.28 + fine * 0.12;
		d = saturate(remap(n, 1.0 - cov * 0.7, 1.0, 0.0, 1.0));
		d = d * d * 0.4;
	} else {
		// Altocumulus: small rounded cells, only inside large patches (never an even sprinkle).
		vec2 xz = q.xz + P.upper_offset.xy;
		float large = textureLod(shape_tex, vec3(xz / 40000.0, 0.53), 0.0).r;
		float patch_mask = smoothstep(1.0 - cov, 1.0 - cov + 0.3, large);
		float cells = textureLod(shape_tex, vec3(xz / 3200.0, 0.13), 0.0).a;
		float fine = textureLod(detail_tex, vec3(xz / 900.0, 0.29).xzy, 0.0).g;
		float cn = cells * 0.75 + fine * 0.25;
		// Overcast skies merge the cells into a sheet (altostratus).
		float sheet = smoothstep(0.6, 0.9, cov);
		d = patch_mask * mix(smoothstep(0.42, 0.75, cn), 0.6 + cn * 0.4, sheet) * 0.55;
	}
	if (d <= 0.0) {
		return vec4(0.0);
	}
	// Optical thickness of the slab along the view ray (thin, so cap the grazing path length).
	float thick = cirrus ? 3.0 : 6.0;
	float tau = d * thick / max(abs(dir.y), 0.08);
	float alpha = 1.0 - exp(-tau);
	float phase = max(dual_lobe(cos_t, cirrus ? 0.7 : 1.0), P.fluff.x);
	vec3 sun_lum = sun_at(q, normalize(P.sun_dir.xyz));
	// Thin layers are mostly single-scattering; ice crystals (cirrus) scatter more forward.
	// Thicker parts shadow themselves a little; the sheet is far dimmer than a sunlit cumulus top.
	float self_shadow = cirrus ? 1.0 : mix(1.0, 0.45, saturate(d * 1.6));
	vec3 col = sun_lum * phase * (cirrus ? 1.0 : 0.8) * self_shadow + P.amb_top.rgb * P.amb_top.w * 0.9;
	col *= P.steps.w;
	float air = exp(-t * P.haze.w * 0.6);
	col = col * air + P.haze.rgb * (1.0 - air);
	t_hit = t;
	return vec4(col * alpha, alpha);
}

// Full-res pixel a trace texel samples this frame (rotating 2x2 jitter when tracing at half res).
ivec2 full_pixel(ivec2 id, int factor) {
	return min(id * factor + ivec2(P.jitter.xy), P.sizes.xy - 1);
}

// World ray direction through the centre of a trace texel, ignoring depth.
vec3 texel_dir(ivec2 id, int factor) {
	vec2 uv = (vec2(full_pixel(id, factor)) + 0.5) / vec2(P.sizes.xy);
	vec4 vn = P.inv_proj * vec4(uv * 2.0 - 1.0, 1.0, 1.0);
	return normalize((P.cam_to_world * vec4(normalize(vn.xyz / vn.w), 0.0)).xyz);
}

void main() {
	int factor = max(P.sizes.x / max(P.sizes.z, 1), 1);
	ivec2 id = ivec2(gl_GlobalInvocationID.xy);

	// Variable-rate trace. Inside the reduced-rate cones (straight up / straight down, where players
	// rarely look) each trace texel is traced one frame in four, rotating through its 2x2 block.
	// To actually save GPU time the skipping must be coherent per workgroup (a wave with one busy
	// thread costs as much as a full one), so a reduced 16x16 tile is handled by ONE of its four
	// 8x8 workgroups, which traces the active texel of every 2x2 block; the other three exit. The
	// skipped texels are marked (alpha -1) and filled by the temporal pass.
	ivec2 group = ivec2(gl_WorkGroupID.xy);
	ivec2 tile = group >> 1;
	ivec2 phase = ivec2(P.frame.x & 1, (P.frame.x >> 1) & 1);
	vec3 tile_dir = texel_dir(min(tile * 16 + 8, P.sizes.zw - 1), factor);
	bool reduced_tile = P.frame.w == 0 && (tile_dir.y > P.lod.x || -tile_dir.y > P.lod.y);
	if (reduced_tile) {
		if (any(notEqual(group & 1, ivec2(0)))) {
			return;
		}
		id = tile * 16 + ivec2(gl_LocalInvocationID.xy) * 2 + phase;
	}
	if (id.x >= P.sizes.z || id.y >= P.sizes.w) {
		return;
	}
	ivec2 full_px = full_pixel(id, factor);
	vec2 uv = (vec2(full_px) + 0.5) / vec2(P.sizes.xy);
	float raw = texelFetch(scene_depth, full_px, 0).r;
	float scene_dist;
	vec3 dir = view_ray(uv, raw, scene_dist);
	vec3 ro = P.cam_pos.xyz;

	float cam_alt = altitude_of(ro);
	float base = P.layer.x;
	float top = P.layer.y;

	// --- Segment of the ray inside the cloud shell ------------------------------------------
	float t0 = -1.0, t1 = -1.0;
	vec2 ground = ray_shell(cam_alt, dir, 0.0);
	vec2 sb = ray_shell(cam_alt, dir, base);
	vec2 st = ray_shell(cam_alt, dir, top);
	if (cam_alt < base) {
		bool hits_ground = ground.x > 0.0;
		if (!hits_ground && sb.y > 0.0) {
			t0 = sb.y;
			t1 = st.y;
		}
	} else if (cam_alt <= top) {
		t0 = 0.0;
		t1 = st.y;
		if (sb.x > 0.0) {
			t1 = min(t1, sb.x);
		}
	} else if (st.x > 0.0) {
		t0 = st.x;
		t1 = st.y;
		if (sb.x > 0.0) {
			t1 = min(t1, sb.x);
		}
	}
	t1 = min(t1, min(scene_dist, P.layer.w));

	if (reduced_tile) {
		// Mark the three texels of this 2x2 block that are not traced this frame. Their depth gets
		// a cheap estimate (shell entry, own scene distance) for the composite's depth weights.
		for (int k = 1; k < 4; k++) {
			ivec2 b = (id & ~1) + ((phase + ivec2(k & 1, k >> 1)) & 1);
			if (b.x >= P.sizes.z || b.y >= P.sizes.w) {
				continue;
			}
			ivec2 fp = full_pixel(b, factor);
			float sd;
			view_ray((vec2(fp) + 0.5) / vec2(P.sizes.xy), texelFetch(scene_depth, fp, 0).r, sd);
			float est = (t1 > t0 && t0 >= 0.0) ? t0 : min(sd, P.layer.w);
			imageStore(out_cloud, b, vec4(0.0, 0.0, 0.0, -1.0));
			imageStore(out_depth, b, vec2(est, sd).xyxy);
		}
	}

	vec3 L_sum = vec3(0.0);
	float T = 1.0;
	float depth_w = 0.0;
	float depth_acc = 0.0;
	int debug = P.frame.w;

	// Upper layers (thin lit slabs). Each is composited at the point where the ray crosses it, in
	// order with the volume: the volume spans their altitudes, so camera altitude alone cannot say
	// which is in front.
	vec4 up_col[2];
	float up_t[2];
	vec3 L_up = vec3(0.0);
	{
		float cos_u = dot(dir, normalize(P.sun_dir.xyz));
		for (int k = 0; k < 2; k++) {
			bool cirrus = k == 1;
			float th;
			up_col[k] = (debug == 0 || debug >= 4)
				? upper_layer(ro, dir, cam_alt, cirrus ? P.upper.z : P.upper.x, cirrus ? P.upper.w : P.upper.y, cirrus, scene_dist, cos_u, th)
				: vec4(0.0);
			up_t[k] = (th > 0.0 && up_col[k].a > 0.0) ? th : 1e30;
		}
		if (up_t[1] < up_t[0]) {
			vec4 c = up_col[0]; up_col[0] = up_col[1]; up_col[1] = c;
			float tt = up_t[0]; up_t[0] = up_t[1]; up_t[1] = tt;
		}
	}
	int up_next = 0;
	float up_first_t = up_t[0];

	if (t1 > t0 && t0 >= 0.0 && t0 < P.layer.w) {
		vec3 L = normalize(P.sun_dir.xyz);
		float cos_t = dot(dir, L);
		int max_steps = P.frame.y;
		int light_steps = P.frame.z;
		float jit = ign(vec2(full_px), P.frame.x);

		// Phase per scattering octave is direction-only, so evaluate it once per ray.
		int octaves = int(P.light3.y + 0.5);
		float phase_oct[4];
		float g_scale = 1.0;
		for (int k = 0; k < 4; k++) {
			phase_oct[k] = dual_lobe(cos_t, g_scale);
			if (k == 0) {
				// Back-scatter floor: the HG lobes underestimate light scattered back toward a
				// viewer facing away from the sun, which leaves those clouds grey (see docs).
				phase_oct[k] = max(phase_oct[k], P.fluff.x);
			}
			g_scale *= P.light3.x;
		}
		// Silver lining: extra forward-scattered light near the sun direction.
		float silver = 1.0 + P.light3.z * pow(saturate(cos_t), 12.0);

		float t = t0;
		float ds0 = clamp(max(P.steps.x, t0 * P.steps.z), P.steps.x, P.steps.y);
		t += ds0 * jit;
		int empty_run = 0;
		int taken = 0;
		for (int i = 0; i < 512; i++) {
			if (taken >= max_steps || t >= t1 || T < 0.004) {
				break;
			}
			float ds = clamp(max(P.steps.x, t * P.steps.z), P.steps.x, P.steps.y);
			while (up_next < 2 && up_t[up_next] <= t) {
				L_up += T * up_col[up_next].rgb;
				T *= 1.0 - up_col[up_next].a;
				up_next++;
			}
			vec3 p = ro + dir * t;
			float h01;
			float cheap = cloud_density(p, true, h01);
			taken++;
			if (cheap <= 0.0) {
				// Empty-space skipping: stride further while nothing is found.
				empty_run++;
				t += ds * (empty_run > 2 ? 2.5 : 1.5);
				continue;
			}
			if (empty_run > 0) {
				// Step back so the first full sample is not deep inside the cloud.
				t = max(t - ds, t0);
				p = ro + dir * t;
				empty_run = 0;
			}
			float dp_here;
			float dens = cloud_density_full(p, false, h01, dp_here);
			if (dens > 0.0) {
				float sigma_t = dens * P.light.x;
				// Dark edges: lower albedo where the medium is thin (subtle; see Hillaire 2020).
				float edge = smoothstep(0.0, 0.35, dens / max(P.weather.z, 0.05));
				float albedo = P.light.y * mix(1.0 - P.light3.w, 1.0, edge);
				float sigma_s = sigma_t * albedo;

				// Light-march LOD: far samples are small on screen, so they get half the light steps.
				int ls = (P.lod.z > 0.0 && t > P.lod.z) ? max(light_steps / 2, 2) : light_steps;
				float tau_l = light_optical_depth(p, L, ls);
				// Multiple scattering as octaves of single scattering (Wrenninge 13).
				float a_k = 1.0, b_k = 1.0;
				float direct = 0.0;
				for (int k = 0; k < 4; k++) {
					if (k >= octaves) {
						break;
					}
					direct += b_k * phase_oct[k] * exp(-tau_l * a_k);
					a_k *= P.light2.z;
					b_k *= P.light2.w;
				}
				direct *= silver;
				// Light scattered so often that it comes from everywhere. It falls off with one over the depth, not
				// exponentially, which is why a closed deck is bright grey from below.
				direct = max(direct, P.sun_color.w * max(L.y, 0.15) / (1.0 + 0.11 * tau_l));
				// Optional Beer-Powder darkening of the sunward-facing edges (Schneider 15).
				float powder = mix(1.0, 1.0 - exp(-sigma_t * 220.0), P.light2.y);
				vec3 ambient = mix(P.amb_bottom.rgb * (1.0 - h01) * 0.8, P.amb_top.rgb, saturate(h01 * 1.3 + 0.15)) * P.amb_top.w;
				// Sky light reaches the envelope surface but not the core or the creases between
				// billows: darken by depth into the envelope and by the sunward occlusion we already
				// marched (a cheap stand-in for the upper-hemisphere visibility).
				float amb_vis = pow(saturate(1.0 - dp_here), 0.5) * mix(0.3, 1.0, exp(-tau_l * 0.12));
				ambient *= mix(1.0, amb_vis, P.fluff.y);

				if (debug == 4) {
					ambient = vec3(0.0); // direct light only
				} else if (debug == 5) {
					direct = 0.0; // ambient only
				}
				vec3 S_phys = (sun_at(p, L) * direct * powder + ambient) * sigma_s;
				vec3 S = S_phys;
				if (P.style1.x > 0.001) {
					// Stylized: quantize the sun term into bands and map onto artist tints.
					float lit = saturate(exp(-tau_l * 0.6) * mix(0.75, 1.15, h01));
					float bands = max(P.style1.y, 1.0);
					float x = lit * bands;
					float soft = max(P.style1.z, 0.001);
					float q = (floor(x) + smoothstep(0.5 - soft, 0.5 + soft, fract(x))) / bands;
					vec3 tint = mix(P.style_shadow.rgb, P.style_lit.rgb, saturate(q));
					// Shadowed bands still get form from the crease / core occlusion, so big clouds
					// seen from below are not one flat shadow colour.
					tint *= mix(1.0, mix(0.6, 1.0, amb_vis), (1.0 - saturate(q)) * P.fluff.y);
					float rim = pow(saturate(cos_t), 6.0) * (1.0 - edge) * P.style_rim.w;
					// Scaled to match the physical branch: an isotropic phase is ~1/(4 pi) = 0.08, so a
					// fully lit stylized texel lands near the brightness of a lit physical one.
					vec3 col = (tint + P.style_rim.rgb * rim) * (P.sun_dir.w * 0.12);
					vec3 S_style = (col + ambient * P.style_shadow.w) * sigma_s;
					S = mix(S_phys, S_style, P.style1.x);
				}

				// Lightning inside the cloud: a point source whose light diffuses outwards.
				if (P.lod.w > 0.0) {
					float far = distance(p, vec3(P.amb_bottom.w, P.shear.w, P.style_lit.w));
					S += vec3(0.62, 0.72, 1.0) * (P.lod.w * sigma_s * 14.0 * exp(-far / 900.0) / (1.0 + far * far / 160000.0));
				}

				// Energy-conserving integration over the step (Hillaire 15).
				float Tr = exp(-sigma_t * ds);
				vec3 Sint = (S - S * Tr) / max(sigma_t, 1e-7);
				L_sum += T * Sint;
				depth_acc += t * T * (1.0 - Tr);
				depth_w += T * (1.0 - Tr);
				T *= Tr;
			}
			t += ds;
		}

		if (debug == 1) {
			L_sum = vec3(float(taken) / float(max(max_steps, 1)), 0.0, 0.0);
			T = 0.0;
		}
	}

	// Slabs beyond the marched segment.
	while (up_next < 2 && up_t[up_next] < 1e29) {
		L_up += T * up_col[up_next].rgb;
		T *= 1.0 - up_col[up_next].a;
		up_next++;
	}
	// Aerial perspective on the volume only (the slabs are hazed in upper_layer()).
	// depth_w is the volume's own opacity contribution, already occluded by slabs in front of it.
	float cloud_dist = depth_w > 1e-5 ? depth_acc / depth_w : (t1 > t0 && t0 >= 0.0 ? t0 : min(scene_dist, P.layer.w));
	if (depth_w > 1e-5 && P.haze.w > 0.0) {
		float air = exp(-cloud_dist * P.haze.w);
		L_sum = L_sum * air + P.haze.rgb * depth_w * (1.0 - air);
	}
	L_sum += L_up;
	if (depth_w <= 1e-5 && up_first_t < 1e29) {
		cloud_dist = up_first_t;
	}
	if (debug == 2) {
		// Weather map where the ray meets the cloud base (world space, so seams show up).
		float tb = sb.x > 0.0 ? sb.x : sb.y;
		L_sum = tb > 0.0 ? sample_weather(ro + dir * tb).rgb : vec3(0.0);
		T = 0.0;
	} else if (debug == 6) {
		// Altitude of the visible cloud surface: blue 0 km .. green 5 km .. red 10+ km.
		float a = depth_w > 1e-5 ? (altitude_of(ro + dir * cloud_dist) - P.layer.z) / 10000.0 : -1.0;
		L_sum = a < 0.0 ? vec3(0.0) : vec3(saturate(a * 2.0 - 1.0), 1.0 - abs(a * 2.0 - 1.0), saturate(1.0 - a * 2.0)) * 4.0;
		T = 0.0;
	} else if (debug == 3) {
		L_sum = vec3(fract(scene_dist / 1000.0), raw * 2000.0, (t1 > t0 && t0 >= 0.0) ? 0.3 + 0.7 * saturate((t1 - t0) / 5000.0) : 0.0);
		T = 0.0;
	}

	imageStore(out_cloud, id, vec4(L_sum, T));
	imageStore(out_depth, id, vec2(cloud_dist, scene_dist).xyxy);
}
