#[compute]
#version 450

// Eulerian-Lagrangian Hybrid Density & Velocity Splat Pass:
// Splats dynamic guide-strand particle density and velocity into each high-LOD
// actor's local 16x16x16 3D grid using fixed-point atomics.

layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

const uint CVS_PER_STRAND = 16u;
const int GRID_DIM = 16;
const int CELLS_PER_GRID = 4096; // 16 * 16 * 16
const float FIXED_SCALE = 1024.0;

struct ActorData {
	mat4 world_from_local;
	mat4 local_from_world;
	mat4 prev_world_from_local;
	vec4 physics_a;
	vec4 physics_b;
	vec4 physics_c;
	vec4 physics_d;
	vec4 grid_bounds;   // xyz = world center, w = inv_cell_size
	vec4 collider_info; // x = offset, y = count, z = grid_slot (-1 if disabled), w = dt_scale
	vec4 wind_override;
	vec4 preload;
};

layout(set = 0, binding = 0, std430) readonly buffer CurrPosBuf {
	vec4 curr_pos[];
};

layout(set = 0, binding = 1, std430) readonly buffer PrevPosBuf {
	vec4 prev_pos[];
};

layout(set = 0, binding = 2, std430) readonly buffer GuideMetaBuf {
	uvec4 guide_meta[];
};

layout(set = 0, binding = 3, std430) readonly buffer ActorBuf {
	ActorData actors[];
};

layout(set = 0, binding = 4, std430) buffer EulerianGrid {
	int grid_data[];
};

layout(push_constant, std430) uniform SplatParams {
	uint total_particles;
	uint _pad2;
	uint _pad0;
	uint _pad1;
} params;

void splat_cell(int base_cell, ivec3 c, float w, vec3 vel) {
	if (c.x < 0 || c.x >= GRID_DIM || c.y < 0 || c.y >= GRID_DIM || c.z < 0 || c.z >= GRID_DIM) {
		return;
	}
	int cell_idx = base_cell + (c.z * GRID_DIM * GRID_DIM + c.y * GRID_DIM + c.x);
	int off = cell_idx * 4;
	int iw = int(round(w * FIXED_SCALE));
	if (iw <= 0) {
		return;
	}
	atomicAdd(grid_data[off + 0], iw);
	// Clamp velocity before fixed-point conversion to prevent int32 overflow during extreme motion
	vec3 cv = clamp(vel, vec3(-12.0), vec3(12.0)) * w * FIXED_SCALE;
	atomicAdd(grid_data[off + 1], int(round(cv.x)));
	atomicAdd(grid_data[off + 2], int(round(cv.y)));
	atomicAdd(grid_data[off + 3], int(round(cv.z)));
}

void main() {
	uint pid = gl_GlobalInvocationID.x;
	if (pid >= params.total_particles) {
		return;
	}

	uint cv = pid & (CVS_PER_STRAND - 1u);
	if (cv == 0u) {
		return; // Root vertices are pinned on scalp; skip to avoid artificial scalp repulsion
	}

	vec4 cp = curr_pos[pid];
	// Skip pinned particles (scalp roots + gathered ponytail/pigtail scalp-to-tie CVs!)
	// so tight gathered knots never cause artificial Eulerian density explosions!
	if (cp.w < 0.01) {
		return;
	}

	uint guide_idx = pid / CVS_PER_STRAND;
	uint actor_idx = guide_meta[guide_idx].x;
	ActorData actor = actors[actor_idx];

	uint flags = uint(actor.physics_d.w + 0.5);
	int grid_slot = int(floor(actor.collider_info.z + 0.5));
	if ((flags & 1u) == 0u || (flags & 4u) == 0u || (flags & 8u) != 0u || grid_slot < 0) {
		return;
	}

	vec3 pos = cp.xyz;
	vec3 prev = prev_pos[pid].xyz;
	// prev is one substep behind pos. The solver keeps the length of that substep in the root's w.
	float sub_dt = prev_pos[guide_idx * CVS_PER_STRAND].w;
	vec3 vel = sub_dt > 1e-5 ? (pos - prev) / sub_dt : vec3(0.0);

	vec3 grid_coord = (pos - actor.grid_bounds.xyz) * actor.grid_bounds.w + vec3(float(GRID_DIM) * 0.5);
	ivec3 c0 = ivec3(floor(grid_coord - vec3(0.5)));
	vec3 f = clamp(grid_coord - vec3(0.5) - vec3(c0), vec3(0.0), vec3(1.0));

	int base_cell = grid_slot * CELLS_PER_GRID;

	// Trilinear splat across 8 neighboring cells for smooth density gradients!
	splat_cell(base_cell, c0 + ivec3(0, 0, 0), (1.0 - f.x) * (1.0 - f.y) * (1.0 - f.z), vel);
	splat_cell(base_cell, c0 + ivec3(1, 0, 0), f.x * (1.0 - f.y) * (1.0 - f.z), vel);
	splat_cell(base_cell, c0 + ivec3(0, 1, 0), (1.0 - f.x) * f.y * (1.0 - f.z), vel);
	splat_cell(base_cell, c0 + ivec3(1, 1, 0), f.x * f.y * (1.0 - f.z), vel);
	splat_cell(base_cell, c0 + ivec3(0, 0, 1), (1.0 - f.x) * (1.0 - f.y) * f.z, vel);
	splat_cell(base_cell, c0 + ivec3(1, 0, 1), f.x * (1.0 - f.y) * f.z, vel);
	splat_cell(base_cell, c0 + ivec3(0, 1, 1), (1.0 - f.x) * f.y * f.z, vel);
	splat_cell(base_cell, c0 + ivec3(1, 1, 1), f.x * f.y * f.z, vel);
}
