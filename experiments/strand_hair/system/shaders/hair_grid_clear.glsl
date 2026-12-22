#[compute]
#version 450

// Clears all active 16x16x16 Eulerian hair density & velocity grid cells.
// Each cell occupies 4 signed 32-bit integers: [density, vx, vy, vz] in fixed-point.

layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

layout(set = 0, binding = 0, std430) buffer EulerianGrid {
	int grid_data[];
};

layout(push_constant, std430) uniform ClearParams {
	uint total_ints;
	uint _pad0;
	uint _pad1;
	uint _pad2;
} params;

void main() {
	uint idx = gl_GlobalInvocationID.x;
	if (idx >= params.total_ints) {
		return;
	}
	grid_data[idx] = 0;
}
