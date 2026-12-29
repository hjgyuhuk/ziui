const std = @import("std");
const builtin = @import("builtin");
const build_options = @import("build_options");
const window = @import("window.zig");
const style = @import("../style.zig");
const ui = @import("../ui.zig");
const ui_tree = @import("../ui_tree.zig");
const renderer2d = @import("../renderer2d.zig");

pub const SurfaceId = i32;

pub const SurfaceSize = struct {
    fb_w: i32 = 1,
    fb_h: i32 = 1,
    logical_w: f32 = 1.0,
    logical_h: f32 = 1.0,
    dpi_scale: f32 = 1.0,
};

pub const SurfaceEvent = struct {
    surface_id: SurfaceId,
    event: window.Event,
};

const ZiuiMsEvent = extern struct {
    surface_id: i32,
    kind: i32,
    mouse_x: f32,
    mouse_y: f32,
    scroll_x: f32,
    scroll_y: f32,
    mouse_button: i32,
    key_code: i32,
    char_code: u32,
    key_repeat: u8,
    modifiers: u8,
    _pad: [2]u8,
    fb_w: i32,
    fb_h: i32,
    dpi_scale: f32,
};

const ZiuiGlesBatch = extern struct {
    first_quad: u32,
    quad_count: u32,
    sc_x: i32,
    sc_y: i32,
    sc_w: i32,
    sc_h: i32,
    gl_tex_id: u32,
    is_rgba: u8,
    kind: u8 = 0,
    _pad: [2]u8 = .{ 0, 0 },
};

const linux_ffi = if (builtin.target.os.tag == .linux) struct {
    extern fn ziui_ms_init() bool;
    extern fn ziui_ms_shutdown() void;
    extern fn ziui_ms_create_window(title: [*:0]const u8, width: i32, height: i32, transparent: bool) i32;
    extern fn ziui_ms_create_shell_surface(width: i32, height: i32, transparent: bool) i32;
    extern fn ziui_ms_create_backdrop_surface(logical_w: i32, logical_h: i32) i32;
    extern fn ziui_ms_commit_backdrop_surface(id: i32) void;
    extern fn ziui_ms_create_shm_surface(logical_w: i32, logical_h: i32) i32;
    extern fn ziui_ms_commit_shm_solid(id: i32, logical_w: i32, logical_h: i32, xrgb8888: u32) bool;
    extern fn ziui_ms_commit_shm_xrgb(id: i32, logical_w: i32, logical_h: i32, buf_w: i32, buf_h: i32, xrgb_pixels: [*]const u8) bool;
    extern fn ziui_ms_set_shm_viewport(id: i32, logical_w: i32, logical_h: i32) void;
    extern fn ziui_ms_set_cursor_shape(shape: u32) void;
    extern fn ziui_ms_resize_surface(id: i32, logical_w: i32, logical_h: i32) void;
    extern fn ziui_ms_get_display() ?*anyopaque;
    extern fn ziui_ms_get_wl_surface(id: i32) ?*anyopaque;
    extern fn ziui_ms_destroy_surface(id: i32) void;
    extern fn ziui_ms_make_current(id: i32) bool;
    extern fn ziui_ms_prepare_present(id: i32) void;
    extern fn ziui_ms_cancel_present(id: i32) void;
    extern fn ziui_ms_swap(id: i32) void;
    extern fn ziui_ms_set_input_region(id: i32, x: i32, y: i32, w: i32, h: i32) void;
    extern fn ziui_ms_can_draw(id: i32) bool;
    extern fn ziui_ms_needs_redraw(id: i32) bool;
    extern fn ziui_ms_request_redraw(id: i32) void;
    extern fn ziui_ms_is_closed(id: i32) bool;
    extern fn ziui_ms_get_size(id: i32, fb_w: *i32, fb_h: *i32, logical_w: *f32, logical_h: *f32, dpi_scale: *f32) void;
    extern fn ziui_ms_poll(timeout_ms: i32) bool;
    extern fn ziui_ms_poll_ex(timeout_ms: i32, extra_fd: i32, out_extra_ready: *bool) bool;
    extern fn ziui_ms_poll_fds(timeout_ms: i32, extra_fds: [*]const i32, out_ready: [*]bool, extra_count: i32) bool;
    extern fn ziui_ms_pop_event(out_ev: *ZiuiMsEvent) bool;
    extern fn ziui_ms_monotonic_sec() f64;
    extern fn ziui_ms_current_modifiers() u8;
    extern fn ziui_ms_keyboard_surface_id() i32;
    extern fn ziui_ms_ime_set_active(surface_id: i32, active: bool, caret_x: f32, caret_y: f32, caret_h: f32) void;
    extern fn ziui_ms_ime_poll(
        surface_id: i32,
        out_commit: [*]u8,
        commit_cap: usize,
        out_commit_len: *usize,
        out_preedit: [*]u8,
        preedit_cap: usize,
        out_preedit_len: *usize,
    ) void;

    extern fn ziui_gles3_init() bool;
    extern fn ziui_gles3_shutdown() void;
    extern fn ziui_gles3_upload_atlas_rows(y0: i32, rows: i32, pixels: [*]const u8) void;
    extern fn ziui_gles3_icon_atlas_tex_id() u32;
    extern fn ziui_gles3_upload_icon_rows(y0: i32, rows: i32, rgba_pixels: [*]const u8) void;
    extern fn ziui_gles3_render(
        fb_w: i32,
        fb_h: i32,
        logical_w: f32,
        logical_h: f32,
        clear_r: f32,
        clear_g: f32,
        clear_b: f32,
        clear_a: f32,
        text_gamma: f32,
        surface_opacity: f32,
        verts: [*]const renderer2d.Vertex2D,
        vert_count: u32,
        sdf_rects: [*]const renderer2d.SdfRect,
        sdf_rect_count: u32,
        batches: [*]const ZiuiGlesBatch,
        batch_count: u32,
    ) void;

    extern fn ziui_vk_upload_atlas_rows(y0: i32, rows: i32, pixels: [*]const u8) void;
    extern fn ziui_vk_icon_atlas_tex_id() u32;
    extern fn ziui_vk_upload_icon_rows(y0: i32, rows: i32, rgba_pixels: [*]const u8) void;
    extern fn ziui_vk_render(
        fb_w: i32,
        fb_h: i32,
        logical_w: f32,
        logical_h: f32,
        clear_r: f32,
        clear_g: f32,
        clear_b: f32,
        clear_a: f32,
        text_gamma: f32,
        surface_opacity: f32,
        verts: [*]const renderer2d.Vertex2D,
        vert_count: u32,
        sdf_rects: [*]const renderer2d.SdfRect,
        sdf_rect_count: u32,
        batches: [*]const ZiuiGlesBatch,
        batch_count: u32,
    ) bool;
} else struct {};

fn mapEventKind(kind: i32) window.EventType {
    return switch (kind) {
        1 => .mouse_move,
        2 => .mouse_down,
        3 => .mouse_up,
        4 => .mouse_scroll,
        5 => .key_down,
        6 => .key_up,
        7 => .char,
        9 => .resized,
        11 => .quit_requested,
        else => .invalid,
    };
}

fn mapMouseButton(btn: i32) window.MouseButton {
    return switch (btn) {
        1 => .left,
        2 => .right,
        3 => .middle,
        else => .invalid,
    };
}

fn mapKeyCode(code: i32) window.KeyCode {
    return switch (code) {
        1 => .space,
        49 => .escape,
        50 => .enter,
        51 => .tab,
        52 => .backspace,
        54 => .delete,
        55 => .right,
        56 => .left,
        57 => .down,
        58 => .up,
        61 => .home,
        62 => .end,
        else => .invalid,
    };
}

/// Linux Wayland + GLES 3.0 multi-surface host.
/// Shares a single EGLContext and GLES3 shader/atlas across any number of Wayland surfaces.
pub const MultiSurfaceHost = struct {
    gles_ready: bool = false,

    pub fn init() !MultiSurfaceHost {
        if (builtin.target.os.tag != .linux) return error.UnsupportedPlatform;
        if (!linux_ffi.ziui_ms_init()) return error.WaylandInitFailed;
        return .{ .gles_ready = build_options.use_vulkan };
    }

    pub fn deinit(self: *MultiSurfaceHost) void {
        if (builtin.target.os.tag != .linux) return;
        if (!build_options.use_vulkan and self.gles_ready) {
            linux_ffi.ziui_gles3_shutdown();
            self.gles_ready = false;
        }
        linux_ffi.ziui_ms_shutdown();
    }

    pub fn createWindow(self: *MultiSurfaceHost, title: [:0]const u8, width: i32, height: i32, transparent: bool) !SurfaceId {
        if (builtin.target.os.tag != .linux) return error.UnsupportedPlatform;
        const id = linux_ffi.ziui_ms_create_window(title.ptr, width, height, transparent);
        if (id < 0) return error.SurfaceCreateFailed;
        if (!build_options.use_vulkan and !self.gles_ready) {
            if (!linux_ffi.ziui_ms_make_current(id) or !linux_ffi.ziui_gles3_init()) {
                linux_ffi.ziui_ms_destroy_surface(id);
                return error.GlesInitFailed;
            }
            self.gles_ready = true;
        }
        return id;
    }

    pub fn createShellSurface(self: *MultiSurfaceHost, width: i32, height: i32, transparent: bool) !SurfaceId {
        if (builtin.target.os.tag != .linux) return error.UnsupportedPlatform;
        const id = linux_ffi.ziui_ms_create_shell_surface(width, height, transparent);
        if (id < 0) return error.SurfaceCreateFailed;
        if (!build_options.use_vulkan and !self.gles_ready) {
            if (!linux_ffi.ziui_ms_make_current(id) or !linux_ffi.ziui_gles3_init()) {
                linux_ffi.ziui_ms_destroy_surface(id);
                return error.GlesInitFailed;
            }
            self.gles_ready = true;
        }
        return id;
    }

    pub fn createBackdropSurface(_: *MultiSurfaceHost, logical_w: i32, logical_h: i32) !SurfaceId {
        if (builtin.target.os.tag != .linux) return error.UnsupportedPlatform;
        const id = linux_ffi.ziui_ms_create_backdrop_surface(logical_w, logical_h);
        if (id < 0) return error.SurfaceCreateFailed;
        return id;
    }

    pub fn commitBackdropSurface(_: *MultiSurfaceHost, id: SurfaceId) void {
        if (builtin.target.os.tag != .linux) return;
        linux_ffi.ziui_ms_commit_backdrop_surface(id);
    }

    pub fn createShmSurface(_: *MultiSurfaceHost, logical_w: i32, logical_h: i32) !SurfaceId {
        if (builtin.target.os.tag != .linux) return error.UnsupportedPlatform;
        const id = linux_ffi.ziui_ms_create_shm_surface(logical_w, logical_h);
        if (id < 0) return error.SurfaceCreateFailed;
        return id;
    }

    pub fn commitShmSolid(_: *MultiSurfaceHost, id: SurfaceId, logical_w: i32, logical_h: i32, xrgb8888: u32) bool {
        if (builtin.target.os.tag != .linux) return false;
        return linux_ffi.ziui_ms_commit_shm_solid(id, logical_w, logical_h, xrgb8888);
    }

    pub fn commitShmXrgb(_: *MultiSurfaceHost, id: SurfaceId, logical_w: i32, logical_h: i32, buf_w: i32, buf_h: i32, xrgb_pixels: []const u8) bool {
        if (builtin.target.os.tag != .linux or buf_w <= 0 or buf_h <= 0) return false;
        const need: usize = @intCast(buf_w * buf_h * 4);
        if (xrgb_pixels.len < need) return false;
        return linux_ffi.ziui_ms_commit_shm_xrgb(id, logical_w, logical_h, buf_w, buf_h, xrgb_pixels.ptr);
    }

    pub fn setShmViewport(_: *MultiSurfaceHost, id: SurfaceId, logical_w: i32, logical_h: i32) void {
        if (builtin.target.os.tag != .linux) return;
        linux_ffi.ziui_ms_set_shm_viewport(id, logical_w, logical_h);
    }

    pub fn setCursorShape(_: *MultiSurfaceHost, shape: u32) void {
        if (builtin.target.os.tag != .linux) return;
        linux_ffi.ziui_ms_set_cursor_shape(shape);
    }

    pub fn resizeSurface(_: *MultiSurfaceHost, id: SurfaceId, logical_w: i32, logical_h: i32) void {
        if (builtin.target.os.tag != .linux) return;
        linux_ffi.ziui_ms_resize_surface(id, logical_w, logical_h);
    }

    pub fn rawDisplay(_: *const MultiSurfaceHost) ?*anyopaque {
        if (builtin.target.os.tag != .linux) return null;
        return linux_ffi.ziui_ms_get_display();
    }

    pub fn rawWlSurface(_: *const MultiSurfaceHost, id: SurfaceId) ?*anyopaque {
        if (builtin.target.os.tag != .linux) return null;
        return linux_ffi.ziui_ms_get_wl_surface(id);
    }

    pub fn destroySurface(_: *MultiSurfaceHost, id: SurfaceId) void {
        if (builtin.target.os.tag != .linux) return;
        linux_ffi.ziui_ms_destroy_surface(id);
    }

    /// Restricts pointer hit-testing on a transparent surface to `rect`.
    /// Pass `null` to restore full-surface input; pass a zero-sized rect for complete click-through.
    pub fn setInputRegion(_: *MultiSurfaceHost, id: SurfaceId, rect: ?ui_tree.Rect) void {
        if (builtin.target.os.tag != .linux) return;
        if (rect) |r| {
            linux_ffi.ziui_ms_set_input_region(
                id,
                @intFromFloat(@floor(r.x)),
                @intFromFloat(@floor(r.y)),
                @intFromFloat(@ceil(r.w)),
                @intFromFloat(@ceil(r.h)),
            );
        } else {
            linux_ffi.ziui_ms_set_input_region(id, 0, 0, -1, -1);
        }
    }

    pub fn canDraw(_: *const MultiSurfaceHost, id: SurfaceId) bool {
        if (builtin.target.os.tag != .linux) return false;
        return linux_ffi.ziui_ms_can_draw(id);
    }

    pub fn needsRedraw(_: *const MultiSurfaceHost, id: SurfaceId) bool {
        if (builtin.target.os.tag != .linux) return false;
        return linux_ffi.ziui_ms_needs_redraw(id);
    }

    pub fn requestRedraw(_: *MultiSurfaceHost, id: SurfaceId) void {
        if (builtin.target.os.tag != .linux) return;
        linux_ffi.ziui_ms_request_redraw(id);
    }

    pub fn isClosed(_: *const MultiSurfaceHost, id: SurfaceId) bool {
        if (builtin.target.os.tag != .linux) return true;
        return linux_ffi.ziui_ms_is_closed(id);
    }

    pub fn surfaceSize(_: *const MultiSurfaceHost, id: SurfaceId) SurfaceSize {
        var sz: SurfaceSize = .{};
        if (builtin.target.os.tag == .linux) {
            linux_ffi.ziui_ms_get_size(id, &sz.fb_w, &sz.fb_h, &sz.logical_w, &sz.logical_h, &sz.dpi_scale);
        }
        return sz;
    }

    pub fn poll(_: *MultiSurfaceHost, timeout_ms: i32) bool {
        if (builtin.target.os.tag != .linux) return false;
        return linux_ffi.ziui_ms_poll(timeout_ms);
    }

    pub fn pollWithFd(_: *MultiSurfaceHost, timeout_ms: i32, extra_fd: i32, out_extra_ready: *bool) bool {
        out_extra_ready.* = false;
        if (builtin.target.os.tag != .linux) return false;
        return linux_ffi.ziui_ms_poll_ex(timeout_ms, extra_fd, out_extra_ready);
    }

    pub fn pollWithFds(_: *MultiSurfaceHost, timeout_ms: i32, extra_fds: []const i32, out_ready: []bool) bool {
        const n = @min(extra_fds.len, out_ready.len);
        for (out_ready[0..n]) |*r| r.* = false;
        if (builtin.target.os.tag != .linux) return false;
        if (n == 0) return linux_ffi.ziui_ms_poll(timeout_ms);
        return linux_ffi.ziui_ms_poll_fds(timeout_ms, extra_fds.ptr, out_ready.ptr, @intCast(n));
    }

    pub fn monotonicSeconds(_: *const MultiSurfaceHost) f64 {
        if (builtin.target.os.tag != .linux) return 0.0;
        return linux_ffi.ziui_ms_monotonic_sec();
    }

    pub fn pollSurfaceIme(_: *const MultiSurfaceHost, id: SurfaceId, ctx: *ui.SurfaceContext) void {
        if (builtin.target.os.tag != .linux or id < 0) return;
        var commit_buf: [128]u8 = undefined;
        var commit_len: usize = 0;
        var preedit_buf: [64]u8 = undefined;
        var preedit_len: usize = 0;
        linux_ffi.ziui_ms_ime_poll(
            id,
            &commit_buf,
            commit_buf.len,
            &commit_len,
            &preedit_buf,
            preedit_buf.len,
            &preedit_len,
        );
        if (commit_len > 0) {
            ctx.input.pushUtf8(commit_buf[0..commit_len]);
        }
        if (preedit_len > 0) {
            const n = @min(preedit_len, ctx.input.preedit_utf8.len);
            @memcpy(ctx.input.preedit_utf8[0..n], preedit_buf[0..n]);
            ctx.input.preedit_len = n;
        } else {
            ctx.input.preedit_len = 0;
        }
    }

    pub fn syncSurfaceIme(_: *const MultiSurfaceHost, id: SurfaceId, ctx: *const ui.SurfaceContext) void {
        if (builtin.target.os.tag != .linux or id < 0) return;
        linux_ffi.ziui_ms_ime_set_active(
            id,
            ctx.focused_key != 0 and ctx.ime_caret_valid,
            ctx.ime_caret_x,
            ctx.ime_caret_y,
            ctx.ime_caret_h,
        );
    }

    pub fn iconAtlasTexId(self: *const MultiSurfaceHost) u32 {
        if (builtin.target.os.tag != .linux or !self.gles_ready) return 0;
        if (build_options.use_vulkan) {
            return linux_ffi.ziui_vk_icon_atlas_tex_id();
        }
        return linux_ffi.ziui_gles3_icon_atlas_tex_id();
    }

    /// Returns the active Wayland keyboard modifier bitmask (bit0=Shift, bit1=Ctrl, bit2=Alt, bit3=Super).
    pub fn currentModifiers(_: *const MultiSurfaceHost) u8 {
        if (builtin.target.os.tag != .linux) return 0;
        return linux_ffi.ziui_ms_current_modifiers();
    }

    /// Returns the `SurfaceId` that currently holds `wl_keyboard` focus, or `-1` if none.
    pub fn keyboardSurfaceId(_: *const MultiSurfaceHost) SurfaceId {
        if (builtin.target.os.tag != .linux) return -1;
        return linux_ffi.ziui_ms_keyboard_surface_id();
    }

    pub fn uploadIconAtlasRows(self: *MultiSurfaceHost, surface_id: SurfaceId, y0: i32, rows: i32, rgba_pixels: []const u8) void {
        if (builtin.target.os.tag != .linux or !self.gles_ready or rows <= 0 or rgba_pixels.len == 0) return;
        if (build_options.use_vulkan) {
            linux_ffi.ziui_vk_upload_icon_rows(y0, rows, rgba_pixels.ptr);
            return;
        }
        if (!linux_ffi.ziui_ms_make_current(surface_id)) return;
        linux_ffi.ziui_gles3_upload_icon_rows(y0, rows, rgba_pixels.ptr);
    }

    pub fn nextEvent(_: *MultiSurfaceHost) ?SurfaceEvent {
        if (builtin.target.os.tag != .linux) return null;
        var raw: ZiuiMsEvent = undefined;
        if (!linux_ffi.ziui_ms_pop_event(&raw)) return null;
        return .{
            .surface_id = raw.surface_id,
            .event = .{
                .kind = mapEventKind(raw.kind),
                .mouse_x = raw.mouse_x,
                .mouse_y = raw.mouse_y,
                .scroll_x = raw.scroll_x,
                .scroll_y = raw.scroll_y,
                .mouse_button = mapMouseButton(raw.mouse_button),
                .key_code = mapKeyCode(raw.key_code),
                .char_code = raw.char_code,
                .key_repeat = raw.key_repeat != 0,
                .modifiers = .{
                    .shift = (raw.modifiers & 0x01) != 0,
                    .ctrl = (raw.modifiers & 0x02) != 0,
                    .alt = (raw.modifiers & 0x04) != 0,
                    .super = (raw.modifiers & 0x08) != 0,
                },
                .fb_w = raw.fb_w,
                .fb_h = raw.fb_h,
                .dpi_scale = if (raw.dpi_scale > 0.0) raw.dpi_scale else 1.0,
            },
        };
    }

    /// Uploads dirty FontAtlas rows (if any), renders `ctx`'s recorded 2D batches into `id`,
    /// and swaps with non-blocking `eglSwapInterval(0)` + `wl_surface.frame` pacing.
    pub fn renderSurface(self: *MultiSurfaceHost, id: SurfaceId, ctx: *ui.SurfaceContext, clear: style.Color) void {
        self.renderSurfaceWithOpacity(id, ctx, clear, 1.0);
    }

    /// Same as `renderSurface`, applying a uniform premultiplied post-pass `opacity` in `[0, 1]`.
    pub fn renderSurfaceWithOpacity(
        self: *MultiSurfaceHost,
        id: SurfaceId,
        ctx: *ui.SurfaceContext,
        clear: style.Color,
        opacity: f32,
    ) void {
        if (builtin.target.os.tag != .linux or !self.gles_ready) return;
        if (!linux_ffi.ziui_ms_make_current(id)) return;

        const atlas = ctx.fontAtlas();
        if (atlas.takeDirtyRows()) |dirty| {
            if (build_options.use_vulkan) {
                linux_ffi.ziui_vk_upload_atlas_rows(dirty.y0, dirty.y1 - dirty.y0, dirty.pixels.ptr);
            } else {
                linux_ffi.ziui_gles3_upload_atlas_rows(dirty.y0, dirty.y1 - dirty.y0, dirty.pixels.ptr);
            }
        }

        const rend = ctx.renderer2dConst();
        const verts = rend.vertexSlice();
        const sdf_rects = rend.sdfRectSlice();
        const src_batches = rend.batchSlice();

        var gl_batches: [renderer2d.max_batches]ZiuiGlesBatch = undefined;
        const count = @min(src_batches.len, gl_batches.len);
        for (0..count) |i| {
            const b = src_batches[i];
            gl_batches[i] = .{
                .first_quad = b.first_quad,
                .quad_count = b.quad_count,
                .sc_x = b.scissor.x,
                .sc_y = b.scissor.y,
                .sc_w = b.scissor.w,
                .sc_h = b.scissor.h,
                .gl_tex_id = b.view.id,
                .is_rgba = if (b.is_rgba) 1 else 0,
                .kind = @intFromEnum(b.kind),
            };
        }

        const empty_v = [_]renderer2d.Vertex2D{.{ .x = 0, .y = 0, .u = 0, .v = 0, .rgba = 0 }};
        const v_ptr: [*]const renderer2d.Vertex2D = if (verts.len > 0) verts.ptr else &empty_v;
        const empty_r = [_]renderer2d.SdfRect{.{
            .x = 0,
            .y = 0,
            .w = 0,
            .h = 0,
            .radii = .{ 0, 0, 0, 0 },
            .border_w = 0,
            .softness = 0,
            .fill_rgba = 0,
            .border_rgba = 0,
        }};
        const r_ptr: [*]const renderer2d.SdfRect = if (sdf_rects.len > 0) sdf_rects.ptr else &empty_r;

        if (build_options.use_vulkan) {
            linux_ffi.ziui_ms_prepare_present(id);
            const presented = linux_ffi.ziui_vk_render(
                ctx.fb_w,
                ctx.fb_h,
                ctx.logical_w,
                ctx.logical_h,
                clear.r,
                clear.g,
                clear.b,
                clear.a,
                rend.text_gamma,
                std.math.clamp(opacity, 0.0, 1.0),
                v_ptr,
                @intCast(verts.len),
                r_ptr,
                @intCast(sdf_rects.len),
                &gl_batches,
                @intCast(count),
            );
            if (!presented) {
                linux_ffi.ziui_ms_cancel_present(id);
            }
        } else {
            linux_ffi.ziui_gles3_render(
                ctx.fb_w,
                ctx.fb_h,
                ctx.logical_w,
                ctx.logical_h,
                clear.r,
                clear.g,
                clear.b,
                clear.a,
                rend.text_gamma,
                std.math.clamp(opacity, 0.0, 1.0),
                v_ptr,
                @intCast(verts.len),
                r_ptr,
                @intCast(sdf_rects.len),
                &gl_batches,
                @intCast(count),
            );
            linux_ffi.ziui_ms_swap(id);
        }
    }
};
