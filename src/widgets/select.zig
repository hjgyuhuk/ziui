const std = @import("std");
const ui = @import("../ui.zig");
const ui_tree = @import("../ui_tree.zig");
const input = @import("../input.zig");

const UiContext = ui.UiContext;
const Rect = ui_tree.Rect;

pub const max_popup_items: usize = 16;
pub const max_item_bytes: usize = 48;

pub const PopupMenuCmd = struct {
    active: bool = false,
    rect: Rect = .{},
    item_h: f32 = 26.0,
    item_count: usize = 0,
    selected_idx: usize = 0,
    hovered_idx: ?usize = null,
    items: [max_popup_items][max_item_bytes]u8 = undefined,
    item_lens: [max_popup_items]u8 = @splat(0),

    pub fn itemSlice(self: *const PopupMenuCmd, i: usize) []const u8 {
        return self.items[i][0..self.item_lens[i]];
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
            }
        }

        const is_open = (ctx.open_popup_key == node.key);
        node.spec.checked = is_open;

        if (is_open and node.hasLayoutFromPrevFrame(ctx.tree.frame_idx)) {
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

            var hovered_item: ?usize = null;
            if (menu_rect.containsPoint(ctx.input.mouse_x, ctx.input.mouse_y)) {
                const rel_y = ctx.input.mouse_y - (menu_rect.y + pad_v);
                if (rel_y >= 0.0) {
                    const row: usize = @intFromFloat(@floor(rel_y / item_h));
                    if (row < count) {
                        hovered_item = row;
                    }
                }
            }

            // Click on popup item selects immediately and closes popup
            if (!ctx.popup_opened_this_frame and ctx.input.mouse_pressed) {
                if (hovered_item) |picked| {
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
                cmd.hovered_idx = hovered_item;
                for (0..count) |i| {
                    const s = items[i];
                    const n = input.clampToUtf8Boundary(s, max_item_bytes);
                    @memcpy(cmd.items[i][0..n], s[0..n]);
                    cmd.item_lens[i] = @intCast(n);
                }
            }
        }
    }

    ctx.tree.syncValueCache(idx, items[active_idx.*], .body, ctx, UiContext.measureStyleText);
    return changed;
}
