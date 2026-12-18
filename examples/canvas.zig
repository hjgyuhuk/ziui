const std = @import("std");
const ziui = @import("ziui");
const sg = ziui.sokol.gfx;

pub const ShapeKind = enum {
    cube,
    octahedron,
    pyramid,
    mixed,
};

pub const EffectMode = enum {
    orbit,
    wave,
    vortex,
    torus,
};

pub const SceneParams = struct {
    shape: ShapeKind = .mixed,
    effect: EffectMode = .orbit,
    object_count: f32 = 2000.0, // 1 .. 500,000 (GPU instanced)
    animate: bool = true,
    wireframe: bool = false,
    show_grid: bool = true,
    show_rings: bool = true,
    spin_speed: f32 = 0.85,
    scale: f32 = 1.0,
    accent_hue: f32 = 217.0,
    yaw: f32 = 0.55,
    pitch: f32 = 0.35,
    phase: f32 = 0.0,
};

pub const SceneStats = struct {
    objects: u32 = 0,
    triangles: u64 = 0,
    draw_calls: u32 = 0,
};

const MeshVertex = extern struct {
    x: f32,
    y: f32,
    z: f32,
    shade: f32,
};

/// 96-byte uniform block: 4 matrix columns (eliminates row/col-major mismatch across MSL/GLSL/HLSL) + 2 param vec4s.
const VsParams = extern struct {
    m0: [4]f32,
    m1: [4]f32,
    m2: [4]f32,
    m3: [4]f32,
    // p0 = { phase, total_count, base_scale, accent_hue }
    p0: [4]f32,
    // p1 = { effect_mode, instance_offset, is_wireframe, stride }
    p1: [4]f32,
};

const msl_vs =
    \\#include <metal_stdlib>
    \\using namespace metal;
    \\struct VsIn {
    \\    float3 pos [[attribute(0)]];
    \\    float shade [[attribute(1)]];
    \\};
    \\struct VsOut {
    \\    float4 pos [[position]];
    \\    float4 color;
    \\};
    \\struct VsParams {
    \\    float4 m0;
    \\    float4 m1;
    \\    float4 m2;
    \\    float4 m3;
    \\    float4 p0;
    \\    float4 p1;
    \\};
    \\float3 hsv2rgb(float h_deg, float s, float v) {
    \\    float3 t = float3(5.0, 3.0, 1.0) + h_deg / 60.0;
    \\    float3 k = t - 6.0 * floor(t / 6.0);
    \\    float3 c = clamp(min(k, 4.0 - k), 0.0, 1.0);
    \\    return v * (1.0 - s * c);
    \\}
    \\vertex VsOut vs_main(VsIn in [[stage_in]], uint inst_id [[instance_id]], constant VsParams& u [[buffer(0)]]) {
    \\    VsOut out;
    \\    float mode = u.p1.x;
    \\    float3 wp;
    \\    float4 col;
    \\    if (mode < -0.5) {
    \\        // Static world-space line geometry (grid / rings)
    \\        wp = in.pos * u.p0.z;
    \\        float3 rgb = (u.p1.z > 0.5) ? hsv2rgb(fmod(u.p0.w + u.p1.y, 360.0), 0.65, 0.78) : float3(in.shade, in.shade + 0.03, in.shade + 0.08);
    \\        col = float4(rgb, 1.0);
    \\    } else {
    \\        float fi = float(inst_id) * u.p1.w + u.p1.y;
    \\        float fc = max(1.0, u.p0.y);
    \\        float t = fi / fc;
    \\        float p = u.p0.x;
    \\        float sc = u.p0.z;
    \\        float3 pos = float3(0.0);
    \\        float hue_off = t * 180.0;
    \\        if (fc <= 1.5) {
    \\            pos = float3(0.0, sin(p * 2.0) * 0.14, 0.0);
    \\            hue_off = 0.0;
    \\        } else if (mode < 0.5) {
    \\            float r = 0.9 + sqrt(fi) * 0.22;
    \\            float a = fi * 2.3999632 + p * (0.45 + 1.2 / (1.0 + r * 0.25));
    \\            pos = float3(cos(a) * r, sin(r * 1.4 - p * 2.4) * 0.55, sin(a) * r);
    \\            hue_off = r * 24.0 + p * 25.0;
    \\        } else if (mode < 1.5) {
    \\            float side = ceil(sqrt(fc));
    \\            float row = floor(fi / side);
    \\            float col_i = fi - row * side;
    \\            float half_s = (side - 1.0) * 0.5;
    \\            float sp = sc * 2.4;
    \\            float gx = (col_i - half_s) * sp;
    \\            float gz = (row - half_s) * sp;
    \\            float dist = sqrt(gx * gx + gz * gz);
    \\            float gy = sin(dist * 1.1 - p * 3.0) * 0.8 + cos(gx * 0.55 + p * 1.4) * 0.28;
    \\            pos = float3(gx, gy, gz);
    \\            hue_off = dist * 20.0 + gy * 40.0;
    \\        } else if (mode < 2.5) {
    \\            float spread = sqrt(fc) * 0.12;
    \\            float h = (t - 0.5) * (4.0 + spread);
    \\            float r = 0.6 + t * (1.8 + spread);
    \\            float a = fi * 0.35 + p * (1.8 - t * 0.8);
    \\            pos = float3(cos(a) * r, h + sin(p * 2.0 + fi * 0.1) * 0.15, sin(a) * r);
    \\            hue_off = t * 240.0 + p * 30.0;
    \\            sc *= (0.65 + t * 0.7);
    \\        } else {
    \\            float spread = sqrt(fc) * 0.09;
    \\            float major_r = 2.0 + spread;
    \\            float minor_r = 0.65 + spread * 0.35;
    \\            float uu = t * 6.2831853 * 7.0 + p * 0.6;
    \\            float vv = fi * 3.883222 + p * 1.6;
    \\            float ring = major_r + minor_r * cos(vv);
    \\            pos = float3(ring * cos(uu), minor_r * sin(vv), ring * sin(uu));
    \\            hue_off = (uu + vv) * 20.0;
    \\        }
    \\        float ay = p * 1.1 + fi * 0.37;
    \\        float ax = p * 0.75 + fi * 0.23;
    \\        float cy = cos(ay); float sy = sin(ay);
    \\        float cx = cos(ax); float sx = sin(ax);
    \\        float3 lv = in.pos * sc;
    \\        float ry = lv.y * cx - lv.z * sx;
    \\        float rz1 = lv.y * sx + lv.z * cx;
    \\        float rx = lv.x * cy + rz1 * sy;
    \\        float rz = -lv.x * sy + rz1 * cy;
    \\        wp = float3(rx, ry, rz) + pos;
    \\        if (u.p1.z > 0.5) {
    \\            col = float4(0.92, 0.96, 1.0, 1.0);
    \\        } else {
    \\            float3 rgb = hsv2rgb(fmod(u.p0.w + hue_off, 360.0), 0.72, 0.92) * in.shade;
    \\            col = float4(rgb, 1.0);
    \\        }
    \\    }
    \\    out.pos = u.m0 * wp.x + u.m1 * wp.y + u.m2 * wp.z + u.m3;
    \\    out.color = col;
    \\    return out;
    \\}
;

const msl_fs =
    \\#include <metal_stdlib>
    \\using namespace metal;
    \\struct FsIn {
    \\    float4 color;
    \\};
    \\fragment float4 fs_main(FsIn in [[stage_in]]) {
    \\    return in.color;
    \\}
;

const glsl_vs =
    \\#version 330 core
    \\layout(location=0) in vec3 a_pos;
    \\layout(location=1) in float a_shade;
    \\uniform vec4 u_m0;
    \\uniform vec4 u_m1;
    \\uniform vec4 u_m2;
    \\uniform vec4 u_m3;
    \\uniform vec4 u_p0;
    \\uniform vec4 u_p1;
    \\out vec4 v_color;
    \\vec3 hsv2rgb(float h_deg, float s, float v) {
    \\    vec3 k = mod(vec3(5.0, 3.0, 1.0) + h_deg / 60.0, 6.0);
    \\    vec3 c = clamp(min(k, 4.0 - k), 0.0, 1.0);
    \\    return v * (1.0 - s * c);
    \\}
    \\void main() {
    \\    float mode = u_p1.x;
    \\    vec3 wp;
    \\    vec4 col;
    \\    if (mode < -0.5) {
    \\        wp = a_pos * u_p0.z;
    \\        vec3 rgb = (u_p1.z > 0.5) ? hsv2rgb(mod(u_p0.w + u_p1.y, 360.0), 0.65, 0.78) : vec3(a_shade, a_shade + 0.03, a_shade + 0.08);
    \\        col = vec4(rgb, 1.0);
    \\    } else {
    \\        float fi = float(gl_InstanceID) * u_p1.w + u_p1.y;
    \\        float fc = max(1.0, u_p0.y);
    \\        float t = fi / fc;
    \\        float p = u_p0.x;
    \\        float sc = u_p0.z;
    \\        vec3 pos = vec3(0.0);
    \\        float hue_off = t * 180.0;
    \\        if (fc <= 1.5) {
    \\            pos = vec3(0.0, sin(p * 2.0) * 0.14, 0.0);
    \\            hue_off = 0.0;
    \\        } else if (mode < 0.5) {
    \\            float r = 0.9 + sqrt(fi) * 0.22;
    \\            float a = fi * 2.3999632 + p * (0.45 + 1.2 / (1.0 + r * 0.25));
    \\            pos = vec3(cos(a) * r, sin(r * 1.4 - p * 2.4) * 0.55, sin(a) * r);
    \\            hue_off = r * 24.0 + p * 25.0;
    \\        } else if (mode < 1.5) {
    \\            float side = ceil(sqrt(fc));
    \\            float row = floor(fi / side);
    \\            float col_i = fi - row * side;
    \\            float half_s = (side - 1.0) * 0.5;
    \\            float sp = sc * 2.4;
    \\            float gx = (col_i - half_s) * sp;
    \\            float gz = (row - half_s) * sp;
    \\            float dist = sqrt(gx * gx + gz * gz);
    \\            float gy = sin(dist * 1.1 - p * 3.0) * 0.8 + cos(gx * 0.55 + p * 1.4) * 0.28;
    \\            pos = vec3(gx, gy, gz);
    \\            hue_off = dist * 20.0 + gy * 40.0;
    \\        } else if (mode < 2.5) {
    \\            float spread = sqrt(fc) * 0.12;
    \\            float h = (t - 0.5) * (4.0 + spread);
    \\            float r = 0.6 + t * (1.8 + spread);
    \\            float a = fi * 0.35 + p * (1.8 - t * 0.8);
    \\            pos = vec3(cos(a) * r, h + sin(p * 2.0 + fi * 0.1) * 0.15, sin(a) * r);
    \\            hue_off = t * 240.0 + p * 30.0;
    \\            sc *= (0.65 + t * 0.7);
    \\        } else {
    \\            float spread = sqrt(fc) * 0.09;
    \\            float major_r = 2.0 + spread;
    \\            float minor_r = 0.65 + spread * 0.35;
    \\            float uu = t * 6.2831853 * 7.0 + p * 0.6;
    \\            float vv = fi * 3.883222 + p * 1.6;
    \\            float ring = major_r + minor_r * cos(vv);
    \\            pos = vec3(ring * cos(uu), minor_r * sin(vv), ring * sin(uu));
    \\            hue_off = (uu + vv) * 20.0;
    \\        }
    \\        float ay = p * 1.1 + fi * 0.37;
    \\        float ax = p * 0.75 + fi * 0.23;
    \\        float cy = cos(ay); float sy = sin(ay);
    \\        float cx = cos(ax); float sx = sin(ax);
    \\        vec3 lv = a_pos * sc;
    \\        float ry = lv.y * cx - lv.z * sx;
    \\        float rz1 = lv.y * sx + lv.z * cx;
    \\        float rx = lv.x * cy + rz1 * sy;
    \\        float rz = -lv.x * sy + rz1 * cy;
    \\        wp = vec3(rx, ry, rz) + pos;
    \\        if (u_p1.z > 0.5) {
    \\            col = vec4(0.92, 0.96, 1.0, 1.0);
    \\        } else {
    \\            vec3 rgb = hsv2rgb(mod(u_p0.w + hue_off, 360.0), 0.72, 0.92) * a_shade;
    \\            col = vec4(rgb, 1.0);
    \\        }
    \\    }
    \\    gl_Position = u_m0 * wp.x + u_m1 * wp.y + u_m2 * wp.z + u_m3;
    \\    v_color = col;
    \\}
;

const glsl_fs =
    \\#version 330 core
    \\in vec4 v_color;
    \\out vec4 frag_color;
    \\void main() {
    \\    frag_color = v_color;
    \\}
;

const hlsl_vs =
    \\cbuffer VsParams : register(b0) {
    \\    float4 u_m0;
    \\    float4 u_m1;
    \\    float4 u_m2;
    \\    float4 u_m3;
    \\    float4 u_p0;
    \\    float4 u_p1;
    \\};
    \\struct VsIn {
    \\    float3 pos : POS;
    \\    float shade : SHADE;
    \\};
    \\struct VsOut {
    \\    float4 pos : SV_Position;
    \\    float4 color : COLOR0;
    \\};
    \\float3 hsv2rgb(float h_deg, float s, float v) {
    \\    float3 t = float3(5.0, 3.0, 1.0) + h_deg / 60.0;
    \\    float3 k = t - 6.0 * floor(t / 6.0);
    \\    float3 c = saturate(min(k, 4.0 - k));
    \\    return v * (1.0 - s * c);
    \\}
    \\VsOut vs_main(VsIn inp, uint inst_id : SV_InstanceID) {
    \\    VsOut outp;
    \\    float mode = u_p1.x;
    \\    float3 wp;
    \\    float4 col;
    \\    if (mode < -0.5) {
    \\        wp = inp.pos * u_p0.z;
    \\        float3 rgb = (u_p1.z > 0.5) ? hsv2rgb(fmod(u_p0.w + u_p1.y, 360.0), 0.65, 0.78) : float3(inp.shade, inp.shade + 0.03, inp.shade + 0.08);
    \\        col = float4(rgb, 1.0);
    \\    } else {
    \\        float fi = float(inst_id) * u_p1.w + u_p1.y;
    \\        float fc = max(1.0, u_p0.y);
    \\        float t = fi / fc;
    \\        float p = u_p0.x;
    \\        float sc = u_p0.z;
    \\        float3 pos = float3(0.0, 0.0, 0.0);
    \\        float hue_off = t * 180.0;
    \\        if (fc <= 1.5) {
    \\            pos = float3(0.0, sin(p * 2.0) * 0.14, 0.0);
    \\            hue_off = 0.0;
    \\        } else if (mode < 0.5) {
    \\            float r = 0.9 + sqrt(fi) * 0.22;
    \\            float a = fi * 2.3999632 + p * (0.45 + 1.2 / (1.0 + r * 0.25));
    \\            pos = float3(cos(a) * r, sin(r * 1.4 - p * 2.4) * 0.55, sin(a) * r);
    \\            hue_off = r * 24.0 + p * 25.0;
    \\        } else if (mode < 1.5) {
    \\            float side = ceil(sqrt(fc));
    \\            float row = floor(fi / side);
    \\            float col_i = fi - row * side;
    \\            float half_s = (side - 1.0) * 0.5;
    \\            float sp = sc * 2.4;
    \\            float gx = (col_i - half_s) * sp;
    \\            float gz = (row - half_s) * sp;
    \\            float dist = sqrt(gx * gx + gz * gz);
    \\            float gy = sin(dist * 1.1 - p * 3.0) * 0.8 + cos(gx * 0.55 + p * 1.4) * 0.28;
    \\            pos = float3(gx, gy, gz);
    \\            hue_off = dist * 20.0 + gy * 40.0;
    \\        } else if (mode < 2.5) {
    \\            float spread = sqrt(fc) * 0.12;
    \\            float h = (t - 0.5) * (4.0 + spread);
    \\            float r = 0.6 + t * (1.8 + spread);
    \\            float a = fi * 0.35 + p * (1.8 - t * 0.8);
    \\            pos = float3(cos(a) * r, h + sin(p * 2.0 + fi * 0.1) * 0.15, sin(a) * r);
    \\            hue_off = t * 240.0 + p * 30.0;
    \\            sc *= (0.65 + t * 0.7);
    \\        } else {
    \\            float spread = sqrt(fc) * 0.09;
    \\            float major_r = 2.0 + spread;
    \\            float minor_r = 0.65 + spread * 0.35;
    \\            float uu = t * 6.2831853 * 7.0 + p * 0.6;
    \\            float vv = fi * 3.883222 + p * 1.6;
    \\            float ring = major_r + minor_r * cos(vv);
    \\            pos = float3(ring * cos(uu), minor_r * sin(vv), ring * sin(uu));
    \\            hue_off = (uu + vv) * 20.0;
    \\        }
    \\        float ay = p * 1.1 + fi * 0.37;
    \\        float ax = p * 0.75 + fi * 0.23;
    \\        float cy = cos(ay); float sy = sin(ay);
    \\        float cx = cos(ax); float sx = sin(ax);
    \\        float3 lv = inp.pos * sc;
    \\        float ry = lv.y * cx - lv.z * sx;
    \\        float rz1 = lv.y * sx + lv.z * cx;
    \\        float rx = lv.x * cy + rz1 * sy;
    \\        float rz = -lv.x * sy + rz1 * cy;
    \\        wp = float3(rx, ry, rz) + pos;
    \\        if (u_p1.z > 0.5) {
    \\            col = float4(0.92, 0.96, 1.0, 1.0);
    \\        } else {
    \\            float3 rgb = hsv2rgb(fmod(u_p0.w + hue_off, 360.0), 0.72, 0.92) * inp.shade;
    \\            col = float4(rgb, 1.0);
    \\        }
    \\    }
    \\    outp.pos = u_m0 * wp.x + u_m1 * wp.y + u_m2 * wp.z + u_m3;
    \\    outp.color = col;
    \\    return outp;
    \\}
;

const hlsl_fs =
    \\struct FsIn {
    \\    float4 pos : SV_Position;
    \\    float4 color : COLOR0;
    \\};
    \\float4 fs_main(FsIn inp) : SV_Target0 {
    \\    return inp.color;
    \\}
;

const MeshRange = struct {
    tri_first: u32 = 0,
    tri_count: u32 = 0,
    wire_first: u32 = 0,
    wire_count: u32 = 0,
};

pub const SceneRenderer = struct {
    shd: sg.Shader = .{},
    tri_pip: sg.Pipeline = .{},
    wire_pip: sg.Pipeline = .{},
    line_pip: sg.Pipeline = .{},
    mesh_vbuf: sg.Buffer = .{},
    mesh_ibuf: sg.Buffer = .{},
    grid_vbuf: sg.Buffer = .{},
    grid_vert_count: u32 = 0,
    ring_vbuf: sg.Buffer = .{},
    ring_vert_count: u32 = 0,
    cube: MeshRange = .{},
    octa: MeshRange = .{},
    pyra: MeshRange = .{},
    ready: bool = false,

    pub fn setupPipelines(self: *SceneRenderer) void {
        // 1) Build static GPU-resident geometry (uploaded once, 0 CPU->GPU copies per frame)
        var verts: [128]MeshVertex = undefined;
        var v_len: usize = 0;
        var indices: [256]u16 = undefined;
        var i_len: usize = 0;

        self.cube = appendCubeMesh(&verts, &v_len, &indices, &i_len);
        self.octa = appendOctaMesh(&verts, &v_len, &indices, &i_len);
        self.pyra = appendPyraMesh(&verts, &v_len, &indices, &i_len);

        self.mesh_vbuf = sg.makeBuffer(.{
            .usage = .{ .vertex_buffer = true },
            .data = sg.asRange(verts[0..v_len]),
            .label = "demo-instanced-vbuf",
        });
        self.mesh_ibuf = sg.makeBuffer(.{
            .usage = .{ .index_buffer = true },
            .data = sg.asRange(indices[0..i_len]),
            .label = "demo-instanced-ibuf",
        });

        // Static floor grid lines (-12..12)
        var grid_verts: [200]MeshVertex = undefined;
        var gv_len: usize = 0;
        const ext: i32 = 12;
        var gi: i32 = -ext;
        while (gi <= ext) : (gi += 1) {
            const f: f32 = @floatFromInt(gi);
            const fe: f32 = @floatFromInt(ext);
            const sh: f32 = if (gi == 0) 0.34 else 0.18;
            grid_verts[gv_len + 0] = .{ .x = f, .y = -2.4, .z = -fe, .shade = sh };
            grid_verts[gv_len + 1] = .{ .x = f, .y = -2.4, .z = fe, .shade = sh };
            grid_verts[gv_len + 2] = .{ .x = -fe, .y = -2.4, .z = f, .shade = sh };
            grid_verts[gv_len + 3] = .{ .x = fe, .y = -2.4, .z = f, .shade = sh };
            gv_len += 4;
        }
        self.grid_vert_count = @intCast(gv_len);
        self.grid_vbuf = sg.makeBuffer(.{
            .usage = .{ .vertex_buffer = true },
            .data = sg.asRange(grid_verts[0..gv_len]),
            .label = "demo-grid-vbuf",
        });

        // Static unit circle ring (64 segments -> 128 line vertices)
        const segs: usize = 64;
        var ring_verts: [segs * 2]MeshVertex = undefined;
        for (0..segs) |k| {
            const a0 = (@as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(segs))) * std.math.tau;
            const a1 = (@as(f32, @floatFromInt(k + 1)) / @as(f32, @floatFromInt(segs))) * std.math.tau;
            ring_verts[k * 2 + 0] = .{ .x = @cos(a0), .y = 0.0, .z = @sin(a0), .shade = 1.0 };
            ring_verts[k * 2 + 1] = .{ .x = @cos(a1), .y = 0.0, .z = @sin(a1), .shade = 1.0 };
        }
        self.ring_vert_count = @intCast(segs * 2);
        self.ring_vbuf = sg.makeBuffer(.{
            .usage = .{ .vertex_buffer = true },
            .data = sg.asRange(&ring_verts),
            .label = "demo-ring-vbuf",
        });

        // 2) Shader & Pipelines (MSL / GLSL / HLSL)
        var shd_desc: sg.ShaderDesc = .{ .label = "demo-instanced-shd" };
        shd_desc.uniform_blocks[0] = .{
            .stage = .VERTEX,
            .size = @sizeOf(VsParams),
            .msl_buffer_n = 0,
            .hlsl_register_b_n = 0,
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
                shd_desc.attrs[1] = .{ .hlsl_sem_name = "SHADE", .hlsl_sem_index = 0 };
            },
            else => {
                shd_desc.vertex_func = .{ .source = glsl_vs, .entry = "main" };
                shd_desc.fragment_func = .{ .source = glsl_fs, .entry = "main" };
                shd_desc.attrs[0] = .{ .glsl_name = "a_pos" };
                shd_desc.attrs[1] = .{ .glsl_name = "a_shade" };
                shd_desc.uniform_blocks[0].glsl_uniforms[0] = .{ .type = .FLOAT4, .glsl_name = "u_m0" };
                shd_desc.uniform_blocks[0].glsl_uniforms[1] = .{ .type = .FLOAT4, .glsl_name = "u_m1" };
                shd_desc.uniform_blocks[0].glsl_uniforms[2] = .{ .type = .FLOAT4, .glsl_name = "u_m2" };
                shd_desc.uniform_blocks[0].glsl_uniforms[3] = .{ .type = .FLOAT4, .glsl_name = "u_m3" };
                shd_desc.uniform_blocks[0].glsl_uniforms[4] = .{ .type = .FLOAT4, .glsl_name = "u_p0" };
                shd_desc.uniform_blocks[0].glsl_uniforms[5] = .{ .type = .FLOAT4, .glsl_name = "u_p1" };
            },
        }
        self.shd = sg.makeShader(shd_desc);

        var tri_desc: sg.PipelineDesc = .{
            .shader = self.shd,
            .primitive_type = .TRIANGLES,
            .index_type = .UINT16,
            .cull_mode = .NONE,
            .label = "demo-instanced-tri-pip",
        };
        tri_desc.layout.buffers[0].stride = @sizeOf(MeshVertex);
        tri_desc.layout.attrs[0] = .{ .format = .FLOAT3, .offset = @offsetOf(MeshVertex, "x") };
        tri_desc.layout.attrs[1] = .{ .format = .FLOAT, .offset = @offsetOf(MeshVertex, "shade") };
        tri_desc.depth = .{ .write_enabled = true, .compare = .LESS_EQUAL };
        self.tri_pip = sg.makePipeline(tri_desc);

        var wire_desc = tri_desc;
        wire_desc.primitive_type = .LINES;
        wire_desc.index_type = .UINT16;
        wire_desc.label = "demo-instanced-wire-pip";
        self.wire_pip = sg.makePipeline(wire_desc);

        var line_desc = tri_desc;
        line_desc.primitive_type = .LINES;
        line_desc.index_type = .NONE;
        line_desc.label = "demo-instanced-line-pip";
        self.line_pip = sg.makePipeline(line_desc);

        self.ready = true;
    }

    pub fn shutdown(self: *SceneRenderer) void {
        if (!self.ready) return;
        sg.destroyPipeline(self.line_pip);
        sg.destroyPipeline(self.wire_pip);
        sg.destroyPipeline(self.tri_pip);
        sg.destroyShader(self.shd);
        sg.destroyBuffer(self.ring_vbuf);
        sg.destroyBuffer(self.grid_vbuf);
        sg.destroyBuffer(self.mesh_ibuf);
        sg.destroyBuffer(self.mesh_vbuf);
        self.ready = false;
    }

    /// Issues GPU-instanced draw calls INSIDE sg.beginPass() .. sg.endPass() with O(1) CPU cost.
    pub fn render(
        self: SceneRenderer,
        viewport_px_x: i32,
        viewport_px_y: i32,
        viewport_px_w: i32,
        viewport_px_h: i32,
        params: SceneParams,
    ) SceneStats {
        if (!self.ready or viewport_px_w <= 0 or viewport_px_h <= 0) return .{};

        const count: u32 = @intFromFloat(std.math.clamp(@round(params.object_count), 1.0, 500_000.0));
        const fc: f32 = @floatFromInt(count);
        const aspect = @as(f32, @floatFromInt(viewport_px_w)) / @as(f32, @floatFromInt(viewport_px_h));
        const cam_dist: f32 = if (count <= 1)
            5.2
        else
            5.2 + std.math.sqrt(fc) * 0.25;

        const proj = mat4Perspective(std.math.degreesToRadians(48.0), aspect, 0.1, 600.0);
        const view = mat4LookAt(.{ 0.0, cam_dist * 0.42, cam_dist }, .{ 0.0, 0.0, 0.0 }, .{ 0.0, 1.0, 0.0 });
        const orbit = mat4Mul(mat4RotateX(params.pitch), mat4RotateY(params.yaw));
        const mvp = mat4Mul(mat4Mul(proj, view), orbit);

        sg.applyViewport(viewport_px_x, viewport_px_y, viewport_px_w, viewport_px_h, true);
        sg.applyScissorRect(viewport_px_x, viewport_px_y, viewport_px_w, viewport_px_h, true);

        var draw_calls: u32 = 0;

        // 1) Optional static grid & tilted orbit rings
        if (params.show_grid or params.show_rings) {
            sg.applyPipeline(self.line_pip);
            if (params.show_grid) {
                var bind: sg.Bindings = .{};
                bind.vertex_buffers[0] = self.grid_vbuf;
                sg.applyBindings(bind);
                const grid_scale = std.math.clamp(cam_dist / 10.0, 0.6, 8.0);
                const u = makeVsParams(mvp, .{ params.phase, 1.0, grid_scale, params.accent_hue }, .{ -1.0, 0.0, 0.0, 1.0 });
                sg.applyUniforms(0, sg.asRange(&u));
                sg.draw(0, self.grid_vert_count, 1);
                draw_calls += 1;
            }
            if (params.show_rings) {
                var bind: sg.Bindings = .{};
                bind.vertex_buffers[0] = self.ring_vbuf;
                sg.applyBindings(bind);
                const rings = [_]struct { r_mul: f32, tilt_x: f32, tilt_z: f32, speed: f32, hue_off: f32 }{
                    .{ .r_mul = 0.75, .tilt_x = 0.35, .tilt_z = 0.15, .speed = 0.5, .hue_off = 0.0 },
                    .{ .r_mul = 1.15, .tilt_x = -0.45, .tilt_z = 0.30, .speed = -0.35, .hue_off = 60.0 },
                    .{ .r_mul = 1.55, .tilt_x = 0.20, .tilt_z = -0.40, .speed = 0.25, .hue_off = 140.0 },
                };
                for (rings) |ring| {
                    const r = @max(1.8, cam_dist * 0.42 * ring.r_mul);
                    const rot = mat4Mul(
                        mat4Mul(mat4RotateX(ring.tilt_x + @sin(params.phase * ring.speed) * 0.15), mat4RotateZ(ring.tilt_z)),
                        mat4RotateY(params.phase * ring.speed),
                    );
                    const ring_mvp = mat4Mul(mvp, rot);
                    const u = makeVsParams(ring_mvp, .{ params.phase, 1.0, r, params.accent_hue }, .{ -1.0, ring.hue_off, 1.0, 1.0 });
                    sg.applyUniforms(0, sg.asRange(&u));
                    sg.draw(0, self.ring_vert_count, 1);
                    draw_calls += 1;
                }
            }
        }

        // 2) GPU-instanced solid shapes (1 draw call for single shape, 3 for mixed)
        const base_s: f32 = if (count <= 1)
            0.95 * params.scale
        else
            std.math.clamp(2.2 / std.math.pow(f32, fc, 0.30), 0.06, 0.65) * params.scale;

        const effect_f: f32 = @floatFromInt(@intFromEnum(params.effect));

        var mesh_bind: sg.Bindings = .{};
        mesh_bind.vertex_buffers[0] = self.mesh_vbuf;
        mesh_bind.index_buffer = self.mesh_ibuf;

        sg.applyPipeline(self.tri_pip);
        sg.applyBindings(mesh_bind);

        var total_tris: u64 = 0;
        if (params.shape != .mixed) {
            const mr = switch (params.shape) {
                .cube => self.cube,
                .octahedron => self.octa,
                .pyramid => self.pyra,
                .mixed => unreachable,
            };
            const u = makeVsParams(mvp, .{ params.phase, fc, base_s, params.accent_hue }, .{ effect_f, 0.0, 0.0, 1.0 });
            sg.applyUniforms(0, sg.asRange(&u));
            sg.draw(mr.tri_first, mr.tri_count, count);
            total_tris = @as(u64, count) * (mr.tri_count / 3);
            draw_calls += 1;

            if (params.wireframe) {
                sg.applyPipeline(self.wire_pip);
                sg.applyBindings(mesh_bind);
                const uw = makeVsParams(mvp, .{ params.phase, fc, base_s * 1.008, params.accent_hue }, .{ effect_f, 0.0, 1.0, 1.0 });
                sg.applyUniforms(0, sg.asRange(&uw));
                sg.draw(mr.wire_first, mr.wire_count, count);
                draw_calls += 1;
            }
        } else {
            // Interleaved 3-way split (stride = 3, offsets = 0, 1, 2) -> 3 GPU instanced draw calls total
            const ranges = [3]MeshRange{ self.cube, self.octa, self.pyra };
            for (ranges, 0..) |mr, k| {
                const n = (count + 2 - @as(u32, @intCast(k))) / 3;
                if (n == 0) continue;
                const u = makeVsParams(mvp, .{ params.phase, fc, base_s, params.accent_hue }, .{ effect_f, @floatFromInt(k), 0.0, 3.0 });
                sg.applyUniforms(0, sg.asRange(&u));
                sg.draw(mr.tri_first, mr.tri_count, n);
                total_tris += @as(u64, n) * (mr.tri_count / 3);
                draw_calls += 1;
            }
            if (params.wireframe) {
                sg.applyPipeline(self.wire_pip);
                sg.applyBindings(mesh_bind);
                for (ranges, 0..) |mr, k| {
                    const n = (count + 2 - @as(u32, @intCast(k))) / 3;
                    if (n == 0) continue;
                    const uw = makeVsParams(mvp, .{ params.phase, fc, base_s * 1.008, params.accent_hue }, .{ effect_f, @floatFromInt(k), 1.0, 3.0 });
                    sg.applyUniforms(0, sg.asRange(&uw));
                    sg.draw(mr.wire_first, mr.wire_count, n);
                    draw_calls += 1;
                }
            }
        }

        return .{
            .objects = count,
            .triangles = total_tris,
            .draw_calls = draw_calls,
        };
    }
};

// -----------------------------------------------------------------------------
// Static Mesh Builders (called once at init)
// -----------------------------------------------------------------------------

fn appendCubeMesh(verts: []MeshVertex, v_len: *usize, indices: []u16, i_len: *usize) MeshRange {
    const s: f32 = 0.85;
    const faces = [_]struct { shade: f32, v: [4][3]f32 }{
        .{ .shade = 1.00, .v = .{ .{ -s, s, s }, .{ s, s, s }, .{ s, s, -s }, .{ -s, s, -s } } },
        .{ .shade = 0.48, .v = .{ .{ -s, -s, -s }, .{ s, -s, -s }, .{ s, -s, s }, .{ -s, -s, s } } },
        .{ .shade = 0.86, .v = .{ .{ -s, -s, s }, .{ s, -s, s }, .{ s, s, s }, .{ -s, s, s } } },
        .{ .shade = 0.64, .v = .{ .{ s, -s, -s }, .{ -s, -s, -s }, .{ -s, s, -s }, .{ s, s, -s } } },
        .{ .shade = 0.76, .v = .{ .{ s, -s, s }, .{ s, -s, -s }, .{ s, s, -s }, .{ s, s, s } } },
        .{ .shade = 0.58, .v = .{ .{ -s, -s, -s }, .{ -s, -s, s }, .{ -s, s, s }, .{ -s, s, -s } } },
    };
    const tri_first: u32 = @intCast(i_len.*);
    for (faces) |f| {
        const base: u16 = @intCast(v_len.*);
        for (f.v) |p| {
            verts[v_len.*] = .{ .x = p[0], .y = p[1], .z = p[2], .shade = f.shade };
            v_len.* += 1;
        }
        const quad_idx = [6]u16{ base + 0, base + 1, base + 2, base + 2, base + 3, base + 0 };
        @memcpy(indices[i_len.* .. i_len.* + 6], &quad_idx);
        i_len.* += 6;
    }
    const tri_count: u32 = @intCast(i_len.* - tri_first);

    // Wireframe corners & 12 edges
    const wb: u16 = @intCast(v_len.*);
    const corners = [8][3]f32{
        .{ -s, -s, -s }, .{ s, -s, -s }, .{ s, s, -s }, .{ -s, s, -s },
        .{ -s, -s, s },  .{ s, -s, s },  .{ s, s, s },  .{ -s, s, s },
    };
    for (corners) |c| {
        verts[v_len.*] = .{ .x = c[0], .y = c[1], .z = c[2], .shade = 1.0 };
        v_len.* += 1;
    }
    const wire_first: u32 = @intCast(i_len.*);
    const edges = [_][2]u16{
        .{ 0, 1 }, .{ 1, 2 }, .{ 2, 3 }, .{ 3, 0 },
        .{ 4, 5 }, .{ 5, 6 }, .{ 6, 7 }, .{ 7, 4 },
        .{ 0, 4 }, .{ 1, 5 }, .{ 2, 6 }, .{ 3, 7 },
    };
    for (edges) |e| {
        indices[i_len.*] = wb + e[0];
        indices[i_len.* + 1] = wb + e[1];
        i_len.* += 2;
    }
    return .{ .tri_first = tri_first, .tri_count = tri_count, .wire_first = wire_first, .wire_count = 24 };
}

fn appendOctaMesh(verts: []MeshVertex, v_len: *usize, indices: []u16, i_len: *usize) MeshRange {
    const r: f32 = 1.15;
    const pts = [6][3]f32{
        .{ 0.0, r, 0.0 },  .{ 0.0, -r, 0.0 }, .{ r, 0.0, 0.0 },
        .{ 0.0, 0.0, r },  .{ -r, 0.0, 0.0 }, .{ 0.0, 0.0, -r },
    };
    const tris = [_]struct { shade: f32, idx: [3]usize }{
        .{ .shade = 1.00, .idx = .{ 0, 2, 3 } }, .{ .shade = 0.85, .idx = .{ 0, 3, 4 } },
        .{ .shade = 0.72, .idx = .{ 0, 4, 5 } }, .{ .shade = 0.90, .idx = .{ 0, 5, 2 } },
        .{ .shade = 0.62, .idx = .{ 1, 3, 2 } }, .{ .shade = 0.52, .idx = .{ 1, 4, 3 } },
        .{ .shade = 0.45, .idx = .{ 1, 5, 4 } }, .{ .shade = 0.58, .idx = .{ 1, 2, 5 } },
    };
    const tri_first: u32 = @intCast(i_len.*);
    for (tris) |t| {
        const base: u16 = @intCast(v_len.*);
        for (t.idx) |k| {
            verts[v_len.*] = .{ .x = pts[k][0], .y = pts[k][1], .z = pts[k][2], .shade = t.shade };
            v_len.* += 1;
        }
        indices[i_len.* + 0] = base + 0;
        indices[i_len.* + 1] = base + 1;
        indices[i_len.* + 2] = base + 2;
        i_len.* += 3;
    }
    const wb: u16 = @intCast(v_len.*);
    for (pts) |p| {
        verts[v_len.*] = .{ .x = p[0], .y = p[1], .z = p[2], .shade = 1.0 };
        v_len.* += 1;
    }
    const wire_first: u32 = @intCast(i_len.*);
    const edges = [_][2]u16{
        .{ 0, 2 }, .{ 0, 3 }, .{ 0, 4 }, .{ 0, 5 },
        .{ 1, 2 }, .{ 1, 3 }, .{ 1, 4 }, .{ 1, 5 },
        .{ 2, 3 }, .{ 3, 4 }, .{ 4, 5 }, .{ 5, 2 },
    };
    for (edges) |e| {
        indices[i_len.*] = wb + e[0];
        indices[i_len.* + 1] = wb + e[1];
        i_len.* += 2;
    }
    return .{ .tri_first = tri_first, .tri_count = 24, .wire_first = wire_first, .wire_count = 24 };
}

fn appendPyraMesh(verts: []MeshVertex, v_len: *usize, indices: []u16, i_len: *usize) MeshRange {
    const w: f32 = 0.95;
    const yb: f32 = -0.75;
    const ya: f32 = 1.0;
    const pts = [5][3]f32{
        .{ 0.0, ya, 0.0 }, .{ -w, yb, w }, .{ w, yb, w }, .{ w, yb, -w }, .{ -w, yb, -w },
    };
    const sides = [_]struct { shade: f32, idx: [3]usize }{
        .{ .shade = 0.95, .idx = .{ 0, 1, 2 } }, .{ .shade = 0.80, .idx = .{ 0, 2, 3 } },
        .{ .shade = 0.65, .idx = .{ 0, 3, 4 } }, .{ .shade = 0.75, .idx = .{ 0, 4, 1 } },
    };
    const tri_first: u32 = @intCast(i_len.*);
    for (sides) |t| {
        const base: u16 = @intCast(v_len.*);
        for (t.idx) |k| {
            verts[v_len.*] = .{ .x = pts[k][0], .y = pts[k][1], .z = pts[k][2], .shade = t.shade };
            v_len.* += 1;
        }
        indices[i_len.* + 0] = base + 0;
        indices[i_len.* + 1] = base + 1;
        indices[i_len.* + 2] = base + 2;
        i_len.* += 3;
    }
    // Bottom quad
    const bb: u16 = @intCast(v_len.*);
    const b_idx = [4]usize{ 1, 4, 3, 2 };
    for (b_idx) |k| {
        verts[v_len.*] = .{ .x = pts[k][0], .y = pts[k][1], .z = pts[k][2], .shade = 0.45 };
        v_len.* += 1;
    }
    const q_idx = [6]u16{ bb + 0, bb + 1, bb + 2, bb + 2, bb + 3, bb + 0 };
    @memcpy(indices[i_len.* .. i_len.* + 6], &q_idx);
    i_len.* += 6;

    const wb: u16 = @intCast(v_len.*);
    for (pts) |p| {
        verts[v_len.*] = .{ .x = p[0], .y = p[1], .z = p[2], .shade = 1.0 };
        v_len.* += 1;
    }
    const wire_first: u32 = @intCast(i_len.*);
    const edges = [_][2]u16{
        .{ 0, 1 }, .{ 0, 2 }, .{ 0, 3 }, .{ 0, 4 },
        .{ 1, 2 }, .{ 2, 3 }, .{ 3, 4 }, .{ 4, 1 },
    };
    for (edges) |e| {
        indices[i_len.*] = wb + e[0];
        indices[i_len.* + 1] = wb + e[1];
        i_len.* += 2;
    }
    return .{ .tri_first = tri_first, .tri_count = 18, .wire_first = wire_first, .wire_count = 16 };
}

// -----------------------------------------------------------------------------
// Minimal Column-Major Mat4 Helpers
// -----------------------------------------------------------------------------

const Mat4 = [4][4]f32; // mat[col][row]

fn makeVsParams(m: Mat4, p0: [4]f32, p1: [4]f32) VsParams {
    return .{ .m0 = m[0], .m1 = m[1], .m2 = m[2], .m3 = m[3], .p0 = p0, .p1 = p1 };
}

fn mat4Mul(a: Mat4, b: Mat4) Mat4 {
    var out: Mat4 = undefined;
    for (0..4) |col| {
        for (0..4) |row| {
            out[col][row] = a[0][row] * b[col][0] +
                a[1][row] * b[col][1] +
                a[2][row] * b[col][2] +
                a[3][row] * b[col][3];
        }
    }
    return out;
}

fn mat4Perspective(fovy_rad: f32, aspect: f32, near: f32, far: f32) Mat4 {
    const f = 1.0 / @tan(fovy_rad * 0.5);
    const nf = 1.0 / (near - far);
    const zero_to_one = switch (sg.queryBackend()) {
        .GLCORE, .GLES3 => false,
        else => true,
    };
    const m22 = if (zero_to_one) far * nf else (far + near) * nf;
    const m32 = if (zero_to_one) (far * near) * nf else (2.0 * far * near) * nf;
    return .{
        .{ f / aspect, 0.0, 0.0, 0.0 },
        .{ 0.0, f, 0.0, 0.0 },
        .{ 0.0, 0.0, m22, -1.0 },
        .{ 0.0, 0.0, m32, 0.0 },
    };
}

fn mat4LookAt(eye: [3]f32, center: [3]f32, up: [3]f32) Mat4 {
    const fx = center[0] - eye[0];
    const fy = center[1] - eye[1];
    const fz = center[2] - eye[2];
    const fl = @max(1e-6, std.math.sqrt(fx * fx + fy * fy + fz * fz));
    const f = [3]f32{ fx / fl, fy / fl, fz / fl };

    const sx = f[1] * up[2] - f[2] * up[1];
    const sy = f[2] * up[0] - f[0] * up[2];
    const sz = f[0] * up[1] - f[1] * up[0];
    const sl = @max(1e-6, std.math.sqrt(sx * sx + sy * sy + sz * sz));
    const s = [3]f32{ sx / sl, sy / sl, sz / sl };

    const u = [3]f32{
        s[1] * f[2] - s[2] * f[1],
        s[2] * f[0] - s[0] * f[2],
        s[0] * f[1] - s[1] * f[0],
    };

    return .{
        .{ s[0], u[0], -f[0], 0.0 },
        .{ s[1], u[1], -f[1], 0.0 },
        .{ s[2], u[2], -f[2], 0.0 },
        .{
            -(s[0] * eye[0] + s[1] * eye[1] + s[2] * eye[2]),
            -(u[0] * eye[0] + u[1] * eye[1] + u[2] * eye[2]),
            f[0] * eye[0] + f[1] * eye[1] + f[2] * eye[2],
            1.0,
        },
    };
}

fn mat4RotateX(rad: f32) Mat4 {
    const c = @cos(rad);
    const s = @sin(rad);
    return .{
        .{ 1.0, 0.0, 0.0, 0.0 },
        .{ 0.0, c, s, 0.0 },
        .{ 0.0, -s, c, 0.0 },
        .{ 0.0, 0.0, 0.0, 1.0 },
    };
}

fn mat4RotateY(rad: f32) Mat4 {
    const c = @cos(rad);
    const s = @sin(rad);
    return .{
        .{ c, 0.0, -s, 0.0 },
        .{ 0.0, 1.0, 0.0, 0.0 },
        .{ s, 0.0, c, 0.0 },
        .{ 0.0, 0.0, 0.0, 1.0 },
    };
}

fn mat4RotateZ(rad: f32) Mat4 {
    const c = @cos(rad);
    const s = @sin(rad);
    return .{
        .{ c, s, 0.0, 0.0 },
        .{ -s, c, 0.0, 0.0 },
        .{ 0.0, 0.0, 1.0, 0.0 },
        .{ 0.0, 0.0, 0.0, 1.0 },
    };
}
