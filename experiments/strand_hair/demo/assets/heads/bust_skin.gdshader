shader_type spatial;
// Skin for the head models of the hair demo. The models end in a ragged edge at the arms and chest;
// everything outside an ellipse around the neck is cut away, like a sculpted bust.
render_mode cull_disabled;

uniform vec4 tone : source_color = vec4(0.8, 0.62, 0.52, 1.0);
uniform sampler2D photo : source_color, hint_default_white;
uniform sampler2D relief : hint_normal;

varying vec3 local;

void vertex() {
	local = VERTEX;
}

void fragment() {
	vec2 from_neck = vec2(local.x / 0.2, min(local.y + 0.13, 0.0) / 0.165);
	if (dot(from_neck, from_neck) > 1.0 && local.y < -0.13) {
		discard;
	}
	// The scan carries its own colours. The plain models get a little more red where skin is thin.
	vec3 skin = tone.rgb * texture(photo, UV).rgb;
	float thin = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 2.0);
	ALBEDO = FRONT_FACING ? skin * mix(vec3(1.0), vec3(0.95, 0.78, 0.72), thin) : vec3(0.03);
	NORMAL_MAP = texture(relief, UV).rgb;
	ROUGHNESS = 0.52;
	SPECULAR = 0.35;
	SSS_STRENGTH = FRONT_FACING ? 0.35 : 0.0;
}
