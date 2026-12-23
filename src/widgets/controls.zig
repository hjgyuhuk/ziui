const std = @import("std");
const ui = @import("../ui.zig");
const ui_tree = @import("../ui_tree.zig");
const style = @import("../style.zig");
const layout = @import("layout.zig");

const UiContext = ui.UiContext;
const Rect = ui_tree.Rect;

pub fn button(ctx: *UiContext, label_with_salt: []const u8, selected: bool) bool {
    const idx = ctx.tree.acquireNode(label_with_salt, .{
        .kind = .button,
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 28.0 },
        .text_style = .body,
        .selected = selected,
    });
    ctx.tree.syncTextCache(idx, ui_tree.visibleLabel(label_with_salt), .body, ctx, UiContext.measureStyleText);
    return ctx.interactWithNode(idx, null).clicked;
}

fn stepBinaryTransition(ctx: *UiContext, idx: ui_tree.NodeIdx, on: bool) void {
    if (idx == ui_tree.null_node) return;
    var node = &ctx.tree.nodes[idx];
    const target: f32 = if (on) 1.0 else 0.0;
    if (!node.hasLayoutFromPrevFrame(ctx.tree.frame_idx)) {
        node.scroll_y = target;
    } else {
        node.scroll_y = ctx.approachMicro(.toggle, node.scroll_y, target);
    }
}

pub fn toggle(ctx: *UiContext, label_with_salt: []const u8, value: *bool) bool {
    const idx = ctx.tree.acquireNode(label_with_salt, .{
        .kind = .toggle,
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 28.0 },
        .text_style = .body,
        .checked = value.*,
    });
    ctx.tree.syncTextCache(idx, ui_tree.visibleLabel(label_with_salt), .body, ctx, UiContext.measureStyleText);
    const clicked = ctx.interactWithNode(idx, null).clicked;
    if (clicked) {
        value.* = !value.*;
        if (idx != ui_tree.null_node) ctx.tree.nodes[idx].spec.checked = value.*;
    }
    stepBinaryTransition(ctx, idx, value.*);
    return clicked;
}

pub fn checkbox(ctx: *UiContext, label_with_salt: []const u8, checked: *bool) bool {
    const idx = ctx.tree.acquireNode(label_with_salt, .{
        .kind = .checkbox,
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 24.0 },
        .text_style = .body,
        .checked = checked.*,
    });
    ctx.tree.syncTextCache(idx, ui_tree.visibleLabel(label_with_salt), .body, ctx, UiContext.measureStyleText);
    const clicked = ctx.interactWithNode(idx, null).clicked;
    if (clicked) {
        checked.* = !checked.*;
        if (idx != ui_tree.null_node) ctx.tree.nodes[idx].spec.checked = checked.*;
    }
    stepBinaryTransition(ctx, idx, checked.*);
    return clicked;
}

pub fn radio(ctx: *UiContext, label_with_salt: []const u8, selected: bool) bool {
    const idx = ctx.tree.acquireNode(label_with_salt, .{
        .kind = .radio,
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 24.0 },
        .text_style = .body,
        .selected = selected,
    });
    ctx.tree.syncTextCache(idx, ui_tree.visibleLabel(label_with_salt), .body, ctx, UiContext.measureStyleText);
    const clicked = ctx.interactWithNode(idx, null).clicked;
    if (clicked) ctx.has_active_anim = true;
    stepBinaryTransition(ctx, idx, selected);
    return clicked;
}

pub fn tabs(ctx: *UiContext, id: []const u8, labels: []const []const u8, active_idx: *usize) bool {
    var changed = false;
    var tab_nodes: [16]ui_tree.NodeIdx = @splat(ui_tree.null_node);
    layout.beginRow(ctx, id, .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 30.0 },
        .gap = 4.0,
    });
    for (labels, 0..) |tab_label, i| {
        const idx = ctx.tree.acquireNode(tab_label, .{
            .kind = .tab_item,
            .size_x = .{ .grow = 1.0 },
            .size_y = .{ .pixels = 30.0 },
            .text_style = .body,
            .selected = (active_idx.* == i),
        });
        if (i < tab_nodes.len) tab_nodes[i] = idx;
        ctx.tree.syncTextCache(idx, ui_tree.visibleLabel(tab_label), .body, ctx, UiContext.measureStyleText);
        if (ctx.interactWithNode(idx, null).clicked and active_idx.* != i) {
            active_idx.* = i;
            changed = true;
        }
    }
    if (changed) {
        const count = @min(labels.len, tab_nodes.len);
        for (0..count) |i| {
            const idx = tab_nodes[i];
            if (idx != ui_tree.null_node) {
                ctx.tree.nodes[idx].spec.selected = (active_idx.* == i);
            }
        }
    }
    layout.endContainer(ctx);
    return changed;
}

pub fn segmented(ctx: *UiContext, id: []const u8, labels: []const []const u8, active_idx: *usize) bool {
    var changed = false;
    var seg_nodes: [16]ui_tree.NodeIdx = @splat(ui_tree.null_node);
    layout.beginRow(ctx, id, .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 28.0 },
        .gap = 8.0,
    });
    for (labels, 0..) |item_label, i| {
        const idx = ctx.tree.acquireNode(item_label, .{
            .kind = .button,
            .size_x = .{ .grow = 1.0 },
            .size_y = .{ .pixels = 28.0 },
            .text_style = .body,
            .selected = (active_idx.* == i),
        });
        if (i < seg_nodes.len) seg_nodes[i] = idx;
        ctx.tree.syncTextCache(idx, ui_tree.visibleLabel(item_label), .body, ctx, UiContext.measureStyleText);
        if (ctx.interactWithNode(idx, null).clicked and active_idx.* != i) {
            active_idx.* = i;
            changed = true;
        }
    }
    if (changed) {
        const count = @min(labels.len, seg_nodes.len);
        for (0..count) |i| {
            const idx = seg_nodes[i];
            if (idx != ui_tree.null_node) {
                ctx.tree.nodes[idx].spec.selected = (active_idx.* == i);
            }
        }
    }
    layout.endContainer(ctx);
    return changed;
}

pub fn collapsibleHeader(ctx: *UiContext, label_with_salt: []const u8, expanded: *bool) bool {
    const idx = ctx.tree.acquireNode(label_with_salt, .{
        .kind = .collapsible,
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 26.0 },
        .text_style = .body,
        .checked = expanded.*,
    });
    ctx.tree.syncTextCache(idx, ui_tree.visibleLabel(label_with_salt), .body, ctx, UiContext.measureStyleText);
    if (ctx.interactWithNode(idx, null).clicked) {
        expanded.* = !expanded.*;
        if (idx != ui_tree.null_node) ctx.tree.nodes[idx].spec.checked = expanded.*;
        return true;
    }
    return false;
}

pub fn stepperInt(ctx: *UiContext, label_with_salt: []const u8, value: *i32, min_val: i32, max_val: i32, step: i32) bool {
    var changed = false;
    layout.beginRow(ctx, label_with_salt, .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 28.0 },
        .gap = 6.0,
    });

    const lbl_idx = ctx.tree.acquireNode("lbl", .{
        .kind = .label,
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 28.0 },
        .text_style = .body,
    });
    ctx.tree.syncTextCache(lbl_idx, ui_tree.visibleLabel(label_with_salt), .body, ctx, UiContext.measureStyleText);

    const dec_idx = ctx.tree.acquireNode("-", .{
        .kind = .button,
        .size_x = .{ .pixels = 26.0 },
        .size_y = .{ .pixels = 28.0 },
        .text_style = .body,
    });
    ctx.tree.syncTextCache(dec_idx, "-", .body, ctx, UiContext.measureStyleText);
    if (ctx.interactWithNode(dec_idx, null).clicked) {
        const next = @max(min_val, value.* - step);
        if (next != value.*) {
            value.* = next;
            changed = true;
        }
    }

    var val_buf: [24]u8 = undefined;
    const val_str = style.formatLabel(&val_buf, "{d}", .{value.*}, "0");
    const val_idx = ctx.tree.acquireNode("val", .{
        .kind = .button,
        .size_x = .{ .pixels = 42.0 },
        .size_y = .{ .pixels = 28.0 },
        .text_style = .body,
    });
    ctx.tree.syncTextCache(val_idx, val_str, .body, ctx, UiContext.measureStyleText);

    const inc_idx = ctx.tree.acquireNode("+", .{
        .kind = .button,
        .size_x = .{ .pixels = 26.0 },
        .size_y = .{ .pixels = 28.0 },
        .text_style = .body,
    });
    ctx.tree.syncTextCache(inc_idx, "+", .body, ctx, UiContext.measureStyleText);
    if (ctx.interactWithNode(inc_idx, null).clicked) {
        const next = @min(max_val, value.* + step);
        if (next != value.*) {
            value.* = next;
            changed = true;
        }
    }

    layout.endContainer(ctx);
    return changed;
}

const SliderTrackResult = struct {
    idx: ui_tree.NodeIdx,
    drag_norm: ?f32 = null,
};

fn acquireSliderTrack(ctx: *UiContext, label_with_salt: []const u8, fraction: f32) SliderTrackResult {
    const idx = ctx.tree.acquireNode(label_with_salt, .{
        .kind = .slider,
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 34.0 },
        .text_style = .body,
        .fraction = fraction,
    });
    ctx.tree.syncTextCache(idx, ui_tree.visibleLabel(label_with_salt), .body, ctx, UiContext.measureStyleText);

    if (idx != ui_tree.null_node) {
        const node = &ctx.tree.nodes[idx];
        const hit_rect = Rect{
            .x = node.rect.x,
            .y = node.rect.y + 14.0,
            .w = node.rect.w,
            .h = 20.0,
        };
        const sig = ctx.interactWithNode(idx, hit_rect);
        if (sig.dragging and node.rect.w > 1.0) {
            return .{
                .idx = idx,
                .drag_norm = style.normalizeRange(ctx.input.mouse_x, node.rect.x, node.rect.x + node.rect.w),
            };
        }
    }
    return .{ .idx = idx };
}

pub fn slider(ctx: *UiContext, label_with_salt: []const u8, value: *f32, min_val: f32, max_val: f32) bool {
    const track = acquireSliderTrack(ctx, label_with_salt, style.normalizeRange(value.*, min_val, max_val));
    var changed = false;
    if (track.drag_norm) |norm| {
        const next_val = style.lerp(min_val, max_val, norm);
        if (@abs(next_val - value.*) > 1e-5) {
            value.* = next_val;
            changed = true;
        }
        ctx.tree.nodes[track.idx].spec.fraction = style.normalizeRange(value.*, min_val, max_val);
    }

    var val_buf: [24]u8 = undefined;
    const val_str = style.formatLabel(&val_buf, "{d:.2}", .{value.*}, "0.00");
    ctx.tree.syncValueCache(track.idx, val_str, .body, ctx, UiContext.measureStyleText);
    return changed;
}

pub fn sliderInt(ctx: *UiContext, label_with_salt: []const u8, value: *i32, min_val: i32, max_val: i32) bool {
    const min_f: f32 = @floatFromInt(min_val);
    const max_f: f32 = @floatFromInt(max_val);
    const cur_f: f32 = @floatFromInt(std.math.clamp(value.*, min_val, max_val));
    const track = acquireSliderTrack(ctx, label_with_salt, style.normalizeRange(cur_f, min_f, max_f));

    var changed = false;
    if (track.drag_norm) |norm| {
        const next_i: i32 = std.math.clamp(@as(i32, @intFromFloat(@round(style.lerp(min_f, max_f, norm)))), min_val, max_val);
        if (next_i != value.*) {
            value.* = next_i;
            changed = true;
        }
        ctx.tree.nodes[track.idx].spec.fraction = style.normalizeRange(@as(f32, @floatFromInt(value.*)), min_f, max_f);
    }

    var val_buf: [24]u8 = undefined;
    const val_str = style.formatLabel(&val_buf, "{d}", .{value.*}, "0");
    ctx.tree.syncValueCache(track.idx, val_str, .body, ctx, UiContext.measureStyleText);
    return changed;
}
