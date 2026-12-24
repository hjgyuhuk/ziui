const std = @import("std");
const sokol = @import("sokol");
const sg = sokol.gfx;
const ui = @import("../ui.zig");
const ui_tree = @import("../ui_tree.zig");
const input = @import("../input.zig");

const UiContext = ui.UiContext;
const Rect = ui_tree.Rect;
const SizeSpec = ui_tree.SizeSpec;
const TextStyle = ui_tree.TextStyle;
const Tone = ui_tree.Tone;

pub const RowResult = struct {
    clicked: bool = false,
    double_clicked: bool = false,
    right_clicked: bool = false,
};

pub const TreeNodeResult = struct {
    clicked: bool = false,
    toggled: bool = false,
    double_clicked: bool = false,
    right_clicked: bool = false,
};

pub const TableColumn = struct {
    label: []const u8,
    width: SizeSpec,
};

pub const TableSort = struct {
    column: ?usize = null,
    ascending: bool = true,
};

pub const PerfStats = struct {
    fps: f32 = 0.0,
    frame_ms: f32 = 0.0,
    fb_w: i32 = 0,
    fb_h: i32 = 0,
    dpi_scale: f32 = 1.0,
    active_nodes: u32 = 0,
    free_nodes: u32 = 0,
    quads: u32 = 0,
    batches: usize = 0,
    text_cache_hit_pct: f32 = 100.0,
    atlas_glyphs: u32 = 0,
    atlas_usage_pct: f32 = 0.0,
};

pub const max_toasts: usize = 3;

pub const ToastItem = struct {
    active: bool = false,
    tone: Tone = .neutral,
    remaining: f32 = 0.0,
    duration: f32 = 2.5,
    len: u8 = 0,
    buf: [96]u8 = undefined,

    pub fn slice(self: *const ToastItem) []const u8 {
        return self.buf[0..self.len];
    }
};

pub const ToastQueue = struct {
    items: [max_toasts]ToastItem = @splat(.{}),
    count: usize = 0,

    pub fn push(self: *ToastQueue, text: []const u8, tone: Tone, duration_sec: f32) void {
        if (text.len == 0) return;
        const n = input.clampToUtf8Boundary(text, 96);
        if (n == 0) return;
        const dur = std.math.clamp(duration_sec, 0.5, 15.0);

        if (self.count >= max_toasts) {
            // Shift left to evict oldest toast and preserve strict chronological order
            for (0..max_toasts - 1) |i| {
                self.items[i] = self.items[i + 1];
            }
            self.count = max_toasts - 1;
        }

        var slot = &self.items[self.count];
        @memcpy(slot.buf[0..n], text[0..n]);
        slot.len = @intCast(n);
        slot.tone = tone;
        slot.duration = dur;
        slot.remaining = dur;
        slot.active = true;
        self.count += 1;
    }

    pub fn tick(self: *ToastQueue, dt: f32) void {
        var write_idx: usize = 0;
        for (0..self.count) |i| {
            var it = self.items[i];
            if (!it.active) continue;
            it.remaining -= dt;
            if (it.remaining > 0.0) {
                self.items[write_idx] = it;
                write_idx += 1;
            }
        }
        for (write_idx..self.count) |i| {
            self.items[i] = .{};
        }
        self.count = write_idx;
    }

    pub fn hasActive(self: *const ToastQueue) bool {
        return self.count > 0;
    }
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
    labelWithWeight(ctx, id_with_salt, text, text_style, null, muted);
}

pub fn labelWithWeight(
    ctx: *UiContext,
    id_with_salt: []const u8,
    text: []const u8,
    text_style: TextStyle,
    weight: ?ui_tree.FontWeight,
    muted: bool,
) void {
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
        .font_weight = weight,
        .muted_text = muted,
    });
    ctx.tree.syncTextCacheWeighted(idx, text, text_style, weight, ctx, UiContext.measureWeightedText);
}

/// Single-line label that truncates with "..." at UTF-8 boundaries when narrower than text width.
pub fn labelEllipsis(ctx: *UiContext, id_with_salt: []const u8, text: []const u8, text_style: TextStyle, muted: bool) void {
    labelEllipsisWithWeight(ctx, id_with_salt, text, text_style, null, muted);
}

pub fn labelEllipsisWithWeight(
    ctx: *UiContext,
    id_with_salt: []const u8,
    text: []const u8,
    text_style: TextStyle,
    weight: ?ui_tree.FontWeight,
    muted: bool,
) void {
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
        .font_weight = weight,
        .muted_text = muted,
        .ellipsis = true,
    });
    ctx.tree.syncTextCacheWeighted(idx, text, text_style, weight, ctx, UiContext.measureWeightedText);
}

/// Multi-line read-only wrapped text (up to 256 UTF-8 bytes) auto-sized during Pass 1 layout.
pub fn textWrapped(ctx: *UiContext, id_with_salt: []const u8, text: []const u8, text_style: TextStyle, muted: bool) void {
    textWrappedWithWeight(ctx, id_with_salt, text, text_style, null, muted);
}

pub fn textWrappedWithWeight(
    ctx: *UiContext,
    id_with_salt: []const u8,
    text: []const u8,
    text_style: TextStyle,
    weight: ?ui_tree.FontWeight,
    muted: bool,
) void {
    const idx = ctx.tree.acquireNode(id_with_salt, .{
        .kind = .wrapped_text,
        .size_x = .{ .grow = 1.0 },
        .size_y = .fit,
        .text_style = text_style,
        .font_weight = weight,
        .muted_text = muted,
    });
    if (idx == ui_tree.null_node) return;

    var node = &ctx.tree.nodes[idx];
    const copy_len = input.clampToUtf8Boundary(text, ui_tree.max_value_bytes);
    @memcpy(node.value_buf[0..copy_len], text[0..copy_len]);
    node.value_len = @intCast(copy_len);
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
            if (!node.spec.disabled and !modal_blocked and !inside_open_popup and node.hasLayoutFromPrevFrame(ctx.tree.frame_idx)) {
                const visible = node.rect.intersect(ctx.currentHitClip());
                if (!visible.isEmpty() and visible.containsPoint(ctx.input.mouse_x, ctx.input.mouse_y)) {
                    res.right_clicked = true;
                }
            }
        }
    }
    return res;
}

/// Hierarchical tree row with depth indentation, optional disclosure arrow (`expanded != null`), selection, double-click, and right-click.
pub fn treeNode(
    ctx: *UiContext,
    label_with_salt: []const u8,
    depth: u16,
    expanded: ?*bool,
    selected: bool,
) TreeNodeResult {
    const has_children = (expanded != null);
    const is_expanded = if (expanded) |e| e.* else false;
    const indent = @as(f32, @floatFromInt(depth)) * 14.0;
    const idx = ctx.tree.acquireNode(label_with_salt, .{
        .kind = .tree_node,
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 24.0 },
        .text_style = .body,
        .selected = selected,
        .checked = is_expanded,
        .has_children = has_children,
        .indent_px = indent,
    });
    ctx.tree.syncTextCache(idx, ui_tree.visibleLabel(label_with_salt), .body, ctx, UiContext.measureStyleText);
    const sig = ctx.interactWithNode(idx, null);

    var res: TreeNodeResult = .{};
    if (idx != ui_tree.null_node) {
        const node = &ctx.tree.nodes[idx];
        const key = node.key;
        if (sig.clicked) {
            const arrow_max_x = node.rect.x + indent + 20.0;
            if (expanded) |exp_ptr| {
                if (ctx.input.mouse_x <= arrow_max_x) {
                    exp_ptr.* = !exp_ptr.*;
                    node.spec.checked = exp_ptr.*;
                    res.toggled = true;
                } else {
                    res.clicked = true;
                    if (ctx.last_click_key == key and (ctx.elapsed_time - ctx.last_click_time) <= 0.35) {
                        res.double_clicked = true;
                        ctx.last_click_key = 0;
                        exp_ptr.* = !exp_ptr.*;
                        node.spec.checked = exp_ptr.*;
                        res.toggled = true;
                    } else {
                        ctx.last_click_key = key;
                        ctx.last_click_time = ctx.elapsed_time;
                    }
                }
            } else {
                res.clicked = true;
                if (ctx.last_click_key == key and (ctx.elapsed_time - ctx.last_click_time) <= 0.35) {
                    res.double_clicked = true;
                    ctx.last_click_key = 0;
                } else {
                    ctx.last_click_key = key;
                    ctx.last_click_time = ctx.elapsed_time;
                }
            }
        }
        if (ctx.input.right_mouse_pressed) {
            const modal_blocked = (ctx.modal_active_prev_frame or ctx.modal_active_this_frame) and !ctx.in_modal;
            const inside_open_popup = ctx.isPointInsideOpenPopup(ctx.input.mouse_x, ctx.input.mouse_y);
            if (!node.spec.disabled and !modal_blocked and !inside_open_popup and node.hasLayoutFromPrevFrame(ctx.tree.frame_idx)) {
                const visible = node.rect.intersect(ctx.currentHitClip());
                if (!visible.isEmpty() and visible.containsPoint(ctx.input.mouse_x, ctx.input.mouse_y)) {
                    res.right_clicked = true;
                }
            }
        }
    }
    return res;
}

/// Sortable table header aligned by `cols` (supports `.pixels` and `.grow` widths).
/// Pass `right_gutter > 0` (e.g. `ui_tree.scrollbar_gutter + list_padding`) to align with a scrollable body.
pub fn tableHeader(ctx: *UiContext, id: []const u8, cols: []const TableColumn, sort: ?*TableSort, right_gutter: f32) bool {
    var changed = false;
    ctx.beginRow(id, .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 26.0 },
        .gap = 0.0,
        .draw_surface_bg = true,
        .draw_border = true,
    });
    for (cols, 0..) |col, i| {
        var cid_buf: [32]u8 = undefined;
        const cid = std.mem.print(&cid_buf, "th##{d}", .{i}) catch "th";
        const dir: i8 = if (sort) |s|
            (if (s.column != null and s.column.? == i) (if (s.ascending) @as(i8, 1) else @as(i8, -1)) else 0)
        else
            0;
        const idx = ctx.tree.acquireNode(cid, .{
            .kind = .table_header_cell,
            .size_x = col.width,
            .size_y = .{ .pixels = 26.0 },
            .text_style = .caption,
            .sort_dir = dir,
            .draw_right_border = (i + 1 < cols.len),
        });
        ctx.tree.syncTextCache(idx, col.label, .caption, ctx, UiContext.measureStyleText);
        if (sort) |s| {
            if (ctx.interactWithNode(idx, null).clicked) {
                if (s.column != null and s.column.? == i) {
                    s.ascending = !s.ascending;
                } else {
                    s.column = i;
                    s.ascending = true;
                }
                changed = true;
            }
        }
    }
    if (right_gutter > 0.0) {
        _ = ctx.tree.acquireNode("__th_gutter", .{
            .kind = .container,
            .size_x = .{ .pixels = right_gutter },
            .size_y = .{ .pixels = 26.0 },
        });
    }
    ctx.endContainer();
    return changed;
}

/// Table data row aligned to the same `cols` spec as `tableHeader`.
/// Works cleanly inside `beginVirtualList` for 10,000+ row tables.
pub fn tableRow(
    ctx: *UiContext,
    id: []const u8,
    cols: []const TableColumn,
    cells: []const []const u8,
    selected: bool,
) RowResult {
    const idx = ctx.tree.acquireNode(id, .{
        .kind = .selectable_row,
        .axis = .horizontal,
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 24.0 },
        .text_style = .body,
        .selected = selected,
    });
    const sig = ctx.interactWithNode(idx, null);

    var res: RowResult = .{};
    if (idx != ui_tree.null_node) {
        const node = &ctx.tree.nodes[idx];
        const key = node.key;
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
            const modal_blocked = (ctx.modal_active_prev_frame or ctx.modal_active_this_frame) and !ctx.in_modal;
            const inside_open_popup = ctx.isPointInsideOpenPopup(ctx.input.mouse_x, ctx.input.mouse_y);
            if (!node.spec.disabled and !modal_blocked and !inside_open_popup and node.hasLayoutFromPrevFrame(ctx.tree.frame_idx)) {
                const visible = node.rect.intersect(ctx.currentHitClip());
                if (!visible.isEmpty() and visible.containsPoint(ctx.input.mouse_x, ctx.input.mouse_y)) {
                    res.right_clicked = true;
                }
            }
        }

        ctx.tree.pushParent(idx);
        for (cols, 0..) |col, i| {
            var cid_buf: [24]u8 = undefined;
            const cid = std.mem.print(&cid_buf, "td##{d}", .{i}) catch "td";
            const cell_text: []const u8 = if (i < cells.len) cells[i] else "";
            const cidx = ctx.tree.acquireNode(cid, .{
                .kind = .label,
                .size_x = col.width,
                .size_y = .{ .pixels = 24.0 },
                .padding = 6.0,
                .text_style = .body,
                .selected = selected,
                .ellipsis = true,
            });
            ctx.tree.syncTextCache(cidx, cell_text, .body, ctx, UiContext.measureStyleText);
        }
        ctx.tree.popParent();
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

/// Indeterminate rotating activity indicator. Marks `ctx.has_active_anim = true` while visible.
pub fn spinner(ctx: *UiContext, id: []const u8, size_px: f32) void {
    const s = @max(10.0, size_px);
    _ = ctx.tree.acquireNode(id, .{
        .kind = .spinner,
        .size_x = .{ .pixels = s },
        .size_y = .{ .pixels = s },
    });
    ctx.has_active_anim = true;
}

pub fn badge(ctx: *UiContext, id_with_salt: []const u8, text: []const u8, tone: Tone) void {
    const idx = ctx.tree.acquireNode(id_with_salt, .{
        .kind = .badge,
        .size_x = .fit,
        .size_y = .{ .pixels = 20.0 },
        .text_style = .caption,
        .tone = tone,
    });
    ctx.tree.syncTextCache(idx, text, .caption, ctx, UiContext.measureStyleText);
}

/// Inline status banner with wrapped text and semantic tone styling.
pub fn banner(ctx: *UiContext, id_with_salt: []const u8, text: []const u8, tone: Tone) void {
    _ = bannerInternal(ctx, id_with_salt, text, tone, false);
}

/// Dismissible inline status banner; returns `true` when its close button is clicked.
pub fn dismissibleBanner(ctx: *UiContext, id_with_salt: []const u8, text: []const u8, tone: Tone) bool {
    return bannerInternal(ctx, id_with_salt, text, tone, true);
}

fn bannerInternal(ctx: *UiContext, id_with_salt: []const u8, text: []const u8, tone: Tone, dismissible: bool) bool {
    const idx = ctx.tree.acquireNode(id_with_salt, .{
        .kind = .banner,
        .size_x = .{ .grow = 1.0 },
        .size_y = .fit,
        .text_style = .body,
        .tone = tone,
        .show_clear_btn = dismissible,
    });
    if (idx == ui_tree.null_node) return false;

    var node = &ctx.tree.nodes[idx];
    const copy_len = input.clampToUtf8Boundary(text, ui_tree.max_value_bytes);
    @memcpy(node.value_buf[0..copy_len], text[0..copy_len]);
    node.value_len = @intCast(copy_len);

    if (!dismissible) return false;

    if (node.spec.disabled) {
        node.spec.clear_hovered = false;
        if (ctx.active_key == node.key) {
            ctx.active_key = 0;
        }
        return false;
    }

    if (!node.hasLayoutFromPrevFrame(ctx.tree.frame_idx)) return false;

    const blocked_by_modal = (ctx.modal_active_prev_frame or ctx.modal_active_this_frame or ctx.modal_dismissed_this_frame) and !ctx.in_modal;
    const blocked_by_popup = ctx.open_popup_key != 0 or ctx.popup_dismissed_this_frame;
    const close_rect = Rect{
        .x = node.rect.x + node.rect.w - 26.0,
        .y = node.rect.y + 6.0,
        .w = 20.0,
        .h = 20.0,
    };
    const close_hit = close_rect.intersect(ctx.currentHitClip());
    const hovered = !blocked_by_modal and !blocked_by_popup and !close_hit.isEmpty() and
        close_hit.containsPoint(ctx.input.mouse_x, ctx.input.mouse_y);

    if (hovered and (ctx.active_key == 0 or ctx.active_key == node.key)) {
        node.spec.clear_hovered = true;
        ctx.hot_key = node.key;
    }
    if (hovered and ctx.input.mouse_pressed) {
        ctx.active_key = node.key;
    }
    if (ctx.active_key == node.key and ctx.input.mouse_released and hovered) {
        return true;
    }
    return false;
}

/// Sidebar navigation item; returns `true` when clicked.
pub fn navItem(ctx: *UiContext, label_with_salt: []const u8, active: bool) bool {
    return navItemWithIcon(ctx, label_with_salt, .none, "", active);
}

/// Sidebar navigation item with an optional right-aligned badge; returns `true` when clicked.
pub fn navItemWithBadge(ctx: *UiContext, label_with_salt: []const u8, badge_text: []const u8, active: bool) bool {
    return navItemWithIcon(ctx, label_with_salt, .none, badge_text, active);
}

/// Sidebar navigation item with an optional geometric icon and right-aligned badge; returns `true` when clicked.
pub fn navItemWithIcon(
    ctx: *UiContext,
    label_with_salt: []const u8,
    icon: ui_tree.NavIcon,
    badge_text: []const u8,
    active: bool,
) bool {
    const idx = ctx.tree.acquireNode(label_with_salt, .{
        .kind = .nav_item,
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 32.0 },
        .text_style = .body,
        .selected = active,
        .nav_icon = icon,
    });
    ctx.tree.syncTextCache(idx, ui_tree.visibleLabel(label_with_salt), .body, ctx, UiContext.measureStyleText);
    if (badge_text.len > 0) {
        ctx.tree.syncValueCache(idx, badge_text, .caption, ctx, UiContext.measureStyleText);
    } else if (idx != ui_tree.null_node) {
        var node = &ctx.tree.nodes[idx];
        node.value_len = 0;
        node.cached_value_w = 0.0;
        node.value_hash = 0;
    }
    return ctx.interactWithNode(idx, null).clicked;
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

/// Built-in embedded diagnostics card showing FPS, frame time, framebuffer, node pool, draw batches, and font atlas telemetry.
pub fn perfPanel(ctx: *UiContext, id: []const u8) void {
    const p = ctx.perfStats();
    const s = ctx.strings;
    ctx.beginCard(id, .fit);

    var lbl_buf: [96]u8 = undefined;

    var buf_fps: [32]u8 = undefined;
    metricRow(ctx, std.mem.print(&lbl_buf, "{s}##perf_fps", .{s.perf_fps_frame}) catch "FPS##perf_fps", std.mem.print(&buf_fps, "{d:.0} fps ({d:.1} ms)", .{ p.fps, p.frame_ms }) catch "--");

    var buf_res: [32]u8 = undefined;
    metricRow(ctx, std.mem.print(&lbl_buf, "{s}##perf_fb", .{s.perf_framebuffer}) catch "FB##perf_fb", std.mem.print(&buf_res, "{d}x{d} @{d:.1}x", .{ p.fb_w, p.fb_h, p.dpi_scale }) catch "--");

    var buf_nodes: [32]u8 = undefined;
    metricRow(ctx, std.mem.print(&lbl_buf, "{s}##perf_nodes", .{s.perf_nodes}) catch "Nodes##perf_nodes", std.mem.print(&buf_nodes, "{d} / {d}", .{ p.active_nodes, p.free_nodes }) catch "--");

    var buf_draw: [32]u8 = undefined;
    metricRow(ctx, std.mem.print(&lbl_buf, "{s}##perf_draw", .{s.perf_quads_batches}) catch "Draw##perf_draw", std.mem.print(&buf_draw, "{d} / {d}", .{ p.quads, p.batches }) catch "--");

    var buf_cache: [24]u8 = undefined;
    metricRow(ctx, std.mem.print(&lbl_buf, "{s}##perf_cache", .{s.perf_text_cache}) catch "Cache##perf_cache", std.mem.print(&buf_cache, "{d:.0}%", .{p.text_cache_hit_pct}) catch "--");

    var buf_atlas: [32]u8 = undefined;
    metricRow(ctx, std.mem.print(&lbl_buf, "{s}##perf_atlas", .{s.perf_atlas_glyphs}) catch "Atlas##perf_atlas", std.mem.print(&buf_atlas, "{d} ({d:.0}%)", .{ p.atlas_glyphs, p.atlas_usage_pct }) catch "--");

    ctx.endContainer();
}

/// Enables a non-blocking top-right floating FPS & performance HUD for the current frame.
pub fn perfOverlay(ctx: *UiContext, visible: bool) void {
    if (visible) {
        ctx.perf_overlay_active = true;
    }
}
