shader_type spatial;
render_mode cull_disabled, depth_draw_opaque;

// Single impostor seen up close: writes exact depth, so it intersects the scene correctly.
#define IMPOSTOR_WRITES_DEPTH
#include "octahedral_impostor.gdshaderinc"
