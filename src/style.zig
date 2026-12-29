const std = @import("std");
const ui_tree = @import("ui_tree.zig");

pub const SizeSpec = ui_tree.SizeSpec;

pub const Color = struct {
    r: f32,
    g: f32,
    b: f32,
    a: f32 = 1.0,

    pub fn fromHex(rgb: u24, alpha: f32) Color {
        const r_u8: u8 = @truncate(rgb >> 16);
        const g_u8: u8 = @truncate(rgb >> 8);
        const b_u8: u8 = @truncate(rgb);
        return .{
            .r = @as(f32, @floatFromInt(r_u8)) / 255.0,
            .g = @as(f32, @floatFromInt(g_u8)) / 255.0,
            .b = @as(f32, @floatFromInt(b_u8)) / 255.0,
            .a = alpha,
        };
    }

    pub fn fromHsv(hue_deg: f32, sat: f32, val: f32) Color {
        const h = @mod(hue_deg, 360.0) / 60.0;
        const c = val * sat;
        const x = c * (1.0 - @abs(@mod(h, 2.0) - 1.0));
        const m = val - c;
        const rgb: [3]f32 = if (h < 1.0)
            .{ c, x, 0.0 }
        else if (h < 2.0)
            .{ x, c, 0.0 }
        else if (h < 3.0)
            .{ 0.0, c, x }
        else if (h < 4.0)
            .{ 0.0, x, c }
        else if (h < 5.0)
            .{ x, 0.0, c }
        else
            .{ c, 0.0, x };
        return .{ .r = rgb[0] + m, .g = rgb[1] + m, .b = rgb[2] + m, .a = 1.0 };
    }

    pub fn mix(a: Color, b: Color, t: f32) Color {
        const k = std.math.clamp(t, 0.0, 1.0);
        return .{
            .r = lerp(a.r, b.r, k),
            .g = lerp(a.g, b.g, k),
            .b = lerp(a.b, b.b, k),
            .a = lerp(a.a, b.a, k),
        };
    }
};

pub const ThemeMode = enum {
    dark,
    light,
};

pub const Theme = struct {
    canvas_bg: Color = Color.fromHex(0x0E1116, 1.0),
    panel_bg: Color = Color.fromHex(0x14171D, 1.0),
    surface: Color = Color.fromHex(0x1D222B, 1.0),
    surface_hover: Color = Color.fromHex(0x272E3B, 1.0),
    surface_active: Color = Color.fromHex(0x323B4C, 1.0),
    border: Color = Color.fromHex(0x2D3544, 1.0),
    accent: Color = Color.fromHex(0x3B82F6, 1.0),
    accent_hover: Color = Color.fromHex(0x60A5FA, 1.0),
    success: Color = Color.fromHex(0x22C55E, 1.0),
    warning: Color = Color.fromHex(0xEAB308, 1.0),
    danger: Color = Color.fromHex(0xEF4444, 1.0),
    text_primary: Color = Color.fromHex(0xE6EDF3, 1.0),
    text_muted: Color = Color.fromHex(0x8B949E, 1.0),
    text_on_accent: Color = Color.fromHex(0xFFFFFF, 1.0),
    radius_sm: f32 = 3.0,
    radius_md: f32 = 5.0,
    radius_lg: f32 = 8.0,

    pub fn dark() Theme {
        return .{};
    }

    pub fn light() Theme {
        return .{
            .canvas_bg = Color.fromHex(0xF3F5F8, 1.0),
            .panel_bg = Color.fromHex(0xFFFFFF, 1.0),
            .surface = Color.fromHex(0xF1F4F9, 1.0),
            .surface_hover = Color.fromHex(0xE5EAF2, 1.0),
            .surface_active = Color.fromHex(0xD7DFE9, 1.0),
            .border = Color.fromHex(0xD0D7DE, 1.0),
            .accent = Color.fromHex(0x2563EB, 1.0),
            .accent_hover = Color.fromHex(0x3B82F6, 1.0),
            .success = Color.fromHex(0x16A34A, 1.0),
            .warning = Color.fromHex(0xCA8A04, 1.0),
            .danger = Color.fromHex(0xDC2626, 1.0),
            .text_primary = Color.fromHex(0x1F2328, 1.0),
            .text_muted = Color.fromHex(0x59636E, 1.0),
            .text_on_accent = Color.fromHex(0xFFFFFF, 1.0),
        };
    }

    pub fn forMode(mode: ThemeMode) Theme {
        return switch (mode) {
            .dark => dark(),
            .light => light(),
        };
    }

    pub fn applyAccentRgb(self: *Theme, rgb: u32, mode: ThemeMode) void {
        if (rgb == 0) {
            const base = forMode(mode);
            self.accent = base.accent;
            self.accent_hover = base.accent_hover;
            self.text_on_accent = base.text_on_accent;
            return;
        }
        const c = Color.fromHex(@truncate(rgb), 1.0);
        self.accent = c;
        self.accent_hover = if (mode == .dark)
            Color.mix(c, .{ .r = 1.0, .g = 1.0, .b = 1.0, .a = 1.0 }, 0.22)
        else
            Color.mix(c, .{ .r = 0.0, .g = 0.0, .b = 0.0, .a = 1.0 }, 0.14);
        const luma = 0.299 * c.r + 0.587 * c.g + 0.114 * c.b;
        self.text_on_accent = if (luma > 0.65) Color.fromHex(0x111827, 1.0) else Color.fromHex(0xFFFFFF, 1.0);
    }

    pub fn toneColor(self: Theme, tone: ui_tree.Tone) Color {
        return switch (tone) {
            .neutral => self.text_muted,
            .accent => self.accent,
            .success => self.success,
            .warning => self.warning,
            .danger => self.danger,
        };
    }
};

pub const ContainerOpts = struct {
    size_x: SizeSpec = .{ .grow = 1.0 },
    size_y: SizeSpec = .{ .grow = 1.0 },
    padding: f32 = 0.0,
    gap: f32 = 0.0,
    draw_bg: bool = false,
    draw_surface_bg: bool = false,
    draw_border: bool = false,
    draw_right_border: bool = false,
    radius: f32 = 0.0,
};

/// Zero-allocation override table for framework-internal UI strings.
/// Applications can replace `ctx.strings` when switching locale.
pub const UiStrings = struct {
    text_input_placeholder: []const u8 = "Type here...",
    search_placeholder: []const u8 = "Search...",
    perf_fps_frame: []const u8 = "FPS / Frame",
    perf_framebuffer: []const u8 = "Framebuffer",
    perf_nodes: []const u8 = "Nodes (Act/Free)",
    perf_quads_batches: []const u8 = "Quads / Batches",
    perf_text_cache: []const u8 = "Text Cache Hit",
    perf_atlas_glyphs: []const u8 = "Atlas Glyphs",
    hud_fps: []const u8 = "FPS",
    hud_nodes: []const u8 = "Nodes",
    hud_draw: []const u8 = "Draw",
    hud_cache: []const u8 = "Cache",
    hud_atlas: []const u8 = "Atlas",
};

pub fn formatLabel(buf: []u8, comptime fmt: []const u8, args: anytype, fallback: []const u8) []const u8 {
    return std.mem.print(buf, fmt, args) catch fallback;
}

pub fn normalizeRange(v: f32, min_val: f32, max_val: f32) f32 {
    if (max_val <= min_val) return 0.0;
    return std.math.clamp((v - min_val) / (max_val - min_val), 0.0, 1.0);
}

pub fn lerp(a: f32, b: f32, t: f32) f32 {
    return a + (b - a) * t;
}

test "normalizeRange clamps and handles degenerate range" {
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), normalizeRange(5.0, 0.0, 10.0), 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), normalizeRange(-5.0, 0.0, 10.0), 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), normalizeRange(15.0, 0.0, 10.0), 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), normalizeRange(5.0, 10.0, 10.0), 1e-6);
}

test "Color.fromHex converts RGB channels accurately" {
    const c = Color.fromHex(0x3B82F6, 1.0);
    try std.testing.expectApproxEqAbs(@as(f32, 59.0 / 255.0), c.r, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 130.0 / 255.0), c.g, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 246.0 / 255.0), c.b, 1e-5);
}
