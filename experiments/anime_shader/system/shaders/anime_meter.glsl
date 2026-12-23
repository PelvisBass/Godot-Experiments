#[compute]
#version 450
// Two steps per view and frame. PLACE, before the transparent pass, decides where on screen each meter draws its block.
// READ, after it, takes the readings out of the alpha channel, repairs the picture and stores the light per character.
//
// One row of `light` per character:
//   0     xy corner of the block, w 1 between PLACE and READ
//   1-6   ambient light from +x -x +y -y +z -z in world space, w 1 once known
//   7     average of the six, w sunlight arriving above the character
//   8     xyz where most ambient light comes from, w how one-sided it is

layout(local_size_x = 1, local_size_y = 1, local_size_z = 1) in;
layout(rgba16f, set = 0, binding = 0) uniform image2D picture;
layout(rgba32f, set = 0, binding = 1) uniform image2D light;
layout(std430, set = 0, binding = 2) readonly buffer Points { vec4 points[]; }; // w: 0 unused, 1 in use, 2 new
layout(push_constant, std430) uniform Push {
	mat4 view_projection;
	ivec2 size;
	int step;       // 0 place, 1 read, 2 only repair (second eye)
	float blend;
	float under_sun;
	int multisampled; // PLACE cannot reach the picture then
	int frame;
	float pad0;
} push;

const ivec2 BLOCK = ivec2(5, 4);
const float SCALE = 0.125; // the same numbers stand in anime_meter.gdshader
const float SUN_SCALE = 4.0;
const vec3 LUMA = vec3(0.299, 0.587, 0.114);

// Corner of the block, and in z how much this row wants to draw: 0 not at all, more when it is on screen. The random
// part changes every frame, so that characters behind each other take turns.
vec3 wish(int row) {
	vec4 point = points[row];
	if (point.w < 0.5) {
		return vec3(0.0);
	}
	vec4 clip = push.view_projection * vec4(point.xyz, 1.0);
	if (clip.w <= 0.01) {
		return vec3(0.0);
	}
	vec2 spot = clip.xy / clip.w * 0.5 + 0.5;
	bool visible = all(greaterThan(spot, vec2(0.0))) && all(lessThan(spot, vec2(1.0)));
	uint mixed = uint(row) * 1664525u + uint(push.frame) * 22695477u + 1013904223u;
	mixed = (mixed ^ (mixed >> 15)) * 2246822519u;
	mixed = (mixed ^ (mixed >> 13)) * 3266489917u;
	float turn = float((mixed ^ (mixed >> 16)) >> 9) / 8388608.0;
	ivec2 corner = clamp(ivec2(clamp(spot, -1.0, 2.0) * vec2(push.size)) - BLOCK / 2, ivec2(0), push.size - BLOCK);
	return vec3(vec2(corner), 0.1 + turn + (visible ? 2.0 : 0.0));
}

void place(int row) {
	vec4 point = points[row];
	vec3 mine = wish(row);
	bool drawn = mine.z > 0.0 && all(greaterThan(push.size, BLOCK));
	// One pixel of distance is kept, because read() looks at the pixel next to the block.
	for (int other = 0; drawn && other < points.length(); other++) {
		vec3 theirs = wish(other);
		if (other != row && theirs.z > 0.0 && all(lessThanEqual(abs(theirs.xy - mine.xy), vec2(BLOCK)))) {
			drawn = mine.z > theirs.z || (mine.z == theirs.z && row < other);
		}
	}
	ivec2 corner = ivec2(mine.xy);
	imageStore(light, ivec2(0, row), vec4(mine.xy, 0.0, drawn ? 1.0 : 0.0));
	if (drawn) {
		// Empty background has alpha 0, which would swallow the readings.
		for (int i = 0; i < 20; i++) {
			ivec2 at = corner + ivec2(i % BLOCK.x, i / BLOCK.x);
			imageStore(picture, at, vec4(imageLoad(picture, at).rgb, 1.0));
		}
	}
	if (point.w < 0.5 || point.w > 1.5) {
		imageStore(light, ivec2(7, row), vec4(0.0));
		for (int i = 1; i < 7; i++) {
			imageStore(light, ivec2(i, row), vec4(0.0));
		}
	}
}

void read(int row) {
	vec4 spot = imageLoad(light, ivec2(0, row));
	if (spot.w < 0.5) {
		return;
	}
	ivec2 corner = ivec2(spot.xy);
	// The alpha to leave behind, taken next to the block because every cell inside is a reading.
	ivec2 beside = ivec2(corner.x > 0 ? corner.x - 1 : corner.x + BLOCK.x, corner.y);
	float own = imageLoad(picture, beside).a;
	float full = push.multisampled == 1 ? max(own, 0.001) : 1.0; // PLACE has set it to 1
	// A camera may hide the character or have it out of view. Then no block was drawn and only alpha is put back.
	bool lost = push.multisampled == 1 && own <= 0.001;
	if (lost || imageLoad(picture, corner).a > 0.001) {
		for (int i = 0; i < 20; i++) {
			ivec2 at = corner + ivec2(i % BLOCK.x, i / BLOCK.x);
			imageStore(picture, at, vec4(imageLoad(picture, at).rgb, own));
		}
		if (push.step == 1) {
			imageStore(light, ivec2(0, row), vec4(spot.xyz, 0.0));
		}
		return;
	}
	vec3 side[6];
	float sun = 0.0;
	for (int i = 0; i < 20; i++) {
		ivec2 at = corner + ivec2(i % BLOCK.x, i / BLOCK.x);
		vec4 cell = imageLoad(picture, at);
		float reading = clamp(cell.a / full, 0.0, 1.0);
		if (i >= 1 && i <= 18) {
			side[(i - 1) / 3][(i - 1) % 3] = reading / SCALE;
			cell[(i - 1) % 3] /= 1.0 + reading;
		} else if (i == 19) {
			sun = reading;
			cell.rgb /= 1.0 + SUN_SCALE * side[2];
		}
		cell.a = own;
		imageStore(picture, at, cell);
	}
	if (push.step == 2) {
		return;
	}
	imageStore(light, ivec2(0, row), vec4(spot.xyz, 0.0));
	vec4 before = imageLoad(light, ivec2(7, row));
	float blend = imageLoad(light, ivec2(1, row)).w > 0.5 ? push.blend : 1.0;
	sun = mix(before.w, sun, blend);
	float keep = mix(1.0, push.under_sun, sun);
	vec3 average = vec3(0.0);
	for (int i = 0; i < 6; i++) {
		vec3 now = mix(imageLoad(light, ivec2(i + 1, row)).rgb, side[i] * keep, blend);
		imageStore(light, ivec2(i + 1, row), vec4(now, 1.0));
		side[i] = now;
		average += now / 6.0;
	}
	imageStore(light, ivec2(7, row), vec4(average, sun));
	vec3 pull = vec3(dot(side[0] - side[1], LUMA), dot(side[2] - side[3], LUMA), dot(side[4] - side[5], LUMA)) * 0.5;
	float amount = length(pull);
	imageStore(light, ivec2(8, row), vec4(amount > 1e-5 ? pull / amount : vec3(0.0, 1.0, 0.0), amount / max(dot(average, LUMA), 1e-4)));
}

void main() {
	int row = int(gl_GlobalInvocationID.x);
	if (push.step == 0) {
		place(row);
	} else {
		read(row);
	}
}
