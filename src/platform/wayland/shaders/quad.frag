#version 450

layout(location = 0) in vec2 v_uv;
layout(location = 1) in vec4 v_color;

layout(set = 0, binding = 0) uniform sampler2D u_tex;

layout(push_constant) uniform Push {
    vec4 u_screen;
    vec4 u_fs_mode; // (is_rgba, text_gamma, 0, 0)
} pc;

layout(location = 0) out vec4 frag_color;

void main() {
    vec4 s = texture(u_tex, v_uv);
    float a = step(1e-4, s.r) * pow(max(s.r, 1e-4), pc.u_fs_mode.y);
    vec4 mask = mix(vec4(1.0, 1.0, 1.0, a), s, pc.u_fs_mode.x);
    frag_color = v_color * mask;
}
