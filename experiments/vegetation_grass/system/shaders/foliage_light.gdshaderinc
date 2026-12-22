// Light on thin leaves, shared by grass, tree meshes and tree impostors so that they match.
// Returns the factor for DIFFUSE_LIGHT; the engine multiplies that by ALBEDO itself.
//   n_dot_l     dot(NORMAL, LIGHT)
//   facing_sun  clamp(dot(-LIGHT, VIEW), 0, 1): 1 when looking straight into the light
//   leaf        0 = bark, 1 = leaf
vec3 foliage_diffuse(float n_dot_l, float facing_sun, float leaf, vec3 through_color, float through_strength) {
	float wrap = 0.3 * leaf;
	float front = clamp((n_dot_l + wrap) / (1.0 + wrap), 0.0, 1.0);
	float through = facing_sun * facing_sun * facing_sun * 1.2 + clamp(0.3 - 0.5 * n_dot_l, 0.0, 1.0) * 0.4;
	vec3 tint = through_color / max(dot(through_color, vec3(0.2126, 0.7152, 0.0722)), 0.01);
	return vec3(front) + tint * (through * leaf * through_strength);
}

// Faint sheen. Leaves point everywhere, so a strong highlight on an averaged normal reads as pale blotches.
float foliage_specular(vec3 n, vec3 l, vec3 v) {
	float n_dot_h = clamp(dot(n, normalize(l + v)), 0.0, 1.0);
	return pow(n_dot_h, 24.0) * 0.05 * clamp(dot(n, l) * 4.0, 0.0, 1.0);
}
