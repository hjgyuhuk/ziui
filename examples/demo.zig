const std = @import("std");
const ziui = @import("ziui");
const sapp = ziui.sokol.app;
const sg = ziui.sokol.gfx;
const sglue = ziui.sokol.glue;
const slog = ziui.sokol.log;

const canvas = @import("canvas.zig");

const AppState = struct {
    pass_action: sg.PassAction = .{},
    ui_ctx: ziui.Context = .{},
    scene: canvas.SceneRenderer = .{},
    params: canvas.SceneParams = .{},

    sidebar_width: f32 = 300.0,
    active_tab: usize = 0,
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
    check_debug: bool = true,
    radio_quality: usize = 1,
    step_subdiv: i32 = 4,
    seg_mode: usize = 0,
    preset_idx: usize = 1,

    // Virtual list, tree, table, splitter, context menu & modal showcase state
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

export fn init() void {
    sg.setup(.{
        .environment = sglue.environment(),
        .logger = .{ .func = slog.func },
    });

    app_state.pass_action.colors[0] = .{
        .load_action = .CLEAR,
        .clear_value = .{ .r = 0.055, .g = 0.067, .b = 0.086, .a = 1.0 },
    };

    initDefaultTitle();
    app_state.ui_ctx.setupResources(sapp.dpiScale());
    app_state.scene.setupPipelines();
}

export fn frame() void {
    const dpi = @max(1.0, sapp.dpiScale());
    const fb_w = sapp.width();
    const fb_h = sapp.height();
    const logical_w = sapp.widthf() / dpi;
    const logical_h = sapp.heightf() / dpi;
    const dt: f32 = @floatCast(std.math.clamp(sapp.frameDuration(), 0.0, 0.1));

    if (app_state.params.animate and !app_state.dragging_orbit) {
        app_state.params.yaw += dt * app_state.params.spin_speed;
        app_state.params.phase += dt * app_state.params.spin_speed;
    }

    const panel_w = std.math.clamp(app_state.sidebar_width, 220.0, @max(220.0, logical_w * 0.6));
    const splitter_w: f32 = 6.0;
    const canvas_rect = ziui.Rect{
        .x = panel_w + splitter_w,
        .y = 0.0,
        .w = @max(0.0, logical_w - panel_w - splitter_w),
        .h = logical_h,
    };

    const bg = app_state.ui_ctx.theme.canvas_bg;
    app_state.pass_action.colors[0].clear_value = .{ .r = bg.r, .g = bg.g, .b = bg.b, .a = 1.0 };
    app_state.ui_ctx.theme.accent = ziui.Color.fromHsv(app_state.params.accent_hue, 0.72, 0.90);
    app_state.ui_ctx.theme.accent_hover = ziui.Color.fromHsv(app_state.params.accent_hue, 0.62, 0.98);

    // 1) Build & upload ziui retained-cache tree across full window
    app_state.ui_ctx.beginFrame(fb_w, fb_h, logical_w, logical_h, dt);
    buildSidebar(&app_state.ui_ctx, panel_w, logical_w);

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
    app_state.ui_ctx.perfOverlay(app_state.check_debug);
    app_state.ui_ctx.endFrame();

    // 2) Submit sokol-gfx pass (GPU-instanced 3D scene + batched 2D UI)
    const vp_x: i32 = @intFromFloat(@round(canvas_rect.x * dpi));
    const vp_w: i32 = @max(0, fb_w - vp_x);
    sg.beginPass(.{
        .action = app_state.pass_action,
        .swapchain = sglue.swapchain(),
    });
    app_state.scene_stats = app_state.scene.render(vp_x, 0, vp_w, fb_h, app_state.params);
    app_state.ui_ctx.render();
    sg.endPass();
    sg.commit();
}

fn buildSidebar(ctx: *ziui.Context, panel_w: f32, logical_w: f32) void {
    ctx.beginColumn("sidebar", .{
        .size_x = .{ .pixels = panel_w },
        .size_y = .{ .grow = 1.0 },
        .padding = 14.0,
        .gap = 8.0,
        .draw_bg = true,
    });

    ctx.beginRow("header_row", .{ .size_y = .{ .pixels = 28.0 }, .gap = 8.0 });
    ctx.label("header", app_state.title_buf[0..app_state.title_len], .title, false);
    const theme_btn_label: []const u8 = if (ctx.theme_mode == .dark) "Light##theme_toggle" else "Dark##theme_toggle";
    if (ctx.button(theme_btn_label, false)) {
        _ = ctx.toggleThemeMode();
    }
    ctx.endContainer();

    // Top-level navigation tabs (switching tabs automatically prunes inactive subtree)
    const tab_names = [_][]const u8{ "Scene", "Widgets", "List" };
    _ = ctx.tabs("main_tabs", &tab_names, &app_state.active_tab);

    if (app_state.active_tab == 2) {
        buildListTab(ctx);
    } else {
        ctx.beginScrollArea("sidebar_scroll", .{
            .size_x = .{ .grow = 1.0 },
            .size_y = .{ .grow = 1.0 },
            .gap = 8.0,
        });
        if (app_state.active_tab == 0) {
            buildSceneTab(ctx);
        } else {
            buildWidgetsTab(ctx);
        }
        ctx.endScrollArea();
    }

    ctx.label("footer_hint", "[Space] Pause  [R] Reset", .caption, true);
    ctx.endContainer();

    _ = ctx.verticalSplitter("main_splitter", &app_state.sidebar_width, 220.0, @max(220.0, logical_w * 0.6));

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
        if (ctx.button("Cancel##modal", false)) {
            app_state.show_modal = false;
            setListAction("Modal cancelled");
        }
        if (ctx.button("Confirm##modal", true)) {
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

fn buildWidgetsTab(ctx: *ziui.Context) void {
    ctx.section("TEXT INPUT (TAB TO CYCLE)");
    _ = ctx.textInput("Header Title", &app_state.title_buf, &app_state.title_len);
    _ = ctx.toggle("Lock Controls (Disabled)", &app_state.lock_form);

    ctx.beginDisabled(app_state.lock_form);
    _ = ctx.textInput("Subtitle Note", &app_state.note_buf, &app_state.note_len);

    ctx.section("BADGES");
    ctx.beginRow("badge_row", .{ .size_y = .{ .pixels = 20.0 }, .gap = 6.0 });
    ctx.badge("b_ok", "Ready", .success);
    ctx.badge("b_acc", "Retained", .accent);
    ctx.badge("b_warn", "Beta", .warning);
    ctx.badge("b_err", "0 Err", .danger);
    ctx.endContainer();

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
    _ = ctx.stepperInt("Subdivisions", &app_state.step_subdiv, 1, 16, 1);
    const modes = [_][]const u8{ "Solid", "Wire", "Points" };
    _ = ctx.segmented("mode_seg", &modes, &app_state.seg_mode);

    ctx.section("DROPDOWN SELECT (UP/DOWN + ENTER)");
    const presets = [_][]const u8{ "1280 x 720 (HD)", "1920 x 1080 (FHD)", "2560 x 1440 (QHD)", "3840 x 2160 (4K)", "Custom" };
    _ = ctx.select("Resolution Preset", &presets, &app_state.preset_idx);
    ctx.endDisabled();

    if (ctx.button("Show Toast", false)) {
        ctx.showToast("Saved settings snapshot", .accent, 2.5);
    }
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

    // Lower pane: Sortable virtualized table (10,000 rows) + Up/Down nav + context menu
    ctx.section("VIRTUAL TABLE (10,000 ROWS, UP/DOWN)");
    const total_rows: usize = 10_000;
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
    const hint_y = canvas_rect.h - 24.0;
    const text: []const u8 = if (app_state.dragging_orbit)
        "Orbiting..."
    else
        "Drag canvas to orbit  |  [Esc] Quit";
    ctx.drawOverlayText(.caption, hint_x, hint_y, text, ctx.theme.text_muted);
}

export fn event(ev_ptr: [*c]const sapp.Event) void {
    const ev = ev_ptr.*;
    app_state.ui_ctx.handleSokolEvent(&ev, sapp.dpiScale());

    if (ev.type == .KEY_DOWN and !ev.key_repeat and !app_state.ui_ctx.isKeyboardCaptured()) {
        switch (ev.key_code) {
            .SPACE => app_state.params.animate = !app_state.params.animate,
            .R => {
                app_state.params = .{};
                app_state.shape_idx = 3;
                app_state.effect_idx = 0;
            },
            .ESCAPE => sapp.requestQuit(),
            else => {},
        }
    }
}

export fn cleanup() void {
    app_state.scene.shutdown();
    app_state.ui_ctx.shutdownResources();
    sg.shutdown();
}

pub fn main() void {
    sapp.run(.{
        .init_cb = init,
        .frame_cb = frame,
        .event_cb = event,
        .cleanup_cb = cleanup,
        .width = 1040,
        .height = 680,
        .high_dpi = true,
        .enable_clipboard = true,
        .sample_count = 4,
        .window_title = "ziui Demo",
        .icon = .{ .sokol_default = true },
        .logger = .{ .func = slog.func },
    });
}
