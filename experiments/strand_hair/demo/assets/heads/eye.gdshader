shader_type spatial;
// Eyeball for the head models of the hair demo: sclera, iris and pupil by angle from the optical axis (+Z).

uniform vec4 iris_color : source_color = vec4(0.35, 0.25, 0.17, 1.0);
uniform vec3 centre;

varying vec3 from_centre;

void vertex() {
	from_centre = VERTEX - centre;
}

void fragment() {
	vec3 dir = normalize(from_centre);
	float radius = length(dir.xy); // sine of the angle from the axis
	float blur = max(fwidth(radius), 0.004);
	float fibre = 0.82 + 0.18 * sin(atan(dir.y, dir.x) * 38.0 + 4.0 * sin(radius * 40.0));
	vec3 iris = iris_color.rgb * fibre * mix(1.25, 0.7, smoothstep(0.18, 0.40, radius));
	iris *= 1.0 - 0.75 * smoothstep(0.36, 0.43, radius); // dark ring at the edge of the iris
	vec3 sclera = mix(vec3(0.66, 0.62, 0.58), vec3(0.60, 0.44, 0.40), smoothstep(0.55, 0.95, radius));
	vec3 colour = mix(iris, sclera, smoothstep(0.42 - blur, 0.42 + blur, radius));
	ALBEDO = mix(vec3(0.004), colour, smoothstep(0.16 - blur, 0.16 + blur, radius)) * step(0.0, dir.z)
			+ sclera * step(dir.z, 0.0);
	ROUGHNESS = 0.12;
	SPECULAR = 0.4;
}
