const std = @import("std");
const sokol = @import("sokol");
const sg = sokol.gfx;
const window = @import("platform/window.zig");

pub const style = @import("style.zig");
pub const input = @import("input.zig");
pub const ui_tree = @import("ui_tree.zig");
const ui_render = @import("ui_render.zig");
const font_atlas = @import("font_atlas.zig");
const renderer2d = @import("renderer2d.zig");
const platform = @import("platform/platform.zig");
const motion_mod = @import("motion/motion.zig");

pub const widgets = struct {
    pub const layout = @import("widgets/layout.zig");
    pub const display = @import("widgets/display.zig");
    pub const controls = @import("widgets/controls.zig");
    pub const select = @import("widgets/select.zig");
    pub const text_input = @import("widgets/text_input.zig");
    pub const nav_shell = @import("widgets/nav_shell.zig");
};

pub const Color = style.Color;
pub const Theme = style.Theme;
pub const ThemeMode = style.ThemeMode;
pub const ContainerOpts = style.ContainerOpts;
pub const UiStrings = style.UiStrings;
pub const InputState = input.InputState;
pub const Rect = ui_tree.Rect;
pub const Axis = ui_tree.Axis;
pub const SizeSpec = ui_tree.SizeSpec;
pub const TextStyle = ui_tree.TextStyle;
pub const FontWeight = ui_tree.FontWeight;
pub const Tone = ui_tree.Tone;
pub const Signal = ui_tree.Signal;
pub const FrameStats = ui_tree.FrameStats;

pub const formatLabel = style.formatLabel;
pub const normalizeRange = style.normalizeRange;
pub const lerp = style.lerp;

const OverlayTextCmd = struct {
    text_style: TextStyle = .caption,
    x: f32 = 0.0,
    y: f32 = 0.0,
    color: Color = Color.fromHex(0xFFFFFF, 1.0),
    len: u8 = 0,
    buf: [96]u8 = undefined,
};

/// Shared GPU, font atlas, theme, localization, and motion resources.
/// One instance can be shared across multiple `SurfaceContext`s in a multi-surface desktop shell,
/// or owned internally by a standalone `UiContext` in single-window apps.
pub const SharedUiResources = struct {
    theme_mode: ThemeMode = .dark,
    accent_rgb: u32 = 0,
    theme: Theme = Theme.dark(),
    strings: UiStrings = .{},
    motion: motion_mod.MotionEngine = motion_mod.basic,
    renderer: renderer2d.Renderer2D = .{},
    font_atlas: font_atlas.FontAtlas = .{},
    max_dpi_scale: f32 = 1.0,
    text_cache_epoch: u32 = 1,
    atlas_reset_epoch: u32 = 0,

    pub fn setupSokol(self: *SharedUiResources, dpi_scale: f32) bool {
        self.setThemeMode(if (platform.isSystemDarkMode()) .dark else .light);
        self.max_dpi_scale = @max(1.0, dpi_scale);
        const r_ok = self.renderer.setup();
        const f_ok = r_ok and self.font_atlas.setup(.{ 15.0, 13.0, 11.0, 12.5 }, self.max_dpi_scale);
        if (!f_ok) {
            self.shutdown();
            return false;
        }
        return true;
    }

    /// Initializes CPU-side vertex/batch buffers and font atlas packing without Sokol GPU objects.
    /// Used by external GPU backends (such as the Linux GLES3/EGL multi-surface renderer).
    pub fn setupCpuOnly(self: *SharedUiResources, dpi_scale: f32) bool {
        self.setThemeMode(if (platform.isSystemDarkMode()) .dark else .light);
        self.max_dpi_scale = @max(1.0, dpi_scale);
        const r_ok = self.renderer.setupCpuOnly();
        const f_ok = r_ok and self.font_atlas.setupCpuOnly(.{ 15.0, 13.0, 11.0, 12.5 }, self.max_dpi_scale);
        if (!f_ok) {
            self.shutdown();
            return false;
        }
        return true;
    }

    pub fn shutdown(self: *SharedUiResources) void {
        self.font_atlas.shutdown();
        self.renderer.shutdown();
    }

    pub fn setThemeMode(self: *SharedUiResources, mode: ThemeMode) void {
        self.theme_mode = mode;
        self.theme = Theme.forMode(mode);
        if (self.accent_rgb != 0) {
            self.theme.applyAccentRgb(self.accent_rgb, mode);
        }
        self.renderer.text_gamma = if (mode == .light) 0.78 else 1.08;
    }

    pub fn setAccentColor(self: *SharedUiResources, rgb: u32) void {
        self.accent_rgb = rgb & 0x00FFFFFF;
        self.theme.applyAccentRgb(self.accent_rgb, self.theme_mode);
    }

    pub fn toggleThemeMode(self: *SharedUiResources) ThemeMode {
        const next: ThemeMode = if (self.theme_mode == .dark) .light else .dark;
        self.setThemeMode(next);
        return next;
    }

    pub fn setLocale(self: *SharedUiResources, locale_tag: []const u8) bool {
        if (self.font_atlas.setLocale(locale_tag)) {
            self.font_atlas.was_reset_this_frame = false;
            self.text_cache_epoch +%= 1;
            self.atlas_reset_epoch +%= 1;
            return true;
        }
        return false;
    }

    pub fn locale(self: *const SharedUiResources) []const u8 {
        return self.font_atlas.localeSlice();
    }

    /// Updates the target DPI scale used for shared glyph rasterization.
    /// Call when a high-DPI monitor is disconnected and the global max DPI decreases.
    pub fn setMaxDpiScale(self: *SharedUiResources, dpi_scale: f32) void {
        self.max_dpi_scale = @max(1.0, dpi_scale);
        if (self.font_atlas.setDpiScale(self.max_dpi_scale)) {
            self.font_atlas.was_reset_this_frame = false;
            self.text_cache_epoch +%= 1;
            self.atlas_reset_epoch +%= 1;
        }
    }

    pub fn prepareFrame(self: *SharedUiResources, dpi_scale: f32, allow_dpi_shrink: bool) void {
        const clamped = @max(1.0, dpi_scale);
        const target_dpi = if (allow_dpi_shrink) clamped else @max(self.max_dpi_scale, clamped);
        self.max_dpi_scale = target_dpi;
        if (self.font_atlas.beginFrame() or self.font_atlas.setDpiScale(target_dpi)) {
            self.font_atlas.was_reset_this_frame = false;
            self.text_cache_epoch +%= 1;
            self.atlas_reset_epoch +%= 1;
        }
        self.renderer.text_gamma = if (self.theme_mode == .light) 0.78 else 1.08;
    }
};

pub const SurfaceContext = UiContext;

pub const UiContext = struct {
    theme_mode: ThemeMode = .dark,
    accent_rgb: u32 = 0,
    theme: Theme = Theme.dark(),
    strings: UiStrings = .{},
    motion: motion_mod.MotionEngine = motion_mod.basic,
    input: InputState = .{},
    tree: ui_tree.UiTree = .{},

    fb_w: i32 = 960,
    fb_h: i32 = 600,
    dpi_scale: f32 = 1.0,
    logical_w: f32 = 960.0,
    logical_h: f32 = 600.0,
    dt: f32 = 1.0 / 60.0,
    frame_ms_avg: f32 = 16.67,
    elapsed_time: f32 = 0.0,
    blink_time: f32 = 0.0,
    has_active_anim: bool = false,
    perf_overlay_active: bool = false,
    top_chrome_h: f32 = 0.0,

    active_key: u64 = 0,
    hot_key: u64 = 0,
    focused_key: u64 = 0,
    tab_focused_key: u64 = 0,
    first_focusable_key: u64 = 0,
    last_focusable_key: u64 = 0,
    prev_focusable_key: u64 = 0,
    next_focusable_key: u64 = 0,
    prev_seen_focusable: u64 = 0,
    last_click_key: u64 = 0,
    last_click_time: f32 = -10.0,
    focus_claimed_this_frame: bool = false,
    ime_caret_valid: bool = false,
    ime_caret_x: f32 = 0.0,
    ime_caret_y: f32 = 0.0,
    ime_caret_h: f32 = 20.0,

    // Disabled scope stack (paired with beginDisabled / endDisabled)
    disabled_stack: [16]bool = @splat(false),
    disabled_stack_depth: usize = 0,

    // Hit-test clip stack (paired with beginScrollArea / endScrollArea / beginModal)
    clip_stack: [16]Rect = @splat(.{}),
    clip_depth: usize = 0,
    clip_overflow: usize = 0,

    // Modal layer (blocks underlying widgets & renders above main tree, below popups)
    modal_active_prev_frame: bool = false,
    modal_active_this_frame: bool = false,
    modal_dismissed_this_frame: bool = false,
    modal_open_time: f32 = 0.0,
    in_modal: bool = false,

    // Single active Popup/Overlay layer (blocks underlying widgets & draws on top)
    open_popup_key: u64 = 0,
    prev_popup_key: u64 = 0,
    popup_open_time: f32 = 0.0,
    open_menu_bar_key: u64 = 0,
    open_menu_bar_node: ui_tree.NodeIdx = ui_tree.null_node,
    in_menu_bar: bool = false,
    menu_bar_key: u64 = 0,
    popup_rect: Rect = .{},
    popup_anchor_x: f32 = 0.0,
    popup_anchor_y: f32 = 0.0,
    popup_kb_idx: ?usize = null,
    popup_opened_this_frame: bool = false,
    popup_dismissed_this_frame: bool = false,
    popup_menu: widgets.select.PopupMenuCmd = .{},
    tooltip_cmd: widgets.display.TooltipCmd = .{},
    tooltip_open_time: f32 = 0.0,
    tooltip_prev_active: bool = false,
    tooltip_prev_hash: u64 = 0,
    toasts: widgets.display.ToastQueue = .{},

    overlays: [8]OverlayTextCmd = @splat(.{}),
    overlay_count: usize = 0,

    shared: ?*SharedUiResources = null,
    owns_shared: bool = false,
    synced_epoch: u32 = 0,
    seen_reset_epoch: u32 = 0,

    /// Creates a lightweight surface context bound to an existing `SharedUiResources`
    /// with a tailored `UiTree` capacity (e.g. 32 for titlebars, 128 for taskbars, 512 for menus).
    pub fn initShared(shared: *SharedUiResources, allocator: std.mem.Allocator, tree_capacity: usize) !UiContext {
        const tree = try ui_tree.UiTree.initCapacity(allocator, tree_capacity);
        return .{
            .theme_mode = shared.theme_mode,
            .theme = shared.theme,
            .strings = shared.strings,
            .motion = shared.motion,
            .tree = tree,
            .shared = shared,
            .owns_shared = false,
            .synced_epoch = shared.text_cache_epoch,
            .seen_reset_epoch = shared.atlas_reset_epoch,
        };
    }

    /// Releases per-surface `UiTree` memory without shutting down the borrowed `SharedUiResources`.
    pub fn deinitSurface(self: *UiContext) void {
        self.tree.deinit();
        if (self.owns_shared) {
            if (self.shared) |sh| {
                sh.shutdown();
                std.heap.c_allocator.destroy(sh);
            }
            self.owns_shared = false;
        }
        self.shared = null;
    }

    pub fn fontAtlas(self: *UiContext) *font_atlas.FontAtlas {
        return &self.shared.?.font_atlas;
    }

    pub fn fontAtlasConst(self: *const UiContext) *const font_atlas.FontAtlas {
        return &self.shared.?.font_atlas;
    }

    pub fn renderer2dPtr(self: *UiContext) *renderer2d.Renderer2D {
        return &self.shared.?.renderer;
    }

    pub fn renderer2dConst(self: *const UiContext) *const renderer2d.Renderer2D {
        return &self.shared.?.renderer;
    }

    pub fn setupResources(self: *UiContext, dpi_scale: f32) void {
        if (self.shared == null) {
            const sh = std.heap.c_allocator.create(SharedUiResources) catch return;
            sh.* = .{};
            self.shared = sh;
            self.owns_shared = true;
        }
        const sh = self.shared.?;
        _ = sh.setupSokol(dpi_scale);
        self.theme_mode = sh.theme_mode;
        self.theme = sh.theme;
        self.strings = sh.strings;
        self.motion = sh.motion;
        self.synced_epoch = sh.text_cache_epoch;
    }

    pub fn shutdownResources(self: *UiContext) void {
        platform.shutdown();
        self.deinitSurface();
    }

    pub fn setThemeMode(self: *UiContext, mode: ThemeMode) void {
        self.theme_mode = mode;
        self.theme = Theme.forMode(mode);
        if (self.accent_rgb != 0) {
            self.theme.applyAccentRgb(self.accent_rgb, mode);
        }
        if (self.shared) |sh| {
            sh.setThemeMode(mode);
        }
    }

    pub fn setAccentColor(self: *UiContext, rgb: u32) void {
        self.accent_rgb = rgb & 0x00FFFFFF;
        self.theme.applyAccentRgb(self.accent_rgb, self.theme_mode);
        if (self.shared) |sh| {
            sh.setAccentColor(self.accent_rgb);
        }
    }

    pub fn toggleThemeMode(self: *UiContext) ThemeMode {
        const next: ThemeMode = if (self.theme_mode == .dark) .light else .dark;
        self.setThemeMode(next);
        return next;
    }

    /// Switches the active BCP-47 font locale (e.g. `"en"`, `"zh-CN"`, `"zh-TW"`, `"ja"`).
    /// Updates the platform font backend, clears the glyph atlas, invalidates cached text widths,
    /// and schedules a redraw so locale-specific CJK variants take effect immediately.
    pub fn setLocale(self: *UiContext, locale_tag: []const u8) void {
        const sh = self.shared orelse return;
        if (sh.setLocale(locale_tag)) {
            self.tree.invalidateTextCache();
            self.synced_epoch = sh.text_cache_epoch;
            self.has_active_anim = true;
            window.requestRedraw();
        }
    }

    pub fn locale(self: *const UiContext) []const u8 {
        const sh = self.shared orelse return "";
        return sh.locale();
    }

    /// Steps a continuous micro-interaction value via `self.motion`, snapping on convergence
    /// and marking `has_active_anim = true` while still converging.
    pub fn approachMicro(self: *UiContext, role: motion_mod.MicroRole, cur: f32, target: f32) f32 {
        const next = self.motion.approach(role, cur, target, self.dt);
        if (@abs(next - target) < 0.005) {
            return target;
        }
        self.has_active_anim = true;
        return next;
    }

    /// Evaluates a discrete 2D pose via `self.motion` and marks `has_active_anim = true` until `pose.done`.
    pub fn evalMotion(self: *UiContext, req: motion_mod.PoseRequest) motion_mod.Pose2D {
        const pose = self.motion.evalPose(req);
        if (!pose.done) {
            self.has_active_anim = true;
        }
        return pose;
    }

    pub fn measureStyleText(self: *UiContext, text_style: TextStyle, text: []const u8) f32 {
        return self.fontAtlas().measureWidth(ui_render.slotForStyle(text_style), text);
    }

    pub fn measureWeightedText(self: *UiContext, text_style: TextStyle, weight: ?FontWeight, text: []const u8) f32 {
        return self.fontAtlas().measureWidth(ui_render.slotForStyleAndWeight(text_style, weight), text);
    }

    pub fn measureWrappedTextHeight(self: *UiContext, text_style: TextStyle, weight: ?FontWeight, text: []const u8, max_w: f32) f32 {
        const line_h = text_style.lineHeight();
        return renderer2d.Renderer2D.measureWrappedHeight(
            self.fontAtlas(),
            ui_render.slotForStyleAndWeight(text_style, weight),
            text,
            max_w,
            line_h,
        );
    }

    pub fn beginFrame(self: *UiContext, fb_w: i32, fb_h: i32, logical_w: f32, logical_h: f32, dt: f32) void {
        const sh = self.shared.?;
        if (!self.owns_shared) {
            self.theme_mode = sh.theme_mode;
            self.theme = sh.theme;
            self.strings = sh.strings;
            self.motion = sh.motion;
        } else {
            sh.theme_mode = self.theme_mode;
        }
        self.fb_w = @max(1, fb_w);
        self.fb_h = @max(1, fb_h);
        self.logical_w = @max(1.0, logical_w);
        self.logical_h = @max(1.0, logical_h);
        self.dpi_scale = @as(f32, @floatFromInt(self.fb_w)) / self.logical_w;
        sh.prepareFrame(self.dpi_scale, self.owns_shared);
        if (self.synced_epoch != sh.text_cache_epoch) {
            self.tree.invalidateTextCache();
            self.synced_epoch = sh.text_cache_epoch;
        }
        self.seen_reset_epoch = sh.atlas_reset_epoch;
        self.dt = dt;
        if (dt > 0.0) {
            const raw_ms = std.math.clamp(dt * 1000.0, 0.1, 250.0);
            self.frame_ms_avg = lerp(self.frame_ms_avg, raw_ms, 0.12);
        }
        self.elapsed_time += dt;
        self.blink_time += dt;
        self.has_active_anim = false;
        self.perf_overlay_active = false;
        self.top_chrome_h = 0.0;
        self.toasts.tick(dt);
        self.hot_key = 0;
        self.first_focusable_key = 0;
        self.last_focusable_key = 0;
        self.prev_focusable_key = 0;
        self.next_focusable_key = 0;
        self.prev_seen_focusable = 0;
        self.disabled_stack_depth = 0;
        self.focus_claimed_this_frame = false;
        self.ime_caret_valid = false;
        self.modal_active_prev_frame = self.modal_active_this_frame;
        self.modal_active_this_frame = false;
        self.modal_dismissed_this_frame = false;
        self.in_modal = false;
        self.popup_opened_this_frame = false;
        self.popup_dismissed_this_frame = false;
        self.in_menu_bar = false;
        self.menu_bar_key = 0;
        if (self.open_popup_key == 0) {
            self.open_menu_bar_key = 0;
            self.open_menu_bar_node = ui_tree.null_node;
        }
        self.popup_menu.active = false;
        self.tooltip_cmd.active = false;
        self.overlay_count = 0;

        self.clip_stack[0] = .{ .x = 0.0, .y = 0.0, .w = self.logical_w, .h = self.logical_h };
        self.clip_depth = 1;
        self.clip_overflow = 0;

        if (self.owns_shared) {
            self.input.pollNativeIme();
        }
        self.tree.beginFrame(.{ .x = 0.0, .y = 0.0, .w = self.logical_w, .h = self.logical_h });
        sh.renderer.beginFrame(self.fb_w, self.fb_h, self.logical_w, self.logical_h);
    }

    /// Runs layout -> auto-prune -> builds 2D draw batches -> draws overlays on top -> uploads GPU buffers.
    pub fn endFrame(self: *UiContext) void {
        if (self.input.mouse_pressed and !self.focus_claimed_this_frame and self.focused_key != 0) {
            self.focused_key = 0;
            self.has_active_anim = true;
        }

        // Tab / Shift+Tab focus cycling across active text inputs (skipped while IME is composing)
        if (self.input.tab_pressed and self.input.preedit_len == 0 and self.open_popup_key == 0 and self.first_focusable_key != 0) {
            const next_key = if (self.input.shift_down)
                (if (self.prev_focusable_key != 0) self.prev_focusable_key else self.last_focusable_key)
            else
                (if (self.next_focusable_key != 0) self.next_focusable_key else self.first_focusable_key);
            if (next_key != 0) {
                self.focused_key = next_key;
                self.tab_focused_key = next_key;
                self.blink_time = 0.0;
            }
        } else if (self.tab_focused_key != 0 and self.tab_focused_key != self.focused_key) {
            self.tab_focused_key = 0;
        }

        if (self.owns_shared) {
            platform.setImeActive(
                self.focused_key != 0 and self.ime_caret_valid,
                self.ime_caret_x,
                self.ime_caret_y,
                self.ime_caret_h,
            );
        }

        self.tree.layoutTreeWithMeasure(self, UiContext.measureWrappedTextHeight);
        self.tree.pruneStaleNodes();

        const atlas = self.fontAtlas();
        const rend = self.renderer2dPtr();

        ui_render.renderTree(
            &self.tree,
            &self.theme,
            atlas,
            rend,
            self.dpi_scale,
            self.elapsed_time,
            self.blink_time,
            self.input.preeditSlice(),
        );

        // Emit queued overlay texts, then modal backdrop/tree, then active popup/tooltip on top
        for (self.overlays[0..self.overlay_count]) |ov| {
            rend.pushText(atlas, ui_render.slotForStyle(ov.text_style), ov.x, ov.y, ov.buf[0..ov.len], ov.color.r, ov.color.g, ov.color.b, ov.color.a);
        }
        // Track transient enter timestamps for modal, popup, and tooltip motion poses
        if (self.modal_active_this_frame and !self.modal_active_prev_frame) {
            self.modal_open_time = self.elapsed_time;
        }
        if (self.open_popup_key != self.prev_popup_key) {
            if (self.open_popup_key != 0) {
                self.popup_open_time = self.elapsed_time;
            }
            self.prev_popup_key = self.open_popup_key;
        }
        if (self.tooltip_cmd.active and self.tooltip_cmd.len > 0) {
            const tip_hash = ui_tree.hashBytes(0xCBF29CE484222325, self.tooltip_cmd.slice());
            if (!self.tooltip_prev_active or tip_hash != self.tooltip_prev_hash) {
                self.tooltip_open_time = self.elapsed_time;
            }
            self.tooltip_prev_active = true;
            self.tooltip_prev_hash = tip_hash;
        } else {
            self.tooltip_prev_active = false;
            self.tooltip_prev_hash = 0;
        }

        if (self.tree.modal_root_idx != ui_tree.null_node) {
            const mnode = &self.tree.nodes[self.tree.modal_root_idx];
            const modal_pose = self.evalMotion(.{
                .role = .modal,
                .phase = .enter,
                .elapsed = @max(0.0, self.elapsed_time - self.modal_open_time),
                .size_w = mnode.rect.w,
                .size_h = mnode.rect.h,
            });
            ui_render.renderModalTree(
                &self.tree,
                &self.theme,
                atlas,
                rend,
                self.logical_w,
                self.logical_h,
                self.dpi_scale,
                self.elapsed_time,
                self.blink_time,
                self.input.preeditSlice(),
                modal_pose,
            );
        }
        if (self.popup_menu.active) {
            const popup_pose = self.evalMotion(.{
                .role = .popup,
                .phase = .enter,
                .elapsed = @max(0.0, self.elapsed_time - self.popup_open_time),
                .size_w = self.popup_menu.rect.w,
                .size_h = self.popup_menu.rect.h,
            });
            ui_render.renderPopupMenu(&self.popup_menu, &self.theme, atlas, rend, self.dpi_scale, popup_pose);
        } else {
            if (self.open_popup_key != 0 and !self.popup_opened_this_frame) {
                self.open_popup_key = 0;
                self.prev_popup_key = 0;
                self.open_menu_bar_key = 0;
                self.open_menu_bar_node = ui_tree.null_node;
                self.popup_rect = .{};
                self.popup_kb_idx = null;
            }
            if (self.tooltip_cmd.active) {
                const tooltip_pose = self.evalMotion(.{
                    .role = .tooltip,
                    .phase = .enter,
                    .elapsed = @max(0.0, self.elapsed_time - self.tooltip_open_time),
                });
                ui_render.renderTooltip(&self.tooltip_cmd, &self.theme, atlas, rend, self.logical_w, self.logical_h, self.dpi_scale, tooltip_pose);
            }
        }
        if (self.toasts.hasActive()) {
            const toast_anim = ui_render.renderToasts(&self.toasts, &self.theme, atlas, rend, self.logical_w, self.logical_h, self.dpi_scale, self.motion);
            if (toast_anim) self.has_active_anim = true;
        }
        if (self.perf_overlay_active) {
            ui_render.renderPerfOverlay(self.perfStats(), &self.theme, &self.strings, atlas, rend, self.logical_w, self.logical_h, self.top_chrome_h);
        }

        rend.upload(atlas);

        // Promote mid-frame atlas shelf resets to shared epoch so sibling surfaces also redraw
        if (atlas.was_reset_this_frame) {
            const sh = self.shared.?;
            sh.atlas_reset_epoch +%= 1;
            sh.text_cache_epoch +%= 1;
            atlas.was_reset_this_frame = false;
        }

        if (!self.input.mouse_down) {
            self.active_key = 0;
        }
        self.input.endFrame();
    }

    /// Submits batched 2D UI draw calls (call INSIDE sg.beginPass .. sg.endPass).
    pub fn render(self: *UiContext) void {
        self.renderer2dPtr().render(self.fontAtlasConst());
    }

    pub fn pushHitClip(self: *UiContext, rect: Rect) void {
        const current = self.currentHitClip();
        const clipped = current.intersect(rect);
        if (self.clip_depth < self.clip_stack.len) {
            self.clip_stack[self.clip_depth] = clipped;
            self.clip_depth += 1;
        } else {
            self.clip_overflow += 1;
        }
    }

    pub fn pushUnclippedHitClip(self: *UiContext, rect: Rect) void {
        if (self.clip_depth < self.clip_stack.len) {
            self.clip_stack[self.clip_depth] = rect;
            self.clip_depth += 1;
        } else {
            self.clip_overflow += 1;
        }
    }

    pub fn popHitClip(self: *UiContext) void {
        if (self.clip_overflow > 0) {
            self.clip_overflow -= 1;
            return;
        }
        if (self.clip_depth > 1) {
            self.clip_depth -= 1;
        }
    }

    pub fn currentHitClip(self: *const UiContext) Rect {
        if (self.clip_depth == 0) {
            return .{ .x = 0.0, .y = 0.0, .w = self.logical_w, .h = self.logical_h };
        }
        return self.clip_stack[self.clip_depth - 1];
    }

    pub fn isPointInsideOpenPopup(self: *const UiContext, x: f32, y: f32) bool {
        return self.open_popup_key != 0 and self.popup_rect.containsPoint(x, y);
    }

    pub fn isPointerCaptured(self: *const UiContext) bool {
        return self.active_key != 0 or self.hot_key != 0 or
            self.open_popup_key != 0 or self.popup_dismissed_this_frame or
            self.modal_active_this_frame or self.modal_dismissed_this_frame;
    }

    pub fn isKeyboardCaptured(self: *const UiContext) bool {
        return self.focused_key != 0 or self.open_popup_key != 0 or
            self.popup_dismissed_this_frame or
            self.modal_active_this_frame or self.modal_dismissed_this_frame;
    }

    pub fn hasPendingImeActivity() bool {
        return platform.hasPendingImeActivity();
    }

    /// Returns true if an atlas reset occurred since this surface's last frame, hover/active/toast animations are running, or Tab focus needs next-frame paint.
    pub fn needsRedraw(self: *const UiContext) bool {
        const atlas_reset = if (self.shared) |sh|
            (self.seen_reset_epoch != sh.atlas_reset_epoch or sh.font_atlas.was_reset_this_frame)
        else
            false;
        return atlas_reset or self.has_active_anim or self.toasts.hasActive() or self.tab_focused_key != 0;
    }

    pub fn beginDisabled(self: *UiContext, disabled: bool) void {
        if (self.disabled_stack_depth < self.disabled_stack.len) {
            self.disabled_stack[self.disabled_stack_depth] = disabled;
            self.disabled_stack_depth += 1;
            if (disabled) {
                self.tree.disabled_depth += 1;
            }
        }
    }

    pub fn endDisabled(self: *UiContext) void {
        if (self.disabled_stack_depth > 0) {
            self.disabled_stack_depth -= 1;
            if (self.disabled_stack[self.disabled_stack_depth] and self.tree.disabled_depth > 0) {
                self.tree.disabled_depth -= 1;
            }
        }
    }

    pub fn isDisabled(self: *const UiContext) bool {
        return self.tree.disabled_depth > 0;
    }

    pub fn registerFocusable(self: *UiContext, key: u64) void {
        if (key == 0) return;
        if (self.first_focusable_key == 0) {
            self.first_focusable_key = key;
        }
        if (key == self.focused_key) {
            self.prev_focusable_key = self.prev_seen_focusable;
        }
        if (self.focused_key != 0 and self.prev_seen_focusable == self.focused_key) {
            self.next_focusable_key = key;
        }
        self.prev_seen_focusable = key;
        self.last_focusable_key = key;
    }

    /// Keyboard Up/Down navigation helper for lists and tables.
    /// Returns `true` when `selected_idx.*` changed.
    pub fn handleListNav(self: *const UiContext, selected_idx: *usize, total_count: usize) bool {
        if (total_count == 0 or self.focused_key != 0 or self.open_popup_key != 0 or self.popup_dismissed_this_frame) {
            return false;
        }
        if ((self.modal_active_prev_frame or self.modal_active_this_frame) and !self.in_modal) {
            return false;
        }
        const cur = @min(selected_idx.*, total_count - 1);
        if (self.input.up_pressed and cur > 0) {
            selected_idx.* = cur - 1;
            return true;
        }
        if (self.input.down_pressed and cur + 1 < total_count) {
            selected_idx.* = cur + 1;
            return true;
        }
        return false;
    }

    /// Queues a bottom-right auto-dismissing toast notification.
    pub fn showToast(self: *UiContext, text: []const u8, tone: Tone, duration_sec: f32) void {
        self.toasts.push(text, tone, duration_sec);
    }

    pub fn stats(self: *const UiContext) FrameStats {
        return self.tree.prev_stats;
    }

    pub fn perfStats(self: *const UiContext) widgets.display.PerfStats {
        const st = self.tree.prev_stats;
        const ms = @max(0.1, self.frame_ms_avg);
        const rend = self.renderer2dConst();
        const atlas = self.fontAtlasConst();
        return .{
            .fps = 1000.0 / ms,
            .frame_ms = ms,
            .fb_w = self.fb_w,
            .fb_h = self.fb_h,
            .dpi_scale = self.dpi_scale,
            .active_nodes = st.active_nodes,
            .free_nodes = st.free_list_len,
            .quads = rend.prev_quad_count,
            .batches = rend.prev_batch_count,
            .text_cache_hit_pct = st.textCacheHitRate(),
            .atlas_glyphs = atlas.glyphCount(),
            .atlas_usage_pct = atlas.atlasUsagePercent(),
        };
    }

    pub fn fontBackendName() []const u8 {
        return font_atlas.backend_name;
    }

    pub fn handleEvent(self: *UiContext, ev: *const window.Event) void {
        self.input.handleEvent(ev);
    }

    pub fn handleSokolEvent(self: *UiContext, ev: *const sokol.app.Event, dpi_scale: f32) void {
        self.input.handleSokolEvent(ev, dpi_scale);
    }

    /// Queues overlay text to render on top of the UI tree during endFrame().
    pub fn drawOverlayText(self: *UiContext, text_style: TextStyle, px: f32, py: f32, text: []const u8, color: Color) void {
        if (self.overlay_count >= self.overlays.len or text.len == 0) return;
        var cmd = &self.overlays[self.overlay_count];
        const n = input.clampToUtf8Boundary(text, cmd.buf.len);
        @memcpy(cmd.buf[0..n], text[0..n]);
        cmd.text_style = text_style;
        cmd.x = px;
        cmd.y = py;
        cmd.color = color;
        cmd.len = @intCast(n);
        self.overlay_count += 1;
    }

    pub fn interactWithNode(self: *UiContext, idx: ui_tree.NodeIdx, custom_hit: ?Rect) Signal {
        if (idx == ui_tree.null_node) return .{};
        var node = &self.tree.nodes[idx];
        if (node.spec.disabled) {
            if (self.active_key == node.key) self.active_key = 0;
            node.hover_t = 0.0;
            node.active_t = 0.0;
            return .{};
        }

        const can_hit = node.hasLayoutFromPrevFrame(self.tree.frame_idx);
        const raw_hit = custom_hit orelse node.rect;
        const clipped_hit = raw_hit.intersect(self.currentHitClip());
        // When a popup is open, block all underlying widgets so clicking outside only dismisses the popup
        const blocked_by_popup = self.popup_dismissed_this_frame or
            (self.open_popup_key != 0 and self.open_popup_key != node.key);
        const blocked_by_modal = (self.modal_active_prev_frame or self.modal_active_this_frame or self.modal_dismissed_this_frame) and !self.in_modal;
        const hovered = can_hit and !blocked_by_popup and !blocked_by_modal and !clipped_hit.isEmpty() and
            clipped_hit.containsPoint(self.input.mouse_x, self.input.mouse_y);

        if (hovered and (self.active_key == 0 or self.active_key == node.key)) {
            self.hot_key = node.key;
        }
        if (hovered and self.input.mouse_pressed) {
            self.active_key = node.key;
        }

        const is_active = (self.active_key == node.key);
        const dragging = is_active and self.input.mouse_down;
        const clicked = is_active and self.input.mouse_released and hovered;

        const hover_role: motion_mod.MicroRole = if (node.spec.kind == .container and node.spec.clip_scroll)
            .scroll_thumb
        else
            .hover;
        const hover_target: f32 = if (hovered or dragging) 1.0 else 0.0;
        const active_target: f32 = if (dragging) 1.0 else 0.0;
        node.hover_t = self.approachMicro(hover_role, node.hover_t, hover_target);
        node.active_t = self.approachMicro(.press, node.active_t, active_target);

        return .{
            .hovered = hovered,
            .pressed = is_active and self.input.mouse_pressed,
            .released = is_active and self.input.mouse_released,
            .clicked = clicked,
            .dragging = dragging,
        };
    }

    // -------------------------------------------------------------------------
    // Widget Delegates (implementations live under src/widgets/)
    // -------------------------------------------------------------------------

    pub fn beginColumn(self: *UiContext, id: []const u8, opts: ContainerOpts) void {
        widgets.layout.beginColumn(self, id, opts);
    }
    pub fn beginRow(self: *UiContext, id: []const u8, opts: ContainerOpts) void {
        widgets.layout.beginRow(self, id, opts);
    }
    pub fn beginCard(self: *UiContext, id: []const u8, size_y: SizeSpec) void {
        widgets.layout.beginCard(self, id, size_y);
    }
    pub fn beginScrollArea(self: *UiContext, id: []const u8, opts: ContainerOpts) void {
        widgets.layout.beginScrollArea(self, id, opts);
    }
    pub fn endScrollArea(self: *UiContext) void {
        widgets.layout.endScrollArea(self);
    }
    pub fn beginVirtualList(self: *UiContext, id: []const u8, total_count: usize, row_h: f32, opts: ContainerOpts) widgets.layout.VirtualListRange {
        return widgets.layout.beginVirtualList(self, id, total_count, row_h, opts);
    }
    pub fn endVirtualList(self: *UiContext, range: widgets.layout.VirtualListRange) void {
        widgets.layout.endVirtualList(self, range);
    }
    pub fn beginModal(self: *UiContext, id: []const u8, title: []const u8, open: *bool, width: f32, height: f32) bool {
        return widgets.layout.beginModal(self, id, title, open, width, height);
    }
    pub fn endModal(self: *UiContext) void {
        widgets.layout.endModal(self);
    }
    pub fn endContainer(self: *UiContext) void {
        widgets.layout.endContainer(self);
    }
    pub fn verticalSplitter(self: *UiContext, id: []const u8, left_width: *f32, min_w: f32, max_w: f32) bool {
        return widgets.layout.verticalSplitter(self, id, left_width, min_w, max_w);
    }
    pub fn horizontalSplitter(self: *UiContext, id: []const u8, top_height: *f32, min_h: f32, max_h: f32) bool {
        return widgets.layout.horizontalSplitter(self, id, top_height, min_h, max_h);
    }
    pub fn spacer(self: *UiContext, id: []const u8, size_y: SizeSpec) void {
        widgets.layout.spacer(self, id, size_y);
    }
    pub fn separator(self: *UiContext, id: []const u8) void {
        widgets.layout.separator(self, id);
    }
    pub fn windowTitleBar(self: *UiContext, id: []const u8, title: []const u8) bool {
        return widgets.layout.windowTitleBar(self, id, title);
    }

    pub fn label(self: *UiContext, id_with_salt: []const u8, text: []const u8, text_style: TextStyle, muted: bool) void {
        widgets.display.label(self, id_with_salt, text, text_style, muted);
    }
    pub fn labelWithWeight(self: *UiContext, id_with_salt: []const u8, text: []const u8, text_style: TextStyle, weight: FontWeight, muted: bool) void {
        widgets.display.labelWithWeight(self, id_with_salt, text, text_style, weight, muted);
    }
    pub fn labelEllipsis(self: *UiContext, id_with_salt: []const u8, text: []const u8, text_style: TextStyle, muted: bool) void {
        widgets.display.labelEllipsis(self, id_with_salt, text, text_style, muted);
    }
    pub fn labelEllipsisWithWeight(self: *UiContext, id_with_salt: []const u8, text: []const u8, text_style: TextStyle, weight: FontWeight, muted: bool) void {
        widgets.display.labelEllipsisWithWeight(self, id_with_salt, text, text_style, weight, muted);
    }
    pub fn textWrapped(self: *UiContext, id_with_salt: []const u8, text: []const u8, text_style: TextStyle, muted: bool) void {
        widgets.display.textWrapped(self, id_with_salt, text, text_style, muted);
    }
    pub fn textWrappedWithWeight(self: *UiContext, id_with_salt: []const u8, text: []const u8, text_style: TextStyle, weight: FontWeight, muted: bool) void {
        widgets.display.textWrappedWithWeight(self, id_with_salt, text, text_style, weight, muted);
    }
    pub fn selectableRow(self: *UiContext, id_with_salt: []const u8, text: []const u8, selected: bool) widgets.display.RowResult {
        return widgets.display.selectableRow(self, id_with_salt, text, selected);
    }
    pub fn treeNode(self: *UiContext, label_with_salt: []const u8, depth: u16, expanded: ?*bool, selected: bool) widgets.display.TreeNodeResult {
        return widgets.display.treeNode(self, label_with_salt, depth, expanded, selected);
    }
    pub fn tableHeader(self: *UiContext, id: []const u8, cols: []const widgets.display.TableColumn, sort: ?*widgets.display.TableSort, right_gutter: f32) bool {
        return widgets.display.tableHeader(self, id, cols, sort, right_gutter);
    }
    pub fn tableRow(self: *UiContext, id: []const u8, cols: []const widgets.display.TableColumn, cells: []const []const u8, selected: bool) widgets.display.RowResult {
        return widgets.display.tableRow(self, id, cols, cells, selected);
    }
    pub fn section(self: *UiContext, title: []const u8) void {
        widgets.display.section(self, title);
    }
    pub fn metricRow(self: *UiContext, label_text: []const u8, value_text: []const u8) void {
        widgets.display.metricRow(self, label_text, value_text);
    }
    pub fn progressBar(self: *UiContext, id: []const u8, fraction: f32) void {
        widgets.display.progressBar(self, id, fraction);
    }
    pub fn spinner(self: *UiContext, id: []const u8, size_px: f32) void {
        widgets.display.spinner(self, id, size_px);
    }
    pub fn badge(self: *UiContext, id_with_salt: []const u8, text: []const u8, tone: Tone) void {
        widgets.display.badge(self, id_with_salt, text, tone);
    }
    pub fn banner(self: *UiContext, id_with_salt: []const u8, text: []const u8, tone: Tone) void {
        widgets.display.banner(self, id_with_salt, text, tone);
    }
    pub fn dismissibleBanner(self: *UiContext, id_with_salt: []const u8, text: []const u8, tone: Tone) bool {
        return widgets.display.dismissibleBanner(self, id_with_salt, text, tone);
    }
    pub fn navItem(self: *UiContext, label_with_salt: []const u8, active: bool) bool {
        return widgets.display.navItem(self, label_with_salt, active);
    }
    pub fn navItemWithBadge(self: *UiContext, label_with_salt: []const u8, badge_text: []const u8, active: bool) bool {
        return widgets.display.navItemWithBadge(self, label_with_salt, badge_text, active);
    }
    pub fn navItemWithIcon(self: *UiContext, label_with_salt: []const u8, icon: ui_tree.NavIcon, badge_text: []const u8, active: bool) bool {
        return widgets.display.navItemWithIcon(self, label_with_salt, icon, badge_text, active);
    }
    pub fn image(self: *UiContext, id: []const u8, view: sg.View, sampler: sg.Sampler, size_x: SizeSpec, size_y: SizeSpec, bordered: bool) void {
        widgets.display.image(self, id, view, sampler, size_x, size_y, bordered);
    }
    pub fn tooltip(self: *UiContext, text: []const u8) void {
        widgets.display.tooltip(self, text);
    }
    pub fn perfPanel(self: *UiContext, id: []const u8) void {
        widgets.display.perfPanel(self, id);
    }
    pub fn perfOverlay(self: *UiContext, visible: bool) void {
        widgets.display.perfOverlay(self, visible);
    }

    pub fn button(self: *UiContext, label_with_salt: []const u8, selected: bool) bool {
        return widgets.controls.button(self, label_with_salt, selected);
    }
    pub fn toggle(self: *UiContext, label_with_salt: []const u8, value: *bool) bool {
        return widgets.controls.toggle(self, label_with_salt, value);
    }
    pub fn checkbox(self: *UiContext, label_with_salt: []const u8, checked: *bool) bool {
        return widgets.controls.checkbox(self, label_with_salt, checked);
    }
    pub fn radio(self: *UiContext, label_with_salt: []const u8, selected: bool) bool {
        return widgets.controls.radio(self, label_with_salt, selected);
    }
    pub fn tabs(self: *UiContext, id: []const u8, labels: []const []const u8, active_idx: *usize) bool {
        return widgets.controls.tabs(self, id, labels, active_idx);
    }
    pub fn segmented(self: *UiContext, id: []const u8, labels: []const []const u8, active_idx: *usize) bool {
        return widgets.controls.segmented(self, id, labels, active_idx);
    }
    pub fn collapsibleHeader(self: *UiContext, label_with_salt: []const u8, expanded: *bool) bool {
        return widgets.controls.collapsibleHeader(self, label_with_salt, expanded);
    }
    pub fn stepperInt(self: *UiContext, label_with_salt: []const u8, value: *i32, min_val: i32, max_val: i32, step: i32) bool {
        return widgets.controls.stepperInt(self, label_with_salt, value, min_val, max_val, step);
    }
    pub fn slider(self: *UiContext, label_with_salt: []const u8, value: *f32, min_val: f32, max_val: f32) bool {
        return widgets.controls.slider(self, label_with_salt, value, min_val, max_val);
    }
    pub fn sliderInt(self: *UiContext, label_with_salt: []const u8, value: *i32, min_val: i32, max_val: i32) bool {
        return widgets.controls.sliderInt(self, label_with_salt, value, min_val, max_val);
    }
    pub fn select(self: *UiContext, label_with_salt: []const u8, items: []const []const u8, active_idx: *usize) bool {
        return widgets.select.select(self, label_with_salt, items, active_idx);
    }
    pub fn contextMenu(self: *UiContext, id: []const u8, items: []const widgets.select.MenuItem) ?usize {
        return widgets.select.contextMenu(self, id, items);
    }
    pub fn beginMenuBar(self: *UiContext, id: []const u8) void {
        widgets.select.beginMenuBar(self, id);
    }
    pub fn endMenuBar(self: *UiContext) void {
        widgets.select.endMenuBar(self);
    }
    pub fn beginMenu(self: *UiContext, label_with_salt: []const u8, items: []const widgets.select.MenuItem) ?usize {
        return widgets.select.beginMenu(self, label_with_salt, items);
    }
    pub fn menuButton(self: *UiContext, label_with_salt: []const u8, items: []const widgets.select.MenuItem) ?usize {
        return widgets.select.menuButton(self, label_with_salt, items);
    }
    pub fn textInput(self: *UiContext, label_with_salt: []const u8, buf: []u8, len: *usize) bool {
        return widgets.text_input.textInput(self, label_with_salt, buf, len);
    }
    pub fn textInputWithPlaceholder(self: *UiContext, label_with_salt: []const u8, placeholder: []const u8, buf: []u8, len: *usize) bool {
        return widgets.text_input.textInputWithPlaceholder(self, label_with_salt, placeholder, buf, len);
    }
    pub fn searchInput(self: *UiContext, id_with_salt: []const u8, placeholder: []const u8, buf: []u8, len: *usize) bool {
        return widgets.text_input.searchInput(self, id_with_salt, placeholder, buf, len);
    }
};

test "Rect.containsPoint checks inclusive bounds" {
    const r = Rect{ .x = 10, .y = 20, .w = 100, .h = 40 };
    try std.testing.expect(r.containsPoint(10, 20));
    try std.testing.expect(r.containsPoint(110, 60));
    try std.testing.expect(r.containsPoint(50, 35));
    try std.testing.expect(!r.containsPoint(9.9, 30));
    try std.testing.expect(!r.containsPoint(110.1, 30));
}

test "SharedUiResources serves multiple SurfaceContexts with independent capacities and epoch sync" {
    var shared: SharedUiResources = .{};
    try std.testing.expect(shared.setupCpuOnly(1.0));
    defer shared.shutdown();

    var titlebar = try SurfaceContext.initShared(&shared, std.testing.allocator, 32);
    defer titlebar.deinitSurface();
    var taskbar = try SurfaceContext.initShared(&shared, std.testing.allocator, 128);
    defer taskbar.deinitSurface();

    try std.testing.expectEqual(@as(usize, 32), titlebar.tree.capacity());
    try std.testing.expectEqual(@as(usize, 128), taskbar.tree.capacity());
    try std.testing.expect(titlebar.fontAtlas() == taskbar.fontAtlas());
    try std.testing.expect(titlebar.renderer2dPtr() == taskbar.renderer2dPtr());

    // Render frame on titlebar
    titlebar.beginFrame(400, 28, 400.0, 28.0, 1.0 / 60.0);
    titlebar.label("tb_title", "Window Title", .body, false);
    titlebar.endFrame();
    try std.testing.expect(shared.renderer.vertexSlice().len > 0);
    try std.testing.expect(shared.renderer.batchSlice().len > 0);

    // Dirty atlas rows are consumable by external GLES3 backend
    const dirty = shared.font_atlas.takeDirtyRows();
    try std.testing.expect(dirty != null);
    try std.testing.expect(shared.font_atlas.takeDirtyRows() == null);

    // Changing shared theme & locale propagates to sibling surface and bumps its text_cache_epoch
    const prev_epoch = taskbar.tree.text_cache_epoch;
    shared.setThemeMode(.light);
    try std.testing.expect(shared.setLocale("ja"));

    taskbar.beginFrame(1920, 40, 1920.0, 40.0, 1.0 / 60.0);
    try std.testing.expectEqual(ThemeMode.light, taskbar.theme_mode);
    try std.testing.expect(taskbar.tree.text_cache_epoch != prev_epoch);
    taskbar.label("task_1", "Terminal", .body, false);
    taskbar.endFrame();

    // Mixed-DPI multi-surface: 2.0x surface raises shared max_dpi_scale (no double-bump in endFrame);
    // subsequent 1.0x surface must NOT thrash/reset atlas.
    const epoch_before_2x = shared.atlas_reset_epoch;
    titlebar.beginFrame(800, 56, 400.0, 28.0, 1.0 / 60.0); // 2.0x
    titlebar.endFrame();
    try std.testing.expectApproxEqAbs(@as(f32, 2.0), shared.max_dpi_scale, 1e-4);
    try std.testing.expectEqual(epoch_before_2x + 1, shared.atlas_reset_epoch);
    try std.testing.expect(!titlebar.needsRedraw());
    const epoch_at_2x = shared.atlas_reset_epoch;

    taskbar.beginFrame(1920, 40, 1920.0, 40.0, 1.0 / 60.0); // 1.0x
    taskbar.endFrame();
    try std.testing.expectEqual(epoch_at_2x, shared.atlas_reset_epoch);
    try std.testing.expectApproxEqAbs(@as(f32, 2.0), shared.font_atlas.dpi_scale, 1e-4);
}

test {
    _ = style;
    _ = input;
    _ = font_atlas;
    _ = ui_tree;
}
