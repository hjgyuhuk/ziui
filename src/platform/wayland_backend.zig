const builtin = @import("builtin");
const sokol = @import("sokol");
const sg = sokol.gfx;
const window = @import("window.zig");
const platform = @import("platform.zig");

const ZiuiWlEvent = extern struct {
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

const ZiuiWlDesc = extern struct {
    init_cb: ?*const fn () callconv(.c) void,
    frame_cb: ?*const fn () callconv(.c) void,
    event_cb: ?*const fn (*const ZiuiWlEvent) callconv(.c) void,
    cleanup_cb: ?*const fn () callconv(.c) void,
    needs_redraw_cb: ?*const fn () callconv(.c) bool,
    width: i32,
    height: i32,
    sample_count: i32,
    depth_enabled: bool,
    high_dpi: bool,
    enable_clipboard: bool,
    window_title: [*:0]const u8,
};

const linux_ffi = if (builtin.target.os.tag == .linux) struct {
    extern fn ziui_wl_run(desc: *const ZiuiWlDesc) void;
    extern fn ziui_wl_width() i32;
    extern fn ziui_wl_height() i32;
    extern fn ziui_wl_dpi_scale() f32;
    extern fn ziui_wl_frame_duration() f64;
    extern fn ziui_wl_sample_count() i32;
    extern fn ziui_wl_depth_enabled() bool;
    extern fn ziui_wl_request_quit() void;
    extern fn ziui_wl_set_cursor(shape: i32) void;
    extern fn ziui_wl_get_clipboard(out_len: *usize) [*]const u8;
    extern fn ziui_wl_set_clipboard(utf8: [*]const u8, len: usize) void;
    extern fn ziui_wl_request_redraw() void;
    extern fn ziui_wl_ime_has_pending() bool;
    extern fn ziui_wl_ime_set_active(active: bool, caret_x: f32, caret_y: f32, caret_h: f32) void;
    extern fn ziui_wl_ime_poll(
        out_commit_utf8: [*]u8,
        commit_cap: usize,
        out_commit_len: *usize,
        out_preedit_utf8: [*]u8,
        preedit_cap: usize,
        out_preedit_len: *usize,
        out_shift_down: *bool,
        out_ime_active: *bool,
    ) void;
    extern fn ziui_wl_uses_csd() bool;
    extern fn ziui_wl_begin_move() void;
    extern fn ziui_wl_begin_resize(edges: u32) void;
    extern fn ziui_wl_toggle_maximize() void;
} else struct {};

var active_desc: ?window.AppDesc = null;

fn mapEventKind(kind: i32) window.EventType {
    return switch (kind) {
        1 => .mouse_move,
        2 => .mouse_down,
        3 => .mouse_up,
        4 => .mouse_scroll,
        5 => .key_down,
        6 => .key_up,
        7 => .char,
        8 => .clipboard_pasted,
        9 => .resized,
        10 => .files_dropped,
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
        2 => .apostrophe,
        3 => .comma,
        4 => .minus,
        5 => .period,
        6 => .slash,
        7 => ._0,
        8 => ._1,
        9 => ._2,
        10 => ._3,
        11 => ._4,
        12 => ._5,
        13 => ._6,
        14 => ._7,
        15 => ._8,
        16 => ._9,
        17 => .semicolon,
        18 => .equal,
        19 => .a,
        20 => .b,
        21 => .c,
        22 => .d,
        23 => .e,
        24 => .f,
        25 => .g,
        26 => .h,
        27 => .i,
        28 => .j,
        29 => .k,
        30 => .l,
        31 => .m,
        32 => .n,
        33 => .o,
        34 => .p,
        35 => .q,
        36 => .r,
        37 => .s,
        38 => .t,
        39 => .u,
        40 => .v,
        41 => .w,
        42 => .x,
        43 => .y,
        44 => .z,
        45 => .left_bracket,
        46 => .backslash,
        47 => .right_bracket,
        48 => .grave_accent,
        49 => .escape,
        50 => .enter,
        51 => .tab,
        52 => .backspace,
        53 => .insert,
        54 => .delete,
        55 => .right,
        56 => .left,
        57 => .down,
        58 => .up,
        59 => .page_up,
        60 => .page_down,
        61 => .home,
        62 => .end,
        63 => .kp_enter,
        64 => .kp_add,
        65 => .kp_subtract,
        66 => .f1,
        67 => .f2,
        68 => .f3,
        69 => .f4,
        70 => .f5,
        71 => .f6,
        72 => .f7,
        73 => .f8,
        74 => .f9,
        75 => .f10,
        76 => .f11,
        77 => .f12,
        else => .invalid,
    };
}

fn translateWlEvent(ev: *const ZiuiWlEvent) window.Event {
    return .{
        .kind = mapEventKind(ev.kind),
        .mouse_x = ev.mouse_x,
        .mouse_y = ev.mouse_y,
        .scroll_x = ev.scroll_x,
        .scroll_y = ev.scroll_y,
        .mouse_button = mapMouseButton(ev.mouse_button),
        .key_code = mapKeyCode(ev.key_code),
        .char_code = ev.char_code,
        .key_repeat = ev.key_repeat != 0,
        .modifiers = .{
            .shift = (ev.modifiers & 0x01) != 0,
            .ctrl = (ev.modifiers & 0x02) != 0,
            .alt = (ev.modifiers & 0x04) != 0,
            .super = (ev.modifiers & 0x08) != 0,
        },
        .fb_w = ev.fb_w,
        .fb_h = ev.fb_h,
        .dpi_scale = if (ev.dpi_scale > 0.0) ev.dpi_scale else 1.0,
    };
}

fn wlInitTrampoline() callconv(.c) void {
    if (active_desc) |d| d.init_cb();
}

fn wlFrameTrampoline() callconv(.c) void {
    if (active_desc) |d| d.frame_cb();
}

fn wlEventTrampoline(ev: *const ZiuiWlEvent) callconv(.c) void {
    if (active_desc) |d| {
        const translated = translateWlEvent(ev);
        d.event_cb(&translated);
    }
}

fn wlCleanupTrampoline() callconv(.c) void {
    if (active_desc) |d| d.cleanup_cb();
}

fn wlNeedsRedrawTrampoline() callconv(.c) bool {
    if (active_desc) |d| {
        if (d.needs_redraw_cb) |cb| {
            return cb();
        }
    }
    return false;
}

pub fn run(desc: window.AppDesc) void {
    if (builtin.target.os.tag == .linux) {
        active_desc = desc;
        defer active_desc = null;
        const wl_desc: ZiuiWlDesc = .{
            .init_cb = wlInitTrampoline,
            .frame_cb = wlFrameTrampoline,
            .event_cb = wlEventTrampoline,
            .cleanup_cb = wlCleanupTrampoline,
            .needs_redraw_cb = if (desc.needs_redraw_cb != null) wlNeedsRedrawTrampoline else null,
            .width = desc.width,
            .height = desc.height,
            .sample_count = desc.sample_count,
            .depth_enabled = desc.depth_format != .none,
            .high_dpi = desc.high_dpi,
            .enable_clipboard = desc.enable_clipboard,
            .window_title = desc.window_title.ptr,
        };
        linux_ffi.ziui_wl_run(&wl_desc);
    }
}

pub fn width() i32 {
    if (builtin.target.os.tag == .linux) {
        return linux_ffi.ziui_wl_width();
    }
    return 1;
}

pub fn height() i32 {
    if (builtin.target.os.tag == .linux) {
        return linux_ffi.ziui_wl_height();
    }
    return 1;
}

pub fn dpiScale() f32 {
    if (builtin.target.os.tag == .linux) {
        return @max(1.0, linux_ffi.ziui_wl_dpi_scale());
    }
    return 1.0;
}

pub fn frameDuration() f64 {
    if (builtin.target.os.tag == .linux) {
        return linux_ffi.ziui_wl_frame_duration();
    }
    return 1.0 / 60.0;
}

pub fn environment() sg.Environment {
    if (builtin.target.os.tag == .linux) {
        const depth_none = !linux_ffi.ziui_wl_depth_enabled();
        return .{
            .defaults = .{
                .color_format = .RGBA8,
                .depth_format = if (depth_none) .NONE else .DEPTH_STENCIL,
                .sample_count = linux_ffi.ziui_wl_sample_count(),
            },
        };
    }
    return .{};
}

pub fn swapchain() sg.Swapchain {
    if (builtin.target.os.tag == .linux) {
        const depth_none = !linux_ffi.ziui_wl_depth_enabled();
        return .{
            .width = linux_ffi.ziui_wl_width(),
            .height = linux_ffi.ziui_wl_height(),
            .sample_count = linux_ffi.ziui_wl_sample_count(),
            .color_format = .RGBA8,
            .depth_format = if (depth_none) .NONE else .DEPTH_STENCIL,
            .gl = .{
                .framebuffer = 0,
            },
        };
    }
    return .{};
}

pub fn requestQuit() void {
    if (builtin.target.os.tag == .linux) {
        linux_ffi.ziui_wl_request_quit();
    }
}

pub fn setCursor(shape: window.CursorShape) void {
    if (builtin.target.os.tag == .linux) {
        const c_shape: i32 = switch (shape) {
            .default => 0,
            .pointer => 1,
            .text => 2,
            .ew_resize => 3,
            .ns_resize => 4,
        };
        linux_ffi.ziui_wl_set_cursor(c_shape);
    }
}

pub fn getClipboardText() []const u8 {
    if (builtin.target.os.tag == .linux) {
        var len: usize = 0;
        const ptr = linux_ffi.ziui_wl_get_clipboard(&len);
        return if (len > 0) ptr[0..len] else "";
    }
    return "";
}

pub fn setClipboardText(text: []const u8) void {
    if (builtin.target.os.tag == .linux) {
        linux_ffi.ziui_wl_set_clipboard(text.ptr, text.len);
    }
}

pub fn getNumDroppedFiles() i32 {
    return 0;
}

pub fn getDroppedFilePath(_: i32) []const u8 {
    return "";
}

pub fn requestRedraw() void {
    if (builtin.target.os.tag == .linux) {
        linux_ffi.ziui_wl_request_redraw();
    }
}

pub fn hasPendingImeActivity() bool {
    if (builtin.target.os.tag == .linux) {
        return linux_ffi.ziui_wl_ime_has_pending();
    }
    return false;
}

pub fn setImeActive(active: bool, caret_x: f32, caret_y: f32, caret_h: f32) void {
    if (builtin.target.os.tag == .linux) {
        linux_ffi.ziui_wl_ime_set_active(active, caret_x, caret_y, caret_h);
    }
}

pub fn pollIme(commit_buf: []u8, preedit_buf: []u8) platform.PollResult {
    var res: platform.PollResult = .{};
    if (builtin.target.os.tag == .linux) {
        linux_ffi.ziui_wl_ime_poll(
            commit_buf.ptr,
            commit_buf.len,
            &res.commit_len,
            preedit_buf.ptr,
            preedit_buf.len,
            &res.preedit_len,
            &res.shift_down,
            &res.ime_active,
        );
    }
    return res;
}

pub fn usesClientSideDecoration() bool {
    if (builtin.target.os.tag == .linux) {
        return linux_ffi.ziui_wl_uses_csd();
    }
    return false;
}

pub fn beginWindowMove() void {
    if (builtin.target.os.tag == .linux) {
        linux_ffi.ziui_wl_begin_move();
    }
}

pub fn beginWindowResize(edges: u32) void {
    if (builtin.target.os.tag == .linux) {
        linux_ffi.ziui_wl_begin_resize(edges);
    }
}

pub fn toggleMaximize() void {
    if (builtin.target.os.tag == .linux) {
        linux_ffi.ziui_wl_toggle_maximize();
    }
}
