shader_type canvas_item;
render_mode unshaded;
// A picture with rounded corners and a hairline of light along its edge.

uniform vec2 size = vec2(128.0, 72.0);
uniform float radius = 14.0;
uniform float brightness = 1.0;

void fragment() {
	vec2 w = abs(UV * size - size * 0.5) - size * 0.5 + radius;
	float d = length(max(w, 0.0)) + min(max(w.x, w.y), 0.0) - radius;
	float soft = max(fwidth(d), 0.0001);
	vec4 color = texture(TEXTURE, UV);
	color.rgb *= brightness;
	color.rgb += vec3(0.16) * (1.0 - smoothstep(0.6, 1.6, -d));
	COLOR = vec4(color.rgb, COLOR.a * smoothstep(0.5, -0.5, d / soft));
}
