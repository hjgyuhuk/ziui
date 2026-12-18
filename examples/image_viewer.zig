const std = @import("std");
const ziui = @import("ziui");
const zigimg = @import("zigimg");

const win = ziui.window;
const sg = ziui.sokol.gfx;
const sgl = ziui.sokol.gl;
const slog = ziui.sokol.log;

const LoadedImage = struct {
    image: sg.Image = .{},
    view: sg.View = .{},
    width: i32 = 0,
    height: i32 = 0,
    orig_format_name: [24]u8 = undefined,
    orig_format_len: usize = 0,
    byte_size: usize = 0,
    frame_count: usize = 1,
    from_file: bool = false,
    src_path_buf: [256]u8 = undefined,
    src_path_len: usize = 0,
    valid: bool = false,

    fn formatSlice(self: *const LoadedImage) []const u8 {
        return self.orig_format_name[0..self.orig_format_len];
    }

    fn srcPathSlice(self: *const LoadedImage) []const u8 {
        return self.src_path_buf[0..self.src_path_len];
    }

    fn destroy(self: *LoadedImage) void {
        if (!self.valid) return;
        if (self.view.id != 0) sg.destroyView(self.view);
        if (self.image.id != 0) sg.destroyImage(self.image);
        self.view = .{};
        self.image = .{};
        self.valid = false;
    }
};

const PendingAction = enum {
    none,
    load_sample,
    load_path,
    export_png,
};

const ViewerState = struct {
    io: std.Io = undefined,
    pass_action: sg.PassAction = .{},
    ui_ctx: ziui.Context = .{},
    alpha_pip: sgl.Pipeline = .{},
    smp_linear: sg.Sampler = .{},
    smp_nearest: sg.Sampler = .{},
    smp_repeat: sg.Sampler = .{},
    checker_img: sg.Image = .{},
    checker_view: sg.View = .{},

    sidebar_width: f32 = 304.0,
    loaded: LoadedImage = .{},
    pending_action: PendingAction = .none,
    path_buf: [256]u8 = undefined,
    path_len: usize = 0,
    export_path_buf: [256]u8 = undefined,
    export_path_len: usize = 0,
    status_buf: [96]u8 = undefined,
    status_len: usize = 0,
    status_tone: ziui.Tone = .neutral,

    zoom: f32 = 1.0,
    pan_x: f32 = 0.0,
    pan_y: f32 = 0.0,
    filter_mode: usize = 0, // 0 = Linear, 1 = Nearest
    show_checker: bool = true,
    show_border: bool = true,
    show_info: bool = false,
    dragging_pan: bool = false,
    fit_on_next_frame: bool = true,
    redraw_cooldown: f32 = 0.5,
    caret_blink_accum: f32 = 0.0,

    // Crop selection state (image pixel coordinates)
    crop_mode: bool = false,
    dragging_crop: bool = false,
    has_crop: bool = false,
    crop_anchor_x: i32 = 0,
    crop_anchor_y: i32 = 0,
    crop_x: i32 = 0,
    crop_y: i32 = 0,
    crop_w: i32 = 0,
    crop_h: i32 = 0,
};

var state: ViewerState = .{};

fn setStatus(msg: []const u8, tone: ziui.Tone) void {
    const n = @min(msg.len, state.status_buf.len);
    @memcpy(state.status_buf[0..n], msg[0..n]);
    state.status_len = n;
    state.status_tone = tone;
}

fn setPathText(path: []const u8) void {
    const n = @min(path.len, state.path_buf.len);
    @memcpy(state.path_buf[0..n], path[0..n]);
    state.path_len = n;
    suggestExportPath(path);
}

fn setExportPathText(path: []const u8) void {
    const n = @min(path.len, state.export_path_buf.len);
    @memcpy(state.export_path_buf[0..n], path[0..n]);
    state.export_path_len = n;
}

fn suggestExportPath(src_path: []const u8) void {
    const trimmed = std.mem.trim(u8, src_path, " \t\r\n\"'");
    if (trimmed.len == 0) {
        setExportPathText("cropped.png");
        return;
    }
    const stem = if (std.mem.lastIndexOfScalar(u8, trimmed, '.')) |dot| blk: {
        const slash = std.mem.lastIndexOfScalar(u8, trimmed, '/') orelse 0;
        break :blk if (dot > slash) trimmed[0..dot] else trimmed;
    } else trimmed;
    var tmp: [256]u8 = undefined;
    setExportPathText(ziui.formatLabel(&tmp, "{s}_crop.png", .{stem}, "cropped.png"));
}

fn clearCrop() void {
    state.has_crop = false;
    state.dragging_crop = false;
    state.crop_x = 0;
    state.crop_y = 0;
    state.crop_w = 0;
    state.crop_h = 0;
}

fn uploadRgbaPixels(
    width: usize,
    height: usize,
    rgba_bytes: []const u8,
    orig_fmt: []const u8,
    frame_count: usize,
    src_path: ?[]const u8,
) void {
    state.loaded.destroy();
    clearCrop();

    const w: i32 = @intCast(width);
    const h: i32 = @intCast(height);
    const img = sg.makeImage(.{
        .width = w,
        .height = h,
        .pixel_format = .RGBA8,
        .data = sg.asRange(rgba_bytes),
        .label = "viewer-image",
    });
    const view = sg.makeView(.{
        .texture = .{ .image = img },
        .label = "viewer-image-view",
    });

    state.loaded.image = img;
    state.loaded.view = view;
    state.loaded.width = w;
    state.loaded.height = h;
    state.loaded.byte_size = rgba_bytes.len;
    state.loaded.frame_count = @max(1, frame_count);
    const fn_len = @min(orig_fmt.len, state.loaded.orig_format_name.len);
    @memcpy(state.loaded.orig_format_name[0..fn_len], orig_fmt[0..fn_len]);
    state.loaded.orig_format_len = fn_len;
    if (src_path) |p| {
        const pn = @min(p.len, state.loaded.src_path_buf.len);
        @memcpy(state.loaded.src_path_buf[0..pn], p[0..pn]);
        state.loaded.src_path_len = pn;
        state.loaded.from_file = true;
    } else {
        state.loaded.src_path_len = 0;
        state.loaded.from_file = false;
    }
    state.loaded.valid = true;

    state.pan_x = 0.0;
    state.pan_y = 0.0;
    state.fit_on_next_frame = true;
}

fn createSampleImage(alloc: std.mem.Allocator) !zigimg.Image {
    const w: usize = 512;
    const h: usize = 512;
    const img = try zigimg.Image.create(alloc, w, h, .rgba32);
    const pixels = img.pixels.rgba32;
    for (0..h) |y| {
        for (0..w) |x| {
            const fx = @as(f32, @floatFromInt(x)) / @as(f32, @floatFromInt(w - 1));
            const fy = @as(f32, @floatFromInt(y)) / @as(f32, @floatFromInt(h - 1));
            const dx = fx - 0.5;
            const dy = fy - 0.5;
            const dist = @sqrt(dx * dx + dy * dy);
            const ring = @sin(dist * 42.0) * 0.5 + 0.5;

            const in_circle = dist < 0.44;
            const alpha: u8 = if (in_circle) 255 else if (dist < 0.46) 140 else 0;
            pixels[y * w + x] = .{
                .r = @intFromFloat(std.math.clamp((fx * 0.65 + ring * 0.35) * 255.0, 0.0, 255.0)),
                .g = @intFromFloat(std.math.clamp((fy * 0.60 + (1.0 - ring) * 0.35) * 255.0, 0.0, 255.0)),
                .b = @intFromFloat(std.math.clamp((0.85 - dist * 0.7) * 255.0, 0.0, 255.0)),
                .a = alpha,
            };
        }
    }
    return img;
}

const DecodedImage = struct {
    img: zigimg.Image,
    orig_format_name: []const u8,
    frame_count: usize,
};

fn decodeImageAsRgba32(alloc: std.mem.Allocator, path: []const u8) !DecodedImage {
    var read_buf: [zigimg.io.DEFAULT_BUFFER_SIZE]u8 = undefined;
    var img = try zigimg.Image.fromFilePath(alloc, state.io, path, &read_buf);
    errdefer img.deinit(alloc);

    const orig_fmt_name = @tagName(img.pixelFormat());
    const frames = if (img.isAnimation()) img.animation.frames.items.len else 1;

    if (img.pixelFormat() != .rgba32) {
        img.convert(alloc, .rgba32) catch {
            var converted = try zigimg.Image.create(alloc, img.width, img.height, .rgba32);
            errdefer converted.deinit(alloc);
            var it = img.iterator();
            var idx: usize = 0;
            while (it.next()) |c| : (idx += 1) {
                converted.pixels.rgba32[idx] = c.to.color(zigimg.color.Rgba32);
            }
            img.deinit(alloc);
            return .{ .img = converted, .orig_format_name = orig_fmt_name, .frame_count = frames };
        };
    }
    return .{ .img = img, .orig_format_name = orig_fmt_name, .frame_count = frames };
}

fn exportCroppedPng() void {
    if (!state.loaded.valid) {
        setStatus("No image", .warning);
        return;
    }
    const out_path = std.mem.trim(u8, state.export_path_buf[0..state.export_path_len], " \t\r\n\"'");
    if (out_path.len == 0) {
        setStatus("Empty export path", .warning);
        return;
    }

    const alloc = std.heap.c_allocator;
    // Decode on demand so CPU pixel memory stays 0 while viewing large images
    var src_img = if (state.loaded.from_file) blk: {
        const decoded = decodeImageAsRgba32(alloc, state.loaded.srcPathSlice()) catch |err| {
            var msg: [96]u8 = undefined;
            setStatus(ziui.formatLabel(&msg, "Read err: {s}", .{@errorName(err)}, "Read failed"), .danger);
            return;
        };
        break :blk decoded.img;
    } else createSampleImage(alloc) catch {
        setStatus("Alloc failed", .danger);
        return;
    };
    defer src_img.deinit(alloc);

    var write_buf: [zigimg.io.DEFAULT_BUFFER_SIZE]u8 = undefined;
    if (state.has_crop and state.crop_w > 0 and state.crop_h > 0) {
        const box = zigimg.Image.Editor.Box{
            .x = @intCast(@max(0, state.crop_x)),
            .y = @intCast(@max(0, state.crop_y)),
            .width = @intCast(state.crop_w),
            .height = @intCast(state.crop_h),
        };
        var cropped = src_img.crop(alloc, box) catch {
            setStatus("Crop failed", .danger);
            return;
        };
        defer cropped.deinit(alloc);

        cropped.writeToFilePath(alloc, state.io, out_path, &write_buf, .{ .png = .{} }) catch |err| {
            var msg: [96]u8 = undefined;
            setStatus(ziui.formatLabel(&msg, "Export err: {s}", .{@errorName(err)}, "Export failed"), .danger);
            return;
        };
    } else {
        src_img.writeToFilePath(alloc, state.io, out_path, &write_buf, .{ .png = .{} }) catch |err| {
            var msg: [96]u8 = undefined;
            setStatus(ziui.formatLabel(&msg, "Export err: {s}", .{@errorName(err)}, "Export failed"), .danger);
            return;
        };
    }

    setStatus("PNG Exported", .success);
}

fn loadProceduralSample() void {
    const alloc = std.heap.c_allocator;
    var img = createSampleImage(alloc) catch {
        setStatus("Alloc failed", .danger);
        return;
    };
    defer img.deinit(alloc);

    uploadRgbaPixels(img.width, img.height, img.rawBytes(), "rgba32 (sample)", 1, null);
    setStatus("Sample ready", .accent);
}

fn loadImageFromPath(raw_path: []const u8) void {
    const path = std.mem.trim(u8, raw_path, " \t\r\n\"'");
    if (path.len == 0) {
        setStatus("Empty path", .warning);
        return;
    }

    const alloc = std.heap.c_allocator;
    var decoded = decodeImageAsRgba32(alloc, path) catch |err| {
        var msg_buf: [96]u8 = undefined;
        setStatus(ziui.formatLabel(&msg_buf, "Open failed: {s}", .{@errorName(err)}, "Open failed"), .danger);
        return;
    };
    defer decoded.img.deinit(alloc);

    uploadRgbaPixels(decoded.img.width, decoded.img.height, decoded.img.rawBytes(), decoded.orig_format_name, decoded.frame_count, path);
    setStatus("Loaded", .success);
}

fn fitImageToCanvas(canvas_rect: ziui.Rect) void {
    if (!state.loaded.valid or canvas_rect.w <= 32.0 or canvas_rect.h <= 32.0) return;
    const iw: f32 = @floatFromInt(state.loaded.width);
    const ih: f32 = @floatFromInt(state.loaded.height);
    if (iw <= 0.0 or ih <= 0.0) return;

    const pad: f32 = 40.0;
    const scale_x = (canvas_rect.w - pad * 2.0) / iw;
    const scale_y = (canvas_rect.h - pad * 2.0) / ih;
    state.zoom = std.math.clamp(@min(scale_x, scale_y), 0.05, 8.0);
    state.pan_x = 0.0;
    state.pan_y = 0.0;
}

fn init() void {
    sg.setup(.{
        .environment = win.environment(),
        .logger = .{ .func = slog.func },
    });

    sgl.setup(.{
        .max_vertices = 16384,
        .max_commands = 512,
        .logger = .{ .func = slog.func },
    });

    state.pass_action.colors[0] = .{
        .load_action = .CLEAR,
        .clear_value = .{ .r = 0.055, .g = 0.067, .b = 0.086, .a = 1.0 },
    };

    var pip_desc: sg.PipelineDesc = .{};
    pip_desc.colors[0].blend = .{
        .enabled = true,
        .src_factor_rgb = .SRC_ALPHA,
        .dst_factor_rgb = .ONE_MINUS_SRC_ALPHA,
        .src_factor_alpha = .ONE,
        .dst_factor_alpha = .ONE_MINUS_SRC_ALPHA,
    };
    state.alpha_pip = sgl.makePipeline(pip_desc);

    state.smp_linear = sg.makeSampler(.{
        .min_filter = .LINEAR,
        .mag_filter = .LINEAR,
        .wrap_u = .CLAMP_TO_EDGE,
        .wrap_v = .CLAMP_TO_EDGE,
        .label = "viewer-linear",
    });
    state.smp_nearest = sg.makeSampler(.{
        .min_filter = .NEAREST,
        .mag_filter = .NEAREST,
        .wrap_u = .CLAMP_TO_EDGE,
        .wrap_v = .CLAMP_TO_EDGE,
        .label = "viewer-nearest",
    });
    state.smp_repeat = sg.makeSampler(.{
        .min_filter = .NEAREST,
        .mag_filter = .NEAREST,
        .wrap_u = .REPEAT,
        .wrap_v = .REPEAT,
        .label = "viewer-checker-repeat",
    });

    // 2x2 RGBA8 checkerboard texture (1 quad renders any size checkerboard)
    const checker_pixels = [16]u8{
        56, 59, 64, 255, 36, 38, 42, 255,
        36, 38, 42, 255, 56, 59, 64, 255,
    };
    state.checker_img = sg.makeImage(.{
        .width = 2,
        .height = 2,
        .pixel_format = .RGBA8,
        .data = sg.asRange(&checker_pixels),
        .label = "viewer-checker-img",
    });
    state.checker_view = sg.makeView(.{
        .texture = .{ .image = state.checker_img },
        .label = "viewer-checker-view",
    });

    ziui.setMaxDrawables(2);
    state.ui_ctx.setupResources(win.dpiScale());

    if (state.path_len > 0) {
        loadImageFromPath(state.path_buf[0..state.path_len]);
    } else {
        setExportPathText("cropped.png");
        loadProceduralSample();
    }
}

fn frame() void {
    const dt: f32 = @floatCast(std.math.clamp(win.frameDuration(), 0.0, 0.1));

    // Wake immediately on deferred actions, dragging, or native IME activity
    if (state.pending_action != .none or state.dragging_pan or state.dragging_crop or ziui.Context.hasPendingImeActivity()) {
        state.redraw_cooldown = 0.45;
    }

    // When a text input is focused, redraw only at 2 Hz for caret blink unless typing
    if (state.ui_ctx.isKeyboardCaptured() and state.redraw_cooldown <= 0.0) {
        state.caret_blink_accum += dt;
        if (state.caret_blink_accum >= 0.45) {
            state.caret_blink_accum = 0.0;
            state.ui_ctx.blink_time += 0.45;
            state.redraw_cooldown = 0.02;
        }
    }

    // Idle fast-path: skip UI rebuild and Metal swapchain pass when completely idle
    if (state.redraw_cooldown <= 0.0) {
        return;
    }
    state.redraw_cooldown = @max(0.0, state.redraw_cooldown - dt);

    // Process deferred texture swaps BEFORE recording any sgl commands using state.loaded.view
    switch (state.pending_action) {
        .none => {},
        .load_sample => {
            state.pending_action = .none;
            loadProceduralSample();
        },
        .load_path => {
            state.pending_action = .none;
            loadImageFromPath(state.path_buf[0..state.path_len]);
        },
        .export_png => {
            state.pending_action = .none;
            exportCroppedPng();
        },
    }

    const dpi = @max(1.0, win.dpiScale());
    const fb_w = win.width();
    const fb_h = win.height();
    const logical_w = win.widthf() / dpi;
    const logical_h = win.heightf() / dpi;

    const csd_h: f32 = if (win.usesClientSideDecoration()) ziui.widgets.layout.csd_titlebar_height else 0.0;
    const panel_w = std.math.clamp(state.sidebar_width, 230.0, @max(230.0, logical_w * 0.6));
    const splitter_w: f32 = 6.0;
    const canvas_rect = ziui.Rect{
        .x = panel_w + splitter_w,
        .y = csd_h,
        .w = @max(0.0, logical_w - panel_w - splitter_w),
        .h = @max(0.0, logical_h - csd_h),
    };

    if (state.fit_on_next_frame and canvas_rect.w > 64.0 and canvas_rect.h > 64.0) {
        fitImageToCanvas(canvas_rect);
        state.fit_on_next_frame = false;
    }

    const bg = state.ui_ctx.theme.canvas_bg;
    state.pass_action.colors[0].clear_value = .{ .r = bg.r, .g = bg.g, .b = bg.b, .a = 1.0 };

    // 1) Draw image viewport in right half
    renderImageCanvas(canvas_rect, dpi, fb_w, fb_h);

    // 2) Build & render ziui sidebar (with optional CSD title bar on GNOME Wayland)
    state.ui_ctx.beginFrame(fb_w, fb_h, logical_w, logical_h, dt);
    if (csd_h > 0.0) {
        state.ui_ctx.beginColumn("viewer_shell", .{ .size_x = .{ .grow = 1.0 }, .size_y = .{ .grow = 1.0 } });
        _ = state.ui_ctx.windowTitleBar("viewer_csd_bar", "ziui + zigimg Image Viewer");
        state.ui_ctx.beginRow("viewer_body", .{ .size_x = .{ .grow = 1.0 }, .size_y = .{ .grow = 1.0 } });
        buildSidebar(&state.ui_ctx, panel_w, logical_w, canvas_rect);
        state.ui_ctx.endContainer();
        state.ui_ctx.endContainer();
    } else {
        buildSidebar(&state.ui_ctx, panel_w, logical_w, canvas_rect);
    }

    // Pan or crop-select when dragging on canvas (not captured by UI)
    if (state.ui_ctx.input.mouse_pressed and
        !state.ui_ctx.isPointerCaptured() and
        canvas_rect.containsPoint(state.ui_ctx.input.mouse_x, state.ui_ctx.input.mouse_y))
    {
        if (state.crop_mode and state.loaded.valid) {
            const pt = screenToImagePixel(canvas_rect, state.ui_ctx.input.mouse_x, state.ui_ctx.input.mouse_y);
            state.dragging_crop = true;
            state.has_crop = true;
            state.crop_anchor_x = pt[0];
            state.crop_anchor_y = pt[1];
            state.crop_x = pt[0];
            state.crop_y = pt[1];
            state.crop_w = 0;
            state.crop_h = 0;
        } else {
            state.dragging_pan = true;
        }
    }
    if (!state.ui_ctx.input.mouse_down) {
        state.dragging_pan = false;
        if (state.dragging_crop) {
            state.dragging_crop = false;
            if (state.crop_w < 2 or state.crop_h < 2) {
                clearCrop();
            }
        }
    }
    if (state.dragging_pan) {
        state.pan_x += state.ui_ctx.input.mouseDeltaX();
        state.pan_y += state.ui_ctx.input.mouseDeltaY();
    } else if (state.dragging_crop and state.loaded.valid) {
        const pt = screenToImagePixel(canvas_rect, state.ui_ctx.input.mouse_x, state.ui_ctx.input.mouse_y);
        const x0 = @min(state.crop_anchor_x, pt[0]);
        const y0 = @min(state.crop_anchor_y, pt[1]);
        const x1 = @max(state.crop_anchor_x, pt[0]);
        const y1 = @max(state.crop_anchor_y, pt[1]);
        state.crop_x = x0;
        state.crop_y = y0;
        state.crop_w = x1 - x0;
        state.crop_h = y1 - y0;
    }

    renderCanvasOverlay(&state.ui_ctx, canvas_rect);
    state.ui_ctx.endFrame();
    if (state.ui_ctx.needsRedraw()) {
        state.redraw_cooldown = @max(state.redraw_cooldown, 0.05);
    }

    // 3) Submit GPU pass
    sg.beginPass(.{
        .action = state.pass_action,
        .swapchain = win.swapchain(),
    });
    sgl.draw();
    state.ui_ctx.render();
    sg.endPass();
    sg.commit();
}

fn renderImageCanvas(canvas_rect: ziui.Rect, dpi: f32, fb_w: i32, fb_h: i32) void {
    const vp_x: i32 = @intFromFloat(@round(canvas_rect.x * dpi));
    const vp_y: i32 = @intFromFloat(@round(canvas_rect.y * dpi));
    const vp_w: i32 = @max(0, fb_w - vp_x);
    const vp_h: i32 = @max(0, fb_h - vp_y);
    if (vp_w <= 0 or vp_h <= 0) return;

    sgl.defaults();
    sgl.viewport(vp_x, vp_y, vp_w, vp_h, true);
    sgl.scissorRect(vp_x, vp_y, vp_w, vp_h, true);
    sgl.loadPipeline(state.alpha_pip);
    sgl.matrixModeProjection();
    sgl.ortho(0.0, canvas_rect.w, canvas_rect.h, 0.0, -1.0, 1.0);
    sgl.matrixModeModelview();
    sgl.loadIdentity();

    if (!state.loaded.valid) return;

    const draw_w = @as(f32, @floatFromInt(state.loaded.width)) * state.zoom;
    const draw_h = @as(f32, @floatFromInt(state.loaded.height)) * state.zoom;
    const x0 = (canvas_rect.w - draw_w) * 0.5 + state.pan_x;
    const y0 = (canvas_rect.h - draw_h) * 0.5 + state.pan_y;
    const x1 = x0 + draw_w;
    const y1 = y0 + draw_h;

    if (state.show_checker) {
        drawCheckerboard(x0, y0, draw_w, draw_h);
    }

    // Draw textured image quad
    const smp = if (state.filter_mode == 0) state.smp_linear else state.smp_nearest;
    sgl.enableTexture();
    sgl.texture(state.loaded.view, smp);
    sgl.beginQuads();
    sgl.c4f(1.0, 1.0, 1.0, 1.0);
    sgl.v2fT2f(x0, y0, 0.0, 0.0);
    sgl.v2fT2f(x1, y0, 1.0, 0.0);
    sgl.v2fT2f(x1, y1, 1.0, 1.0);
    sgl.v2fT2f(x0, y1, 0.0, 1.0);
    sgl.end();
    sgl.disableTexture();

    if (state.show_border) {
        sgl.beginLineStrip();
        sgl.c4f(0.35, 0.42, 0.52, 0.9);
        sgl.v2f(x0, y0);
        sgl.v2f(x1, y0);
        sgl.v2f(x1, y1);
        sgl.v2f(x0, y1);
        sgl.v2f(x0, y0);
        sgl.end();
    }

    if (state.has_crop and state.crop_w > 0 and state.crop_h > 0) {
        drawCropOverlay(x0, y0, x1, y1);
    }
}

fn screenToImagePixel(canvas_rect: ziui.Rect, mouse_x: f32, mouse_y: f32) [2]i32 {
    const draw_w = @as(f32, @floatFromInt(state.loaded.width)) * state.zoom;
    const draw_h = @as(f32, @floatFromInt(state.loaded.height)) * state.zoom;
    const img_x0 = canvas_rect.x + (canvas_rect.w - draw_w) * 0.5 + state.pan_x;
    const img_y0 = canvas_rect.y + (canvas_rect.h - draw_h) * 0.5 + state.pan_y;

    const px_f = (mouse_x - img_x0) / state.zoom;
    const py_f = (mouse_y - img_y0) / state.zoom;
    const px = std.math.clamp(@as(i32, @intFromFloat(@round(px_f))), 0, state.loaded.width);
    const py = std.math.clamp(@as(i32, @intFromFloat(@round(py_f))), 0, state.loaded.height);
    return .{ px, py };
}

fn drawDimRect(rx0: f32, ry0: f32, rx1: f32, ry1: f32) void {
    if (rx1 <= rx0 or ry1 <= ry0) return;
    sgl.beginQuads();
    sgl.c4f(0.0, 0.0, 0.0, 0.56);
    sgl.v2f(rx0, ry0);
    sgl.v2f(rx1, ry0);
    sgl.v2f(rx1, ry1);
    sgl.v2f(rx0, ry1);
    sgl.end();
}

fn drawCropOverlay(img_x0: f32, img_y0: f32, img_x1: f32, img_y1: f32) void {
    const cx0 = img_x0 + @as(f32, @floatFromInt(state.crop_x)) * state.zoom;
    const cy0 = img_y0 + @as(f32, @floatFromInt(state.crop_y)) * state.zoom;
    const cx1 = cx0 + @as(f32, @floatFromInt(state.crop_w)) * state.zoom;
    const cy1 = cy0 + @as(f32, @floatFromInt(state.crop_h)) * state.zoom;

    // 4 outer dim bands around crop selection
    drawDimRect(img_x0, img_y0, img_x1, cy0); // top
    drawDimRect(img_x0, cy1, img_x1, img_y1); // bottom
    drawDimRect(img_x0, cy0, cx0, cy1); // left
    drawDimRect(cx1, cy0, img_x1, cy1); // right

    // Accent selection border
    sgl.beginLineStrip();
    sgl.c4f(0.38, 0.65, 0.98, 1.0);
    sgl.v2f(cx0, cy0);
    sgl.v2f(cx1, cy0);
    sgl.v2f(cx1, cy1);
    sgl.v2f(cx0, cy1);
    sgl.v2f(cx0, cy0);
    sgl.end();

    // 4 corner ticks
    const h: f32 = 3.0;
    const corners = [4][2]f32{ .{ cx0, cy0 }, .{ cx1, cy0 }, .{ cx1, cy1 }, .{ cx0, cy1 } };
    sgl.beginQuads();
    sgl.c4f(0.95, 0.97, 1.0, 1.0);
    for (corners) |c| {
        sgl.v2f(c[0] - h, c[1] - h);
        sgl.v2f(c[0] + h, c[1] - h);
        sgl.v2f(c[0] + h, c[1] + h);
        sgl.v2f(c[0] - h, c[1] + h);
    }
    sgl.end();
}

fn drawCheckerboard(x0: f32, y0: f32, w: f32, h: f32) void {
    const tile_pair: f32 = 32.0; // 2x2 pixels = 2 tiles of 16px
    const uv_x = w / tile_pair;
    const uv_y = h / tile_pair;

    sgl.enableTexture();
    sgl.texture(state.checker_view, state.smp_repeat);
    sgl.beginQuads();
    sgl.c4f(1.0, 1.0, 1.0, 1.0);
    sgl.v2fT2f(x0, y0, 0.0, 0.0);
    sgl.v2fT2f(x0 + w, y0, uv_x, 0.0);
    sgl.v2fT2f(x0 + w, y0 + h, uv_x, uv_y);
    sgl.v2fT2f(x0, y0 + h, 0.0, uv_y);
    sgl.end();
    sgl.disableTexture();
}

fn buildSidebar(ctx: *ziui.Context, panel_w: f32, logical_w: f32, canvas_rect: ziui.Rect) void {
    ctx.beginColumn("sidebar", .{
        .size_x = .{ .pixels = panel_w },
        .size_y = .{ .grow = 1.0 },
        .padding = 14.0,
        .gap = 8.0,
        .draw_bg = true,
    });

    ctx.beginRow("title_row", .{ .size_y = .{ .pixels = 24.0 }, .gap = 8.0 });
    ctx.label("title", "ziui Image Viewer", .title, false);
    ctx.badge("status_badge", state.status_buf[0..state.status_len], state.status_tone);
    ctx.endContainer();

    ctx.beginRow("theme_row", .{ .size_y = .{ .pixels = 28.0 }, .gap = 8.0 });
    var theme_idx: usize = if (ctx.theme_mode == .dark) 0 else 1;
    const theme_labels = [_][]const u8{ "Dark Theme", "Light Theme" };
    if (ctx.segmented("theme_seg", &theme_labels, &theme_idx)) {
        ctx.setThemeMode(if (theme_idx == 0) .dark else .light);
    }
    ctx.endContainer();

    ctx.separator("sep_top");

    ctx.beginScrollArea("viewer_scroll", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .grow = 1.0 },
        .gap = 8.0,
    });

    // File section
    ctx.section("OPEN IMAGE (OR DRAG & DROP)");
    _ = ctx.textInput("File Path", &state.path_buf, &state.path_len);

    ctx.beginRow("open_row", .{ .size_y = .{ .pixels = 28.0 }, .gap = 8.0 });
    if (ctx.button("Load", true)) {
        state.pending_action = .load_path;
    }
    if (ctx.button("Sample", false)) {
        state.pending_action = .load_sample;
    }
    ctx.endContainer();

    ctx.separator("sep_view");

    // View controls
    ctx.section("VIEWPORT");
    _ = ctx.slider("Zoom", &state.zoom, 0.1, 8.0);

    ctx.beginRow("zoom_row", .{ .size_y = .{ .pixels = 28.0 }, .gap = 8.0 });
    if (ctx.button("Fit", false)) fitImageToCanvas(canvas_rect);
    ctx.tooltip("Fit image to viewport [F]");
    if (ctx.button("100%", false)) {
        state.zoom = 1.0;
        state.pan_x = 0.0;
        state.pan_y = 0.0;
    }
    ctx.tooltip("Reset zoom to 100% [1]");
    if (ctx.button("-", false)) state.zoom = std.math.clamp(state.zoom / 1.25, 0.1, 8.0);
    ctx.tooltip("Zoom out [-]");
    if (ctx.button("+", false)) state.zoom = std.math.clamp(state.zoom * 1.25, 0.1, 8.0);
    ctx.tooltip("Zoom in [+]");
    ctx.endContainer();

    const filters = [_][]const u8{ "Linear", "Nearest" };
    _ = ctx.segmented("filter_seg", &filters, &state.filter_mode);

    _ = ctx.checkbox("Transparent Checkerboard", &state.show_checker);
    _ = ctx.checkbox("Image Border", &state.show_border);

    ctx.separator("sep_crop");

    // Crop & Export PNG
    ctx.section("CROP & EXPORT PNG");
    _ = ctx.toggle("Crop Mode [C]", &state.crop_mode);

    var buf_sel: [40]u8 = undefined;
    const sel_str = if (state.has_crop and state.crop_w > 0 and state.crop_h > 0)
        ziui.formatLabel(&buf_sel, "{d}x{d} @ ({d},{d})", .{ state.crop_w, state.crop_h, state.crop_x, state.crop_y }, "--")
    else if (state.loaded.valid)
        ziui.formatLabel(&buf_sel, "Full ({d}x{d})", .{ state.loaded.width, state.loaded.height }, "--")
    else
        "--";
    ctx.metricRow("Selection", sel_str);

    _ = ctx.textInput("Output PNG Path", &state.export_path_buf, &state.export_path_len);

    ctx.beginRow("export_row", .{ .size_y = .{ .pixels = 28.0 }, .gap = 8.0 });
    if (ctx.button("Export PNG", true)) {
        state.pending_action = .export_png;
    }
    if (ctx.button("Reset Crop", false)) {
        clearCrop();
    }
    ctx.endContainer();

    ctx.separator("sep_info");

    // Metadata & embedded thumbnail
    _ = ctx.collapsibleHeader("Image Info", &state.show_info);
    if (state.show_info) {
        if (state.loaded.valid) {
            const iw: f32 = @floatFromInt(@max(1, state.loaded.width));
            const ih: f32 = @floatFromInt(@max(1, state.loaded.height));
            const max_w = @max(64.0, panel_w - 56.0);
            const max_h: f32 = 104.0;
            const scale = @min(max_w / iw, max_h / ih);
            const thumb_w = @max(24.0, @round(iw * scale));
            const thumb_h = @max(24.0, @round(ih * scale));

            ctx.beginCard("info_card", .fit);
            ctx.image("thumb_preview", state.loaded.view, state.smp_linear, .{ .pixels = thumb_w }, .{ .pixels = thumb_h }, true);
            ctx.tooltip("Live RGBA8 thumbnail via ctx.image()");

            var buf_dim: [32]u8 = undefined;
            ctx.metricRow("Dimensions", ziui.formatLabel(&buf_dim, "{d} x {d}", .{ state.loaded.width, state.loaded.height }, "--"));
            ctx.metricRow("Source Format", state.loaded.formatSlice());

            var buf_mem: [32]u8 = undefined;
            const kb = @as(f32, @floatFromInt(state.loaded.byte_size)) / 1024.0;
            ctx.metricRow("RGBA Buffer", ziui.formatLabel(&buf_mem, "{d:.1} KB", .{kb}, "--"));

            var buf_zoom: [24]u8 = undefined;
            ctx.metricRow("Zoom", ziui.formatLabel(&buf_zoom, "{d:.0}%", .{state.zoom * 100.0}, "--"));

            var buf_frames: [24]u8 = undefined;
            ctx.metricRow("Frames", ziui.formatLabel(&buf_frames, "{d}", .{state.loaded.frame_count}, "1"));
            ctx.endContainer();
        } else {
            ctx.beginCard("info_card", .fit);
            ctx.label("empty_info", "No image loaded", .body, true);
            ctx.endContainer();
        }
    }

    ctx.endScrollArea();
    ctx.label("hint_keys", "[C] Crop  [F] Fit  [1] 100%", .caption, true);
    ctx.endContainer();

    _ = ctx.verticalSplitter("viewer_splitter", &state.sidebar_width, 230.0, @max(260.0, logical_w * 0.6));
}

fn renderCanvasOverlay(ctx: *ziui.Context, canvas_rect: ziui.Rect) void {
    if (canvas_rect.w < 180.0 or canvas_rect.h < 80.0) return;

    const hint_x = canvas_rect.x + 16.0;
    const hint_y = canvas_rect.y + canvas_rect.h - 24.0;
    const text: []const u8 = if (state.dragging_crop)
        "Selecting crop region..."
    else if (state.crop_mode)
        "Crop mode: drag on image to select region  |  [C] Exit"
    else if (state.dragging_pan)
        "Panning..."
    else
        "Drop image file here  |  Drag to pan  |  Scroll to zoom";
    ctx.drawOverlayText(.caption, hint_x, hint_y, text, ctx.theme.text_muted);
}

fn event(ev: *const ziui.Event) void {
    state.ui_ctx.handleEvent(ev);
    state.redraw_cooldown = 0.45;

    switch (ev.kind) {
        .files_dropped => {
            if (win.getNumDroppedFiles() > 0) {
                const dropped = win.getDroppedFilePath(0);
                setPathText(dropped);
                state.pending_action = .load_path;
            }
        },
        .mouse_scroll => {
            const over_canvas = state.ui_ctx.input.mouse_x > state.sidebar_width + 6.0;
            if (over_canvas and !state.ui_ctx.isPointerCaptured() and @abs(ev.scroll_y) > 0.001) {
                const factor: f32 = if (ev.scroll_y > 0.0) 1.12 else (1.0 / 1.12);
                state.zoom = std.math.clamp(state.zoom * factor, 0.05, 8.0);
            }
        },
        .key_down => {
            if (!ev.key_repeat and !state.ui_ctx.isKeyboardCaptured()) {
                switch (ev.key_code) {
                    .c => state.crop_mode = !state.crop_mode,
                    .f => state.fit_on_next_frame = true,
                    ._1 => {
                        state.zoom = 1.0;
                        state.pan_x = 0.0;
                        state.pan_y = 0.0;
                    },
                    .equal, .kp_add => state.zoom = std.math.clamp(state.zoom * 1.25, 0.05, 8.0),
                    .minus, .kp_subtract => state.zoom = std.math.clamp(state.zoom / 1.25, 0.05, 8.0),
                    .escape => win.requestQuit(),
                    else => {},
                }
            }
        },
        else => {},
    }
}

fn needsRedraw() bool {
    return state.redraw_cooldown > 0.0 or state.ui_ctx.needsRedraw() or state.dragging_pan or state.dragging_crop;
}

fn cleanup() void {
    state.loaded.destroy();
    sg.destroyView(state.checker_view);
    sg.destroyImage(state.checker_img);
    sg.destroySampler(state.smp_linear);
    sg.destroySampler(state.smp_nearest);
    sg.destroySampler(state.smp_repeat);
    state.ui_ctx.shutdownResources();
    sgl.shutdown();
    sg.shutdown();
}

pub fn main(proc_init: std.process.Init) void {
    state.io = proc_init.io;

    // Optional CLI argument: `zig build run-viewer -- /path/to/image.png`
    if (proc_init.minimal.args.iterateAllocator(proc_init.gpa)) |*args_it_val| {
        var args_it = args_it_val.*;
        defer args_it.deinit();
        _ = args_it.next(); // skip executable name
        if (args_it.next()) |first_arg| {
            setPathText(first_arg);
        }
    } else |_| {}

    win.run(.{
        .init_cb = init,
        .frame_cb = frame,
        .event_cb = event,
        .cleanup_cb = cleanup,
        .needs_redraw_cb = needsRedraw,
        .width = 1120,
        .height = 720,
        .depth_format = .none,
        .high_dpi = true,
        .enable_clipboard = true,
        .enable_dragndrop = true,
        .sample_count = 1,
        .window_title = "ziui + zigimg Image Viewer",
    });
}
