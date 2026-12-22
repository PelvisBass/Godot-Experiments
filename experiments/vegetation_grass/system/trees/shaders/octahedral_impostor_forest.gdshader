shader_type spatial;
render_mode cull_disabled, depth_draw_opaque;

// Impostors in large numbers: no depth write, so hidden trees are rejected before shading.
#include "octahedral_impostor.gdshaderinc"
