#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <CoreText/CoreText.h>
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>

typedef struct ZiuiGlyphBitmapInfo {
    int32_t width;
    int32_t height;
    float bearing_x_px;
    float bearing_y_px;
    float advance_x_px;
} ZiuiGlyphBitmapInfo;

typedef struct ZiuiMetrics {
    float ascent_px;
    float descent_px;
    float cap_height_px;
} ZiuiMetrics;

#define ZIUI_CT_FONT_CACHE_CAP 32

typedef struct CachedFont {
    float size_px;
    uint8_t weight;
    bool is_mono;
    CTFontRef font;
} CachedFont;

static CachedFont g_font_cache[ZIUI_CT_FONT_CACHE_CAP];
static int32_t g_font_cache_count = 0;
static CGColorSpaceRef g_gray_space = NULL;
static CFStringRef g_locale_cf = NULL;

static void clear_font_cache(void) {
    for (int32_t i = 0; i < g_font_cache_count; ++i) {
        if (g_font_cache[i].font) {
            CFRelease(g_font_cache[i].font);
            g_font_cache[i].font = NULL;
        }
    }
    g_font_cache_count = 0;
}

void ziui_coretext_set_locale(const char *locale) {
    if (g_locale_cf) {
        CFRelease(g_locale_cf);
        g_locale_cf = NULL;
    }
    if (locale && locale[0] != '\0') {
        g_locale_cf = CFStringCreateWithCString(kCFAllocatorDefault, locale, kCFStringEncodingUTF8);
    }
    clear_font_cache();
}

static CGColorSpaceRef get_gray_space(void) {
    if (!g_gray_space) {
        g_gray_space = CGColorSpaceCreateDeviceGray();
    }
    return g_gray_space;
}

static CTFontRef create_weighted_ui_font(float font_size_px, uint8_t weight, bool is_mono) {
    CTFontRef base = NULL;
    if (is_mono) {
        base = CTFontCreateUIFontForLanguage(kCTFontUIFontUserFixedPitch, (CGFloat)font_size_px, g_locale_cf);
        if (!base) {
            base = CTFontCreateWithName(CFSTR("Menlo-Regular"), (CGFloat)font_size_px, NULL);
        }
        // Menlo only ships Regular and Bold faces, so medium falls back to Regular and semibold/bold use Bold.
        if (!base || weight == 0) return base;
        if (weight >= 2) {
            CTFontRef bold_mono = CTFontCreateCopyWithSymbolicTraits(
                base,
                0.0,
                NULL,
                kCTFontTraitBold,
                kCTFontTraitBold
            );
            if (bold_mono) {
                CFRelease(base);
                return bold_mono;
            }
        }
        return base;
    } else {
        base = CTFontCreateUIFontForLanguage(kCTFontUIFontSystem, (CGFloat)font_size_px, g_locale_cf);
        if (!base) {
            base = CTFontCreateWithName(CFSTR("Helvetica Neue"), (CGFloat)font_size_px, NULL);
        }
    }
    if (!base || weight == 0) return base;

    // Apple NSFontWeight values: Medium = 0.23, Semibold = 0.30, Bold = 0.40
    double ct_weight = 0.0;
    if (weight == 1) {
        ct_weight = 0.23;
    } else if (weight == 2) {
        ct_weight = 0.30;
    } else {
        ct_weight = 0.40;
    }

    CFNumberRef weight_num = CFNumberCreate(kCFAllocatorDefault, kCFNumberDoubleType, &ct_weight);
    if (weight_num) {
        const void *trait_keys[1] = { kCTFontWeightTrait };
        const void *trait_vals[1] = { weight_num };
        CFDictionaryRef traits = CFDictionaryCreate(
            kCFAllocatorDefault,
            trait_keys,
            trait_vals,
            1,
            &kCFTypeDictionaryKeyCallBacks,
            &kCFTypeDictionaryValueCallBacks
        );
        CFRelease(weight_num);
        if (traits) {
            const void *attr_keys[1] = { kCTFontTraitsAttribute };
            const void *attr_vals[1] = { traits };
            CFDictionaryRef attrs = CFDictionaryCreate(
                kCFAllocatorDefault,
                attr_keys,
                attr_vals,
                1,
                &kCFTypeDictionaryKeyCallBacks,
                &kCFTypeDictionaryValueCallBacks
            );
            CFRelease(traits);
            if (attrs) {
                CTFontDescriptorRef base_desc = CTFontCopyFontDescriptor(base);
                if (base_desc) {
                    CTFontDescriptorRef weighted_desc = CTFontDescriptorCreateCopyWithAttributes(base_desc, attrs);
                    CFRelease(base_desc);
                    if (weighted_desc) {
                        CTFontRef weighted = CTFontCreateCopyWithAttributes(base, 0.0, NULL, weighted_desc);
                        CFRelease(weighted_desc);
                        if (weighted) {
                            CFRelease(attrs);
                            CFRelease(base);
                            return weighted;
                        }
                    }
                }
                CFRelease(attrs);
            }
        }
    }

    if (weight >= 2) {
        CTFontRef emph = CTFontCreateUIFontForLanguage(kCTFontUIFontEmphasizedSystem, (CGFloat)font_size_px, g_locale_cf);
        if (emph) {
            CFRelease(base);
            return emph;
        }
    }
    return base;
}

static CTFontRef get_cached_ui_font(float font_size_px, uint8_t weight, bool is_mono) {
    for (int32_t i = 0; i < g_font_cache_count; ++i) {
        if (g_font_cache[i].weight == weight &&
            g_font_cache[i].is_mono == is_mono &&
            fabsf(g_font_cache[i].size_px - font_size_px) < 0.05f) {
            return g_font_cache[i].font;
        }
    }

    CTFontRef font = create_weighted_ui_font(font_size_px, weight, is_mono);
    if (!font) return NULL;

    if (g_font_cache_count < ZIUI_CT_FONT_CACHE_CAP) {
        g_font_cache[g_font_cache_count].size_px = font_size_px;
        g_font_cache[g_font_cache_count].weight = weight;
        g_font_cache[g_font_cache_count].is_mono = is_mono;
        g_font_cache[g_font_cache_count].font = font;
        g_font_cache_count++;
    } else {
        // Evict oldest slot
        CFRelease(g_font_cache[0].font);
        memmove(&g_font_cache[0], &g_font_cache[1], sizeof(CachedFont) * (ZIUI_CT_FONT_CACHE_CAP - 1));
        g_font_cache[ZIUI_CT_FONT_CACHE_CAP - 1].size_px = font_size_px;
        g_font_cache[ZIUI_CT_FONT_CACHE_CAP - 1].weight = weight;
        g_font_cache[ZIUI_CT_FONT_CACHE_CAP - 1].is_mono = is_mono;
        g_font_cache[ZIUI_CT_FONT_CACHE_CAP - 1].font = font;
    }
    return font;
}

void ziui_coretext_shutdown(void) {
    clear_font_cache();
    if (g_locale_cf) {
        CFRelease(g_locale_cf);
        g_locale_cf = NULL;
    }
    if (g_gray_space) {
        CGColorSpaceRelease(g_gray_space);
        g_gray_space = NULL;
    }
}

bool ziui_coretext_query_metrics(float font_size_px, uint8_t weight, bool is_mono, ZiuiMetrics *out_metrics) {
    if (!out_metrics || font_size_px <= 0.0f) return false;
    CTFontRef font = get_cached_ui_font(font_size_px, weight, is_mono);
    if (!font) return false;

    out_metrics->ascent_px = (float)CTFontGetAscent(font);
    out_metrics->descent_px = (float)CTFontGetDescent(font);
    out_metrics->cap_height_px = (float)CTFontGetCapHeight(font);
    return true;
}

bool ziui_coretext_rasterize_glyph(
    float font_size_px,
    uint8_t weight,
    bool is_mono,
    uint32_t codepoint,
    int32_t max_w,
    int32_t max_h,
    uint8_t *out_gray_pixels,
    ZiuiGlyphBitmapInfo *out_info
) {
    if (!out_gray_pixels || !out_info || max_w <= 0 || max_h <= 0 || font_size_px <= 0.0f) {
        return false;
    }
    memset(out_info, 0, sizeof(ZiuiGlyphBitmapInfo));

    CTFontRef base_font = get_cached_ui_font(font_size_px, weight, is_mono);
    if (!base_font) return false;

    UniChar utf16[2];
    CFIndex utf16_len = 0;
    if (codepoint <= 0xFFFF) {
        utf16[0] = (UniChar)codepoint;
        utf16_len = 1;
    } else if (codepoint <= 0x10FFFF) {
        uint32_t cp = codepoint - 0x10000;
        utf16[0] = (UniChar)(0xD800 + (cp >> 10));
        utf16[1] = (UniChar)(0xDC00 + (cp & 0x3FF));
        utf16_len = 2;
    } else {
        return false;
    }

    CTFontRef font = base_font;
    bool release_fallback = false;
    CGGlyph glyphs[2] = { 0, 0 };

    // Fast path for base font (ASCII & Latin), fallback via CTFontCreateForString only when missing
    if (!CTFontGetGlyphsForCharacters(base_font, utf16, glyphs, utf16_len)) {
        CFStringRef cf_str = CFStringCreateWithCharacters(kCFAllocatorDefault, utf16, utf16_len);
        if (cf_str) {
            CTFontRef fallback = g_locale_cf
                ? CTFontCreateForStringWithLanguage(base_font, cf_str, CFRangeMake(0, utf16_len), g_locale_cf)
                : CTFontCreateForString(base_font, cf_str, CFRangeMake(0, utf16_len));
            CFRelease(cf_str);
            if (fallback) {
                font = fallback;
                release_fallback = true;
            }
        }
        if (!CTFontGetGlyphsForCharacters(font, utf16, glyphs, utf16_len)) {
            if (release_fallback) CFRelease(font);
            return false;
        }
    }

    CGGlyph glyph = glyphs[0];
    CGSize advance = CGSizeZero;
    CTFontGetAdvancesForGlyphs(font, kCTFontOrientationHorizontal, &glyph, &advance, 1);
    out_info->advance_x_px = (float)advance.width;

    CGRect bbox = CGRectZero;
    CTFontGetBoundingRectsForGlyphs(font, kCTFontOrientationHorizontal, &glyph, &bbox, 1);
    if (bbox.size.width <= 0.0 || bbox.size.height <= 0.0) {
        if (release_fallback) CFRelease(font);
        return true;
    }

    const float min_x = floorf((float)bbox.origin.x) - 1.0f;
    const float min_y = floorf((float)bbox.origin.y) - 1.0f;
    const float max_x = ceilf((float)(bbox.origin.x + bbox.size.width)) + 1.0f;
    const float max_y = ceilf((float)(bbox.origin.y + bbox.size.height)) + 1.0f;

    int32_t gw = (int32_t)(max_x - min_x);
    int32_t gh = (int32_t)(max_y - min_y);
    if (gw <= 0 || gh <= 0 || gw > max_w || gh > max_h) {
        if (release_fallback) CFRelease(font);
        return false;
    }

    memset(out_gray_pixels, 0, (size_t)gw * (size_t)gh);

    CGColorSpaceRef color_space = get_gray_space();
    if (!color_space) {
        if (release_fallback) CFRelease(font);
        return false;
    }

    CGContextRef ctx = CGBitmapContextCreate(
        out_gray_pixels,
        (size_t)gw,
        (size_t)gh,
        8,
        (size_t)gw,
        color_space,
        kCGImageAlphaNone
    );
    if (!ctx) {
        if (release_fallback) CFRelease(font);
        return false;
    }

    CGContextSetAllowsAntialiasing(ctx, true);
    CGContextSetShouldAntialias(ctx, true);
    CGContextSetAllowsFontSmoothing(ctx, true);
    CGContextSetShouldSmoothFonts(ctx, false);
    CGContextSetAllowsFontSubpixelPositioning(ctx, true);
    CGContextSetShouldSubpixelPositionFonts(ctx, true);
    CGContextSetGrayFillColor(ctx, 1.0, 1.0);

    const CGPoint pos = CGPointMake((CGFloat)(-min_x), (CGFloat)(-min_y));
    CTFontDrawGlyphs(font, &glyph, &pos, 1, ctx);
    CGContextRelease(ctx);

    if (release_fallback) CFRelease(font);

    out_info->width = gw;
    out_info->height = gh;
    out_info->bearing_x_px = min_x;
    out_info->bearing_y_px = max_y;
    return true;
}
