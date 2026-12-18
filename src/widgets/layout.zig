const std = @import("std");
const ui = @import("../ui.zig");
const ui_tree = @import("../ui_tree.zig");
const style = @import("../style.zig");
const window = @import("../platform/window.zig");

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

pub const VirtualListRange = struct {
    first: usize = 0,
    last: usize = 0,
    top_pad: f32 = 0.0,
    bottom_pad: f32 = 0.0,
    row_h: f32 = 24.0,
    gap: f32 = 0.0,
};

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
        const modal_blocked = (ctx.modal_active_prev_frame or ctx.modal_active_this_frame) and !ctx.in_modal;
        const hovered = can_hit and
            !node.spec.disabled and
            !modal_blocked and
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
            const inner_h = @max(0.0, node.rect.h - opts.padding * 2.0);
            const max_scroll = @max(1.0, node.content_h - inner_h);
            const track_hit = ui_tree.Rect{
                .x = node.rect.x + node.rect.w - ui_tree.scrollbar_gutter,
                .y = node.rect.y + 4.0,
                .w = ui_tree.scrollbar_gutter,
                .h = @max(1.0, node.rect.h - 8.0),
            };
            const ratio = std.math.clamp(inner_h / node.content_h, 0.1, 1.0);
            const thumb_h = @min(track_hit.h, @max(20.0, track_hit.h * ratio));
            const travel = @max(1.0, track_hit.h - thumb_h);
            const thumb_y = track_hit.y + @max(0.0, track_hit.h - thumb_h) * std.math.clamp(node.scroll_y / max_scroll, 0.0, 1.0);

            const sb_sig = ctx.interactWithNode(idx, track_hit);
            if (sb_sig.pressed) {
                if (ctx.input.mouse_y >= thumb_y and ctx.input.mouse_y <= thumb_y + thumb_h) {
                    // Preserve grab offset inside thumb (reuse idle scroll_x on vertical scroll container)
                    node.scroll_x = ctx.input.mouse_y - thumb_y;
                } else {
                    // Track click jumps thumb center directly under pointer and allows immediate drag
                    node.scroll_x = thumb_h * 0.5;
                    const t = std.math.clamp((ctx.input.mouse_y - node.scroll_x - track_hit.y) / travel, 0.0, 1.0);
                    node.scroll_y = t * max_scroll;
                }
            } else if (sb_sig.dragging) {
                const t = std.math.clamp((ctx.input.mouse_y - node.scroll_x - track_hit.y) / travel, 0.0, 1.0);
                node.scroll_y = t * max_scroll;
            }

            clip_rect.w = @max(0.0, clip_rect.w - ui_tree.scrollbar_gutter);
        } else {
            node.hover_t = 0.0;
            node.active_t = 0.0;
        }
    }

    ctx.pushHitClip(clip_rect);
    ctx.tree.pushParent(idx);
}

pub fn endScrollArea(ctx: *UiContext) void {
    ctx.tree.popParent();
    ctx.popHitClip();
}

/// Virtualized scroll list that only instantiates visible rows `[first, last)`.
/// Supports tens of thousands of items while staying well within `max_nodes`.
pub fn beginVirtualList(
    ctx: *UiContext,
    id: []const u8,
    total_count: usize,
    row_h: f32,
    opts: ContainerOpts,
) VirtualListRange {
    beginScrollArea(ctx, id, opts);

    const safe_row_h = @max(12.0, row_h);
    const gap = @max(0.0, opts.gap);
    const stride = safe_row_h + gap;

    var scroll_y: f32 = 0.0;
    var view_h: f32 = 240.0;
    const parent_idx = ctx.tree.currentParent();
    if (parent_idx != ui_tree.null_node) {
        const node = &ctx.tree.nodes[parent_idx];
        scroll_y = @max(0.0, node.scroll_y);
        if (node.hasLayoutFromPrevFrame(ctx.tree.frame_idx) and node.rect.h > 1.0) {
            view_h = @max(safe_row_h, node.rect.h - opts.padding * 2.0);
        } else if (opts.size_y == .pixels and opts.size_y.pixels > 1.0) {
            view_h = @max(safe_row_h, opts.size_y.pixels - opts.padding * 2.0);
        }
    }

    if (total_count == 0) {
        return .{ .first = 0, .last = 0, .row_h = safe_row_h, .gap = gap };
    }

    const raw_first: usize = @intFromFloat(@floor(scroll_y / stride));
    const first = @min(total_count, if (raw_first > 0) raw_first - 1 else 0);
    const visible_rows: usize = @intFromFloat(@ceil(view_h / stride));
    // Overscan by 2 rows below and cap to protect node pool in extreme viewports
    const last = @min(total_count, first + @min(@as(usize, 128), visible_rows + 3));

    const top_pad = if (first > 0)
        @max(0.0, @as(f32, @floatFromInt(first)) * stride - gap)
    else
        0.0;
    const rem = total_count - last;
    const bottom_pad = if (rem > 0)
        @max(0.0, @as(f32, @floatFromInt(rem)) * stride - gap)
    else
        0.0;

    if (first > 0) {
        spacer(ctx, "__vlist_top", .{ .pixels = top_pad });
    }

    return .{
        .first = first,
        .last = last,
        .top_pad = top_pad,
        .bottom_pad = bottom_pad,
        .row_h = safe_row_h,
        .gap = gap,
    };
}

pub fn endVirtualList(ctx: *UiContext, range: VirtualListRange) void {
    if (range.bottom_pad > 0.0) {
        spacer(ctx, "__vlist_bot", .{ .pixels = range.bottom_pad });
    }
    endScrollArea(ctx);
}

/// Centered modal dialog rendered above the main UI tree with a dimmed backdrop.
/// Blocks underlying UI & canvas interaction while open; closes on Escape when no popup/input is active.
pub fn beginModal(
    ctx: *UiContext,
    id: []const u8,
    title: []const u8,
    open: *bool,
    width: f32,
    height: f32,
) bool {
    if (!open.*) return false;

    if (!ctx.modal_active_prev_frame) {
        // Clear any lingering background focus/popup/drag state when modal first opens
        ctx.focused_key = 0;
        ctx.open_popup_key = 0;
        ctx.popup_rect = .{};
        ctx.active_key = 0;
    }

    if (ctx.input.escape_pressed and
        ctx.open_popup_key == 0 and
        !ctx.popup_dismissed_this_frame and
        ctx.focused_key == 0)
    {
        open.* = false;
        ctx.modal_dismissed_this_frame = true;
        return false;
    }

    const w = std.math.clamp(width, 200.0, @max(200.0, ctx.logical_w - 32.0));
    const h = std.math.clamp(height, 120.0, @max(120.0, ctx.logical_h - 32.0));
    const rect = ui_tree.Rect{
        .x = @round((ctx.logical_w - w) * 0.5),
        .y = @round((ctx.logical_h - h) * 0.5),
        .w = w,
        .h = h,
    };

    if (ctx.tree.beginModalRoot(id, rect, .{
        .kind = .container,
        .axis = .vertical,
        .size_x = .{ .pixels = w },
        .size_y = .{ .pixels = h },
        .padding = 14.0,
        .gap = 10.0,
        .draw_bg = true,
        .draw_border = true,
    }) == ui_tree.null_node) {
        return false;
    }
    ctx.modal_active_this_frame = true;
    ctx.in_modal = true;
    ctx.pushUnclippedHitClip(rect);

    if (title.len > 0) {
        ctx.label("__modal_title", title, .title, false);
        separator(ctx, "__modal_sep");
    }
    return true;
}

pub fn endModal(ctx: *UiContext) void {
    ctx.tree.popParent();
    ctx.popHitClip();
    ctx.in_modal = false;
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

/// Draggable 6px-tall horizontal splitter that resizes `top_height` within `[min_h, max_h]`.
pub fn horizontalSplitter(ctx: *UiContext, id: []const u8, top_height: *f32, min_h: f32, max_h: f32) bool {
    const idx = ctx.tree.acquireNode(id, .{
        .kind = .splitter,
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 6.0 },
    });
    const sig = ctx.interactWithNode(idx, null);
    if (idx != ui_tree.null_node) {
        var node = &ctx.tree.nodes[idx];
        if (sig.pressed) {
            node.scroll_y = ctx.input.mouse_y - top_height.*;
        }
        if (sig.dragging) {
            const next = std.math.clamp(ctx.input.mouse_y - node.scroll_y, min_h, max_h);
            if (@abs(next - top_height.*) > 0.01) {
                top_height.* = next;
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

pub const csd_titlebar_height: f32 = 32.0;

/// Minimal client-side decoration title bar rendered only when the active platform requires CSD
/// (e.g. GNOME Wayland without `xdg-decoration`). Returns `true` when rendered (height = 32px).
pub fn windowTitleBar(ctx: *UiContext, id: []const u8, title: []const u8) bool {
    if (!window.usesClientSideDecoration()) return false;

    beginRow(ctx, id, .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = csd_titlebar_height },
        .padding = 4.0,
        .gap = 4.0,
        .draw_surface_bg = true,
        .draw_border = true,
    });

    // Draggable title area (press initiates compositor move; double-click toggles maximize)
    const drag_idx = ctx.tree.acquireNode("__csd_drag", .{
        .kind = .label,
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 24.0 },
        .padding = 6.0,
        .text_style = .body,
        .ellipsis = true,
    });
    ctx.tree.syncTextCache(drag_idx, title, .body, ctx, UiContext.measureStyleText);
    const drag_sig = ctx.interactWithNode(drag_idx, null);
    if (drag_sig.pressed and drag_idx != ui_tree.null_node) {
        const key = ctx.tree.nodes[drag_idx].key;
        if (ctx.last_click_key == key and (ctx.elapsed_time - ctx.last_click_time) <= 0.35) {
            ctx.last_click_key = 0;
            window.toggleMaximize();
        } else {
            ctx.last_click_key = key;
            ctx.last_click_time = ctx.elapsed_time;
            ctx.active_key = 0;
            ctx.input.mouse_down = false;
            window.beginWindowMove();
        }
    }

    // Maximize button
    const max_idx = ctx.tree.acquireNode("__csd_max", .{
        .kind = .button,
        .size_x = .{ .pixels = 26.0 },
        .size_y = .{ .pixels = 24.0 },
        .text_style = .caption,
    });
    ctx.tree.syncTextCache(max_idx, "□", .caption, ctx, UiContext.measureStyleText);
    if (ctx.interactWithNode(max_idx, null).clicked) {
        window.toggleMaximize();
    }

    // Close button
    const close_idx = ctx.tree.acquireNode("__csd_close", .{
        .kind = .button,
        .size_x = .{ .pixels = 26.0 },
        .size_y = .{ .pixels = 24.0 },
        .text_style = .body,
    });
    ctx.tree.syncTextCache(close_idx, "×", .body, ctx, UiContext.measureStyleText);
    if (ctx.interactWithNode(close_idx, null).clicked) {
        window.requestQuit();
    }

    endContainer(ctx);
    return true;
}
