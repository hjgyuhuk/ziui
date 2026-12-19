const std = @import("std");
const ziui = @import("ziui");
const win = ziui.window;
const sg = ziui.sokol.gfx;
const slog = ziui.sokol.log;

const canvas = @import("canvas.zig");

const PendingDialog = enum {
    none,
    open_file,
    save_file,
};

const Lang = enum {
    en,
    zh_cn,
    ja,

    fn localeTag(self: Lang) []const u8 {
        return switch (self) {
            .en => "en",
            .zh_cn => "zh-CN",
            .ja => "ja",
        };
    }

    fn uiStrings(self: Lang) ziui.UiStrings {
        return switch (self) {
            .en => .{},
            .zh_cn => .{
                .text_input_placeholder = "请输入文本...",
                .search_placeholder = "搜索...",
                .perf_fps_frame = "帧率 / 耗时",
                .perf_framebuffer = "帧缓冲",
                .perf_nodes = "节点 (活跃/空闲)",
                .perf_quads_batches = "图元 / 批次",
                .perf_text_cache = "文本缓存命中",
                .perf_atlas_glyphs = "字形图集",
                .hud_fps = "帧率",
                .hud_nodes = "节点",
                .hud_draw = "绘制",
                .hud_cache = "缓存",
                .hud_atlas = "图集",
            },
            .ja => .{
                .text_input_placeholder = "ここに入力...",
                .search_placeholder = "検索...",
                .perf_fps_frame = "FPS / フレーム",
                .perf_framebuffer = "フレームバッファ",
                .perf_nodes = "ノード (稼働/空き)",
                .perf_quads_batches = "クワッド / バッチ",
                .perf_text_cache = "テキストキャッシュ",
                .perf_atlas_glyphs = "アトラスグリフ",
                .hud_fps = "FPS",
                .hud_nodes = "ノード",
                .hud_draw = "描画",
                .hud_cache = "キャッシュ",
                .hud_atlas = "アトラス",
            },
        };
    }
};

const TextKey = enum {
    menu_file,
    menu_edit,
    menu_view,
    menu_lang,
    nav_scene,
    nav_widgets,
    nav_list,
    footer_hint,
};

fn tr(lang: Lang, key: TextKey) []const u8 {
    return switch (lang) {
        .en => switch (key) {
            .menu_file => "File##mb_file",
            .menu_edit => "Edit##mb_edit",
            .menu_view => "View##mb_view",
            .menu_lang => "Language##mb_lang",
            .nav_scene => "Scene & 3D Stress##nav_scene",
            .nav_widgets => "Widgets##nav_widgets",
            .nav_list => "Tree & Virtual Table##nav_list",
            .footer_hint => "[Space] Pause  [R] Reset",
        },
        .zh_cn => switch (key) {
            .menu_file => "文件##mb_file",
            .menu_edit => "编辑##mb_edit",
            .menu_view => "视图##mb_view",
            .menu_lang => "语言##mb_lang",
            .nav_scene => "场景与 3D 压测##nav_scene",
            .nav_widgets => "组件展示##nav_widgets",
            .nav_list => "树形与虚拟表格##nav_list",
            .footer_hint => "[Space] 暂停  [R] 重置  (直/骨/海)",
        },
        .ja => switch (key) {
            .menu_file => "ファイル##mb_file",
            .menu_edit => "編集##mb_edit",
            .menu_view => "表示##mb_view",
            .menu_lang => "言語##mb_lang",
            .nav_scene => "シーン・3D負荷##nav_scene",
            .nav_widgets => "ウィジェット##nav_widgets",
            .nav_list => "ツリー・仮想表##nav_list",
            .footer_hint => "[Space] 一時停止  [R] リセット  (直/骨/海)",
        },
    };
}

const wp_slow_cfg: ziui.motion.WpConfig = .{ .speed_scale = 0.25 };

fn applyLanguage(lang: Lang) void {
    app_state.lang = lang;
    app_state.ui_ctx.strings = lang.uiStrings();
    app_state.ui_ctx.setLocale(lang.localeTag());
}

const AppState = struct {
    pass_action: sg.PassAction = .{},
    ui_ctx: ziui.Context = .{},
    scene: canvas.SceneRenderer = .{},
    params: canvas.SceneParams = .{},

    shell: ziui.NavShell = .{
        .id = "demo_shell",
        .pane_width = 300.0,
        .collapsed_width = 56.0, // 12px pad + 32px hamburger + 12px pad
        .min_pane_width = 220.0,
        .max_pane_width = 520.0,
        .min_content_width = 160.0,
        .pane_padding = 12.0,
        .pane_gap = 10.0,
        .content_padding = 0.0,
        .content_gap = 0.0,
    },
    lang: Lang = .en,
    shape_idx: usize = 3,
    effect_idx: usize = 0,
    scene_stats: canvas.SceneStats = .{},
    show_tree_stats: bool = true,
    dragging_orbit: bool = false,
    rng_state: u64 = 0x5EED_CAFE_1234_5678,

    // Widget showcase state
    title_buf: [48]u8 = undefined,
    title_len: usize = 0,
    note_buf: [48]u8 = undefined,
    note_len: usize = 0,
    lock_form: bool = false,
    check_vsync: bool = true,
    check_aa: bool = true,
    check_debug: bool = false,
    radio_quality: usize = 1,
    step_subdiv: i32 = 4,
    seg_mode: usize = 0,
    preset_idx: usize = 1,
    show_banner: bool = true,
    pending_dialog: PendingDialog = .none,

    // Virtual list, tree, table, splitter, context menu & modal showcase state
    search_buf: [48]u8 = undefined,
    search_len: usize = 0,
    list_selected: usize = 2,
    list_action_buf: [64]u8 = undefined,
    list_action_len: usize = 0,
    show_modal: bool = false,
    tree_panel_h: f32 = 132.0,
    tree_root_open: bool = true,
    tree_src_open: bool = true,
    tree_selected: usize = 1,
    table_sort: ziui.TableSort = .{ .column = 0, .ascending = true },
};

var app_state: AppState = .{};

fn initDefaultTitle() void {
    const default_title = "ziui Showcase";
    @memcpy(app_state.title_buf[0..default_title.len], default_title);
    app_state.title_len = default_title.len;
    const default_note = "Press Tab to cycle focus";
    @memcpy(app_state.note_buf[0..default_note.len], default_note);
    app_state.note_len = default_note.len;
    setListAction("Right-click or double-click a row");
}

fn setListAction(msg: []const u8) void {
    const n = @min(msg.len, app_state.list_action_buf.len);
    @memcpy(app_state.list_action_buf[0..n], msg[0..n]);
    app_state.list_action_len = n;
}

fn nextRandomFloat(state: *u64) f32 {
    var x = state.*;
    x ^= x >> 12;
    x ^= x << 25;
    x ^= x >> 27;
    state.* = x;
    const val = (x *% 2685821657736338717) >> 40;
    return @as(f32, @floatFromInt(val)) / @as(f32, @floatFromInt(@as(u64, 1) << 24));
}

fn init() void {
    sg.setup(.{
        .environment = win.environment(),
        .logger = .{ .func = slog.func },
    });

    app_state.pass_action.colors[0] = .{
        .load_action = .CLEAR,
        .clear_value = .{ .r = 0.055, .g = 0.067, .b = 0.086, .a = 1.0 },
    };

    initDefaultTitle();
    app_state.ui_ctx.setupResources(win.dpiScale());
    app_state.scene.setupPipelines();
}

fn frame() void {
    if (ziui.isFileDialogOpen()) return;

    const dpi = @max(1.0, win.dpiScale());
    const fb_w = win.width();
    const fb_h = win.height();
    const logical_w = win.widthf() / dpi;
    const logical_h = win.heightf() / dpi;
    const dt: f32 = @floatCast(std.math.clamp(win.frameDuration(), 0.0, 0.1));

    if (app_state.params.animate and !app_state.dragging_orbit) {
        app_state.params.yaw += dt * app_state.params.spin_speed;
        app_state.params.phase += dt * app_state.params.spin_speed;
    }

    const csd_h: f32 = if (win.usesClientSideDecoration()) ziui.widgets.layout.csd_titlebar_height else 0.0;
    const menu_bar_h: f32 = 28.0;
    const top_bar_h: f32 = csd_h + menu_bar_h;

    const bg = app_state.ui_ctx.theme.canvas_bg;
    app_state.pass_action.colors[0].clear_value = .{ .r = bg.r, .g = bg.g, .b = bg.b, .a = 1.0 };
    app_state.ui_ctx.theme.accent = ziui.Color.fromHsv(app_state.params.accent_hue, 0.72, 0.90);
    app_state.ui_ctx.theme.accent_hover = ziui.Color.fromHsv(app_state.params.accent_hue, 0.62, 0.98);

    // 1) Build & upload ziui retained-cache tree via NavShell skeleton
    app_state.ui_ctx.beginFrame(fb_w, fb_h, logical_w, logical_h, dt);
    app_state.shell.begin(&app_state.ui_ctx);
    _ = app_state.ui_ctx.windowTitleBar("csd_titlebar", "ziui Demo");
    buildMenuBar(&app_state.ui_ctx);

    app_state.shell.beginBody(&app_state.ui_ctx);
    if (app_state.shell.beginPane(&app_state.ui_ctx)) {
        buildSidebarContent(&app_state.ui_ctx);
        app_state.shell.endPane(&app_state.ui_ctx);
    }
    if (app_state.shell.active_tab == 1) {
        app_state.shell.beginContent(&app_state.ui_ctx);
        buildWidgetsWorkspace(&app_state.ui_ctx);
        app_state.shell.endContent(&app_state.ui_ctx);
    } else if (app_state.shell.active_tab == 2) {
        app_state.shell.beginContent(&app_state.ui_ctx);
        buildListWorkspace(&app_state.ui_ctx);
        app_state.shell.endContent(&app_state.ui_ctx);
    }
    app_state.shell.endBody(&app_state.ui_ctx);
    app_state.shell.end(&app_state.ui_ctx);
    buildConfirmModal(&app_state.ui_ctx);

    const left_offset = app_state.shell.paneOuterWidth();
    const canvas_rect = ziui.Rect{
        .x = left_offset,
        .y = top_bar_h,
        .w = @max(0.0, logical_w - left_offset),
        .h = @max(0.0, logical_h - top_bar_h),
    };

    if (app_state.shell.active_tab == 0) {
        if (app_state.ui_ctx.input.mouse_pressed and
            !app_state.ui_ctx.isPointerCaptured() and
            canvas_rect.containsPoint(app_state.ui_ctx.input.mouse_x, app_state.ui_ctx.input.mouse_y))
        {
            app_state.dragging_orbit = true;
        }
        if (!app_state.ui_ctx.input.mouse_down) {
            app_state.dragging_orbit = false;
        }
        if (app_state.dragging_orbit) {
            app_state.params.yaw += app_state.ui_ctx.input.mouseDeltaX() * 0.01;
            app_state.params.pitch = std.math.clamp(
                app_state.params.pitch + app_state.ui_ctx.input.mouseDeltaY() * 0.01,
                -1.35,
                1.35,
            );
        }
        renderCanvasOverlay(&app_state.ui_ctx, canvas_rect);
    } else {
        app_state.dragging_orbit = false;
    }

    app_state.ui_ctx.perfOverlay(app_state.check_debug);
    app_state.ui_ctx.endFrame();

    // 2) Submit sokol-gfx pass (GPU-instanced 3D scene on Scene tab + batched 2D UI)
    const vp_x: i32 = @intFromFloat(@round(canvas_rect.x * dpi));
    const vp_y: i32 = @intFromFloat(@round(canvas_rect.y * dpi));
    const vp_w: i32 = @max(0, fb_w - vp_x);
    const vp_h: i32 = @max(0, fb_h - vp_y);
    sg.beginPass(.{
        .action = app_state.pass_action,
        .swapchain = win.swapchain(),
    });
    if (app_state.shell.active_tab == 0) {
        app_state.scene_stats = app_state.scene.render(vp_x, vp_y, vp_w, vp_h, app_state.params);
    }
    app_state.ui_ctx.render();
    sg.endPass();
    sg.commit();

    processPendingDialog();
}

fn writeSnapshotFile(path: []const u8) bool {
    var path_z: [513]u8 = undefined;
    if (path.len == 0 or path.len >= path_z.len) return false;
    @memcpy(path_z[0..path.len], path);
    path_z[path.len] = 0;

    const fp = std.c.fopen(@ptrCast(&path_z), "wb") orelse return false;
    defer _ = std.c.fclose(fp);

    const perf = app_state.ui_ctx.perfStats();
    var content_buf: [512]u8 = undefined;
    const content = std.mem.print(
        &content_buf,
        \\ziui Demo Snapshot
        \\title={s}
        \\theme={s}
        \\effect={s}
        \\shape={s}
        \\object_count={d:.0}
        \\spin_speed={d:.2}
        \\scale={d:.2}
        \\accent_hue={d:.1}
        \\fps={d:.1}
        \\frame_ms={d:.2}
        \\active_nodes={d}
        \\quads={d}
        \\batches={d}
        \\
    ,
        .{
            app_state.title_buf[0..app_state.title_len],
            @tagName(app_state.ui_ctx.theme_mode),
            @tagName(app_state.params.effect),
            @tagName(app_state.params.shape),
            app_state.params.object_count,
            app_state.params.spin_speed,
            app_state.params.scale,
            app_state.params.accent_hue,
            perf.fps,
            perf.frame_ms,
            perf.active_nodes,
            perf.quads,
            perf.batches,
        },
    ) catch return false;

    return std.c.fwrite(content.ptr, 1, content.len, fp) == content.len;
}

fn processPendingDialog() void {
    const pending = app_state.pending_dialog;
    if (pending == .none) return;
    app_state.pending_dialog = .none;

    var path_buf: [512]u8 = undefined;
    var toast_buf: [96]u8 = undefined;
    switch (pending) {
        .none => {},
        .open_file => {
            if (ziui.openFileDialog(&path_buf, .{
                .title = "Open File",
                .filters = &.{.{ .name = "Source & Images", .extensions = "zig,png,jpg,txt" }},
            })) |path| {
                const name = std.Io.Dir.path.basename(path);
                const msg = ziui.formatLabel(&toast_buf, "Opened: {s}", .{name}, "File selected");
                app_state.ui_ctx.showToast(msg, .success, 2.8);
            }
        },
        .save_file => {
            if (ziui.saveFileDialog(&path_buf, .{
                .title = "Save Snapshot",
                .default_name = "ziui_snapshot.txt",
                .filters = &.{.{ .name = "Text", .extensions = "txt" }},
            })) |path| {
                const name = std.Io.Dir.path.basename(path);
                if (writeSnapshotFile(path)) {
                    const msg = ziui.formatLabel(&toast_buf, "Saved: {s}", .{name}, "Snapshot saved");
                    app_state.ui_ctx.showToast(msg, .success, 2.8);
                } else {
                    const msg = ziui.formatLabel(&toast_buf, "Failed to save: {s}", .{name}, "Save failed");
                    app_state.ui_ctx.showToast(msg, .danger, 3.0);
                }
            }
        },
    }
    app_state.ui_ctx.input.mouse_down = false;
    app_state.dragging_orbit = false;
}

fn buildMenuBar(ctx: *ziui.Context) void {
    ctx.beginMenuBar("top_menubar");
    const file_items = [_]ziui.MenuItem{
        .{ .label = "Open File...", .shortcut = "Cmd+O" },
        .{ .label = "Save Snapshot...", .shortcut = "Cmd+S" },
        .{ .separator = true },
        .{ .label = "Quit", .shortcut = "Esc" },
    };
    if (ctx.beginMenu(tr(app_state.lang, .menu_file), &file_items)) |picked| {
        switch (picked) {
            0 => app_state.pending_dialog = .open_file,
            1 => app_state.pending_dialog = .save_file,
            3 => win.requestQuit(),
            else => {},
        }
    }

    const edit_items = [_]ziui.MenuItem{
        .{ .label = "Reset Scene", .shortcut = "R" },
        .{ .label = "Toggle Animation", .shortcut = "Space" },
        .{ .separator = true },
        .{ .label = "Toggle Form Lock" },
    };
    if (ctx.beginMenu(tr(app_state.lang, .menu_edit), &edit_items)) |picked| {
        switch (picked) {
            0 => {
                app_state.params = .{};
                app_state.shape_idx = 3;
                app_state.effect_idx = 0;
                ctx.showToast("Scene reset", .neutral, 2.0);
            },
            1 => app_state.params.animate = !app_state.params.animate,
            3 => app_state.lock_form = !app_state.lock_form,
            else => {},
        }
    }

    const view_items = [_]ziui.MenuItem{
        .{ .label = "Toggle Sidebar" },
        .{ .label = "Toggle Dark/Light Theme" },
        .{ .label = "Toggle Perf HUD" },
        .{ .separator = true },
        .{ .label = "Scene Tab" },
        .{ .label = "Widgets Tab" },
        .{ .label = "List Tab" },
    };
    if (ctx.beginMenu(tr(app_state.lang, .menu_view), &view_items)) |picked| {
        switch (picked) {
            0 => app_state.shell.togglePane(),
            1 => _ = ctx.toggleThemeMode(),
            2 => app_state.check_debug = !app_state.check_debug,
            4 => {
                app_state.shell.setPaneOpen(true);
                app_state.shell.setActiveTab(0, ctx);
            },
            5 => {
                app_state.shell.setPaneOpen(true);
                app_state.shell.setActiveTab(1, ctx);
            },
            6 => {
                app_state.shell.setPaneOpen(true);
                app_state.shell.setActiveTab(2, ctx);
            },
            else => {},
        }
    }

    const lang_items = [_]ziui.MenuItem{
        .{ .label = "English (en)" },
        .{ .label = "简体中文 (zh-CN)" },
        .{ .label = "日本語 (ja)" },
    };
    if (ctx.beginMenu(tr(app_state.lang, .menu_lang), &lang_items)) |picked| {
        switch (picked) {
            0 => applyLanguage(.en),
            1 => applyLanguage(.zh_cn),
            2 => applyLanguage(.ja),
            else => {},
        }
    }

    const motion_items = [_]ziui.MenuItem{
        .{ .label = "Basic (1.0x)" },
        .{ .label = "WP / Metro (1.0x)" },
        .{ .label = "WP / Metro (0.25x Slow)" },
        .{ .separator = true },
        .{ .label = "None (Reduced Motion)" },
    };
    if (ctx.beginMenu("Motion##mb_motion", &motion_items)) |picked| {
        switch (picked) {
            0 => {
                ctx.motion = ziui.motion.basic;
                ctx.showToast("Motion: Basic (1.0x)", .neutral, 2.0);
            },
            1 => {
                ctx.motion = ziui.motion.wp;
                ctx.showToast("Motion: WP / Metro (1.0x)", .accent, 2.0);
            },
            2 => {
                ctx.motion = wp_slow_cfg.engine();
                ctx.showToast("Motion: WP / Metro (0.25x Slow-Mo)", .warning, 2.5);
            },
            4 => {
                ctx.motion = ziui.motion.none;
                ctx.showToast("Motion: None (Reduced Motion)", .neutral, 2.0);
            },
            else => {},
        }
    }
    ctx.endMenuBar();
}

fn hamburgerButton(ctx: *ziui.Context) bool {
    const idx = ctx.tree.acquireNode("sidebar_toggle", .{
        .kind = .hamburger,
        .size_x = .{ .pixels = 32.0 },
        .size_y = .{ .pixels = 32.0 },
    });
    const clicked = ctx.interactWithNode(idx, null).clicked;
    ctx.tooltip(if (app_state.shell.pane_open) "Collapse Sidebar" else "Expand Sidebar");
    return clicked;
}

fn buildSidebarContent(ctx: *ziui.Context) void {
    if (!app_state.shell.isPaneExpanded()) {
        if (hamburgerButton(ctx)) {
            app_state.shell.togglePane();
        }
        return;
    }

    ctx.beginRow("header_row", .{ .size_y = .{ .pixels = 32.0 }, .gap = 8.0 });
    if (hamburgerButton(ctx)) {
        app_state.shell.togglePane();
    }
    const hdr_idx = ctx.tree.acquireNode("header", .{
        .kind = .label,
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = 32.0 },
        .text_style = .title,
        .ellipsis = true,
    });
    ctx.tree.syncTextCache(hdr_idx, app_state.title_buf[0..app_state.title_len], .title, ctx, ziui.Context.measureStyleText);
    ctx.endContainer();

    // Sidebar navigation (switching sections automatically prunes inactive subtree & triggers .panel motion)
    ctx.beginColumn("sidebar_nav", .{ .size_x = .{ .grow = 1.0 }, .size_y = .fit, .gap = 4.0 });
    if (ctx.navItemWithIcon(tr(app_state.lang, .nav_scene), .cube, "", app_state.shell.active_tab == 0)) app_state.shell.setActiveTab(0, ctx);
    if (ctx.navItemWithIcon(tr(app_state.lang, .nav_widgets), .grid, "New", app_state.shell.active_tab == 1)) app_state.shell.setActiveTab(1, ctx);
    if (ctx.navItemWithIcon(tr(app_state.lang, .nav_list), .list, "10K", app_state.shell.active_tab == 2)) app_state.shell.setActiveTab(2, ctx);
    ctx.endContainer();
    ctx.separator("nav_sep");

    if (app_state.shell.active_tab == 0) {
        ctx.beginScrollArea("sidebar_scroll", .{
            .size_x = .{ .grow = 1.0 },
            .size_y = .{ .grow = 1.0 },
            .gap = 8.0,
        });
        buildSceneTab(ctx);
        ctx.endScrollArea();
    } else {
        ctx.spacer("sidebar_flex", .{ .grow = 1.0 });
    }

    ctx.label("footer_hint", tr(app_state.lang, .footer_hint), .caption, true);
}

fn buildConfirmModal(ctx: *ziui.Context) void {
    // Centered modal dialog (rendered above main UI & canvas)
    if (ctx.beginModal("confirm_modal", "Confirm Action", &app_state.show_modal, 340.0, 184.0)) {
        var msg_buf: [192]u8 = undefined;
        const msg = ziui.formatLabel(
            &msg_buf,
            "Apply action to item #{d}? This modal locks background controls and closes with Esc. 支持中文自动折行显示。",
            .{app_state.list_selected + 1},
            "Confirm action?",
        );
        ctx.textWrapped("modal_desc", msg, .body, false);
        ctx.spacer("modal_flex", .{ .grow = 1.0 });
        ctx.beginRow("modal_actions", .{ .size_y = .{ .pixels = 28.0 }, .gap = 8.0 });
        if (ctx.button("Cancel##modal_cancel", false)) {
            app_state.show_modal = false;
            setListAction("Modal cancelled");
        }
        if (ctx.button("Confirm##modal_confirm", true)) {
            app_state.show_modal = false;
            var act_buf: [64]u8 = undefined;
            const done_msg = ziui.formatLabel(&act_buf, "Confirmed item #{d}", .{app_state.list_selected + 1}, "Confirmed");
            setListAction(done_msg);
            ctx.showToast(done_msg, .success, 2.5);
        }
        ctx.endContainer();
        ctx.endModal();
    }
}

fn buildSceneTab(ctx: *ziui.Context) void {
    // Collapsible runtime & retained-tree telemetry (built-in perfPanel widget)
    _ = ctx.collapsibleHeader("Runtime & Cache", &app_state.show_tree_stats);
    if (app_state.show_tree_stats) {
        ctx.perfPanel("runtime_card");
    }

    ctx.section("3D EFFECT & STRESS TEST");
    const effect_labels = [_][]const u8{ "Orbit", "Wave", "Vortex", "Torus" };
    if (ctx.segmented("effect_seg", &effect_labels, &app_state.effect_idx)) {
        const effects = [_]canvas.EffectMode{ .orbit, .wave, .vortex, .torus };
        app_state.params.effect = effects[app_state.effect_idx];
    }

    const shapes_labels = [_][]const u8{ "Cube", "Octa", "Pyra", "Mix" };
    if (ctx.segmented("shape_seg", &shapes_labels, &app_state.shape_idx)) {
        const shapes = [_]canvas.ShapeKind{ .cube, .octahedron, .pyramid, .mixed };
        app_state.params.shape = shapes[app_state.shape_idx];
    }

    _ = ctx.slider("Object Count", &app_state.params.object_count, 1.0, 500_000.0);

    ctx.beginRow("count_presets", .{ .size_y = .{ .pixels = 24.0 }, .gap = 6.0 });
    if (ctx.button("1K##c1k", app_state.params.object_count == 1000.0)) app_state.params.object_count = 1000.0;
    if (ctx.button("20K##c20k", app_state.params.object_count == 20_000.0)) app_state.params.object_count = 20_000.0;
    if (ctx.button("100K##c100k", app_state.params.object_count == 100_000.0)) app_state.params.object_count = 100_000.0;
    if (ctx.button("500K##c500k", app_state.params.object_count == 500_000.0)) app_state.params.object_count = 500_000.0;
    ctx.endContainer();

    var buf_3d: [48]u8 = undefined;
    const tris_f: f64 = @floatFromInt(app_state.scene_stats.triangles);
    const mesh_str = if (app_state.scene_stats.triangles >= 1_000_000)
        ziui.formatLabel(&buf_3d, "{d:.2}M tris / {d} dc", .{ tris_f / 1_000_000.0, app_state.scene_stats.draw_calls }, "--")
    else if (app_state.scene_stats.triangles >= 1_000)
        ziui.formatLabel(&buf_3d, "{d:.1}K tris / {d} dc", .{ tris_f / 1_000.0, app_state.scene_stats.draw_calls }, "--")
    else
        ziui.formatLabel(&buf_3d, "{d} tris / {d} dc", .{ app_state.scene_stats.triangles, app_state.scene_stats.draw_calls }, "--");
    ctx.metricRow("GPU Instanced", mesh_str);

    ctx.section("OPTIONS");
    _ = ctx.toggle("Animate", &app_state.params.animate);
    _ = ctx.toggle("Orbit Rings", &app_state.params.show_rings);
    _ = ctx.toggle("Wireframe", &app_state.params.wireframe);
    _ = ctx.toggle("Floor Grid", &app_state.params.show_grid);
    _ = ctx.toggle("Perf HUD Overlay", &app_state.check_debug);

    ctx.section("PARAMETERS");
    _ = ctx.slider("Spin Speed", &app_state.params.spin_speed, 0.0, 3.0);
    _ = ctx.slider("Scale", &app_state.params.scale, 0.4, 2.0);
    _ = ctx.slider("Accent Hue", &app_state.params.accent_hue, 0.0, 360.0);

    ctx.section("CYCLE PHASE");
    const cycle_frac = @mod(app_state.params.phase, std.math.tau) / std.math.tau;
    ctx.progressBar("cycle_bar", cycle_frac);

    ctx.beginRow("action_row", .{ .size_y = .{ .pixels = 30.0 }, .gap = 8.0 });
    if (ctx.button("Reset", false)) {
        app_state.params = .{};
        app_state.shape_idx = 3;
        app_state.effect_idx = 0;
    }
    if (ctx.button("Random", false)) {
        const shapes = [_]canvas.ShapeKind{ .cube, .octahedron, .pyramid, .mixed };
        const effects = [_]canvas.EffectMode{ .orbit, .wave, .vortex, .torus };
        const s_idx: usize = @intFromFloat(nextRandomFloat(&app_state.rng_state) * 4.0);
        const e_idx: usize = @intFromFloat(nextRandomFloat(&app_state.rng_state) * 4.0);
        app_state.shape_idx = @min(s_idx, 3);
        app_state.effect_idx = @min(e_idx, 3);
        app_state.params.shape = shapes[app_state.shape_idx];
        app_state.params.effect = effects[app_state.effect_idx];
        app_state.params.object_count = 500.0 + nextRandomFloat(&app_state.rng_state) * 199_500.0;
        app_state.params.spin_speed = 0.2 + nextRandomFloat(&app_state.rng_state) * 2.4;
        app_state.params.scale = 0.6 + nextRandomFloat(&app_state.rng_state) * 1.0;
        app_state.params.accent_hue = nextRandomFloat(&app_state.rng_state) * 360.0;
    }
    ctx.endContainer();
}

fn buildWidgetsWorkspace(ctx: *ziui.Context) void {
    ctx.beginScrollArea("widgets_workspace", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .grow = 1.0 },
        .padding = 16.0,
        .gap = 12.0,
        .draw_bg = true,
    });

    ctx.label("widgets_title", "Widgets Showcase", .title, false);

    if (app_state.show_banner) {
        if (ctx.dismissibleBanner("demo_banner", "Inline status banner with UTF-8 wrapping and dismiss button.", .accent)) {
            app_state.show_banner = false;
        }
    }

    ctx.beginRow("widgets_cols", .{ .size_x = .{ .grow = 1.0 }, .size_y = .fit, .gap = 14.0 });

    // Left column: Inputs, Badges/Spinner & Actions
    ctx.beginColumn("widgets_left", .{ .size_x = .{ .grow = 1.0 }, .size_y = .fit, .gap = 10.0 });
    ctx.section("TEXT INPUT (TAB TO CYCLE)");
    ctx.beginCard("input_card", .fit);
    _ = ctx.textInput("Header Title", &app_state.title_buf, &app_state.title_len);
    _ = ctx.toggle("Lock Controls (Disabled)", &app_state.lock_form);
    ctx.beginDisabled(app_state.lock_form);
    _ = ctx.textInputWithPlaceholder("Subtitle Note", "Enter optional note...", &app_state.note_buf, &app_state.note_len);
    ctx.endDisabled();
    ctx.endContainer();

    ctx.section("BADGES & SPINNER");
    ctx.beginCard("badge_card", .fit);
    ctx.beginRow("badge_row", .{ .size_y = .{ .pixels = 20.0 }, .gap = 8.0 });
    ctx.spinner("status_spinner", 18.0);
    ctx.badge("b_ok", "Ready", .success);
    ctx.badge("b_acc", "Retained", .accent);
    ctx.badge("b_warn", "Beta", .warning);
    ctx.badge("b_err", "0 Err", .danger);
    ctx.endContainer();
    ctx.endContainer();

    ctx.section("MENU BUTTON & TOAST");
    ctx.beginCard("action_card", .fit);
    ctx.beginDisabled(app_state.lock_form);
    ctx.beginRow("menu_btn_row", .{ .size_y = .{ .pixels = 28.0 }, .gap = 8.0 });
    const actions = [_]ziui.MenuItem{
        .{ .label = "Export JSON", .shortcut = "Cmd+E" },
        .{ .label = "Restore Banner" },
        .{ .separator = true },
        .{ .label = "Danger Action (Disabled)", .enabled = false },
    };
    if (ctx.menuButton("Actions##demo_mb", &actions)) |picked| {
        switch (picked) {
            0 => ctx.showToast("Exported snapshot JSON", .success, 2.2),
            1 => app_state.show_banner = true,
            else => {},
        }
    }
    if (ctx.button("Show Toast", false)) {
        ctx.showToast("Saved settings snapshot", .accent, 2.5);
    }
    ctx.endContainer();
    ctx.endDisabled();
    ctx.endContainer();
    ctx.endContainer(); // widgets_left

    // Right column: Checkboxes, Radio, Stepper/Segmented & Dropdown Select
    ctx.beginColumn("widgets_right", .{ .size_x = .{ .grow = 1.0 }, .size_y = .fit, .gap = 10.0 });
    ctx.beginDisabled(app_state.lock_form);
    ctx.section("CHECKBOXES");
    ctx.beginCard("check_card", .fit);
    _ = ctx.checkbox("Enable VSync", &app_state.check_vsync);
    _ = ctx.checkbox("4x MSAA", &app_state.check_aa);
    _ = ctx.checkbox("Debug Overlay", &app_state.check_debug);
    ctx.endContainer();

    ctx.section("RADIO GROUP");
    ctx.beginCard("radio_card", .fit);
    if (ctx.radio("Low Quality", app_state.radio_quality == 0)) app_state.radio_quality = 0;
    if (ctx.radio("Balanced", app_state.radio_quality == 1)) app_state.radio_quality = 1;
    if (ctx.radio("Ultra", app_state.radio_quality == 2)) app_state.radio_quality = 2;
    ctx.endContainer();

    ctx.section("STEPPER & SEGMENTED");
    ctx.beginCard("step_card", .fit);
    _ = ctx.stepperInt("Subdivisions", &app_state.step_subdiv, 1, 16, 1);
    const modes = [_][]const u8{ "Solid", "Wire", "Points" };
    _ = ctx.segmented("mode_seg", &modes, &app_state.seg_mode);
    ctx.endContainer();

    ctx.section("DROPDOWN SELECT (UP/DOWN + ENTER)");
    ctx.beginCard("select_card", .fit);
    const presets = [_][]const u8{ "1280 x 720 (HD)", "1920 x 1080 (FHD)", "2560 x 1440 (QHD)", "3840 x 2160 (4K)", "Custom" };
    _ = ctx.select("Resolution Preset", &presets, &app_state.preset_idx);
    ctx.endContainer();
    ctx.endDisabled();
    ctx.endContainer(); // widgets_right

    ctx.endContainer(); // widgets_cols
    ctx.endScrollArea();
}

fn buildListWorkspace(ctx: *ziui.Context) void {
    ctx.beginColumn("list_workspace", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .grow = 1.0 },
        .padding = 16.0,
        .gap = 8.0,
        .draw_bg = true,
    });
    buildListTab(ctx);
    ctx.endContainer();
}

fn buildListTab(ctx: *ziui.Context) void {
    // Upper pane: Tree hierarchy
    ctx.section("TREE VIEW");
    ctx.beginScrollArea("tree_scroll", .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .pixels = app_state.tree_panel_h },
        .padding = 4.0,
        .gap = 1.0,
        .draw_surface_bg = true,
        .draw_border = true,
    });
    if (ctx.treeNode("ziui##t0", 0, &app_state.tree_root_open, app_state.tree_selected == 0).clicked) app_state.tree_selected = 0;
    if (app_state.tree_root_open) {
        if (ctx.treeNode("src##t1", 1, &app_state.tree_src_open, app_state.tree_selected == 1).clicked) app_state.tree_selected = 1;
        if (app_state.tree_src_open) {
            if (ctx.treeNode("ui_tree.zig##t2", 2, null, app_state.tree_selected == 2).clicked) app_state.tree_selected = 2;
            if (ctx.treeNode("renderer2d.zig##t3", 2, null, app_state.tree_selected == 3).clicked) app_state.tree_selected = 3;
            if (ctx.treeNode("font_atlas.zig##t4", 2, null, app_state.tree_selected == 4).clicked) app_state.tree_selected = 4;
        }
        if (ctx.treeNode("build.zig##t5", 1, null, app_state.tree_selected == 5).clicked) app_state.tree_selected = 5;
    }
    ctx.endScrollArea();

    _ = ctx.horizontalSplitter("list_hsplit", &app_state.tree_panel_h, 72.0, 260.0);

    // Lower pane: Sortable virtualized table (10,000 rows) + live search + Up/Down nav + context menu
    ctx.section("VIRTUAL TABLE (10,000 ROWS, UP/DOWN)");
    const total_rows: usize = 10_000;
    if (ctx.searchInput("vlist_search", "Jump to row # (e.g. 42)...", &app_state.search_buf, &app_state.search_len)) {
        if (app_state.search_len > 0) {
            if (std.fmt.parseInt(usize, app_state.search_buf[0..app_state.search_len], 10)) |num| {
                if (num >= 1 and num <= total_rows) {
                    app_state.list_selected = num - 1;
                }
            } else |_| {}
        }
    }
    const desc = (app_state.table_sort.column != null and !app_state.table_sort.ascending);
    var vis_selected = if (desc) (total_rows - 1 - @min(app_state.list_selected, total_rows - 1)) else @min(app_state.list_selected, total_rows - 1);
    if (ctx.handleListNav(&vis_selected, total_rows)) {
        app_state.list_selected = if (desc) (total_rows - 1 - vis_selected) else vis_selected;
    }

    const cols = [_]ziui.TableColumn{
        .{ .label = "ID", .width = .{ .pixels = 56.0 } },
        .{ .label = "Entry", .width = .{ .grow = 1.0 } },
        .{ .label = "Size", .width = .{ .pixels = 58.0 } },
    };
    if (ctx.tableHeader("vtable_hdr", &cols, &app_state.table_sort, ziui.ui_tree.scrollbar_gutter + 4.0)) {
        ctx.showToast("Updated table sort order", .neutral, 2.0);
    }

    const range = ctx.beginVirtualList("vlist_demo", total_rows, 24.0, .{
        .size_x = .{ .grow = 1.0 },
        .size_y = .{ .grow = 1.0 },
        .padding = 2.0,
        .gap = 1.0,
        .draw_surface_bg = true,
        .draw_border = true,
    });
    for (range.first..range.last) |vis_idx| {
        const logical_idx = if (desc) (total_rows - 1 - vis_idx) else vis_idx;
        var id_buf: [24]u8 = undefined;
        var col0_buf: [16]u8 = undefined;
        var col1_buf: [48]u8 = undefined;
        var col2_buf: [16]u8 = undefined;
        const row_id = ziui.formatLabel(&id_buf, "row##{d}", .{vis_idx}, "row");
        const cells = [_][]const u8{
            ziui.formatLabel(&col0_buf, "#{d:0>5}", .{logical_idx + 1}, "#0"),
            ziui.formatLabel(&col1_buf, "frame_event_{d}.zig", .{logical_idx + 1}, "entry"),
            ziui.formatLabel(&col2_buf, "{d} KB", .{((logical_idx * 37) % 512) + 4}, "4 KB"),
        };
        const res = ctx.tableRow(row_id, &cols, &cells, app_state.list_selected == logical_idx);
        if (res.clicked or res.right_clicked) {
            app_state.list_selected = logical_idx;
        }
        if (res.double_clicked) {
            app_state.show_modal = true;
        }
    }
    ctx.endVirtualList(range);

    const menu_items = [_]ziui.MenuItem{
        .{ .label = "Inspect Item", .shortcut = "Enter" },
        .{ .label = "Copy Index", .shortcut = "Cmd+C" },
        .{ .separator = true },
        .{ .label = "Archive (Disabled)", .enabled = false },
        .{ .label = "Confirm Action...", .shortcut = "Del" },
    };
    if (ctx.contextMenu("vlist_ctx_menu", &menu_items)) |picked| {
        var act_buf: [64]u8 = undefined;
        switch (picked) {
            0 => {
                const m = ziui.formatLabel(&act_buf, "Inspected #{d}", .{app_state.list_selected + 1}, "Inspected");
                setListAction(m);
                ctx.showToast(m, .accent, 2.2);
            },
            1 => {
                const m = ziui.formatLabel(&act_buf, "Copied #{d}", .{app_state.list_selected + 1}, "Copied");
                setListAction(m);
                ctx.showToast(m, .success, 2.2);
            },
            4 => app_state.show_modal = true,
            else => {},
        }
    }

    ctx.labelEllipsis("list_status", app_state.list_action_buf[0..app_state.list_action_len], .caption, true);
}

fn renderCanvasOverlay(ctx: *ziui.Context, canvas_rect: ziui.Rect) void {
    if (canvas_rect.w < 160.0 or canvas_rect.h < 80.0) return;

    const hint_x = canvas_rect.x + 16.0;
    const hint_y = canvas_rect.y + canvas_rect.h - 24.0;
    const text: []const u8 = if (app_state.dragging_orbit)
        "Orbiting..."
    else
        "Drag canvas to orbit  |  [Esc] Quit";
    ctx.drawOverlayText(.caption, hint_x, hint_y, text, ctx.theme.text_muted);
}

fn event(ev: *const ziui.Event) void {
    if (ziui.isFileDialogOpen()) return;
    app_state.ui_ctx.handleEvent(ev);

    if (ev.kind == .key_down and !ev.key_repeat and !app_state.ui_ctx.isKeyboardCaptured()) {
        switch (ev.key_code) {
            .space => app_state.params.animate = !app_state.params.animate,
            .r => {
                app_state.params = .{};
                app_state.shape_idx = 3;
                app_state.effect_idx = 0;
            },
            .escape => win.requestQuit(),
            else => {},
        }
    }
}

fn needsRedraw() bool {
    return (app_state.shell.active_tab == 0 and (app_state.params.animate or app_state.dragging_orbit)) or app_state.ui_ctx.needsRedraw();
}

fn cleanup() void {
    app_state.scene.shutdown();
    app_state.ui_ctx.shutdownResources();
    sg.shutdown();
}

pub fn main() void {
    win.run(.{
        .init_cb = init,
        .frame_cb = frame,
        .event_cb = event,
        .cleanup_cb = cleanup,
        .needs_redraw_cb = needsRedraw,
        .width = 1040,
        .height = 680,
        .high_dpi = true,
        .enable_clipboard = true,
        .sample_count = 4,
        .window_title = "ziui Demo",
    });
}
