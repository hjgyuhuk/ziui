const backend = @import("backend.zig");

pub const backend_name: []const u8 = "FreeType2";

extern fn ziui_freetype_query_metrics(
    font_size_px: f32,
    weight: u8,
    out_metrics: *backend.Metrics,
) bool;

extern fn ziui_freetype_rasterize_glyph(
    font_size_px: f32,
    weight: u8,
    codepoint: u32,
    max_w: i32,
    max_h: i32,
    out_gray_pixels: [*]u8,
    out_info: *backend.GlyphBitmapInfo,
) bool;

extern fn ziui_freetype_set_locale(locale: ?[*:0]const u8) void;
extern fn ziui_freetype_shutdown() void;

pub fn setLocale(locale: []const u8) void {
    var zbuf: [32]u8 = undefined;
    const n = @min(locale.len, zbuf.len - 1);
    @memcpy(zbuf[0..n], locale[0..n]);
    zbuf[n] = 0;
    ziui_freetype_set_locale(if (n > 0) zbuf[0..n :0].ptr else null);
}

pub fn queryMetrics(font_size_px: f32, weight: backend.FontWeight, out_metrics: *backend.Metrics) bool {
    return ziui_freetype_query_metrics(font_size_px, @intFromEnum(weight), out_metrics);
}

pub fn rasterizeGlyph(
    font_size_px: f32,
    weight: backend.FontWeight,
    codepoint: u21,
    max_w: i32,
    max_h: i32,
    out_gray_pixels: []u8,
    out_info: *backend.GlyphBitmapInfo,
) bool {
    return ziui_freetype_rasterize_glyph(
        font_size_px,
        @intFromEnum(weight),
        @intCast(codepoint),
        max_w,
        max_h,
        out_gray_pixels.ptr,
        out_info,
    );
}

pub fn shutdown() void {
    ziui_freetype_shutdown();
}
