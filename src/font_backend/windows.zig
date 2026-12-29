const backend = @import("backend.zig");

pub const backend_name: []const u8 = "DirectWrite (stub)";
pub const has_kerning: bool = false;

pub fn queryMetricsStyle(font_size_px: f32, weight: backend.FontWeight, mono: bool, out_metrics: *backend.Metrics) bool {
    _ = font_size_px;
    _ = weight;
    _ = mono;
    out_metrics.* = .{};
    return false;
}

pub fn queryKerningStyle(_: f32, _: backend.FontWeight, _: bool, _: u21, _: u21) f32 {
    return 0.0;
}

pub fn rasterizeGlyphStyle(
    font_size_px: f32,
    weight: backend.FontWeight,
    mono: bool,
    codepoint: u21,
    max_w: i32,
    max_h: i32,
    out_gray_pixels: []u8,
    out_info: *backend.GlyphBitmapInfo,
) bool {
    _ = font_size_px;
    _ = weight;
    _ = mono;
    _ = codepoint;
    _ = max_w;
    _ = max_h;
    @memset(out_gray_pixels, 0);
    out_info.* = .{};
    return false;
}

pub fn setLocale(locale: []const u8) void {
    _ = locale;
}

pub fn shutdown() void {}
