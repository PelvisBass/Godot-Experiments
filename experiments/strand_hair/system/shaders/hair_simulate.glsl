#[compute]
#version 450

// =============================================================================
// GPU Strand Hair Physics Solver (Batched Multi-Actor)
// =============================================================================
// 1 thread = 1 complete 16-CV guide strand (100% SIMD lockstep for sequential
// Follow-The-Leader and Bishop-frame Local Shape Constraints).
//
// Techniques combined from real-time hair simulation literature:
//  - Position-Based Strand Constraints: Global Shape Constraints (GSC), Quaternion Local Shape
//    Constraints (LSC), Velocity Shock Propagation (VSP), Dynamic Follow-The-Leader (DFTL)
//  - Hybrid Eulerian-Lagrangian Solver: 3D Density & Velocity
//    Grid for Volume Preservation, Inter-Strand Friction, and Dynamic Density AO
//  - Anisotropic aerodynamic drag + 3D turbulent wind + localized force zones
//  - Zero-CPU-readback output to Texture2DRD atlases in Actor-Local Space!

layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

const int N = 16;
const int GRID_DIM = 16;
const int CELLS_PER_GRID = 4096;
const float INV_FIXED_SCALE = 1.0 / 1024.0;

struct ActorData {
	mat4 world_from_local;
	mat4 local_from_world;
	mat4 prev_world_from_local;
	vec4 physics_a;     // x=gravity_scale, y=damping, z=global_stiff, w=global_range
	vec4 physics_b;     // x=local_stiff, y=dftl_damp, z=rigid follow of head translation, w=rigid follow of head rotation (CPU: inertia + shock)
	vec4 physics_c;     // x=vol_preserve, y=strand_friction, z=aero_perp, w=aero_par
	vec4 physics_d;     // x=collider_friction, y=substeps, z=constraint_iters, w=flags
	vec4 grid_bounds;   // xyz=grid_center_world, w=inv_cell_size
	vec4 collider_info; // x=offset, y=count, z=grid_slot, w=dt_scale
	vec4 wind_override; // xyz=extra_wind, w=wind_scale
	vec4 preload;       // x=share of gravity already in the authored shape
};

struct ColliderData {
	vec4 shape_a;      // sphere: x=radius | capsule: x=half height, y=lower radius, z=upper radius | ellipsoid: radii | field: origin, w=cell size
	vec4 shape_b;      // field: xyz=cells, w=first layer in the atlas
	vec4 params;       // x=type (0=sphere, 1=tapered capsule along y, 2=ellipsoid, 3=field), y=friction, z=margin, w=scale
	vec4 brush;        // x=how much moving hair follows it without being pressed against it (hands, brushes)
	vec4 to_local[3];  // rows: world position -> collider space, at the end of this frame
	vec4 motion[3];    // rows: world position last frame -> world position this frame, for points riding on it
};

layout(set = 0, binding = 0, std430) buffer CurrPosBuf {
	vec4 curr_pos[];
};

layout(set = 0, binding = 1, std430) buffer PrevPosBuf {
	vec4 prev_pos[];
};

layout(set = 0, binding = 2, std430) readonly buffer RestLocalBuf {
	vec4 rest_local[];
};

layout(set = 0, binding = 3, std430) readonly buffer LocalFrameDirBuf {
	vec4 local_frame_dir[];
};

layout(set = 0, binding = 4, std430) readonly buffer GuideMetaBuf {
	uvec4 guide_meta[];
};

layout(set = 0, binding = 5, std430) readonly buffer ActorBuf {
	ActorData actors[];
};

layout(set = 0, binding = 6, std430) readonly buffer ColliderBuf {
	ColliderData colliders[];
};

layout(set = 0, binding = 7, std430) readonly buffer EulerianGrid {
	int grid_data[];
};

layout(set = 0, binding = 8, std430) readonly buffer GlobalParamsBuf {
	vec4 time_and_dt;          // x=dt, y=total_time, z=total_guides, w=active_grid_slots
	vec4 wind_main;            // xyz=wind_vel_world, w=turbulence_strength
	vec4 wind_detail;          // x=turbulence_freq, y=gust_strength, z=gust_freq, w=wind_zone_count
	vec4 global_collider_info; // x=global_col_offset, y=global_col_count, z=pos atlas slot row offset, w=unused
	vec4 wind_zones[16];       // 8 zones x 2 vec4s
} g_params;

layout(set = 0, binding = 9, rgba32f) uniform writeonly image2D out_guide_pos_tex;
layout(set = 0, binding = 10, rgba16f) uniform writeonly image2D out_guide_frame_tex;
layout(set = 0, binding = 11) uniform sampler3D field_atlas; // distance fields of all bodies, stacked along z

// -----------------------------------------------------------------------------
// Math & Quaternion Utilities
// -----------------------------------------------------------------------------
vec4 quat_mul(vec4 a, vec4 b) {
	return vec4(
		a.w * b.xyz + b.w * a.xyz + cross(a.xyz, b.xyz),
		a.w * b.w - dot(a.xyz, b.xyz)
	);
}

vec3 quat_rotate(vec4 q, vec3 v) {
	vec3 t = 2.0 * cross(q.xyz, v);
	return v + q.w * t + cross(q.xyz, t);
}

vec4 quat_from_two_vectors(vec3 a, vec3 b) {
	float d = dot(a, b);
	if (d > 0.99999) {
		return vec4(0.0, 0.0, 0.0, 1.0);
	}
	if (d < -0.99999) {
		vec3 ortho = cross(vec3(1.0, 0.0, 0.0), a);
		if (dot(ortho, ortho) < 1e-5) {
			ortho = cross(vec3(0.0, 0.0, 1.0), a);
		}
		return vec4(normalize(ortho), 0.0);
	}
	vec3 c = cross(a, b);
	return normalize(vec4(c, 1.0 + d));
}

vec4 quat_from_mat3(mat3 m) {
	// Orthonormalize columns in case of uniform/actor scale
	vec3 c0 = normalize(m[0]);
	vec3 c1 = normalize(m[1]);
	vec3 c2 = normalize(m[2]);
	float tr = c0.x + c1.y + c2.z;
	vec4 q;
	if (tr > 0.0) {
		float s = sqrt(tr + 1.0) * 2.0;
		q = vec4((c1.z - c2.y) / s, (c2.x - c0.z) / s, (c0.y - c1.x) / s, 0.25 * s);
	} else if (c0.x > c1.y && c0.x > c2.z) {
		float s = sqrt(max(1.0 + c0.x - c1.y - c2.z, 1e-6)) * 2.0;
		q = vec4(0.25 * s, (c1.x + c0.y) / s, (c2.x + c0.z) / s, (c1.z - c2.y) / s);
	} else if (c1.y > c2.z) {
		float s = sqrt(max(1.0 + c1.y - c0.x - c2.z, 1e-6)) * 2.0;
		q = vec4((c1.x + c0.y) / s, 0.25 * s, (c2.y + c1.z) / s, (c2.x - c0.z) / s);
	} else {
		float s = sqrt(max(1.0 + c2.z - c0.x - c1.y, 1e-6)) * 2.0;
		q = vec4((c2.x + c0.z) / s, (c2.y + c1.z) / s, 0.25 * s, (c0.y - c1.x) / s);
	}
	return normalize(q);
}

// Fast smooth 3D gradient-like value noise for organic wind eddies
float hash31(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

float noise3d(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	float n000 = hash31(i + vec3(0, 0, 0));
	float n100 = hash31(i + vec3(1, 0, 0));
	float n010 = hash31(i + vec3(0, 1, 0));
	float n110 = hash31(i + vec3(1, 1, 0));
	float n001 = hash31(i + vec3(0, 0, 1));
	float n101 = hash31(i + vec3(1, 0, 1));
	float n011 = hash31(i + vec3(0, 1, 1));
	float n111 = hash31(i + vec3(1, 1, 1));
	float nx00 = mix(n000, n100, f.x);
	float nx10 = mix(n010, n110, f.x);
	float nx01 = mix(n001, n101, f.x);
	float nx11 = mix(n011, n111, f.x);
	float nxy0 = mix(nx00, nx10, f.y);
	float nxy1 = mix(nx01, nx11, f.y);
	return mix(nxy0, nxy1, f.z) * 2.0 - 1.0;
}

vec3 evaluate_wind_field(vec3 world_pos, float t, float phase, ActorData actor) {
	vec3 base_wind = g_params.wind_main.xyz * actor.wind_override.w + actor.wind_override.xyz;
	float wind_mag = length(base_wind);
	float turb_strength = g_params.wind_main.w;
	float turb_freq = g_params.wind_detail.x;
	float gust_strength = g_params.wind_detail.y;
	float gust_freq = g_params.wind_detail.z;

	// Traveling gust wave along wind direction
	vec3 wind_dir = wind_mag > 0.001 ? (base_wind / wind_mag) : vec3(1.0, 0.0, 0.0);
	float gust_wave = sin(t * gust_freq + dot(world_pos, wind_dir) * 0.65 + phase * 0.4) * 0.5 + 0.5;
	float gust_wave2 = sin(t * gust_freq * 2.13 - dot(world_pos, wind_dir) * 1.15) * 0.5 + 0.5;
	float gust = 1.0 + gust_strength * (gust_wave * 0.7 + gust_wave2 * 0.3);

	// 3D advected spatial turbulence so neighboring hair locks flutter independently!
	vec3 sample_p = world_pos * turb_freq - base_wind * (t * 0.35) + vec3(phase, phase * 1.7, t * 0.45);
	vec3 eddy = vec3(
		noise3d(sample_p),
		noise3d(sample_p + vec3(17.3, 4.1, 9.2)) * 0.65,
		noise3d(sample_p + vec3(5.7, 23.8, 13.4))
	);
	vec3 total_wind = base_wind * gust + eddy * (turb_strength * (0.25 + wind_mag * 0.38));

	// Localized wind / blast / vortex zones
	int zone_count = int(g_params.wind_detail.w + 0.5);
	for (int z = 0; z < zone_count && z < 8; z++) {
		vec4 z0 = g_params.wind_zones[z * 2 + 0];
		vec4 z1 = g_params.wind_zones[z * 2 + 1];
		float z_str = z1.w;
		if (abs(z_str) < 0.001) {
			continue;
		}
		vec3 delta = world_pos - z0.xyz;
		float dist = length(delta);
		if (dist < z0.w) {
			float falloff = 1.0 - smoothstep(0.0, z0.w, dist);
			float dlen = length(z1.xyz);
			vec3 fdir;
			if (dlen < 0.1) {
				// Mode 0: Radial blast
				fdir = dist > 0.001 ? (delta / dist) : vec3(0.0, 1.0, 0.0);
			} else if (dlen > 1.5) {
				// Mode 2: Vortex swirl around axis
				vec3 axis = z1.xyz / dlen;
				vec3 tang = cross(axis, delta);
				float tlen = length(tang);
				fdir = tlen > 0.001 ? normalize(tang / tlen + axis * 0.25) : axis;
			} else {
				// Mode 1: Directional fan
				fdir = z1.xyz / dlen;
			}
			total_wind += fdir * (z_str * falloff * falloff);
		}
	}
	return total_wind;
}

// -----------------------------------------------------------------------------
// Eulerian Density Grid Lookup
// -----------------------------------------------------------------------------
vec4 read_grid_cell(int base_cell, ivec3 c) {
	if (c.x < 0 || c.x >= GRID_DIM || c.y < 0 || c.y >= GRID_DIM || c.z < 0 || c.z >= GRID_DIM) {
		return vec4(0.0);
	}
	int off = (base_cell + (c.z * GRID_DIM * GRID_DIM + c.y * GRID_DIM + c.x)) * 4;
	return vec4(
		float(grid_data[off + 0]),
		float(grid_data[off + 1]),
		float(grid_data[off + 2]),
		float(grid_data[off + 3])
	) * INV_FIXED_SCALE;
}

float hair_occlusion(float density) {
	return clamp(1.0 - smoothstep(1.8, 18.0, density) * 0.58, 0.38, 1.0);
}

// Outer hair shields what lies behind it: air hardly moves through a dense lock.
float air_flow(float density) {
	return mix(1.0, 0.2, smoothstep(0.5, 8.0, density));
}

void sample_eulerian_grid(int grid_slot, vec4 grid_bounds, vec3 world_pos, out float density, out vec3 grad_density, out vec3 avg_vel) {
	vec3 g = (world_pos - grid_bounds.xyz) * grid_bounds.w + vec3(float(GRID_DIM) * 0.5);
	ivec3 ci = ivec3(floor(g));
	int base_cell = grid_slot * CELLS_PER_GRID;

	vec4 c_mid = read_grid_cell(base_cell, ci);
	density = c_mid.x;
	avg_vel = density > 0.05 ? (c_mid.yzw / density) : vec3(0.0);

	float dx_p = read_grid_cell(base_cell, ci + ivec3(1, 0, 0)).x;
	float dx_m = read_grid_cell(base_cell, ci - ivec3(1, 0, 0)).x;
	float dy_p = read_grid_cell(base_cell, ci + ivec3(0, 1, 0)).x;
	float dy_m = read_grid_cell(base_cell, ci - ivec3(0, 1, 0)).x;
	float dz_p = read_grid_cell(base_cell, ci + ivec3(0, 0, 1)).x;
	float dz_m = read_grid_cell(base_cell, ci - ivec3(0, 0, 1)).x;

	grad_density = vec3(dx_p - dx_m, dy_p - dy_m, dz_p - dz_m) * (0.5 * grid_bounds.w);
}

// Partial rigid transform: carries a point `lin` of the way along the actor's translation this frame
// and `q` (an nlerp of the frame rotation) of the way along its rotation about the actor origin.
// Velocity shock propagation applies x' = (1-c)x + c(Rx+T) to BOTH current and previous positions, so the strand
// keeps its shape and its velocity is carried (rotated) with the head instead of lagging behind.
struct PartialXf {
	vec3 pivot_prev;
	vec3 lin_step;
	vec4 q;
};

vec3 apply_partial(PartialXf px, vec3 x) {
	return px.pivot_prev + px.lin_step + quat_rotate(px.q, x - px.pivot_prev);
}

// Actor motion this frame at x that the partial pre-shift did NOT already apply (what the substeps
// still have to integrate): full frame motion minus the partial transform.
vec3 body_residual(mat4 frame_motion, PartialXf px, vec3 x) {
	return (frame_motion * vec4(x, 1.0)).xyz - apply_partial(px, x);
}

// -----------------------------------------------------------------------------
// Collisions
// -----------------------------------------------------------------------------
// Every shape is a distance function in its own space, so all of them share the same tests. Colliders are packed
// at the end of the frame. A point is moved along with the collider to that moment before it is tested
// (collider_shift), which is exact for turning colliders and accounts for the pre-shift of the hair.
const int MAX_ACTIVE = 14;
const float BRUSH_REACH = 0.022;   // metres around a moving hand in which hair is taken along
const float BRUSH_PULL = 40.0;     // how fast it takes on the speed of the hand, per second

vec3 to_collider(int c, vec3 p) {
	vec4 h = vec4(p, 1.0);
	return vec3(dot(colliders[c].to_local[0], h), dot(colliders[c].to_local[1], h), dot(colliders[c].to_local[2], h));
}

vec3 collider_shift(int c, PartialXf px, vec3 p) {
	vec4 h = vec4(p, 1.0);
	return vec3(dot(colliders[c].motion[0], h), dot(colliders[c].motion[1], h), dot(colliders[c].motion[2], h)) - apply_partial(px, p);
}

float shape_distance(int c, vec3 p) {
	vec4 a = colliders[c].shape_a;
	int type = int(colliders[c].params.x + 0.5);
	if (type == 0) {
		return length(p) - a.x;
	}
	if (type == 1) {
		float y = clamp(p.y, -a.x, a.x);
		return length(p - vec3(0.0, y, 0.0)) - mix(a.y, a.z, 0.5 + 0.5 * y / max(a.x, 1e-5));
	}
	if (type == 2) {
		float k0 = length(p / a.xyz);
		float k1 = length(p / (a.xyz * a.xyz));
		return k1 > 1e-4 ? k0 * (k0 - 1.0) / k1 : -min(a.x, min(a.y, a.z));
	}
	vec4 box = colliders[c].shape_b;
	vec3 cell = (p - a.xyz) / a.w;
	vec3 inside = clamp(cell, vec3(0.0), box.xyz - 1.0);
	vec3 uvw = (inside + vec3(0.5, 0.5, 0.5 + box.w)) / vec3(textureSize(field_atlas, 0));
	return textureLod(field_atlas, uvw, 0.0).r + length(cell - inside) * a.w;
}

float collider_distance(int c, vec3 p) {
	return shape_distance(c, to_collider(c, p)) * colliders[c].params.w;
}

vec3 collider_normal(int c, vec3 p) {
	const vec2 k = vec2(1.0, -1.0);
	vec3 q = to_collider(c, p);
	float h = 0.003;
	vec3 n = k.xyy * shape_distance(c, q + k.xyy * h) + k.yyx * shape_distance(c, q + k.yyx * h)
			+ k.yxy * shape_distance(c, q + k.yxy * h) + k.xxx * shape_distance(c, q + k.xxx * h);
	n = n.x * colliders[c].to_local[0].xyz + n.y * colliders[c].to_local[1].xyz + n.z * colliders[c].to_local[2].xyz;
	float l = length(n);
	return l > 1e-9 ? n / l : vec3(0.0, 1.0, 0.0);
}

// Rest pose of one CV at substep fraction s: from where the pre-shift left the body (partial transform of
// last frame's rest pose) to this frame's rest pose, so roots/pins/shape targets sweep across substeps
// consistently with the free CVs.
vec3 rest_world_at(uint pid, vec3 rest_now, mat4 prev_world_from_local, PartialXf px, float s) {
	if (s >= 0.999) {
		return rest_now;
	}
	vec3 rest_prev = (prev_world_from_local * vec4(rest_local[pid].xyz, 1.0)).xyz;
	return mix(apply_partial(px, rest_prev), rest_now, s);
}

// The profile gives shape strengths as "share of the error removed per 1/60 s with three substeps". They are
// turned into the compliance that would do that and evaluated for the actual step (XPBD, Macklin et al. 2016),
// which makes hair equally stiff at every frame rate and substep count.
const float TUNING_DT = 1.0 / 180.0;

float compliant_weight(float per_frame, float h) {
	float at_tuning = 1.0 - pow(1.0 - clamp(per_frame, 0.0, 0.95), 1.0 / 3.0);
	float ratio = h / TUNING_DT;
	float k = at_tuning * ratio * ratio;
	return k / (1.0 - at_tuning + k);
}

// Share of a shape correction that does not turn into velocity, which is what damps the constraint.
// Corrections grow with h squared, so the share falls with h to keep the damping per second constant.
float correction_damping(float at_tuning, float h) {
	return min(at_tuning * TUNING_DT / h, 1.0);
}

void main() {
	uint guide_idx = gl_GlobalInvocationID.x;
	uint total_guides = uint(g_params.time_and_dt.z + 0.5);
	if (guide_idx >= total_guides) {
		return;
	}

	uvec4 meta = guide_meta[guide_idx];
	uint actor_idx = meta.x;
	ActorData actor = actors[actor_idx];

	uint flags = uint(actor.physics_d.w + 0.5);
	if ((flags & 1u) == 0u) {
		return; // Inactive actor
	}

	uint base_pid = guide_idx * uint(N);
	bool force_reset = (flags & 2u) != 0u;
	bool use_grid = (flags & 4u) != 0u;
	bool skip_sim_frame = (flags & 8u) != 0u;
	int grid_slot = int(floor(actor.collider_info.z + 0.5));
	if (grid_slot < 0) {
		use_grid = false;
	}

	// Load strand state into fast thread registers
	vec3 pos[N];
	vec3 prev[N];
	vec3 rest_w[N];
	float pin_mask[N];
	float seg_len[N];
	float density_ao[N];
	float rest_density[N]; // hair around the point in the rest pose, used without a grid

	// Root CV's prev_pos.w (its unused segment length) stores the last simulated substep dt.
	float last_sub_dt = prev_pos[base_pid].w;
	for (int i = 0; i < N; i++) {
		vec4 cp = curr_pos[base_pid + uint(i)];
		vec4 pp = prev_pos[base_pid + uint(i)];
		vec4 rl = rest_local[base_pid + uint(i)];
		pos[i] = cp.xyz;
		prev[i] = pp.xyz;
		seg_len[i] = pp.w;
		pin_mask[i] = rl.w;
		rest_w[i] = (actor.world_from_local * vec4(rl.xyz, 1.0)).xyz;
		rest_density[i] = max(cp.w - 1.0, 0.0);
		density_ao[i] = hair_occlusion(rest_density[i]);
	}

	// Teleport / initial spawn safety check
	float root_jump = length(rest_w[0] - pos[0]);
	if (force_reset || root_jump > 0.75) {
		for (int i = 0; i < N; i++) {
			pos[i] = rest_w[i];
			prev[i] = rest_w[i];
		}
		skip_sim_frame = true; // Output clean rest pose this frame
	}

	float dt = clamp(g_params.time_and_dt.x * actor.collider_info.w, 0.0005, 0.045);
	float sim_time = g_params.time_and_dt.y;

	if (!skip_sim_frame) {
		// ---------------------------------------------------------------------
		// 1. Velocity Shock Propagation (VSP)
		// Smoothly transfers sudden head acceleration down the strand so fast
		// whips or turns never explode or clip through the face!
		// ---------------------------------------------------------------------
		// Inertia transfer (local-space simulation + shock propagation): the CPU computes, per actor, how
		// much of the head's translation / rotation the hair follows rigidly this frame.
		float follow_lin = clamp(actor.physics_b.z, 0.0, 1.0);
		float follow_ang = clamp(actor.physics_b.w, 0.0, 1.0);
		vec4 q_now = quat_from_mat3(mat3(actor.world_from_local));
		vec4 q_prev = quat_from_mat3(mat3(actor.prev_world_from_local));
		vec4 dq = quat_mul(q_now, vec4(-q_prev.xyz, q_prev.w));
		if (dq.w < 0.0) {
			dq = -dq;
		}
		PartialXf px;
		px.pivot_prev = actor.prev_world_from_local[3].xyz;
		px.lin_step = (actor.world_from_local[3].xyz - px.pivot_prev) * follow_lin;
		px.q = normalize(mix(vec4(0.0, 0.0, 0.0, 1.0), dq, follow_ang));

		if (follow_lin > 0.001 || follow_ang > 0.001) {
			for (int i = 1; i < N; i++) {
				if (pin_mask[i] < 0.99) {
					pos[i] = apply_partial(px, pos[i]);
					prev[i] = apply_partial(px, prev[i]);
				}
			}
		}

		// Extract current actor world rotation quaternion for Local Shape Constraints
		vec4 actor_rot_q = quat_from_mat3(mat3(actor.world_from_local));

		// The substep count is meant for 60 fps. Keep the step length, not the count, at other rates.
		int substeps = clamp(int(ceil(actor.physics_d.y * dt * 60.0 - 0.3)), 1, 6);
		int constraint_iters = clamp(int(actor.physics_d.z + 0.5), 1, 5);
		float sub_dt = dt / float(substeps);
		float sub_dt_sq = sub_dt * sub_dt;

		// Time-corrected Verlet: (pos - prev) encodes velocity * LAST substep dt. When the frame time, LOD
		// substep count or sim interval changes, rescale it, else velocity jumps (e.g. 3->2 substeps = x1.5).
		if (last_sub_dt > 1e-5) {
			float dt_ratio = clamp(sub_dt / last_sub_dt, 0.25, 4.0);
			for (int i = 1; i < N; i++) {
				prev[i] = pos[i] - (pos[i] - prev[i]) * dt_ratio;
			}
		}
		last_sub_dt = sub_dt;

		float gravity_scale = actor.physics_a.x;
		float damping = clamp(actor.physics_a.y, 0.0, 0.95);
		float frames = sub_dt * 60.0;
		float sub_damp = pow(1.0 - damping, frames);
		float global_stiff = actor.physics_a.z;
		float global_range = max(actor.physics_a.w, 0.05);
		float local_stiff = actor.physics_b.x;
		float dftl_damp = actor.physics_b.y;
		float vol_preserve = actor.physics_c.x;
		float strand_friction = actor.physics_c.y;
		float aero_perp = actor.physics_c.z;
		float aero_par = actor.physics_c.w;

		float phase = float(meta.w & 4095u) * 0.00153398; // [0, 2*PI)
		vec3 gravity = vec3(0.0, -9.81 * gravity_scale, 0.0);

		// Compute total physical strand length to scale aerodynamic wind & volume pressure
		// physically (short 1-4cm hairs have high EI/L^4 bending rigidity and must NOT flicker in wind!)
		float total_strand_len = 0.0;
		for (int i = 1; i < N; i++) {
			total_strand_len += seg_len[i];
		}
		float short_wind_scale = smoothstep(0.015, 0.14, total_strand_len);
		float short_vol_scale = smoothstep(0.035, 0.14, total_strand_len);
		float short_dftl_scale = smoothstep(0.025, 0.11, total_strand_len);

		// Colliders within reach of this strand: those of the actor first, then hands and props.
		int active_colliders[MAX_ACTIVE];
		int active_count = 0;
		int body_count = int(actor.collider_info.y + 0.5);
		bool collides = short_wind_scale > 0.08; // shorter hair cannot bend far enough to reach anything
		if (collides) {
			int first = int(actor.collider_info.x + 0.5);
			for (int k = 0; k < body_count && active_count < MAX_ACTIVE; k++) {
				active_colliders[active_count++] = first + k;
			}
			body_count = active_count;
			first = int(g_params.global_collider_info.x + 0.5);
			int interactors = int(g_params.global_collider_info.y + 0.5);
			for (int k = 0; k < interactors && active_count < MAX_ACTIVE; k++) {
				if (collider_distance(first + k, rest_w[0]) < total_strand_len + 0.1) {
					active_colliders[active_count++] = first + k;
				}
			}
		}
		// Hair keeps the collider margin plus a layer of its own, so that locks lie on top of each other instead of
		// in one sheet. Where the groom itself lies closer to the skin it may stay there, or it would never rest.
		float layer = fract(float(meta.w & 65535u) * 0.6180340) * 0.005 * short_vol_scale;
		float rest_clearance[N];
		for (int i = 0; i < N; i++) {
			rest_clearance[i] = 1.0;
			for (int a = 0; a < body_count && collides; a++) {
				rest_clearance[i] = min(rest_clearance[i], collider_distance(active_colliders[a], rest_w[i]));
			}
			rest_clearance[i] = max(rest_clearance[i], 0.0005);
		}

		mat4 prev_xf = actor.prev_world_from_local;
		// Actor rigid motion over this frame (maps last frame's attached points to this frame's).
		mat4 frame_motion = actor.world_from_local * inverse(prev_xf);
		for (int sub = 0; sub < substeps; sub++) {
			// The pre-shift already carried the free CVs part of the way to this frame's pose, so pinned
			// roots / shape targets start from that same partial transform (else the body leads the root).
			float sub_alpha = float(sub + 1) / float(substeps);
			vec3 root_s = rest_world_at(base_pid, rest_w[0], prev_xf, px, sub_alpha);
			float body_remain_frac = 1.0 - sub_alpha;        // share of the residual actor motion still ahead
			float body_step_frac = 1.0 / float(substeps);    // share of the residual actor motion per substep
			// -----------------------------------------------------------------
			// 2. Pin roots + Verlet Integration + Anisotropic Wind + Eulerian Grid
			// -----------------------------------------------------------------
			pos[0] = root_s;
			prev[0] = root_s;

			for (int i = 1; i < N; i++) {
				if (pin_mask[i] >= 0.99) {
					vec3 pin_s = rest_world_at(base_pid + uint(i), rest_w[i], prev_xf, px, sub_alpha);
					pos[i] = pin_s;
					prev[i] = pin_s;
					continue;
				}

				vec3 vel = (pos[i] - prev[i]) / sub_dt;
				// Clamp extreme particle velocity RELATIVE to the head's rigid motion field (tighter cap for very
				// short segments prevents micro-jitter). A world-space cap made hair trail behind any head moving
				// faster than the cap (sprints, vehicles, 17 rad/s whips with 40cm hair).
				vec3 v_body = body_residual(frame_motion, px, pos[i]) / dt;
				vec3 v_rel_body = vel - v_body;
				float max_v = mix(1.8, 9.0, short_wind_scale);
				float vmag = length(v_rel_body);
				if (vmag > max_v) {
					v_rel_body *= max_v / vmag;
				}
				// Numerical/internal damping acts on motion RELATIVE to the head (local-space simulation). Damping
				// world velocity bled ~6% of the head's own speed per frame: hair dragged behind any moving
				// character and fought fast turns. Real air drag vs. world air is the aero term below.
				vel = v_body + v_rel_body * sub_damp;

				// Estimate local strand tangent for anisotropic aerodynamic drag
				vec3 seg_t = pos[i] - pos[i - 1];
				float tlen = length(seg_t);
				vec3 T = tlen > 1e-5 ? (seg_t / tlen) : vec3(0.0, -1.0, 0.0);

				// Evaluate turbulent wind + gusts + localized force zones (physically scaled by strand length!)
				vec3 wind_v = evaluate_wind_field(pos[i], sim_time, phase + float(i) * 0.13, actor) * short_wind_scale;
				vec3 v_rel = wind_v - vel;
				vec3 v_par = T * dot(v_rel, T);
				vec3 v_perp = v_rel - v_par;
				// Hair fibers feel much higher aerodynamic force perpendicular to strand axis!
				vec3 f_aero = (v_perp * aero_perp + v_par * aero_par) * mix(0.25, 1.0, short_wind_scale);

				// Eulerian 3D Density Grid: Volume Preservation + Inter-Strand Friction
				vec3 f_volume = vec3(0.0);
				if (use_grid && short_vol_scale > 0.01) {
					float dens;
					vec3 grad_d;
					vec3 grid_v;
					sample_eulerian_grid(grid_slot, actor.grid_bounds, pos[i], dens, grad_d, grid_v);

					// Dynamic self-shadowing AO from local hair density (written to output texture!)
					density_ao[i] = hair_occlusion(dens);

					f_aero *= air_flow(dens);

					// Pressure repulsion down density gradient prevents strands collapsing flat,
					// suppressed near gathered hair-tie transitions and on short cuts
					float tie_damp = (1.0 - smoothstep(0.05, 0.40, pin_mask[i])) * short_vol_scale;
					float excess_density = max(0.0, dens - 2.4);
					if (excess_density > 0.01 && vol_preserve > 0.001 && tie_damp > 0.01) {
						vec3 push = -grad_d;
						float plen = length(push);
						if (plen > 1e-4) {
							vec3 push_dir = push / plen;
							push_dir.y *= 0.35;
							float mag = min(plen * 0.032, 1.45) * vol_preserve * tie_damp * smoothstep(0.0, 4.5, excess_density);
							f_volume = push_dir * mag;
						}
					}
					// Inter-strand velocity friction (cohesive lock movement!)
					if (dens > 0.30 && strand_friction > 0.001) {
						float f_blend = clamp(strand_friction * smoothstep(0.30, 3.5, dens) * frames, 0.0, 0.42);
						vel = mix(vel, grid_v, f_blend);
					}
				} else if (short_vol_scale > 0.01) {
					f_aero *= air_flow(rest_density[i]);
				}

				// The groom was authored with gravity already acting, so in the rest pose the fibre's own stiffness
				// must hold it. Only the part across the fibre needs holding; along it, the length constraint does.
				// As the hair turns away from its rest direction the support fades and it falls freely.
				vec3 rest_dir = normalize(rest_local[base_pid + uint(i)].xyz - rest_local[base_pid + uint(i) - 1u].xyz + vec3(0.0, -1e-6, 0.0));
				vec3 held = vec3(0.0, gravity.y, 0.0) - rest_dir * (rest_dir.y * gravity.y);
				float aligned = clamp(dot(T, quat_rotate(actor_rot_q, rest_dir)), 0.0, 1.0);
				vec3 support = -quat_rotate(actor_rot_q, held) * (aligned * actor.preload.x);

				vec3 accel = (gravity + support) * mix(0.25, 1.0, short_wind_scale) + f_aero + f_volume;
				// Clamp acceleration for rock-solid numerical stability
				float amag = length(accel);
				if (amag > 65.0) {
					accel = (accel / amag) * 65.0;
				}

				vec3 next_p = pos[i] + vel * sub_dt + accel * sub_dt_sq;
				prev[i] = pos[i];
				pos[i] = next_p;
			}

			// -----------------------------------------------------------------
			// Swept test: hair that would cross a surface within this substep stops there. Without it, a fast lock
			// ends up on the far side of a finger or ear and is then pushed out the wrong way.
			// -----------------------------------------------------------------
			float contact_push[N];
			vec3 contact_normal[N];
			int contact_collider[N];
			for (int i = 0; i < N; i++) {
				contact_push[i] = 0.0;
				contact_normal[i] = vec3(0.0);
				contact_collider[i] = -1;
			}
			for (int i = 1; i < N && active_count > 0; i++) {
				if (pin_mask[i] >= 0.99) {
					continue;
				}
				for (int a = 0; a < active_count; a++) {
					int c = active_colliders[a];
					vec3 shift = collider_shift(c, px, pos[i]) * body_remain_frac;
					vec3 from = prev[i] + collider_shift(c, px, prev[i]) * (body_remain_frac + body_step_frac);
					vec3 path = pos[i] + shift - from;
					float path_len = length(path);
					float travelled = 0.0;
					float d = collider_distance(c, from);
					if (path_len < 1e-4 || d <= 0.0 || d > path_len) {
						continue;
					}
					vec3 dir = path / path_len;
					for (int k = 0; k < 8 && travelled < path_len; k++) {
						if (d < 0.0005) {
							// Stop at the surface, then slide along it for the rest of the way.
							vec3 hit = from + dir * travelled;
							vec3 n = collider_normal(c, hit);
							vec3 rest_of_path = dir * (path_len - travelled);
							pos[i] = hit + rest_of_path - n * min(dot(rest_of_path, n), 0.0) - shift;
							break;
						}
						travelled += max(d, 0.0005);
						d = collider_distance(c, from + dir * travelled);
					}
				}
			}

			// -----------------------------------------------------------------
			// 3. Global Shape Constraints (GSC)
			// -----------------------------------------------------------------
			for (int i = 1; i < N; i++) {
				if (pin_mask[i] >= 0.99) {
					continue;
				}
				float t_norm = float(i) / float(N - 1);
				float range_fade = clamp(1.0 - t_norm / global_range, 0.0, 1.0);
				float g_weight = max(global_stiff * range_fade * range_fade, pin_mask[i] * 0.55);
				// Ultra-short stubble / faded sides stay anchored calmly to rest silhouette (zero flicker!)
				g_weight = max(g_weight, (1.0 - short_wind_scale) * 0.75);
				if (g_weight > 0.001) {
					float alpha_g = compliant_weight(g_weight, sub_dt);
					vec3 corr = (rest_world_at(base_pid + uint(i), rest_w[i], prev_xf, px, sub_alpha) - pos[i]) * alpha_g;
					pos[i] += corr;
					// Strongly damp injected correction impulse on short segments so zero buzz/oscillation!
					prev[i] += corr * correction_damping(mix(0.85, 0.38, short_wind_scale), sub_dt);
				}
			}

			// -----------------------------------------------------------------
			// 4. Quaternion Local Shape Constraints (LSC - Parallel-Transport Bishop Frame)
			// -----------------------------------------------------------------
			if (local_stiff > 0.001) {
				vec3 d0_rest_local = local_frame_dir[base_pid + 1u].xyz;
				vec4 frame_q = normalize(quat_mul(actor_rot_q, quat_from_two_vectors(vec3(0.0, 1.0, 0.0), d0_rest_local)));
				vec3 d0_world = normalize(quat_rotate(actor_rot_q, d0_rest_local));
				vec3 cur_tan0 = pos[1] - pos[0];
				if (dot(cur_tan0, cur_tan0) > 1e-8) {
					vec3 ct0 = normalize(cur_tan0);
					frame_q = normalize(quat_mul(quat_from_two_vectors(d0_world, ct0), frame_q));
					d0_world = ct0;
				}

				vec3 prev_tan = d0_world;
				float sub_local_stiff = compliant_weight(local_stiff, sub_dt);

				for (int i = 2; i < N; i++) {
					vec4 ldir_data = local_frame_dir[base_pid + uint(i)];
					if (pin_mask[i] < 0.99 && ldir_data.w > 0.001) {
						vec3 target_dir = normalize(quat_rotate(frame_q, ldir_data.xyz));
						vec3 target_pos = pos[i - 1] + target_dir * seg_len[i];
						float t_norm = float(i) / float(N - 1);
						float tip_soften = mix(1.0, 0.28, t_norm);
						float lw = clamp(sub_local_stiff * ldir_data.w * tip_soften, 0.0, 0.72);
						vec3 delta = (target_pos - pos[i]) * lw;
						pos[i] += delta;
						// Dampen LSC velocity injection (crucial to eliminate short-hair spring oscillation!)
						prev[i] += delta * correction_damping(mix(0.80, 0.32, short_wind_scale), sub_dt);
						if (pin_mask[i - 1] < 0.99) {
							pos[i - 1] -= delta * (0.20 * short_dftl_scale);
						}
					}
					vec3 cur_tan = pos[i] - pos[i - 1];
					if (dot(cur_tan, cur_tan) > 1e-8) {
						cur_tan = normalize(cur_tan);
						frame_q = normalize(quat_mul(quat_from_two_vectors(prev_tan, cur_tan), frame_q));
						prev_tan = cur_tan;
					}
				}
			}

			// -----------------------------------------------------------------
			// 5. Iterative Collisions + Dynamic Follow-The-Leader (DFTL) Inextensibility
			// -----------------------------------------------------------------
			for (int iter = 0; iter < constraint_iters; iter++) {
				pos[0] = root_s;
				for (int i = 1; i < N; i++) {
					if (pin_mask[i] >= 0.99) {
						pos[i] = rest_world_at(base_pid + uint(i), rest_w[i], prev_xf, px, sub_alpha);
						continue;
					}
					vec3 diff = pos[i] - pos[i - 1];
					float d = length(diff);
					vec3 dir = d > 1e-6 ? (diff / d) : vec3(0.0, -1.0, 0.0);
					vec3 corrected = pos[i - 1] + dir * seg_len[i];
					vec3 corr_delta = corrected - pos[i];
					pos[i] = corrected;

					if (iter == 0 && i > 1 && pin_mask[i - 1] < 0.99 && short_dftl_scale > 0.01) {
						// Müller et al. 2012 DFTL velocity correction (Eq. 9: v_i += s_damping * -d_{i+1} / dt). The paper
						// suggests s_damping close to 1 (0.9 in Fig. 4); lower values cut numerical damping but let the
						// FTL uneven-mass "whip" show. With our extra damping/shape constraints, 0.6 x dftl_damping (~0.47)
						// was the phase-locked sweet spot: ~0.27 gave flyaways, ~0.78 read as a rigid wig.
						prev[i - 1] += corr_delta * (dftl_damp * 0.6 * short_dftl_scale);
					}

					for (int a = 0; a < active_count; a++) {
						int c = active_colliders[a];
						float margin = colliders[c].params.z + layer * smoothstep(0.15, 0.5, float(i) / float(N - 1));
						margin = a < body_count ? min(margin, rest_clearance[i]) : margin;
						vec3 shift = collider_shift(c, px, pos[i]) * body_remain_frac;
						vec3 at = pos[i] + shift;
						float d = collider_distance(c, at);
						if (d < margin) {
							vec3 n = collider_normal(c, at);
							pos[i] += n * (margin - d);
							contact_push[i] += margin - d;
							contact_normal[i] = n;
							contact_collider[i] = c;
						}
						// Between two points: fingers are thinner than the distance between them.
						float half_len = seg_len[i] * 0.5;
						if (half_len < 0.004 || pin_mask[i - 1] >= 0.99) {
							continue;
						}
						vec3 start = pos[i - 1] + shift;
						vec3 along = pos[i] - pos[i - 1];
						float nearest = collider_distance(c, start + along * 0.5);
						if (nearest > half_len + margin) {
							continue;
						}
						float where = 0.5;
						float quarter = collider_distance(c, start + along * 0.25);
						if (quarter < nearest) {
							nearest = quarter;
							where = 0.25;
						}
						quarter = collider_distance(c, start + along * 0.75);
						if (quarter < nearest) {
							nearest = quarter;
							where = 0.75;
						}
						margin = a < body_count ? min(margin, rest_clearance[i - 1]) : margin;
						if (nearest < margin) {
							vec3 n = collider_normal(c, start + along * where);
							float push = (margin - nearest) / (where * where + (1.0 - where) * (1.0 - where));
							pos[i] += n * (push * where);
							pos[i - 1] += n * (push * (1.0 - where));
							contact_push[i] += push * where;
							contact_push[i - 1] += push * (1.0 - where);
							contact_normal[i] = n;
							contact_normal[i - 1] = n;
							contact_collider[i] = c;
							contact_collider[i - 1] = c;
						}
					}
				}
			}

			// Final strict root-to-tip length lock + collision safety pass
			pos[0] = root_s;
			for (int i = 1; i < N; i++) {
				if (pin_mask[i] >= 0.99) {
					pos[i] = rest_world_at(base_pid + uint(i), rest_w[i], prev_xf, px, sub_alpha);
					continue;
				}
				vec3 diff = pos[i] - pos[i - 1];
				float d = length(diff);
				vec3 dir = d > 1e-6 ? (diff / d) : vec3(0.0, -1.0, 0.0);
				pos[i] = pos[i - 1] + dir * seg_len[i];
				for (int a = 0; a < active_count; a++) {
					int c = active_colliders[a];
					float margin = colliders[c].params.z + layer * smoothstep(0.15, 0.5, float(i) / float(N - 1));
					margin = a < body_count ? min(margin, rest_clearance[i]) : margin;
					vec3 at = pos[i] + collider_shift(c, px, pos[i]) * body_remain_frac;
					float push = margin - collider_distance(c, at);
					if (push > 0.0) {
						vec3 n = collider_normal(c, at);
						pos[i] += n * push;
						contact_push[i] += push;
						contact_normal[i] = n;
						contact_collider[i] = c;
					}
				}
			}

			// Contact velocities, once per substep. Hair pressed against a surface neither bounces nor keeps the speed
			// of the correction, and friction takes at most friction x pressure off its sliding (Coulomb): it slides
			// down a steep shoulder and stays on a flat one.
			for (int i = 1; i < N && active_count > 0; i++) {
				if (pin_mask[i] >= 0.99) {
					continue;
				}
				if (contact_push[i] > 0.0) {
					int c = contact_collider[i];
					vec3 carried = collider_shift(c, px, pos[i]) * body_step_frac;
					vec3 slide = pos[i] - prev[i] - carried;
					slide -= contact_normal[i] * dot(slide, contact_normal[i]);
					float speed = length(slide);
					float grip = max(actor.physics_d.x, colliders[c].params.y) * contact_push[i];
					slide *= speed > 1e-7 ? max(1.0 - grip / speed, 0.0) : 0.0;
					prev[i] = pos[i] - carried - slide;
				}
				// Hair close to a moving hand is taken along, as between fingers.
				for (int a = body_count; a < active_count; a++) {
					int c = active_colliders[a];
					if (colliders[c].brush.x <= 0.0) {
						continue;
					}
					vec3 shift = collider_shift(c, px, pos[i]);
					float d = collider_distance(c, pos[i] + shift * body_remain_frac);
					float follow = 1.0 - exp(-BRUSH_PULL * colliders[c].brush.x * (1.0 - smoothstep(0.0, BRUSH_REACH, d)) * sub_dt);
					prev[i] = pos[i] - mix(pos[i] - prev[i], shift * body_step_frac, follow);
				}
			}
		}
	} else if (!force_reset) {
		// Staggered-LOD skip frame: carry the whole strand (and its velocity) with the actor's rigid motion.
		// Translating each CV by its own rest point's delta sheared strands that weren't at rest under
		// rotation (stretch up to 1.8x and collider penetration at LOD2/3 during head whips).
		mat4 skip_motion = actor.world_from_local * inverse(actor.prev_world_from_local);
		for (int i = 0; i < N; i++) {
			pos[i] = (skip_motion * vec4(pos[i], 1.0)).xyz;
			prev[i] = (skip_motion * vec4(prev[i], 1.0)).xyz;
		}
	}

	// -------------------------------------------------------------------------
	// 6. Store Persistent State & Export Actor-Local Positions/Tangents to 256-wide Texture2DRD Atlas
	// Packing 16 guides per row (width = 256) scales seamlessly to 50-500+ NPCs!
	// -------------------------------------------------------------------------
	vec3 local_pos[N];
	float speed_norm[N];
	float out_substeps = skip_sim_frame ? 1.0 : float(clamp(int(ceil(actor.physics_d.y * dt * 60.0 - 0.3)), 1, 6));
	float inv_sub_dt = out_substeps / max(dt, 0.001);
	for (int i = 0; i < N; i++) {
		curr_pos[base_pid + uint(i)] = vec4(pos[i], curr_pos[base_pid + uint(i)].w);
		prev_pos[base_pid + uint(i)] = vec4(prev[i], i == 0 ? last_sub_dt : seg_len[i]);
		local_pos[i] = (actor.local_from_world * vec4(pos[i], 1.0)).xyz;
		// Normalize live world speed (0 m/s -> 0.0, >= 1.6 m/s -> 1.0) for Velocity Heatmap debug view
		speed_norm[i] = clamp(length(pos[i] - prev[i]) * inv_sub_dt * 0.62, 0.0, 1.0);
	}

	int atlas_x_base = int(guide_idx & 15u) * N;
	int atlas_y = int(guide_idx >> 4u);
	int out_slot_row = int(g_params.global_collider_info.z + 0.5);

	for (int i = 0; i < N; i++) {
		vec3 tan_l;
		if (i == 0) {
			tan_l = local_pos[1] - local_pos[0];
		} else if (i == N - 1) {
			tan_l = local_pos[N - 1] - local_pos[N - 2];
		} else {
			tan_l = local_pos[i + 1] - local_pos[i - 1];
		}
		float tl = length(tan_l);
		tan_l = tl > 1e-6 ? (tan_l / tl) : vec3(0.0, -1.0, 0.0);

		ivec2 uv = ivec2(atlas_x_base + i, atlas_y);
		// Positions are double-buffered (alternating slots) so render shaders can rebuild last
		// frame's hair for TAA motion vectors; the speed/tangent texture stays single-buffered.
		imageStore(out_guide_pos_tex, uv + ivec2(0, out_slot_row), vec4(local_pos[i], density_ao[i]));
		imageStore(out_guide_frame_tex, uv, vec4(tan_l, speed_norm[i]));
	}
}
