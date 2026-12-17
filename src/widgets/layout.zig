const std = @import("std");
const ui = @import("../ui.zig");
const ui_tree = @import("../ui_tree.zig");
const style = @import("../style.zig");

const UiContext = ui.UiContext;
const ContainerOpts = style.ContainerOpts;
const SizeSpec = ui_tree.SizeSpec;

pub fn beginColumn(ctx: *UiContext, id: []const u8, opts: ContainerOpts) void {
    const idx = ctx.tree.acquireNode(id, .{
        .kind = .container,
        .axis = .vertical,
        .size_x = opts.size_x,
        .size_y = opts.size_y,
        .padding = opts.padding,
        .gap = opts.gap,
        .draw_bg = opts.draw_bg,
        .draw_surface_bg = opts.draw_surface_bg,
        .draw_border = opts.draw_border,
        .draw_right_border = opts.draw_right_border,
    });
    ctx.tree.pushParent(idx);
}

pub fn beginRow(ctx: *UiContext, id: []const u8, opts: ContainerOpts) void {
    const idx = ctx.tree.acquireNode(id, .{
        .kind = .container,
        .axis = .horizontal,
        .size_x = opts.size_x,
        .size_y = opts.size_y,
        .padding = opts.padding,
        .gap = opts.gap,
        .draw_bg = opts.draw_bg,
        .draw_surface_bg = opts.draw_surface_bg,
        .draw_border = opts.draw_border,
        .draw_right_border = opts.draw_right_border,
    });
    ctx.tree.pushParent(idx);
}

pub fn beginCard(ctx: *UiContext, id: []const u8, size_y: SizeSpec) void {
    beginColumn(ctx, id, .{
        .size_x = .{ .grow = 1.0 },
        .size_y = size_y,
        .padding = 10.0,
        .gap = 8.0,
        .draw_surface_bg = true,
        .draw_border = true,
    });
}

/// Vertically scrollable, scissor-clipped container. Mouse wheel scrolls when hovered.
pub fn beginScrollArea(ctx: *UiContext, id: []const u8, opts: ContainerOpts) void {
    const idx = ctx.tree.acquireNode(id, .{
        .kind = .container,
        .axis = .vertical,
        .size_x = opts.size_x,
        .size_y = opts.size_y,
        .padding = opts.padding,
        .gap = opts.gap,
        .draw_bg = opts.draw_bg,
        .draw_surface_bg = opts.draw_surface_bg,
        .draw_border = opts.draw_border,
        .draw_right_border = opts.draw_right_border,
        .clip_scroll = true,
    });

    var clip_rect = ctx.currentHitClip();
    if (idx != ui_tree.null_node) {
        var node = &ctx.tree.nodes[idx];
        const can_hit = node.hasLayoutFromPrevFrame(ctx.tree.frame_idx);
        if (can_hit) {
            clip_rect = node.rect;
        }
        const visible = clip_rect.intersect(ctx.currentHitClip());
        const hovered = can_hit and
            ctx.open_popup_key == 0 and
            !visible.isEmpty() and
            visible.containsPoint(ctx.input.mouse_x, ctx.input.mouse_y);

        if (hovered and @abs(ctx.input.scroll_y) > 0.001) {
            const inner_h = @max(0.0, node.rect.h - opts.padding * 2.0);
            const max_scroll = @max(0.0, node.content_h - inner_h);
            node.scroll_y = std.math.clamp(node.scroll_y - ctx.input.scroll_y * 28.0, 0.0, max_scroll);
            ctx.input.scroll_y = 0.0;
        }
        if (can_hit and node.hasVerticalScrollbar()) {
            clip_rect.w = @max(0.0, clip_rect.w - ui_tree.scrollbar_gutter);
        }
    }

    ctx.pushHitClip(clip_rect);
    ctx.tree.pushParent(idx);
}

pub fn endScrollArea(ctx: *UiContext) void {
    ctx.tree.popParent();
    ctx.popHitClip();
}

pub fn endContainer(ctx: *UiContext) void {
    ctx.tree.popParent();
}

/// Draggable 6px-wide vertical splitter that resizes `left_width` within `[min_w, max_w]`.
pub fn verticalSplitter(ctx: *UiContext, id: []const u8, left_width: *f32, min_w: f32, max_w: f32) bool {
    const idx = ctx.tree.acquireNode(id, .{
        .kind = .splitter,
        .size_x = .{ .pixels = 6.0 },
        .size_y = .{ .grow = 1.0 },
    });
    const sig = ctx.interactWithNode(idx, null);
    if (idx != ui_tree.null_node) {
        var node = &ctx.tree.nodes[idx];
        if (sig.pressed) {
            // Remember pointer offset relative to left_width so clamping stays locked to cursor
            node.scroll_x = ctx.input.mouse_x - left_width.*;
        }
        if (sig.dragging) {
            const next = std.math.clamp(ctx.input.mouse_x - node.scroll_x, min_w, max_w);
            if (@abs(next - left_width.*) > 0.01) {
                left_width.* = next;
                return true;
            }
        }
    }
    return false;
}

pub fn spacer(ctx: *UiContext, id: []const u8, size_y: SizeSpec) void {
    _ = ctx.tree.acquireNode(id, .{
        .kind = .container,
        .size_x = .{ .grow = 1.0 },
        .size_y = size_y,
    });
}

pub fn separator(ctx: *UiContext, id: []const u8) void {
    _ = ctx.tree.acquireNode(id, .{
        .kind = .separator,
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 5.0 },
    });
}
