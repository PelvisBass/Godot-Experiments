shader_type spatial;
// Knit, felt and twill for the headwear of the hair demo.
render_mode cull_disabled;

uniform vec3 color : source_color = vec3(0.4, 0.1, 0.1);
uniform int weave = 0; // 0 plain, 1 knit, 2 felt, 3 twill
uniform vec2 repeat = vec2(120.0, 60.0);

varying vec3 local;

void vertex() {
	local = VERTEX;
}

float hash(vec2 p) {
	uvec2 q = uvec2(ivec2(floor(p)) + 1000000);
	uint n = (q.x * 747796405u) ^ (q.y * 2891336453u);
	n = ((n >> 15u) ^ n) * 277803737u;
	return float((n >> 13u) ^ n) / 4294967295.0;
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

// Height of the yarn, 0 to 1.
float cloth(vec2 uv) {
	vec2 p = uv * repeat;
	if (weave == 1) {
		// Two slanted loops per stitch form the V of a knit.
		vec2 cell = vec2(fract(p.x) * 2.0 - 1.0, p.y);
		float strand = fract(cell.y + abs(cell.x) * 0.55);
		float loop = 1.0 - pow(abs(strand * 2.0 - 1.0), 2.5);
		return loop * (1.0 - pow(abs(abs(cell.x) * 2.0 - 1.0), 3.0));
	}
	if (weave == 2) {
		return 0.5 * noise(p * 9.0) + 0.3 * noise(p * 21.0) + 0.2 * noise(p * 3.0);
	}
	if (weave == 3) {
		return 0.5 + 0.5 * sin((p.x + p.y * 2.0) * 6.2831853);
	}
	return 0.5;
}

void fragment() {
	// Too small to see: fade to the average instead of flickering.
	vec2 footprint = fwidth(UV * repeat) * (weave == 2 ? 9.0 : 1.0);
	float visible = 1.0 - smoothstep(0.3, 0.9, max(footprint.x, footprint.y));
	float height = mix(0.5, cloth(UV), visible);
	vec2 e = 0.12 / repeat;
	float strength = (weave == 1 ? 0.55 : (weave == 2 ? 0.35 : 0.22)) * visible;
	vec2 slope = vec2(cloth(UV + vec2(e.x, 0.0)) - cloth(UV - vec2(e.x, 0.0)), cloth(UV + vec2(0.0, e.y)) - cloth(UV - vec2(0.0, e.y)));
	NORMAL = normalize(NORMAL - (TANGENT * slope.x + BINORMAL * slope.y) * strength);
	float worn = 0.88 + 0.24 * noise(local.xy * 70.0 + local.z * 50.0);
	ALBEDO = color * worn * mix(0.55, 1.15, height);
	ROUGHNESS = 0.94;
	SPECULAR = 0.2;
	// Loose fibres catch light at the outline.
	RIM = weave == 3 ? 0.05 : 0.25;
	RIM_TINT = 0.8;
	AO = mix(0.75, 1.0, height);
}
