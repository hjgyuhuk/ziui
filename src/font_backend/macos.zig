const backend = @import("backend.zig");

pub const backend_name: []const u8 = "CoreText";

extern fn ziui_coretext_query_metrics(
    font_size_px: f32,
    out_metrics: *backend.Metrics,
) bool;

extern fn ziui_coretext_rasterize_glyph(
    font_size_px: f32,
    codepoint: u32,
    max_w: i32,
    max_h: i32,
    out_gray_pixels: [*]u8,
    out_info: *backend.GlyphBitmapInfo,
) bool;

extern fn ziui_coretext_shutdown() void;

pub fn queryMetrics(font_size_px: f32, out_metrics: *backend.Metrics) bool {
    return ziui_coretext_query_metrics(font_size_px, out_metrics);
}

pub fn rasterizeGlyph(
    font_size_px: f32,
    codepoint: u21,
    max_w: i32,
    max_h: i32,
    out_gray_pixels: []u8,
    out_info: *backend.GlyphBitmapInfo,
) bool {
    return ziui_coretext_rasterize_glyph(
        font_size_px,
        @intCast(codepoint),
        max_w,
        max_h,
        out_gray_pixels.ptr,
        out_info,
    );
}

pub fn shutdown() void {
    ziui_coretext_shutdown();
}
