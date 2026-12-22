shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back;
// Reflective sheeting: road signs, tape, reflectors, beaded road paint.

#include "retroreflection.gdshaderinc"

group_uniforms surface;
uniform vec4 albedo : source_color = vec4(1.0);
uniform sampler2D albedo_texture : source_color, hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
/** White where the surface is retroreflective. */
uniform sampler2D retro_mask : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float roughness : hint_range(0.05, 1.0) = 0.35;

group_uniforms retroreflection;
uniform bool retro_enabled = true;
/** cd/lx/m2 for white at 0.2 degrees between lamp and eye. */
uniform float coefficient : hint_range(0.0, 5000.0) = 600.0;
uniform float lobe_width : hint_range(0.001, 0.1, 0.0001) = 0.00375;
/** 1 is physical. Raise it for a chase camera, which sits far from the headlights. */
uniform float viewer_spread : hint_range(1.0, 20.0) = 1.0;
/** Artistic gain on everything retroreflected. 1 is physical. */
uniform float brightness : hint_range(0.0, 4.0) = 1.0;
/** Compresses the return of each lamp towards this radiance and keeps its hue, so a sign close to a lamp does not
	burn out to white. 0 is off and physical. */
uniform float glare_limit : hint_range(0.0, 50.0) = 0.0;
/** Angle between lamp and surface normal at which the return is gone. 90 turns the falloff off. */
uniform float entrance_limit_degrees : hint_range(10.0, 90.0) = 65.5;
uniform float leak_sensitivity : hint_range(0.0, 1.0) = 0.3;

group_uniforms weather;
/** Road grime. Thicker towards the bottom, in patches. The beam crosses it twice. */
uniform float dirt : hint_range(0.0, 1.0) = 0.0;
uniform vec4 dirt_color : source_color = vec4(0.30, 0.25, 0.19, 1.0);
/** Share of the surface under hoar frost, which scatters the beam away. */
uniform float frost : hint_range(0.0, 1.0) = 0.0;
/** 1 is a film of water over the whole surface. */
uniform float wetness : hint_range(0.0, 1.0) = 0.0;
/** Share of the return a full film of water takes away. High where beads are open to the air. */
uniform float water_loss : hint_range(0.0, 1.0) = 0.1;

group_uniforms rainbow;
uniform float dispersion : hint_range(0.0, 2.0) = 0.35;
uniform float dispersion_blur : hint_range(0.003, 0.1) = 0.02;
/** 0 puts a prism edge horizontal, so the rainbow shows when walking past an upright sign. 30 hides it there. */
uniform float prism_rotation_degrees : hint_range(0.0, 60.0) = 0.0;

group_uniforms cells;
/** Size of the surface that UV 0..1 covers, in metres. */
uniform vec2 surface_size = vec2(0.75);
/** Width of one sealed cell in metres. 0 turns the pattern off. */
uniform float cell_size : hint_range(0.0, 0.05) = 0.004;
uniform float seam_width : hint_range(0.0, 0.4) = 0.1;
/** How far the prisms of neighbouring cells are tilted against each other, in radians. */
uniform float cell_tilt : hint_range(0.0, 0.05) = 0.006;

varying vec3 v_tint;
varying float v_retro;
varying vec2 v_tilt;
varying vec3 v_tangent; // light() cannot read TANGENT or BINORMAL
varying vec3 v_binormal;

vec2 cell_hash(vec2 p) {
	vec3 q = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	q += dot(q, q.yzx + 33.33);
	return fract((q.xx + q.yz) * q.zy);
}

float grime_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = p - i;
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(cell_hash(i).x, cell_hash(i + vec2(1.0, 0.0)).x, f.x),
			mix(cell_hash(i + vec2(0.0, 1.0)).x, cell_hash(i + vec2(1.0, 1.0)).x, f.x), f.y);
}

void fragment() {
	vec4 tex = texture(albedo_texture, UV);
	ALBEDO = albedo.rgb * tex.rgb;
	ROUGHNESS = roughness;
	METALLIC = 0.0;
	SPECULAR = 0.5;

	v_tangent = normalize(TANGENT - NORMAL * dot(TANGENT, NORMAL));
	v_binormal = normalize(BINORMAL - NORMAL * dot(BINORMAL, NORMAL));
	v_tint = ALBEDO;
	v_retro = retro_enabled ? brightness * texture(retro_mask, UV).r : 0.0;
	v_tilt = vec2(0.0);

	if (cell_size > 0.0) {
		vec2 p = UV * surface_size / cell_size;
		// Hexagonal cells: the nearer of two rectangular grids of centres.
		const vec2 grid = vec2(1.0, 1.7320508);
		vec2 a = mod(p, grid) - grid * 0.5;
		vec2 b = mod(p - grid * 0.5, grid) - grid * 0.5;
		vec2 local = dot(a, a) < dot(b, b) ? a : b;
		vec2 id = floor((p - local) * 2.0 + 0.5);
		vec2 q = abs(local);
		float edge = 0.5 - max(q.x, dot(q, vec2(0.5, 0.8660254)));

		// Fade to the average once a cell is smaller than about two pixels.
		vec2 dx = dFdx(p);
		vec2 dy = dFdy(p);
		float footprint = sqrt(max(dot(dx, dx), dot(dy, dy)));
		float detail = 1.0 - smoothstep(0.25, 0.6, footprint);
		float half_seam = seam_width * 0.5;
		float inside = smoothstep(half_seam - footprint * 0.5, half_seam + footprint * 0.5 + 0.0001, edge);
		float average = (1.0 - seam_width) * (1.0 - seam_width);
		v_retro *= mix(average, inside, detail);
		ALBEDO *= mix(1.0, mix(0.8, 1.0, inside), detail);
		v_tilt = (cell_hash(id) - 0.5) * 2.0 * cell_tilt * detail;
	}
	if (dirt > 0.0 || frost > 0.0) {
		vec2 q = UV * surface_size + 17.0;
		float noise = 0.5 * grime_noise(q * 9.0) + 0.3 * grime_noise(q * 27.0) + 0.2 * grime_noise(q * 110.0);
		if (dirt > 0.0) {
			// Transmission of the film for one crossing.
			float clear = exp(-0.9 * dirt * (0.25 + 1.5 * noise) * (0.6 + 0.8 * UV.y));
			v_retro *= clear * clear;
			ALBEDO = mix(dirt_color.rgb, ALBEDO, clear);
			ROUGHNESS = mix(0.95, ROUGHNESS, clear);
		}
		if (frost > 0.0) {
			// The noise lies between about 0.2 and 0.8, so 0 is clear and 1 is covered.
			float cover = 1.0 - smoothstep(-0.12, 0.12, noise - mix(0.08, 0.92, frost));
			v_retro *= 1.0 - cover;
			ALBEDO = mix(ALBEDO, vec3(0.75, 0.78, 0.82), 0.65 * cover);
			ROUGHNESS = mix(ROUGHNESS, 0.9, cover);
		}
	}
	if (wetness > 0.0) {
		v_retro *= 1.0 - wetness * water_loss;
		ROUGHNESS = mix(ROUGHNESS, 0.08, 0.8 * wetness);
	}
}

void light() {
	float n_dot_l = dot(NORMAL, LIGHT);
	if (n_dot_l > 0.0) {
		vec3 illuminance = LIGHT_COLOR * ATTENUATION;
		float n_dot_v = max(dot(NORMAL, VIEW), 0.0001);
		DIFFUSE_LIGHT += illuminance * n_dot_l / PI;

		// Plain highlight from the plastic face.
		vec3 h = normalize(LIGHT + VIEW);
		float a = ROUGHNESS * ROUGHNESS;
		float n_dot_h = max(dot(NORMAL, h), 0.0);
		float d = n_dot_h * n_dot_h * (a * a - 1.0) + 1.0;
		float visibility = 0.5 / mix(2.0 * n_dot_l * n_dot_v, n_dot_l + n_dot_v, a);
		float fresnel = 0.04 + 0.96 * pow(1.0 - max(dot(LIGHT, h), 0.0), 5.0);
		SPECULAR_LIGHT += illuminance * SPECULAR_AMOUNT * n_dot_l * fresnel * visibility * a * a / (PI * d * d);

		if (v_retro > 0.0) {
			vec3 l = vec3(dot(LIGHT, v_tangent), dot(LIGHT, v_binormal), n_dot_l);
			vec3 v = vec3(dot(VIEW, v_tangent), dot(VIEW, v_binormal), n_dot_v);
			l = normalize(vec3(l.xy + l.z * v_tilt, l.z));
			v = normalize(vec3(v.xy + v.z * v_tilt, v.z));
			RetroSurface s;
			s.coefficient = coefficient;
			s.lobe_width = lobe_width;
			s.viewer_spread = viewer_spread;
			s.entrance_limit = radians(entrance_limit_degrees);
			s.leak_sensitivity = leak_sensitivity;
			s.prism_rotation = radians(prism_rotation_degrees);
			s.dispersion = dispersion;
			s.dispersion_blur = dispersion_blur;
			vec3 returned = illuminance * SPECULAR_AMOUNT * v_retro * v_tint * retro_light(l, v, s);
			if (glare_limit > 0.0) {
				returned /= 1.0 + max(returned.r, max(returned.g, returned.b)) / glare_limit;
			}
			SPECULAR_LIGHT += returned;
		}
	}
}
