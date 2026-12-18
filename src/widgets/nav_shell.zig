const std = @import("std");
const ui = @import("../ui.zig");
const ui_tree = @import("../ui_tree.zig");
const style = @import("../style.zig");
const controls = @import("controls.zig");

const UiContext = ui.UiContext;

/// Zero-allocation composite navigation shell skeleton (Header + Collapsible Pane + Animated Content + TabBar).
/// Holds only lightweight value state; delegates all easing/timing to `ctx.motion`.
pub const NavShell = struct {
    id: []const u8 = "nav_shell",
    pane_open: bool = true,
    pane_t: f32 = 1.0,
    pane_initialized: bool = false,
    pane_width: f32 = 240.0,
    collapsed_width: f32 = 0.0,
    min_pane_width: f32 = 180.0,
    max_pane_width: f32 = 420.0,
    min_content_width: f32 = 140.0,
    pane_padding: f32 = 10.0,
    pane_gap: f32 = 6.0,
    content_padding: f32 = 14.0,
    content_gap: f32 = 10.0,
    resizable: bool = true,

    active_tab: usize = 0,
    tab_enter_time: f32 = -10.0,

    // Per-frame resolved values (updated in `begin`)
    anim_pane_w: f32 = 240.0,
    pane_settled: bool = true,
    pane_has_splitter: bool = false,

    pub fn togglePane(self: *NavShell) void {
        self.pane_open = !self.pane_open;
    }

    pub fn setPaneOpen(self: *NavShell, open: bool) void {
        self.pane_open = open;
    }

    pub fn isPaneExpanded(self: *const NavShell) bool {
        return self.anim_pane_w >= self.min_content_width;
    }

    /// Total logical width currently occupied by the side pane plus optional splitter (for host 3D viewports).
    pub fn paneOuterWidth(self: *const NavShell) f32 {
        return self.anim_pane_w + (if (self.pane_has_splitter) @as(f32, 6.0) else 0.0);
    }

    /// Switches `active_tab` and resets `tab_enter_time` to trigger a `.panel` entrance pose.
    pub fn setActiveTab(self: *NavShell, tab_idx: usize, ctx: *UiContext) void {
        if (self.active_tab == tab_idx) return;
        self.active_tab = tab_idx;
        self.tab_enter_time = ctx.elapsed_time;
        ctx.has_active_anim = true;
    }

    /// Opens the root vertical shell container and advances `pane_t` via `ctx.motion`.
    pub fn begin(self: *NavShell, ctx: *UiContext) void {
        const target: f32 = if (self.pane_open) 1.0 else 0.0;
        if (!self.pane_initialized) {
            self.pane_t = target;
            self.pane_initialized = true;
        } else {
            self.pane_t = ctx.approachMicro(.toggle, self.pane_t, target);
        }

        const clamped_max = @max(self.min_pane_width, @min(self.max_pane_width, ctx.logical_w * 0.6));
        const open_w = std.math.clamp(self.pane_width, self.min_pane_width, clamped_max);
        const closed_w = @max(0.0, @min(self.collapsed_width, open_w));
        self.anim_pane_w = @round(closed_w + (open_w - closed_w) * std.math.clamp(self.pane_t, 0.0, 1.0));
        self.pane_settled = (@abs(self.pane_t - target) < 0.005);
        self.pane_has_splitter = self.resizable and self.pane_open and self.pane_settled;

        var id_buf: [64]u8 = undefined;
        const root_id = style.formatLabel(&id_buf, "##{s}_root", .{self.id}, "##shell_root");
        ctx.beginColumn(root_id, .{
            .size_x = .{ .grow = 1.0 },
            .size_y = .{ .grow = 1.0 },
        });
    }

    /// Closes the root shell container opened by `begin`.
    /// Also ensures demand-driven redraws wake up if `pane_open` was toggled after `begin()`.
    pub fn end(self: *NavShell, ctx: *UiContext) void {
        const target: f32 = if (self.pane_open) 1.0 else 0.0;
        if (@abs(self.pane_t - target) >= 0.005) {
            ctx.has_active_anim = true;
        }
        ctx.endContainer();
    }

    /// Optional top header bar: left geometric hamburger button (toggles `pane_open`),
    /// vertically centered title, and a right-aligned custom action slot. Pair with `endHeader`.
    pub fn beginHeader(self: *NavShell, ctx: *UiContext, title: []const u8) void {
        var id_buf: [64]u8 = undefined;
        const hdr_id = style.formatLabel(&id_buf, "##{s}_hdr", .{self.id}, "##shell_hdr");
        ctx.beginRow(hdr_id, .{
            .size_x = .{ .grow = 1.0 },
            .size_y = .{ .pixels = 40.0 },
            .padding = 4.0,
            .gap = 8.0,
            .draw_surface_bg = true,
            .draw_border = true,
        });

        const btn_id = style.formatLabel(&id_buf, "##{s}_ham", .{self.id}, "##shell_ham");
        const ham_idx = ctx.tree.acquireNode(btn_id, .{
            .kind = .hamburger,
            .size_x = .{ .pixels = 32.0 },
            .size_y = .{ .pixels = 32.0 },
        });
        if (ctx.interactWithNode(ham_idx, null).clicked) {
            self.togglePane();
            ctx.has_active_anim = true;
        }

        const title_id = style.formatLabel(&id_buf, "##{s}_title", .{self.id}, "##shell_title");
        const title_idx = ctx.tree.acquireNode(title_id, .{
            .kind = .label,
            .size_x = .{ .grow = 1.0 },
            .size_y = .{ .pixels = 32.0 },
            .text_style = .title,
            .ellipsis = true,
        });
        ctx.tree.syncTextCache(title_idx, title, .title, ctx, UiContext.measureStyleText);
    }

    pub fn endHeader(self: *NavShell, ctx: *UiContext) void {
        _ = self;
        ctx.endContainer();
    }

    /// Opens the horizontal body row hosting `beginPane` and `beginContent`. Pair with `endBody`.
    pub fn beginBody(self: *NavShell, ctx: *UiContext) void {
        var id_buf: [64]u8 = undefined;
        const body_id = style.formatLabel(&id_buf, "##{s}_body", .{self.id}, "##shell_body");
        ctx.beginRow(body_id, .{
            .size_x = .{ .grow = 1.0 },
            .size_y = .{ .grow = 1.0 },
        });
    }

    pub fn endBody(self: *NavShell, ctx: *UiContext) void {
        _ = self;
        ctx.endContainer();
    }

    /// Opens the collapsible side pane.
    /// When `collapsed_width == 0` and animating below `min_content_width`, renders an empty placeholder
    /// column at `anim_pane_w` and returns `false` so callers skip child widgets (preventing narrow-layout
    /// squeeze/flicker). When `collapsed_width > 0` (rail mode), always returns `true` so callers can
    /// render a compact rail button when `!self.isPaneExpanded()`.
    /// Pair with `endPane` ONLY when this returns `true`.
    pub fn beginPane(self: *NavShell, ctx: *UiContext) bool {
        if (self.anim_pane_w < 1.0) return false;

        var id_buf: [64]u8 = undefined;
        const pane_id = style.formatLabel(&id_buf, "##{s}_pane", .{self.id}, "##shell_pane");
        const expanded = self.isPaneExpanded();
        const rail_mode = self.collapsed_width > 0.0;

        ctx.beginColumn(pane_id, .{
            .size_x = .{ .pixels = self.anim_pane_w },
            .size_y = .{ .grow = 1.0 },
            .padding = if (expanded or rail_mode) self.pane_padding else 0.0,
            .gap = self.pane_gap,
            .draw_bg = true,
            .draw_right_border = !self.pane_has_splitter,
        });

        if (!expanded and !rail_mode) {
            ctx.endContainer();
            return false;
        }
        return true;
    }

    /// Closes the side pane opened by `beginPane` and appends a `verticalSplitter` when resizable & settled.
    pub fn endPane(self: *NavShell, ctx: *UiContext) void {
        ctx.endContainer();
        if (self.pane_has_splitter) {
            var id_buf: [64]u8 = undefined;
            const split_id = style.formatLabel(&id_buf, "##{s}_split", .{self.id}, "##shell_split");
            const max_w = @max(self.min_pane_width, @min(self.max_pane_width, ctx.logical_w * 0.6));
            _ = ctx.verticalSplitter(split_id, &self.pane_width, self.min_pane_width, max_w);
        }
    }

    /// Opens the main content area with an opaque backdrop and non-squashing `.panel` slide-in
    /// translation driven by `ctx.motion`. Pair with `endContent`.
    pub fn beginContent(self: *NavShell, ctx: *UiContext) void {
        var id_buf: [64]u8 = undefined;
        const bg_id = style.formatLabel(&id_buf, "##{s}_content_bg", .{self.id}, "##shell_content_bg");
        // Static opaque backdrop prevents exposing clear color in the left gap during horizontal slide-in
        ctx.beginColumn(bg_id, .{
            .size_x = .{ .grow = 1.0 },
            .size_y = .{ .grow = 1.0 },
            .draw_bg = true,
        });

        const content_id = style.formatLabel(&id_buf, "##{s}_content", .{self.id}, "##shell_content");
        const est_w = @max(0.0, ctx.logical_w - self.anim_pane_w);
        const pose = ctx.evalMotion(.{
            .role = .panel,
            .phase = .enter,
            .elapsed = @max(0.0, ctx.elapsed_time - self.tab_enter_time),
            .size_w = est_w,
        });

        const idx = ctx.tree.acquireNode(content_id, .{
            .kind = .container,
            .axis = .vertical,
            .size_x = .{ .grow = 1.0 },
            .size_y = .{ .grow = 1.0 },
            .padding = self.content_padding,
            .gap = self.content_gap,
            .offset_x = pose.dx,
        });
        ctx.tree.pushParent(idx);
    }

    pub fn endContent(self: *NavShell, ctx: *UiContext) void {
        _ = self;
        ctx.endContainer(); // inner translated content
        ctx.endContainer(); // outer static backdrop
    }

    /// Renders a horizontal tab strip bound to `self.active_tab` (supports `##stable_id` labels).
    /// Returns `true` when the active tab changes and resets `tab_enter_time`.
    pub fn tabBar(self: *NavShell, ctx: *UiContext, labels: []const []const u8) bool {
        var id_buf: [64]u8 = undefined;
        const bar_id = style.formatLabel(&id_buf, "##{s}_tabs", .{self.id}, "##shell_tabs");
        const prev = self.active_tab;
        const changed = controls.tabs(ctx, bar_id, labels, &self.active_tab);
        if (changed or self.active_tab != prev) {
            self.tab_enter_time = ctx.elapsed_time;
            ctx.has_active_anim = true;
            return true;
        }
        return false;
    }
};

test "NavShell initializes pane_t from pane_open and tracks tab_enter_time" {
    var ctx: UiContext = .{};
    ctx.elapsed_time = 2.5;
    var shell: NavShell = .{ .pane_open = false, .pane_width = 260.0 };

    ctx.tree.beginFrame(.{ .x = 0, .y = 0, .w = 800, .h = 600 });
    shell.begin(&ctx);
    try std.testing.expect(shell.pane_initialized);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), shell.pane_t, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), shell.anim_pane_w, 1e-6);
    try std.testing.expect(!shell.beginPane(&ctx));
    shell.end(&ctx);

    shell.setActiveTab(2, &ctx);
    try std.testing.expectEqual(@as(usize, 2), shell.active_tab);
    try std.testing.expectApproxEqAbs(@as(f32, 2.5), shell.tab_enter_time, 1e-6);
}

test "Two sibling NavShell instances with distinct ids do not collide" {
    var ctx: UiContext = .{};
    var a: NavShell = .{ .id = "left_shell" };
    var b: NavShell = .{ .id = "right_shell" };

    ctx.tree.beginFrame(.{ .x = 0, .y = 0, .w = 960, .h = 600 });
    a.begin(&ctx);
    a.beginBody(&ctx);
    a.beginContent(&ctx);
    a.endContent(&ctx);
    a.endBody(&ctx);
    a.end(&ctx);

    b.begin(&ctx);
    b.beginBody(&ctx);
    b.beginContent(&ctx);
    b.endContent(&ctx);
    b.endBody(&ctx);
    b.end(&ctx);
    ctx.tree.pruneStaleNodes();
    try std.testing.expect(ctx.tree.stats.active_nodes >= 8);
}
