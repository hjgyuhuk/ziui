const std = @import("std");
const ziui = @import("ziui");
const sg = ziui.sokol.gfx;
const sgl = ziui.sokol.gl;

pub const ShapeKind = enum {
    cube,
    octahedron,
    pyramid,
};

pub const SceneParams = struct {
    shape: ShapeKind = .cube,
    animate: bool = true,
    wireframe: bool = true,
    show_grid: bool = true,
    spin_speed: f32 = 0.85,
    scale: f32 = 1.0,
    accent_hue: f32 = 217.0,
    yaw: f32 = 0.55,
    pitch: f32 = 0.40,
    phase: f32 = 0.0,
};

pub const SceneRenderer = struct {
    depth_pip: sgl.Pipeline = .{},

    pub fn setupPipelines(self: *SceneRenderer) void {
        var pip_desc: sg.PipelineDesc = .{};
        pip_desc.depth = .{
            .write_enabled = true,
            .compare = .LESS_EQUAL,
        };
        pip_desc.cull_mode = .NONE;
        self.depth_pip = sgl.makePipeline(pip_desc);
    }

    pub fn render(
        self: SceneRenderer,
        viewport_px_x: i32,
        viewport_px_y: i32,
        viewport_px_w: i32,
        viewport_px_h: i32,
        params: SceneParams,
    ) void {
        if (viewport_px_w <= 0 or viewport_px_h <= 0) return;

        const aspect = @as(f32, @floatFromInt(viewport_px_w)) / @as(f32, @floatFromInt(viewport_px_h));

        sgl.defaults();
        sgl.viewport(viewport_px_x, viewport_px_y, viewport_px_w, viewport_px_h, true);
        sgl.scissorRect(viewport_px_x, viewport_px_y, viewport_px_w, viewport_px_h, true);
        sgl.loadPipeline(self.depth_pip);

        sgl.matrixModeProjection();
        sgl.loadIdentity();
        sgl.perspective(sgl.asRadians(45.0), aspect, 0.1, 40.0);

        sgl.matrixModeModelview();
        sgl.loadIdentity();
        sgl.lookat(0.0, 2.2, 5.2, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0);

        if (params.show_grid) {
            drawFloorGrid();
        }

        sgl.pushMatrix();
        const bob = @sin(params.phase * 2.0) * 0.12;
        sgl.translate(0.0, bob, 0.0);
        sgl.rotate(params.pitch, 1.0, 0.0, 0.0);
        sgl.rotate(params.yaw, 0.0, 1.0, 0.0);
        sgl.scale(params.scale, params.scale, params.scale);

        const base_color = ziui.Color.fromHsv(params.accent_hue, 0.72, 0.90);
        switch (params.shape) {
            .cube => drawCube(base_color, params.wireframe),
            .octahedron => drawOctahedron(base_color, params.wireframe),
            .pyramid => drawPyramid(base_color, params.wireframe),
        }

        sgl.popMatrix();
    }
};

fn drawFloorGrid() void {
    const extent: i32 = 5;
    const y: f32 = -1.35;

    sgl.beginLines();
    var i: i32 = -extent;
    while (i <= extent) : (i += 1) {
        const fi: f32 = @floatFromInt(i);
        const fext: f32 = @floatFromInt(extent);
        const shade: f32 = if (i == 0) 0.36 else 0.20;
        sgl.c3f(shade, shade + 0.03, shade + 0.08);
        sgl.v3f(fi, y, -fext);
        sgl.v3f(fi, y, fext);
        sgl.v3f(-fext, y, fi);
        sgl.v3f(fext, y, fi);
    }
    sgl.end();
}

fn shaded(c: ziui.Color, factor: f32) ziui.Color {
    return .{
        .r = std.math.clamp(c.r * factor, 0.0, 1.0),
        .g = std.math.clamp(c.g * factor, 0.0, 1.0),
        .b = std.math.clamp(c.b * factor, 0.0, 1.0),
        .a = 1.0,
    };
}

fn drawCube(base: ziui.Color, wireframe: bool) void {
    const s: f32 = 0.85;
    const faces = [_]struct { shade: f32, verts: [4][3]f32 }{
        .{ .shade = 1.00, .verts = .{ .{ -s, s, s }, .{ s, s, s }, .{ s, s, -s }, .{ -s, s, -s } } },
        .{ .shade = 0.50, .verts = .{ .{ -s, -s, -s }, .{ s, -s, -s }, .{ s, -s, s }, .{ -s, -s, s } } },
        .{ .shade = 0.85, .verts = .{ .{ -s, -s, s }, .{ s, -s, s }, .{ s, s, s }, .{ -s, s, s } } },
        .{ .shade = 0.65, .verts = .{ .{ s, -s, -s }, .{ -s, -s, -s }, .{ -s, s, -s }, .{ s, s, -s } } },
        .{ .shade = 0.75, .verts = .{ .{ s, -s, s }, .{ s, -s, -s }, .{ s, s, -s }, .{ s, s, s } } },
        .{ .shade = 0.60, .verts = .{ .{ -s, -s, -s }, .{ -s, -s, s }, .{ -s, s, s }, .{ -s, s, -s } } },
    };

    sgl.beginQuads();
    for (faces) |face| {
        const c = shaded(base, face.shade);
        sgl.c3f(c.r, c.g, c.b);
        for (face.verts) |v| {
            sgl.v3f(v[0], v[1], v[2]);
        }
    }
    sgl.end();

    if (wireframe) {
        const w = s * 1.004;
        const corners = [8][3]f32{
            .{ -w, -w, -w }, .{ w, -w, -w }, .{ w, w, -w }, .{ -w, w, -w },
            .{ -w, -w, w },  .{ w, -w, w },  .{ w, w, w },  .{ -w, w, w },
        };
        const edges = [_][2]usize{
            .{ 0, 1 }, .{ 1, 2 }, .{ 2, 3 }, .{ 3, 0 },
            .{ 4, 5 }, .{ 5, 6 }, .{ 6, 7 }, .{ 7, 4 },
            .{ 0, 4 }, .{ 1, 5 }, .{ 2, 6 }, .{ 3, 7 },
        };
        sgl.beginLines();
        sgl.c3f(0.92, 0.96, 1.0);
        for (edges) |e| {
            sgl.v3f(corners[e[0]][0], corners[e[0]][1], corners[e[0]][2]);
            sgl.v3f(corners[e[1]][0], corners[e[1]][1], corners[e[1]][2]);
        }
        sgl.end();
    }
}

fn drawOctahedron(base: ziui.Color, wireframe: bool) void {
    const r: f32 = 1.2;
    const verts = [6][3]f32{
        .{ 0.0, r, 0.0 },
        .{ 0.0, -r, 0.0 },
        .{ r, 0.0, 0.0 },
        .{ 0.0, 0.0, r },
        .{ -r, 0.0, 0.0 },
        .{ 0.0, 0.0, -r },
    };
    const tris = [_]struct { shade: f32, idx: [3]usize }{
        .{ .shade = 1.00, .idx = .{ 0, 2, 3 } },
        .{ .shade = 0.85, .idx = .{ 0, 3, 4 } },
        .{ .shade = 0.72, .idx = .{ 0, 4, 5 } },
        .{ .shade = 0.90, .idx = .{ 0, 5, 2 } },
        .{ .shade = 0.62, .idx = .{ 1, 3, 2 } },
        .{ .shade = 0.52, .idx = .{ 1, 4, 3 } },
        .{ .shade = 0.45, .idx = .{ 1, 5, 4 } },
        .{ .shade = 0.58, .idx = .{ 1, 2, 5 } },
    };

    sgl.beginTriangles();
    for (tris) |tri| {
        const c = shaded(base, tri.shade);
        sgl.c3f(c.r, c.g, c.b);
        for (tri.idx) |i| {
            sgl.v3f(verts[i][0], verts[i][1], verts[i][2]);
        }
    }
    sgl.end();

    if (wireframe) {
        const edges = [_][2]usize{
            .{ 0, 2 }, .{ 0, 3 }, .{ 0, 4 }, .{ 0, 5 },
            .{ 1, 2 }, .{ 1, 3 }, .{ 1, 4 }, .{ 1, 5 },
            .{ 2, 3 }, .{ 3, 4 }, .{ 4, 5 }, .{ 5, 2 },
        };
        sgl.beginLines();
        sgl.c3f(0.92, 0.96, 1.0);
        for (edges) |e| {
            sgl.v3f(verts[e[0]][0] * 1.005, verts[e[0]][1] * 1.005, verts[e[0]][2] * 1.005);
            sgl.v3f(verts[e[1]][0] * 1.005, verts[e[1]][1] * 1.005, verts[e[1]][2] * 1.005);
        }
        sgl.end();
    }
}

fn drawPyramid(base: ziui.Color, wireframe: bool) void {
    const w: f32 = 1.0;
    const y_base: f32 = -0.8;
    const y_apex: f32 = 1.05;
    const verts = [5][3]f32{
        .{ 0.0, y_apex, 0.0 },
        .{ -w, y_base, w },
        .{ w, y_base, w },
        .{ w, y_base, -w },
        .{ -w, y_base, -w },
    };
    const sides = [_]struct { shade: f32, idx: [3]usize }{
        .{ .shade = 0.95, .idx = .{ 0, 1, 2 } },
        .{ .shade = 0.80, .idx = .{ 0, 2, 3 } },
        .{ .shade = 0.65, .idx = .{ 0, 3, 4 } },
        .{ .shade = 0.75, .idx = .{ 0, 4, 1 } },
    };

    sgl.beginTriangles();
    for (sides) |tri| {
        const c = shaded(base, tri.shade);
        sgl.c3f(c.r, c.g, c.b);
        for (tri.idx) |i| {
            sgl.v3f(verts[i][0], verts[i][1], verts[i][2]);
        }
    }
    sgl.end();

    const bottom_c = shaded(base, 0.45);
    sgl.beginQuads();
    sgl.c3f(bottom_c.r, bottom_c.g, bottom_c.b);
    sgl.v3f(verts[1][0], verts[1][1], verts[1][2]);
    sgl.v3f(verts[4][0], verts[4][1], verts[4][2]);
    sgl.v3f(verts[3][0], verts[3][1], verts[3][2]);
    sgl.v3f(verts[2][0], verts[2][1], verts[2][2]);
    sgl.end();

    if (wireframe) {
        const edges = [_][2]usize{
            .{ 0, 1 }, .{ 0, 2 }, .{ 0, 3 }, .{ 0, 4 },
            .{ 1, 2 }, .{ 2, 3 }, .{ 3, 4 }, .{ 4, 1 },
        };
        sgl.beginLines();
        sgl.c3f(0.92, 0.96, 1.0);
        for (edges) |e| {
            sgl.v3f(verts[e[0]][0] * 1.005, verts[e[0]][1] * 1.005, verts[e[0]][2] * 1.005);
            sgl.v3f(verts[e[1]][0] * 1.005, verts[e[1]][1] * 1.005, verts[e[1]][2] * 1.005);
        }
        sgl.end();
    }
}
