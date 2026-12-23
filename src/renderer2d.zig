const std = @import("std");
const sokol = @import("sokol");
const sg = sokol.gfx;
const font_atlas = @import("font_atlas.zig");

pub const max_quads: usize = 16000; // Within u16 index limit (16384 * 4 = 65536 vertices)
pub const max_vertices: usize = max_quads * 4;
pub const max_indices: usize = max_quads * 6;
pub const max_batches: usize = 256;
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

const VsParams = extern struct {
    inv_w: f32,
    inv_h: f32,
    pad0: f32 = 0.0,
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

pub const DrawBatch = struct {
    first_quad: u32 = 0,
    quad_count: u32 = 0,
    scissor: ScissorRect = .{},
    view: sg.View = .{}, // id == 0 means default R8 font atlas
    sampler: sg.Sampler = .{},
    is_rgba: bool = false,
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

pub const Renderer2D = struct {
    shd: sg.Shader = .{},
    pip: sg.Pipeline = .{},
    vbuf: sg.Buffer = .{},
    ibuf: sg.Buffer = .{},
    gpu_managed: bool = false,
    ready: bool = false,

    fb_w: i32 = 1,
    fb_h: i32 = 1,
    logical_w: f32 = 1.0,
    logical_h: f32 = 1.0,

    verts: ?[]Vertex2D = null,
    quad_count: u32 = 0,
    prev_quad_count: u32 = 0,
    batches: [max_batches]DrawBatch = @splat(.{}),
    batch_count: usize = 0,
    prev_batch_count: usize = 0,
    scissor_stack: [max_scissor_depth]ScissorRect = @splat(.{}),
    scissor_depth: usize = 0,
    scissor_overflow: usize = 0,
    current_scissor: ScissorRect = .{},
    text_gamma: f32 = 1.08,
    overflow_warned: bool = false,
    batch_overflow_warned: bool = false,
    uploaded: bool = false,

    pub fn setup(self: *Renderer2D) bool {
        const verts = std.heap.c_allocator.alloc(Vertex2D, max_vertices) catch return false;
        self.verts = verts;

        const indices = std.heap.c_allocator.alloc(u16, max_indices) catch {
            std.heap.c_allocator.free(verts);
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
        self.gpu_managed = true;
        self.ready = true;
        return true;
    }

    /// Initializes CPU-side vertex/batch buffers without creating Sokol GPU objects.
    /// Used by external GPU backends (such as the Linux GLES3/EGL multi-surface renderer).
    pub fn setupCpuOnly(self: *Renderer2D) bool {
        const verts = std.heap.c_allocator.alloc(Vertex2D, max_vertices) catch return false;
        self.verts = verts;
        self.gpu_managed = false;
        self.ready = true;
        return true;
    }

    pub fn vertexSlice(self: *const Renderer2D) []const Vertex2D {
        const verts = self.verts orelse return &.{};
        return verts[0 .. @as(usize, self.quad_count) * 4];
    }

    pub fn batchSlice(self: *const Renderer2D) []const DrawBatch {
        return self.batches[0..self.batch_count];
    }

    pub fn shutdown(self: *Renderer2D) void {
        if (self.ready) {
            if (self.gpu_managed) {
                sg.destroyPipeline(self.pip);
                sg.destroyShader(self.shd);
                sg.destroyBuffer(self.ibuf);
                sg.destroyBuffer(self.vbuf);
            }
            self.gpu_managed = false;
            self.ready = false;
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
        self.prev_batch_count = self.batch_count;
        self.quad_count = 0;
        self.batch_count = 0;
        self.overflow_warned = false;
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
            if (last.scissor.eql(self.current_scissor) and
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

        var i: usize = 0;
        while (i < text.len) {
            const seq_len = std.unicode.utf8ByteSequenceLength(text[i]) catch {
                i += 1;
                continue;
            };
            if (i + seq_len > text.len) break;
            const cp = font_atlas.decodeUtf8Codepoint(text[i .. i + seq_len], seq_len) catch {
                i += 1;
                continue;
            };
            i += seq_len;

            const glyph = atlas.ensureGlyph(slot, cp) orelse continue;
            if (glyph.width_px > 0.0 and glyph.height_px > 0.0) {
                const x0 = @round((cursor_x + glyph.bearing_x_px * inv_dpi) * atlas.dpi_scale) * inv_dpi;
                const y0 = (baseline_px - @round(glyph.bearing_y_px)) * inv_dpi;
                const x1 = x0 + glyph.width_px * inv_dpi;
                const y1 = y0 + glyph.height_px * inv_dpi;
                self.pushQuad(x0, y0, x1, y1, glyph.u0, glyph.v0, glyph.u1, glyph.v1, rgba);
            }
            cursor_x += glyph.advance_x_px * inv_dpi;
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
        var i: usize = 0;
        while (i < text.len) {
            const seq_len = std.unicode.utf8ByteSequenceLength(text[i]) catch {
                i += 1;
                continue;
            };
            if (i + seq_len > text.len) break;
            const cp = font_atlas.decodeUtf8Codepoint(text[i .. i + seq_len], seq_len) catch {
                i += 1;
                continue;
            };
            const adv = if (atlas.ensureGlyph(slot, cp)) |g_info| g_info.advance_x_px * inv_dpi else 0.0;
            if (w + adv > budget) break;
            w += adv;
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
        var i = start;
        var last_space_pos: ?usize = null;
        var last_space_next: usize = start;

        while (i < text.len) {
            if (text[i] == '\n') {
                return .{ .end = i, .next_start = i + 1 };
            }
            const seq_len = std.unicode.utf8ByteSequenceLength(text[i]) catch {
                i += 1;
                continue;
            };
            if (i + seq_len > text.len) break;
            const cp = font_atlas.decodeUtf8Codepoint(text[i .. i + seq_len], seq_len) catch {
                i += 1;
                continue;
            };
            const adv = if (atlas.ensureGlyph(slot, cp)) |g_info| g_info.advance_x_px * inv_dpi else 0.0;
            if (w + adv > limit and i > start) {
                if (last_space_pos) |sp| {
                    return .{ .end = sp, .next_start = last_space_next };
                }
                return .{ .end = i, .next_start = i };
            }
            if (cp == ' ' or cp == '\t') {
                last_space_pos = i;
                last_space_next = i + seq_len;
            }
            w += adv;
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

    /// Uploads vertex buffer & any dirty glyph atlas rows BEFORE sg.beginPass().
    pub fn upload(self: *Renderer2D, atlas: *font_atlas.FontAtlas) void {
        if (!self.ready or !self.gpu_managed) return;
        atlas.flushIfDirty();
        if (self.quad_count == 0 or self.uploaded) return;
        const verts = self.verts orelse return;
        const used_verts = verts[0 .. @as(usize, self.quad_count) * 4];
        sg.writeBufferTransient(.{
            .src = .{ .data = sg.asRange(used_verts) },
            .dst = .{ .buffer = self.vbuf },
        });
        self.uploaded = true;
    }

    /// Issues batched draw calls INSIDE sg.beginPass() .. sg.endPass().
    pub fn render(self: *Renderer2D, atlas: *const font_atlas.FontAtlas) void {
        if (!self.ready or !self.gpu_managed or !atlas.ready or self.quad_count == 0 or self.batch_count == 0) return;

        sg.applyViewport(0, 0, self.fb_w, self.fb_h, true);
        sg.applyPipeline(self.pip);

        const vs_params = VsParams{
            .inv_w = 1.0 / self.logical_w,
            .inv_h = 1.0 / self.logical_h,
        };
        sg.applyUniforms(0, sg.asRange(&vs_params));

        var bound_view_id: u32 = 0;
        var bound_smp_id: u32 = 0;
        var bound_is_rgba: ?bool = null;

        for (self.batches[0..self.batch_count]) |batch| {
            if (batch.quad_count == 0) continue;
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

test "Vertex2D is compact 20 bytes and packRgba packs little-endian RGBA8" {
    try std.testing.expectEqual(@as(usize, 20), @sizeOf(Vertex2D));
    try std.testing.expectEqual(@as(u32, 0xFF0080FF), packRgba(1.0, 128.0 / 255.0, 0.0, 1.0));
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
