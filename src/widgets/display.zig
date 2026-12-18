const std = @import("std");
const sokol = @import("sokol");
const sg = sokol.gfx;
const ui = @import("../ui.zig");
const ui_tree = @import("../ui_tree.zig");
const ui_render = @import("../ui_render.zig");
const renderer2d = @import("../renderer2d.zig");
const input = @import("../input.zig");

const UiContext = ui.UiContext;
const SizeSpec = ui_tree.SizeSpec;
const TextStyle = ui_tree.TextStyle;
const Tone = ui_tree.Tone;

pub const RowResult = struct {
    clicked: bool = false,
    double_clicked: bool = false,
    right_clicked: bool = false,
};

pub const TooltipCmd = struct {
    active: bool = false,
    anchor_x: f32 = 0.0,
    anchor_y: f32 = 0.0,
    len: u8 = 0,
    buf: [96]u8 = undefined,

    pub fn slice(self: *const TooltipCmd) []const u8 {
        return self.buf[0..self.len];
    }
};

pub fn label(ctx: *UiContext, id_with_salt: []const u8, text: []const u8, text_style: TextStyle, muted: bool) void {
    const h: f32 = switch (text_style) {
        .title => 22.0,
        .body => 18.0,
        .caption => 15.0,
    };
    const idx = ctx.tree.acquireNode(id_with_salt, .{
        .kind = .label,
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = h },
        .text_style = text_style,
        .muted_text = muted,
    });
    ctx.tree.syncTextCache(idx, text, text_style, ctx, UiContext.measureStyleText);
}

/// Single-line label that truncates with "..." at UTF-8 boundaries when narrower than text width.
pub fn labelEllipsis(ctx: *UiContext, id_with_salt: []const u8, text: []const u8, text_style: TextStyle, muted: bool) void {
    const h: f32 = switch (text_style) {
        .title => 22.0,
        .body => 18.0,
        .caption => 15.0,
    };
    const idx = ctx.tree.acquireNode(id_with_salt, .{
        .kind = .label,
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = h },
        .text_style = text_style,
        .muted_text = muted,
        .ellipsis = true,
    });
    ctx.tree.syncTextCache(idx, text, text_style, ctx, UiContext.measureStyleText);
}

/// Multi-line read-only wrapped text (up to 256 UTF-8 bytes) that auto-sizes its vertical height.
pub fn textWrapped(ctx: *UiContext, id_with_salt: []const u8, text: []const u8, text_style: TextStyle, muted: bool) void {
    const line_h: f32 = switch (text_style) {
        .title => 22.0,
        .body => 18.0,
        .caption => 15.0,
    };
    const idx = ctx.tree.acquireNode(id_with_salt, .{
        .kind = .wrapped_text,
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = line_h },
        .text_style = text_style,
        .muted_text = muted,
    });
    if (idx == ui_tree.null_node) return;

    var node = &ctx.tree.nodes[idx];
    const copy_len = input.clampToUtf8Boundary(text, ui_tree.max_value_bytes);
    @memcpy(node.value_buf[0..copy_len], text[0..copy_len]);
    node.value_len = @intCast(copy_len);

    var avail_w: f32 = 240.0;
    if (node.hasLayoutFromPrevFrame(ctx.tree.frame_idx) and node.rect.w > 16.0) {
        avail_w = node.rect.w;
    } else if (node.parent != ui_tree.null_node) {
        const p = &ctx.tree.nodes[node.parent];
        if (p.rect.w > 16.0) {
            const gutter: f32 = if (p.hasVerticalScrollbar()) ui_tree.scrollbar_gutter else 0.0;
            avail_w = @max(16.0, p.rect.w - p.spec.padding * 2.0 - gutter);
        }
    }

    const slot = ui_render.slotForStyle(text_style);
    const total_h = renderer2d.Renderer2D.measureWrappedHeight(&ctx.font_atlas, slot, node.valueSlice(), avail_w, line_h);
    node.spec.size_y = .{ .pixels = total_h };
}

/// Selectable list row with hover/selected highlight, ellipsis truncation, double-click, and right-click detection.
pub fn selectableRow(ctx: *UiContext, id_with_salt: []const u8, text: []const u8, selected: bool) RowResult {
    const idx = ctx.tree.acquireNode(id_with_salt, .{
        .kind = .selectable_row,
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 24.0 },
        .text_style = .body,
        .selected = selected,
    });
    ctx.tree.syncTextCache(idx, text, .body, ctx, UiContext.measureStyleText);
    const sig = ctx.interactWithNode(idx, null);

    var res: RowResult = .{};
    if (idx != ui_tree.null_node) {
        const key = ctx.tree.nodes[idx].key;
        if (sig.clicked) {
            res.clicked = true;
            if (ctx.last_click_key == key and (ctx.elapsed_time - ctx.last_click_time) <= 0.35) {
                res.double_clicked = true;
                ctx.last_click_key = 0;
            } else {
                ctx.last_click_key = key;
                ctx.last_click_time = ctx.elapsed_time;
            }
        }
        if (ctx.input.right_mouse_pressed) {
            const node = &ctx.tree.nodes[idx];
            const modal_blocked = (ctx.modal_active_prev_frame or ctx.modal_active_this_frame) and !ctx.in_modal;
            const inside_open_popup = ctx.isPointInsideOpenPopup(ctx.input.mouse_x, ctx.input.mouse_y);
            if (!modal_blocked and !inside_open_popup and node.hasLayoutFromPrevFrame(ctx.tree.frame_idx)) {
                const visible = node.rect.intersect(ctx.currentHitClip());
                if (!visible.isEmpty() and visible.containsPoint(ctx.input.mouse_x, ctx.input.mouse_y)) {
                    res.right_clicked = true;
                }
            }
        }
    }
    return res;
}

pub fn section(ctx: *UiContext, title: []const u8) void {
    label(ctx, title, ui_tree.visibleLabel(title), .caption, true);
}

pub fn metricRow(ctx: *UiContext, label_text: []const u8, value_text: []const u8) void {
    const idx = ctx.tree.acquireNode(label_text, .{
        .kind = .metric_row,
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 17.0 },
        .text_style = .body,
    });
    ctx.tree.syncTextCache(idx, ui_tree.visibleLabel(label_text), .body, ctx, UiContext.measureStyleText);
    ctx.tree.syncValueCache(idx, value_text, .body, ctx, UiContext.measureStyleText);
}

pub fn progressBar(ctx: *UiContext, id: []const u8, fraction: f32) void {
    _ = ctx.tree.acquireNode(id, .{
        .kind = .progress_bar,
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 10.0 },
        .fraction = std.math.clamp(fraction, 0.0, 1.0),
    });
}

pub fn badge(ctx: *UiContext, id_with_salt: []const u8, text: []const u8, tone: Tone) void {
    const idx = ctx.tree.acquireNode(id_with_salt, .{
        .kind = .badge,
        .size_x = .{ .pixels = 16.0 },
        .size_y = .{ .pixels = 20.0 },
        .text_style = .caption,
        .tone = tone,
    });
    ctx.tree.syncTextCache(idx, text, .caption, ctx, UiContext.measureStyleText);
    if (idx != ui_tree.null_node) {
        ctx.tree.nodes[idx].spec.size_x = .{ .pixels = ctx.tree.nodes[idx].cached_text_w + 16.0 };
    }
}

/// Embedded RGBA8 texture widget (for thumbnails, icons, or custom previews).
pub fn image(
    ctx: *UiContext,
    id: []const u8,
    view: sg.View,
    sampler: sg.Sampler,
    size_x: SizeSpec,
    size_y: SizeSpec,
    bordered: bool,
) void {
    const idx = ctx.tree.acquireNode(id, .{
        .kind = .image_box,
        .size_x = size_x,
        .size_y = size_y,
        .draw_border = bordered,
    });
    if (idx != ui_tree.null_node) {
        ctx.tree.nodes[idx].img_view_id = view.id;
        ctx.tree.nodes[idx].img_sampler_id = sampler.id;
    }
}

/// Attaches a floating tooltip to the immediately preceding widget when hovered.
pub fn tooltip(ctx: *UiContext, text: []const u8) void {
    const modal_blocked = (ctx.modal_active_prev_frame or ctx.modal_active_this_frame) and !ctx.in_modal;
    if (text.len == 0 or modal_blocked or ctx.active_key != 0 or ctx.open_popup_key != 0 or ctx.popup_dismissed_this_frame) return;
    const idx = ctx.tree.last_acquired;
    if (idx == ui_tree.null_node) return;
    const node = &ctx.tree.nodes[idx];
    if (!node.hasLayoutFromPrevFrame(ctx.tree.frame_idx)) return;

    const visible = node.rect.intersect(ctx.currentHitClip());
    if (visible.isEmpty() or !visible.containsPoint(ctx.input.mouse_x, ctx.input.mouse_y)) return;

    const n = input.clampToUtf8Boundary(text, ctx.tooltip_cmd.buf.len);
    if (n == 0) return;
    @memcpy(ctx.tooltip_cmd.buf[0..n], text[0..n]);
    ctx.tooltip_cmd.len = @intCast(n);
    ctx.tooltip_cmd.anchor_x = ctx.input.mouse_x;
    ctx.tooltip_cmd.anchor_y = ctx.input.mouse_y;
    ctx.tooltip_cmd.active = true;
}
