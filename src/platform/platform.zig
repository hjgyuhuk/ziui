const builtin = @import("builtin");
const sokol = @import("sokol");
const linux_portal = @import("linux_portal.zig");
const window = @import("window.zig");
const wayland_backend = @import("wayland_backend.zig");

pub const FileFilter = struct {
    name: []const u8,
    extensions: []const u8,
};

pub const FileDialogOpts = struct {
    title: []const u8 = "",
    default_name: []const u8 = "",
    filters: []const FileFilter = &.{},
};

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
extern fn ziui_macos_ime_set_forward_ctrl(enabled: bool) void;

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
extern fn ziui_macos_open_file_dialog(
    title: ?[*:0]const u8,
    extensions_csv: ?[*:0]const u8,
    out_buf: [*]u8,
    out_cap: usize,
) usize;
extern fn ziui_macos_save_file_dialog(
    title: ?[*:0]const u8,
    default_name: ?[*:0]const u8,
    extensions_csv: ?[*:0]const u8,
    out_buf: [*]u8,
    out_cap: usize,
) usize;

pub fn isSystemDarkMode() bool {
    if (builtin.target.os.tag == .macos) {
        return ziui_macos_is_dark_mode();
    }
    return true;
}

pub fn setMaxDrawables(count: i32) void {
    if (builtin.target.os.tag == .macos) {
        ziui_macos_set_max_drawables(sokol.app.macosGetWindow(), count);
    }
}

pub fn getClipboardText() []const u8 {
    return window.getClipboardText();
}

pub fn setClipboardText(text: []const u8) void {
    window.setClipboardText(text);
}

pub fn hasPendingImeActivity() bool {
    if (builtin.target.os.tag == .macos) {
        return ziui_macos_ime_has_pending();
    }
    if (builtin.target.os.tag == .linux) {
        return wayland_backend.hasPendingImeActivity();
    }
    return false;
}

pub fn setImeActive(active: bool, caret_x: f32, caret_y: f32, caret_h: f32) void {
    if (builtin.target.os.tag == .macos) {
        ziui_macos_ime_set_active(sokol.app.macosGetWindow(), active, caret_x, caret_y, caret_h);
    } else if (builtin.target.os.tag == .linux) {
        wayland_backend.setImeActive(active, caret_x, caret_y, caret_h);
    }
}

/// Controls whether non-composing `Control+<key>` shortcuts are forwarded to the underlying
/// window view on macOS (useful for embedded terminals). Disabled by default so standard
/// Cocoa/Emacs text editing shortcuts keep working in normal text inputs.
pub fn setImeForwardControlKeys(enabled: bool) void {
    if (builtin.target.os.tag == .macos) {
        ziui_macos_ime_set_forward_ctrl(enabled);
    }
}

pub fn pollIme(commit_buf: []u8, preedit_buf: []u8) PollResult {
    var res: PollResult = .{};
    if (builtin.target.os.tag == .macos) {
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
    } else if (builtin.target.os.tag == .linux) {
        return wayland_backend.pollIme(commit_buf, preedit_buf);
    }
    return res;
}

pub fn shutdown() void {
    if (builtin.target.os.tag == .macos) {
        ziui_macos_shutdown();
    }
}

fn copyUtf8Z(buf: []u8, src: []const u8) ?[*:0]const u8 {
    if (src.len == 0 or buf.len == 0) return null;
    var n = @min(src.len, buf.len - 1);
    while (n > 0 and n < src.len and (src[n] & 0xC0) == 0x80) : (n -= 1) {}
    if (n == 0) return null;
    @memcpy(buf[0..n], src[0..n]);
    buf[n] = 0;
    return buf[0..n :0].ptr;
}

fn mergeFilterExtensionsZ(buf: []u8, filters: []const FileFilter) ?[*:0]const u8 {
    if (filters.len == 0 or buf.len < 2) return null;
    var pos: usize = 0;
    for (filters) |filter| {
        if (filter.extensions.len == 0) continue;
        if (pos > 0) {
            if (pos + 1 >= buf.len) break;
            buf[pos] = ',';
            pos += 1;
        }
        const avail = buf.len - 1 - pos;
        if (avail == 0) break;
        const n = @min(filter.extensions.len, avail);
        @memcpy(buf[pos .. pos + n], filter.extensions[0..n]);
        pos += n;
    }
    if (pos == 0) return null;
    buf[pos] = 0;
    return buf[0..pos :0].ptr;
}

var file_dialog_open: bool = false;

/// Returns `true` while a native modal file dialog is active.
/// Callers on macOS must return early from `sokol_app` `frame()` / `event()` callbacks while this is `true`,
/// because `NSOpenPanel`/`NSSavePanel.runModal` pumps the main runloop and can re-enter `frame()`.
pub fn isFileDialogOpen() bool {
    return file_dialog_open;
}

pub fn openFileDialog(out_buf: []u8, opts: FileDialogOpts) ?[]const u8 {
    if (out_buf.len == 0 or file_dialog_open) return null;
    file_dialog_open = true;
    defer file_dialog_open = false;

    if (builtin.target.os.tag == .macos) {
        var title_buf: [256]u8 = undefined;
        var ext_buf: [512]u8 = undefined;
        const title_z = copyUtf8Z(&title_buf, opts.title);
        const ext_z = mergeFilterExtensionsZ(&ext_buf, opts.filters);
        const n = ziui_macos_open_file_dialog(title_z, ext_z, out_buf.ptr, out_buf.len);
        return if (n > 0 and n <= out_buf.len) out_buf[0..n] else null;
    }
    if (builtin.target.os.tag == .linux) {
        return linux_portal.openFileDialog(out_buf, opts);
    }
    return null;
}

pub fn saveFileDialog(out_buf: []u8, opts: FileDialogOpts) ?[]const u8 {
    if (out_buf.len == 0 or file_dialog_open) return null;
    file_dialog_open = true;
    defer file_dialog_open = false;

    if (builtin.target.os.tag == .macos) {
        var title_buf: [256]u8 = undefined;
        var name_buf: [256]u8 = undefined;
        var ext_buf: [512]u8 = undefined;
        const title_z = copyUtf8Z(&title_buf, opts.title);
        const name_z = copyUtf8Z(&name_buf, opts.default_name);
        const ext_z = mergeFilterExtensionsZ(&ext_buf, opts.filters);
        const n = ziui_macos_save_file_dialog(title_z, name_z, ext_z, out_buf.ptr, out_buf.len);
        return if (n > 0 and n <= out_buf.len) out_buf[0..n] else null;
    }
    if (builtin.target.os.tag == .linux) {
        return linux_portal.saveFileDialog(out_buf, opts);
    }
    return null;
}
