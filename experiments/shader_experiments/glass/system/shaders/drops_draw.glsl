#[vertex]
#version 450
// Draws every drop as a quad into the height map. The map wraps, so a drop on its edge is drawn on both sides.

struct Drop {
	vec4 place; // xy metres, z radius, w stretch along its direction
	vec4 state; // xy direction, z time of the last hit, w random + (1 + mm moved in this frame, while it runs)
};
layout(set = 0, binding = 0, std430) restrict readonly buffer Drops {
	Drop drops[];
};
layout(push_constant, std430) uniform Params {
	float tile;
	float now;
	float texel;
	float unused;
};

layout(location = 0) out vec2 local; // metres, y along the direction
layout(location = 1) flat out vec4 shape; // radius, stretch, random, running
layout(location = 2) flat out vec3 direction; // z metres moved in this frame

const vec2 CORNERS[6] = vec2[](vec2(-1.0, -1.0), vec2(1.0, -1.0), vec2(1.0, 1.0), vec2(-1.0, -1.0), vec2(1.0, 1.0), vec2(-1.0, 1.0));

void main() {
	Drop drop = drops[gl_InstanceIndex >> 2];
	int copy = gl_InstanceIndex & 3;
	gl_Position = vec4(2.0, 2.0, 0.0, 1.0);
	local = vec2(0.0);
	shape = vec4(0.0);
	direction = vec3(drop.state.xy, max(floor(drop.state.w) - 1.0, 0.0) * 0.001);
	float radius = drop.place.z;
	if (radius <= 0.0) {
		return;
	}
	// A hit spreads the drop for a moment, then it swings back.
	float since = max(now - drop.state.z, 0.0);
	float ring = 0.22 * exp(-since * 14.0) * cos(since * 70.0);
	float reach = radius * sqrt(drop.place.w) * 1.45 * (1.0 + abs(ring)) + texel * 2.0;
	float behind = reach + direction.z;
	vec2 at = drop.place.xy;
	vec2 other = vec2(at.x < tile * 0.5 ? tile : -tile, at.y < tile * 0.5 ? tile : -tile);
	at += other * vec2(float(copy & 1), float(copy >> 1));
	if (any(lessThan(at, vec2(-behind))) || any(greaterThan(at, vec2(tile + behind)))) {
		return;
	}
	vec2 corner = CORNERS[gl_VertexIndex] * reach;
	corner.y -= corner.y < 0.0 ? direction.z : 0.0;
	local = corner;
	shape = vec4(radius * (1.0 + ring), drop.place.w, fract(drop.state.w), step(1.0, drop.state.w));
	vec2 turned = vec2(-direction.y, direction.x) * corner.x + direction.xy * corner.y;
	gl_Position = vec4((at + turned) / tile * 2.0 - 1.0, 0.0, 1.0);
}

#[fragment]
#version 450

layout(location = 0) in vec2 local;
layout(location = 1) flat in vec4 shape;
layout(location = 2) flat in vec3 direction;
layout(location = 0) out vec4 map; // xy slope, z height (mm), w film left by running drops (mm)

layout(push_constant, std430) uniform Params {
	float tile;
	float now;
	float texel;
	float unused;
};

// Height in units of the radius. Positive inside the drop.
float height(vec2 p) {
	float radius = shape.x;
	float narrow = sqrt(shape.y);
	vec2 q = vec2(p.x * narrow, p.y / narrow) / radius;
	// The tail of a stretched drop is thinner than its head.
	float tail = clamp(-q.y, 0.0, 1.5);
	q.x *= 1.0 + tail * tail * 0.55 * (shape.y - 1.0);
	// Resting drops keep whatever outline they dried or merged into. Large ones are the least round.
	float uneven = 0.16 * smoothstep(0.0004, 0.0025, radius) * (1.0 - 0.75 * shape.w);
	float a = atan(q.y, q.x);
	float rim = 1.0 + uneven * (0.6 * sin(2.0 * a + shape.z * 40.0) + 0.4 * sin(3.0 * a + shape.z * 91.0));
	float f = 1.0 - dot(q, q) / (rim * rim);
	// Weight makes the lower side bulge.
	float sag = 0.45 * smoothstep(0.0006, 0.003, radius);
	return 0.5 * f * (1.0 + sag * clamp(q.y, -1.0, 1.0));
}

void main() {
	float h = height(local);
	// The film covers all the way since the last frame.
	float way = clamp(local.y, -direction.z, 0.0);
	float film = shape.w * max(height(vec2(local.x, local.y - way)), 0.0) * shape.x * 1000.0;
	if (h <= 0.0) {
		if (film <= 0.0) {
			discard;
		}
		map = vec4(0.0, 0.0, 0.0, film);
		return;
	}
	const float STEP = 0.00004;
	vec2 slope = vec2(height(local + vec2(STEP, 0.0)) - h, height(local + vec2(0.0, STEP)) - h) / STEP * shape.x;
	slope = vec2(-direction.y, direction.x) * slope.x + direction.xy * slope.y;
	float mm = h * shape.x * 1000.0;
	map = vec4(slope, mm, film);
}
