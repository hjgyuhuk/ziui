const std = @import("std");
const ziui = @import("ziui");

pub fn main() !void {
    const allocator = std.heap.c_allocator;

    var host = try ziui.wayland_multi.MultiSurfaceHost.init();
    defer host.deinit();

    const win_ctrl = try host.createWindow("ziui Multi-Surface · Control Panel", 420, 340, false);
    defer host.destroySurface(win_ctrl);

    const win_hud = try host.createWindow("ziui Multi-Surface · Transparent HUD", 360, 220, true);
    defer host.destroySurface(win_hud);

    var shared: ziui.SharedUiResources = .{};
    const init_sz = host.surfaceSize(win_ctrl);
    if (!shared.setupCpuOnly(init_sz.dpi_scale)) return error.SharedResourcesInitFailed;
    defer shared.shutdown();

    var ctx_ctrl = try ziui.SurfaceContext.initShared(&shared, allocator, 128);
    defer ctx_ctrl.deinitSurface();

    var ctx_hud = try ziui.SurfaceContext.initShared(&shared, allocator, 64);
    defer ctx_hud.deinitSurface();

    var motion_idx: usize = 0;
    var locale_idx: usize = 0;
    var hud_clicks: i32 = 0;
    var hud_alpha: f32 = 0.78;
    var last_ctrl_t: f64 = host.monotonicSeconds();
    var last_hud_t: f64 = last_ctrl_t;

    const motion_labels = [_][]const u8{ "Basic", "WP Metro", "None" };
    const locale_labels = [_][]const u8{ "EN", "中文", "日本語" };
    const locale_tags = [_][]const u8{ "en", "zh-CN", "ja" };

    while (!host.isClosed(win_ctrl) and !host.isClosed(win_hud)) {
        const ctrl_ready = host.canDraw(win_ctrl) and (host.needsRedraw(win_ctrl) or ctx_ctrl.needsRedraw());
        const hud_ready = host.canDraw(win_hud) and (host.needsRedraw(win_hud) or ctx_hud.needsRedraw());
        // If any surface is ready to draw right now, don't block; otherwise sleep on the Wayland fd
        // (wl_surface.frame callbacks arrive on the fd and wake poll(-1) immediately).
        const timeout_ms: i32 = if (ctrl_ready or hud_ready) 0 else -1;
        if (!host.poll(timeout_ms)) break;

        while (host.nextEvent()) |sev| {
            if (sev.surface_id == win_ctrl) {
                ctx_ctrl.handleEvent(&sev.event);
            } else if (sev.surface_id == win_hud) {
                ctx_hud.handleEvent(&sev.event);
            }
        }

        // ---- Surface 1: Opaque Control Panel (128-node UiTree) ----
        if (host.canDraw(win_ctrl) and (host.needsRedraw(win_ctrl) or ctx_ctrl.needsRedraw())) {
            const now = host.monotonicSeconds();
            const dt = std.math.clamp(@as(f32, @floatCast(now - last_ctrl_t)), 1.0 / 240.0, 0.05);
            last_ctrl_t = now;

            const sz = host.surfaceSize(win_ctrl);
            ctx_ctrl.beginFrame(sz.fb_w, sz.fb_h, sz.logical_w, sz.logical_h, dt);

            ctx_ctrl.beginColumn("root_ctrl", .{
                .size_x = .{ .grow = 1.0 },
                .size_y = .{ .grow = 1.0 },
                .padding = 16,
                .gap = 10,
            });
            ctx_ctrl.label("title_ctrl", "Shared Resources Control", .title, false);
            ctx_ctrl.label("sub_ctrl", "Single FontAtlas + GLES3 Pipeline across 2 surfaces", .caption, true);

            if (ctx_ctrl.button(if (shared.theme_mode == .dark) "Switch to Light Theme##theme" else "Switch to Dark Theme##theme", false)) {
                _ = shared.toggleThemeMode();
                host.requestRedraw(win_hud);
            }

            if (ctx_ctrl.segmented("motion_seg", &motion_labels, &motion_idx)) {
                shared.motion = switch (motion_idx) {
                    0 => ziui.motion.basic,
                    1 => ziui.motion.wp,
                    else => ziui.motion.none,
                };
                host.requestRedraw(win_hud);
            }

            if (ctx_ctrl.segmented("locale_seg", &locale_labels, &locale_idx)) {
                _ = shared.setLocale(locale_tags[locale_idx]);
                host.requestRedraw(win_hud);
            }

            if (ctx_ctrl.slider("HUD Opacity##alpha", &hud_alpha, 0.2, 1.0)) {
                host.requestRedraw(win_hud);
            }

            var buf_glyphs: [32]u8 = undefined;
            const glyphs_txt = ziui.formatLabel(&buf_glyphs, "{d}", .{shared.font_atlas.glyphCount()}, "0");
            ctx_ctrl.metricRow("Shared Atlas Glyphs", glyphs_txt);

            var buf_nodes: [32]u8 = undefined;
            const nodes_txt = ziui.formatLabel(&buf_nodes, "{d} / {d}", .{ ctx_ctrl.stats().active_nodes, ctx_ctrl.tree.capacity() }, "0");
            ctx_ctrl.metricRow("Control Tree Nodes", nodes_txt);

            ctx_ctrl.endContainer();
            ctx_ctrl.endFrame();

            host.renderSurface(win_ctrl, &ctx_ctrl, shared.theme.canvas_bg);
        }

        // ---- Surface 2: Transparent Floating HUD (64-node UiTree, RGBA clear 0,0,0,0) ----
        if (host.canDraw(win_hud) and (host.needsRedraw(win_hud) or ctx_hud.needsRedraw())) {
            const now = host.monotonicSeconds();
            const dt = std.math.clamp(@as(f32, @floatCast(now - last_hud_t)), 1.0 / 240.0, 0.05);
            last_hud_t = now;

            const sz = host.surfaceSize(win_hud);
            ctx_hud.beginFrame(sz.fb_w, sz.fb_h, sz.logical_w, sz.logical_h, dt);
            ctx_hud.theme.panel_bg.a = hud_alpha;
            ctx_hud.theme.surface.a = hud_alpha;

            ctx_hud.beginColumn("root_hud", .{
                .size_x = .{ .grow = 1.0 },
                .size_y = .{ .grow = 1.0 },
                .padding = 16,
                .gap = 8,
            });
            ctx_hud.beginCard("hud_card", .fit);
            ctx_hud.label("hud_title", "Transparent Overlay Surface", .title, false);
            ctx_hud.label("hud_sub", "RGBA(0,0,0,0) clear · Synced theme & font atlas", .caption, true);

            var buf_clicks: [48]u8 = undefined;
            const btn_lbl = ziui.formatLabel(&buf_clicks, "HUD Action ({d})##hud_btn", .{hud_clicks}, "HUD Action##hud_btn");
            if (ctx_hud.button(btn_lbl, false)) {
                hud_clicks += 1;
                host.requestRedraw(win_ctrl);
            }

            var buf_hud_nodes: [32]u8 = undefined;
            const hud_nodes_txt = ziui.formatLabel(&buf_hud_nodes, "{d} / {d}", .{ ctx_hud.stats().active_nodes, ctx_hud.tree.capacity() }, "0");
            ctx_hud.metricRow("HUD Tree Nodes", hud_nodes_txt);
            ctx_hud.endContainer();
            ctx_hud.endContainer();

            ctx_hud.endFrame();

            // True alpha-transparent clear (0, 0, 0, 0) for compositor transparency
            const clear = ziui.Color{ .r = 0.0, .g = 0.0, .b = 0.0, .a = 0.0 };
            host.renderSurface(win_hud, &ctx_hud, clear);
        }
    }
}
