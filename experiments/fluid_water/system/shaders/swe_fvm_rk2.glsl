#[compute]
#version 450

// Well-Balanced 2nd-Order Finite Volume Shallow Water Solver
// Central-upwind numerical fluxes with hydrostatic bed reconstruction,
// Minmod MUSCL slope limiting, Kurganov velocity desingularization,
// TVD RK2 time stepping, and semi-implicit Manning bed friction.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(rgba32f, set = 0, binding = 0) uniform readonly image2D state_base; // U^n (for RK2 stage 1)
layout(rgba32f, set = 0, binding = 1) uniform readonly image2D state_in;   // U^n (stage 0) or U^(1) (stage 1)
layout(r32f, set = 0, binding = 2) uniform readonly image2D bed_tex;     // Bed elevation B(x, z)
layout(rgba32f, set = 0, binding = 3) uniform writeonly image2D state_out;

layout(push_constant, std430) uniform Params {
	ivec2 grid_size;
	float dx;
	float dt;
	float gravity;
	float manning_n;
	float paddle_vel;   // Normal velocity (m/s) imposed at -X wall (wave maker)
	int rk_stage;       // 0 = Euler predictor, 1 = RK2 corrector + friction
	float foam_decay;
	float dry_eps;
	float desing_eps;
	float paddle_x_dist; // Distance (m) from -X edge where wave-maker momentum strip sits
	float sim_time;
	float ocean_level;
	float swell_amp;
	int boundary_flags;  // bit 0: open sea with swell at +X; bits 1, 2, 3: water leaves freely at -X, -Z, +Z
	vec2 wind_accel;     // surface wind stress / water density (m^2/s^2), applied to hu, hv
	vec2 _pad;
} p;

// Pull towards sea level at the freely open sides. It builds up while a wave passes the edge, because the outside
// repeats the inside, so it is spread over the length of the domain. More holds the level tighter and reflects
// long waves; 0 would let the level of the whole domain drift.
const float LEVEL_PULL = 0.5;

// State outside the +X edge comes from the open sea; outside the freely open sides it repeats the edge cell,
// so waves run out and those running along the side are not disturbed. Closed sides mirror it.
vec4 fetch_state(ivec2 c, out float bed_val) {
	int nx = p.grid_size.x;
	int ny = p.grid_size.y;
	bool flip_u = false;
	bool flip_v = false;
	bool is_open_east = ((p.boundary_flags & 1) != 0) && (c.x >= nx);

	ivec2 outward = ivec2(0);
	if (c.x < 0 && (p.boundary_flags & 2) != 0) {
		outward.x = -1;
	} else if (c.y < 0 && (p.boundary_flags & 4) != 0) {
		outward.y = -1;
	} else if (c.y >= ny && (p.boundary_flags & 8) != 0) {
		outward.y = 1;
	}

	ivec2 sc = c;
	if (outward != ivec2(0)) {
		sc = clamp(c, ivec2(0), p.grid_size - ivec2(1));
	} else if (sc.x < 0) {
		sc.x = -1 - sc.x;
		flip_u = true;
	} else if (sc.x >= nx) {
		sc.x = is_open_east ? (nx - 1) : (2 * nx - 1 - sc.x);
		flip_u = !is_open_east;
	}
	if (outward != ivec2(0)) {
		// already in range
	} else if (sc.y < 0) {
		sc.y = -1 - sc.y;
		flip_v = true;
	} else if (sc.y >= ny) {
		sc.y = 2 * ny - 1 - sc.y;
		flip_v = true;
	}
	sc = clamp(sc, ivec2(0), p.grid_size - ivec2(1));

	vec4 s = imageLoad(state_in, sc);
	bed_val = imageLoad(bed_tex, sc).r;
	s.x = max(s.x, 0.0);

	if (is_open_east) {
		// Incoming swell: its height and the flow that goes with it. FluidOpenOceanMesh.SWELL holds the same
		// numbers. The state outside must not answer the waves that arrive from inside: the flux between the
		// two lets those out by itself.
		float z_world = (float(sc.y) - float(ny) * 0.5) * p.dx;
		float w1 = 1.65;
		float w2 = 2.45;
		float swell = p.swell_amp * (
			0.72 * sin(p.sim_time * w1 + z_world * 0.14)
			+ 0.28 * sin(p.sim_time * w2 - z_world * 0.22 + 1.3)
		);
		float eta_ext = p.ocean_level + swell;
		float h_ext = max(0.0, eta_ext - bed_val);
		if (h_ext > p.dry_eps) {
			float h_in = max(s.x, 0.20);
			float c_wave = sqrt(p.gravity * h_in);
			float u_ext = -c_wave * (swell / max(h_in, 0.45));
			u_ext = clamp(u_ext, -3.5, 3.5);
			s.x = h_ext;
			s.y = h_ext * u_ext;
			s.z = s.z * 0.5;
			s.w = 0.0;
		} else {
			s = vec4(0.0);
		}
		return s;
	}

	if (outward != ivec2(0) && s.x > p.dry_eps) {
		float above = clamp(bed_val + s.x - p.ocean_level, -s.x, s.x);
		s.yz += vec2(outward) * (LEVEL_PULL / length(vec2(outward * p.grid_size)) * sqrt(p.gravity * s.x) * above);
	}
	if (flip_u) {
		s.y = -s.y;
	}
	if (flip_v) {
		s.z = -s.z;
	}
	return s;
}

// Regularized velocity extraction to prevent division explosion near h -> 0
vec2 desing_vel(float h, vec2 q) {
	if (h <= p.dry_eps) {
		return vec2(0.0);
	}
	float h2 = h * h;
	float h4 = h2 * h2;
	float e4 = p.desing_eps * p.desing_eps * p.desing_eps * p.desing_eps;
	float denom = sqrt(h4 + max(h4, e4));
	vec2 v = (1.41421356 * h * q) / max(denom, 1e-12);
	float speed = length(v);
	float max_speed = 12.0;
	if (speed > max_speed) {
		v *= max_speed / speed;
	}
	return v;
}

float minmod3(float a, float b, float c) {
	if (a > 0.0 && b > 0.0 && c > 0.0) {
		return min(a, min(b, c));
	}
	if (a < 0.0 && b < 0.0 && c < 0.0) {
		return max(a, max(b, c));
	}
	return 0.0;
}

// Reconstruct face values (w, h, u, v, foam) at the +side or -side of cell c along axis dir
// Falls back cleanly to 1st-order at wet-dry fronts to preserve exact positivity & stillness.
struct FaceState {
	float w;
	float h;
	float u;
	float v;
	float foam;
};

FaceState reconstruct_cell(ivec2 c, ivec2 dir, float side) {
	float bm, b0, bp;
	vec4 sm = fetch_state(c - dir, bm);
	vec4 s0 = fetch_state(c, b0);
	vec4 sp = fetch_state(c + dir, bp);

	vec2 vm = desing_vel(sm.x, sm.yz);
	vec2 v0 = desing_vel(s0.x, s0.yz);
	vec2 vp = desing_vel(sp.x, sp.yz);

	FaceState fs;
	float w0 = b0 + s0.x;
	float wm = bm + sm.x;
	float wp = bp + sp.x;

	// If cell or either neighbor is nearly dry, use 1st-order reconstruction (zero oscillation at beaches)
	float wet_thresh = p.dry_eps * 8.0;
	if (s0.x <= wet_thresh || sm.x <= wet_thresh || sp.x <= wet_thresh) {
		fs.w = w0;
		fs.h = s0.x;
		fs.u = v0.x;
		fs.v = v0.y;
		fs.foam = s0.w;
		return fs;
	}

	const float theta = 1.3;
	float dw = minmod3(theta * (w0 - wm), 0.5 * (wp - wm), theta * (wp - w0));
	float dh = minmod3(theta * (s0.x - sm.x), 0.5 * (sp.x - sm.x), theta * (sp.x - s0.x));
	float du = minmod3(theta * (v0.x - vm.x), 0.5 * (vp.x - vm.x), theta * (vp.x - v0.x));
	float dv = minmod3(theta * (v0.y - vm.y), 0.5 * (vp.y - vm.y), theta * (vp.y - v0.y));
	float df = minmod3(theta * (s0.w - sm.w), 0.5 * (sp.w - sm.w), theta * (sp.w - s0.w));

	fs.w = w0 + side * 0.5 * dw;
	fs.h = max(0.0, s0.x + side * 0.5 * dh);
	fs.u = v0.x + side * 0.5 * du;
	fs.v = v0.y + side * 0.5 * dv;
	fs.foam = clamp(s0.w + side * 0.5 * df, 0.0, 4.0);
	return fs;
}

// Central-upwind flux with hydrostatic reconstruction along X (axis=0) or Z (axis=1)
vec4 compute_face_flux(FaceState L, FaceState R, bool along_x, out float hL_star, out float hR_star) {
	float bL = L.w - L.h;
	float bR = R.w - R.h;
	float b_star = max(bL, bR);

	hL_star = max(0.0, L.w - b_star);
	hR_star = max(0.0, R.w - b_star);

	if (hL_star <= 1e-8 && hR_star <= 1e-8) {
		return vec4(0.0);
	}

	float unL = along_x ? L.u : L.v;
	float utL = along_x ? L.v : L.u;
	float unR = along_x ? R.u : R.v;
	float utR = along_x ? R.v : R.u;

	float cL = sqrt(p.gravity * hL_star);
	float cR = sqrt(p.gravity * hR_star);

	float a_plus = max(max(unL + cL, unR + cR), 0.0);
	float a_minus = min(min(unL - cL, unR - cR), 0.0);
	float denom = a_plus - a_minus;
	if (denom < 1e-7) {
		return vec4(0.0);
	}

	// Conservative state vectors at interface (normal momentum in .y, tangential in .z)
	vec4 UL = vec4(hL_star, hL_star * unL, hL_star * utL, hL_star * L.foam);
	vec4 UR = vec4(hR_star, hR_star * unR, hR_star * utR, hR_star * R.foam);

	vec4 FL = vec4(
		hL_star * unL,
		hL_star * unL * unL + 0.5 * p.gravity * hL_star * hL_star,
		hL_star * unL * utL,
		hL_star * unL * L.foam
	);
	vec4 FR = vec4(
		hR_star * unR,
		hR_star * unR * unR + 0.5 * p.gravity * hR_star * hR_star,
		hR_star * unR * utR,
		hR_star * unR * R.foam
	);

	vec4 H = (a_plus * FL - a_minus * FR + a_plus * a_minus * (UR - UL)) / denom;

	// Map (normal, tangential) back to (x, z) momentum components
	if (!along_x) {
		float tmp = H.y;
		H.y = H.z;
		H.z = tmp;
	}
	return H;
}

void main() {
	ivec2 id = ivec2(gl_GlobalInvocationID.xy);
	if (id.x >= p.grid_size.x || id.y >= p.grid_size.y) {
		return;
	}

	ivec2 dx_dir = ivec2(1, 0);
	ivec2 dy_dir = ivec2(0, 1);

	// Reconstruct the 4 cell interfaces
	FaceState E_L = reconstruct_cell(id, dx_dir, 1.0);
	FaceState E_R = reconstruct_cell(id + dx_dir, dx_dir, -1.0);
	FaceState W_L = reconstruct_cell(id - dx_dir, dx_dir, 1.0);
	FaceState W_R = reconstruct_cell(id, dx_dir, -1.0);

	FaceState N_L = reconstruct_cell(id, dy_dir, 1.0);
	FaceState N_R = reconstruct_cell(id + dy_dir, dy_dir, -1.0);
	FaceState S_L = reconstruct_cell(id - dy_dir, dy_dir, 1.0);
	FaceState S_R = reconstruct_cell(id, dy_dir, -1.0);

	float hE_L_star, hE_R_star;
	float hW_L_star, hW_R_star;
	float hN_L_star, hN_R_star;
	float hS_L_star, hS_R_star;

	vec4 Fx_E = compute_face_flux(E_L, E_R, true, hE_L_star, hE_R_star);
	vec4 Fx_W = compute_face_flux(W_L, W_R, true, hW_L_star, hW_R_star);
	vec4 Fy_N = compute_face_flux(N_L, N_R, false, hN_L_star, hN_R_star);
	vec4 Fy_S = compute_face_flux(S_L, S_R, false, hS_L_star, hS_R_star);

	// Exact well-balanced hydrostatic topography source terms (Audusse et al. 2004)
	float inv_dx = 1.0 / p.dx;
	float bE_L = E_L.w - E_L.h;
	float bW_R = W_R.w - W_R.h;
	float Sx = 0.5 * p.gravity * inv_dx * (
		hE_L_star * hE_L_star - E_L.h * E_L.h - hW_R_star * hW_R_star + W_R.h * W_R.h
	) - p.gravity * 0.5 * (E_L.h + W_R.h) * (bE_L - bW_R) * inv_dx;

	float bN_L = N_L.w - N_L.h;
	float bS_R = S_R.w - S_R.h;
	float Sy = 0.5 * p.gravity * inv_dx * (
		hN_L_star * hN_L_star - N_L.h * N_L.h - hS_R_star * hS_R_star + S_R.h * S_R.h
	) - p.gravity * 0.5 * (N_L.h + S_R.h) * (bN_L - bS_R) * inv_dx;

	// Exact mass-conserving wave-maker momentum strip (at distance p.paddle_x_dist from -X edge)
	// Applies pure horizontal momentum forcing (zero height injection => exact volume conservation)
	float paddle_fx = 0.0;
	if (abs(p.paddle_vel) > 1e-5) {
		float x_pos = (float(id.x) + 0.5) * p.dx;
		float rel = x_pos - p.paddle_x_dist;
		float strip_w = smoothstep(-0.35, 0.0, rel) * smoothstep(0.65, 0.15, rel);
		float h_loc = max(imageLoad(state_in, id).x, 0.0);
		paddle_fx = p.paddle_vel * 8.5 * strip_w * h_loc;
	}

	vec4 div_flux = (Fx_E - Fx_W + Fy_N - Fy_S) * inv_dx;
	vec4 rhs = -div_flux + vec4(0.0, Sx + paddle_fx, Sy, 0.0);

	// Convert foam flux back from conservative (h * foam) cleanly
	vec4 U_in = imageLoad(state_in, id);
	vec4 U_base = imageLoad(state_base, id);
	U_in.x = max(U_in.x, 0.0);
	U_base.x = max(U_base.x, 0.0);

	vec4 U_cons_in = vec4(U_in.x, U_in.y, U_in.z, U_in.x * U_in.w);
	vec4 U_cons_base = vec4(U_base.x, U_base.y, U_base.z, U_base.x * U_base.w);

	vec4 U_next;
	if (p.rk_stage == 0) {
		U_next = U_cons_in + p.dt * rhs;
	} else {
		U_next = 0.5 * U_cons_base + 0.5 * (U_cons_in + p.dt * rhs);
	}

	// Enforce positivity
	float h_new = max(U_next.x, 0.0);
	vec2 q_new = U_next.yz;
	float foam_new = (h_new > p.dry_eps * 2.0) ? clamp(U_next.w / h_new, 0.0, 2.5) : 0.0;

	if (h_new <= p.dry_eps) {
		h_new = 0.0;
		q_new = vec2(0.0);
		foam_new = 0.0;
	} else if (p.rk_stage == 1) {
		// Semi-implicit Manning bed friction (unconditionally stable at shallow depths)
		vec2 vel = desing_vel(h_new, q_new);
		float spd = length(vel);
		float h_eff = max(h_new, 0.015);
		float fric = p.gravity * p.manning_n * p.manning_n * spd / pow(h_eff, 1.3333333);
		// Extra gentle damping for ultra-thin films to keep beach swash silky smooth
		float thin_damp = smoothstep(0.025, 0.0, h_new) * 2.5;
		// Wind shear stress on the free surface (tau / rho_w), faded out over films and dry cells.
		q_new += p.wind_accel * (p.dt * smoothstep(0.004, 0.03, h_new));
		q_new /= (1.0 + p.dt * (fric + thin_damp));

		// Subtle foam generation from wave compression (-div v) and high speed, plus exponential decay
		float du_dx = (E_R.u - W_L.u) * 0.5 * inv_dx;
		float dv_dz = (N_R.v - S_L.v) * 0.5 * inv_dx;
		float conv = max(0.0, -(du_dx + dv_dz) - 1.2);
		float shear = abs((N_R.u - S_L.u) - (E_R.v - W_L.v)) * 0.25 * inv_dx;
		float foam_gen = (conv * 0.28 + max(0.0, shear - 1.8) * 0.08) * smoothstep(0.01, 0.08, h_new);
		foam_new = clamp(foam_new * exp(-p.foam_decay * p.dt) + foam_gen * p.dt, 0.0, 2.0);
	}

	imageStore(state_out, id, vec4(h_new, q_new.x, q_new.y, foam_new));
}
