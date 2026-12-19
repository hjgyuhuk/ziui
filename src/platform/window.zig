const builtin = @import("builtin");
const sokol = @import("sokol");
const sg = sokol.gfx;

const sokol_backend = @import("sokol_backend.zig");
const wayland_backend = @import("wayland_backend.zig");

pub const EventType = enum {
    invalid,
    mouse_move,
    mouse_down,
    mouse_up,
    mouse_scroll,
    key_down,
    key_up,
    char,
    clipboard_pasted,
    resized,
    files_dropped,
    quit_requested,
};

pub const MouseButton = enum {
    invalid,
    left,
    right,
    middle,
};

pub const CursorShape = enum {
    default,
    pointer,
    text,
    ew_resize,
    ns_resize,
};

pub const ResizeEdge = enum(u32) {
    none = 0,
    top = 1,
    bottom = 2,
    left = 4,
    top_left = 5,
    bottom_left = 6,
    right = 8,
    top_right = 9,
    bottom_right = 10,
};

pub const Modifiers = packed struct(u8) {
    shift: bool = false,
    ctrl: bool = false,
    alt: bool = false,
    super: bool = false,
    _pad: u4 = 0,

    pub fn cmdOrCtrl(self: Modifiers) bool {
        return self.super or self.ctrl;
    }
};

pub const KeyCode = enum {
    invalid,
    space,
    apostrophe,
    comma,
    minus,
    period,
    slash,
    _0,
    _1,
    _2,
    _3,
    _4,
    _5,
    _6,
    _7,
    _8,
    _9,
    semicolon,
    equal,
    a,
    b,
    c,
    d,
    e,
    f,
    g,
    h,
    i,
    j,
    k,
    l,
    m,
    n,
    o,
    p,
    q,
    r,
    s,
    t,
    u,
    v,
    w,
    x,
    y,
    z,
    left_bracket,
    backslash,
    right_bracket,
    grave_accent,
    escape,
    enter,
    tab,
    backspace,
    insert,
    delete,
    right,
    left,
    down,
    up,
    page_up,
    page_down,
    home,
    end,
    kp_enter,
    kp_add,
    kp_subtract,
    f1,
    f2,
    f3,
    f4,
    f5,
    f6,
    f7,
    f8,
    f9,
    f10,
    f11,
    f12,
};

pub const Event = struct {
    kind: EventType = .invalid,
    mouse_x: f32 = 0.0,
    mouse_y: f32 = 0.0,
    scroll_x: f32 = 0.0,
    scroll_y: f32 = 0.0,
    mouse_button: MouseButton = .invalid,
    key_code: KeyCode = .invalid,
    char_code: u32 = 0,
    key_repeat: bool = false,
    modifiers: Modifiers = .{},
    fb_w: i32 = 0,
    fb_h: i32 = 0,
    dpi_scale: f32 = 1.0,
};

pub const DepthFormat = enum {
    default,
    none,
};

pub const AppDesc = struct {
    init_cb: *const fn () void,
    frame_cb: *const fn () void,
    event_cb: *const fn (*const Event) void,
    cleanup_cb: *const fn () void,
    /// Optional hook queried by demand-driven backends (e.g. Linux Wayland) after each frame.
    needs_redraw_cb: ?*const fn () bool = null,
    width: i32 = 960,
    height: i32 = 600,
    sample_count: i32 = 1,
    depth_format: DepthFormat = .default,
    high_dpi: bool = true,
    enable_clipboard: bool = true,
    enable_dragndrop: bool = false,
    window_title: [:0]const u8 = "ziui",
};

const use_wayland = (builtin.target.os.tag == .linux);

pub fn backendName() []const u8 {
    return if (use_wayland) "Wayland" else "sokol_app";
}

pub fn run(desc: AppDesc) void {
    if (use_wayland) {
        wayland_backend.run(desc);
    } else {
        sokol_backend.run(desc);
    }
}

pub fn width() i32 {
    return if (use_wayland) wayland_backend.width() else sokol_backend.width();
}

pub fn height() i32 {
    return if (use_wayland) wayland_backend.height() else sokol_backend.height();
}

pub fn widthf() f32 {
    return @floatFromInt(width());
}

pub fn heightf() f32 {
    return @floatFromInt(height());
}

pub fn dpiScale() f32 {
    return if (use_wayland) wayland_backend.dpiScale() else sokol_backend.dpiScale();
}

pub fn frameDuration() f64 {
    return if (use_wayland) wayland_backend.frameDuration() else sokol_backend.frameDuration();
}

pub fn environment() sg.Environment {
    return if (use_wayland) wayland_backend.environment() else sokol_backend.environment();
}

pub fn swapchain() sg.Swapchain {
    return if (use_wayland) wayland_backend.swapchain() else sokol_backend.swapchain();
}

pub fn requestQuit() void {
    if (use_wayland) {
        wayland_backend.requestQuit();
    } else {
        sokol_backend.requestQuit();
    }
}

pub fn setCursor(shape: CursorShape) void {
    if (use_wayland) {
        wayland_backend.setCursor(shape);
    } else {
        sokol_backend.setCursor(shape);
    }
}

pub fn getClipboardText() []const u8 {
    return if (use_wayland) wayland_backend.getClipboardText() else sokol_backend.getClipboardText();
}

pub fn setClipboardText(text: []const u8) void {
    if (use_wayland) {
        wayland_backend.setClipboardText(text);
    } else {
        sokol_backend.setClipboardText(text);
    }
}

pub fn getNumDroppedFiles() i32 {
    return if (use_wayland) wayland_backend.getNumDroppedFiles() else sokol_backend.getNumDroppedFiles();
}

pub fn getDroppedFilePath(index: i32) []const u8 {
    return if (use_wayland) wayland_backend.getDroppedFilePath(index) else sokol_backend.getDroppedFilePath(index);
}

pub fn requestRedraw() void {
    if (use_wayland) {
        wayland_backend.requestRedraw();
    }
}

/// Returns `true` when the active compositor requires client-side window decorations (e.g. GNOME Wayland).
pub fn usesClientSideDecoration() bool {
    return if (use_wayland) wayland_backend.usesClientSideDecoration() else false;
}

pub fn beginWindowMove() void {
    if (use_wayland) {
        wayland_backend.beginWindowMove();
    }
}

pub fn beginWindowResize(edge: ResizeEdge) void {
    if (use_wayland) {
        wayland_backend.beginWindowResize(@backingInt(edge));
    }
}

pub fn toggleMaximize() void {
    if (use_wayland) {
        wayland_backend.toggleMaximize();
    }
}

pub fn fromSokolEvent(ev: *const sokol.app.Event, dpi_scale: f32) Event {
    return sokol_backend.translateEvent(ev, dpi_scale);
}
