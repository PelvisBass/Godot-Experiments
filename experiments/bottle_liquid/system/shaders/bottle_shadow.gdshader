shader_type spatial;
render_mode cull_disabled, shadows_disabled;

// Shadow-only stand-in for a bottle: a dithered shadow, darker where there is liquid.
// Shadow maps hold no colour, so the shadow is grey even when the liquid is not.

uniform vec4 surface_plane = vec4(0.0, 1.0, 0.0, 0.0);
uniform float liquid_opacity = 0.7;
uniform float glass_opacity = 0.28;

varying vec3 local_pos;

void vertex() {
	local_pos = VERTEX;
}

void fragment() {
	float opacity = dot(local_pos, surface_plane.xyz) < surface_plane.w ? liquid_opacity : glass_opacity;
	// Interleaved gradient noise: neighbouring shadow texels average out under the shadow filter.
	float noise = fract(52.9829189 * fract(dot(floor(FRAGCOORD.xy), vec2(0.06711056, 0.00583715))));
	if (noise > opacity) {
		discard;
	}
	ALBEDO = vec3(0.0);
}
