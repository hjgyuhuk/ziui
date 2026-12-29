#version 450

layout(location = 0) in vec2 v_local_p;
layout(location = 1) in vec2 v_half_size;
layout(location = 2) in vec4 v_radii;
layout(location = 3) in vec3 v_params;
layout(location = 4) in vec4 v_fill_col;
layout(location = 5) in vec4 v_border_col;

layout(location = 0) out vec4 frag_color;

void main() {
    vec2 p = v_local_p;
    vec2 hs = v_half_size;
    vec2 r_lr = (p.x > 0.0) ? vec2(v_radii.y, v_radii.z) : vec2(v_radii.x, v_radii.w);
    float rad = min((p.y > 0.0) ? r_lr.y : r_lr.x, min(hs.x, hs.y));
    vec2 q = abs(p) - hs + rad;
    float d = min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - rad;

    float border_w = v_params.x;
    float softness = v_params.y;
    float aa = v_params.z;

    float is_soft = step(0.001, softness);
    float edge0 = mix(-aa, -softness * 0.35, is_soft);
    float edge1 = mix(aa, softness, is_soft);
    float outer_a = 1.0 - smoothstep(edge0, edge1, d);
    outer_a = mix(outer_a, outer_a * outer_a, is_soft);

    float has_border = step(0.001, border_w);
    float border_t = has_border * smoothstep(-border_w - aa, -border_w + aa, d);

    float out_a = mix(v_fill_col.a, v_border_col.a, border_t);
    vec3 out_rgb = (out_a > 1e-4)
        ? mix(v_fill_col.rgb * v_fill_col.a, v_border_col.rgb * v_border_col.a, border_t) / out_a
        : v_border_col.rgb;

    frag_color = vec4(out_rgb, out_a * outer_a);
}
