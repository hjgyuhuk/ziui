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
                ctx.open_menu_bar_key = 0;
                ctx.open_menu_bar_node = ui_tree.null_node;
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

        const focus_target: f32 = if (node.spec.checked) 1.0 else 0.0;
        if (!node.hasLayoutFromPrevFrame(ctx.tree.frame_idx)) {
            node.scroll_y = focus_target;
        } else {
            node.scroll_y = ctx.approachMicro(.focus, node.scroll_y, focus_target);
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
                ctx.open_menu_bar_key = 0;
                ctx.open_menu_bar_node = ui_tree.null_node;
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
    const menu_size = measureMenuSize(ctx, items, count, item_h, pad_v);

    var menu_x = ctx.popup_anchor_x;
    var menu_y = ctx.popup_anchor_y;
    if (menu_x + menu_size.w > ctx.logical_w - 6.0) menu_x = @max(6.0, ctx.logical_w - menu_size.w - 6.0);
    if (menu_y + menu_size.h > ctx.logical_h - 6.0) menu_y = @max(6.0, ctx.logical_h - menu_size.h - 6.0);

    const menu_rect = Rect{ .x = menu_x, .y = menu_y, .w = menu_size.w, .h = menu_size.h };
    ctx.popup_rect = menu_rect;

    const hovered_item = hitTestMenuItem(items, count, menu_rect, item_h, pad_v, ctx.input.mouse_x, ctx.input.mouse_y);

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
        populatePopupMenuCmd(&ctx.popup_menu, items, count, menu_rect, item_h, hovered_item);
    }

    return picked_out;
}

/// Begins a horizontal desktop-style menu bar container. Must be paired with `endMenuBar`.
pub fn beginMenuBar(ctx: *UiContext, id: []const u8) void {
    ctx.top_chrome_h += 28.0;
    ctx.beginRow(id, .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 28.0 },
        .padding = 2.0,
        .gap = 2.0,
        .draw_surface_bg = true,
        .draw_border = true,
    });
    const bar_idx = ctx.tree.currentParent();
    ctx.in_menu_bar = true;
    ctx.menu_bar_key = if (bar_idx != ui_tree.null_node) ctx.tree.nodes[bar_idx].key else 0;
}

/// Ends the current menu bar container started by `beginMenuBar`.
pub fn endMenuBar(ctx: *UiContext) void {
    ctx.in_menu_bar = false;
    ctx.menu_bar_key = 0;
    ctx.endContainer();
}

/// Menu bar trigger item with dropdown popup menu and hover-switch support across sibling menus.
/// Returns the activated item index, or `null` otherwise.
pub fn beginMenu(ctx: *UiContext, label_with_salt: []const u8, items: []const MenuItem) ?usize {
    const idx = ctx.tree.acquireNode(label_with_salt, .{
        .kind = .menu_bar_item,
        .size_x = .fit,
        .size_y = .{ .pixels = 24.0 },
        .text_style = .body,
    });
    ctx.tree.syncTextCache(idx, ui_tree.visibleLabel(label_with_salt), .body, ctx, UiContext.measureStyleText);
    if (idx == ui_tree.null_node) return null;

    const node = &ctx.tree.nodes[idx];
    const modal_blocked = (ctx.modal_active_prev_frame or ctx.modal_active_this_frame or ctx.modal_dismissed_this_frame) and !ctx.in_modal;
    const can_hit = node.hasLayoutFromPrevFrame(ctx.tree.frame_idx);
    const same_bar_open = ctx.in_menu_bar and ctx.menu_bar_key != 0 and ctx.open_menu_bar_key == ctx.menu_bar_key and ctx.open_popup_key != 0;
    const blocked_by_foreign_popup = ctx.popup_dismissed_this_frame or
        (ctx.open_popup_key != 0 and ctx.open_popup_key != node.key and !same_bar_open);
    const clipped_hit = node.rect.intersect(ctx.currentHitClip());
    const inside_open_popup = ctx.isPointInsideOpenPopup(ctx.input.mouse_x, ctx.input.mouse_y);
    const hovered_trigger = can_hit and !node.spec.disabled and !modal_blocked and !blocked_by_foreign_popup and
        !inside_open_popup and !clipped_hit.isEmpty() and clipped_hit.containsPoint(ctx.input.mouse_x, ctx.input.mouse_y);

    if (node.spec.disabled) {
        if (ctx.active_key == node.key) ctx.active_key = 0;
        node.hover_t = 0.0;
        node.active_t = 0.0;
        if (ctx.open_popup_key == node.key) {
            ctx.open_popup_key = 0;
            ctx.open_menu_bar_key = 0;
            ctx.open_menu_bar_node = ui_tree.null_node;
            ctx.popup_rect = .{};
            ctx.popup_kb_idx = null;
        }
    } else {
        if (hovered_trigger and (ctx.active_key == 0 or ctx.active_key == node.key)) {
            ctx.hot_key = node.key;
        }
        const hover_target: f32 = if (hovered_trigger) 1.0 else 0.0;
        node.hover_t = ctx.approachMicro(.hover, node.hover_t, hover_target);

        if (items.len > 0) {
            if (same_bar_open and ctx.open_popup_key != node.key and hovered_trigger) {
                // Clear previously highlighted sibling trigger on same-frame hover-switch
                if (ctx.open_menu_bar_node != ui_tree.null_node and ctx.open_menu_bar_node != idx and ctx.tree.nodes[ctx.open_menu_bar_node].alive) {
                    ctx.tree.nodes[ctx.open_menu_bar_node].spec.checked = false;
                }
                ctx.open_popup_key = node.key;
                ctx.open_menu_bar_node = idx;
                ctx.popup_opened_this_frame = true;
                ctx.popup_kb_idx = null;
                ctx.has_active_anim = true;
            } else if (hovered_trigger and ctx.input.mouse_pressed) {
                if (ctx.open_popup_key == node.key) {
                    ctx.open_popup_key = 0;
                    ctx.open_menu_bar_key = 0;
                    ctx.open_menu_bar_node = ui_tree.null_node;
                    ctx.popup_rect = .{};
                    ctx.popup_kb_idx = null;
                    ctx.popup_dismissed_this_frame = true;
                } else {
                    if (ctx.open_menu_bar_node != ui_tree.null_node and ctx.open_menu_bar_node != idx and ctx.tree.nodes[ctx.open_menu_bar_node].alive) {
                        ctx.tree.nodes[ctx.open_menu_bar_node].spec.checked = false;
                    }
                    ctx.open_popup_key = node.key;
                    ctx.open_menu_bar_key = ctx.menu_bar_key;
                    ctx.open_menu_bar_node = idx;
                    ctx.popup_opened_this_frame = true;
                    ctx.popup_kb_idx = null;
                }
            }
        }
    }

    var picked_out: ?usize = null;
    if (!node.spec.disabled and !modal_blocked and items.len > 0 and ctx.open_popup_key == node.key and can_hit) {
        const count = @min(items.len, max_popup_items);
        const item_h: f32 = 26.0;
        const pad_v: f32 = 4.0;
        const menu_size = measureMenuSize(ctx, items, count, item_h, pad_v);

        var menu_x = @max(0.0, node.rect.x);
        var menu_y = node.rect.y + node.rect.h + 2.0;
        if (menu_x + menu_size.w > ctx.logical_w - 6.0) menu_x = @max(6.0, ctx.logical_w - menu_size.w - 6.0);
        if (menu_y + menu_size.h > ctx.logical_h - 6.0) menu_y = @max(6.0, ctx.logical_h - menu_size.h - 6.0);

        const menu_rect = Rect{ .x = menu_x, .y = menu_y, .w = menu_size.w, .h = menu_size.h };
        ctx.popup_rect = menu_rect;

        const mouse_hovered = hitTestMenuItem(items, count, menu_rect, item_h, pad_v, ctx.input.mouse_x, ctx.input.mouse_y);
        if (mouse_hovered) |row| {
            if (@abs(ctx.input.mouseDeltaX()) > 0.5 or @abs(ctx.input.mouseDeltaY()) > 0.5) {
                ctx.popup_kb_idx = row;
            }
        }

        if (ctx.input.down_pressed) {
            ctx.popup_kb_idx = stepMenuItem(items, count, ctx.popup_kb_idx, 1);
        } else if (ctx.input.up_pressed) {
            ctx.popup_kb_idx = stepMenuItem(items, count, ctx.popup_kb_idx, -1);
        }

        if (!ctx.popup_opened_this_frame and ctx.input.enter_pressed) {
            if (ctx.popup_kb_idx) |kb| {
                if (kb < count and !items[kb].separator and items[kb].enabled) {
                    picked_out = kb;
                    ctx.open_popup_key = 0;
                    ctx.open_menu_bar_key = 0;
                    ctx.open_menu_bar_node = ui_tree.null_node;
                    ctx.popup_rect = .{};
                    ctx.popup_kb_idx = null;
                    ctx.popup_dismissed_this_frame = true;
                }
            }
        }

        if (!ctx.popup_opened_this_frame and (ctx.input.mouse_pressed or ctx.input.right_mouse_pressed)) {
            if (ctx.input.mouse_pressed and mouse_hovered != null) {
                picked_out = mouse_hovered;
                ctx.open_popup_key = 0;
                ctx.open_menu_bar_key = 0;
                ctx.open_menu_bar_node = ui_tree.null_node;
                ctx.popup_rect = .{};
                ctx.popup_kb_idx = null;
                ctx.popup_dismissed_this_frame = true;
            } else if (!menu_rect.containsPoint(ctx.input.mouse_x, ctx.input.mouse_y) and !hovered_trigger) {
                ctx.open_popup_key = 0;
                ctx.open_menu_bar_key = 0;
                ctx.open_menu_bar_node = ui_tree.null_node;
                ctx.popup_rect = .{};
                ctx.popup_kb_idx = null;
                ctx.popup_dismissed_this_frame = true;
            }
        }

        if (ctx.input.escape_pressed) {
            ctx.open_popup_key = 0;
            ctx.open_menu_bar_key = 0;
            ctx.open_menu_bar_node = ui_tree.null_node;
            ctx.popup_rect = .{};
            ctx.popup_kb_idx = null;
            ctx.popup_dismissed_this_frame = true;
        }

        if (ctx.open_popup_key == node.key) {
            const kb_hovered: ?usize = if (ctx.popup_kb_idx) |kb|
                (if (kb < count and !items[kb].separator and items[kb].enabled) kb else null)
            else
                null;
            populatePopupMenuCmd(&ctx.popup_menu, items, count, menu_rect, item_h, mouse_hovered orelse kb_hovered);
        }
    }

    node.spec.checked = (ctx.open_popup_key == node.key);
    return picked_out;
}

/// Button that opens a dropdown action menu below (or above when space is limited).
/// Returns the activated item index, or `null` otherwise.
pub fn menuButton(ctx: *UiContext, label_with_salt: []const u8, items: []const MenuItem) ?usize {
    const idx = ctx.tree.acquireNode(label_with_salt, .{
        .kind = .button,
        .size_x = .fit,
        .size_y = .{ .pixels = 28.0 },
        .text_style = .body,
        .has_dropdown = true,
    });
    ctx.tree.syncTextCache(idx, ui_tree.visibleLabel(label_with_salt), .body, ctx, UiContext.measureStyleText);
    if (idx == ui_tree.null_node) return null;

    const node = &ctx.tree.nodes[idx];
    const modal_blocked = (ctx.modal_active_prev_frame or ctx.modal_active_this_frame or ctx.modal_dismissed_this_frame) and !ctx.in_modal;
    const was_open = (ctx.open_popup_key == node.key);
    const sig = ctx.interactWithNode(idx, null);

    if (node.spec.disabled) {
        if (ctx.open_popup_key == node.key) {
            ctx.open_popup_key = 0;
            ctx.open_menu_bar_key = 0;
            ctx.open_menu_bar_node = ui_tree.null_node;
            ctx.popup_rect = .{};
            ctx.popup_kb_idx = null;
        }
    } else if (sig.clicked and items.len > 0) {
        if (was_open) {
            ctx.open_popup_key = 0;
            ctx.open_menu_bar_key = 0;
            ctx.open_menu_bar_node = ui_tree.null_node;
            ctx.popup_rect = .{};
            ctx.popup_kb_idx = null;
            ctx.popup_dismissed_this_frame = true;
        } else {
            if (ctx.open_menu_bar_node != ui_tree.null_node and ctx.tree.nodes[ctx.open_menu_bar_node].alive) {
                ctx.tree.nodes[ctx.open_menu_bar_node].spec.checked = false;
            }
            ctx.open_popup_key = node.key;
            ctx.open_menu_bar_key = 0;
            ctx.open_menu_bar_node = ui_tree.null_node;
            ctx.popup_opened_this_frame = true;
            ctx.popup_kb_idx = null;
        }
    }

    var picked_out: ?usize = null;
    if (!node.spec.disabled and !modal_blocked and items.len > 0 and ctx.open_popup_key == node.key and node.hasLayoutFromPrevFrame(ctx.tree.frame_idx)) {
        const count = @min(items.len, max_popup_items);
        const item_h: f32 = 26.0;
        const pad_v: f32 = 4.0;
        const menu_size = measureMenuSize(ctx, items, count, item_h, pad_v);

        var menu_x = node.rect.x;
        const space_below = ctx.logical_h - (node.rect.y + node.rect.h);
        var menu_y = if (space_below < menu_size.h + 6.0 and node.rect.y >= menu_size.h + 6.0)
            node.rect.y - menu_size.h - 2.0
        else
            node.rect.y + node.rect.h + 2.0;
        if (menu_x + menu_size.w > ctx.logical_w - 6.0) {
            menu_x = @max(6.0, ctx.logical_w - menu_size.w - 6.0);
        }
        menu_x = @max(6.0, menu_x);
        menu_y = @max(6.0, menu_y);

        const menu_rect = Rect{ .x = menu_x, .y = menu_y, .w = menu_size.w, .h = menu_size.h };
        ctx.popup_rect = menu_rect;

        const mouse_hovered = hitTestMenuItem(items, count, menu_rect, item_h, pad_v, ctx.input.mouse_x, ctx.input.mouse_y);
        if (mouse_hovered) |row| {
            if (@abs(ctx.input.mouseDeltaX()) > 0.5 or @abs(ctx.input.mouseDeltaY()) > 0.5) {
                ctx.popup_kb_idx = row;
            }
        }

        if (ctx.input.down_pressed) {
            ctx.popup_kb_idx = stepMenuItem(items, count, ctx.popup_kb_idx, 1);
        } else if (ctx.input.up_pressed) {
            ctx.popup_kb_idx = stepMenuItem(items, count, ctx.popup_kb_idx, -1);
        }

        if (!ctx.popup_opened_this_frame and ctx.input.enter_pressed) {
            if (ctx.popup_kb_idx) |kb| {
                if (kb < count and !items[kb].separator and items[kb].enabled) {
                    picked_out = kb;
                    ctx.open_popup_key = 0;
                    ctx.open_menu_bar_key = 0;
                    ctx.open_menu_bar_node = ui_tree.null_node;
                    ctx.popup_rect = .{};
                    ctx.popup_kb_idx = null;
                    ctx.popup_dismissed_this_frame = true;
                }
            }
        }

        if (!ctx.popup_opened_this_frame and (ctx.input.mouse_pressed or ctx.input.right_mouse_pressed)) {
            if (ctx.input.mouse_pressed and mouse_hovered != null) {
                picked_out = mouse_hovered;
                ctx.open_popup_key = 0;
                ctx.open_menu_bar_key = 0;
                ctx.open_menu_bar_node = ui_tree.null_node;
                ctx.popup_rect = .{};
                ctx.popup_kb_idx = null;
                ctx.popup_dismissed_this_frame = true;
            } else {
                const trigger_visible = node.rect.intersect(ctx.currentHitClip());
                const in_trigger = !trigger_visible.isEmpty() and trigger_visible.containsPoint(ctx.input.mouse_x, ctx.input.mouse_y);
                if (!menu_rect.containsPoint(ctx.input.mouse_x, ctx.input.mouse_y) and !in_trigger) {
                    ctx.open_popup_key = 0;
                    ctx.open_menu_bar_key = 0;
                    ctx.open_menu_bar_node = ui_tree.null_node;
                    ctx.popup_rect = .{};
                    ctx.popup_kb_idx = null;
                    ctx.popup_dismissed_this_frame = true;
                }
            }
        }

        if (ctx.input.escape_pressed) {
            ctx.open_popup_key = 0;
            ctx.open_menu_bar_key = 0;
            ctx.open_menu_bar_node = ui_tree.null_node;
            ctx.popup_rect = .{};
            ctx.popup_kb_idx = null;
            ctx.popup_dismissed_this_frame = true;
        }

        if (ctx.open_popup_key == node.key) {
            const kb_hovered: ?usize = if (ctx.popup_kb_idx) |kb|
                (if (kb < count and !items[kb].separator and items[kb].enabled) kb else null)
            else
                null;
            populatePopupMenuCmd(&ctx.popup_menu, items, count, menu_rect, item_h, mouse_hovered orelse kb_hovered);
        }
    }

    node.spec.checked = (ctx.open_popup_key == node.key);
    return picked_out;
}

const MenuSize = struct {
    w: f32,
    h: f32,
};

fn measureMenuSize(ctx: *UiContext, items: []const MenuItem, count: usize, item_h: f32, pad_v: f32) MenuSize {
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
    return .{ .w = menu_w, .h = menu_h };
}

fn hitTestMenuItem(items: []const MenuItem, count: usize, menu_rect: Rect, item_h: f32, pad_v: f32, mouse_x: f32, mouse_y: f32) ?usize {
    if (!menu_rect.containsPoint(mouse_x, mouse_y)) return null;
    var cur_y = menu_rect.y + pad_v;
    for (0..count) |i| {
        const it = items[i];
        const rh = if (it.separator) separator_h else item_h;
        if (mouse_y >= cur_y and mouse_y < cur_y + rh) {
            return if (!it.separator and it.enabled) i else null;
        }
        cur_y += rh;
    }
    return null;
}

fn stepMenuItem(items: []const MenuItem, count: usize, current: ?usize, dir: i32) ?usize {
    if (count == 0) return null;
    var idx: usize = if (current) |c| blk: {
        const clamped = @min(c, count - 1);
        break :blk if (dir >= 0) (clamped + 1) % count else (if (clamped == 0) count - 1 else clamped - 1);
    } else (if (dir >= 0) 0 else count - 1);

    for (0..count) |_| {
        if (!items[idx].separator and items[idx].enabled) return idx;
        idx = if (dir >= 0) (idx + 1) % count else (if (idx == 0) count - 1 else idx - 1);
    }
    return null;
}

fn populatePopupMenuCmd(cmd: *PopupMenuCmd, items: []const MenuItem, count: usize, menu_rect: Rect, item_h: f32, hovered_idx: ?usize) void {
    cmd.active = true;
    cmd.rect = menu_rect;
    cmd.item_h = item_h;
    cmd.item_count = count;
    cmd.selected_idx = null;
    cmd.hovered_idx = hovered_idx;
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
