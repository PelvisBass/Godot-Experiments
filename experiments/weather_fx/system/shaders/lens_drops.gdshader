shader_type canvas_item;
// Water on the lens: beads that sit, a few that run down, all bending the picture behind them.

uniform sampler2D screen : hint_screen_texture, filter_linear_mipmap, repeat_disable;
uniform float amount : hint_range(0.0, 1.0) = 0.0;
uniform float clock = 0.0;

vec3 hash(vec2 p) {
	vec3 q = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	q += dot(q, q.yxz + 33.33);
	return fract((q.xxy + q.yzz) * q.zyx);
}

// xy bend, z cover
vec3 beads(vec2 uv, float cells, float seed) {
	vec2 g = uv * cells;
	vec2 id = floor(g);
	vec3 h = hash(id + seed);
	float life = fract(clock * (0.05 + 0.06 * h.z) + h.x);
	vec2 at = fract(g) - 0.5 - (h.xy - 0.5) * 0.6;
	float r = 0.10 + 0.20 * h.z * h.y;
	float here = step(h.z, amount * 0.42) * smoothstep(0.0, 0.03, life) * smoothstep(1.0, 0.6, life);
	float d = length(at * vec2(1.0, 0.88 + 0.2 * h.x)) / r;
	float cover = smoothstep(1.0, 0.75, d) * here;
	return vec3(at / r * cover, cover);
}

vec3 runs(vec2 uv) {
	vec2 g = uv * vec2(13.0, 2.2);
	float lane = floor(g.x);
	vec3 h = hash(vec2(lane, 71.0));
	g.y -= clock * (0.10 + 0.22 * h.x) + h.y * 7.0;
	vec3 k = hash(vec2(lane, floor(g.y) + 13.0));
	float y = fract(g.y);
	float wander = 0.18 * sin(uv.y * 19.0 + h.z * 40.0) * (0.4 + h.x);
	vec2 at = vec2(fract(g.x) - 0.5 - wander, (y - 0.72) * 5.9);
	float here = step(k.x, amount * 0.30);
	float head = smoothstep(1.0, 0.7, length(at) / 0.17) * here;
	float tail = smoothstep(0.09, 0.02, abs(at.x)) * smoothstep(0.1, 0.65, y) * step(y, 0.72) * here * 0.45;
	return vec3(at / 0.17 * head + vec2(at.x * 6.0 * tail, 0.0), max(head, tail));
}

void fragment() {
	float ratio = SCREEN_PIXEL_SIZE.y / SCREEN_PIXEL_SIZE.x;
	vec2 uv = vec2(SCREEN_UV.x * ratio, SCREEN_UV.y);
	vec3 d = beads(uv, 9.0, 1.0);
	d += beads(uv + 3.7, 19.0, 9.0) * (1.0 - d.z);
	d += runs(uv) * (1.0 - d.z);
	if (d.z < 0.01) {
		discard;
	}
	// A drop is a small wide-angle lens: it shows the picture upside down and out of focus.
	vec2 at = SCREEN_UV - d.xy * vec2(1.0 / ratio, 1.0) * 0.075;
	vec3 c = textureLod(screen, at, 2.2).rgb;
	float rim = smoothstep(0.55, 1.0, length(d.xy));
	c *= 1.0 - 0.32 * rim * smoothstep(-0.2, 0.7, -d.y);
	c += 0.06 * smoothstep(0.35, 0.0, length(d.xy - vec2(-0.35, -0.45))) * d.z;
	COLOR = vec4(c, clamp(d.z * 1.2, 0.0, 1.0) * 0.94);
}
