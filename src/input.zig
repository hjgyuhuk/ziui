const std = @import("std");
const sokol = @import("sokol");
const sapp = sokol.app;
const font_atlas = @import("font_atlas.zig");
const platform = @import("platform/platform.zig");

pub const InputState = struct {
    mouse_x: f32 = 0.0,
    mouse_y: f32 = 0.0,
    prev_mouse_x: f32 = 0.0,
    prev_mouse_y: f32 = 0.0,
    mouse_down: bool = false,
    mouse_pressed: bool = false,
    mouse_released: bool = false,
    right_mouse_pressed: bool = false,
    right_mouse_released: bool = false,
    scroll_x: f32 = 0.0,
    scroll_y: f32 = 0.0,
    shift_down: bool = false,
    cmd_or_ctrl_down: bool = false,

    text_utf8: [128]u8 = undefined,
    text_len: usize = 0,
    preedit_utf8: [64]u8 = undefined,
    preedit_len: usize = 0,
    backspace_pressed: bool = false,
    delete_pressed: bool = false,
    enter_pressed: bool = false,
    escape_pressed: bool = false,
    left_pressed: bool = false,
    right_pressed: bool = false,
    up_pressed: bool = false,
    down_pressed: bool = false,
    tab_pressed: bool = false,
    home_pressed: bool = false,
    end_pressed: bool = false,
    select_all_pressed: bool = false,
    copy_pressed: bool = false,
    paste_pressed: bool = false,
    cut_pressed: bool = false,

    /// Appends only complete UTF-8 codepoints that fit in the remaining buffer.
    pub fn pushUtf8(self: *InputState, bytes: []const u8) void {
        var i: usize = 0;
        while (i < bytes.len) {
            const seq_len = std.unicode.utf8ByteSequenceLength(bytes[i]) catch {
                i += 1;
                continue;
            };
            if (i + seq_len > bytes.len) break;
            if (self.text_len + seq_len > self.text_utf8.len) break;
            @memcpy(self.text_utf8[self.text_len .. self.text_len + seq_len], bytes[i .. i + seq_len]);
            self.text_len += seq_len;
            i += seq_len;
        }
    }

    pub fn pushCodepoint(self: *InputState, cp: u21) void {
        var enc: [4]u8 = undefined;
        const n = std.unicode.utf8Encode(cp, &enc) catch return;
        self.pushUtf8(enc[0..n]);
    }

    pub fn preeditSlice(self: *const InputState) []const u8 {
        return self.preedit_utf8[0..self.preedit_len];
    }

    pub fn mouseDeltaX(self: InputState) f32 {
        return self.mouse_x - self.prev_mouse_x;
    }

    pub fn mouseDeltaY(self: InputState) f32 {
        return self.mouse_y - self.prev_mouse_y;
    }

    pub fn pollNativeIme(self: *InputState) void {
        var ime_commit: [128]u8 = undefined;
        var ime_preedit: [64]u8 = undefined;
        const polled = platform.pollIme(&ime_commit, &ime_preedit);
        if (polled.commit_len > 0) {
            self.pushUtf8(ime_commit[0..polled.commit_len]);
        }
        if (polled.preedit_len > 0) {
            @memcpy(self.preedit_utf8[0..polled.preedit_len], ime_preedit[0..polled.preedit_len]);
            self.preedit_len = polled.preedit_len;
        } else {
            self.preedit_len = 0;
        }
        if (polled.backspace) self.backspace_pressed = true;
        if (polled.delete) self.delete_pressed = true;
        if (polled.enter) self.enter_pressed = true;
        if (polled.escape) self.escape_pressed = true;
        if (polled.left) self.left_pressed = true;
        if (polled.right) self.right_pressed = true;
        if (polled.up) self.up_pressed = true;
        if (polled.down) self.down_pressed = true;
        if (polled.tab) self.tab_pressed = true;
        if (polled.home) self.home_pressed = true;
        if (polled.end) self.end_pressed = true;
        if (polled.select_all) self.select_all_pressed = true;
        if (polled.copy) self.copy_pressed = true;
        if (polled.paste) self.paste_pressed = true;
        if (polled.cut) self.cut_pressed = true;
        if (polled.ime_active) {
            self.shift_down = polled.shift_down;
        }
    }

    pub fn handleSokolEvent(self: *InputState, ev: *const sapp.Event, dpi_scale: f32) void {
        const dpi = @max(1.0, dpi_scale);
        self.shift_down = (ev.modifiers & sapp.modifier_shift) != 0;
        self.cmd_or_ctrl_down = (ev.modifiers & (sapp.modifier_super | sapp.modifier_ctrl)) != 0;
        switch (ev.type) {
            .MOUSE_MOVE => {
                self.mouse_x = ev.mouse_x / dpi;
                self.mouse_y = ev.mouse_y / dpi;
            },
            .MOUSE_DOWN => {
                self.mouse_x = ev.mouse_x / dpi;
                self.mouse_y = ev.mouse_y / dpi;
                if (ev.mouse_button == .LEFT) {
                    self.mouse_down = true;
                    self.mouse_pressed = true;
                } else if (ev.mouse_button == .RIGHT) {
                    self.right_mouse_pressed = true;
                }
            },
            .MOUSE_UP => {
                self.mouse_x = ev.mouse_x / dpi;
                self.mouse_y = ev.mouse_y / dpi;
                if (ev.mouse_button == .LEFT) {
                    self.mouse_down = false;
                    self.mouse_released = true;
                } else if (ev.mouse_button == .RIGHT) {
                    self.right_mouse_released = true;
                }
            },
            .MOUSE_SCROLL => {
                self.scroll_x += ev.scroll_x;
                self.scroll_y += ev.scroll_y;
            },
            .CLIPBOARD_PASTED => {
                self.paste_pressed = true;
            },
            .CHAR => {
                const cmd_or_ctrl = (ev.modifiers & (sapp.modifier_super | sapp.modifier_ctrl)) != 0;
                if (!cmd_or_ctrl and ev.char_code >= 32 and ev.char_code <= 0x10FFFF) {
                    self.pushCodepoint(@intCast(ev.char_code));
                }
            },
            .KEY_DOWN => {
                const cmd_or_ctrl = (ev.modifiers & (sapp.modifier_super | sapp.modifier_ctrl)) != 0;
                if (cmd_or_ctrl) {
                    switch (ev.key_code) {
                        .A => self.select_all_pressed = true,
                        .C => self.copy_pressed = true,
                        // Paste is delivered via .CLIPBOARD_PASTED when enable_clipboard = true,
                        // avoiding duplicate pastes across frames.
                        .X => self.cut_pressed = true,
                        else => {},
                    }
                } else {
                    switch (ev.key_code) {
                        .BACKSPACE => self.backspace_pressed = true,
                        .DELETE => self.delete_pressed = true,
                        .ENTER, .KP_ENTER => self.enter_pressed = true,
                        .ESCAPE => self.escape_pressed = true,
                        .LEFT => self.left_pressed = true,
                        .RIGHT => self.right_pressed = true,
                        .UP => self.up_pressed = true,
                        .DOWN => self.down_pressed = true,
                        .TAB => self.tab_pressed = true,
                        .HOME => self.home_pressed = true,
                        .END => self.end_pressed = true,
                        else => {},
                    }
                }
            },
            else => {},
        }
    }

    pub fn endFrame(self: *InputState) void {
        self.prev_mouse_x = self.mouse_x;
        self.prev_mouse_y = self.mouse_y;
        self.mouse_pressed = false;
        self.mouse_released = false;
        self.right_mouse_pressed = false;
        self.right_mouse_released = false;
        self.scroll_x = 0.0;
        self.scroll_y = 0.0;
        self.text_len = 0;
        self.backspace_pressed = false;
        self.delete_pressed = false;
        self.enter_pressed = false;
        self.escape_pressed = false;
        self.left_pressed = false;
        self.right_pressed = false;
        self.up_pressed = false;
        self.down_pressed = false;
        self.tab_pressed = false;
        self.home_pressed = false;
        self.end_pressed = false;
        self.select_all_pressed = false;
        self.copy_pressed = false;
        self.paste_pressed = false;
        self.cut_pressed = false;
    }
};

pub fn clampToUtf8Boundary(slice: []const u8, pos: usize) usize {
    var i = @min(pos, slice.len);
    while (i > 0 and i < slice.len and (slice[i] & 0xC0) == 0x80) : (i -= 1) {}
    return i;
}

pub fn prevUtf8Boundary(slice: []const u8, pos: usize) usize {
    const start = @min(pos, slice.len);
    if (start == 0) return 0;
    var i = start - 1;
    while (i > 0 and (slice[i] & 0xC0) == 0x80) : (i -= 1) {}
    return i;
}

pub fn nextUtf8Boundary(slice: []const u8, pos: usize) usize {
    if (pos >= slice.len) return slice.len;
    const seq_len = std.unicode.utf8ByteSequenceLength(slice[pos]) catch return pos + 1;
    return @min(slice.len, pos + seq_len);
}

pub fn deleteRange(buf: []u8, len: *usize, start: usize, end: usize) void {
    const safe_len = @min(len.*, buf.len);
    if (start >= end or end > safe_len) return;
    const tail_len = safe_len - end;
    if (tail_len > 0) {
        std.mem.copyForwards(u8, buf[start .. start + tail_len], buf[end..safe_len]);
    }
    len.* = start + tail_len;
}

pub fn insertUtf8At(dst: []u8, len: *usize, cursor: *usize, src: []const u8) bool {
    var changed = false;
    var i: usize = 0;
    while (i < src.len) {
        const seq_len = std.unicode.utf8ByteSequenceLength(src[i]) catch {
            i += 1;
            continue;
        };
        if (i + seq_len > src.len) break;
        if (len.* + seq_len > dst.len) break;

        const c = @min(cursor.*, len.*);
        const tail_len = len.* - c;
        if (tail_len > 0) {
            std.mem.copyBackwards(u8, dst[c + seq_len .. c + seq_len + tail_len], dst[c .. c + tail_len]);
        }
        @memcpy(dst[c .. c + seq_len], src[i .. i + seq_len]);
        len.* += seq_len;
        cursor.* = c + seq_len;
        i += seq_len;
        changed = true;
    }
    return changed;
}

pub fn hitTestCaretOffset(atlas: *font_atlas.FontAtlas, slot: font_atlas.FontSlot, text: []const u8, target_x: f32) usize {
    if (target_x <= 0.0 or text.len == 0) return 0;
    var acc_w: f32 = 0.0;
    var i: usize = 0;
    while (i < text.len) {
        const seq_len = std.unicode.utf8ByteSequenceLength(text[i]) catch {
            i += 1;
            continue;
        };
        if (i + seq_len > text.len) break;
        const cp = std.unicode.utf8Decode(text[i .. i + seq_len]) catch {
            i += 1;
            continue;
        };
        const ch_w = if (atlas.ensureGlyph(slot, cp)) |g| g.advance_x_px / atlas.dpi_scale else 0.0;
        if (target_x < acc_w + ch_w * 0.5) {
            return i;
        }
        acc_w += ch_w;
        i += seq_len;
    }
    return text.len;
}

test "InputState buffers UTF-8 codepoints and resets on endFrame" {
    var input: InputState = .{};
    input.pushCodepoint('z');
    input.pushCodepoint(0x4E2D); // '中'
    input.backspace_pressed = true;
    try std.testing.expectEqualStrings("z中", input.text_utf8[0..input.text_len]);
    input.endFrame();
    try std.testing.expectEqual(@as(usize, 0), input.text_len);
    try std.testing.expect(!input.backspace_pressed);
}

test "UTF-8 mid-string insert, delete, and cursor navigation" {
    var buf: [32]u8 = undefined;
    const initial = "ab中文";
    @memcpy(buf[0..initial.len], initial);
    var len: usize = initial.len;
    var cursor: usize = 2;

    try std.testing.expect(insertUtf8At(&buf, &len, &cursor, "!"));
    try std.testing.expectEqualStrings("ab!中文", buf[0..len]);
    try std.testing.expectEqual(@as(usize, 3), cursor);

    const next = nextUtf8Boundary(buf[0..len], cursor);
    try std.testing.expectEqual(@as(usize, 6), next);

    deleteRange(&buf, &len, cursor, next);
    try std.testing.expectEqualStrings("ab!文", buf[0..len]);

    const prev = prevUtf8Boundary(buf[0..len], cursor);
    deleteRange(&buf, &len, prev, cursor);
    try std.testing.expectEqualStrings("ab文", buf[0..len]);
}
