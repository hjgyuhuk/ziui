const builtin = @import("builtin");

pub const FontWeight = enum(u8) {
    regular = 0,
    medium = 1,
    semibold = 2,
    bold = 3,
};

pub const Glyph = extern struct {
    u0: f32 = 0.0,
    v0: f32 = 0.0,
    u1: f32 = 0.0,
    v1: f32 = 0.0,
    width_px: f32 = 0.0,
    height_px: f32 = 0.0,
    bearing_x_px: f32 = 0.0,
    bearing_y_px: f32 = 0.0,
    advance_x_px: f32 = 0.0,
};

pub const GlyphBitmapInfo = extern struct {
    width: i32 = 0,
    height: i32 = 0,
    bearing_x_px: f32 = 0.0,
    bearing_y_px: f32 = 0.0,
    advance_x_px: f32 = 0.0,
};

pub const Metrics = extern struct {
    ascent_px: f32 = 0.0,
    descent_px: f32 = 0.0,
    cap_height_px: f32 = 0.0,
};

const impl = switch (builtin.target.os.tag) {
    .macos => @import("macos.zig"),
    .linux => @import("linux.zig"),
    .windows => @import("windows.zig"),
    else => @compileError("ziui: unsupported target OS for font backend"),
};

pub const backend_name: []const u8 = impl.backend_name;
pub const has_kerning: bool = impl.has_kerning;

pub fn queryMetrics(font_size_px: f32, weight: FontWeight, out_metrics: *Metrics) bool {
    return impl.queryMetricsStyle(font_size_px, weight, false, out_metrics);
}

pub fn queryMetricsStyle(font_size_px: f32, weight: FontWeight, mono: bool, out_metrics: *Metrics) bool {
    return impl.queryMetricsStyle(font_size_px, weight, mono, out_metrics);
}

pub fn queryKerningStyle(font_size_px: f32, weight: FontWeight, mono: bool, left_cp: u21, right_cp: u21) f32 {
    if (!has_kerning) return 0.0;
    return impl.queryKerningStyle(font_size_px, weight, mono, left_cp, right_cp);
}

pub fn rasterizeGlyph(
    font_size_px: f32,
    weight: FontWeight,
    codepoint: u21,
    max_w: i32,
    max_h: i32,
    out_gray_pixels: []u8,
    out_info: *GlyphBitmapInfo,
) bool {
    return rasterizeGlyphStyle(font_size_px, weight, false, codepoint, max_w, max_h, out_gray_pixels, out_info);
}

pub fn rasterizeGlyphStyle(
    font_size_px: f32,
    weight: FontWeight,
    mono: bool,
    codepoint: u21,
    max_w: i32,
    max_h: i32,
    out_gray_pixels: []u8,
    out_info: *GlyphBitmapInfo,
) bool {
    const required: usize = @intCast(@max(0, max_w) * @max(0, max_h));
    if (out_gray_pixels.len < required) return false;
    return impl.rasterizeGlyphStyle(font_size_px, weight, mono, codepoint, max_w, max_h, out_gray_pixels, out_info);
}

pub fn setLocale(locale: []const u8) void {
    impl.setLocale(locale);
}

pub fn shutdown() void {
    impl.shutdown();
}
