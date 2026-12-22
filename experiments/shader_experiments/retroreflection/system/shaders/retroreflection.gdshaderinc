// Retroreflection: light that goes back to the lamp it came from.
//
// Include this and call retro_light() from light(). All directions are in the surface frame (x tangent,
// y binormal, z normal), unit length, pointing away from the surface.

const float RETRO_EDGE = 0.81649658;          // sqrt(2/3): tangential length of a cube edge
const float RETRO_INV_SQRT3 = 0.57735027;     // normal component of a cube edge
// Dispersion of polycarbonate, n = A + B / um^2.
const float RETRO_CAUCHY_A = 1.5640;
const float RETRO_CAUCHY_B = 0.00763;
const float RETRO_IOR = 1.5892;               // at 0.55 um
// tan^2 of half of 0.2 degrees, the observation angle at which sheeting is rated.
const float RETRO_RATED_TAN2 = 3.0462e-6;
const vec3 RETRO_SPECTRUM_NORM = vec3(0.17633, 0.11487, 0.10965);

struct RetroSurface {
	float coefficient;       // cd / lx / m^2 for white, 0.2 deg observation, light straight on
	float lobe_width;        // microfacet alpha of the returned beam
	float viewer_spread;     // 1 is physical; larger lets a camera further from the lamp see it
	float entrance_limit;    // radians at which the return reaches zero; PI/2 or more disables the falloff
	float leak_sensitivity;  // how strongly light escaping through the prism backs is felt
	float prism_rotation;    // radians
	float dispersion;        // strength of the two-bounce spectrum; 1 is a perfect sheet
	float dispersion_blur;   // width of the spectrum across its streak
};

// Colour of a wavelength (um) in linear sRGB. Each channel integrates to 1 over the visible range, so an
// undispersed sum is white. Colour matching functions after Wyman, Sloan and Shirley 2013.
vec3 retro_spectrum(float um) {
	float nm = um * 1000.0;
	float ln = log(nm);
	float x = 1.065 * exp(-0.5 * pow((nm - 595.8) / 33.33, 2.0)) + 0.366 * exp(-0.5 * pow((nm - 446.8) / 19.44, 2.0));
	float y = 1.014 * exp(-0.5 * pow((ln - 6.32130) / 0.075, 2.0));
	float z = 1.839 * exp(-0.5 * pow((ln - 6.10881) / 0.051, 2.0));
	vec3 rgb = vec3(
			3.2406 * x - 1.5372 * y - 0.4986 * z,
			-0.9689 * x + 1.8758 * y + 0.0415 * z,
			0.0557 * x - 0.2040 * y + 1.0570 * z);
	return max(rgb, vec3(0.0)) / RETRO_SPECTRUM_NORM;
}

// Unpolarised Fresnel reflectance; eta is the index on the incoming side over the index on the other side.
float retro_fresnel(float cos_in, float eta) {
	float sin2 = eta * eta * (1.0 - cos_in * cos_in);
	if (sin2 >= 1.0) {
		return 1.0;
	}
	float cos_out = sqrt(1.0 - sin2);
	float rs = (eta * cos_in - cos_out) / (eta * cos_in + cos_out);
	float rp = (eta * cos_out - cos_in) / (eta * cos_out + cos_in);
	return 0.5 * (rs * rs + rp * rp);
}

// Radiance per unit of illuminance (measured facing the lamp), before the sheeting's own colour.
vec3 retro_light(vec3 l, vec3 v, RetroSurface s) {
	if (l.z <= 0.0 || v.z <= 0.0) {
		return vec3(0.0);
	}
	vec2 offset = v.xy - l.xy;
	float sum_z = l.z + v.z;
	float sin2_l = dot(l.xy, l.xy);
	float k = sqrt(RETRO_IOR * RETRO_IOR - sin2_l);

	// Edges of the cube corners, projected on the surface. The second half of the prisms is turned by 180 degrees.
	vec2 edges[3];
	for (int i = 0; i < 3; i++) {
		float angle = s.prism_rotation + float(i) * 2.0943951;
		edges[i] = RETRO_EDGE * vec2(cos(angle), sin(angle));
	}

	// Three bounces: straight back. The lobe is a GGX distribution evaluated on the half vector between the light
	// and the mirrored view direction. Written with differences, because the angles are far below a degree.
	float alpha2 = s.lobe_width * s.lobe_width;
	float tan2 = dot(offset, offset) / (sum_z * sum_z * s.viewer_spread * s.viewer_spread);
	float lobe = (alpha2 + RETRO_RATED_TAN2) / (alpha2 + tan2);
	float retro = s.coefficient * lobe * lobe;
	if (s.entrance_limit < 1.5707) {
		retro *= max(1.0 - acos(min(l.z, 1.0)) / s.entrance_limit, 0.0);
	}

	vec3 rainbow = vec3(0.0);
	float kept = 0.0;
	if (s.leak_sensitivity > 0.0 || s.dispersion > 0.0) {
		float transmit = (1.0 - retro_fresnel(l.z, 1.0 / RETRO_IOR)) * (1.0 - retro_fresnel(v.z, 1.0 / RETRO_IOR));
		for (int side = 0; side < 2; side++) {
			float turn = side == 0 ? 1.0 : -1.0;
			// Cosines between the refracted ray and the three facets, times the index of refraction.
			vec3 facet = vec3(
					-turn * dot(edges[0], l.xy), -turn * dot(edges[1], l.xy), -turn * dot(edges[2], l.xy))
					- k * RETRO_INV_SQRT3;
			vec3 reflect_share = vec3(
					retro_fresnel(abs(facet.x) / RETRO_IOR, RETRO_IOR),
					retro_fresnel(abs(facet.y) / RETRO_IOR, RETRO_IOR),
					retro_fresnel(abs(facet.z) / RETRO_IOR, RETRO_IOR));
			kept += 0.5 * reflect_share.x * reflect_share.y * reflect_share.z;

			if (s.dispersion <= 0.0) {
				continue;
			}
			// Two bounces: the ray misses facet i and leaves turned around edge i. Its offset from the lamp is
			// 2 * facet * edge, and only that length depends on the index, so it spreads into a spectrum along
			// the edge. Solve for the wavelength that reaches this viewer.
			for (int i = 0; i < 3; i++) {
				vec2 edge = turn * edges[i];
				vec2 axis = edge / RETRO_EDGE;
				float along = dot(offset, axis);
				float across = offset.x * axis.y - offset.y * axis.x;
				float needed_k = (-along / (2.0 * RETRO_EDGE) - dot(edge, l.xy)) / RETRO_INV_SQRT3;
				if (needed_k <= 0.0) {
					continue;
				}
				float n = sqrt(needed_k * needed_k + sin2_l);
				float inv_um2 = (n - RETRO_CAUCHY_A) / RETRO_CAUCHY_B;
				if (inv_um2 < 1.7 || inv_um2 > 6.9) { // outside 0.38 to 0.77 um
					continue;
				}
				float um = inversesqrt(inv_um2);
				float um_per_offset = um * um * um / (2.0 * RETRO_CAUCHY_B) * (needed_k / n) / (2.0 * RETRO_EDGE * RETRO_INV_SQRT3);
				float streak = exp(-0.5 * across * across / (s.dispersion_blur * s.dispersion_blur))
						/ (2.5066283 * s.dispersion_blur);
				float share = 0.5 * reflect_share[(i + 1) % 3] * reflect_share[(i + 2) % 3]
						* max(1.0 - 1.2 * abs(facet[i]) / RETRO_IOR, 0.0);
				rainbow += retro_spectrum(um) * (um_per_offset * streak * share);
			}
		}
		rainbow *= transmit * l.z * s.dispersion;
		retro *= mix(1.0, kept, s.leak_sensitivity);
	}

	// The clamp keeps grazing views finite.
	return vec3(retro / max(v.z, 0.1)) + rainbow;
}
