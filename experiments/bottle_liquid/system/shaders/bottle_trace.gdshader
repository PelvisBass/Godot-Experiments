shader_type spatial;
render_mode blend_premul_alpha, depth_draw_always, cull_back;

// Glass bottle with liquid, ray traced inside one draw call.
//
// The hull mesh only says where the bottle is on screen. From there each pixel follows its light path
// through the real layers: air -> glass -> liquid or gas -> glass -> air, refracting (or totally
// reflecting) at every boundary and absorbing along the distance actually travelled. The glass shape
// comes from a baked (radius, height) signed-distance texture; the liquid surface is a height field.
//
// Approximations, on purpose:
//  - One path per pixel. At each boundary the weaker of reflection / refraction only adds a blurred
//    environment colour.
//  - What is behind the bottle is the screen texture, which holds opaque objects only. Where the path is
//    barely bent the framebuffer is blended through instead, so other bottles stay visible there.
//  - Lights reach the foam and cloudy liquid as if the glass were not there.

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;

group_uniforms shape;
uniform sampler2D shape_sdf : filter_linear, repeat_disable;
uniform vec4 shape_rect;   // xy = (radius, height) origin, zw = 1 / size
uniform float shape_texel = 0.001;
uniform vec2 shape_y_range = vec2(-0.1, 0.1);
uniform float max_radius = 0.05;
uniform float stopper_y = 10.0;

group_uniforms optics;
uniform vec3 liquid_extinction = vec3(4.0, 1.0, 0.5);
uniform float liquid_ior = 1.333;
uniform float turbidity = 0.0;
uniform vec3 scatter_color : source_color = vec3(1.0);
uniform vec3 emission_color : source_color = vec3(1.0);
uniform float emission_strength = 0.0;
uniform vec3 glass_extinction = vec3(4.0, 1.5, 2.5);
uniform float glass_ior = 1.52;
uniform float condensation = 0.0;

group_uniforms surface;
uniform vec4 surface_plane = vec4(0.0, 1.0, 0.0, 0.0); // local-space normal, offset
uniform vec3 up_local = vec3(0.0, 1.0, 0.0);
uniform float surface_bowl = 0.0;
uniform float ripple_amplitude = 0.0;
uniform float meniscus_height = 0.002;

group_uniforms foam_and_bubbles;
uniform float foam_thickness = 0.0;
uniform vec3 foam_color : source_color = vec3(0.95, 0.9, 0.8);
uniform float bubble_density = 0.0;
uniform float bubble_rise_speed = 0.05;
uniform float bubble_scale = 1.0;
uniform float agitation = 0.0;
uniform float time = 0.0;

const int MAX_STEPS = 72;
const int MAX_EVENTS = 10;
const float EPS = 0.00008;
const float CAPILLARY_LENGTH = 0.0018;
const int GLASS = 0;
const int LIQUID = 1;
const int GAS = 2;

varying vec3 local_pos;
varying flat vec3 local_cam;
varying vec3 diffuse_normal; // set in fragment(), read in light()

// --- Noise ---------------------------------------------------------------------------------------

vec3 hash3(vec3 p) {
	uvec3 q = uvec3(ivec3(floor(p))) * uvec3(1597334673u, 3812015801u, 2798796415u);
	uint n = q.x ^ q.y ^ q.z;
	return vec3(uvec3(n * 1597334673u, n * 3812015801u, n * 2798796415u)) * (1.0 / 4294967295.0);
}

float value_noise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = p - i;
	f = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(mix(hash3(i).x, hash3(i + vec3(1, 0, 0)).x, f.x), mix(hash3(i + vec3(0, 1, 0)).x, hash3(i + vec3(1, 1, 0)).x, f.x), f.y),
		mix(mix(hash3(i + vec3(0, 0, 1)).x, hash3(i + vec3(1, 0, 1)).x, f.x), mix(hash3(i + vec3(0, 1, 1)).x, hash3(i + vec3(1, 1, 1)).x, f.x), f.y),
		f.z);
}

// Packed foam bubbles: xyz = direction from the nearest cell centre, w = distance to the cell wall.
vec4 foam_cells(vec3 p) {
	vec3 base = floor(p);
	float d1 = 8.0;
	float d2 = 8.0;
	vec3 to_centre = vec3(0.0);
	for (int i = 0; i < 27; i++) {
		vec3 cell = base + vec3(float(i % 3) - 1.0, float((i / 3) % 3) - 1.0, float(i / 9) - 1.0);
		vec3 r = cell + 0.15 + 0.7 * hash3(cell) - p;
		float d = dot(r, r);
		if (d < d1) {
			d2 = d1;
			d1 = d;
			to_centre = r;
		} else if (d < d2) {
			d2 = d;
		}
	}
	return vec4(-to_centre, sqrt(d2) - sqrt(d1));
}

// --- Geometry ------------------------------------------------------------------------------------

// x = distance to the hull, y = distance to the cavity; negative inside.
vec2 shape(vec3 p) {
	vec2 q = vec2(length(p.xz), p.y);
	return textureLod(shape_sdf, (q - shape_rect.xy) * shape_rect.zw, 0.0).rg;
}

// Outward normal of the hull (cavity = false) or of the cavity (cavity = true).
vec3 shape_normal(vec3 p, bool cavity) {
	float r = length(p.xz);
	float e = shape_texel * 1.6; // wider than a texel, to smooth over the texture's bilinear facets
	vec2 c = (vec2(r, p.y) - shape_rect.xy) * shape_rect.zw;
	vec2 s = shape_rect.zw * e;
	vec2 dr = textureLod(shape_sdf, c + vec2(s.x, 0.0), 0.0).rg - textureLod(shape_sdf, vec2(abs(c.x - s.x), c.y), 0.0).rg;
	vec2 dy = textureLod(shape_sdf, c + vec2(0.0, s.y), 0.0).rg - textureLod(shape_sdf, c - vec2(0.0, s.y), 0.0).rg;
	vec2 g = cavity ? vec2(dr.y, dy.y) : vec2(dr.x, dy.x);
	vec2 radial = r > 1e-5 ? p.xz / r : vec2(0.0);
	return normalize(vec3(radial.x * g.x, g.y, radial.y * g.x) + vec3(0.0, 1e-9, 0.0));
}

float ripples(vec3 p) {
	float a = sin(dot(p, vec3(310.0, 0.0, 170.0)) - time * 21.0);
	float b = sin(dot(p, vec3(-230.0, 0.0, 330.0)) - time * 24.0 + 1.7);
	float c = sin(dot(p, vec3(120.0, 0.0, -460.0)) + time * 29.0 + 0.6);
	return (a * 0.5 + b * 0.3 + c * 0.2) * ripple_amplitude;
}

// Signed height above the liquid surface. `wall` is the (negative) distance to the cavity wall.
float height_above(vec3 p, float wall) {
	float h = dot(p, surface_plane.xyz) - surface_plane.w;
	h -= surface_bowl * (dot(p.xz, p.xz) - 0.5 * max_radius * max_radius);
	if (foam_thickness < 0.0002) {
		h -= meniscus_height * exp(min(wall, 0.0) / CAPILLARY_LENGTH);
	}
	if (ripple_amplitude > 1e-5) {
		h -= ripples(p);
	}
	return h;
}

vec3 surface_normal(vec3 p) {
	const float e = 0.0004;
	float h = height_above(p, shape(p).y);
	return normalize(vec3(
		height_above(p + vec3(e, 0.0, 0.0), shape(p + vec3(e, 0.0, 0.0)).y) - h,
		height_above(p + vec3(0.0, e, 0.0), shape(p + vec3(0.0, e, 0.0)).y) - h,
		height_above(p + vec3(0.0, 0.0, e), shape(p + vec3(0.0, 0.0, e)).y) - h));
}

float foam_top(vec3 p) {
	return foam_thickness - min(foam_thickness * 0.5, 0.0022) * value_noise(p * 210.0);
}

// The hollows between the lumps get less light.
float foam_top_shade(vec3 p) {
	return mix(0.88, 0.52, value_noise(p * 210.0));
}

// Normal of the lumpy top of the foam; n is the normal of the liquid below it.
vec3 foam_top_normal(vec3 p, vec3 n) {
	const float e = 0.0007;
	float top = foam_top(p);
	vec3 slope = vec3(foam_top(p + vec3(e, 0.0, 0.0)), foam_top(p + vec3(0.0, e, 0.0)), foam_top(p + vec3(0.0, 0.0, e))) - top;
	slope /= e;
	return normalize(n - (slope - n * dot(slope, n)));
}

// Foam seen up close: bubbles of two sizes, coarser towards the top where the foam drains first.
// xyz = shading normal offset, w = brightness (dark in the gaps between bubbles).
vec4 foam_detail(vec3 p, float height, float pixel) {
	float coarse = clamp(height / max(foam_thickness, 0.001), 0.0, 1.0);
	float scale = mix(1500.0, 800.0, coarse);
	vec4 small = foam_cells(p * scale);
	vec4 big = foam_cells(p * scale * 0.37 + 5.3);
	// Once the bubbles are smaller than a pixel only their average brightness is left.
	float seen = 1.0 - smoothstep(0.25, 0.9, pixel * scale);
	float gaps = mix(0.86, mix(0.66, 1.0, smoothstep(0.0, 0.30, small.w)), seen);
	gaps *= mix(0.80, 1.0, smoothstep(0.0, 0.16, big.w));
	float lumps = 0.88 + 0.12 * value_noise(p * 130.0);
	return vec4(small.xyz * 0.5 * seen + big.xyz * 0.25, gaps * lumps);
}

float fresnel(float cos_i, float ior_from, float ior_to) {
	float f0 = (ior_from - ior_to) / (ior_from + ior_to);
	f0 *= f0;
	float x = 1.0 - clamp(cos_i, 0.0, 1.0);
	return f0 + (1.0 - f0) * x * x * x * x * x;
}

// --- Surroundings --------------------------------------------------------------------------------

// A spatial shader cannot read the sky, so directions that leave the screen get a very blurred
// version of what is on it.
vec3 blurred_surroundings(vec3 dir_view, float flip) {
	vec2 uv = 0.5 + vec2(dir_view.x, dir_view.y * flip) * 0.46;
	return textureLod(screen_tex, uv, 6.0).rgb;
}

float view_distance(vec2 uv, mat4 inv_projection) {
	vec4 v = inv_projection * vec4(uv * 2.0 - 1.0, textureLod(depth_tex, uv, 0.0).r, 1.0);
	return -v.z / v.w;
}

vec2 to_uv(vec3 view_pos, mat4 projection) {
	vec4 c = projection * vec4(view_pos, 1.0);
	return c.xy / c.w * 0.5 + 0.5;
}

// Where a ray leaving the bottle meets the opaque scene. Returns the colour; `bend` is how far (in
// screen heights) that is from the pixel's own background.
vec3 background(vec3 pos_view, vec3 dir_view, vec2 own_uv, mat4 projection, mat4 inv_projection, out float bend) {
	float flip = sign(projection[1][1]);
	bend = 1.0;
	vec3 blurred = blurred_surroundings(dir_view, flip);
	float forward = smoothstep(0.05, 0.35, -dir_view.z);
	if (forward <= 0.0) {
		return blurred;
	}
	float own_z = view_distance(own_uv, inv_projection);
	vec2 uv = own_uv;
	float z = own_z;
	for (int i = 0; i < 3; i++) {
		float travel = clamp((z + pos_view.z) / max(-dir_view.z, 0.05), 0.0, 60.0);
		uv = to_uv(pos_view + dir_view * travel, projection);
		z = view_distance(clamp(uv, 0.001, 0.999), inv_projection);
	}
	// Something in front of the bottle: that is not what the ray sees.
	if (z < -pos_view.z - 0.01) {
		uv = own_uv;
	}
	vec2 edge = smoothstep(vec2(0.0), vec2(0.04), uv) * smoothstep(vec2(0.0), vec2(0.04), 1.0 - uv);
	float valid = edge.x * edge.y * forward;
	bend = mix(1.0, length(uv - own_uv), valid);
	return mix(blurred, textureLod(screen_tex, uv, 0.0).rgb, valid);
}

// --- Bubbles -------------------------------------------------------------------------------------

// Bubbles rise in vertical columns on a jittered grid. Walks the columns the segment crosses and tests
// the nearest bubble in each. Returns rgb = light added, a = fraction of light blocked.
vec4 trace_bubbles(vec3 from, vec3 dir, float len, vec3 ext, float pixel, mat3 to_view, float flip, inout float diffuse) {
	vec3 u = up_local;
	vec3 t = normalize(abs(u.y) < 0.9 ? cross(vec3(0.0, 1.0, 0.0), u) : cross(vec3(1.0, 0.0, 0.0), u));
	mat3 frame = mat3(t, u, cross(t, u));
	vec3 o = from * frame;
	vec3 d = dir * frame;
	float cell = 0.0062 * bubble_scale;
	vec2 dh = vec2(abs(d.x) < 1e-5 ? 1e-5 : d.x, abs(d.z) < 1e-5 ? 1e-5 : d.z);
	vec2 id = floor(o.xz / cell);
	vec2 dir_sign = sign(dh);
	vec2 t_next = ((id + max(dir_sign, 0.0)) * cell - o.xz) / dh;
	vec2 t_delta = cell / abs(dh);
	float t_in = 0.0;
	vec3 light = vec3(0.0);
	float clear = 1.0;
	for (int i = 0; i < 22 && t_in < len; i++) {
		float t_out = min(min(t_next.x, t_next.y), len);
		vec3 rnd = hash3(vec3(id, 7.0));
		if (rnd.z < bubble_density * 0.55) {
			float spacing = cell * mix(1.6, 5.0, fract(rnd.z * 91.7));
			float speed = bubble_rise_speed * mix(0.7, 1.3, rnd.x) * (1.0 + agitation);
			vec2 axis = (id + 0.25 + 0.5 * rnd.xy) * cell;
			float s = clamp(dot(axis - o.xz, dh) / dot(dh, dh), t_in, t_out);
			float y = o.y + d.y * s;
			float k = round((y - time * speed) / spacing);
			vec3 rk = hash3(vec3(id, k + 31.0));
			float radius = cell * mix(0.035, 0.115, rk.x * rk.x);
			vec3 centre = vec3(axis.x, (k + 0.35 * (rk.y - 0.5)) * spacing + time * speed, axis.y);
			centre.xz += vec2(sin(y * 260.0 + rnd.x * 40.0), cos(y * 220.0 + rnd.y * 40.0)) * cell * 0.10;
			vec3 oc = centre - o;
			float along = dot(oc, d);
			float off = length(oc - d * along);
			// Smaller than a pixel: draw it a pixel wide and proportionally fainter.
			float drawn = max(radius, pixel * 0.7);
			if (off < drawn && along > 0.0 && along < len) {
				float x = off / drawn;
				float cover = (radius * radius) / (drawn * drawn) * (1.0 - smoothstep(0.85, 1.0, x));
				// Beyond 1/ior of its radius an air bubble in liquid reflects totally: a bright ring.
				float ring = smoothstep(0.45, 0.80, x);
				vec3 n = normalize(frame * (d * (along - sqrt(max(drawn * drawn - off * off, 0.0))) - oc));
				vec3 atten = exp(-ext * along) * clear;
				light += atten * blurred_surroundings(to_view * reflect(dir, n), flip) * ring * cover;
				diffuse += clear * cover * (0.10 + 0.35 * ring);
				clear *= 1.0 - cover * (0.15 + 0.65 * ring);
			}
		}
		if (t_next.x < t_next.y) {
			t_in = t_next.x;
			t_next.x += t_delta.x;
			id.x += dir_sign.x;
		} else {
			t_in = t_next.y;
			t_next.y += t_delta.y;
			id.y += dir_sign.y;
		}
	}
	return vec4(light, 1.0 - clear);
}

// Average glow along a stretch of liquid: thin bright filaments in a dim body.
float wisps(vec3 from, vec3 dir, float len) {
	float sum = 0.0;
	for (int i = 0; i < 8; i++) {
		vec3 q = (from + dir * len * (float(i) + 0.5) / 8.0) * 34.0;
		q += 1.6 * vec3(value_noise(q * 0.7 + time * 0.10), value_noise(q * 0.7 + 9.0 - time * 0.13), value_noise(q * 0.7 + 21.0));
		float n = 1.0 - abs(2.0 * value_noise(q - up_local * time * 0.22) - 1.0);
		sum += 0.10 + 2.6 * pow(n, 7.0);
	}
	return sum / 8.0;
}

// Water droplets on cold glass: returns the tilt they give the surface (around, up), z = coverage.
vec3 droplets(vec3 p) {
	vec3 result = vec3(0.0);
	float around = atan(p.z, p.x) * max_radius;
	for (int layer = 0; layer < 2; layer++) {
		float size = layer == 0 ? 0.0042 : 0.0021;
		float columns = floor(TAU * max_radius / size);
		vec2 q = vec2(around / (TAU * max_radius) * columns, p.y / size);
		vec2 id = floor(q);
		vec3 rnd = hash3(vec3(mod(id.x, columns), id.y, 11.0 + float(layer)));
		if (rnd.z > condensation * (layer == 0 ? 0.45 : 0.75)) {
			continue;
		}
		float radius = mix(0.14, 0.34, fract(rnd.z * 53.0));
		vec2 off = fract(q) - mix(vec2(radius), vec2(1.0 - radius), rnd.xy);
		off.y *= off.y > 0.0 ? 0.85 : 1.0;
		float d = length(off) / radius;
		if (d < 1.0) {
			result = vec3(off / radius * smoothstep(1.0, 0.8, d) * 0.75, 1.0);
		}
	}
	return result;
}

// -------------------------------------------------------------------------------------------------

void vertex() {
	local_pos = VERTEX;
	local_cam = (inverse(MODEL_MATRIX) * vec4(CAMERA_POSITION_WORLD, 1.0)).xyz;
}

void fragment() {
	mat4 model_view = VIEW_MATRIX * MODEL_MATRIX;
	float unit = length(MODEL_MATRIX[0].xyz);
	mat3 to_view = mat3(model_view) / unit;
	float flip = sign(PROJECTION_MATRIX[1][1]);
	float pixel = -VERTEX.z * 2.0 / (abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y) / unit;

	vec3 p = local_pos;
	vec3 d = normalize(local_pos - local_cam);
	vec3 normal = shape_normal(p, false);
	if (condensation > 0.01) {
		vec3 drop = droplets(p);
		vec3 around = normalize(vec3(-p.z, 0.0, p.x) + vec3(1e-6, 0.0, 0.0));
		normal = normalize(normal + (around * drop.x + vec3(0.0, drop.y, 0.0)) * (1.0 - abs(normal.y)));
	}
	if (dot(normal, d) > -0.02) {
		normal = normalize(normal - d * (dot(normal, d) + 0.02));
	}

	vec3 through = vec3(1.0);   // light still getting through, front to back
	vec3 light = vec3(0.0);     // light added along the way
	vec3 albedo = vec3(0.0);    // diffuse colour lit by the scene (foam, cloudiness)
	vec3 lit_normal = normal;
	bool finished = false;
	int events = 0;
	int medium = GLASS;

	vec2 s = shape(p);
	if (s.y < 0.0) {
		medium = GAS; // entering through the open mouth
	} else {
		through *= 1.0 - fresnel(-dot(normal, d), 1.0, glass_ior);
		d = refract(d, normal, 1.0 / glass_ior);
		p -= normal * EPS * 2.0;
	}
	vec3 ext_liquid = (liquid_extinction + vec3(turbidity)) * unit;
	vec3 ext_glass = glass_extinction * unit;
	vec3 segment_start = p;

	for (int i = 0; i < MAX_STEPS; i++) {
		s = shape(p);
		if (medium == GLASS) {
			float advance = min(-s.x, s.y);
			if (advance > EPS) {
				p += d * advance;
				through *= exp(-ext_glass * advance);
				continue;
			}
			if (++events > MAX_EVENTS) {
				break;
			}
			if (-s.x <= s.y) {
				// Outer surface.
				vec3 n = shape_normal(p, false);
				if (dot(d, n) <= 0.0) {
					p += d * EPS * 2.0;
					continue;
				}
				vec3 r = refract(d, -n, glass_ior);
				if (dot(r, r) < 0.5) {
					d = reflect(d, n);
					p -= n * EPS * 2.0;
					continue;
				}
				through *= 1.0 - fresnel(dot(r, n), 1.0, glass_ior);
				d = r;
				break;
			}
			// Into the cavity.
			vec3 n = shape_normal(p, true);
			if (dot(d, n) >= 0.0) {
				p += d * EPS * 2.0;
				continue;
			}
			if (p.y > stopper_y) {
				// The stopper is an ordinary opaque mesh, already lit in the screen texture.
				vec3 v = (model_view * vec4(p, 1.0)).xyz;
				light += through * textureLod(screen_tex, to_uv(v, PROJECTION_MATRIX), 0.0).rgb;
				finished = true;
				break;
			}
			float h = height_above(p, 0.0);
			if (h > 0.0 && foam_thickness > 0.0002 && h < foam_top(p)) {
				vec4 detail = foam_detail(p, h, pixel);
				albedo += through * foam_color * detail.w;
				lit_normal = normalize(n + detail.xyz);
				finished = true;
				break;
			}
			medium = h < 0.0 ? LIQUID : GAS;
			float ior = medium == LIQUID ? liquid_ior : 1.0;
			vec3 r = refract(d, n, glass_ior / ior);
			if (dot(r, r) < 0.5) {
				d = reflect(d, n);
				medium = GLASS;
				p += n * EPS * 2.0;
				continue;
			}
			float f = fresnel(medium == GAS ? -dot(r, n) : -dot(d, n), glass_ior, ior);
			light += through * f * blurred_surroundings(to_view * reflect(d, n), flip);
			through *= 1.0 - f;
			d = r;
			p -= n * EPS * 2.0;
			segment_start = p;
			continue;
		}

		// Inside the cavity.
		if (s.x > 0.0) {
			break; // out through the open mouth
		}
		float wall = -s.y;
		float h = height_above(p, s.y);
		bool at_wall = wall < EPS;
		bool at_surface = medium == LIQUID ? h > -EPS * 0.5 : h < (foam_thickness > 0.0002 ? foam_top(p) : EPS * 0.5);
		bool at_stopper = p.y > stopper_y;
		if (!at_wall && !at_surface && !at_stopper) {
			// Far from the surface's fine detail its plane bounds the step; near it, stay careful.
			float clearance = abs(h);
			float to_surface = 0.0;
			if (foam_thickness > 0.0002) {
				if (medium == GAS) {
					// The foam ends at foam_thickness at the latest. Among its lumps, go by the distance to them.
					clearance = h - foam_thickness;
					if (clearance < 0.0015) {
						clearance = max(clearance, h - foam_top(p));
					}
				}
				// Foam has no meniscus, so a ray that moves away from it is free to go.
				float detail = ripple_amplitude + 0.0003;
				float approach = dot(d, surface_plane.xyz) * (medium == GAS ? -1.0 : 1.0);
				to_surface = clearance * 0.6;
				if (surface_bowl < 0.01 && clearance > detail * (approach > 0.0 ? 4.0 : 1.5)) {
					to_surface = approach > 0.0 ? (clearance - detail) / max(approach, 0.02) : 1.0;
				}
			} else {
				float detail = meniscus_height * exp(-wall / CAPILLARY_LENGTH) + ripple_amplitude + 0.0003;
				float slope = max(abs(dot(d, surface_plane.xyz)), 0.08);
				to_surface = clearance > detail * 4.0 && surface_bowl < 0.01 ? (clearance - detail) / slope : clearance * 0.6;
			}
			p += d * max(min(wall, to_surface), EPS);
			continue;
		}
		if (++events > MAX_EVENTS) {
			break;
		}
		if (medium == LIQUID) {
			// Close the stretch of liquid just crossed.
			float len = distance(segment_start, p);
			if (bubble_density > 0.005 && len > 0.001) {
				float glow = 0.0;
				vec4 b = trace_bubbles(segment_start, d, len, ext_liquid, pixel, to_view, flip, glow);
				light += through * b.rgb;
				albedo += through * glow * 0.6;
				through *= 1.0 - b.a;
			}
			vec3 trans = exp(-ext_liquid * len);
			vec3 absorbed = (1.0 - trans) / max(ext_liquid, vec3(1e-3));
			albedo += through * scatter_color * turbidity * unit * absorbed;
			if (emission_strength > 0.0) {
				light += through * emission_color * emission_strength * unit * absorbed * wisps(segment_start, d, len);
			}
			through *= trans;
			segment_start = p;
		}
		if (at_wall) {
			vec3 n = shape_normal(p, true);
			if (dot(d, n) <= 0.0) {
				p += d * EPS * 2.0;
				continue;
			}
			// Gas and liquid are both thinner than glass, so there is no total reflection here.
			d = refract(d, -n, (medium == LIQUID ? liquid_ior : 1.0) / glass_ior);
			medium = GLASS;
			p += n * EPS * 2.0;
			continue;
		}
		if (at_stopper) {
			albedo += through * vec3(0.10, 0.07, 0.045);
			lit_normal = vec3(0.0, -1.0, 0.0);
			finished = true;
			break;
		}
		vec3 n = surface_normal(p);
		if (foam_thickness > 0.0002) {
			bool below = medium == LIQUID;
			vec4 detail = foam_detail(p, below ? 0.0 : foam_thickness, pixel);
			// Light reaches the underside through the foam, so both sides are lit from above.
			albedo += through * foam_color * (below ? 0.55 : foam_top_shade(p)) * detail.w;
			lit_normal = normalize((below ? n : foam_top_normal(p, n)) + detail.xyz);
			finished = true;
			break;
		}
		// Plain liquid surface, crossed from either side.
		vec3 facing = medium == LIQUID ? -n : n;
		if (dot(d, facing) >= 0.0) {
			p += d * EPS * 2.0;
			medium = h > 0.0 ? GAS : LIQUID;
			segment_start = p;
			continue;
		}
		float from_ior = medium == LIQUID ? liquid_ior : 1.0;
		float to_ior = medium == LIQUID ? 1.0 : liquid_ior;
		vec3 r = refract(d, facing, from_ior / to_ior);
		if (dot(r, r) < 0.5) {
			d = reflect(d, facing);
			p += facing * EPS * 3.0;
			segment_start = p;
			continue;
		}
		float f = fresnel(medium == LIQUID ? -dot(r, facing) : -dot(d, facing), from_ior, to_ior);
		light += through * f * blurred_surroundings(to_view * reflect(d, facing), flip);
		through *= 1.0 - f;
		medium = medium == LIQUID ? GAS : LIQUID;
		d = r;
		p -= facing * EPS * 3.0;
		segment_start = p;
	}

	if (!finished && medium != GLASS && foam_thickness > 0.0002 && shape(p).x < 0.0) {
		float h = height_above(p, 0.0);
		if (h > -0.002 && h < foam_thickness + 0.002) {
			// Skimmed along the foam until the steps ran out.
			if (medium == LIQUID) {
				through *= exp(-ext_liquid * distance(segment_start, p));
			}
			albedo += through * foam_color * (medium == LIQUID ? 0.55 : foam_top_shade(p));
			lit_normal = surface_plane.xyz;
			finished = true;
		}
	}

	float alpha = 1.0;
	if (!finished) {
		float bend;
		vec3 behind = background((model_view * vec4(p, 1.0)).xyz, normalize(to_view * d), SCREEN_UV,
			PROJECTION_MATRIX, INV_PROJECTION_MATRIX, bend);
		// Nearly straight through: let the framebuffer show, it also holds other bottles.
		float traced = smoothstep(0.004, 0.016, bend);
		// One alpha cannot tint, so the framebuffer supplies the share all three channels let through and
		// the screen texture the rest.
		float common = min(through.r, min(through.g, through.b)) * (1.0 - traced);
		light += (through - common) * behind;
		alpha = 1.0 - common;
	}

	diffuse_normal = normalize(to_view * lit_normal);
	NORMAL = normalize(to_view * normal);
	ALBEDO = clamp(albedo, vec3(0.0), vec3(1.0));
	EMISSION = light;
	ROUGHNESS = 0.045;
	SPECULAR = 0.5;
	ALPHA = alpha;
}

void light() {
	// Glints on the outer glass (GGX).
	vec3 half_vec = normalize(VIEW + LIGHT);
	float n_l = clamp(dot(NORMAL, LIGHT), 0.0, 1.0);
	float n_v = max(dot(NORMAL, VIEW), 1e-3);
	float n_h = clamp(dot(NORMAL, half_vec), 0.0, 1.0);
	float a = 0.0036; // a little wider than ROUGHNESS^2 so a glint covers more than a pixel
	float a2 = a * a;
	float denom = n_h * n_h * (a2 - 1.0) + 1.0;
	float spread = min(a2 / (PI * denom * denom), 4000.0);
	float visibility = 0.5 / mix(2.0 * n_l * n_v, n_l + n_v, a);
	float f = 0.04 + 0.96 * pow(1.0 - clamp(dot(VIEW, half_vec), 0.0, 1.0), 5.0);
	SPECULAR_LIGHT += LIGHT_COLOR / PI * min(spread * visibility * f * n_l, 40.0) * ATTENUATION;

	// Foam and cloudy liquid are translucent: light wraps around them.
	float wrap = 0.45;
	float diffuse = clamp((dot(diffuse_normal, LIGHT) + wrap) / ((1.0 + wrap) * (1.0 + wrap)), 0.0, 1.0);
	DIFFUSE_LIGHT += LIGHT_COLOR / PI * diffuse * ATTENUATION;
}
