#[compute]
#version 450

// Bent and trampled vegetation around the camera; the grid scrolls with it in whole texels
// Solves damped harmonic spring-damper recovery + slow trample flattening for:
//   - Walking characters, running animals, rolling boulders (up to 32 VegetationInteractors)
//   - Propagating radial explosion shockwaves (up to 8 synced with GlobalWindField)
//
// state_out (RGBA16F): RG = horizontal bend (bx, bz), B = trample flatten (0..1), A = shock energy (0..1)
// vel_out   (RG16F):   RG = spring velocity (vx, vz)

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(rgba16f, set = 0, binding = 0) uniform restrict readonly image2D state_in;
layout(rg16f,   set = 0, binding = 1) uniform restrict readonly image2D vel_in;
layout(rgba16f, set = 0, binding = 2) uniform restrict writeonly image2D state_out;
layout(rg16f,   set = 0, binding = 3) uniform restrict writeonly image2D vel_out;

layout(std140, set = 0, binding = 4) uniform InteractionParams {
	vec4 origin_extent_dt_res;      // xy = origin_xz, z = extent_m, w = dt
	vec4 shift_counts;              // x = shift_x, y = shift_z, z = interactor_count, w = shock_count
	vec4 spring_params;             // x = spring_k, y = damping, z = trample_recovery_rate, w = res
	vec4 interactors_pos_rad[32];   // xyz = world_pos, w = radius
	vec4 interactors_vel_str[32];   // xy = vel_xz, z = push_strength, w = flatten_strength
	vec4 shocks_a[8];               // xyz = origin, w = current_radius
	vec4 shocks_b[8];               // x = ring_width, y = strength, z = fade, w = max_radius
} u;

void main() {
	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
	int res = int(u.spring_params.w + 0.5);
	if (px.x >= res || px.y >= res) {
		return;
	}

	ivec2 shift = ivec2(round(u.shift_counts.x), round(u.shift_counts.y));
	ivec2 prev_px = px + shift;

	vec4 st = vec4(0.0);
	vec2 vel = vec2(0.0);
	if (prev_px.x >= 0 && prev_px.x < res && prev_px.y >= 0 && prev_px.y < res) {
		st = imageLoad(state_in, prev_px);
		vel = imageLoad(vel_in, prev_px).rg;
	}

	float dt = clamp(u.origin_extent_dt_res.w, 0.0005, 0.033);
	float spring_k = u.spring_params.x;
	float damping = u.spring_params.y;
	float rec_rate = u.spring_params.z;

	vec2 bend = st.rg;
	float flat_val = clamp(st.b, 0.0, 1.0);
	float shock_e = clamp(st.a, 0.0, 1.0);

	// 1. Damped harmonic spring-damper rebound (trampled grass recovers more gently)
	float eff_k = mix(spring_k, spring_k * 0.14, flat_val * 0.85);
	float eff_damp = mix(damping, damping * 1.45, flat_val * 0.85);
	vec2 acc = -eff_k * bend - eff_damp * vel;
	vel += acc * dt;
	bend += vel * dt;

	// Prevent numerical runaway and slowly recover plastic trample flattening
	float b_len = length(bend);
	if (b_len > 2.2) {
		bend = (bend / b_len) * 2.2;
	}
	float v_len = length(vel);
	if (v_len > 14.0) {
		vel = (vel / v_len) * 14.0;
	}
	flat_val = max(flat_val - rec_rate * dt, 0.0);
	shock_e = max(shock_e - dt * 1.85, 0.0);

	// World position of this texel
	vec2 uv = (vec2(px) + 0.5) / float(res);
	vec2 world_xz = u.origin_extent_dt_res.xy + uv * u.origin_extent_dt_res.z;

	// 2. Stamp active VegetationInteractors (characters, animals, rolling boulders)
	int i_count = int(u.shift_counts.z + 0.5);
	for (int i = 0; i < i_count && i < 32; i++) {
		vec3 i_pos = u.interactors_pos_rad[i].xyz;
		float i_rad = max(u.interactors_pos_rad[i].w, 0.1);
		vec2 i_vel = u.interactors_vel_str[i].xy;
		float i_push = u.interactors_vel_str[i].z;
		float i_flat = u.interactors_vel_str[i].w;

		vec2 delta = world_xz - i_pos.xz;
		float dist = length(delta);
		if (dist < i_rad) {
			float f = 1.0 - dist / i_rad;
			float smooth_f = f * f * (3.0 - 2.0 * f);
			vec2 rdir = (dist > 0.02) ? (delta / dist) : vec2(1.0, 0.0);

			float spd = length(i_vel);
			vec2 vdir = (spd > 0.15) ? (i_vel / spd) : vec2(0.0);
			float vel_weight = clamp(spd * 0.18, 0.0, 0.72);
			vec2 push_dir = normalize(mix(rdir, normalize(rdir * 0.58 + vdir * 0.75 + vec2(1e-5, 0.0)), vel_weight));

			vec2 target_bend = push_dir * (i_push * (0.45 + 0.55 * smooth_f));
			float blend_rate = 1.0 - exp(-dt * 24.0 * smooth_f);
			bend = mix(bend, target_bend, blend_rate);
			vel += (target_bend - bend) * (12.0 * dt * smooth_f);
			flat_val = max(flat_val, smooth_f * i_flat);
		}
	}

	// 3. Stamp expanding radial explosion shockwaves (blasts grass flat radially outward!)
	int s_count = int(u.shift_counts.w + 0.5);
	for (int i = 0; i < s_count && i < 8; i++) {
		vec3 s_pos = u.shocks_a[i].xyz;
		float cur_r = u.shocks_a[i].w;
		float ring_w = max(u.shocks_b[i].x, 0.5);
		float s_str = u.shocks_b[i].y;
		float fade = u.shocks_b[i].z;

		vec2 delta = world_xz - s_pos.xz;
		float dist = length(delta);
		float rd = abs(dist - cur_r);
		if (rd < ring_w * 1.4) {
			float band = exp(-(rd * rd) / (ring_w * ring_w * 0.42)) * fade;
			vec2 rdir = (dist > 0.02) ? (delta / dist) : vec2(1.0, 0.0);
			float impulse = clamp(s_str * 0.075, 0.4, 2.2) * band;
			bend = mix(bend, rdir * 1.85, 1.0 - exp(-impulse * dt * 28.0));
			vel += rdir * (impulse * 16.0 * dt);
			flat_val = max(flat_val, clamp(band * 0.88, 0.0, 0.95));
			shock_e = max(shock_e, clamp(band, 0.0, 1.0));
		}
	}

	imageStore(state_out, px, vec4(bend.x, bend.y, flat_val, shock_e));
	imageStore(vel_out, px, vec4(vel.x, vel.y, 0.0, 0.0));
}
