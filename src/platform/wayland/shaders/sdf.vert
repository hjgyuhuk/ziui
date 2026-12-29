#version 450

layout(location = 0) in vec2 a_unit_pos;
layout(location = 1) in vec4 a_rect;
layout(location = 2) in vec4 a_radii;
layout(location = 3) in vec2 a_params;
layout(location = 4) in vec4 a_fill_col;
layout(location = 5) in vec4 a_border_col;

layout(push_constant) uniform Push {
    vec4 u_screen;  // (1/logical_w, 1/logical_h, half_inv_dpi, 0)
    vec4 u_fs_mode;
} pc;

layout(location = 0) out vec2 v_local_p;
layout(location = 1) out vec2 v_half_size;
layout(location = 2) out vec4 v_radii;
layout(location = 3) out vec3 v_params;
layout(location = 4) out vec4 v_fill_col;
layout(location = 5) out vec4 v_border_col;

void main() {
    vec2 hs = a_rect.zw * 0.5;
    vec2 center = a_rect.xy + hs;
    float pad = a_params.y + 1.0;
    vec2 p = (a_unit_pos - 0.5) * (a_rect.zw + 2.0 * pad);
    vec2 sp = center + p;
    gl_Position = vec4(
        sp.x * pc.u_screen.x * 2.0 - 1.0,
        sp.y * pc.u_screen.y * 2.0 - 1.0,
        0.0,
        1.0
    );
    v_local_p = p;
    v_half_size = hs;
    v_radii = a_radii * 255.0;
    v_params = vec3(a_params.x, a_params.y, max(pc.u_screen.z, 0.25));
    v_fill_col = a_fill_col;
    v_border_col = a_border_col;
}
