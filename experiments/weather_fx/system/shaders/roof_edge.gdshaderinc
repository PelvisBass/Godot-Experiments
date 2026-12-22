// Finds the roof edge an instance belongs to. Blocks keep their instances while the map scrolls.
uniform sampler2D edges_tex : filter_nearest, repeat_disable;
uniform vec2 first_block;     // number of the block at texel (0, 0), counted from the world origin
uniform vec2 window_block;    // first block of the window around the camera
uniform int window = 64;
uniform int per_block = 4;

// Returns xyz on the edge, w the free height below it, 0 when there is no edge.
vec4 wx_edge(int index, vec3 random, out vec3 outward) {
	int block = index / per_block;
	vec2 slot = vec2(ivec2(block % window, block / window));
	vec2 world_block = window_block + mod(slot - window_block, float(window));
	ivec2 texel = ivec2(round(world_block - first_block));
	outward = vec3(1.0, 0.0, 0.0);
	if (any(lessThan(texel, ivec2(0))) || any(greaterThanEqual(texel, textureSize(edges_tex, 0)))) {
		return vec4(0.0);
	}
	vec4 e = texelFetch(edges_tex, texel, 0);
	if (e.w <= 0.0) {
		return vec4(0.0);
	}
	int side = int(floor(e.w / 1000.0));
	e.w -= float(side) * 1000.0;
	outward = side == 0 ? vec3(1.0, 0.0, 0.0) : (side == 1 ? vec3(-1.0, 0.0, 0.0) : (side == 2 ? vec3(0.0, 0.0, 1.0) : vec3(0.0, 0.0, -1.0)));
	float along = (random.x - 0.5) * 0.62;
	e.xyz += outward.zyx * along;
	return e;
}
