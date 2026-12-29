const std = @import("std");
const builtin = @import("builtin");
const sokol = @import("sokol");
const sg = sokol.gfx;
const font_backend = @import("font_backend/backend.zig");

pub const Glyph = font_backend.Glyph;
pub const Metrics = font_backend.Metrics;
pub const FontWeight = font_backend.FontWeight;
pub const backend_name: []const u8 = font_backend.backend_name;

pub const style_count: usize = 4;
pub const weight_count: usize = 4;
pub const slot_count: usize = style_count * weight_count;

pub const FontSlot = enum(u8) {
    title = 0,
    body = 1,
    caption = 2,
    mono = 3,
    title_medium = 4,
    body_medium = 5,
    caption_medium = 6,
    mono_medium = 7,
    title_semibold = 8,
    body_semibold = 9,
    caption_semibold = 10,
    mono_semibold = 11,
    title_bold = 12,
    body_bold = 13,
    caption_bold = 14,
    mono_bold = 15,

    pub fn styleIndex(self: FontSlot) usize {
        return @as(usize, @intFromEnum(self)) % style_count;
    }

    pub fn isMono(self: FontSlot) bool {
        return self.styleIndex() == 3;
    }

    pub fn weight(self: FontSlot) FontWeight {
        return @enumFromInt(@as(u8, @intFromEnum(self) / @as(u8, style_count)));
    }

    pub fn fromStyleAndWeight(style_idx: u8, w: FontWeight) FontSlot {
        return @enumFromInt(@as(u8, @intFromEnum(w)) * @as(u8, style_count) + (style_idx % @as(u8, style_count)));
    }
};

pub const atlas_dim: i32 = 1024;
const atlas_pixel_count: usize = @intCast(atlas_dim * atlas_dim);
const glyph_scratch_dim: i32 = 128;
const glyph_scratch_bytes: usize = @intCast(glyph_scratch_dim * glyph_scratch_dim);

/// UV coordinate pointing to the center of the reserved 2x2 white block at (0, 0).
/// Solid colored quads sample this UV so the fragment shader needs zero branches.
pub const white_uv: f32 = 1.0 / @as(f32, @floatFromInt(atlas_dim));

/// Decodes a UTF-8 codepoint given its pre-computed byte sequence length (`1..4`).
pub fn decodeUtf8Codepoint(bytes: []const u8, seq_len: u3) !u21 {
    if (bytes.len < seq_len) return error.InvalidUtf8;
    return switch (seq_len) {
        1 => bytes[0],
        2 => std.unicode.utf8Decode2(bytes[0..2].*),
        3 => std.unicode.utf8Decode3(bytes[0..3].*),
        4 => std.unicode.utf8Decode4(bytes[0..4].*),
        else => error.InvalidUtf8,
    };
}

/// Open-addressed cache mapping `(FontSlot, Unicode codepoint)` -> Glyph.
const GlyphCache = struct {
    const cap: usize = 4096;
    const mask: usize = cap - 1;
    const max_load: u32 = (cap * 3) / 4;

    keys: [cap]u32 = @splat(0),
    vals: [cap]Glyph = @splat(.{}),
    occupied: [cap]bool = @splat(false),
    count: u32 = 0,

    fn packKey(slot: FontSlot, cp: u21) u32 {
        return (@as(u32, @backingInt(slot)) << 21) | @as(u32, @intCast(cp));
    }

    fn get(self: *const GlyphCache, slot: FontSlot, cp: u21) ?Glyph {
        const key = packKey(slot, cp);
        var idx: usize = @intCast((key *% 2654435761) & mask);
        var probes: usize = 0;
        while (probes < cap) : (probes += 1) {
            if (!self.occupied[idx]) return null;
            if (self.keys[idx] == key) return self.vals[idx];
            idx = (idx + 1) & mask;
        }
        return null;
    }

    fn put(self: *GlyphCache, slot: FontSlot, cp: u21, glyph: Glyph) void {
        const key = packKey(slot, cp);
        var idx: usize = @intCast((key *% 2654435761) & mask);
        var probes: usize = 0;
        while (probes < cap) : (probes += 1) {
            if (!self.occupied[idx] or self.keys[idx] == key) {
                if (!self.occupied[idx]) self.count += 1;
                self.keys[idx] = key;
                self.vals[idx] = glyph;
                self.occupied[idx] = true;
                return;
            }
            idx = (idx + 1) & mask;
        }
    }
};

/// Direct-mapped fixed-capacity cache for `(FontSlot, left_cp, right_cp)` -> horizontal kerning in pixels.
const KerningCache = struct {
    const cap: usize = 512;
    const mask: usize = cap - 1;

    keys: [cap]u64 = @splat(0),
    vals: [cap]f32 = @splat(0.0),

    fn packKey(slot: FontSlot, left_cp: u21, right_cp: u21) u64 {
        return (@as(u64, 1) << 63) |
            (@as(u64, @backingInt(slot)) << 42) |
            (@as(u64, @intCast(left_cp)) << 21) |
            @as(u64, @intCast(right_cp));
    }

    fn slotIndex(key: u64) usize {
        const h = key ^ (key >> 23);
        return @intCast((h *% 0x9e3779b97f4a7c15) >> (64 - 9));
    }

    fn get(self: *const KerningCache, slot: FontSlot, left_cp: u21, right_cp: u21) ?f32 {
        const key = packKey(slot, left_cp, right_cp);
        const idx = slotIndex(key) & mask;
        if (self.keys[idx] == key) return self.vals[idx];
        return null;
    }

    fn put(self: *KerningCache, slot: FontSlot, left_cp: u21, right_cp: u21, kern_px: f32) void {
        const key = packKey(slot, left_cp, right_cp);
        const idx = slotIndex(key) & mask;
        self.keys[idx] = key;
        self.vals[idx] = kern_px;
    }
};

/// Single shared 1024x1024 R8 atlas storing Title, Body, Caption, and Mono glyphs + 2x2 white pixel block.
/// Uses persistent GPU image (`copy_dst`) + dirty-row-band staging upload (zero texture recreation).
pub const FontAtlas = struct {
    image: sg.Image = .{},
    view: sg.View = .{},
    sampler: sg.Sampler = .{},
    staging_buf: sg.Buffer = .{},

    dpi_scale: f32 = 1.0,
    sizes_logical: [style_count]f32 = .{ 15.0, 13.0, 11.0, 12.5 },
    font_sizes_px: [style_count]f32 = .{ 15.0, 13.0, 11.0, 12.5 },
    metrics: [slot_count]Metrics = @splat(.{}),

    gray_pixels: ?[]u8 = null,
    pack_x: i32 = 4,
    pack_y: i32 = 2,
    pack_row_h: i32 = 0,
    cache: GlyphCache = .{},
    kerning_cache: KerningCache = .{},

    dirty: bool = false,
    dirty_y0: i32 = atlas_dim,
    dirty_y1: i32 = 0,
    flushed_this_frame: bool = false,
    was_reset_this_frame: bool = false,
    gpu_managed: bool = false,
    ready: bool = false,
    locale_buf: [32]u8 = undefined,
    locale_len: u8 = 0,

    pub const DirtyRowRange = struct {
        y0: i32,
        y1: i32,
        pixels: []const u8,
    };

    pub fn glyphCount(self: *const FontAtlas) u32 {
        return self.cache.count;
    }

    pub fn atlasUsagePercent(self: *const FontAtlas) f32 {
        const used_y: f32 = @floatFromInt(@min(atlas_dim, self.pack_y + self.pack_row_h));
        return std.math.clamp((used_y / @as(f32, @floatFromInt(atlas_dim))) * 100.0, 0.0, 100.0);
    }

    pub fn setup(self: *FontAtlas, sizes_logical: [style_count]f32, dpi_scale: f32) bool {
        self.sizes_logical = sizes_logical;
        const gray = std.heap.c_allocator.alloc(u8, atlas_pixel_count) catch return false;
        self.gray_pixels = gray;

        self.resetPacking(dpi_scale);

        self.image = sg.makeImage(.{
            .width = atlas_dim,
            .height = atlas_dim,
            .pixel_format = .R8,
            .usage = .{ .copy_dst = true },
            .data = sg.asRange(gray),
            .label = "ziui-r8-font-atlas",
        });
        self.view = sg.makeView(.{
            .texture = .{ .image = self.image },
            .label = "ziui-r8-font-view",
        });
        self.sampler = sg.makeSampler(.{
            .min_filter = .LINEAR,
            .mag_filter = .LINEAR,
            .wrap_u = .CLAMP_TO_EDGE,
            .wrap_v = .CLAMP_TO_EDGE,
            .label = "ziui-r8-font-sampler",
        });
        self.staging_buf = sg.makeBuffer(.{
            .size = atlas_pixel_count,
            .usage = .{
                .staging_buffer = true,
                .write_transient = true,
                .copy_src = true,
            },
            .label = "ziui-r8-font-staging",
        });

        self.dirty = false;
        self.dirty_y0 = atlas_dim;
        self.dirty_y1 = 0;
        self.flushed_this_frame = false;
        self.gpu_managed = true;
        self.ready = true;
        return true;
    }

    /// Initializes CPU-side glyph rasterization and shelf packing without creating Sokol GPU objects.
    /// Used by external GPU backends (such as the Linux GLES3/EGL multi-surface renderer).
    pub fn setupCpuOnly(self: *FontAtlas, sizes_logical: [style_count]f32, dpi_scale: f32) bool {
        self.sizes_logical = sizes_logical;
        const gray = std.heap.c_allocator.alloc(u8, atlas_pixel_count) catch return false;
        self.gray_pixels = gray;
        self.resetPacking(dpi_scale);
        self.gpu_managed = false;
        self.ready = true;
        return true;
    }

    /// Returns the dirty row band and resets the dirty marker for external GPU texture uploads.
    pub fn takeDirtyRows(self: *FontAtlas) ?DirtyRowRange {
        if (!self.ready or !self.dirty) return null;
        const gray = self.gray_pixels orelse return null;
        const y0 = std.math.clamp(self.dirty_y0, 0, atlas_dim);
        const y1 = std.math.clamp(self.dirty_y1, y0, atlas_dim);
        self.dirty = false;
        self.dirty_y0 = atlas_dim;
        self.dirty_y1 = 0;
        if (y1 <= y0) return null;
        const w_u: usize = @intCast(atlas_dim);
        const start = @as(usize, @intCast(y0)) * w_u;
        const end = @as(usize, @intCast(y1)) * w_u;
        return .{
            .y0 = y0,
            .y1 = y1,
            .pixels = gray[start..end],
        };
    }

    pub fn shutdown(self: *FontAtlas) void {
        if (self.ready) {
            if (self.gpu_managed) {
                sg.destroyBuffer(self.staging_buf);
                sg.destroySampler(self.sampler);
                sg.destroyView(self.view);
                sg.destroyImage(self.image);
            }
            self.flushed_this_frame = false;
            self.gpu_managed = false;
            self.ready = false;
        }
        if (self.gray_pixels) |pixels| {
            std.heap.c_allocator.free(pixels);
            self.gray_pixels = null;
        }
        font_backend.shutdown();
    }

    /// Clears per-frame flags and proactively resets near-full atlas before any UI vertices are recorded.
    pub fn beginFrame(self: *FontAtlas) bool {
        self.was_reset_this_frame = false;
        self.flushed_this_frame = false;
        if (self.ready and self.pack_y > atlas_dim - 96) {
            self.resetPacking(self.dpi_scale);
            self.was_reset_this_frame = true;
            return true;
        }
        return false;
    }

    /// Rebuilds the atlas when window moves across monitors with different DPI scales.
    /// Returns true if DPI changed and caller should invalidate cached text widths.
    pub fn setDpiScale(self: *FontAtlas, next_dpi: f32) bool {
        const scale = @max(1.0, next_dpi);
        if (@abs(scale - self.dpi_scale) < 0.01) return false;
        if (self.gray_pixels == null) return false;
        self.resetPacking(scale);
        self.was_reset_this_frame = true;
        return true;
    }

    /// Updates the active font locale (e.g. `"en"`, `"zh-CN"`, `"zh-TW"`, `"ja"`),
    /// clearing cached glyphs and re-querying metrics so locale-specific CJK variants take effect.
    pub fn setLocale(self: *FontAtlas, locale: []const u8) bool {
        const n = @min(locale.len, self.locale_buf.len);
        const cur = self.locale_buf[0..self.locale_len];
        if (std.mem.eql(u8, cur, locale[0..n])) return false;

        @memcpy(self.locale_buf[0..n], locale[0..n]);
        self.locale_len = @intCast(n);
        font_backend.setLocale(self.locale_buf[0..n]);

        if (self.gray_pixels != null) {
            self.resetPacking(self.dpi_scale);
            self.was_reset_this_frame = true;
        }
        return true;
    }

    pub fn localeSlice(self: *const FontAtlas) []const u8 {
        return self.locale_buf[0..self.locale_len];
    }

    fn resetPacking(self: *FontAtlas, dpi_scale: f32) void {
        const scale = @max(1.0, dpi_scale);
        self.dpi_scale = scale;

        for (0..style_count) |i| {
            self.font_sizes_px[i] = self.sizes_logical[i] * scale;
        }
        for (0..slot_count) |i| {
            const slot: FontSlot = @enumFromInt(@as(u8, @intCast(i)));
            const size_px = self.font_sizes_px[slot.styleIndex()];
            if (!font_backend.queryMetricsStyle(size_px, slot.weight(), slot.isMono(), &self.metrics[i])) {
                self.metrics[i] = .{
                    .ascent_px = size_px * 0.8,
                    .descent_px = size_px * 0.2,
                    .cap_height_px = size_px * 0.7,
                };
            }
        }

        const gray = self.gray_pixels orelse return;
        @memset(gray, 0);

        // Reserve 2x2 solid white block at (0, 0) for branchless solid-color rendering
        const w_u: usize = @intCast(atlas_dim);
        gray[0] = 255;
        gray[1] = 255;
        gray[w_u + 0] = 255;
        gray[w_u + 1] = 255;

        self.pack_x = 4;
        self.pack_y = 2;
        self.pack_row_h = 0;
        self.cache = .{};
        self.kerning_cache = .{};

        self.dirty = true;
        self.dirty_y0 = 0;
        self.dirty_y1 = atlas_dim;

        // Pre-warm ASCII 32..126 across default semantic slots (other weights rasterize on demand)
        const slots = [_]FontSlot{ .title_semibold, .body, .caption, .mono };
        for (slots) |slot| {
            var cp: u21 = 32;
            while (cp <= 126) : (cp += 1) {
                _ = self.ensureGlyphNoReset(slot, cp);
            }
        }
    }

    /// Uploads only the dirty row band into the persistent GPU texture (outside render pass).
    /// Sokol forbids writing to a transient staging buffer after it has been copied from in the same frame,
    /// so at most one GPU copy runs per frame; subsequent dirty writes remain queued for the next frame.
    pub fn flushIfDirty(self: *FontAtlas) void {
        if (!self.ready or !self.gpu_managed or !self.dirty or self.flushed_this_frame) return;
        const gray = self.gray_pixels orelse return;

        const y0 = std.math.clamp(self.dirty_y0, 0, atlas_dim);
        const y1 = std.math.clamp(self.dirty_y1, y0, atlas_dim);
        const rows = y1 - y0;
        if (rows > 0) {
            const w_u: usize = @intCast(atlas_dim);
            const start = @as(usize, @intCast(y0)) * w_u;
            const end = @as(usize, @intCast(y1)) * w_u;
            sg.writeBufferTransient(.{
                .src = .{ .data = sg.asRange(gray[start..end]) },
                .dst = .{ .buffer = self.staging_buf },
            });
            sg.copyBufferToImage(.{
                .src = .{
                    .buffer = self.staging_buf,
                    .bytes_per_row = atlas_dim,
                },
                .dst = .{
                    .image = self.image,
                    .x = 0,
                    .y = y0,
                },
                .size = .{
                    .width = atlas_dim,
                    .height = rows,
                },
            });
            self.flushed_this_frame = true;
        }

        self.dirty = false;
        self.dirty_y0 = atlas_dim;
        self.dirty_y1 = 0;
    }

    const GlyphLookup = union(enum) {
        ok: Glyph,
        rasterize_failed,
        atlas_full,
    };

    pub fn ensureGlyph(self: *FontAtlas, slot: FontSlot, cp: u21) ?Glyph {
        if (self.cache.get(slot, cp)) |g| return g;
        switch (self.ensureGlyphNoReset(slot, cp)) {
            .ok => |g| return g,
            .rasterize_failed => return null,
            .atlas_full => {},
        }

        // Atlas shelf or cache full: reset atlas & cache cleanly instead of caching an invisible glyph
        self.resetPacking(self.dpi_scale);
        self.was_reset_this_frame = true;
        return switch (self.ensureGlyphNoReset(slot, cp)) {
            .ok => |g| g,
            else => null,
        };
    }

    fn ensureGlyphNoReset(self: *FontAtlas, slot: FontSlot, cp: u21) GlyphLookup {
        if (self.cache.get(slot, cp)) |g| return .{ .ok = g };
        const gray = self.gray_pixels orelse return .rasterize_failed;
        if (self.cache.count >= GlyphCache.max_load) return .atlas_full;

        var scratch: [glyph_scratch_bytes]u8 = undefined;
        var info: font_backend.GlyphBitmapInfo = .{};
        const size_px = self.font_sizes_px[slot.styleIndex()];
        if (!font_backend.rasterizeGlyphStyle(size_px, slot.weight(), slot.isMono(), cp, glyph_scratch_dim, glyph_scratch_dim, &scratch, &info)) {
            // Cache zero-width placeholder so missing/oversized codepoints never trigger per-frame atlas resets
            self.cache.put(slot, cp, .{});
            return .rasterize_failed;
        }

        var glyph = Glyph{
            .advance_x_px = info.advance_x_px,
        };

        if (info.width > 0 and info.height > 0) {
            const pad: i32 = 2;
            if (self.pack_x + info.width + pad > atlas_dim) {
                self.pack_x = pad;
                self.pack_y += self.pack_row_h + pad;
                self.pack_row_h = 0;
            }
            if (self.pack_y + info.height + pad > atlas_dim) {
                // Signal caller that atlas is full; do NOT poison cache with empty glyph
                return .atlas_full;
            }

            const gw_u: usize = @intCast(info.width);
            const gh_u: usize = @intCast(info.height);
            const atlas_w_u: usize = @intCast(atlas_dim);
            const px_u: usize = @intCast(self.pack_x);
            const py_u: usize = @intCast(self.pack_y);

            for (0..gh_u) |row| {
                const src = scratch[row * gw_u .. (row + 1) * gw_u];
                const dst_start = (py_u + row) * atlas_w_u + px_u;
                @memcpy(gray[dst_start .. dst_start + gw_u], src);
            }

            const inv_dim = 1.0 / @as(f32, @floatFromInt(atlas_dim));
            glyph.u0 = @as(f32, @floatFromInt(self.pack_x)) * inv_dim;
            glyph.v0 = @as(f32, @floatFromInt(self.pack_y)) * inv_dim;
            glyph.u1 = @as(f32, @floatFromInt(self.pack_x + info.width)) * inv_dim;
            glyph.v1 = @as(f32, @floatFromInt(self.pack_y + info.height)) * inv_dim;
            glyph.width_px = @floatFromInt(info.width);
            glyph.height_px = @floatFromInt(info.height);
            glyph.bearing_x_px = info.bearing_x_px;
            glyph.bearing_y_px = info.bearing_y_px;

            self.dirty = true;
            self.dirty_y0 = @min(self.dirty_y0, self.pack_y);
            self.dirty_y1 = @max(self.dirty_y1, self.pack_y + info.height);

            self.pack_x += info.width + pad;
            if (info.height > self.pack_row_h) {
                self.pack_row_h = info.height;
            }
        }

        self.cache.put(slot, cp, glyph);
        return .{ .ok = glyph };
    }

    pub fn ascentLogical(self: *const FontAtlas, slot: FontSlot) f32 {
        return self.metrics[@backingInt(slot)].ascent_px / self.dpi_scale;
    }

    pub fn capHeightLogical(self: *const FontAtlas, slot: FontSlot) f32 {
        return self.metrics[@backingInt(slot)].cap_height_px / self.dpi_scale;
    }

    /// Returns subpixel horizontal kerning adjustment (in physical pixels) between `left_cp` and `right_cp`.
    pub fn kerningPx(self: *FontAtlas, slot: FontSlot, left_cp: u21, right_cp: u21) f32 {
        if (!font_backend.has_kerning) return 0.0;
        if (slot.isMono() or left_cp == 0 or right_cp == 0 or left_cp >= 0x3000 or right_cp >= 0x3000) {
            return 0.0;
        }
        if (self.kerning_cache.get(slot, left_cp, right_cp)) |cached| {
            return cached;
        }
        const size_px = self.font_sizes_px[slot.styleIndex()];
        const k = font_backend.queryKerningStyle(size_px, slot.weight(), false, left_cp, right_cp);
        self.kerning_cache.put(slot, left_cp, right_cp, k);
        return k;
    }

    pub fn measureWidth(self: *FontAtlas, slot: FontSlot, text: []const u8) f32 {
        var total_px: f32 = 0.0;
        var prev_cp: u21 = 0;
        var i: usize = 0;
        while (i < text.len) {
            const seq_len = std.unicode.utf8ByteSequenceLength(text[i]) catch {
                i += 1;
                prev_cp = 0;
                continue;
            };
            if (i + seq_len > text.len) break;
            const cp = decodeUtf8Codepoint(text[i .. i + seq_len], seq_len) catch {
                i += 1;
                prev_cp = 0;
                continue;
            };
            i += seq_len;
            if (self.ensureGlyph(slot, cp)) |glyph| {
                if (prev_cp != 0) total_px += self.kerningPx(slot, prev_cp, cp);
                total_px += glyph.advance_x_px;
                prev_cp = cp;
            } else {
                prev_cp = 0;
            }
        }
        return total_px / self.dpi_scale;
    }
};

test "decodeUtf8Codepoint decodes 1..4 byte UTF-8 sequences" {
    try std.testing.expectEqual(@as(u21, 'A'), try decodeUtf8Codepoint("A", 1));
    try std.testing.expectEqual(@as(u21, 0x00E9), try decodeUtf8Codepoint("é", 2));
    try std.testing.expectEqual(@as(u21, 0x4E2D), try decodeUtf8Codepoint("中", 3));
    try std.testing.expectEqual(@as(u21, 0x1F600), try decodeUtf8Codepoint("😀", 4));
    try std.testing.expectError(error.InvalidUtf8, decodeUtf8Codepoint("A", 2));
}

test "Platform font backend rasterizes ASCII, CJK, and weighted glyphs with cached handles" {
    if (builtin.target.os.tag == .windows) return;
    defer font_backend.shutdown();

    var metrics: Metrics = .{};
    try std.testing.expect(font_backend.queryMetrics(26.0, .regular, &metrics));
    try std.testing.expect(metrics.ascent_px > 0.0);

    var bold_metrics: Metrics = .{};
    try std.testing.expect(font_backend.queryMetrics(26.0, .bold, &bold_metrics));
    try std.testing.expect(bold_metrics.ascent_px > 0.0);

    var scratch: [glyph_scratch_bytes]u8 = undefined;
    var info_a: font_backend.GlyphBitmapInfo = .{};
    try std.testing.expect(font_backend.rasterizeGlyph(26.0, .regular, 'A', glyph_scratch_dim, glyph_scratch_dim, &scratch, &info_a));
    try std.testing.expect(info_a.width > 0 and info_a.height > 0 and info_a.advance_x_px > 0.0);

    var info_a_bold: font_backend.GlyphBitmapInfo = .{};
    try std.testing.expect(font_backend.rasterizeGlyph(26.0, .bold, 'A', glyph_scratch_dim, glyph_scratch_dim, &scratch, &info_a_bold));
    try std.testing.expect(info_a_bold.width > 0 and info_a_bold.height > 0 and info_a_bold.advance_x_px > 0.0);

    var info_cjk: font_backend.GlyphBitmapInfo = .{};
    try std.testing.expect(font_backend.rasterizeGlyph(26.0, .semibold, 0x4E2D, glyph_scratch_dim, glyph_scratch_dim, &scratch, &info_cjk));
    try std.testing.expect(info_cjk.width > 0 and info_cjk.height > 0 and info_cjk.advance_x_px > 0.0);

    var mono_metrics: Metrics = .{};
    try std.testing.expect(font_backend.queryMetricsStyle(25.0, .regular, true, &mono_metrics));
    try std.testing.expect(mono_metrics.ascent_px > 0.0);

    var info_i_mono: font_backend.GlyphBitmapInfo = .{};
    var info_w_mono: font_backend.GlyphBitmapInfo = .{};
    try std.testing.expect(font_backend.rasterizeGlyphStyle(25.0, .regular, true, 'i', glyph_scratch_dim, glyph_scratch_dim, &scratch, &info_i_mono));
    try std.testing.expect(font_backend.rasterizeGlyphStyle(25.0, .regular, true, 'W', glyph_scratch_dim, glyph_scratch_dim, &scratch, &info_w_mono));
    // With FT_LOAD_TARGET_LIGHT + linearHoriAdvance, monospace 'i' and 'W' share identical subpixel advance
    try std.testing.expectApproxEqAbs(info_i_mono.advance_x_px, info_w_mono.advance_x_px, 0.25);

    // Monospace kerning is always 0; proportional kerning query must be finite and sane
    try std.testing.expectEqual(@as(f32, 0.0), font_backend.queryKerningStyle(25.0, .regular, true, 'A', 'V'));
    const k_av = font_backend.queryKerningStyle(26.0, .regular, false, 'A', 'V');
    try std.testing.expect(std.math.isFinite(k_av) and @abs(k_av) < 10.0);

    var info_bold_mono: font_backend.GlyphBitmapInfo = .{};
    try std.testing.expect(font_backend.rasterizeGlyphStyle(25.0, .bold, true, 'M', glyph_scratch_dim, glyph_scratch_dim, &scratch, &info_bold_mono));
    try std.testing.expect(info_bold_mono.width > 0 and info_bold_mono.advance_x_px > 0.0);
}

test "FontSlot styleIndex, weight, isMono, and fromStyleAndWeight stay consistent" {
    for (0..slot_count) |i| {
        const slot: FontSlot = @enumFromInt(@as(u8, @intCast(i)));
        try std.testing.expectEqual(slot, FontSlot.fromStyleAndWeight(@intCast(slot.styleIndex()), slot.weight()));
        try std.testing.expectEqual(slot.styleIndex() == 3, slot.isMono());
    }
}
