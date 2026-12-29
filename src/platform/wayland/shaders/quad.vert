#version 450

layout(location = 0) in vec2 a_pos;
layout(location = 1) in vec2 a_uv;
layout(location = 2) in vec4 a_color;

layout(push_constant) uniform Push {
    vec4 u_screen;  // (1/logical_w, 1/logical_h, half_inv_dpi, 0)
    vec4 u_fs_mode; // (is_rgba, text_gamma, 0, 0)
} pc;

layout(location = 0) out vec2 v_uv;
layout(location = 1) out vec4 v_color;

void main() {
    gl_Position = vec4(
        a_pos.x * pc.u_screen.x * 2.0 - 1.0,
        a_pos.y * pc.u_screen.y * 2.0 - 1.0,
        0.0,
        1.0
    );
    v_uv = a_uv;
    v_color = a_color;
}
