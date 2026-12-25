const std = @import("std");
const sokol = @import("sokol");
const sg = sokol.gfx;
const style = @import("style.zig");
const ui_tree = @import("ui_tree.zig");
const font_atlas = @import("font_atlas.zig");
const renderer2d = @import("renderer2d.zig");
const display_widget = @import("widgets/display.zig");
const select_widget = @import("widgets/select.zig");
const motion = @import("motion/motion.zig");

const Color = style.Color;
const Rect = ui_tree.Rect;
const TextStyle = ui_tree.TextStyle;
const Pose2D = motion.Pose2D;

fn applyPoseToRect(r: Rect, pose: Pose2D) Rect {
    const w = @max(0.0, r.w * pose.scale_x);
    const h = @max(0.0, r.h * pose.scale_y);
    return .{
        .x = r.x + (r.w - w) * 0.5 + pose.dx,
        .y = r.y + (r.h - h) * 0.5 + pose.dy,
        .w = w,
        .h = h,
    };
}

fn applyPoseTopAnchored(r: Rect, pose: Pose2D) Rect {
    const w = @max(0.0, r.w * pose.scale_x);
    const h = @max(0.0, r.h * pose.scale_y);
    return .{
        .x = r.x + (r.w - w) * 0.5 + pose.dx,
        .y = r.y + pose.dy,
        .w = w,
        .h = h,
    };
}

fn mulAlpha(c: Color, a: f32) Color {
    return .{ .r = c.r, .g = c.g, .b = c.b, .a = c.a * a };
}

pub fn slotForStyle(text_style: TextStyle) font_atlas.FontSlot {
    return switch (text_style) {
        .title => .title_semibold,
        .body => .body,
        .caption => .caption,
    };
}

pub fn slotForStyleAndWeight(text_style: TextStyle, weight: ?ui_tree.FontWeight) font_atlas.FontSlot {
    const w = weight orelse return slotForStyle(text_style);
    const style_idx: u8 = switch (text_style) {
        .title => 0,
        .body => 1,
        .caption => 2,
    };
    const atlas_w: font_atlas.FontWeight = switch (w) {
        .regular => .regular,
        .medium => .medium,
        .semibold => .semibold,
        .bold => .bold,
    };
    return font_atlas.FontSlot.fromStyleAndWeight(style_idx, atlas_w);
}

pub fn renderTree(
    tree: *const ui_tree.UiTree,
    theme: *const style.Theme,
    atlas: *font_atlas.FontAtlas,
    renderer: *renderer2d.Renderer2D,
    dpi_scale: f32,
    elapsed_time: f32,
    blink_time: f32,
    preedit: []const u8,
) void {
    if (tree.root_idx == ui_tree.null_node) return;
    renderNode(tree, tree.root_idx, theme, atlas, renderer, dpi_scale, elapsed_time, blink_time, preedit, 0.0, 0.0);
}

fn packColor(c: Color) u32 {
    return renderer2d.packRgba(c.r, c.g, c.b, c.a);
}

fn drawFilledRect(renderer: *renderer2d.Renderer2D, rect: Rect, color: Color) void {
    renderer.pushFilledRect(rect.x, rect.y, rect.w, rect.h, color.r, color.g, color.b, color.a);
}

fn drawRectOutline(renderer: *renderer2d.Renderer2D, rect: Rect, color: Color) void {
    renderer.pushRectOutline(rect.x, rect.y, rect.w, rect.h, color.r, color.g, color.b, color.a);
}

fn drawRoundedRect(renderer: *renderer2d.Renderer2D, rect: Rect, radius: f32, fill: Color, border_w: f32, border: Color) void {
    renderer.pushRoundedRect(rect.x, rect.y, rect.w, rect.h, radius, packColor(fill), border_w, packColor(border));
}

fn drawRoundedRectEx(renderer: *renderer2d.Renderer2D, rect: Rect, radii: [4]f32, fill: Color, border_w: f32, border: Color) void {
    renderer.pushRoundedRectEx(rect.x, rect.y, rect.w, rect.h, radii, packColor(fill), border_w, packColor(border), 0.0);
}

fn drawSoftShadow(renderer: *renderer2d.Renderer2D, theme: *const style.Theme, rect: Rect, radius: f32, offset_y: f32, blur: f32, dark_alpha: f32, light_alpha: f32, opacity: f32) void {
    const is_dark = (theme.panel_bg.r + theme.panel_bg.g + theme.panel_bg.b) < 1.5;
    const a = (if (is_dark) dark_alpha else light_alpha) * opacity;
    if (a <= 0.001) return;
    renderer.pushSoftShadow(rect.x, rect.y + offset_y, rect.w, rect.h, radius, blur, renderer2d.packRgba(0.0, 0.0, 0.0, a));
}

fn pillRadius(theme: *const style.Theme, dim: f32) f32 {
    return if (theme.radius_sm > 0.0) dim * 0.5 else 0.0;
}

fn renderNode(
    tree: *const ui_tree.UiTree,
    idx: ui_tree.NodeIdx,
    theme: *const style.Theme,
    atlas: *font_atlas.FontAtlas,
    renderer: *renderer2d.Renderer2D,
    dpi_scale: f32,
    elapsed_time: f32,
    blink_time: f32,
    active_preedit: []const u8,
    offset_x: f32,
    offset_y: f32,
) void {
    const node = &tree.nodes[idx];
    const has_local_offset = @abs(node.spec.offset_x) > 0.01;
    if (has_local_offset) {
        const clip_r = Rect{
            .x = node.rect.x + offset_x,
            .y = node.rect.y + offset_y,
            .w = node.rect.w,
            .h = node.rect.h,
        };
        const sc_x: i32 = @max(0, @as(i32, @intFromFloat(@floor(clip_r.x * dpi_scale))));
        const sc_y: i32 = @max(0, @as(i32, @intFromFloat(@floor(clip_r.y * dpi_scale))));
        const sc_w: i32 = @max(0, @as(i32, @intFromFloat(@ceil(clip_r.w * dpi_scale))));
        const sc_h: i32 = @max(0, @as(i32, @intFromFloat(@ceil(clip_r.h * dpi_scale))));
        renderer.pushScissor(.{ .x = sc_x, .y = sc_y, .w = sc_w, .h = sc_h });
    }
    const cur_offset_x = offset_x + node.spec.offset_x;
    const rect = Rect{
        .x = node.rect.x + cur_offset_x,
        .y = node.rect.y + offset_y,
        .w = node.rect.w,
        .h = node.rect.h,
    };

    switch (node.spec.kind) {
        .container => {
            if (node.spec.radius > 0.0 and (node.spec.draw_bg or node.spec.draw_surface_bg or node.spec.draw_border)) {
                const fill = if (node.spec.draw_bg)
                    theme.panel_bg
                else if (node.spec.draw_surface_bg)
                    theme.surface
                else
                    Color{ .r = 0.0, .g = 0.0, .b = 0.0, .a = 0.0 };
                drawRoundedRect(
                    renderer,
                    rect,
                    node.spec.radius,
                    fill,
                    if (node.spec.draw_border) 1.0 else 0.0,
                    theme.border,
                );
            } else {
                if (node.spec.draw_bg) {
                    drawFilledRect(renderer, rect, theme.panel_bg);
                } else if (node.spec.draw_surface_bg) {
                    drawFilledRect(renderer, rect, theme.surface);
                }
                if (node.spec.draw_border) {
                    drawRectOutline(renderer, rect, theme.border);
                }
            }
            if (node.spec.draw_right_border) {
                drawFilledRect(renderer, .{ .x = rect.x + rect.w - 1.0, .y = rect.y, .w = 1.0, .h = rect.h }, theme.border);
            }
        },
        .splitter => {
            const bg = Color.mix(theme.panel_bg, theme.surface_hover, @max(node.hover_t, node.active_t));
            drawFilledRect(renderer, rect, bg);
            const line_c = Color.mix(theme.border, theme.accent, @max(node.hover_t, node.active_t));
            const line_t: f32 = if (node.hover_t > 0.1 or node.active_t > 0.1) 2.0 else 1.0;
            if (rect.w > rect.h) {
                drawFilledRect(renderer, .{
                    .x = rect.x,
                    .y = rect.y + (rect.h - line_t) * 0.5,
                    .w = rect.w,
                    .h = line_t,
                }, line_c);
            } else {
                drawFilledRect(renderer, .{
                    .x = rect.x + (rect.w - line_t) * 0.5,
                    .y = rect.y,
                    .w = line_t,
                    .h = rect.h,
                }, line_c);
            }
        },
        .label => {
            const base_color = if (node.spec.selected)
                theme.text_on_accent
            else if (node.spec.muted_text)
                theme.text_muted
            else
                theme.text_primary;
            const alpha = if (node.spec.disabled) base_color.a * 0.45 else base_color.a;
            const slot = slotForStyleAndWeight(node.spec.text_style, node.spec.font_weight);
            const py = rect.y + (rect.h + atlas.capHeightLogical(slot)) * 0.5 - atlas.ascentLogical(slot);
            const pad = node.spec.padding;
            if (node.spec.ellipsis) {
                renderer.pushTextEllipsis(atlas, slot, rect.x + pad, py, @max(0.0, rect.w - pad * 2.0), node.textSlice(), base_color.r, base_color.g, base_color.b, alpha);
            } else {
                renderer.pushText(atlas, slot, rect.x + pad, py, node.textSlice(), base_color.r, base_color.g, base_color.b, alpha);
            }
        },
        .wrapped_text => {
            const color = if (node.spec.muted_text) theme.text_muted else theme.text_primary;
            const alpha = if (node.spec.disabled) color.a * 0.45 else color.a;
            const slot = slotForStyleAndWeight(node.spec.text_style, node.spec.font_weight);
            const line_h: f32 = switch (node.spec.text_style) {
                .title => 22.0,
                .body => 18.0,
                .caption => 15.0,
            };
            const top_pad = (line_h - atlas.capHeightLogical(slot)) * 0.5;
            renderer.pushTextWrapped(atlas, slot, rect.x, rect.y + top_pad - (atlas.ascentLogical(slot) - atlas.capHeightLogical(slot)), rect.w, line_h, node.valueSlice(), color.r, color.g, color.b, alpha);
        },
        .selectable_row => {
            if (node.spec.selected) {
                drawRoundedRect(renderer, rect, theme.radius_sm, Color.mix(theme.accent, theme.accent_hover, node.hover_t * 0.5), 0.0, theme.border);
            } else if (node.hover_t > 0.01) {
                drawRoundedRect(renderer, rect, theme.radius_sm, Color{ .r = theme.surface_hover.r, .g = theme.surface_hover.g, .b = theme.surface_hover.b, .a = node.hover_t }, 0.0, theme.border);
            }
            if (node.first_child == ui_tree.null_node) {
                const fg = if (node.spec.selected) theme.text_on_accent else theme.text_primary;
                const alpha = if (node.spec.disabled) fg.a * 0.45 else fg.a;
                const slot = slotForStyle(node.spec.text_style);
                const py = rect.y + (rect.h + atlas.capHeightLogical(slot)) * 0.5 - atlas.ascentLogical(slot);
                renderer.pushTextEllipsis(atlas, slot, rect.x + 8.0, py, @max(0.0, rect.w - 16.0), node.textSlice(), fg.r, fg.g, fg.b, alpha);
            }
        },
        .tree_node => {
            if (node.spec.selected) {
                drawRoundedRect(renderer, rect, theme.radius_sm, Color.mix(theme.accent, theme.accent_hover, node.hover_t * 0.5), 0.0, theme.border);
            } else if (node.hover_t > 0.01) {
                drawRoundedRect(renderer, rect, theme.radius_sm, Color{ .r = theme.surface_hover.r, .g = theme.surface_hover.g, .b = theme.surface_hover.b, .a = node.hover_t }, 0.0, theme.border);
            }
            const fg = if (node.spec.selected) theme.text_on_accent else theme.text_primary;
            const alpha = if (node.spec.disabled) fg.a * 0.45 else fg.a;
            const slot = slotForStyle(node.spec.text_style);
            const py = rect.y + (rect.h + atlas.capHeightLogical(slot)) * 0.5 - atlas.ascentLogical(slot);
            const arrow_x = rect.x + 10.0 + node.spec.indent_px;
            const arrow_y = rect.y + rect.h * 0.5;
            if (node.spec.has_children) {
                const arrow_c = if (node.spec.selected) theme.text_on_accent else theme.text_muted;
                if (node.spec.checked) {
                    renderer.pushTriangle(arrow_x - 3.5, arrow_y - 2.0, arrow_x + 3.5, arrow_y - 2.0, arrow_x, arrow_y + 2.5, arrow_c.r, arrow_c.g, arrow_c.b, alpha);
                } else {
                    renderer.pushTriangle(arrow_x - 2.0, arrow_y - 3.5, arrow_x + 2.5, arrow_y, arrow_x - 2.0, arrow_y + 3.5, arrow_c.r, arrow_c.g, arrow_c.b, alpha);
                }
            }
            const text_x = arrow_x + 10.0;
            const max_w = @max(0.0, rect.x + rect.w - text_x - 6.0);
            renderer.pushTextEllipsis(atlas, slot, text_x, py, max_w, node.textSlice(), fg.r, fg.g, fg.b, alpha);
        },
        .table_header_cell => {
            if (node.hover_t > 0.01) {
                drawFilledRect(renderer, rect, Color{ .r = theme.surface_hover.r, .g = theme.surface_hover.g, .b = theme.surface_hover.b, .a = node.hover_t });
            }
            if (node.spec.draw_right_border) {
                drawFilledRect(renderer, .{ .x = rect.x + rect.w - 1.0, .y = rect.y + 4.0, .w = 1.0, .h = @max(0.0, rect.h - 8.0) }, theme.border);
            }
            const fg = if (node.spec.sort_dir != 0) theme.text_primary else theme.text_muted;
            const alpha = if (node.spec.disabled) fg.a * 0.45 else fg.a;
            const header_slot = font_atlas.FontSlot.caption_semibold;
            const py = rect.y + (rect.h + atlas.capHeightLogical(header_slot)) * 0.5 - atlas.ascentLogical(header_slot);
            var label_max_w = @max(0.0, rect.w - 12.0);
            if (node.spec.sort_dir != 0) {
                const sx = rect.x + rect.w - 10.0;
                const sy = rect.y + rect.h * 0.5;
                if (node.spec.sort_dir > 0) {
                    renderer.pushTriangle(sx - 3.5, sy + 2.0, sx + 3.5, sy + 2.0, sx, sy - 2.5, theme.accent.r, theme.accent.g, theme.accent.b, alpha);
                } else {
                    renderer.pushTriangle(sx - 3.5, sy - 2.0, sx + 3.5, sy - 2.0, sx, sy + 2.5, theme.accent.r, theme.accent.g, theme.accent.b, alpha);
                }
                label_max_w = @max(0.0, label_max_w - 14.0);
            }
            renderer.pushTextEllipsis(atlas, header_slot, rect.x + 6.0, py, label_max_w, node.textSlice(), fg.r, fg.g, fg.b, alpha);
        },
        .separator => {
            drawFilledRect(renderer, .{ .x = rect.x, .y = rect.y + rect.h * 0.5, .w = rect.w, .h = 1.0 }, theme.border);
        },
        .metric_row => {
            const slot = slotForStyle(node.spec.text_style);
            const py = rect.y + (rect.h + atlas.capHeightLogical(slot)) * 0.5 - atlas.ascentLogical(slot);
            renderer.pushText(atlas, slot, rect.x, py, node.textSlice(), theme.text_muted.r, theme.text_muted.g, theme.text_muted.b, theme.text_muted.a);
            renderer.pushText(atlas, slot, rect.x + rect.w - node.cached_value_w, py, node.valueSlice(), theme.text_primary.r, theme.text_primary.g, theme.text_primary.b, theme.text_primary.a);
        },
        .button => {
            const is_highlighted = node.spec.selected or node.spec.checked;
            const idle_bg = if (node.spec.borderless)
                Color{ .r = theme.surface_hover.r, .g = theme.surface_hover.g, .b = theme.surface_hover.b, .a = 0.0 }
            else
                theme.surface;
            const base_bg = if (node.spec.disabled)
                (if (node.spec.borderless) idle_bg else theme.panel_bg)
            else if (is_highlighted)
                Color.mix(theme.accent, theme.accent_hover, node.hover_t)
            else
                Color.mix(
                    Color.mix(idle_bg, theme.surface_hover, node.hover_t),
                    theme.surface_active,
                    node.active_t,
                );
            const border = if (node.spec.disabled)
                Color{ .r = theme.border.r, .g = theme.border.g, .b = theme.border.b, .a = 0.55 }
            else
                Color.mix(theme.border, theme.accent, if (is_highlighted) 1.0 else node.hover_t);
            const fg = if (node.spec.disabled)
                Color{ .r = theme.text_muted.r, .g = theme.text_muted.g, .b = theme.text_muted.b, .a = 0.5 }
            else if (is_highlighted)
                theme.text_on_accent
            else
                theme.text_primary;

            const btn_r = if (node.spec.radius > 0.0) node.spec.radius else theme.radius_md;
            if (base_bg.a > 0.001 or !node.spec.borderless) {
                drawRoundedRect(
                    renderer,
                    rect,
                    btn_r,
                    base_bg,
                    if (node.spec.borderless) 0.0 else 1.0,
                    border,
                );
            }

            const slot = slotForStyle(node.spec.text_style);
            const text_area_w = if (node.spec.has_dropdown) @max(0.0, rect.w - 14.0) else rect.w;
            const py = rect.y + (rect.h + atlas.capHeightLogical(slot)) * 0.5 - atlas.ascentLogical(slot);
            if (node.cached_text_w > text_area_w - 4.0) {
                const inner_text_w = @max(0.0, text_area_w - 12.0);
                renderer.pushTextEllipsis(atlas, slot, rect.x + 6.0, py, inner_text_w, node.textSlice(), fg.r, fg.g, fg.b, fg.a);
            } else {
                const px = rect.x + (text_area_w - node.cached_text_w) * 0.5;
                renderer.pushText(atlas, slot, px, py, node.textSlice(), fg.r, fg.g, fg.b, fg.a);
            }

            if (node.spec.has_dropdown) {
                const cx = rect.x + rect.w - 10.0;
                const cy = rect.y + rect.h * 0.5;
                if (node.spec.checked) {
                    renderer.pushTriangle(cx - 3.5, cy + 2.0, cx + 3.5, cy + 2.0, cx, cy - 2.5, fg.r, fg.g, fg.b, fg.a);
                } else {
                    renderer.pushTriangle(cx - 3.5, cy - 2.0, cx + 3.5, cy - 2.0, cx, cy + 2.5, fg.r, fg.g, fg.b, fg.a);
                }
            }
        },
        .tab_item => {
            const bg = Color.mix(theme.panel_bg, theme.surface_hover, node.hover_t);
            drawRoundedRectEx(renderer, rect, .{ theme.radius_sm, theme.radius_sm, 0.0, 0.0 }, bg, 0.0, theme.border);

            const fg = if (node.spec.selected) theme.text_primary else Color.mix(theme.text_muted, theme.text_primary, node.hover_t);
            const slot = slotForStyle(node.spec.text_style);
            const px = rect.x + (rect.w - node.cached_text_w) * 0.5;
            const py = rect.y + (rect.h + atlas.capHeightLogical(slot)) * 0.5 - atlas.ascentLogical(slot);
            renderer.pushText(atlas, slot, px, py, node.textSlice(), fg.r, fg.g, fg.b, fg.a);

            const bar_h: f32 = if (node.spec.selected) 2.0 else 1.0;
            const bar_c = if (node.spec.selected) theme.accent else theme.border;
            drawFilledRect(renderer, .{ .x = rect.x, .y = rect.y + rect.h - bar_h, .w = rect.w, .h = bar_h }, bar_c);
        },
        .collapsible => {
            const bg = Color.mix(theme.surface, theme.surface_hover, node.hover_t);
            drawRoundedRect(renderer, rect, theme.radius_md, bg, 1.0, Color.mix(theme.border, theme.accent, node.hover_t));

            const cx = rect.x + 12.0;
            const cy = rect.y + rect.h * 0.5;
            if (node.spec.checked) {
                renderer.pushTriangle(cx - 4.0, cy - 2.0, cx + 4.0, cy - 2.0, cx, cy + 3.0, theme.text_muted.r, theme.text_muted.g, theme.text_muted.b, theme.text_muted.a);
            } else {
                renderer.pushTriangle(cx - 2.0, cy - 4.0, cx + 3.0, cy, cx - 2.0, cy + 4.0, theme.text_muted.r, theme.text_muted.g, theme.text_muted.b, theme.text_muted.a);
            }

            const slot = slotForStyle(node.spec.text_style);
            const py = rect.y + (rect.h + atlas.capHeightLogical(slot)) * 0.5 - atlas.ascentLogical(slot);
            renderer.pushText(atlas, slot, rect.x + 24.0, py, node.textSlice(), theme.text_primary.r, theme.text_primary.g, theme.text_primary.b, theme.text_primary.a);
        },
        .toggle => {
            const row_bg = Color.mix(theme.surface, theme.surface_hover, node.hover_t);
            const border = Color.mix(theme.border, theme.accent, node.hover_t);
            drawRoundedRect(renderer, rect, theme.radius_md, row_bg, 1.0, border);

            const slot = slotForStyle(node.spec.text_style);
            const py = rect.y + (rect.h + atlas.capHeightLogical(slot)) * 0.5 - atlas.ascentLogical(slot);
            renderer.pushText(atlas, slot, rect.x + 10.0, py, node.textSlice(), theme.text_primary.r, theme.text_primary.g, theme.text_primary.b, theme.text_primary.a);

            const track_w: f32 = 34.0;
            const track_h: f32 = 16.0;
            const track = Rect{
                .x = rect.x + rect.w - track_w - 10.0,
                .y = rect.y + (rect.h - track_h) * 0.5,
                .w = track_w,
                .h = track_h,
            };
            const toggle_t = std.math.clamp(node.scroll_y, 0.0, 1.0);
            drawRoundedRect(renderer, track, pillRadius(theme, track_h), Color.mix(theme.border, theme.accent, toggle_t), 0.0, theme.border);

            const knob_size: f32 = 12.0;
            const knob_x = track.x + 2.0 + (track.w - knob_size - 4.0) * toggle_t;
            drawRoundedRect(renderer, .{
                .x = knob_x,
                .y = track.y + 2.0,
                .w = knob_size,
                .h = knob_size,
            }, pillRadius(theme, knob_size), theme.text_on_accent, 0.0, theme.border);
        },
        .checkbox => {
            const box_size: f32 = 16.0;
            const box = Rect{
                .x = rect.x,
                .y = rect.y + (rect.h - box_size) * 0.5,
                .w = box_size,
                .h = box_size,
            };
            const check_t = std.math.clamp(node.scroll_y, 0.0, 1.0);
            const unchecked_bg = Color.mix(theme.surface, theme.surface_hover, node.hover_t);
            const checked_bg = Color.mix(theme.accent, theme.accent_hover, node.hover_t);
            drawRoundedRect(renderer, box, theme.radius_sm, Color.mix(unchecked_bg, checked_bg, check_t), 1.0, Color.mix(theme.border, theme.accent, @max(check_t, node.hover_t)));

            if (check_t > 0.01) {
                const c = theme.text_on_accent;
                renderer.pushLine(box.x + 3.5, box.y + 8.5, box.x + 6.5, box.y + 11.5, 1.8, c.r, c.g, c.b, check_t);
                renderer.pushLine(box.x + 6.0, box.y + 11.5, box.x + 12.5, box.y + 4.5, 1.8, c.r, c.g, c.b, check_t);
            }

            const slot = slotForStyle(node.spec.text_style);
            const py = rect.y + (rect.h + atlas.capHeightLogical(slot)) * 0.5 - atlas.ascentLogical(slot);
            renderer.pushText(atlas, slot, rect.x + box_size + 8.0, py, node.textSlice(), theme.text_primary.r, theme.text_primary.g, theme.text_primary.b, theme.text_primary.a);
        },
        .radio => {
            const box_size: f32 = 16.0;
            const box = Rect{
                .x = rect.x,
                .y = rect.y + (rect.h - box_size) * 0.5,
                .w = box_size,
                .h = box_size,
            };
            const radio_t = std.math.clamp(node.scroll_y, 0.0, 1.0);
            const bg = Color.mix(theme.surface, theme.surface_hover, node.hover_t);
            drawRoundedRect(renderer, box, pillRadius(theme, box_size), bg, 1.0, Color.mix(theme.border, theme.accent, @max(radio_t, node.hover_t)));

            if (radio_t > 0.01) {
                const dot_size = (box_size - 8.0) * (0.4 + 0.6 * radio_t);
                const dot = Rect{
                    .x = box.x + (box.w - dot_size) * 0.5,
                    .y = box.y + (box.h - dot_size) * 0.5,
                    .w = dot_size,
                    .h = dot_size,
                };
                drawRoundedRect(renderer, dot, pillRadius(theme, dot_size), mulAlpha(theme.accent, radio_t), 0.0, theme.border);
            }

            const slot = slotForStyle(node.spec.text_style);
            const py = rect.y + (rect.h + atlas.capHeightLogical(slot)) * 0.5 - atlas.ascentLogical(slot);
            renderer.pushText(atlas, slot, rect.x + box_size + 8.0, py, node.textSlice(), theme.text_primary.r, theme.text_primary.g, theme.text_primary.b, theme.text_primary.a);
        },
        .select_box => {
            renderer.pushText(atlas, .caption, rect.x, rect.y, node.textSlice(), theme.text_muted.r, theme.text_muted.g, theme.text_muted.b, theme.text_muted.a);

            const box = Rect{
                .x = rect.x,
                .y = rect.y + 18.0,
                .w = rect.w,
                .h = 28.0,
            };
            const focus_t = std.math.clamp(node.scroll_y, 0.0, 1.0);
            const bg = Color.mix(theme.surface, theme.surface_hover, @max(focus_t, node.hover_t));
            const border = Color.mix(theme.border, theme.accent, @max(focus_t, node.hover_t));
            drawRoundedRect(renderer, box, theme.radius_md, bg, 1.0, border);

            const text_y = box.y + (box.h + atlas.capHeightLogical(.body)) * 0.5 - atlas.ascentLogical(.body);
            const sc_x: i32 = @max(0, @as(i32, @intFromFloat(@floor((box.x + 4.0) * dpi_scale))));
            const sc_y: i32 = @max(0, @as(i32, @intFromFloat(@floor((box.y + 1.0) * dpi_scale))));
            const sc_w: i32 = @max(0, @as(i32, @intFromFloat(@ceil(@max(0.0, box.w - 26.0) * dpi_scale))));
            const sc_h: i32 = @max(0, @as(i32, @intFromFloat(@ceil((box.h - 2.0) * dpi_scale))));
            renderer.pushScissor(.{ .x = sc_x, .y = sc_y, .w = sc_w, .h = sc_h });
            renderer.pushText(atlas, .body, box.x + 8.0, text_y, node.valueSlice(), theme.text_primary.r, theme.text_primary.g, theme.text_primary.b, theme.text_primary.a);
            renderer.popScissor();

            // Right chevron
            const cx = box.x + box.w - 12.0;
            const cy = box.y + box.h * 0.5;
            if (node.spec.checked) {
                renderer.pushTriangle(cx - 4.0, cy + 2.0, cx + 4.0, cy + 2.0, cx, cy - 3.0, theme.accent.r, theme.accent.g, theme.accent.b, 1.0);
            } else {
                renderer.pushTriangle(cx - 4.0, cy - 2.0, cx + 4.0, cy - 2.0, cx, cy + 3.0, theme.text_muted.r, theme.text_muted.g, theme.text_muted.b, 1.0);
            }
        },
        .text_input => {
            if (!node.spec.compact_input) {
                renderer.pushText(atlas, .caption, rect.x, rect.y, node.textSlice(), theme.text_muted.r, theme.text_muted.g, theme.text_muted.b, theme.text_muted.a);
            }

            const box = if (node.spec.compact_input)
                rect
            else
                Rect{
                    .x = rect.x,
                    .y = rect.y + 18.0,
                    .w = rect.w,
                    .h = 28.0,
                };
            const focus_t = std.math.clamp(node.scroll_y, 0.0, 1.0);
            const bg = Color.mix(theme.panel_bg, theme.surface, @max(focus_t, node.hover_t * 0.5));
            const border = Color.mix(theme.border, theme.accent, @max(focus_t, node.hover_t));
            drawRoundedRect(renderer, box, theme.radius_md, bg, 1.0, border);

            const pad_x: f32 = 8.0;
            const text_y = box.y + (box.h + atlas.capHeightLogical(.body)) * 0.5 - atlas.ascentLogical(.body);
            const val = node.valueSlice();
            const cursor = @min(@as(usize, node.cursor_pos), val.len);
            const left_part = val[0..cursor];
            const right_part = val[cursor..];
            const preedit = if (node.spec.focused) active_preedit else "";

            const left_w = node.cached_caret_w;
            const pre_w = if (node.spec.focused) node.cached_preedit_w else 0.0;
            const draw_x = box.x + pad_x - node.scroll_x;

            const scissor_pad_r: f32 = if (node.spec.show_clear_btn) 30.0 else 8.0;
            const sc_x: i32 = @max(0, @as(i32, @intFromFloat(@floor((box.x + 4.0) * dpi_scale))));
            const sc_y: i32 = @max(0, @as(i32, @intFromFloat(@floor((box.y + 1.0) * dpi_scale))));
            const sc_w: i32 = @max(0, @as(i32, @intFromFloat(@ceil(@max(0.0, box.w - scissor_pad_r) * dpi_scale))));
            const sc_h: i32 = @max(0, @as(i32, @intFromFloat(@ceil((box.h - 2.0) * dpi_scale))));
            renderer.pushScissor(.{ .x = sc_x, .y = sc_y, .w = sc_w, .h = sc_h });

            if (node.spec.focused and node.cached_sel_end_w > node.cached_sel_start_w + 0.5) {
                const sel_bg = Color{ .r = theme.accent.r, .g = theme.accent.g, .b = theme.accent.b, .a = 0.28 };
                drawFilledRect(renderer, .{
                    .x = draw_x + node.cached_sel_start_w,
                    .y = box.y + 4.0,
                    .w = node.cached_sel_end_w - node.cached_sel_start_w,
                    .h = box.h - 8.0,
                }, sel_bg);
            }

            if (val.len == 0 and !node.spec.focused and preedit.len == 0) {
                const ph = node.placeholderSlice();
                if (ph.len > 0) {
                    renderer.pushText(atlas, .body, box.x + pad_x, text_y, ph, theme.text_muted.r, theme.text_muted.g, theme.text_muted.b, 0.7);
                }
            } else if (!node.spec.focused) {
                renderer.pushText(atlas, .body, draw_x, text_y, val, theme.text_primary.r, theme.text_primary.g, theme.text_primary.b, theme.text_primary.a);
            } else {
                if (left_part.len > 0) {
                    renderer.pushText(atlas, .body, draw_x, text_y, left_part, theme.text_primary.r, theme.text_primary.g, theme.text_primary.b, theme.text_primary.a);
                }
                if (preedit.len > 0) {
                    const pre_x = draw_x + left_w;
                    renderer.pushText(atlas, .body, pre_x, text_y, preedit, theme.accent_hover.r, theme.accent_hover.g, theme.accent_hover.b, 1.0);
                    drawFilledRect(renderer, .{
                        .x = pre_x,
                        .y = box.y + box.h - 5.0,
                        .w = pre_w,
                        .h = 1.0,
                    }, theme.accent);
                }
                if (right_part.len > 0) {
                    renderer.pushText(atlas, .body, draw_x + left_w + pre_w, text_y, right_part, theme.text_primary.r, theme.text_primary.g, theme.text_primary.b, theme.text_primary.a);
                }
            }

            if (node.spec.focused and @mod(blink_time, 1.0) < 0.55) {
                const caret_min_x = box.x + pad_x;
                const caret_max_x = @max(caret_min_x, if (node.spec.show_clear_btn) box.x + box.w - 26.0 else box.x + box.w - 6.0);
                const caret_x = std.math.clamp(draw_x + left_w + pre_w + 0.5, caret_min_x, caret_max_x);
                drawFilledRect(renderer, .{
                    .x = caret_x,
                    .y = box.y + 6.0,
                    .w = 1.5,
                    .h = box.h - 12.0,
                }, theme.accent);
            }

            renderer.popScissor();

            if (node.spec.show_clear_btn and box.w >= 32.0) {
                const clear_rect = Rect{
                    .x = box.x + box.w - 24.0,
                    .y = box.y + 3.0,
                    .w = 21.0,
                    .h = box.h - 6.0,
                };
                if (node.spec.clear_hovered) {
                    drawRoundedRect(renderer, clear_rect, theme.radius_sm, theme.surface_hover, 0.0, theme.border);
                }
                const glyph = "×";
                const gw = atlas.measureWidth(.body, glyph);
                const gx = clear_rect.x + (clear_rect.w - gw) * 0.5;
                const gy = clear_rect.y + (clear_rect.h + atlas.capHeightLogical(.body)) * 0.5 - atlas.ascentLogical(.body);
                const gc = if (node.spec.clear_hovered) theme.text_primary else theme.text_muted;
                renderer.pushText(atlas, .body, gx, gy, glyph, gc.r, gc.g, gc.b, gc.a);
            }
        },
        .badge => {
            const c = theme.toneColor(node.spec.tone);
            const bg = Color{ .r = c.r, .g = c.g, .b = c.b, .a = 0.16 };
            const border = Color{ .r = c.r, .g = c.g, .b = c.b, .a = 0.55 };
            const badge_r = if (node.spec.radius > 0.0) node.spec.radius else theme.radius_sm;
            drawRoundedRect(renderer, rect, badge_r, bg, 1.0, border);

            const slot = slotForStyle(node.spec.text_style);
            const px = rect.x + (rect.w - node.cached_text_w) * 0.5;
            const py = rect.y + (rect.h + atlas.capHeightLogical(slot)) * 0.5 - atlas.ascentLogical(slot);
            renderer.pushText(atlas, slot, px, py, node.textSlice(), c.r, c.g, c.b, 1.0);
        },
        .image_box => {
            if (node.img_view_id != 0 and node.img_sampler_id != 0) {
                renderer.pushImageRegion(
                    rect.x,
                    rect.y,
                    rect.w,
                    rect.h,
                    node.img_u0,
                    node.img_v0,
                    node.img_u1,
                    node.img_v1,
                    sg.View{ .id = node.img_view_id },
                    sg.Sampler{ .id = node.img_sampler_id },
                );
            } else {
                drawFilledRect(renderer, rect, theme.surface);
            }
            if (node.spec.draw_border) {
                drawRectOutline(renderer, rect, theme.border);
            }
        },
        .slider => {
            const slot = slotForStyle(node.spec.text_style);
            renderer.pushText(atlas, slot, rect.x, rect.y, node.textSlice(), theme.text_primary.r, theme.text_primary.g, theme.text_primary.b, theme.text_primary.a);
            renderer.pushText(atlas, slot, rect.x + rect.w - node.cached_value_w, rect.y, node.valueSlice(), theme.text_muted.r, theme.text_muted.g, theme.text_muted.b, theme.text_muted.a);

            const track = Rect{
                .x = rect.x,
                .y = rect.y + 20.0,
                .w = rect.w,
                .h = 8.0,
            };
            const track_r = pillRadius(theme, track.h);
            const border = Color.mix(theme.border, theme.accent, @max(node.hover_t, node.active_t));
            drawRoundedRect(renderer, track, track_r, theme.surface, 1.0, border);

            const fill_w = track.w * node.spec.fraction;
            if (fill_w > 0.5) {
                renderer.pushScissorLogical(track.x, track.y, fill_w, track.h);
                drawRoundedRect(renderer, track, track_r, theme.accent, 0.0, theme.border);
                renderer.popScissor();
            }

            const thumb_w: f32 = @min(8.0, track.w);
            const thumb_max_x = @max(track.x, track.x + track.w - thumb_w);
            const thumb_x = std.math.clamp(track.x + fill_w - thumb_w * 0.5, track.x, thumb_max_x);
            drawRoundedRect(renderer, .{
                .x = thumb_x,
                .y = track.y - 3.0,
                .w = thumb_w,
                .h = track.h + 6.0,
            }, pillRadius(theme, thumb_w), theme.text_primary, 0.0, theme.border);
        },
        .progress_bar => {
            const bar_r = @min(rect.h * 0.5, theme.radius_sm);
            drawRoundedRect(renderer, rect, bar_r, theme.surface, 1.0, theme.border);
            if (node.spec.fraction > 0.001) {
                const inner = rect.inset(2.0);
                const fill_w = inner.w * node.spec.fraction;
                if (fill_w > 0.5) {
                    renderer.pushScissorLogical(inner.x, inner.y, fill_w, inner.h);
                    drawRoundedRect(renderer, inner, @max(0.0, bar_r - 1.5), theme.accent, 0.0, theme.border);
                    renderer.popScissor();
                }
            }
        },
        .menu_bar_item => {
            if (node.spec.checked) {
                drawRoundedRect(renderer, rect, theme.radius_sm, theme.accent, 0.0, theme.border);
            } else if (node.hover_t > 0.01) {
                drawRoundedRect(renderer, rect, theme.radius_sm, Color.mix(theme.surface, theme.surface_hover, node.hover_t), 0.0, theme.border);
            }
            const tc = if (node.spec.checked) theme.text_on_accent else theme.text_primary;
            const alpha = if (node.spec.disabled) tc.a * 0.45 else tc.a;
            const px = rect.x + (rect.w - node.cached_text_w) * 0.5;
            const py = rect.y + (rect.h + atlas.capHeightLogical(.body)) * 0.5 - atlas.ascentLogical(.body);
            renderer.pushText(atlas, .body, px, py, node.textSlice(), tc.r, tc.g, tc.b, alpha);
        },
        .hamburger => {
            if (node.hover_t > 0.01) {
                drawRoundedRect(renderer, rect, theme.radius_sm, Color{
                    .r = theme.surface_hover.r,
                    .g = theme.surface_hover.g,
                    .b = theme.surface_hover.b,
                    .a = theme.surface_hover.a * node.hover_t,
                }, 0.0, theme.border);
            }
            const base_c = Color.mix(theme.text_muted, theme.text_primary, @max(node.hover_t, node.active_t));
            const c = if (node.spec.disabled) mulAlpha(base_c, 0.45) else base_c;
            const bar_w: f32 = 16.0;
            const bar_h: f32 = 1.75;
            const gap_y: f32 = 5.0;
            const bx = @round(rect.x + (rect.w - bar_w) * 0.5);
            const cy = rect.y + rect.h * 0.5;
            drawFilledRect(renderer, .{ .x = bx, .y = @round(cy - gap_y - bar_h * 0.5), .w = bar_w, .h = bar_h }, c);
            drawFilledRect(renderer, .{ .x = bx, .y = @round(cy - bar_h * 0.5), .w = bar_w, .h = bar_h }, c);
            drawFilledRect(renderer, .{ .x = bx, .y = @round(cy + gap_y - bar_h * 0.5), .w = bar_w, .h = bar_h }, c);
        },
        .spinner => {
            const size = @min(rect.w, rect.h);
            const cx = rect.x + rect.w * 0.5;
            const cy = rect.y + rect.h * 0.5;
            const dot = @max(2.0, @round(size * 0.18));
            const radius = @max(2.0, (size - dot) * 0.5 - 0.5);
            const head = @mod(elapsed_time * 1.1, 1.0);
            const disabled_scale: f32 = if (node.spec.disabled) 0.45 else 1.0;

            const dot_count = 8;
            for (0..dot_count) |i| {
                const frac = @as(f32, @floatFromInt(i)) / @as(f32, dot_count);
                const angle = frac * std.math.tau;
                const trail = @mod(head - frac, 1.0);
                const t = 1.0 - trail;
                const alpha = (0.16 + 0.84 * t * t) * theme.accent.a * disabled_scale;
                const px = @round(cx + @cos(angle) * radius - dot * 0.5);
                const py = @round(cy + @sin(angle) * radius - dot * 0.5);
                drawRoundedRect(renderer, .{
                    .x = px,
                    .y = py,
                    .w = dot,
                    .h = dot,
                }, pillRadius(theme, dot), .{
                    .r = theme.accent.r,
                    .g = theme.accent.g,
                    .b = theme.accent.b,
                    .a = alpha,
                }, 0.0, theme.border);
            }
        },
        .banner => {
            const tone_c = theme.toneColor(node.spec.tone);
            const disabled_scale: f32 = if (node.spec.disabled) 0.45 else 1.0;

            drawRoundedRect(renderer, rect, theme.radius_md, Color.mix(theme.panel_bg, tone_c, 0.14), 1.0, Color.mix(theme.border, tone_c, 0.45));
            renderer.pushScissorLogical(rect.x, rect.y, 3.5, rect.h);
            drawRoundedRect(renderer, rect, theme.radius_md, .{
                .r = tone_c.r,
                .g = tone_c.g,
                .b = tone_c.b,
                .a = tone_c.a * disabled_scale,
            }, 0.0, theme.border);
            renderer.popScissor();

            const pad_l: f32 = 12.0;
            const pad_r: f32 = if (node.spec.show_clear_btn) 32.0 else 10.0;
            const pad_y: f32 = 8.0;
            const text_w = @max(0.0, rect.w - pad_l - pad_r);
            const line_h: f32 = 18.0;
            const top_pad = (line_h - atlas.capHeightLogical(.body)) * 0.5;
            const text_y = rect.y + pad_y + top_pad - (atlas.ascentLogical(.body) - atlas.capHeightLogical(.body));
            renderer.pushTextWrapped(
                atlas,
                .body,
                rect.x + pad_l,
                text_y,
                text_w,
                line_h,
                node.valueSlice(),
                theme.text_primary.r,
                theme.text_primary.g,
                theme.text_primary.b,
                theme.text_primary.a * disabled_scale,
            );

            if (node.spec.show_clear_btn) {
                const close_rect = Rect{
                    .x = rect.x + rect.w - 26.0,
                    .y = rect.y + 6.0,
                    .w = 20.0,
                    .h = 20.0,
                };
                if (node.spec.clear_hovered and !node.spec.disabled) {
                    drawRoundedRect(renderer, close_rect, theme.radius_sm, theme.surface_hover, 0.0, theme.border);
                }
                const glyph = "×";
                const gw = atlas.measureWidth(.body, glyph);
                const gx = close_rect.x + (close_rect.w - gw) * 0.5;
                const gy = close_rect.y + (close_rect.h + atlas.capHeightLogical(.body)) * 0.5 - atlas.ascentLogical(.body);
                const gc = if (node.spec.clear_hovered) theme.text_primary else theme.text_muted;
                renderer.pushText(atlas, .body, gx, gy, glyph, gc.r, gc.g, gc.b, gc.a * disabled_scale);
            }
        },
        .nav_item => {
            const disabled_scale: f32 = if (node.spec.disabled) 0.45 else 1.0;

            if (node.spec.selected) {
                drawRoundedRect(renderer, rect, theme.radius_md, Color.mix(theme.surface, theme.accent, 0.18), 0.0, theme.border);
                drawRoundedRect(renderer, .{
                    .x = rect.x,
                    .y = rect.y + 4.0,
                    .w = 3.0,
                    .h = @max(0.0, rect.h - 8.0),
                }, pillRadius(theme, 3.0), .{
                    .r = theme.accent.r,
                    .g = theme.accent.g,
                    .b = theme.accent.b,
                    .a = theme.accent.a * disabled_scale,
                }, 0.0, theme.border);
            } else if (node.hover_t > 0.01) {
                drawRoundedRect(renderer, rect, theme.radius_md, .{
                    .r = theme.surface_hover.r,
                    .g = theme.surface_hover.g,
                    .b = theme.surface_hover.b,
                    .a = theme.surface_hover.a * node.hover_t,
                }, 0.0, theme.border);
            }

            const has_icon = node.spec.nav_icon != .none;
            const left_pad: f32 = if (has_icon) 34.0 else 12.0;
            var label_max_w = @max(0.0, rect.w - left_pad - 8.0);
            if (node.value_len > 0) {
                const badge_w = node.cached_value_w + 10.0;
                const badge_h: f32 = 18.0;
                const badge_rect = Rect{
                    .x = rect.x + rect.w - 8.0 - badge_w,
                    .y = rect.y + (rect.h - badge_h) * 0.5,
                    .w = badge_w,
                    .h = badge_h,
                };
                const badge_bg = if (node.spec.selected)
                    Color{ .r = theme.accent.r, .g = theme.accent.g, .b = theme.accent.b, .a = 0.22 }
                else
                    theme.surface;
                drawRoundedRect(renderer, badge_rect, theme.radius_sm, badge_bg, 0.0, theme.border);

                const badge_fg = if (node.spec.selected) theme.accent else theme.text_muted;
                const bx = badge_rect.x + (badge_rect.w - node.cached_value_w) * 0.5;
                const by = badge_rect.y + (badge_rect.h + atlas.capHeightLogical(.caption)) * 0.5 - atlas.ascentLogical(.caption);
                renderer.pushText(atlas, .caption, bx, by, node.valueSlice(), badge_fg.r, badge_fg.g, badge_fg.b, badge_fg.a * disabled_scale);

                label_max_w = @max(0.0, rect.w - left_pad - (badge_w + 14.0));
            }

            const fg = if (node.spec.selected)
                theme.text_primary
            else
                Color.mix(theme.text_muted, theme.text_primary, node.hover_t);

            if (has_icon) {
                const ic_base = if (node.spec.selected) theme.accent else fg;
                const ic = Color{ .r = ic_base.r, .g = ic_base.g, .b = ic_base.b, .a = ic_base.a * disabled_scale };
                const ix = @round(rect.x + 12.0);
                const iy = @round(rect.y + (rect.h - 12.0) * 0.5);
                switch (node.spec.nav_icon) {
                    .none => {},
                    .cube => {
                        drawRectOutline(renderer, .{ .x = ix, .y = iy, .w = 12.0, .h = 12.0 }, ic);
                        drawFilledRect(renderer, .{ .x = ix + 3.0, .y = iy + 3.0, .w = 6.0, .h = 6.0 }, mulAlpha(ic, 0.35));
                    },
                    .grid => {
                        drawFilledRect(renderer, .{ .x = ix, .y = iy, .w = 5.0, .h = 5.0 }, ic);
                        drawFilledRect(renderer, .{ .x = ix + 7.0, .y = iy, .w = 5.0, .h = 5.0 }, ic);
                        drawFilledRect(renderer, .{ .x = ix, .y = iy + 7.0, .w = 5.0, .h = 5.0 }, ic);
                        drawFilledRect(renderer, .{ .x = ix + 7.0, .y = iy + 7.0, .w = 5.0, .h = 5.0 }, ic);
                    },
                    .list => {
                        drawFilledRect(renderer, .{ .x = ix, .y = iy + 1.0, .w = 2.0, .h = 2.0 }, ic);
                        drawFilledRect(renderer, .{ .x = ix + 4.0, .y = iy + 1.0, .w = 8.0, .h = 2.0 }, ic);
                        drawFilledRect(renderer, .{ .x = ix, .y = iy + 5.0, .w = 2.0, .h = 2.0 }, ic);
                        drawFilledRect(renderer, .{ .x = ix + 4.0, .y = iy + 5.0, .w = 8.0, .h = 2.0 }, ic);
                        drawFilledRect(renderer, .{ .x = ix, .y = iy + 9.0, .w = 2.0, .h = 2.0 }, ic);
                        drawFilledRect(renderer, .{ .x = ix + 4.0, .y = iy + 9.0, .w = 8.0, .h = 2.0 }, ic);
                    },
                }
            }

            const slot = slotForStyleAndWeight(node.spec.text_style, node.spec.font_weight orelse (if (node.spec.selected) .semibold else null));
            const py = rect.y + (rect.h + atlas.capHeightLogical(slot)) * 0.5 - atlas.ascentLogical(slot);
            renderer.pushTextEllipsis(atlas, slot, rect.x + left_pad, py, label_max_w, node.textSlice(), fg.r, fg.g, fg.b, fg.a * disabled_scale);
        },
    }

    if (node.spec.disabled) {
        switch (node.spec.kind) {
            .toggle, .checkbox, .radio, .slider, .select_box, .text_input, .collapsible, .tab_item => {
                drawRoundedRect(renderer, rect, theme.radius_md, Color{ .r = theme.panel_bg.r, .g = theme.panel_bg.g, .b = theme.panel_bg.b, .a = 0.52 }, 0.0, theme.border);
            },
            else => {},
        }
    }

    const has_scrollbar = node.hasVerticalScrollbar();
    if (node.spec.clip_scroll) {
        const clip_w = if (has_scrollbar) @max(0.0, rect.w - ui_tree.scrollbar_gutter) else rect.w;
        const sc_x: i32 = @max(0, @as(i32, @intFromFloat(@floor(rect.x * dpi_scale))));
        const sc_y: i32 = @max(0, @as(i32, @intFromFloat(@floor(rect.y * dpi_scale))));
        const sc_w: i32 = @max(0, @as(i32, @intFromFloat(@ceil(clip_w * dpi_scale))));
        const sc_h: i32 = @max(0, @as(i32, @intFromFloat(@ceil(rect.h * dpi_scale))));
        renderer.pushScissor(.{ .x = sc_x, .y = sc_y, .w = sc_w, .h = sc_h });
    }

    var child = node.first_child;
    while (child != ui_tree.null_node) : (child = tree.nodes[child].next_sibling) {
        renderNode(tree, child, theme, atlas, renderer, dpi_scale, elapsed_time, blink_time, active_preedit, cur_offset_x, offset_y);
    }

    if (node.spec.clip_scroll) {
        renderer.popScissor();

        // Draw interactive scrollbar inside the reserved right gutter
        if (has_scrollbar) {
            const inner_h = @max(0.0, rect.h - node.spec.padding * 2.0);
            const hi = @max(node.hover_t, node.active_t);
            const bar_w: f32 = 4.0 + 2.0 * hi;
            const track_x = rect.x + rect.w - bar_w - 2.0;
            const track_y = rect.y + 4.0;
            const track_h = @max(1.0, rect.h - 8.0);
            const ratio = std.math.clamp(inner_h / node.content_h, 0.1, 1.0);
            const thumb_h = @min(track_h, @max(20.0, track_h * ratio));
            const max_scroll = @max(1.0, node.content_h - inner_h);
            const scroll_t = std.math.clamp(node.scroll_y / max_scroll, 0.0, 1.0);
            const thumb_y = track_y + @max(0.0, track_h - thumb_h) * scroll_t;
            const base_c = Color{ .r = theme.text_muted.r, .g = theme.text_muted.g, .b = theme.text_muted.b, .a = 0.45 };
            const active_c = Color{ .r = theme.accent.r, .g = theme.accent.g, .b = theme.accent.b, .a = 0.85 };
            drawRoundedRect(renderer, .{
                .x = track_x,
                .y = thumb_y,
                .w = bar_w,
                .h = thumb_h,
            }, pillRadius(theme, bar_w), Color.mix(base_c, active_c, hi), 0.0, theme.border);
        }
    }

    if (has_local_offset) {
        renderer.popScissor();
    }
}

pub fn renderPopupMenu(
    cmd: *const select_widget.PopupMenuCmd,
    theme: *const style.Theme,
    atlas: *font_atlas.FontAtlas,
    renderer: *renderer2d.Renderer2D,
    dpi_scale: f32,
    pose: Pose2D,
) void {
    if (!cmd.active or cmd.item_count == 0) return;
    const alpha = std.math.clamp(pose.alpha, 0.0, 1.0);
    if (alpha <= 0.001) return;

    const menu_rect = applyPoseTopAnchored(cmd.rect, pose);
    renderer.resetScissor();
    drawSoftShadow(renderer, theme, menu_rect, theme.radius_lg, 4.0, 12.0, 0.34, 0.16, alpha);
    drawRoundedRect(renderer, menu_rect, theme.radius_lg, mulAlpha(theme.panel_bg, alpha), 1.0, mulAlpha(theme.accent, alpha));

    const sc_x: i32 = @max(0, @as(i32, @intFromFloat(@floor((menu_rect.x + 2.0) * dpi_scale))));
    const sc_y: i32 = @max(0, @as(i32, @intFromFloat(@floor((menu_rect.y + 2.0) * dpi_scale))));
    const sc_w: i32 = @max(0, @as(i32, @intFromFloat(@ceil(@max(0.0, menu_rect.w - 4.0) * dpi_scale))));
    const sc_h: i32 = @max(0, @as(i32, @intFromFloat(@ceil(@max(0.0, menu_rect.h - 4.0) * dpi_scale))));
    renderer.pushScissor(.{ .x = sc_x, .y = sc_y, .w = sc_w, .h = sc_h });

    const pad_v: f32 = 4.0;
    var cur_y = menu_rect.y + pad_v;
    for (0..cmd.item_count) |i| {
        const rh = cmd.rowHeight(i);
        if (cmd.separators[i]) {
            drawFilledRect(renderer, .{
                .x = menu_rect.x + 8.0,
                .y = cur_y + rh * 0.5,
                .w = @max(0.0, menu_rect.w - 16.0),
                .h = 1.0,
            }, mulAlpha(theme.border, alpha));
            cur_y += rh;
            continue;
        }
        const item_rect = Rect{
            .x = menu_rect.x + 4.0,
            .y = cur_y,
            .w = @max(0.0, menu_rect.w - 8.0),
            .h = rh,
        };
        const is_enabled = cmd.enabled[i];
        const is_sel = (cmd.selected_idx != null and cmd.selected_idx.? == i);
        const is_hov = is_enabled and (cmd.hovered_idx != null and cmd.hovered_idx.? == i);
        if (is_sel) {
            drawRoundedRect(renderer, item_rect, theme.radius_sm, mulAlpha(theme.accent, alpha), 0.0, theme.border);
        } else if (is_hov) {
            drawRoundedRect(renderer, item_rect, theme.radius_sm, mulAlpha(theme.surface_hover, alpha), 0.0, theme.border);
        }
        const fg = if (!is_enabled)
            Color{ .r = theme.text_muted.r, .g = theme.text_muted.g, .b = theme.text_muted.b, .a = 0.55 * alpha }
        else if (is_sel)
            mulAlpha(theme.text_on_accent, alpha)
        else
            mulAlpha(theme.text_primary, alpha);
        const py = item_rect.y + (item_rect.h + atlas.capHeightLogical(.body)) * 0.5 - atlas.ascentLogical(.body);
        const sc_str = cmd.shortcutSlice(i);
        var label_max_w = @max(0.0, item_rect.w - 16.0);
        if (sc_str.len > 0) {
            const shortcut_w = atlas.measureWidth(.caption, sc_str);
            const sc_fg = if (is_sel) theme.text_on_accent else theme.text_muted;
            const shortcut_y = item_rect.y + (item_rect.h + atlas.capHeightLogical(.caption)) * 0.5 - atlas.ascentLogical(.caption);
            renderer.pushText(atlas, .caption, item_rect.x + item_rect.w - 8.0 - shortcut_w, shortcut_y, sc_str, sc_fg.r, sc_fg.g, sc_fg.b, (if (is_enabled) @as(f32, 0.85) else 0.45) * alpha);
            label_max_w = @max(0.0, label_max_w - shortcut_w - 12.0);
        }
        renderer.pushTextEllipsis(atlas, .body, item_rect.x + 8.0, py, label_max_w, cmd.itemSlice(i), fg.r, fg.g, fg.b, fg.a);
        cur_y += rh;
    }

    renderer.popScissor();
}

pub fn renderModalTree(
    tree: *const ui_tree.UiTree,
    theme: *const style.Theme,
    atlas: *font_atlas.FontAtlas,
    renderer: *renderer2d.Renderer2D,
    logical_w: f32,
    logical_h: f32,
    dpi_scale: f32,
    elapsed_time: f32,
    blink_time: f32,
    active_preedit: []const u8,
    pose: Pose2D,
) void {
    if (tree.modal_root_idx == ui_tree.null_node) return;
    const alpha = std.math.clamp(pose.alpha, 0.0, 1.0);
    if (alpha <= 0.001) return;
    renderer.resetScissor();
    drawFilledRect(renderer, .{ .x = 0.0, .y = 0.0, .w = logical_w, .h = logical_h }, Color{ .r = 0.0, .g = 0.0, .b = 0.0, .a = 0.48 * alpha });
    const modal_node = &tree.nodes[tree.modal_root_idx];
    const modal_rect = Rect{
        .x = modal_node.rect.x + pose.dx,
        .y = modal_node.rect.y + pose.dy,
        .w = modal_node.rect.w,
        .h = modal_node.rect.h,
    };
    drawSoftShadow(renderer, theme, modal_rect, modal_node.spec.radius, 6.0, 18.0, 0.42, 0.22, alpha);
    renderNode(tree, tree.modal_root_idx, theme, atlas, renderer, dpi_scale, elapsed_time, blink_time, active_preedit, pose.dx, pose.dy);
}

pub fn renderTooltip(
    cmd: *const display_widget.TooltipCmd,
    theme: *const style.Theme,
    atlas: *font_atlas.FontAtlas,
    renderer: *renderer2d.Renderer2D,
    logical_w: f32,
    logical_h: f32,
    dpi_scale: f32,
    pose: Pose2D,
) void {
    if (!cmd.active or cmd.len == 0) return;
    const alpha = std.math.clamp(pose.alpha, 0.0, 1.0);
    if (alpha <= 0.001) return;

    renderer.resetScissor();
    const text = cmd.slice();
    const pad_x: f32 = 8.0;
    const pad_y: f32 = 5.0;
    const text_w = atlas.measureWidth(.caption, text);
    const max_w = @max(24.0, logical_w - 12.0);
    const box_w = @min(text_w + pad_x * 2.0, max_w);
    const box_h = atlas.capHeightLogical(.caption) + pad_y * 2.0 + 4.0;

    var x = cmd.anchor_x + 12.0;
    var y = cmd.anchor_y + 18.0;
    if (x + box_w > logical_w - 6.0) x = @max(6.0, logical_w - box_w - 6.0);
    if (y + box_h > logical_h - 6.0) y = @max(6.0, cmd.anchor_y - box_h - 8.0);

    const rect = applyPoseToRect(.{ .x = x, .y = y, .w = box_w, .h = box_h }, pose);
    drawSoftShadow(renderer, theme, rect, theme.radius_md, 3.0, 8.0, 0.28, 0.14, alpha);
    drawRoundedRect(renderer, rect, theme.radius_md, mulAlpha(theme.panel_bg, alpha), 1.0, mulAlpha(theme.border, alpha));

    const sc_x: i32 = @max(0, @as(i32, @intFromFloat(@floor((rect.x + 2.0) * dpi_scale))));
    const sc_y: i32 = @max(0, @as(i32, @intFromFloat(@floor((rect.y + 1.0) * dpi_scale))));
    const sc_w: i32 = @max(0, @as(i32, @intFromFloat(@ceil(@max(0.0, rect.w - 4.0) * dpi_scale))));
    const sc_h: i32 = @max(0, @as(i32, @intFromFloat(@ceil(@max(0.0, rect.h - 2.0) * dpi_scale))));
    renderer.pushScissor(.{ .x = sc_x, .y = sc_y, .w = sc_w, .h = sc_h });

    const ty = rect.y + (rect.h + atlas.capHeightLogical(.caption)) * 0.5 - atlas.ascentLogical(.caption);
    renderer.pushText(atlas, .caption, rect.x + pad_x, ty, text, theme.text_primary.r, theme.text_primary.g, theme.text_primary.b, alpha);
    renderer.popScissor();
}

pub fn renderToasts(
    queue: *const display_widget.ToastQueue,
    theme: *const style.Theme,
    atlas: *font_atlas.FontAtlas,
    renderer: *renderer2d.Renderer2D,
    logical_w: f32,
    logical_h: f32,
    dpi_scale: f32,
    engine: motion.MotionEngine,
) bool {
    renderer.resetScissor();
    const pad_x: f32 = 12.0;
    const toast_h: f32 = 30.0;
    const gap: f32 = 8.0;
    const margin: f32 = 14.0;
    const max_w = @max(80.0, logical_w - margin * 2.0);
    const exit_dur = engine.defaultDuration(.toast, .exit);
    var cur_bottom = logical_h - margin;
    var has_active_motion = false;

    for (queue.items[0..queue.count]) |it| {
        if (!it.active or it.len == 0) continue;
        const text = it.slice();
        const text_w = atlas.measureWidth(.body, text);
        const box_w = @min(max_w, @max(120.0, text_w + pad_x * 2.0 + 6.0));
        const base_rect = Rect{
            .x = logical_w - margin - box_w,
            .y = cur_bottom - toast_h,
            .w = box_w,
            .h = toast_h,
        };
        if (base_rect.y < margin) break;

        const enter_elapsed = @max(0.0, it.duration - it.remaining);
        const enter_pose = engine.evalPose(.{
            .role = .toast,
            .phase = .enter,
            .elapsed = enter_elapsed,
            .size_w = box_w,
            .size_h = toast_h,
        });
        var pose = enter_pose;
        if (!enter_pose.done) has_active_motion = true;

        const eff_exit_dur = @min(exit_dur, it.duration * 0.5);
        if (eff_exit_dur > 0.0 and it.remaining < eff_exit_dur) {
            const exit_pose = engine.evalPose(.{
                .role = .toast,
                .phase = .exit,
                .elapsed = @max(0.0, eff_exit_dur - it.remaining),
                .duration = eff_exit_dur,
                .size_w = box_w,
                .size_h = toast_h,
            });
            pose.dx += exit_pose.dx;
            pose.dy += exit_pose.dy;
            pose.scale_x *= exit_pose.scale_x;
            pose.scale_y *= exit_pose.scale_y;
            pose.alpha *= exit_pose.alpha;
            if (!exit_pose.done) has_active_motion = true;
        }

        const alpha = std.math.clamp(pose.alpha, 0.0, 1.0);
        if (alpha <= 0.001) {
            cur_bottom = base_rect.y - gap;
            continue;
        }
        const rect = applyPoseToRect(base_rect, pose);

        const bg = Color{ .r = theme.panel_bg.r, .g = theme.panel_bg.g, .b = theme.panel_bg.b, .a = 0.96 * alpha };
        const border = Color{ .r = theme.border.r, .g = theme.border.g, .b = theme.border.b, .a = alpha };
        const tone_c = theme.toneColor(it.tone);
        const bar_c = Color{ .r = tone_c.r, .g = tone_c.g, .b = tone_c.b, .a = alpha };

        drawSoftShadow(renderer, theme, rect, theme.radius_md, 3.0, 10.0, 0.30, 0.15, alpha);
        drawRoundedRect(renderer, rect, theme.radius_md, bg, 1.0, border);
        renderer.pushScissorLogical(rect.x, rect.y, 3.5, rect.h);
        drawRoundedRect(renderer, rect, theme.radius_md, bar_c, 0.0, border);
        renderer.popScissor();

        const sc_x: i32 = @max(0, @as(i32, @intFromFloat(@floor((rect.x + 4.0) * dpi_scale))));
        const sc_y: i32 = @max(0, @as(i32, @intFromFloat(@floor((rect.y + 1.0) * dpi_scale))));
        const sc_w: i32 = @max(0, @as(i32, @intFromFloat(@ceil(@max(0.0, rect.w - 8.0) * dpi_scale))));
        const sc_h: i32 = @max(0, @as(i32, @intFromFloat(@ceil(@max(0.0, rect.h - 2.0) * dpi_scale))));
        renderer.pushScissor(.{ .x = sc_x, .y = sc_y, .w = sc_w, .h = sc_h });

        const ty = rect.y + (rect.h + atlas.capHeightLogical(.body)) * 0.5 - atlas.ascentLogical(.body);
        renderer.pushTextEllipsis(atlas, .body, rect.x + pad_x, ty, @max(0.0, rect.w - pad_x * 2.0), text, theme.text_primary.r, theme.text_primary.g, theme.text_primary.b, alpha);
        renderer.popScissor();

        cur_bottom = base_rect.y - gap;
    }
    return has_active_motion;
}

pub fn renderPerfOverlay(
    p: display_widget.PerfStats,
    theme: *const style.Theme,
    strings: *const style.UiStrings,
    atlas: *font_atlas.FontAtlas,
    renderer: *renderer2d.Renderer2D,
    logical_w: f32,
    logical_h: f32,
    top_offset: f32,
) void {
    const margin: f32 = 12.0;
    const pad: f32 = 10.0;
    const line_h: f32 = 16.0;
    const box_w: f32 = 220.0;
    const box_h: f32 = pad * 2.0 + line_h * 5.0;
    if (logical_w < box_w + margin * 2.0 or logical_h < top_offset + box_h + margin * 2.0) return;

    renderer.resetScissor();
    const rect = Rect{
        .x = logical_w - margin - box_w,
        .y = top_offset + margin,
        .w = box_w,
        .h = box_h,
    };

    const bg = Color{ .r = theme.panel_bg.r, .g = theme.panel_bg.g, .b = theme.panel_bg.b, .a = 0.90 };
    drawSoftShadow(renderer, theme, rect, theme.radius_md, 3.0, 10.0, 0.28, 0.14, 1.0);
    drawRoundedRect(renderer, rect, theme.radius_md, bg, 1.0, theme.border);
    renderer.pushScissorLogical(rect.x, rect.y, rect.w, 2.5);
    drawRoundedRect(renderer, rect, theme.radius_md, theme.accent, 0.0, theme.border);
    renderer.popScissor();

    var b0: [32]u8 = undefined;
    var b1: [32]u8 = undefined;
    var b2: [32]u8 = undefined;
    var b3: [32]u8 = undefined;
    var b4: [32]u8 = undefined;

    const labels = [5][]const u8{
        strings.hud_fps,
        strings.hud_nodes,
        strings.hud_draw,
        strings.hud_cache,
        strings.hud_atlas,
    };
    const values = [5][]const u8{
        std.mem.print(&b0, "{d:.0} ({d:.1} ms)", .{ p.fps, p.frame_ms }) catch "--",
        std.mem.print(&b1, "{d} act / {d} free", .{ p.active_nodes, p.free_nodes }) catch "--",
        std.mem.print(&b2, "{d} q / {d} b", .{ p.quads, p.batches }) catch "--",
        std.mem.print(&b3, "{d:.0}% hit", .{p.text_cache_hit_pct}) catch "--",
        std.mem.print(&b4, "{d} ({d:.0}%)", .{ p.atlas_glyphs, p.atlas_usage_pct }) catch "--",
    };

    const cap_h = atlas.capHeightLogical(.caption);
    const asc = atlas.ascentLogical(.caption);
    for (0..5) |i| {
        const row_y = rect.y + pad + @as(f32, @floatFromInt(i)) * line_h;
        const py = row_y + (line_h + cap_h) * 0.5 - asc;
        renderer.pushText(atlas, .caption, rect.x + pad, py, labels[i], theme.text_muted.r, theme.text_muted.g, theme.text_muted.b, 0.95);
        const val_w = atlas.measureWidth(.caption, values[i]);
        const val_c = if (i == 0) theme.accent else theme.text_primary;
        renderer.pushText(atlas, .caption, rect.x + rect.w - pad - val_w, py, values[i], val_c.r, val_c.g, val_c.b, 1.0);
    }
}
