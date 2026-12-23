// Cel shading that stays readable under any lights. AnimeMaterial writes the few lines above this include:
// render modes, stencil and the defines ANIME_CUTOUT, ANIME_BLEND or ANIME_OUTLINE.
//
// Three more defines make the extra passes that let eyes and brows show through hair. They are drawn in this order:
//   ANIME_COVER    face skin. Draws nothing, marks where the lids and the brow hide the eyeballs.
//   ANIME_THROUGH  eyes and brows, painted over the hair.
//   ANIME_VEIL     the hair once more, half transparent on top of them.
// And two let the hair throw a drawn shadow on the face, before those:
//   ANIME_FRINGE   hair, moved a little down and away from the sun. Draws nothing, marks the skin it lies in front of.
//   ANIME_SHADED   face skin once more on those marks, with no light reaching it.
//
// The surface has a lit colour and two shadow colours. Every light picks between them with its own angle and cast
// shadow. The results are joined with a screen blend, 1 - (1 - a)(1 - b), so the order of the lights does not matter
// and their sum never passes light_limit. Colours therefore stay as painted instead of burning out.
// Ambient light joins the same blend: AnimeLightMeter measures it, its share is written to EMISSION, and ALBEDO keeps
// what is left for the lights.

uniform sampler2D anime_light : filter_nearest, repeat_disable, hint_default_transparent; // set by AnimeLightMeter, see anime_meter.glsl for what is in it
instance uniform int anime_meter = -1; // the row in it, given out by AnimeLightMeter

group_uniforms base;
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, hint_default_white;
uniform vec4 albedo : source_color = vec4(1.0);
uniform sampler2D alpha_tex : filter_linear_mipmap_anisotropic, hint_default_white;
uniform float alpha_cutoff : hint_range(0.0, 1.0) = 0.5;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic;
uniform float normal_strength : hint_range(0.0, 2.0) = 1.0;
uniform vec2 uv_scale = vec2(1.0);
uniform vec2 uv_offset = vec2(0.0);
/** Multiplies the colour with the one painted on the mesh. */
uniform bool vertex_colors = false;

group_uniforms shadow;
/** Colour the first shadow multiplies the surface with. */
uniform vec3 shade_color : source_color = vec3(0.80, 0.72, 0.82);
/** How far around the shape the light reaches. 0.5 is the point where it just grazes the surface. */
uniform float shade_border : hint_range(0.0, 1.0) = 0.5;
/** 0 is a hard cel edge, 1 is soft like a painting. */
uniform float shade_blur : hint_range(0.0, 1.0) = 0.06;
/** How much of the normal map the edge follows. */
uniform float shade_normals : hint_range(0.0, 1.0) = 1.0;
/** How much shadows cast by other things count. */
uniform float shade_receive : hint_range(0.0, 1.0) = 1.0;
/** The second shadow lies inside the first and multiplies on top of it. */
uniform vec3 deep_color : source_color = vec3(0.80, 0.76, 0.92);
uniform float deep_strength : hint_range(0.0, 1.0) = 1.0;
uniform float deep_border : hint_range(0.0, 1.0) = 0.25;
uniform float deep_blur : hint_range(0.0, 1.0) = 0.10;
uniform float deep_normals : hint_range(0.0, 1.0) = 1.0;
uniform float deep_receive : hint_range(0.0, 1.0) = 0.5;
/** Tints a narrow band along the edge of the first shadow, like light bleeding through skin. */
uniform vec3 edge_color : source_color = vec3(1.0, 0.72, 0.72);
uniform float edge_width : hint_range(0.0, 0.5) = 0.06;
/** Dark parts fall into shadow earlier. */
uniform sampler2D occlusion_tex : filter_linear_mipmap_anisotropic, hint_default_white;
uniform float occlusion_strength : hint_range(0.0, 1.0) = 1.0;

group_uniforms light;
/** The brightest the surface can get, whatever shines on it. 1 is the painted colour. */
uniform float light_limit : hint_range(0.1, 4.0) = 1.0;
/** Light that is always there, so that nothing turns black. */
uniform float light_minimum : hint_range(0.0, 1.0) = 0.05;
/** Takes the colour out of the light. 1 keeps the painted hues under coloured lamps. */
uniform float light_greyness : hint_range(0.0, 1.0) = 0.3;
/** How bright the side away from the sun stays, on top of the shadow colour. */
uniform float sun_wrap : hint_range(0.0, 1.0) = 0.85;
/** The same for lamps. */
uniform float lamp_wrap : hint_range(0.0, 1.0) = 0.15;
/** How much of the scene's ambient light the surface takes. */
uniform float ambient_strength : hint_range(0.0, 2.0) = 1.0;
/** 1 lights the whole surface with the same ambient light, 0 lets it model the shape. */
uniform float ambient_flatness : hint_range(0.0, 1.0) = 1.0;
/** Lets ambient light that comes from one side draw the cel shadow, as baked lamps and windows do. */
uniform float ambient_shade : hint_range(0.0, 1.0) = 1.0;

group_uniforms rim;
/** Light that catches the edge of the shape when it comes from behind or the side. */
uniform vec3 rim_color : source_color = vec3(1.0, 0.95, 0.88);
uniform float rim_strength : hint_range(0.0, 2.0) = 0.0;
uniform float rim_width : hint_range(0.0, 1.0) = 0.30;
uniform float rim_blur : hint_range(0.0, 1.0) = 0.12;
uniform sampler2D rim_tex : filter_linear_mipmap_anisotropic, hint_default_white;

/** On hair: keeps this light to the outside of the head instead of every strand. Needs AnimeFace. */
uniform float rim_round : hint_range(0.0, 1.0) = 0.0;

group_uniforms gloss;
/** A clean-edged highlight that every lamp throws, for leather, metal and lacquer. */
uniform vec3 gloss_color : source_color = vec3(1.0);
uniform float gloss_strength : hint_range(0.0, 2.0) = 0.0;
uniform float gloss_size : hint_range(0.0, 1.0) = 0.25;
uniform float gloss_blur : hint_range(0.0, 1.0) = 0.1;
/** Red says where it shines. */
uniform sampler2D gloss_tex : filter_linear_mipmap_anisotropic, hint_default_white;

group_uniforms matcap;
/** A picture of a ball that is laid over the shape as the camera sees it, for metal, satin or glassy eyes. It is lit
 * like the surface. */
uniform sampler2D matcap_tex : source_color, filter_linear, repeat_disable, hint_default_black;
uniform vec3 matcap_color : source_color = vec3(1.0);
uniform float matcap_strength : hint_range(0.0, 1.0) = 0.0;
/** Off adds the picture, on multiplies with it. */
uniform bool matcap_multiply = false;
/** Red says where it lies. */
uniform sampler2D matcap_mask : filter_linear_mipmap_anisotropic, hint_default_white;

group_uniforms shine;
/** A painted highlight, for hair: white where it shines. It is lit like the surface and slides a little with the view. */
uniform vec3 shine_color : source_color = vec3(1.0);
uniform float shine_strength : hint_range(0.0, 1.0) = 0.0;
uniform float shine_slide : hint_range(0.0, 0.2) = 0.04;
uniform sampler2D shine_tex : filter_linear_mipmap_anisotropic, hint_default_black;

group_uniforms face;
/** Lights a face as if it were a smooth ball, so that nose and cheeks throw no ragged shadows. Needs AnimeFace. */
uniform float face_round : hint_range(0.0, 1.0) = 0.0;
instance uniform vec3 face_center = vec3(0.0); // world space, written by AnimeFace
instance uniform vec3 face_up = vec3(0.0, 1.0, 0.0);
instance uniform vec3 face_front = vec3(0.0); // zero as long as there is no AnimeFace
instance uniform vec3 face_sun = vec3(0.0);   // towards the sun, zero if there is none
instance uniform vec4 face_lamp_1 = vec4(0.0); // where the nearest lamps are, w is 1 if there is one
instance uniform vec4 face_lamp_2 = vec4(0.0);
instance uniform vec4 face_lamp_3 = vec4(0.0);
instance uniform vec4 face_lamp_4 = vec4(0.0);
instance uniform vec4 face_lamp_5 = vec4(0.0);
instance uniform vec4 face_lamp_6 = vec4(0.0);
/** Painted shape of the shadow on a face for light from every side. Red is for light from the character's left, green
 * for light from the right: the brighter, the longer a spot stays lit as the light moves back. Blue 1 keeps the
 * ordinary shading, for ears and neck. AnimeFaceMap makes such a map from drawings. Needs AnimeFace. */
uniform sampler2D face_shadow_tex : filter_linear_mipmap, hint_default_transparent;
uniform float face_shadow_strength : hint_range(0.0, 1.0) = 1.0;
/** Angle between the front of the face and the light at which spots with the value 0 fall into shadow, in degrees. */
uniform float face_shadow_from : hint_range(0.0, 180.0) = 0.0;
/** The same for the value 1. */
uniform float face_shadow_to : hint_range(0.0, 180.0) = 180.0;
/** For maps that only hold light from the character's left, in red. The other side is read mirrored. */
uniform bool face_shadow_mirrored = false;

group_uniforms glow;
/** Light of the surface's own, on top of the brightness limit. For screens, lamps, eyes in the dark. */
uniform vec3 glow_color : source_color = vec3(0.0);
uniform float glow_strength : hint_range(0.0, 16.0) = 1.0;
uniform sampler2D glow_tex : source_color, filter_linear_mipmap_anisotropic, hint_default_white;

group_uniforms fade;
/** The surface dissolves when the camera comes closer than this, in metres. Needs `can_fade`. */
uniform float fade_near : hint_range(0.0, 5.0) = 0.0;
instance uniform float fade_out : hint_range(0.0, 1.0) = 0.0; // 1 is gone, see AnimeMaterial.fade()
group_uniforms;

#ifdef ANIME_OUTLINE
group_uniforms outline;
/** Multiplies the surface colour. */
uniform vec3 outline_color : source_color = vec3(0.45, 0.38, 0.42);
uniform float outline_width = 0.0015;     // metres
uniform float outline_max_pixels = 2.5;   // keeps lines fine in a close-up, as if drawn with one pen
/** Red scales the width. */
uniform sampler2D outline_tex : filter_linear_mipmap, hint_default_white;
#endif

#ifdef ANIME_FRINGE
uniform float fringe_shadow = 0.012;
#endif
// Phones pay a lot for reading the depth, so the shadow of the fringe, which is always on, does without it there.
#if defined(ANIME_FRINGE) && CURRENT_RENDERER != RENDERER_MOBILE
#define ANIME_FRINGE_REACH
#endif
#if defined(ANIME_THROUGH) || defined(ANIME_FRINGE_REACH)
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;
const float THROUGH_REACH = 0.15; // metres of hair and air that eyes show through and the shadow of the fringe falls
#endif
#ifdef ANIME_THROUGH
uniform sampler2D through_tex : filter_linear_mipmap, hint_default_white;
#endif
#ifdef ANIME_VEIL
uniform float through_strength : hint_range(0.0, 1.0) = 0.6;
#endif

varying float v_rim_mask;
varying float v_gloss_mask;
varying vec3 v_face_map;   // lit from the left, lit from the right, how much the map counts
varying vec3 v_point;
varying vec3 v_face_front; // view space
varying vec3 v_face_left;
varying vec3 v_normal;    // without the normal map, view space
varying vec3 v_occlusion;

float band(float value, float border, float blur) {
	float width = max(blur, 0.004);
	return clamp((value - border) / width + 0.5, 0.0, 1.0);
}

void vertex() {
	UV = UV * uv_scale + uv_offset;
#ifdef ANIME_FRINGE
	vec3 left = cross(face_up, face_front);
	vec3 shift = (-face_up - left * dot(face_sun, left)) * fringe_shadow;
	VERTEX += inverse(mat3(MODEL_MATRIX)) * shift;
#endif
#ifdef ANIME_OUTLINE
	// An orthographic view has the same scale at every distance. The matrix may be upside down, hence abs().
	float away = PROJECTION_MATRIX[3][3] > 0.5 ? 1.0 : max(-(MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).z, 0.001);
	float pixel = 2.0 * away / (abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y);
	float width = min(outline_width, outline_max_pixels * max(VIEWPORT_SIZE.y / 1080.0, 1.0) * pixel) * textureLod(outline_tex, UV, 0.0).r;
	vec3 outwards = normalize(NORMAL);
	if (abs(CUSTOM0.w - 7.25) < 0.01) { // from AnimeOutlineMesh: the direction without hard edges
		outwards = normalize(TANGENT * CUSTOM0.x + BINORMAL * CUSTOM0.y + NORMAL * CUSTOM0.z);
	}
	VERTEX += outwards * (IN_SHADOW_PASS ? 0.0 : width);
#endif
}

vec3 grey_down(vec3 color) {
	return mix(color, vec3(dot(color, vec3(0.299, 0.587, 0.114))), light_greyness);
}

// Dims a colour that is too bright without shifting its hue.
vec3 fit(vec3 color) {
	return color / max(1.0, max(color.r, max(color.g, color.b)));
}

// Ambient light arriving at a surface that faces `world`.
vec3 ambient_from(vec3 world) {
	vec3 share = world * world;
	return texelFetch(anime_light, ivec2(world.x > 0.0 ? 1 : 2, anime_meter), 0).rgb * share.x
			+ texelFetch(anime_light, ivec2(world.y > 0.0 ? 3 : 4, anime_meter), 0).rgb * share.y
			+ texelFetch(anime_light, ivec2(world.z > 0.0 ? 5 : 6, anime_meter), 0).rgb * share.z;
}

#ifndef ANIME_OUTLINE
// How much a painted face is turned to the light, on the same scale as the ordinary shading: 0.5 is the edge of the
// shadow. Only the direction around the head counts. Straight above counts as light from the front.
// Light that passes over the head from front to back belongs to no side. Then the whole face turns dark evenly, and
// `soft` widens the edge so that this takes its time.
// `rest` is for lamps: up to this many degrees behind the head, the edge waits in the middle of the face, so that two
// lamps on opposite sides still meet there.
float face_facing(vec3 light, float rest, out float soft) {
	vec2 around = vec2(dot(light, v_face_left), dot(light, v_face_front));
	float flatness = length(around);
	float unsided = (1.0 - smoothstep(0.0, 0.5, abs(around.x))) * (1.0 - smoothstep(0.7, 1.0, flatness));
	float angle = degrees(acos(clamp(around.y / max(flatness, 0.001), -1.0, 1.0)));
	float hold = rest > 0.0 ? 87.0 : 90.0; // a little before the middle, or a hairline would stay between two lamps
	angle = min(angle, hold + max(angle - 90.0 - rest, 0.0) * (180.0 - hold) / (90.0 - rest));
	angle *= min(asin(min(flatness, 1.0)) / 0.96, 1.0); // counts in full from 55 degrees off the vertical
	float lit_until = mix(v_face_map.g, v_face_map.r, smoothstep(-0.05, 0.05, around.x));
	soft = unsided * 0.8;
	return 0.5 + (mix(mix(face_shadow_from, face_shadow_to, lit_until), 90.0, unsided) - angle) / 180.0;
}

// The direction of a lamp as seen from the middle of the head. From the skin itself, a lamp close beside the head would
// seem to stand behind the middle of the face. `light` comes from the engine, which does not say where the lamp is, so
// it is looked up among those AnimeFace has noted.
vec3 from_head(vec3 light, mat4 to_view) {
	vec4 lamps[6] = vec4[6](face_lamp_1, face_lamp_2, face_lamp_3, face_lamp_4, face_lamp_5, face_lamp_6);
	vec3 center = (to_view * vec4(face_center, 1.0)).xyz;
	float best = 0.995; // some room for lamps that move
	vec3 found = light;
	for (int i = 0; i < 6; i++) {
		if (lamps[i].w > 0.5) {
			vec3 lamp = (to_view * vec4(lamps[i].xyz, 1.0)).xyz;
			float match = dot(normalize(lamp - v_point), light);
			if (match > best) {
				best = match;
				found = normalize(lamp - center);
			}
		}
	}
	return found;
}

// The colour the cel shadow gives to light from one direction, and in alpha how lit the spot is. `plain` and `bumped`
// say how much the surface faces the light, which comes from `light` in view space, without and with the normal map. `cast` is 0 in a cast shadow.
vec4 cel_shade(vec3 light, float plain, float bumped, float cast, float rest) {
	float facing = mix(plain, bumped, shade_normals) * 0.5 + 0.5;
	float facing_deep = mix(plain, bumped, deep_normals) * 0.5 + 0.5;
	float blur = shade_blur;
	float blur_deep = deep_blur;
	if (v_face_map.b > 0.0) {
		float soft;
		float painted = face_facing(light, rest, soft);
#ifndef ANIME_SHADED
		blur = max(blur, soft * v_face_map.b);
		blur_deep = max(blur_deep, soft * v_face_map.b);
#endif
		facing = mix(facing, painted, v_face_map.b);
		facing_deep = mix(facing_deep, painted, v_face_map.b);
	}
	facing *= v_occlusion.r;
	facing_deep *= v_occlusion.g;
#ifdef ANIME_SHADED
	facing = min(facing, shade_border - edge_width - max(shade_blur, 0.004)); // just inside the first shadow
#endif

	// Each step is worked out in full light and in full cast shadow, then blended by the shadow map. Putting the
	// shadow map through the hard step instead would cut its soft edge into stairs.
	vec3 open = vec3(band(facing, shade_border, blur), band(facing, shade_border - edge_width, blur),
			band(facing_deep, deep_border, blur_deep));
	float kept = 1.0 - shade_receive;
	vec3 covered = vec3(band(facing * kept, shade_border, blur), band(facing * kept, shade_border - edge_width, blur),
			band(facing_deep * (1.0 - deep_receive), deep_border, blur_deep));
	vec3 steps = mix(covered, open, cast);

	vec3 shade = shade_color * mix(vec3(1.0), deep_color, deep_strength * (1.0 - steps.z));
	vec3 tint = mix(shade, vec3(1.0), steps.x);
	tint = mix(tint, tint * edge_color, clamp(steps.y - steps.x, 0.0, 1.0));
	return vec4(tint, steps.x);
}
#endif

#ifdef ANIME_THROUGH
// 1 where an eye or brow may show through the hair in front of it: on the side of the head that faces the camera, and
// only a little way behind that hair, so not through somebody else's.
float shows_through(vec3 vertex, vec3 view, vec3 center, vec2 screen, mat4 to_view) {
	vec4 hair = to_view * vec4(screen * 2.0 - 1.0, textureLod(depth_texture, screen, 0.0).r, 1.0);
	float gap = hair.z / hair.w - vertex.z;
	float near = gap < 0.001 ? 0.0 : smoothstep(THROUGH_REACH, THROUGH_REACH * 0.7, gap); // 0: already in plain view
	return near * (dot(face_front, face_front) > 0.5 ? smoothstep(0.0, 0.3, dot(normalize(vertex - center), view)) : 1.0);
}
#endif

#ifdef ANIME_FADE
// Leaves out a growing share of the pixels in a fine even pattern, so that the surface stays in the opaque pass.
bool faded(vec3 vertex, vec2 pixel) {
	float gone = max(fade_out, fade_near > 0.0 ? 1.0 - smoothstep(fade_near * 0.4, fade_near, length(vertex)) : 0.0);
	return gone > 0.0 && fract(52.9829189 * fract(dot(floor(pixel), vec2(0.06711056, 0.00583715)))) < gone * 1.001;
}
#endif

void fragment() {
#ifdef ANIME_FADE
	if (faded(IN_SHADOW_PASS ? vec3(1e6) : VERTEX, FRAGCOORD.xy)) {
		discard;
	}
#endif
#ifdef ANIME_FRINGE_REACH
	vec4 skin = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, textureLod(depth_texture, SCREEN_UV, 0.0).r, 1.0);
	if (VERTEX.z - skin.z / skin.w > THROUGH_REACH) {
		discard; // somebody else's face further back
	}
#endif
	vec4 base = texture(albedo_tex, UV) * albedo;
	if (vertex_colors) {
		base *= COLOR;
	}
	ALBEDO = base.rgb;
#if defined(ANIME_CUTOUT) || defined(ANIME_BLEND)
	ALPHA = base.a * texture(alpha_tex, UV).r;
#endif
#ifdef ANIME_CUTOUT
#if defined(ANIME_COVER) || defined(ANIME_THROUGH) || defined(ANIME_VEIL) || defined(ANIME_FRINGE) || defined(ANIME_SHADED)
	if (ALPHA < alpha_cutoff) {
		discard;
	}
	ALPHA = 1.0;
#else
	ALPHA_SCISSOR_THRESHOLD = alpha_cutoff;
#endif
#endif
#if defined(ANIME_COVER) || defined(ANIME_FRINGE)
	ALPHA = 0.0;
#endif
#if defined(ANIME_SHADED) && !defined(ANIME_CUTOUT)
	ALPHA = 1.0;
#endif
#ifdef ANIME_THROUGH
	float through = shows_through(VERTEX, VIEW, (VIEW_MATRIX * vec4(face_center, 1.0)).xyz, SCREEN_UV, INV_PROJECTION_MATRIX);
#ifdef ANIME_BLEND
	ALPHA *= through * texture(through_tex, UV).r;
#else
	ALPHA = through * texture(through_tex, UV).r;
#endif
#endif
#ifdef ANIME_VEIL
	ALPHA = 1.0 - through_strength;
#endif
#ifdef ANIME_OUTLINE
	if (textureLod(outline_tex, UV, 0.0).r < 0.02) {
		discard;
	}
	base.rgb *= outline_color;
#else
	v_face_map = vec3(0.0);
	v_point = VERTEX;
	v_face_front = (VIEW_MATRIX * vec4(face_front, 0.0)).xyz;
	v_face_left = (VIEW_MATRIX * vec4(cross(face_up, face_front), 0.0)).xyz;
	if (dot(face_front, face_front) > 0.5) {
		vec4 map = texture(face_shadow_tex, UV);
		if (face_shadow_mirrored) {
			map.gb = vec2(texture(face_shadow_tex, vec2(1.0 - UV.x, UV.y)).r, 0.0);
		}
		v_face_map = vec3(map.rg, (1.0 - map.b) * map.a * face_shadow_strength);
	}
	if (face_round > 0.0) {
		vec3 up = normalize((VIEW_MATRIX * vec4(face_up, 0.0)).xyz);
		vec3 ball = VERTEX - (VIEW_MATRIX * vec4(face_center, 1.0)).xyz;
		ball -= up * dot(ball, up) * 0.65; // mostly left and right: the edge of the shadow runs down the face
		NORMAL = normalize(mix(NORMAL, normalize(ball), face_round));
	}
#endif
	v_normal = NORMAL;
#ifndef ANIME_OUTLINE
	if (shine_strength > 0.0) {
		float lift = dot(VIEW, (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
		float shine = texture(shine_tex, UV + vec2(0.0, lift * shine_slide)).r;
		base.rgb = mix(base.rgb, shine_color, shine * shine_strength * smoothstep(0.1, 0.7, dot(NORMAL, VIEW)));
	}
#endif
	v_rim_mask = texture(rim_tex, UV).r;
#ifndef ANIME_OUTLINE
	v_gloss_mask = texture(gloss_tex, UV).r;
	if (rim_strength > 0.0) {
		// Where the shape turns away within a pixel or two, on thin strands, the light would break into dashes.
		v_rim_mask *= 1.0 - smoothstep(0.06, 0.2, fwidth(dot(NORMAL, VIEW)));
		if (rim_round > 0.0 && dot(face_front, face_front) > 0.5) {
			vec3 up = normalize((VIEW_MATRIX * vec4(face_up, 0.0)).xyz);
			vec3 ball = VERTEX - (VIEW_MATRIX * vec4(face_center, 1.0)).xyz;
			ball -= up * min(dot(ball, up), 0.0); // a ball above, a column below, for long hair
			v_rim_mask *= mix(1.0, smoothstep(0.6, 0.3, dot(normalize(ball), VIEW)), rim_round);
		}
	}
#endif
	NORMAL_MAP = texture(normal_tex, UV).rgb;
	NORMAL_MAP_DEPTH = normal_strength;
	v_occlusion = mix(vec3(1.0), texture(occlusion_tex, UV).rgb, occlusion_strength);
#ifndef ANIME_OUTLINE
	if (matcap_strength > 0.0) {
		vec3 across = normalize(vec3(VIEW.z, 0.0, -VIEW.x));
		vec2 spot = vec2(dot(across, NORMAL), -dot(cross(VIEW, across), NORMAL)) * 0.495 + 0.5;
		vec3 ball_color = texture(matcap_tex, spot).rgb * matcap_color;
		float much = matcap_strength * texture(matcap_mask, UV).r;
		base.rgb = matcap_multiply ? base.rgb * mix(vec3(1.0), ball_color, much) : min(base.rgb + ball_color * much, vec3(1.0));
	}
#endif
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	METALLIC = 0.0;
	vec3 ambient = vec3(0.0);
	bool known = anime_meter >= 0 && texelFetch(anime_light, ivec2(1, max(anime_meter, 0)), 0).w > 0.5;
	if (known) {
		vec3 world = (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz;
		vec3 average = texelFetch(anime_light, ivec2(7, anime_meter), 0).rgb;
		ambient = mix(ambient_from(world), average, ambient_flatness);
#ifndef ANIME_OUTLINE
		vec4 source = texelFetch(anime_light, ivec2(8, anime_meter), 0);
		float one_sided = smoothstep(0.55, 1.1, source.w) * ambient_shade;
		if (one_sided > 0.0) {
			float facing = dot(world, source.xyz);
			vec4 cel = cel_shade((VIEW_MATRIX * vec4(source.xyz, 0.0)).xyz, facing, facing, 1.0, 0.0);
			ambient = mix(ambient, mix(average, ambient_from(source.xyz), cel.a) * cel.rgb, one_sided);
		}
#endif
	}
	ambient = max(fit(grey_down(ambient) * ambient_strength / light_limit), vec3(light_minimum));
#ifdef ANIME_SHADED
	ambient *= shade_color; // so that the fringe also shades a face that no lamp reaches
#endif
	ALBEDO = base.rgb * (1.0 - ambient);
	EMISSION = base.rgb * ambient * light_limit;
#ifndef ANIME_OUTLINE
	EMISSION += glow_color * glow_strength * texture(glow_tex, UV).rgb;
#endif
	AO = known ? 0.0 : ambient_strength; // without a reading the engine adds its own, which cannot be limited
}

void light() {
	vec3 color = grey_down(LIGHT_COLOR / PI);
	// A lamp's ATTENUATION is its reach and its cast shadow in one. The sun's is only the shadow.
	float cast = LIGHT_IS_DIRECTIONAL ? smoothstep(0.1, 0.9, ATTENUATION) : 1.0;
	float reach = LIGHT_IS_DIRECTIONAL ? 1.0 : ATTENUATION;

#ifdef ANIME_OUTLINE
	vec3 flat_add = fit(color * reach * mix(LIGHT_IS_DIRECTIONAL ? sun_wrap : lamp_wrap, 1.0, 0.6) / light_limit);
	vec3 flat_sum = DIFFUSE_LIGHT / light_limit;
	DIFFUSE_LIGHT = (flat_sum + flat_add - flat_sum * flat_add) * light_limit;
#else
	float plain = dot(v_normal, LIGHT);
	float bumped = dot(NORMAL, LIGHT);
	bool painted = v_face_map.b > 0.0 && !LIGHT_IS_DIRECTIONAL;
	vec4 cel = cel_shade(painted ? from_head(LIGHT, VIEW_MATRIX) : LIGHT, plain, bumped, cast, painted ? 20.0 : 0.0);
	float away = mix(LIGHT_IS_DIRECTIONAL ? sun_wrap : lamp_wrap, 1.0, cel.a);

	vec3 add = fit(color * reach * away / light_limit) * cel.rgb;
	vec3 sum = DIFFUSE_LIGHT / light_limit;
	DIFFUSE_LIGHT = (sum + add - sum * add) * light_limit;

#ifndef ANIME_SHADED
	if (gloss_strength > 0.0) {
		float mirror = dot(NORMAL, normalize(LIGHT + VIEW));
		float border = cos(gloss_size * 0.8);
		float spot = clamp((mirror - border) / max(gloss_blur * (1.0 - border), 0.0005) + 0.5, 0.0, 1.0);
		SPECULAR_LIGHT += fit(color * reach) * gloss_color * spot * cast * cel.a * gloss_strength * v_gloss_mask;
	}
	if (rim_strength > 0.0) {
		float edge = 1.0 - clamp(dot(v_normal, VIEW), 0.0, 1.0);
		float side = smoothstep(-0.35, 0.25, plain) * smoothstep(0.5, -0.3, dot(LIGHT, VIEW));
		SPECULAR_LIGHT += fit(color * reach) * rim_color * band(edge, 1.0 - rim_width, rim_blur) * side * cast * rim_strength * v_rim_mask;
	}
#endif
#endif
}
