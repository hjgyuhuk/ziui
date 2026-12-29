const std = @import("std");
const sokol = @import("sokol");
const sg = sokol.gfx;
const font_atlas = @import("font_atlas.zig");

pub const max_quads: usize = 16000; // Within u16 index limit (16384 * 4 = 65536 vertices)
pub const max_vertices: usize = max_quads * 4;
pub const max_indices: usize = max_quads * 6;
pub const max_sdf_rects: usize = 4096;
pub const max_batches: usize = 1024;
pub const max_scissor_depth: usize = 16;

/// Compact 20-byte vertex: pos (8B) + uv (8B) + RGBA8 normalized (4B).
/// Solid colored primitives sample the reserved 2x2 white block at `font_atlas.white_uv` (branchless FS).
pub const Vertex2D = extern struct {
    x: f32,
    y: f32,
    u: f32,
    v: f32,
    rgba: u32,
};

/// Compact 36-byte per-instance SDF rounded rectangle (fill + anti-aliased stroke + optional soft shadow).
pub const SdfRect = extern struct {
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    radii: [4]u8, // (tl, tr, br, bl) logical pixels 0..255
    border_w: f32,
    softness: f32,
    fill_rgba: u32,
    border_rgba: u32,
};

const VsParams = extern struct {
    inv_w: f32,
    inv_h: f32,
    half_inv_dpi: f32 = 0.5,
    pad1: f32 = 0.0,
};

const FsParams = extern struct {
    rgba_mode: f32 = 0.0, // 0.0 = R8 font mask, 1.0 = RGBA8 texture
    text_gamma: f32 = 1.08, // Gamma contrast compensation for R8 glyph alpha
    pad1: f32 = 0.0,
    pad2: f32 = 0.0,
};

pub const ScissorRect = struct {
    x: i32 = 0,
    y: i32 = 0,
    w: i32 = 0,
    h: i32 = 0,

    pub fn eql(a: ScissorRect, b: ScissorRect) bool {
        return a.x == b.x and a.y == b.y and a.w == b.w and a.h == b.h;
    }

    pub fn intersect(a: ScissorRect, b: ScissorRect) ScissorRect {
        const x0 = @max(a.x, b.x);
        const y0 = @max(a.y, b.y);
        const x1 = @min(a.x + a.w, b.x + b.w);
        const y1 = @min(a.y + a.h, b.y + b.h);
        return .{
            .x = x0,
            .y = y0,
            .w = @max(0, x1 - x0),
            .h = @max(0, y1 - y0),
        };
    }
};

pub const BatchKind = enum(u8) {
    quad = 0,
    sdf_rect = 1,
};

pub const DrawBatch = struct {
    first_quad: u32 = 0,
    quad_count: u32 = 0,
    scissor: ScissorRect = .{},
    view: sg.View = .{}, // id == 0 means default R8 font atlas
    sampler: sg.Sampler = .{},
    is_rgba: bool = false,
    kind: BatchKind = .quad,
};

pub fn packRgba(r: f32, g: f32, b: f32, a: f32) u32 {
    const rb: u32 = @intFromFloat(@round(std.math.clamp(r, 0.0, 1.0) * 255.0));
    const gb: u32 = @intFromFloat(@round(std.math.clamp(g, 0.0, 1.0) * 255.0));
    const bb: u32 = @intFromFloat(@round(std.math.clamp(b, 0.0, 1.0) * 255.0));
    const ab: u32 = @intFromFloat(@round(std.math.clamp(a, 0.0, 1.0) * 255.0));
    return rb | (gb << 8) | (bb << 16) | (ab << 24);
}

const msl_vs =
    \\#include <metal_stdlib>
    \\using namespace metal;
    \\struct VsIn {
    \\    float2 pos [[attribute(0)]];
    \\    float2 uv [[attribute(1)]];
    \\    float4 color [[attribute(2)]];
    \\};
    \\struct VsOut {
    \\    float4 pos [[position]];
    \\    float2 uv;
    \\    float4 color;
    \\};
    \\struct VsParams {
    \\    float4 screen;
    \\};
    \\vertex VsOut vs_main(VsIn in [[stage_in]], constant VsParams& u [[buffer(0)]]) {
    \\    VsOut out;
    \\    out.pos = float4(in.pos.x * u.screen.x * 2.0 - 1.0, 1.0 - in.pos.y * u.screen.y * 2.0, 0.0, 1.0);
    \\    out.uv = in.uv;
    \\    out.color = in.color;
    \\    return out;
    \\}
;

const msl_fs =
    \\#include <metal_stdlib>
    \\using namespace metal;
    \\struct FsIn {
    \\    float2 uv;
    \\    float4 color;
    \\};
    \\struct FsParams {
    \\    float4 mode;
    \\};
    \\fragment float4 fs_main(FsIn in [[stage_in]], constant FsParams& u [[buffer(0)]], texture2d<float> tex [[texture(0)]], sampler smp [[sampler(0)]]) {
    \\    float4 s = tex.sample(smp, in.uv);
    \\    float a = step(1e-4, s.r) * pow(max(s.r, 1e-4), u.mode.y);
    \\    float4 mask = mix(float4(1.0, 1.0, 1.0, a), s, u.mode.x);
    \\    return in.color * mask;
    \\}
;

const glsl_vs =
    \\#version 330 core
    \\layout(location=0) in vec2 a_pos;
    \\layout(location=1) in vec2 a_uv;
    \\layout(location=2) in vec4 a_color;
    \\uniform vec4 u_screen;
    \\out vec2 v_uv;
    \\out vec4 v_color;
    \\void main() {
    \\    gl_Position = vec4(a_pos.x * u_screen.x * 2.0 - 1.0, 1.0 - a_pos.y * u_screen.y * 2.0, 0.0, 1.0);
    \\    v_uv = a_uv;
    \\    v_color = a_color;
    \\}
;

const glsl_fs =
    \\#version 330 core
    \\in vec2 v_uv;
    \\in vec4 v_color;
    \\uniform vec4 u_fs_mode;
    \\uniform sampler2D u_font_tex;
    \\out vec4 frag_color;
    \\void main() {
    \\    vec4 s = texture(u_font_tex, v_uv);
    \\    float a = step(1e-4, s.r) * pow(max(s.r, 1e-4), u_fs_mode.y);
    \\    vec4 mask = mix(vec4(1.0, 1.0, 1.0, a), s, u_fs_mode.x);
    \\    frag_color = v_color * mask;
    \\}
;

const hlsl_vs =
    \\cbuffer VsParams : register(b0) { float4 u_screen; };
    \\struct VsIn {
    \\    float2 pos : POS;
    \\    float2 uv : TEXCOORD;
    \\    float4 color : COLOR;
    \\};
    \\struct VsOut {
    \\    float4 pos : SV_Position;
    \\    float2 uv : TEXCOORD0;
    \\    float4 color : COLOR0;
    \\};
    \\VsOut vs_main(VsIn inp) {
    \\    VsOut outp;
    \\    outp.pos = float4(inp.pos.x * u_screen.x * 2.0 - 1.0, 1.0 - inp.pos.y * u_screen.y * 2.0, 0.0, 1.0);
    \\    outp.uv = inp.uv;
    \\    outp.color = inp.color;
    \\    return outp;
    \\}
;

const hlsl_fs =
    \\cbuffer FsParams : register(b0) { float4 u_fs_mode; };
    \\Texture2D<float4> font_tex : register(t0);
    \\sampler font_smp : register(s0);
    \\struct FsIn {
    \\    float4 pos : SV_Position;
    \\    float2 uv : TEXCOORD0;
    \\    float4 color : COLOR0;
    \\};
    \\float4 fs_main(FsIn inp) : SV_Target0 {
    \\    float4 s = font_tex.Sample(font_smp, inp.uv);
    \\    float a = step(1e-4, s.r) * pow(max(s.r, 1e-4), u_fs_mode.y);
    \\    float4 mask = lerp(float4(1.0, 1.0, 1.0, a), s, u_fs_mode.x);
    \\    return inp.color * mask;
    \\}
;

const msl_sdf_vs =
    \\#include <metal_stdlib>
    \\using namespace metal;
    \\struct SdfVsIn {
    \\    float2 unit_pos [[attribute(0)]];
    \\    float4 rect [[attribute(1)]];
    \\    float4 radii [[attribute(2)]];
    \\    float2 params [[attribute(3)]];
    \\    float4 fill_col [[attribute(4)]];
    \\    float4 border_col [[attribute(5)]];
    \\};
    \\struct SdfVsOut {
    \\    float4 pos [[position]];
    \\    float2 local_p;
    \\    float2 half_size;
    \\    float4 radii;
    \\    float3 params;
    \\    float4 fill_col;
    \\    float4 border_col;
    \\};
    \\struct VsParams {
    \\    float4 screen;
    \\};
    \\vertex SdfVsOut vs_main(SdfVsIn in [[stage_in]], constant VsParams& u [[buffer(0)]]) {
    \\    SdfVsOut out;
    \\    float2 hs = in.rect.zw * 0.5;
    \\    float2 center = in.rect.xy + hs;
    \\    float pad = in.params.y + 1.0;
    \\    float2 p = (in.unit_pos - 0.5) * (in.rect.zw + 2.0 * pad);
    \\    float2 sp = center + p;
    \\    out.pos = float4(sp.x * u.screen.x * 2.0 - 1.0, 1.0 - sp.y * u.screen.y * 2.0, 0.0, 1.0);
    \\    out.local_p = p;
    \\    out.half_size = hs;
    \\    out.radii = in.radii * 255.0;
    \\    out.params = float3(in.params.x, in.params.y, max(u.screen.z, 0.25));
    \\    out.fill_col = in.fill_col;
    \\    out.border_col = in.border_col;
    \\    return out;
    \\}
;

const msl_sdf_fs =
    \\#include <metal_stdlib>
    \\using namespace metal;
    \\struct SdfFsIn {
    \\    float2 local_p;
    \\    float2 half_size;
    \\    float4 radii;
    \\    float3 params;
    \\    float4 fill_col;
    \\    float4 border_col;
    \\};
    \\fragment float4 fs_main(SdfFsIn in [[stage_in]]) {
    \\    float2 p = in.local_p;
    \\    float2 hs = in.half_size;
    \\    float2 r_lr = (p.x > 0.0) ? float2(in.radii.y, in.radii.z) : float2(in.radii.x, in.radii.w);
    \\    float rad = min((p.y > 0.0) ? r_lr.y : r_lr.x, min(hs.x, hs.y));
    \\    float2 q = abs(p) - hs + rad;
    \\    float d = min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - rad;
    \\    float border_w = in.params.x;
    \\    float softness = in.params.y;
    \\    float aa = in.params.z;
    \\    float is_soft = step(0.001, softness);
    \\    float edge0 = mix(-aa, -softness * 0.35, is_soft);
    \\    float edge1 = mix(aa, softness, is_soft);
    \\    float outer_a = 1.0 - smoothstep(edge0, edge1, d);
    \\    outer_a = mix(outer_a, outer_a * outer_a, is_soft);
    \\    float has_border = step(0.001, border_w);
    \\    float border_t = has_border * smoothstep(-border_w - aa, -border_w + aa, d);
    \\    float out_a = mix(in.fill_col.a, in.border_col.a, border_t);
    \\    float3 out_rgb = (out_a > 1e-4)
    \\        ? mix(in.fill_col.rgb * in.fill_col.a, in.border_col.rgb * in.border_col.a, border_t) / out_a
    \\        : in.border_col.rgb;
    \\    return float4(out_rgb, out_a * outer_a);
    \\}
;

const glsl_sdf_vs =
    \\#version 330 core
    \\layout(location=0) in vec2 a_unit_pos;
    \\layout(location=1) in vec4 a_rect;
    \\layout(location=2) in vec4 a_radii;
    \\layout(location=3) in vec2 a_params;
    \\layout(location=4) in vec4 a_fill_col;
    \\layout(location=5) in vec4 a_border_col;
    \\uniform vec4 u_screen;
    \\out vec2 v_local_p;
    \\out vec2 v_half_size;
    \\out vec4 v_radii;
    \\out vec3 v_params;
    \\out vec4 v_fill_col;
    \\out vec4 v_border_col;
    \\void main() {
    \\    vec2 hs = a_rect.zw * 0.5;
    \\    vec2 center = a_rect.xy + hs;
    \\    float pad = a_params.y + 1.0;
    \\    vec2 p = (a_unit_pos - 0.5) * (a_rect.zw + 2.0 * pad);
    \\    vec2 sp = center + p;
    \\    gl_Position = vec4(sp.x * u_screen.x * 2.0 - 1.0, 1.0 - sp.y * u_screen.y * 2.0, 0.0, 1.0);
    \\    v_local_p = p;
    \\    v_half_size = hs;
    \\    v_radii = a_radii * 255.0;
    \\    v_params = vec3(a_params.x, a_params.y, max(u_screen.z, 0.25));
    \\    v_fill_col = a_fill_col;
    \\    v_border_col = a_border_col;
    \\}
;

const glsl_sdf_fs =
    \\#version 330 core
    \\in vec2 v_local_p;
    \\in vec2 v_half_size;
    \\in vec4 v_radii;
    \\in vec3 v_params;
    \\in vec4 v_fill_col;
    \\in vec4 v_border_col;
    \\out vec4 frag_color;
    \\void main() {
    \\    vec2 p = v_local_p;
    \\    vec2 hs = v_half_size;
    \\    vec2 r_lr = (p.x > 0.0) ? vec2(v_radii.y, v_radii.z) : vec2(v_radii.x, v_radii.w);
    \\    float rad = min((p.y > 0.0) ? r_lr.y : r_lr.x, min(hs.x, hs.y));
    \\    vec2 q = abs(p) - hs + rad;
    \\    float d = min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - rad;
    \\    float border_w = v_params.x;
    \\    float softness = v_params.y;
    \\    float aa = v_params.z;
    \\    float is_soft = step(0.001, softness);
    \\    float edge0 = mix(-aa, -softness * 0.35, is_soft);
    \\    float edge1 = mix(aa, softness, is_soft);
    \\    float outer_a = 1.0 - smoothstep(edge0, edge1, d);
    \\    outer_a = mix(outer_a, outer_a * outer_a, is_soft);
    \\    float has_border = step(0.001, border_w);
    \\    float border_t = has_border * smoothstep(-border_w - aa, -border_w + aa, d);
    \\    float out_a = mix(v_fill_col.a, v_border_col.a, border_t);
    \\    vec3 out_rgb = (out_a > 1e-4)
    \\        ? mix(v_fill_col.rgb * v_fill_col.a, v_border_col.rgb * v_border_col.a, border_t) / out_a
    \\        : v_border_col.rgb;
    \\    frag_color = vec4(out_rgb, out_a * outer_a);
    \\}
;

const hlsl_sdf_vs =
    \\cbuffer VsParams : register(b0) { float4 u_screen; };
    \\struct SdfVsIn {
    \\    float2 unit_pos : POS;
    \\    float4 rect : TEXCOORD0;
    \\    float4 radii : TEXCOORD1;
    \\    float2 params : TEXCOORD2;
    \\    float4 fill_col : COLOR0;
    \\    float4 border_col : COLOR1;
    \\};
    \\struct SdfVsOut {
    \\    float4 pos : SV_Position;
    \\    float2 local_p : TEXCOORD0;
    \\    float2 half_size : TEXCOORD1;
    \\    float4 radii : TEXCOORD2;
    \\    float3 params : TEXCOORD3;
    \\    float4 fill_col : COLOR0;
    \\    float4 border_col : COLOR1;
    \\};
    \\SdfVsOut vs_main(SdfVsIn inp) {
    \\    SdfVsOut outp;
    \\    float2 hs = inp.rect.zw * 0.5;
    \\    float2 center = inp.rect.xy + hs;
    \\    float pad = inp.params.y + 1.0;
    \\    float2 p = (inp.unit_pos - 0.5) * (inp.rect.zw + 2.0 * pad);
    \\    float2 sp = center + p;
    \\    outp.pos = float4(sp.x * u_screen.x * 2.0 - 1.0, 1.0 - sp.y * u_screen.y * 2.0, 0.0, 1.0);
    \\    outp.local_p = p;
    \\    outp.half_size = hs;
    \\    outp.radii = inp.radii * 255.0;
    \\    outp.params = float3(inp.params.x, inp.params.y, max(u_screen.z, 0.25));
    \\    outp.fill_col = inp.fill_col;
    \\    outp.border_col = inp.border_col;
    \\    return outp;
    \\}
;

const hlsl_sdf_fs =
    \\struct SdfFsIn {
    \\    float4 pos : SV_Position;
    \\    float2 local_p : TEXCOORD0;
    \\    float2 half_size : TEXCOORD1;
    \\    float4 radii : TEXCOORD2;
    \\    float3 params : TEXCOORD3;
    \\    float4 fill_col : COLOR0;
    \\    float4 border_col : COLOR1;
    \\};
    \\float4 fs_main(SdfFsIn inp) : SV_Target0 {
    \\    float2 p = inp.local_p;
    \\    float2 hs = inp.half_size;
    \\    float2 r_lr = (p.x > 0.0) ? float2(inp.radii.y, inp.radii.z) : float2(inp.radii.x, inp.radii.w);
    \\    float rad = min((p.y > 0.0) ? r_lr.y : r_lr.x, min(hs.x, hs.y));
    \\    float2 q = abs(p) - hs + rad;
    \\    float d = min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - rad;
    \\    float border_w = inp.params.x;
    \\    float softness = inp.params.y;
    \\    float aa = inp.params.z;
    \\    float is_soft = step(0.001, softness);
    \\    float edge0 = lerp(-aa, -softness * 0.35, is_soft);
    \\    float edge1 = lerp(aa, softness, is_soft);
    \\    float outer_a = 1.0 - smoothstep(edge0, edge1, d);
    \\    outer_a = lerp(outer_a, outer_a * outer_a, is_soft);
    \\    float has_border = step(0.001, border_w);
    \\    float border_t = has_border * smoothstep(-border_w - aa, -border_w + aa, d);
    \\    float out_a = lerp(inp.fill_col.a, inp.border_col.a, border_t);
    \\    float3 out_rgb = (out_a > 1e-4)
    \\        ? lerp(inp.fill_col.rgb * inp.fill_col.a, inp.border_col.rgb * inp.border_col.a, border_t) / out_a
    \\        : inp.border_col.rgb;
    \\    return float4(out_rgb, out_a * outer_a);
    \\}
;

pub const Renderer2D = struct {
    shd: sg.Shader = .{},
    pip: sg.Pipeline = .{},
    vbuf: sg.Buffer = .{},
    ibuf: sg.Buffer = .{},
    sdf_shd: sg.Shader = .{},
    sdf_pip: sg.Pipeline = .{},
    sdf_unit_vbuf: sg.Buffer = .{},
    sdf_inst_vbuf: sg.Buffer = .{},
    gpu_managed: bool = false,
    ready: bool = false,

    fb_w: i32 = 1,
    fb_h: i32 = 1,
    logical_w: f32 = 1.0,
    logical_h: f32 = 1.0,

    verts: ?[]Vertex2D = null,
    quad_count: u32 = 0,
    prev_quad_count: u32 = 0,
    sdf_rects: ?[]SdfRect = null,
    sdf_rect_count: u32 = 0,
    prev_sdf_rect_count: u32 = 0,
    batches: [max_batches]DrawBatch = @splat(.{}),
    batch_count: usize = 0,
    prev_batch_count: usize = 0,
    scissor_stack: [max_scissor_depth]ScissorRect = @splat(.{}),
    scissor_depth: usize = 0,
    scissor_overflow: usize = 0,
    current_scissor: ScissorRect = .{},
    text_gamma: f32 = 1.08,
    overflow_warned: bool = false,
    sdf_overflow_warned: bool = false,
    batch_overflow_warned: bool = false,
    uploaded: bool = false,

    pub fn setup(self: *Renderer2D) bool {
        const verts = std.heap.c_allocator.alloc(Vertex2D, max_vertices) catch return false;
        self.verts = verts;
        const sdf_rects = std.heap.c_allocator.alloc(SdfRect, max_sdf_rects) catch {
            std.heap.c_allocator.free(verts);
            self.verts = null;
            return false;
        };
        self.sdf_rects = sdf_rects;

        const indices = std.heap.c_allocator.alloc(u16, max_indices) catch {
            std.heap.c_allocator.free(sdf_rects);
            std.heap.c_allocator.free(verts);
            self.sdf_rects = null;
            self.verts = null;
            return false;
        };
        defer std.heap.c_allocator.free(indices);

        for (0..max_quads) |q| {
            const vbase: u16 = @intCast(q * 4);
            const ibase = q * 6;
            indices[ibase + 0] = vbase + 0;
            indices[ibase + 1] = vbase + 1;
            indices[ibase + 2] = vbase + 2;
            indices[ibase + 3] = vbase + 2;
            indices[ibase + 4] = vbase + 3;
            indices[ibase + 5] = vbase + 0;
        }

        self.vbuf = sg.makeBuffer(.{
            .size = max_vertices * @sizeOf(Vertex2D),
            .usage = .{
                .vertex_buffer = true,
                .write_transient = true,
            },
            .label = "ziui-2d-vbuf",
        });

        self.ibuf = sg.makeBuffer(.{
            .usage = .{
                .index_buffer = true,
            },
            .data = sg.asRange(indices),
            .label = "ziui-2d-ibuf",
        });

        var shd_desc: sg.ShaderDesc = .{
            .label = "ziui-2d-shader",
        };
        shd_desc.uniform_blocks[0] = .{
            .stage = .VERTEX,
            .size = @sizeOf(VsParams),
            .msl_buffer_n = 0,
            .hlsl_register_b_n = 0,
        };
        shd_desc.uniform_blocks[1] = .{
            .stage = .FRAGMENT,
            .size = @sizeOf(FsParams),
            .msl_buffer_n = 0,
            .hlsl_register_b_n = 0,
        };
        shd_desc.views[0].texture = .{
            .stage = .FRAGMENT,
            .image_type = ._2D,
            .sample_type = .FLOAT,
            .msl_texture_n = 0,
            .hlsl_register_t_n = 0,
        };
        shd_desc.samplers[0] = .{
            .stage = .FRAGMENT,
            .sampler_type = .FILTERING,
            .msl_sampler_n = 0,
            .hlsl_register_s_n = 0,
        };
        shd_desc.texture_sampler_pairs[0] = .{
            .stage = .FRAGMENT,
            .view_slot = 0,
            .sampler_slot = 0,
            .glsl_name = "u_font_tex",
        };

        switch (sg.queryBackend()) {
            .METAL_MACOS, .METAL_IOS, .METAL_SIMULATOR => {
                shd_desc.vertex_func = .{ .source = msl_vs, .entry = "vs_main" };
                shd_desc.fragment_func = .{ .source = msl_fs, .entry = "fs_main" };
            },
            .D3D11 => {
                shd_desc.vertex_func = .{ .source = hlsl_vs, .entry = "vs_main", .d3d11_target = "vs_4_0" };
                shd_desc.fragment_func = .{ .source = hlsl_fs, .entry = "fs_main", .d3d11_target = "ps_4_0" };
                shd_desc.attrs[0] = .{ .hlsl_sem_name = "POS", .hlsl_sem_index = 0 };
                shd_desc.attrs[1] = .{ .hlsl_sem_name = "TEXCOORD", .hlsl_sem_index = 0 };
                shd_desc.attrs[2] = .{ .hlsl_sem_name = "COLOR", .hlsl_sem_index = 0 };
            },
            else => {
                shd_desc.vertex_func = .{ .source = glsl_vs, .entry = "main" };
                shd_desc.fragment_func = .{ .source = glsl_fs, .entry = "main" };
                shd_desc.attrs[0] = .{ .glsl_name = "a_pos" };
                shd_desc.attrs[1] = .{ .glsl_name = "a_uv" };
                shd_desc.attrs[2] = .{ .glsl_name = "a_color" };
                shd_desc.uniform_blocks[0].glsl_uniforms[0] = .{
                    .type = .FLOAT4,
                    .glsl_name = "u_screen",
                };
                shd_desc.uniform_blocks[1].glsl_uniforms[0] = .{
                    .type = .FLOAT4,
                    .glsl_name = "u_fs_mode",
                };
            },
        }

        self.shd = sg.makeShader(shd_desc);

        var pip_desc: sg.PipelineDesc = .{
            .shader = self.shd,
            .primitive_type = .TRIANGLES,
            .index_type = .UINT16,
            .label = "ziui-2d-pipeline",
        };
        pip_desc.layout.buffers[0].stride = @sizeOf(Vertex2D);
        pip_desc.layout.attrs[0] = .{ .format = .FLOAT2, .offset = @offsetOf(Vertex2D, "x") };
        pip_desc.layout.attrs[1] = .{ .format = .FLOAT2, .offset = @offsetOf(Vertex2D, "u") };
        pip_desc.layout.attrs[2] = .{ .format = .UBYTE4N, .offset = @offsetOf(Vertex2D, "rgba") };
        pip_desc.colors[0].blend = .{
            .enabled = true,
            .src_factor_rgb = .SRC_ALPHA,
            .dst_factor_rgb = .ONE_MINUS_SRC_ALPHA,
            .src_factor_alpha = .ONE,
            .dst_factor_alpha = .ONE_MINUS_SRC_ALPHA,
        };
        pip_desc.depth = .{
            .compare = .ALWAYS,
            .write_enabled = false,
        };

        self.pip = sg.makePipeline(pip_desc);

        // --- Instanced SDF rounded-rect pipeline ---
        const unit_quad = [_][2]f32{
            .{ 0.0, 0.0 },
            .{ 1.0, 0.0 },
            .{ 1.0, 1.0 },
            .{ 0.0, 1.0 },
        };
        self.sdf_unit_vbuf = sg.makeBuffer(.{
            .usage = .{ .vertex_buffer = true },
            .data = sg.asRange(&unit_quad),
            .label = "ziui-sdf-unit-vbuf",
        });
        self.sdf_inst_vbuf = sg.makeBuffer(.{
            .size = max_sdf_rects * @sizeOf(SdfRect),
            .usage = .{
                .vertex_buffer = true,
                .write_transient = true,
            },
            .label = "ziui-sdf-inst-vbuf",
        });

        var sdf_shd_desc: sg.ShaderDesc = .{
            .label = "ziui-sdf-shader",
        };
        sdf_shd_desc.uniform_blocks[0] = .{
            .stage = .VERTEX,
            .size = @sizeOf(VsParams),
            .msl_buffer_n = 0,
            .hlsl_register_b_n = 0,
        };
        switch (sg.queryBackend()) {
            .METAL_MACOS, .METAL_IOS, .METAL_SIMULATOR => {
                sdf_shd_desc.vertex_func = .{ .source = msl_sdf_vs, .entry = "vs_main" };
                sdf_shd_desc.fragment_func = .{ .source = msl_sdf_fs, .entry = "fs_main" };
            },
            .D3D11 => {
                sdf_shd_desc.vertex_func = .{ .source = hlsl_sdf_vs, .entry = "vs_main", .d3d11_target = "vs_4_0" };
                sdf_shd_desc.fragment_func = .{ .source = hlsl_sdf_fs, .entry = "fs_main", .d3d11_target = "ps_4_0" };
                sdf_shd_desc.attrs[0] = .{ .hlsl_sem_name = "POS", .hlsl_sem_index = 0 };
                sdf_shd_desc.attrs[1] = .{ .hlsl_sem_name = "TEXCOORD", .hlsl_sem_index = 0 };
                sdf_shd_desc.attrs[2] = .{ .hlsl_sem_name = "TEXCOORD", .hlsl_sem_index = 1 };
                sdf_shd_desc.attrs[3] = .{ .hlsl_sem_name = "TEXCOORD", .hlsl_sem_index = 2 };
                sdf_shd_desc.attrs[4] = .{ .hlsl_sem_name = "COLOR", .hlsl_sem_index = 0 };
                sdf_shd_desc.attrs[5] = .{ .hlsl_sem_name = "COLOR", .hlsl_sem_index = 1 };
            },
            else => {
                sdf_shd_desc.vertex_func = .{ .source = glsl_sdf_vs, .entry = "main" };
                sdf_shd_desc.fragment_func = .{ .source = glsl_sdf_fs, .entry = "main" };
                sdf_shd_desc.attrs[0] = .{ .glsl_name = "a_unit_pos" };
                sdf_shd_desc.attrs[1] = .{ .glsl_name = "a_rect" };
                sdf_shd_desc.attrs[2] = .{ .glsl_name = "a_radii" };
                sdf_shd_desc.attrs[3] = .{ .glsl_name = "a_params" };
                sdf_shd_desc.attrs[4] = .{ .glsl_name = "a_fill_col" };
                sdf_shd_desc.attrs[5] = .{ .glsl_name = "a_border_col" };
                sdf_shd_desc.uniform_blocks[0].glsl_uniforms[0] = .{
                    .type = .FLOAT4,
                    .glsl_name = "u_screen",
                };
            },
        }
        self.sdf_shd = sg.makeShader(sdf_shd_desc);

        var sdf_pip_desc: sg.PipelineDesc = .{
            .shader = self.sdf_shd,
            .primitive_type = .TRIANGLES,
            .index_type = .UINT16,
            .label = "ziui-sdf-pipeline",
        };
        sdf_pip_desc.layout.buffers[0] = .{
            .stride = 2 * @sizeOf(f32),
            .step_func = .PER_VERTEX,
        };
        sdf_pip_desc.layout.buffers[1] = .{
            .stride = @sizeOf(SdfRect),
            .step_func = .PER_INSTANCE,
        };
        sdf_pip_desc.layout.attrs[0] = .{ .buffer_index = 0, .format = .FLOAT2, .offset = 0 };
        sdf_pip_desc.layout.attrs[1] = .{ .buffer_index = 1, .format = .FLOAT4, .offset = @offsetOf(SdfRect, "x") };
        sdf_pip_desc.layout.attrs[2] = .{ .buffer_index = 1, .format = .UBYTE4N, .offset = @offsetOf(SdfRect, "radii") };
        sdf_pip_desc.layout.attrs[3] = .{ .buffer_index = 1, .format = .FLOAT2, .offset = @offsetOf(SdfRect, "border_w") };
        sdf_pip_desc.layout.attrs[4] = .{ .buffer_index = 1, .format = .UBYTE4N, .offset = @offsetOf(SdfRect, "fill_rgba") };
        sdf_pip_desc.layout.attrs[5] = .{ .buffer_index = 1, .format = .UBYTE4N, .offset = @offsetOf(SdfRect, "border_rgba") };
        sdf_pip_desc.colors[0].blend = .{
            .enabled = true,
            .src_factor_rgb = .SRC_ALPHA,
            .dst_factor_rgb = .ONE_MINUS_SRC_ALPHA,
            .src_factor_alpha = .ONE,
            .dst_factor_alpha = .ONE_MINUS_SRC_ALPHA,
        };
        sdf_pip_desc.depth = .{
            .compare = .ALWAYS,
            .write_enabled = false,
        };
        self.sdf_pip = sg.makePipeline(sdf_pip_desc);

        self.gpu_managed = true;
        self.ready = true;
        return true;
    }

    /// Initializes CPU-side vertex/batch buffers without creating Sokol GPU objects.
    /// Used by external GPU backends (such as the Linux GLES3/EGL multi-surface renderer).
    pub fn setupCpuOnly(self: *Renderer2D) bool {
        const verts = std.heap.c_allocator.alloc(Vertex2D, max_vertices) catch return false;
        const sdf_rects = std.heap.c_allocator.alloc(SdfRect, max_sdf_rects) catch {
            std.heap.c_allocator.free(verts);
            return false;
        };
        self.verts = verts;
        self.sdf_rects = sdf_rects;
        self.gpu_managed = false;
        self.ready = true;
        return true;
    }

    pub fn vertexSlice(self: *const Renderer2D) []const Vertex2D {
        const verts = self.verts orelse return &.{};
        return verts[0 .. @as(usize, self.quad_count) * 4];
    }

    pub fn sdfRectSlice(self: *const Renderer2D) []const SdfRect {
        const rects = self.sdf_rects orelse return &.{};
        return rects[0..self.sdf_rect_count];
    }

    pub fn batchSlice(self: *const Renderer2D) []const DrawBatch {
        return self.batches[0..self.batch_count];
    }

    pub fn shutdown(self: *Renderer2D) void {
        if (self.ready) {
            if (self.gpu_managed) {
                sg.destroyPipeline(self.sdf_pip);
                sg.destroyShader(self.sdf_shd);
                sg.destroyBuffer(self.sdf_inst_vbuf);
                sg.destroyBuffer(self.sdf_unit_vbuf);
                sg.destroyPipeline(self.pip);
                sg.destroyShader(self.shd);
                sg.destroyBuffer(self.ibuf);
                sg.destroyBuffer(self.vbuf);
            }
            self.gpu_managed = false;
            self.ready = false;
        }
        if (self.sdf_rects) |r| {
            std.heap.c_allocator.free(r);
            self.sdf_rects = null;
        }
        if (self.verts) |v| {
            std.heap.c_allocator.free(v);
            self.verts = null;
        }
    }

    pub fn beginFrame(self: *Renderer2D, fb_w: i32, fb_h: i32, logical_w: f32, logical_h: f32) void {
        self.fb_w = @max(1, fb_w);
        self.fb_h = @max(1, fb_h);
        self.logical_w = @max(1.0, logical_w);
        self.logical_h = @max(1.0, logical_h);
        self.prev_quad_count = self.quad_count;
        self.prev_sdf_rect_count = self.sdf_rect_count;
        self.prev_batch_count = self.batch_count;
        self.quad_count = 0;
        self.sdf_rect_count = 0;
        self.batch_count = 0;
        self.overflow_warned = false;
        self.sdf_overflow_warned = false;
        self.batch_overflow_warned = false;
        self.uploaded = false;
        const full = ScissorRect{ .x = 0, .y = 0, .w = self.fb_w, .h = self.fb_h };
        self.scissor_stack[0] = full;
        self.scissor_depth = 1;
        self.scissor_overflow = 0;
        self.current_scissor = full;
    }

    pub fn pushScissor(self: *Renderer2D, sc: ScissorRect) void {
        const clipped = self.current_scissor.intersect(sc);
        if (self.scissor_depth < max_scissor_depth) {
            self.scissor_stack[self.scissor_depth] = clipped;
            self.scissor_depth += 1;
            self.current_scissor = clipped;
        } else {
            self.scissor_overflow += 1;
        }
    }

    pub fn pushScissorLogical(self: *Renderer2D, x: f32, y: f32, w: f32, h: f32) void {
        const sx = @as(f32, @floatFromInt(self.fb_w)) / self.logical_w;
        const sy = @as(f32, @floatFromInt(self.fb_h)) / self.logical_h;
        const x0: i32 = @max(0, @as(i32, @intFromFloat(@floor(x * sx))));
        const y0: i32 = @max(0, @as(i32, @intFromFloat(@floor(y * sy))));
        const x1: i32 = @max(x0, @as(i32, @intFromFloat(@ceil((x + @max(0.0, w)) * sx))));
        const y1: i32 = @max(y0, @as(i32, @intFromFloat(@ceil((y + @max(0.0, h)) * sy))));
        self.pushScissor(.{ .x = x0, .y = y0, .w = x1 - x0, .h = y1 - y0 });
    }

    pub fn popScissor(self: *Renderer2D) void {
        if (self.scissor_overflow > 0) {
            self.scissor_overflow -= 1;
            return;
        }
        if (self.scissor_depth > 1) {
            self.scissor_depth -= 1;
        }
        self.current_scissor = self.scissor_stack[self.scissor_depth - 1];
    }

    pub fn resetScissor(self: *Renderer2D) void {
        self.scissor_depth = 1;
        self.scissor_overflow = 0;
        self.current_scissor = self.scissor_stack[0];
    }

    fn ensureBatch(self: *Renderer2D, view: sg.View, sampler: sg.Sampler, is_rgba: bool) ?*DrawBatch {
        if (self.batch_count > 0) {
            const last = &self.batches[self.batch_count - 1];
            if (last.kind == .quad and
                last.scissor.eql(self.current_scissor) and
                last.view.id == view.id and
                last.sampler.id == sampler.id and
                last.is_rgba == is_rgba)
            {
                return last;
            }
        }
        if (self.batch_count >= max_batches) {
            self.warnBatchOverflow();
            return null;
        }
        const b = &self.batches[self.batch_count];
        b.* = .{
            .first_quad = self.quad_count,
            .quad_count = 0,
            .scissor = self.current_scissor,
            .view = view,
            .sampler = sampler,
            .is_rgba = is_rgba,
            .kind = .quad,
        };
        self.batch_count += 1;
        return b;
    }

    fn ensureSdfBatch(self: *Renderer2D) ?*DrawBatch {
        if (self.batch_count > 0) {
            const last = &self.batches[self.batch_count - 1];
            if (last.kind == .sdf_rect and last.scissor.eql(self.current_scissor)) {
                return last;
            }
        }
        if (self.batch_count >= max_batches) {
            self.warnBatchOverflow();
            return null;
        }
        const b = &self.batches[self.batch_count];
        b.* = .{
            .first_quad = self.sdf_rect_count,
            .quad_count = 0,
            .scissor = self.current_scissor,
            .kind = .sdf_rect,
        };
        self.batch_count += 1;
        return b;
    }

    fn warnQuadOverflow(self: *Renderer2D) void {
        if (@import("builtin").optimize == .debug and !self.overflow_warned) {
            self.overflow_warned = true;
            std.log.warn("ziui Renderer2D exceeded max_quads ({d}); subsequent quads dropped", .{max_quads});
        }
    }

    fn warnSdfOverflow(self: *Renderer2D) void {
        if (@import("builtin").optimize == .debug and !self.sdf_overflow_warned) {
            self.sdf_overflow_warned = true;
            std.log.warn("ziui Renderer2D exceeded max_sdf_rects ({d}); subsequent rounded rects dropped", .{max_sdf_rects});
        }
    }

    fn warnBatchOverflow(self: *Renderer2D) void {
        if (@import("builtin").optimize == .debug and !self.batch_overflow_warned) {
            self.batch_overflow_warned = true;
            std.log.warn("ziui Renderer2D exceeded max_batches ({d}); subsequent batches dropped", .{max_batches});
        }
    }

    pub fn pushQuad(
        self: *Renderer2D,
        x0: f32,
        y0: f32,
        x1: f32,
        y1: f32,
        tu0: f32,
        tv0: f32,
        tu1: f32,
        tv1: f32,
        rgba: u32,
    ) void {
        self.pushTexturedQuad(x0, y0, x1, y1, tu0, tv0, tu1, tv1, rgba, .{}, .{}, false);
    }

    pub fn pushTexturedQuad(
        self: *Renderer2D,
        x0: f32,
        y0: f32,
        x1: f32,
        y1: f32,
        tu0: f32,
        tv0: f32,
        tu1: f32,
        tv1: f32,
        rgba: u32,
        view: sg.View,
        sampler: sg.Sampler,
        is_rgba: bool,
    ) void {
        if (self.quad_count >= max_quads) {
            self.warnQuadOverflow();
            return;
        }
        const verts = self.verts orelse return;
        const batch = self.ensureBatch(view, sampler, is_rgba) orelse return;

        const base: usize = @as(usize, self.quad_count) * 4;
        verts[base + 0] = .{ .x = x0, .y = y0, .u = tu0, .v = tv0, .rgba = rgba };
        verts[base + 1] = .{ .x = x1, .y = y0, .u = tu1, .v = tv0, .rgba = rgba };
        verts[base + 2] = .{ .x = x1, .y = y1, .u = tu1, .v = tv1, .rgba = rgba };
        verts[base + 3] = .{ .x = x0, .y = y1, .u = tu0, .v = tv1, .rgba = rgba };

        self.quad_count += 1;
        batch.quad_count += 1;
    }

    pub fn pushImage(self: *Renderer2D, x: f32, y: f32, w: f32, h: f32, view: sg.View, sampler: sg.Sampler) void {
        if (w <= 0.0 or h <= 0.0 or view.id == 0 or sampler.id == 0) return;
        self.pushTexturedQuad(x, y, x + w, y + h, 0.0, 0.0, 1.0, 1.0, 0xFFFFFFFF, view, sampler, true);
    }

    /// Pushes a UV sub-region of a shared RGBA8 texture atlas (e.g. `IconAtlas`) into a single draw batch.
    pub fn pushImageRegion(
        self: *Renderer2D,
        x: f32,
        y: f32,
        w: f32,
        h: f32,
        uv_x0: f32,
        uv_y0: f32,
        uv_x1: f32,
        uv_y1: f32,
        view: sg.View,
        sampler: sg.Sampler,
    ) void {
        if (w <= 0.0 or h <= 0.0 or view.id == 0) return;
        self.pushTexturedQuad(x, y, x + w, y + h, uv_x0, uv_y0, uv_x1, uv_y1, 0xFFFFFFFF, view, sampler, true);
    }

    pub fn pushFilledRect(self: *Renderer2D, x: f32, y: f32, w: f32, h: f32, r: f32, g: f32, b: f32, a: f32) void {
        if (w <= 0.0 or h <= 0.0) return;
        const uv = font_atlas.white_uv;
        self.pushQuad(x, y, x + w, y + h, uv, uv, uv, uv, packRgba(r, g, b, a));
    }

    pub fn pushRectOutline(self: *Renderer2D, x: f32, y: f32, w: f32, h: f32, r: f32, g: f32, b: f32, a: f32) void {
        if (w <= 0.0 or h <= 0.0) return;
        const t: f32 = 1.0;
        self.pushFilledRect(x, y, w, t, r, g, b, a);
        self.pushFilledRect(x, y + h - t, w, t, r, g, b, a);
        self.pushFilledRect(x, y + t, t, @max(0.0, h - t * 2.0), r, g, b, a);
        self.pushFilledRect(x + w - t, y + t, t, @max(0.0, h - t * 2.0), r, g, b, a);
    }

    fn clampRadiusByte(r: f32) u8 {
        if (r <= 0.0) return 0;
        return @intFromFloat(@round(std.math.clamp(r, 0.0, 255.0)));
    }

    /// Pushes an analytic SDF rounded rectangle with optional anti-aliased inner border and soft shadow feathering.
    /// `radii` order is `(top_left, top_right, bottom_right, bottom_left)` in logical pixels.
    pub fn pushRoundedRectEx(
        self: *Renderer2D,
        x: f32,
        y: f32,
        w: f32,
        h: f32,
        radii: [4]f32,
        fill_rgba: u32,
        border_w: f32,
        border_rgba: u32,
        softness: f32,
    ) void {
        if (w <= 0.0 or h <= 0.0) return;
        // Fast path: crisp square filled rect without border or shadow stays on the 20B quad stream.
        if (radii[0] <= 0.0 and radii[1] <= 0.0 and radii[2] <= 0.0 and radii[3] <= 0.0 and
            border_w <= 0.0 and softness <= 0.0)
        {
            const uv = font_atlas.white_uv;
            self.pushQuad(x, y, x + w, y + h, uv, uv, uv, uv, fill_rgba);
            return;
        }
        if (self.sdf_rect_count >= max_sdf_rects) {
            self.warnSdfOverflow();
            return;
        }
        const rects = self.sdf_rects orelse return;
        const batch = self.ensureSdfBatch() orelse return;

        rects[self.sdf_rect_count] = .{
            .x = x,
            .y = y,
            .w = w,
            .h = h,
            .radii = .{
                clampRadiusByte(radii[0]),
                clampRadiusByte(radii[1]),
                clampRadiusByte(radii[2]),
                clampRadiusByte(radii[3]),
            },
            .border_w = @max(0.0, border_w),
            .softness = @max(0.0, softness),
            .fill_rgba = fill_rgba,
            .border_rgba = border_rgba,
        };
        self.sdf_rect_count += 1;
        batch.quad_count += 1;
    }

    /// Pushes a uniform-radius SDF rounded rectangle with optional anti-aliased inner border.
    pub fn pushRoundedRect(
        self: *Renderer2D,
        x: f32,
        y: f32,
        w: f32,
        h: f32,
        radius: f32,
        fill_rgba: u32,
        border_w: f32,
        border_rgba: u32,
    ) void {
        self.pushRoundedRectEx(x, y, w, h, .{ radius, radius, radius, radius }, fill_rgba, border_w, border_rgba, 0.0);
    }

    /// Pushes a soft drop shadow behind a rounded rectangle.
    pub fn pushSoftShadow(
        self: *Renderer2D,
        x: f32,
        y: f32,
        w: f32,
        h: f32,
        radius: f32,
        blur: f32,
        rgba: u32,
    ) void {
        if (blur <= 0.0 or w <= 0.0 or h <= 0.0) return;
        self.pushRoundedRectEx(x, y, w, h, .{ radius, radius, radius, radius }, rgba, 0.0, 0, blur);
    }

    pub fn pushTriangle(
        self: *Renderer2D,
        x0: f32,
        y0: f32,
        x1: f32,
        y1: f32,
        x2: f32,
        y2: f32,
        r: f32,
        g: f32,
        b: f32,
        a: f32,
    ) void {
        if (self.quad_count >= max_quads) {
            self.warnQuadOverflow();
            return;
        }
        const verts = self.verts orelse return;
        const batch = self.ensureBatch(.{}, .{}, false) orelse return;

        const uv = font_atlas.white_uv;
        const rgba = packRgba(r, g, b, a);
        const base: usize = @as(usize, self.quad_count) * 4;
        verts[base + 0] = .{ .x = x0, .y = y0, .u = uv, .v = uv, .rgba = rgba };
        verts[base + 1] = .{ .x = x1, .y = y1, .u = uv, .v = uv, .rgba = rgba };
        verts[base + 2] = .{ .x = x2, .y = y2, .u = uv, .v = uv, .rgba = rgba };
        verts[base + 3] = .{ .x = x2, .y = y2, .u = uv, .v = uv, .rgba = rgba };

        self.quad_count += 1;
        batch.quad_count += 1;
    }

    pub fn pushLine(
        self: *Renderer2D,
        x0: f32,
        y0: f32,
        x1: f32,
        y1: f32,
        thickness: f32,
        r: f32,
        g: f32,
        b: f32,
        a: f32,
    ) void {
        if (self.quad_count >= max_quads) {
            self.warnQuadOverflow();
            return;
        }
        const verts = self.verts orelse return;
        const batch = self.ensureBatch(.{}, .{}, false) orelse return;

        const dx = x1 - x0;
        const dy = y1 - y0;
        const len = @sqrt(dx * dx + dy * dy);
        if (len < 1e-4) return;
        const nx = (-dy / len) * (thickness * 0.5);
        const ny = (dx / len) * (thickness * 0.5);

        const uv = font_atlas.white_uv;
        const rgba = packRgba(r, g, b, a);
        const base: usize = @as(usize, self.quad_count) * 4;
        verts[base + 0] = .{ .x = x0 + nx, .y = y0 + ny, .u = uv, .v = uv, .rgba = rgba };
        verts[base + 1] = .{ .x = x1 + nx, .y = y1 + ny, .u = uv, .v = uv, .rgba = rgba };
        verts[base + 2] = .{ .x = x1 - nx, .y = y1 - ny, .u = uv, .v = uv, .rgba = rgba };
        verts[base + 3] = .{ .x = x0 - nx, .y = y0 - ny, .u = uv, .v = uv, .rgba = rgba };

        self.quad_count += 1;
        batch.quad_count += 1;
    }

    pub fn pushText(
        self: *Renderer2D,
        atlas: *font_atlas.FontAtlas,
        slot: font_atlas.FontSlot,
        x: f32,
        top_y: f32,
        text: []const u8,
        r: f32,
        g: f32,
        b: f32,
        a: f32,
    ) void {
        if (!atlas.ready or text.len == 0) return;

        const inv_dpi = 1.0 / atlas.dpi_scale;
        var cursor_x = x;
        const baseline_y = top_y + atlas.ascentLogical(slot);
        const baseline_px = @round(baseline_y * atlas.dpi_scale);
        const rgba = packRgba(r, g, b, a);

        var prev_cp: u21 = 0;
        var i: usize = 0;
        while (i < text.len) {
            const seq_len = std.unicode.utf8ByteSequenceLength(text[i]) catch {
                i += 1;
                prev_cp = 0;
                continue;
            };
            if (i + seq_len > text.len) break;
            const cp = font_atlas.decodeUtf8Codepoint(text[i .. i + seq_len], seq_len) catch {
                i += 1;
                prev_cp = 0;
                continue;
            };
            i += seq_len;

            const glyph = atlas.ensureGlyph(slot, cp) orelse {
                prev_cp = 0;
                continue;
            };
            if (prev_cp != 0) {
                cursor_x += atlas.kerningPx(slot, prev_cp, cp) * inv_dpi;
            }
            if (glyph.width_px > 0.0 and glyph.height_px > 0.0) {
                const x0 = @round((cursor_x + glyph.bearing_x_px * inv_dpi) * atlas.dpi_scale) * inv_dpi;
                const y0 = (baseline_px - @round(glyph.bearing_y_px)) * inv_dpi;
                const x1 = x0 + glyph.width_px * inv_dpi;
                const y1 = y0 + glyph.height_px * inv_dpi;
                self.pushQuad(x0, y0, x1, y1, glyph.u0, glyph.v0, glyph.u1, glyph.v1, rgba);
            }
            cursor_x += glyph.advance_x_px * inv_dpi;
            prev_cp = cp;
        }
    }

    /// Draws single-line text, truncating at a UTF-8 codepoint boundary with "..." if wider than `max_w`.
    pub fn pushTextEllipsis(
        self: *Renderer2D,
        atlas: *font_atlas.FontAtlas,
        slot: font_atlas.FontSlot,
        x: f32,
        top_y: f32,
        max_w: f32,
        text: []const u8,
        r: f32,
        g: f32,
        b: f32,
        a: f32,
    ) void {
        if (!atlas.ready or text.len == 0 or max_w <= 1.0) return;
        if (atlas.measureWidth(slot, text) <= max_w) {
            self.pushText(atlas, slot, x, top_y, text, r, g, b, a);
            return;
        }

        const dots = "...";
        const dots_w = atlas.measureWidth(slot, dots);
        if (dots_w >= max_w) {
            self.pushText(atlas, slot, x, top_y, ".", r, g, b, a);
            return;
        }

        const budget = max_w - dots_w;
        const inv_dpi = 1.0 / atlas.dpi_scale;
        var w: f32 = 0.0;
        var fit_end: usize = 0;
        var prev_cp: u21 = 0;
        var i: usize = 0;
        while (i < text.len) {
            const seq_len = std.unicode.utf8ByteSequenceLength(text[i]) catch {
                i += 1;
                prev_cp = 0;
                continue;
            };
            if (i + seq_len > text.len) break;
            const cp = font_atlas.decodeUtf8Codepoint(text[i .. i + seq_len], seq_len) catch {
                i += 1;
                prev_cp = 0;
                continue;
            };
            const kern = if (prev_cp != 0) atlas.kerningPx(slot, prev_cp, cp) * inv_dpi else 0.0;
            const adv = if (atlas.ensureGlyph(slot, cp)) |g_info| g_info.advance_x_px * inv_dpi else 0.0;
            if (w + kern + adv > budget) break;
            w += kern + adv;
            prev_cp = cp;
            i += seq_len;
            fit_end = i;
        }

        if (fit_end > 0) {
            self.pushText(atlas, slot, x, top_y, text[0..fit_end], r, g, b, a);
        }
        self.pushText(atlas, slot, x + w, top_y, dots, r, g, b, a);
    }

    pub const WrappedLine = struct {
        end: usize,
        next_start: usize,
    };

    /// Computes the next UTF-8 wrapped line slice starting at `start` within `max_w`.
    /// Prefers breaking at ASCII whitespace; falls back to codepoint boundary for CJK / long paths.
    pub fn nextWrappedLine(
        atlas: *font_atlas.FontAtlas,
        slot: font_atlas.FontSlot,
        text: []const u8,
        start: usize,
        max_w: f32,
    ) WrappedLine {
        if (start >= text.len) return .{ .end = text.len, .next_start = text.len };
        const inv_dpi = 1.0 / atlas.dpi_scale;
        const limit = @max(16.0, max_w);

        var w: f32 = 0.0;
        var prev_cp: u21 = 0;
        var i = start;
        var last_space_pos: ?usize = null;
        var last_space_next: usize = start;

        while (i < text.len) {
            if (text[i] == '\n') {
                return .{ .end = i, .next_start = i + 1 };
            }
            const seq_len = std.unicode.utf8ByteSequenceLength(text[i]) catch {
                i += 1;
                prev_cp = 0;
                continue;
            };
            if (i + seq_len > text.len) break;
            const cp = font_atlas.decodeUtf8Codepoint(text[i .. i + seq_len], seq_len) catch {
                i += 1;
                prev_cp = 0;
                continue;
            };
            const kern = if (prev_cp != 0) atlas.kerningPx(slot, prev_cp, cp) * inv_dpi else 0.0;
            const adv = if (atlas.ensureGlyph(slot, cp)) |g_info| g_info.advance_x_px * inv_dpi else 0.0;
            if (w + kern + adv > limit and i > start) {
                if (last_space_pos) |sp| {
                    return .{ .end = sp, .next_start = last_space_next };
                }
                return .{ .end = i, .next_start = i };
            }
            if (cp == ' ' or cp == '\t') {
                last_space_pos = i;
                last_space_next = i + seq_len;
            }
            w += kern + adv;
            prev_cp = cp;
            i += seq_len;
        }
        return .{ .end = text.len, .next_start = text.len };
    }

    pub fn measureWrappedHeight(
        atlas: *font_atlas.FontAtlas,
        slot: font_atlas.FontSlot,
        text: []const u8,
        max_w: f32,
        line_h: f32,
    ) f32 {
        if (text.len == 0) return line_h;
        var lines: usize = 0;
        var pos: usize = 0;
        while (pos < text.len and lines < 64) {
            const seg = nextWrappedLine(atlas, slot, text, pos, max_w);
            lines += 1;
            if (seg.next_start <= pos) break;
            pos = seg.next_start;
        }
        return @as(f32, @floatFromInt(@max(@as(usize, 1), lines))) * line_h;
    }

    pub fn pushTextWrapped(
        self: *Renderer2D,
        atlas: *font_atlas.FontAtlas,
        slot: font_atlas.FontSlot,
        x: f32,
        top_y: f32,
        max_w: f32,
        line_h: f32,
        text: []const u8,
        r: f32,
        g: f32,
        b: f32,
        a: f32,
    ) void {
        if (!atlas.ready or text.len == 0 or max_w <= 4.0) return;
        var pos: usize = 0;
        var line_idx: usize = 0;
        while (pos < text.len and line_idx < 64) {
            const seg = nextWrappedLine(atlas, slot, text, pos, max_w);
            if (seg.end > pos) {
                const y = top_y + @as(f32, @floatFromInt(line_idx)) * line_h;
                self.pushText(atlas, slot, x, y, text[pos..seg.end], r, g, b, a);
            }
            line_idx += 1;
            if (seg.next_start <= pos) break;
            pos = seg.next_start;
        }
    }

    /// Uploads vertex buffer, SDF instance buffer & any dirty glyph atlas rows BEFORE sg.beginPass().
    pub fn upload(self: *Renderer2D, atlas: *font_atlas.FontAtlas) void {
        if (!self.ready or !self.gpu_managed) return;
        atlas.flushIfDirty();
        if (self.uploaded) return;
        if (self.quad_count > 0) {
            if (self.verts) |verts| {
                const used_verts = verts[0 .. @as(usize, self.quad_count) * 4];
                sg.writeBufferTransient(.{
                    .src = .{ .data = sg.asRange(used_verts) },
                    .dst = .{ .buffer = self.vbuf },
                });
            }
        }
        if (self.sdf_rect_count > 0) {
            if (self.sdf_rects) |rects| {
                const used_rects = rects[0..self.sdf_rect_count];
                sg.writeBufferTransient(.{
                    .src = .{ .data = sg.asRange(used_rects) },
                    .dst = .{ .buffer = self.sdf_inst_vbuf },
                });
            }
        }
        self.uploaded = true;
    }

    /// Issues batched draw calls INSIDE sg.beginPass() .. sg.endPass().
    pub fn render(self: *Renderer2D, atlas: *const font_atlas.FontAtlas) void {
        if (!self.ready or !self.gpu_managed or !atlas.ready or self.batch_count == 0) return;
        if (self.quad_count == 0 and self.sdf_rect_count == 0) return;

        sg.applyViewport(0, 0, self.fb_w, self.fb_h, true);

        const inv_dpi = self.logical_w / @as(f32, @floatFromInt(self.fb_w));
        const vs_params = VsParams{
            .inv_w = 1.0 / self.logical_w,
            .inv_h = 1.0 / self.logical_h,
            .half_inv_dpi = 0.5 * inv_dpi,
        };

        var active_kind: ?BatchKind = null;
        var bound_view_id: u32 = 0;
        var bound_smp_id: u32 = 0;
        var bound_is_rgba: ?bool = null;

        for (self.batches[0..self.batch_count]) |batch| {
            if (batch.quad_count == 0) continue;

            if (batch.kind == .sdf_rect) {
                if (active_kind != .sdf_rect) {
                    sg.applyPipeline(self.sdf_pip);
                    sg.applyUniforms(0, sg.asRange(&vs_params));
                    active_kind = .sdf_rect;
                    bound_view_id = 0;
                    bound_smp_id = 0;
                    bound_is_rgba = null;
                }
                var bind: sg.Bindings = .{};
                bind.vertex_buffers[0] = self.sdf_unit_vbuf;
                bind.vertex_buffers[1] = self.sdf_inst_vbuf;
                bind.vertex_buffer_offsets[1] = @intCast(batch.first_quad * @sizeOf(SdfRect));
                bind.index_buffer = self.ibuf;
                sg.applyBindings(bind);
                sg.applyScissorRect(batch.scissor.x, batch.scissor.y, batch.scissor.w, batch.scissor.h, true);
                sg.draw(0, 6, batch.quad_count);
                continue;
            }

            if (active_kind != .quad) {
                sg.applyPipeline(self.pip);
                sg.applyUniforms(0, sg.asRange(&vs_params));
                active_kind = .quad;
                bound_view_id = 0;
                bound_smp_id = 0;
                bound_is_rgba = null;
            }

            const use_view = if (batch.view.id != 0) batch.view else atlas.view;
            const use_smp = if (batch.sampler.id != 0) batch.sampler else atlas.sampler;

            if (use_view.id != bound_view_id or use_smp.id != bound_smp_id) {
                var bind: sg.Bindings = .{};
                bind.vertex_buffers[0] = self.vbuf;
                bind.index_buffer = self.ibuf;
                bind.views[0] = use_view;
                bind.samplers[0] = use_smp;
                sg.applyBindings(bind);
                bound_view_id = use_view.id;
                bound_smp_id = use_smp.id;
            }

            if (bound_is_rgba == null or bound_is_rgba.? != batch.is_rgba) {
                const fs_params = FsParams{
                    .rgba_mode = if (batch.is_rgba) 1.0 else 0.0,
                    .text_gamma = self.text_gamma,
                };
                sg.applyUniforms(1, sg.asRange(&fs_params));
                bound_is_rgba = batch.is_rgba;
            }

            sg.applyScissorRect(batch.scissor.x, batch.scissor.y, batch.scissor.w, batch.scissor.h, true);
            sg.draw(batch.first_quad * 6, batch.quad_count * 6, 1);
        }

        sg.applyScissorRect(0, 0, self.fb_w, self.fb_h, true);
    }
};

test "Vertex2D is compact 20 bytes, SdfRect is 36 bytes, and packRgba packs little-endian RGBA8" {
    try std.testing.expectEqual(@as(usize, 20), @sizeOf(Vertex2D));
    try std.testing.expectEqual(@as(usize, 36), @sizeOf(SdfRect));
    try std.testing.expectEqual(@as(u32, 0xFF0080FF), packRgba(1.0, 128.0 / 255.0, 0.0, 1.0));
}

test "Renderer2D interleaves quad and sdf_rect batches in painter order" {
    var r: Renderer2D = .{};
    try std.testing.expect(r.setupCpuOnly());
    defer r.shutdown();
    r.beginFrame(800, 600, 800.0, 600.0);

    // Square rect with no border uses fast quad path
    r.pushRoundedRect(0, 0, 100, 40, 0.0, 0xFFFFFFFF, 0.0, 0);
    // Rounded rect starts an sdf_rect batch
    r.pushRoundedRect(10, 10, 80, 30, 6.0, 0xFF222222, 1.0, 0xFF444444);
    r.pushSoftShadow(10, 14, 80, 30, 6.0, 10.0, 0x60000000);
    // Subsequent quad starts a new quad batch (preserves z-order)
    r.pushFilledRect(20, 20, 40, 10, 1.0, 1.0, 1.0, 1.0);

    const batches = r.batchSlice();
    try std.testing.expectEqual(@as(usize, 3), batches.len);
    try std.testing.expectEqual(BatchKind.quad, batches[0].kind);
    try std.testing.expectEqual(@as(u32, 1), batches[0].quad_count);
    try std.testing.expectEqual(BatchKind.sdf_rect, batches[1].kind);
    try std.testing.expectEqual(@as(u32, 2), batches[1].quad_count);
    try std.testing.expectEqual(BatchKind.quad, batches[2].kind);
    try std.testing.expectEqual(@as(u32, 1), batches[2].quad_count);
    try std.testing.expectEqual(@as(usize, 2), r.sdfRectSlice().len);
}

test "ScissorRect.intersect computes nested intersection and clamps empty overlap" {
    const outer = ScissorRect{ .x = 10, .y = 20, .w = 200, .h = 300 };
    const inner = ScissorRect{ .x = 50, .y = 10, .w = 180, .h = 100 };
    const inter = outer.intersect(inner);
    try std.testing.expectEqual(ScissorRect{ .x = 50, .y = 20, .w = 160, .h = 90 }, inter);

    const disjoint = ScissorRect{ .x = 400, .y = 400, .w = 50, .h = 50 };
    const empty = outer.intersect(disjoint);
    try std.testing.expectEqual(@as(i32, 0), empty.w);
    try std.testing.expectEqual(@as(i32, 0), empty.h);
}
