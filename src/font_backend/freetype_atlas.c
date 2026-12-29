#include <fontconfig/fontconfig.h>
#include <ft2build.h>
#include FT_FREETYPE_H
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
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

#define ZIUI_FT_FACE_CACHE_CAP 24
#define ZIUI_FT_WEIGHT_COUNT 4

typedef struct CachedFace {
    char path[512];
    int face_index;
    FT_Face face;
} CachedFace;

static FT_Library g_ft = NULL;
static bool g_fc_inited = false;
static CachedFace g_faces[ZIUI_FT_FACE_CACHE_CAP];
static int32_t g_face_count = 0;
static char g_default_font_path[2][ZIUI_FT_WEIGHT_COUNT][512];
static int g_default_font_index[2][ZIUI_FT_WEIGHT_COUNT];
static bool g_default_font_resolved[2][ZIUI_FT_WEIGHT_COUNT];
static char g_locale[32];

static void clear_face_cache(void) {
    for (int32_t i = 0; i < g_face_count; ++i) {
        if (g_faces[i].face) {
            FT_Done_Face(g_faces[i].face);
            g_faces[i].face = NULL;
        }
    }
    g_face_count = 0;
    for (int m = 0; m < 2; ++m) {
        for (int i = 0; i < ZIUI_FT_WEIGHT_COUNT; ++i) {
            g_default_font_index[m][i] = 0;
            g_default_font_resolved[m][i] = false;
        }
    }
}

void ziui_freetype_set_locale(const char *locale) {
    size_t j = 0;
    if (locale) {
        for (size_t i = 0; locale[i] != '\0' && j + 1 < sizeof(g_locale); ++i) {
            char c = locale[i];
            g_locale[j++] = (c == '_') ? '-' : c;
        }
    }
    g_locale[j] = '\0';
    clear_face_cache();
}

static bool ensure_ft(void) {
    if (g_ft) return true;
    return FT_Init_FreeType(&g_ft) == 0;
}

static int weight_to_fc(uint8_t weight) {
    switch (weight) {
        case 1: return FC_WEIGHT_MEDIUM;
        case 2: return FC_WEIGHT_DEMIBOLD;
        case 3: return FC_WEIGHT_BOLD;
        default: return FC_WEIGHT_REGULAR;
    }
}

static bool resolve_linux_font_for_codepoint(uint32_t codepoint, uint8_t weight, bool is_mono, char *out_path, size_t out_cap, int *out_index) {
    int m = is_mono ? 1 : 0;
    uint8_t w = (weight < ZIUI_FT_WEIGHT_COUNT) ? weight : 0;
    if (out_index) *out_index = 0;
    if (codepoint == 0 && g_default_font_resolved[m][w]) {
        snprintf(out_path, out_cap, "%s", g_default_font_path[m][w]);
        if (out_index) *out_index = g_default_font_index[m][w];
        return true;
    }

    if (!g_fc_inited) {
        g_fc_inited = FcInit() != 0;
    }
    if (g_fc_inited) {
        FcPattern *pattern = FcNameParse((const FcChar8 *)(m ? "monospace" : "sans-serif"));
        if (pattern) {
            FcPatternAddInteger(pattern, FC_WEIGHT, weight_to_fc(w));
            if (g_locale[0] != '\0') {
                FcPatternAddString(pattern, FC_LANG, (const FcChar8 *)g_locale);
            }
            if (codepoint != 0) {
                FcCharSet *cs = FcCharSetCreate();
                FcCharSetAddChar(cs, (FcChar32)codepoint);
                FcPatternAddCharSet(pattern, FC_CHARSET, cs);
                FcCharSetDestroy(cs);
            }
            FcConfigSubstitute(NULL, pattern, FcMatchPattern);
            FcDefaultSubstitute(pattern);
            FcResult result = FcResultNoMatch;
            FcPattern *match = FcFontMatch(NULL, pattern, &result);
            if (match) {
                FcChar8 *file = NULL;
                if (FcPatternGetString(match, FC_FILE, 0, &file) == FcResultMatch && file) {
                    int face_idx = 0;
                    if (FcPatternGetInteger(match, FC_INDEX, 0, &face_idx) != FcResultMatch || face_idx < 0) {
                        face_idx = 0;
                    }
                    snprintf(out_path, out_cap, "%s", (const char *)file);
                    if (out_index) *out_index = face_idx;
                    if (codepoint == 0) {
                        snprintf(g_default_font_path[m][w], sizeof(g_default_font_path[m][w]), "%s", (const char *)file);
                        g_default_font_index[m][w] = face_idx;
                        g_default_font_resolved[m][w] = true;
                    }
                    FcPatternDestroy(match);
                    FcPatternDestroy(pattern);
                    return true;
                }
                FcPatternDestroy(match);
            }
            FcPatternDestroy(pattern);
        }
    }

    static const char *mono_bold_fallbacks[4] = {
        "/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf",
        "/usr/share/fonts/TTF/DejaVuSansMono-Bold.ttf",
        "/usr/share/fonts/noto/NotoSansMono-Bold.ttf",
        "/usr/share/fonts/truetype/liberation/LiberationMono-Bold.ttf",
    };
    static const char *mono_fallbacks[4] = {
        "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf",
        "/usr/share/fonts/TTF/DejaVuSansMono.ttf",
        "/usr/share/fonts/noto/NotoSansMono-Regular.ttf",
        "/usr/share/fonts/truetype/liberation/LiberationMono-Regular.ttf",
    };
    static const char *bold_fallbacks[4] = {
        "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
        "/usr/share/fonts/TTF/DejaVuSans-Bold.ttf",
        "/usr/share/fonts/noto/NotoSans-Bold.ttf",
        "/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf",
    };
    static const char *regular_fallbacks[4] = {
        "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
        "/usr/share/fonts/TTF/DejaVuSans.ttf",
        "/usr/share/fonts/noto/NotoSans-Regular.ttf",
        "/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf",
    };
    const char **lists[3];
    size_t list_count = 0;
    if (m) {
        if (w >= 2) {
            lists[list_count++] = mono_bold_fallbacks;
        }
        lists[list_count++] = mono_fallbacks;
    } else if (w >= 2) {
        lists[list_count++] = bold_fallbacks;
    }
    lists[list_count++] = regular_fallbacks;
    for (size_t l = 0; l < list_count; ++l) {
        for (size_t i = 0; i < 4; ++i) {
            FILE *f = fopen(lists[l][i], "rb");
            if (f) {
                fclose(f);
                snprintf(out_path, out_cap, "%s", lists[l][i]);
                if (out_index) *out_index = 0;
                if (codepoint == 0) {
                    snprintf(g_default_font_path[m][w], sizeof(g_default_font_path[m][w]), "%s", lists[l][i]);
                    g_default_font_index[m][w] = 0;
                    g_default_font_resolved[m][w] = true;
                }
                return true;
            }
        }
    }
    return false;
}

static FT_Face get_cached_face(const char *path, int face_index) {
    if (!ensure_ft() || !path || path[0] == '\0') return NULL;
    if (face_index < 0) face_index = 0;
    for (int32_t i = 0; i < g_face_count; ++i) {
        if (g_faces[i].face_index == face_index && strcmp(g_faces[i].path, path) == 0) {
            return g_faces[i].face;
        }
    }

    FT_Face face = NULL;
    if (FT_New_Face(g_ft, path, (FT_Long)face_index, &face) != 0) return NULL;

    if (g_face_count < ZIUI_FT_FACE_CACHE_CAP) {
        snprintf(g_faces[g_face_count].path, sizeof(g_faces[g_face_count].path), "%s", path);
        g_faces[g_face_count].face_index = face_index;
        g_faces[g_face_count].face = face;
        g_face_count++;
    } else {
        FT_Done_Face(g_faces[0].face);
        memmove(&g_faces[0], &g_faces[1], sizeof(CachedFace) * (ZIUI_FT_FACE_CACHE_CAP - 1));
        snprintf(g_faces[ZIUI_FT_FACE_CACHE_CAP - 1].path, sizeof(g_faces[ZIUI_FT_FACE_CACHE_CAP - 1].path), "%s", path);
        g_faces[ZIUI_FT_FACE_CACHE_CAP - 1].face_index = face_index;
        g_faces[ZIUI_FT_FACE_CACHE_CAP - 1].face = face;
    }
    return face;
}

void ziui_freetype_shutdown(void) {
    clear_face_cache();
    g_locale[0] = '\0';
    if (g_ft) {
        FT_Done_FreeType(g_ft);
        g_ft = NULL;
    }
}

static void set_face_size_px(FT_Face face, float font_size_px) {
    FT_F26Dot6 size_26_6 = (FT_F26Dot6)lroundf(font_size_px * 64.0f);
    if (size_26_6 < 64) size_26_6 = 64;
    if (FT_Set_Char_Size(face, 0, size_26_6, 72, 72) != 0) {
        FT_Set_Pixel_Sizes(face, 0, (FT_UInt)lroundf(font_size_px));
    }
}

bool ziui_freetype_query_metrics(float font_size_px, uint8_t weight, bool is_mono, ZiuiMetrics *out_metrics) {
    if (!out_metrics || font_size_px <= 0.0f) return false;

    char font_path[512];
    int face_index = 0;
    if (!resolve_linux_font_for_codepoint(0, weight, is_mono, font_path, sizeof(font_path), &face_index)) return false;
    FT_Face face = get_cached_face(font_path, face_index);
    if (!face) return false;

    set_face_size_px(face, font_size_px);
    const float ascent = (float)face->size->metrics.ascender / 64.0f;
    const float descent = -(float)face->size->metrics.descender / 64.0f;
    out_metrics->ascent_px = ascent;
    out_metrics->descent_px = descent;
    out_metrics->cap_height_px = ascent * 0.72f;

    if (FT_Load_Char(face, 'H', FT_LOAD_DEFAULT | FT_LOAD_TARGET_LIGHT) == 0) {
        const float h_height = (float)face->glyph->metrics.height / 64.0f;
        if (h_height > 0.0f) {
            out_metrics->cap_height_px = h_height;
        }
    }
    return true;
}

float ziui_freetype_query_kerning(
    float font_size_px,
    uint8_t weight,
    bool is_mono,
    uint32_t left_cp,
    uint32_t right_cp
) {
    if (is_mono || font_size_px <= 0.0f || left_cp == 0 || right_cp == 0) return 0.0f;

    char font_path[512];
    int face_index = 0;
    if (!resolve_linux_font_for_codepoint(0, weight, false, font_path, sizeof(font_path), &face_index)) return 0.0f;
    FT_Face face = get_cached_face(font_path, face_index);
    if (!face || !FT_HAS_KERNING(face)) return 0.0f;

    FT_UInt left_idx = FT_Get_Char_Index(face, (FT_ULong)left_cp);
    FT_UInt right_idx = FT_Get_Char_Index(face, (FT_ULong)right_cp);
    if (left_idx == 0 || right_idx == 0) return 0.0f;

    set_face_size_px(face, font_size_px);
    FT_Vector delta = {0, 0};
    if (FT_Get_Kerning(face, left_idx, right_idx, FT_KERNING_UNFITTED, &delta) != 0) {
        return 0.0f;
    }
    return (float)delta.x / 64.0f;
}

bool ziui_freetype_rasterize_glyph(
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

    char font_path[512];
    int face_index = 0;
    FT_Face face = NULL;

    // Fast path: try default face for the requested family/weight first (avoids Fontconfig query for ASCII/Latin)
    if (resolve_linux_font_for_codepoint(0, weight, is_mono, font_path, sizeof(font_path), &face_index)) {
        FT_Face def_face = get_cached_face(font_path, face_index);
        if (def_face && FT_Get_Char_Index(def_face, (FT_ULong)codepoint) != 0) {
            face = def_face;
        }
    }
    if (!face) {
        if (!resolve_linux_font_for_codepoint(codepoint, weight, is_mono, font_path, sizeof(font_path), &face_index)) {
            return false;
        }
        face = get_cached_face(font_path, face_index);
        if (!face) return false;
    }

    set_face_size_px(face, font_size_px);
    if (FT_Load_Char(face, (FT_ULong)codepoint, FT_LOAD_RENDER | FT_LOAD_TARGET_LIGHT) != 0) {
        return false;
    }

    FT_GlyphSlot slot = face->glyph;
    FT_Bitmap *bmp = &slot->bitmap;
    if (slot->linearHoriAdvance > 0) {
        out_info->advance_x_px = (float)slot->linearHoriAdvance / 65536.0f;
    } else {
        out_info->advance_x_px = (float)slot->advance.x / 64.0f;
    }

    const int32_t gw = (int32_t)bmp->width;
    const int32_t gh = (int32_t)bmp->rows;
    if (gw > 0 && gh > 0 && bmp->buffer) {
        if (gw > max_w || gh > max_h) return false;
        for (int32_t row = 0; row < gh; ++row) {
            const uint8_t *src = bmp->buffer + (size_t)row * (size_t)bmp->pitch;
            uint8_t *dst = out_gray_pixels + (size_t)row * (size_t)gw;
            memcpy(dst, src, (size_t)gw);
        }
        out_info->width = gw;
        out_info->height = gh;
        out_info->bearing_x_px = (float)slot->bitmap_left;
        out_info->bearing_y_px = (float)slot->bitmap_top;
    }
    return true;
}
