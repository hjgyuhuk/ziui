const sokol = @import("sokol");
const sapp = sokol.app;
const sg = sokol.gfx;
const sglue = sokol.glue;
const slog = sokol.log;
const window = @import("window.zig");

var active_desc: ?window.AppDesc = null;

fn mapKeyCode(k: sapp.Keycode) window.KeyCode {
    return switch (k) {
        .SPACE => .space,
        .APOSTROPHE => .apostrophe,
        .COMMA => .comma,
        .MINUS => .minus,
        .PERIOD => .period,
        .SLASH => .slash,
        ._0 => ._0,
        ._1 => ._1,
        ._2 => ._2,
        ._3 => ._3,
        ._4 => ._4,
        ._5 => ._5,
        ._6 => ._6,
        ._7 => ._7,
        ._8 => ._8,
        ._9 => ._9,
        .SEMICOLON => .semicolon,
        .EQUAL => .equal,
        .A => .a,
        .B => .b,
        .C => .c,
        .D => .d,
        .E => .e,
        .F => .f,
        .G => .g,
        .H => .h,
        .I => .i,
        .J => .j,
        .K => .k,
        .L => .l,
        .M => .m,
        .N => .n,
        .O => .o,
        .P => .p,
        .Q => .q,
        .R => .r,
        .S => .s,
        .T => .t,
        .U => .u,
        .V => .v,
        .W => .w,
        .X => .x,
        .Y => .y,
        .Z => .z,
        .LEFT_BRACKET => .left_bracket,
        .BACKSLASH => .backslash,
        .RIGHT_BRACKET => .right_bracket,
        .GRAVE_ACCENT => .grave_accent,
        .ESCAPE => .escape,
        .ENTER => .enter,
        .TAB => .tab,
        .BACKSPACE => .backspace,
        .INSERT => .insert,
        .DELETE => .delete,
        .RIGHT => .right,
        .LEFT => .left,
        .DOWN => .down,
        .UP => .up,
        .PAGE_UP => .page_up,
        .PAGE_DOWN => .page_down,
        .HOME => .home,
        .END => .end,
        .KP_ENTER => .kp_enter,
        .KP_ADD => .kp_add,
        .KP_SUBTRACT => .kp_subtract,
        .F1 => .f1,
        .F2 => .f2,
        .F3 => .f3,
        .F4 => .f4,
        .F5 => .f5,
        .F6 => .f6,
        .F7 => .f7,
        .F8 => .f8,
        .F9 => .f9,
        .F10 => .f10,
        .F11 => .f11,
        .F12 => .f12,
        else => .invalid,
    };
}

pub fn translateEvent(ev: *const sapp.Event, dpi_scale: f32) window.Event {
    const dpi = @max(1.0, dpi_scale);
    const kind: window.EventType = switch (ev.type) {
        .MOUSE_MOVE => .mouse_move,
        .MOUSE_DOWN => .mouse_down,
        .MOUSE_UP => .mouse_up,
        .MOUSE_SCROLL => .mouse_scroll,
        .KEY_DOWN => .key_down,
        .KEY_UP => .key_up,
        .CHAR => .char,
        .CLIPBOARD_PASTED => .clipboard_pasted,
        .RESIZED => .resized,
        .FILES_DROPPED => .files_dropped,
        .QUIT_REQUESTED => .quit_requested,
        else => .invalid,
    };
    const btn: window.MouseButton = switch (ev.mouse_button) {
        .LEFT => .left,
        .RIGHT => .right,
        .MIDDLE => .middle,
        else => .invalid,
    };
    return .{
        .kind = kind,
        .mouse_x = ev.mouse_x / dpi,
        .mouse_y = ev.mouse_y / dpi,
        .scroll_x = ev.scroll_x,
        .scroll_y = ev.scroll_y,
        .mouse_button = btn,
        .key_code = mapKeyCode(ev.key_code),
        .char_code = ev.char_code,
        .key_repeat = ev.key_repeat,
        .modifiers = .{
            .shift = (ev.modifiers & sapp.modifier_shift) != 0,
            .ctrl = (ev.modifiers & sapp.modifier_ctrl) != 0,
            .alt = (ev.modifiers & sapp.modifier_alt) != 0,
            .super = (ev.modifiers & sapp.modifier_super) != 0,
        },
        .fb_w = ev.framebuffer_width,
        .fb_h = ev.framebuffer_height,
        .dpi_scale = dpi,
    };
}

export fn sappInitTrampoline() void {
    if (active_desc) |d| d.init_cb();
}

export fn sappFrameTrampoline() void {
    if (active_desc) |d| d.frame_cb();
}

export fn sappEventTrampoline(ev_ptr: [*c]const sapp.Event) void {
    if (active_desc) |d| {
        const translated = translateEvent(&ev_ptr.*, sapp.dpiScale());
        d.event_cb(&translated);
    }
}

export fn sappCleanupTrampoline() void {
    if (active_desc) |d| d.cleanup_cb();
}

pub fn run(desc: window.AppDesc) void {
    active_desc = desc;
    sapp.run(.{
        .init_cb = sappInitTrampoline,
        .frame_cb = sappFrameTrampoline,
        .event_cb = sappEventTrampoline,
        .cleanup_cb = sappCleanupTrampoline,
        .width = desc.width,
        .height = desc.height,
        .sample_count = desc.sample_count,
        .depth_format = if (desc.depth_format == .none) .NONE else .DEFAULT,
        .high_dpi = desc.high_dpi,
        .enable_clipboard = desc.enable_clipboard,
        .enable_dragndrop = desc.enable_dragndrop,
        .max_dropped_files = if (desc.enable_dragndrop) 1 else 0,
        .max_dropped_file_path_length = if (desc.enable_dragndrop) 512 else 0,
        .window_title = desc.window_title,
        .icon = .{ .sokol_default = true },
        .logger = .{ .func = slog.func },
    });
}

pub fn width() i32 {
    return sapp.width();
}

pub fn height() i32 {
    return sapp.height();
}

pub fn dpiScale() f32 {
    return @max(1.0, sapp.dpiScale());
}

pub fn frameDuration() f64 {
    return sapp.frameDuration();
}

pub fn environment() sg.Environment {
    return sglue.environment();
}

pub fn swapchain() sg.Swapchain {
    return sglue.swapchain();
}

pub fn requestQuit() void {
    sapp.requestQuit();
}

pub fn setCursor(shape: window.CursorShape) void {
    const sc: sapp.MouseCursor = switch (shape) {
        .default => .ARROW,
        .pointer => .POINTING_HAND,
        .text => .IBEAM,
        .ew_resize => .RESIZE_EW,
        .ns_resize => .RESIZE_NS,
    };
    sapp.setMouseCursor(sc);
}

pub fn getClipboardText() []const u8 {
    return sapp.getClipboardString();
}

pub fn setClipboardText(text: []const u8) void {
    var zbuf: [512]u8 = undefined;
    var n = @min(text.len, zbuf.len - 1);
    while (n > 0 and n < text.len and (text[n] & 0xC0) == 0x80) : (n -= 1) {}
    @memcpy(zbuf[0..n], text[0..n]);
    zbuf[n] = 0;
    sapp.setClipboardString(zbuf[0..n :0]);
}

pub fn getNumDroppedFiles() i32 {
    return sapp.getNumDroppedFiles();
}

pub fn getDroppedFilePath(index: i32) []const u8 {
    return sapp.getDroppedFilePath(index);
}
