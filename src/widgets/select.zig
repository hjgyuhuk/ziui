const std = @import("std");
const ui = @import("../ui.zig");
const ui_tree = @import("../ui_tree.zig");
const input = @import("../input.zig");

const UiContext = ui.UiContext;
const Rect = ui_tree.Rect;

pub const max_popup_items: usize = 16;
pub const max_item_bytes: usize = 48;
pub const max_shortcut_bytes: usize = 16;
pub const separator_h: f32 = 9.0;

pub const MenuItem = struct {
    label: []const u8 = "",
    shortcut: []const u8 = "",
    enabled: bool = true,
    separator: bool = false,
};

pub const PopupMenuCmd = struct {
    active: bool = false,
    rect: Rect = .{},
    item_h: f32 = 26.0,
    item_count: usize = 0,
    selected_idx: ?usize = null,
    hovered_idx: ?usize = null,
    items: [max_popup_items][max_item_bytes]u8 = undefined,
    item_lens: [max_popup_items]u8 = @splat(0),
    shortcuts: [max_popup_items][max_shortcut_bytes]u8 = undefined,
    shortcut_lens: [max_popup_items]u8 = @splat(0),
    enabled: [max_popup_items]bool = @splat(true),
    separators: [max_popup_items]bool = @splat(false),

    pub fn itemSlice(self: *const PopupMenuCmd, i: usize) []const u8 {
        return self.items[i][0..self.item_lens[i]];
    }

    pub fn shortcutSlice(self: *const PopupMenuCmd, i: usize) []const u8 {
        return self.shortcuts[i][0..self.shortcut_lens[i]];
    }

    pub fn rowHeight(self: *const PopupMenuCmd, i: usize) f32 {
        return if (self.separators[i]) separator_h else self.item_h;
    }
};

/// Compact dropdown selector backed by UiContext's single active Popup overlay layer.
pub fn select(ctx: *UiContext, label_with_salt: []const u8, items: []const []const u8, active_idx: *usize) bool {
    if (items.len == 0) return false;
    if (active_idx.* >= items.len) active_idx.* = 0;

    const idx = ctx.tree.acquireNode(label_with_salt, .{
        .kind = .select_box,
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 46.0 },
        .text_style = .body,
    });
    ctx.tree.syncTextCache(idx, ui_tree.visibleLabel(label_with_salt), .caption, ctx, UiContext.measureStyleText);

    var changed = false;
    if (idx != ui_tree.null_node) {
        const node = &ctx.tree.nodes[idx];
        const box_rect = Rect{
            .x = node.rect.x,
            .y = node.rect.y + 18.0,
            .w = node.rect.w,
            .h = 28.0,
        };

        const was_open = (ctx.open_popup_key == node.key);
        const sig = ctx.interactWithNode(idx, box_rect);
        if (sig.clicked) {
            if (was_open) {
                ctx.open_popup_key = 0;
                ctx.popup_rect = .{};
            } else {
                ctx.open_popup_key = node.key;
                ctx.popup_opened_this_frame = true;
                ctx.popup_kb_idx = active_idx.*;
            }
        }

        const is_open = (ctx.open_popup_key == node.key);
        if (node.spec.disabled and is_open) {
            ctx.open_popup_key = 0;
            ctx.popup_rect = .{};
            ctx.popup_kb_idx = null;
            node.spec.checked = false;
        } else {
            node.spec.checked = is_open;
        }

        if (!node.spec.disabled and is_open and node.hasLayoutFromPrevFrame(ctx.tree.frame_idx)) {
            const count = @min(items.len, max_popup_items);
            const item_h: f32 = 26.0;
            const pad_v: f32 = 4.0;
            const menu_h = @as(f32, @floatFromInt(count)) * item_h + pad_v * 2.0;

            // Open downward if space permits, otherwise flip upward
            const space_below = ctx.logical_h - (box_rect.y + box_rect.h);
            const menu_y = if (space_below >= menu_h + 4.0 or box_rect.y < menu_h + 4.0)
                box_rect.y + box_rect.h + 2.0
            else
                box_rect.y - menu_h - 2.0;

            const menu_rect = Rect{
                .x = box_rect.x,
                .y = menu_y,
                .w = box_rect.w,
                .h = menu_h,
            };
            ctx.popup_rect = menu_rect;

            var mouse_hovered: ?usize = null;
            if (menu_rect.containsPoint(ctx.input.mouse_x, ctx.input.mouse_y)) {
                const rel_y = ctx.input.mouse_y - (menu_rect.y + pad_v);
                if (rel_y >= 0.0) {
                    const row: usize = @intFromFloat(@floor(rel_y / item_h));
                    if (row < count) {
                        mouse_hovered = row;
                        if (@abs(ctx.input.mouseDeltaX()) > 0.5 or @abs(ctx.input.mouseDeltaY()) > 0.5) {
                            ctx.popup_kb_idx = row;
                        }
                    }
                }
            }

            // Keyboard Up / Down / Enter navigation inside open select popup
            if (count > 0) {
                var kb = ctx.popup_kb_idx orelse active_idx.*;
                if (kb >= count) kb = count - 1;
                if (ctx.input.down_pressed) {
                    kb = (kb + 1) % count;
                    ctx.popup_kb_idx = kb;
                } else if (ctx.input.up_pressed) {
                    kb = if (kb == 0) count - 1 else kb - 1;
                    ctx.popup_kb_idx = kb;
                }
                if (!ctx.popup_opened_this_frame and ctx.input.enter_pressed) {
                    if (active_idx.* != kb) {
                        active_idx.* = kb;
                        changed = true;
                    }
                    ctx.open_popup_key = 0;
                    ctx.popup_rect = .{};
                    ctx.popup_dismissed_this_frame = true;
                    node.spec.checked = false;
                }
            }

            // Click on popup item selects immediately; clicking outside cancels without committing kb highlight
            if (!ctx.popup_opened_this_frame and ctx.input.mouse_pressed) {
                if (mouse_hovered) |picked| {
                    if (active_idx.* != picked) {
                        active_idx.* = picked;
                        changed = true;
                    }
                    ctx.open_popup_key = 0;
                    ctx.popup_rect = .{};
                    ctx.popup_dismissed_this_frame = true;
                    node.spec.checked = false;
                } else if (!box_rect.containsPoint(ctx.input.mouse_x, ctx.input.mouse_y)) {
                    ctx.open_popup_key = 0;
                    ctx.popup_rect = .{};
                    ctx.popup_dismissed_this_frame = true;
                    node.spec.checked = false;
                }
            }

            if (ctx.input.escape_pressed) {
                ctx.open_popup_key = 0;
                ctx.popup_rect = .{};
                ctx.popup_dismissed_this_frame = true;
                node.spec.checked = false;
            }

            if (ctx.open_popup_key == node.key) {
                var cmd = &ctx.popup_menu;
                cmd.active = true;
                cmd.rect = menu_rect;
                cmd.item_h = item_h;
                cmd.item_count = count;
                cmd.selected_idx = active_idx.*;
                cmd.hovered_idx = mouse_hovered orelse ctx.popup_kb_idx;
                for (0..count) |i| {
                    const s = items[i];
                    const n = input.clampToUtf8Boundary(s, max_item_bytes);
                    @memcpy(cmd.items[i][0..n], s[0..n]);
                    cmd.item_lens[i] = @intCast(n);
                    cmd.shortcut_lens[i] = 0;
                    cmd.enabled[i] = true;
                    cmd.separators[i] = false;
                }
            }
        }
    }

    ctx.tree.syncValueCache(idx, items[active_idx.*], .body, ctx, UiContext.measureStyleText);
    return changed;
}

/// Right-click context menu bound to the immediately preceding widget (or closed container).
/// Returns the clicked item index on activation, or `null` otherwise.
pub fn contextMenu(ctx: *UiContext, id: []const u8, items: []const MenuItem) ?usize {
    if (items.len == 0) return null;
    const target_idx = ctx.tree.last_acquired;
    const parent_idx = ctx.tree.currentParent();
    const parent_key: u64 = if (parent_idx != ui_tree.null_node) ctx.tree.nodes[parent_idx].key else 0xCBF29CE484222325;
    const menu_key = ui_tree.hashBytes(parent_key, id);

    // Trigger on right-click over the preceding widget (respecting scroll clip, modal lock & current popup)
    const modal_blocked = (ctx.modal_active_prev_frame or ctx.modal_active_this_frame) and !ctx.in_modal;
    const inside_open_popup = ctx.isPointInsideOpenPopup(ctx.input.mouse_x, ctx.input.mouse_y);
    if (!modal_blocked and !inside_open_popup and ctx.input.right_mouse_pressed and target_idx != ui_tree.null_node) {
        const target = &ctx.tree.nodes[target_idx];
        if (!target.spec.disabled and target.hasLayoutFromPrevFrame(ctx.tree.frame_idx)) {
            const visible = target.rect.intersect(ctx.currentHitClip());
            if (!visible.isEmpty() and visible.containsPoint(ctx.input.mouse_x, ctx.input.mouse_y)) {
                ctx.open_popup_key = menu_key;
                ctx.popup_opened_this_frame = true;
                ctx.popup_dismissed_this_frame = false;
                ctx.popup_anchor_x = ctx.input.mouse_x;
                ctx.popup_anchor_y = ctx.input.mouse_y;
            }
        }
    }

    if (ctx.open_popup_key != menu_key) return null;

    const count = @min(items.len, max_popup_items);
    const item_h: f32 = 26.0;
    const pad_v: f32 = 4.0;
    var menu_h: f32 = pad_v * 2.0;
    var max_label_w: f32 = 88.0;
    var max_shortcut_w: f32 = 0.0;
    for (0..count) |i| {
        const it = items[i];
        menu_h += if (it.separator) separator_h else item_h;
        if (!it.separator) {
            max_label_w = @max(max_label_w, ctx.measureStyleText(.body, it.label));
            if (it.shortcut.len > 0) {
                max_shortcut_w = @max(max_shortcut_w, ctx.measureStyleText(.caption, it.shortcut));
            }
        }
    }
    const shortcut_gap: f32 = if (max_shortcut_w > 0.0) 20.0 else 0.0;
    const menu_w = std.math.clamp(max_label_w + shortcut_gap + max_shortcut_w + 24.0, 132.0, @max(132.0, ctx.logical_w - 16.0));

    var menu_x = ctx.popup_anchor_x;
    var menu_y = ctx.popup_anchor_y;
    if (menu_x + menu_w > ctx.logical_w - 6.0) menu_x = @max(6.0, ctx.logical_w - menu_w - 6.0);
    if (menu_y + menu_h > ctx.logical_h - 6.0) menu_y = @max(6.0, ctx.logical_h - menu_h - 6.0);

    const menu_rect = Rect{ .x = menu_x, .y = menu_y, .w = menu_w, .h = menu_h };
    ctx.popup_rect = menu_rect;

    var hovered_item: ?usize = null;
    if (menu_rect.containsPoint(ctx.input.mouse_x, ctx.input.mouse_y)) {
        var cur_y = menu_rect.y + pad_v;
        for (0..count) |i| {
            const it = items[i];
            const rh = if (it.separator) separator_h else item_h;
            if (ctx.input.mouse_y >= cur_y and ctx.input.mouse_y < cur_y + rh) {
                if (!it.separator and it.enabled) {
                    hovered_item = i;
                }
                break;
            }
            cur_y += rh;
        }
    }

    var picked_out: ?usize = null;
    if (!ctx.popup_opened_this_frame and (ctx.input.mouse_pressed or ctx.input.right_mouse_pressed)) {
        if (ctx.input.mouse_pressed and hovered_item != null) {
            picked_out = hovered_item;
            ctx.open_popup_key = 0;
            ctx.popup_rect = .{};
            ctx.popup_dismissed_this_frame = true;
        } else if (!menu_rect.containsPoint(ctx.input.mouse_x, ctx.input.mouse_y)) {
            ctx.open_popup_key = 0;
            ctx.popup_rect = .{};
            ctx.popup_dismissed_this_frame = true;
        }
    }

    if (ctx.input.escape_pressed) {
        ctx.open_popup_key = 0;
        ctx.popup_rect = .{};
        ctx.popup_dismissed_this_frame = true;
    }

    if (ctx.open_popup_key == menu_key) {
        var cmd = &ctx.popup_menu;
        cmd.active = true;
        cmd.rect = menu_rect;
        cmd.item_h = item_h;
        cmd.item_count = count;
        cmd.selected_idx = null;
        cmd.hovered_idx = hovered_item;
        for (0..count) |i| {
            const it = items[i];
            const ln = input.clampToUtf8Boundary(it.label, max_item_bytes);
            @memcpy(cmd.items[i][0..ln], it.label[0..ln]);
            cmd.item_lens[i] = @intCast(ln);

            const sn = input.clampToUtf8Boundary(it.shortcut, max_shortcut_bytes);
            @memcpy(cmd.shortcuts[i][0..sn], it.shortcut[0..sn]);
            cmd.shortcut_lens[i] = @intCast(sn);

            cmd.enabled[i] = it.enabled;
            cmd.separators[i] = it.separator;
        }
    }

    return picked_out;
}
