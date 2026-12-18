const std = @import("std");
const ui = @import("../ui.zig");
const ui_tree = @import("../ui_tree.zig");
const input = @import("../input.zig");
const platform = @import("../platform/platform.zig");

const UiContext = ui.UiContext;
const Rect = ui_tree.Rect;

fn deleteSelection(buf: []u8, len: *usize, cursor: *usize, anchor: *usize) bool {
    const s0 = @min(anchor.*, cursor.*);
    const s1 = @max(anchor.*, cursor.*);
    if (s0 >= s1) return false;
    input.deleteRange(buf, len, s0, s1);
    cursor.* = s0;
    anchor.* = s0;
    return true;
}

fn insertFilteredSingleLine(dst: []u8, len: *usize, cursor: *usize, raw: []const u8) bool {
    var clean: [256]u8 = undefined;
    var n: usize = 0;
    for (raw) |b| {
        if (b == '\r' or b == '\n') continue;
        if (n >= clean.len) break;
        clean[n] = b;
        n += 1;
    }
    const safe_n = input.clampToUtf8Boundary(clean[0..n], n);
    if (safe_n == 0) return false;
    return input.insertUtf8At(dst, len, cursor, clean[0..safe_n]);
}

pub fn textInput(ctx: *UiContext, label_with_salt: []const u8, buf: []u8, len: *usize) bool {
    return textInputInternal(ctx, label_with_salt, ctx.strings.text_input_placeholder, buf, len, false, false);
}

pub fn textInputWithPlaceholder(ctx: *UiContext, label_with_salt: []const u8, placeholder: []const u8, buf: []u8, len: *usize) bool {
    return textInputInternal(ctx, label_with_salt, placeholder, buf, len, false, false);
}

pub fn searchInput(ctx: *UiContext, id_with_salt: []const u8, placeholder: []const u8, buf: []u8, len: *usize) bool {
    const effective_placeholder = if (placeholder.len > 0) placeholder else ctx.strings.search_placeholder;
    return textInputInternal(ctx, id_with_salt, effective_placeholder, buf, len, true, true);
}

fn textInputInternal(
    ctx: *UiContext,
    label_with_salt: []const u8,
    placeholder: []const u8,
    buf: []u8,
    len: *usize,
    compact_input: bool,
    allow_clear: bool,
) bool {
    const max_edit_len = @min(buf.len, ui_tree.max_value_bytes);
    const edit_buf = buf[0..max_edit_len];
    if (len.* > max_edit_len) {
        len.* = input.clampToUtf8Boundary(edit_buf, max_edit_len);
    }

    const idx = ctx.tree.acquireNode(label_with_salt, .{
        .kind = .text_input,
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = if (compact_input) 28.0 else 46.0 },
        .text_style = .body,
        .compact_input = compact_input,
    });
    if (!compact_input) {
        ctx.tree.syncTextCache(idx, ui_tree.visibleLabel(label_with_salt), .caption, ctx, UiContext.measureStyleText);
    }

    var changed = false;
    var cursor: usize = 0;
    var anchor: usize = 0;
    var is_focused = false;

    if (idx != ui_tree.null_node) {
        const node = &ctx.tree.nodes[idx];
        const ph_len = input.clampToUtf8Boundary(placeholder, node.placeholder_buf.len);
        if (ph_len > 0) {
            @memcpy(node.placeholder_buf[0..ph_len], placeholder[0..ph_len]);
        }
        node.placeholder_len = @intCast(ph_len);

        const box_rect = if (compact_input)
            node.rect
        else
            Rect{
                .x = node.rect.x,
                .y = node.rect.y + 18.0,
                .w = node.rect.w,
                .h = 28.0,
            };
        const pad_x: f32 = 8.0;
        const was_focused = (ctx.focused_key == node.key);
        const sig = ctx.interactWithNode(idx, box_rect);

        const show_clear_initial = allow_clear and len.* > 0 and !node.spec.disabled;
        node.spec.show_clear_btn = show_clear_initial;

        const can_hit = node.hasLayoutFromPrevFrame(ctx.tree.frame_idx);
        const blocked_by_popup = ctx.popup_dismissed_this_frame or
            (ctx.open_popup_key != 0 and ctx.open_popup_key != node.key);
        const blocked_by_modal = (ctx.modal_active_prev_frame or ctx.modal_active_this_frame or ctx.modal_dismissed_this_frame) and !ctx.in_modal;

        const clear_rect = Rect{
            .x = box_rect.x + box_rect.w - 24.0,
            .y = box_rect.y,
            .w = 24.0,
            .h = box_rect.h,
        };
        const clear_hit = clear_rect.intersect(box_rect).intersect(ctx.currentHitClip());
        const clear_hovered = show_clear_initial and can_hit and !blocked_by_popup and !blocked_by_modal and
            !clear_hit.isEmpty() and clear_hit.containsPoint(ctx.input.mouse_x, ctx.input.mouse_y);
        node.spec.clear_hovered = clear_hovered;

        cursor = input.clampToUtf8Boundary(edit_buf[0..len.*], @min(@as(usize, node.cursor_pos), len.*));
        anchor = input.clampToUtf8Boundary(edit_buf[0..len.*], @min(@as(usize, node.sel_anchor), len.*));

        if (clear_hovered and ctx.input.mouse_pressed) {
            len.* = 0;
            cursor = 0;
            anchor = 0;
            node.scroll_x = 0.0;
            changed = true;
            ctx.focused_key = node.key;
            ctx.focus_claimed_this_frame = true;
            ctx.blink_time = 0.0;
            node.spec.show_clear_btn = false;
            node.spec.clear_hovered = false;
            if (ctx.active_key == node.key) {
                ctx.active_key = 0;
            }
        } else if (sig.pressed) {
            ctx.focused_key = node.key;
            ctx.focus_claimed_this_frame = true;
            ctx.blink_time = 0.0;
            const local_x = ctx.input.mouse_x - (box_rect.x + pad_x) + node.scroll_x;
            cursor = input.hitTestCaretOffset(&ctx.font_atlas, .body, edit_buf[0..len.*], local_x);
            if (!was_focused or !ctx.input.shift_down) {
                anchor = cursor;
            }
        } else if (sig.dragging) {
            ctx.focused_key = node.key;
            ctx.focus_claimed_this_frame = true;
            ctx.blink_time = 0.0;
            const local_x = ctx.input.mouse_x - (box_rect.x + pad_x) + node.scroll_x;
            cursor = input.hitTestCaretOffset(&ctx.font_atlas, .body, edit_buf[0..len.*], local_x);
        }

        const modal_blocked = (ctx.modal_active_prev_frame or ctx.modal_active_this_frame) and !ctx.in_modal;
        if (node.spec.disabled and ctx.focused_key == node.key) {
            ctx.focused_key = 0;
        }
        if (!node.spec.disabled and !modal_blocked) {
            ctx.registerFocusable(node.key);
        }
        if (ctx.tab_focused_key == node.key) {
            // Newly focused via Tab / Shift+Tab: select entire text for quick replacement
            anchor = 0;
            cursor = len.*;
            ctx.blink_time = 0.0;
            ctx.tab_focused_key = 0;
        }
        is_focused = !node.spec.disabled and !modal_blocked and (ctx.focused_key == node.key);
        if (is_focused) {
            if (ctx.input.enter_pressed or ctx.input.escape_pressed) {
                ctx.focused_key = 0;
                is_focused = false;
                anchor = cursor;
            } else if (ctx.input.preedit_len == 0) {
                if (ctx.input.select_all_pressed) {
                    anchor = 0;
                    cursor = len.*;
                    ctx.blink_time = 0.0;
                }

                const sel_start = @min(anchor, cursor);
                const sel_end = @max(anchor, cursor);
                if (ctx.input.copy_pressed and sel_start < sel_end) {
                    platform.setClipboardText(edit_buf[sel_start..sel_end]);
                }
                if (ctx.input.cut_pressed and sel_start < sel_end) {
                    platform.setClipboardText(edit_buf[sel_start..sel_end]);
                    if (deleteSelection(edit_buf, len, &cursor, &anchor)) {
                        changed = true;
                        ctx.blink_time = 0.0;
                    }
                }
                if (ctx.input.paste_pressed) {
                    const clip = platform.getClipboardText();
                    if (clip.len > 0) {
                        if (deleteSelection(edit_buf, len, &cursor, &anchor)) {
                            changed = true;
                        }
                        if (insertFilteredSingleLine(edit_buf, len, &cursor, clip)) {
                            anchor = cursor;
                            changed = true;
                            ctx.blink_time = 0.0;
                        }
                    }
                }

                if (ctx.input.left_pressed) {
                    if (!ctx.input.shift_down and anchor != cursor) {
                        cursor = @min(anchor, cursor);
                        anchor = cursor;
                    } else {
                        cursor = input.prevUtf8Boundary(edit_buf[0..len.*], cursor);
                        if (!ctx.input.shift_down) anchor = cursor;
                    }
                    ctx.blink_time = 0.0;
                }
                if (ctx.input.right_pressed) {
                    if (!ctx.input.shift_down and anchor != cursor) {
                        cursor = @max(anchor, cursor);
                        anchor = cursor;
                    } else {
                        cursor = input.nextUtf8Boundary(edit_buf[0..len.*], cursor);
                        if (!ctx.input.shift_down) anchor = cursor;
                    }
                    ctx.blink_time = 0.0;
                }
                if (ctx.input.home_pressed) {
                    cursor = 0;
                    if (!ctx.input.shift_down) anchor = cursor;
                    ctx.blink_time = 0.0;
                }
                if (ctx.input.end_pressed) {
                    cursor = len.*;
                    if (!ctx.input.shift_down) anchor = cursor;
                    ctx.blink_time = 0.0;
                }
                if (ctx.input.backspace_pressed) {
                    if (deleteSelection(edit_buf, len, &cursor, &anchor)) {
                        changed = true;
                        ctx.blink_time = 0.0;
                    } else if (cursor > 0) {
                        const prev = input.prevUtf8Boundary(edit_buf[0..len.*], cursor);
                        input.deleteRange(edit_buf, len, prev, cursor);
                        cursor = prev;
                        anchor = prev;
                        changed = true;
                        ctx.blink_time = 0.0;
                    }
                }
                if (ctx.input.delete_pressed) {
                    if (deleteSelection(edit_buf, len, &cursor, &anchor)) {
                        changed = true;
                        ctx.blink_time = 0.0;
                    } else if (cursor < len.*) {
                        const next = input.nextUtf8Boundary(edit_buf[0..len.*], cursor);
                        input.deleteRange(edit_buf, len, cursor, next);
                        anchor = cursor;
                        changed = true;
                        ctx.blink_time = 0.0;
                    }
                }
            }

            if (is_focused and ctx.input.text_len > 0) {
                if (deleteSelection(edit_buf, len, &cursor, &anchor)) {
                    changed = true;
                }
                if (input.insertUtf8At(edit_buf, len, &cursor, ctx.input.text_utf8[0..ctx.input.text_len])) {
                    anchor = cursor;
                    changed = true;
                    ctx.blink_time = 0.0;
                }
            }
        }

        ctx.tree.syncValueCache(idx, edit_buf[0..len.*], .body, ctx, UiContext.measureStyleText);

        node.cursor_pos = @intCast(@min(cursor, std.math.maxInt(u16)));
        node.sel_anchor = @intCast(@min(anchor, std.math.maxInt(u16)));
        node.spec.focused = is_focused;
        const focus_target: f32 = if (is_focused) 1.0 else 0.0;
        if (!node.hasLayoutFromPrevFrame(ctx.tree.frame_idx)) {
            node.scroll_y = focus_target;
        } else {
            node.scroll_y = ctx.approachMicro(.focus, node.scroll_y, focus_target);
        }

        const preedit = if (is_focused) ctx.input.preeditSlice() else "";
        const pre_w = if (preedit.len > 0) ctx.measureStyleText(.body, preedit) else 0.0;
        const caret_w = if (!is_focused)
            0.0
        else if (cursor == len.*)
            node.cached_value_w
        else if (cursor == 0)
            0.0
        else
            ctx.measureStyleText(.body, edit_buf[0..cursor]);

        node.cached_caret_w = caret_w;
        node.cached_preedit_w = pre_w;

        if (is_focused and preedit.len == 0 and anchor != cursor) {
            const s0 = @min(anchor, cursor);
            const s1 = @max(anchor, cursor);
            node.cached_sel_start_w = if (s0 == 0) 0.0 else if (s0 == cursor) caret_w else ctx.measureStyleText(.body, edit_buf[0..s0]);
            node.cached_sel_end_w = if (s1 == len.*) node.cached_value_w else if (s1 == cursor) caret_w else ctx.measureStyleText(.body, edit_buf[0..s1]);
        } else {
            node.cached_sel_start_w = 0.0;
            node.cached_sel_end_w = 0.0;
        }

        const show_clear_final = allow_clear and len.* > 0 and !node.spec.disabled;
        node.spec.show_clear_btn = show_clear_final;
        if (!show_clear_final) {
            node.spec.clear_hovered = false;
        }
        const inner_w = if (show_clear_final)
            @max(1.0, box_rect.w - pad_x - 26.0)
        else
            @max(1.0, box_rect.w - pad_x * 2.0);

        const total_w = node.cached_value_w + pre_w;
        if (total_w <= inner_w) {
            node.scroll_x = 0.0;
        } else if (is_focused) {
            const caret_end_w = caret_w + pre_w;
            if (caret_end_w < node.scroll_x) {
                node.scroll_x = caret_end_w;
            } else if (caret_end_w > node.scroll_x + inner_w) {
                node.scroll_x = caret_end_w - inner_w;
            }
            node.scroll_x = std.math.clamp(node.scroll_x, 0.0, @max(0.0, total_w - inner_w));
        } else {
            node.scroll_x = std.math.clamp(node.scroll_x, 0.0, @max(0.0, total_w - inner_w));
        }

        if (is_focused) {
            const caret_min_x = box_rect.x + pad_x;
            const caret_right_margin: f32 = if (show_clear_final) 26.0 else 6.0;
            const caret_max_x = @max(caret_min_x, box_rect.x + box_rect.w - caret_right_margin);
            ctx.ime_caret_x = std.math.clamp(box_rect.x + pad_x + caret_w - node.scroll_x, caret_min_x, caret_max_x);
            ctx.ime_caret_y = box_rect.y + 4.0;
            ctx.ime_caret_h = box_rect.h - 8.0;
            ctx.ime_caret_valid = true;
        }
    }

    return changed;
}
