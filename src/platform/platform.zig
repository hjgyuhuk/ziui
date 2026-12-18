const builtin = @import("builtin");
const sokol = @import("sokol");
const sapp = sokol.app;

pub const PollResult = struct {
    commit_len: usize = 0,
    preedit_len: usize = 0,
    backspace: bool = false,
    delete: bool = false,
    enter: bool = false,
    escape: bool = false,
    left: bool = false,
    right: bool = false,
    up: bool = false,
    down: bool = false,
    tab: bool = false,
    home: bool = false,
    end: bool = false,
    select_all: bool = false,
    copy: bool = false,
    paste: bool = false,
    cut: bool = false,
    shift_down: bool = false,
    ime_active: bool = false,
};

extern fn ziui_macos_ime_set_active(
    ns_window_ptr: ?*const anyopaque,
    active: bool,
    caret_x: f32,
    caret_y: f32,
    caret_h: f32,
) void;

extern fn ziui_macos_ime_poll(
    out_commit_utf8: [*]u8,
    commit_cap: usize,
    out_commit_len: *usize,
    out_preedit_utf8: [*]u8,
    preedit_cap: usize,
    out_preedit_len: *usize,
    out_backspace: *bool,
    out_delete: *bool,
    out_enter: *bool,
    out_escape: *bool,
    out_left: *bool,
    out_right: *bool,
    out_up: *bool,
    out_down: *bool,
    out_tab: *bool,
    out_home: *bool,
    out_end: *bool,
    out_select_all: *bool,
    out_copy: *bool,
    out_paste: *bool,
    out_cut: *bool,
    out_shift_down: *bool,
    out_ime_active: *bool,
) void;

extern fn ziui_macos_ime_has_pending() bool;
extern fn ziui_macos_set_max_drawables(ns_window_ptr: ?*const anyopaque, count: i32) void;
extern fn ziui_macos_is_dark_mode() bool;
extern fn ziui_macos_shutdown() void;

pub fn isSystemDarkMode() bool {
    if (builtin.os.tag == .macos) {
        return ziui_macos_is_dark_mode();
    }
    return true;
}

pub fn setMaxDrawables(count: i32) void {
    if (builtin.os.tag == .macos) {
        ziui_macos_set_max_drawables(sapp.macosGetWindow(), count);
    }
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

pub fn hasPendingImeActivity() bool {
    if (builtin.os.tag == .macos) {
        return ziui_macos_ime_has_pending();
    }
    return false;
}

pub fn setImeActive(active: bool, caret_x: f32, caret_y: f32, caret_h: f32) void {
    if (builtin.os.tag == .macos) {
        ziui_macos_ime_set_active(sapp.macosGetWindow(), active, caret_x, caret_y, caret_h);
    }
}

pub fn pollIme(commit_buf: []u8, preedit_buf: []u8) PollResult {
    var res: PollResult = .{};
    if (builtin.os.tag == .macos) {
        ziui_macos_ime_poll(
            commit_buf.ptr,
            commit_buf.len,
            &res.commit_len,
            preedit_buf.ptr,
            preedit_buf.len,
            &res.preedit_len,
            &res.backspace,
            &res.delete,
            &res.enter,
            &res.escape,
            &res.left,
            &res.right,
            &res.up,
            &res.down,
            &res.tab,
            &res.home,
            &res.end,
            &res.select_all,
            &res.copy,
            &res.paste,
            &res.cut,
            &res.shift_down,
            &res.ime_active,
        );
    }
    return res;
}

pub fn shutdown() void {
    if (builtin.os.tag == .macos) {
        ziui_macos_shutdown();
    }
}
