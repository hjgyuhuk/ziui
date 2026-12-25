#define _POSIX_C_SOURCE 200809L

#include <wayland-client.h>
#include <wayland-egl.h>
#include <EGL/egl.h>
#include <xkbcommon/xkbcommon.h>
#include "wayland_protocols.h"

#include <errno.h>
#include <fcntl.h>
#include <linux/input-event-codes.h>
#include <math.h>
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

/* Fallback EGL 1.5 core profile constants for older <EGL/egl.h> headers */
#ifndef EGL_CONTEXT_MAJOR_VERSION
#define EGL_CONTEXT_MAJOR_VERSION 0x3098
#endif
#ifndef EGL_CONTEXT_MINOR_VERSION
#define EGL_CONTEXT_MINOR_VERSION 0x30FB
#endif
#ifndef EGL_CONTEXT_OPENGL_PROFILE_MASK
#define EGL_CONTEXT_OPENGL_PROFILE_MASK 0x30FD
#endif
#ifndef EGL_CONTEXT_OPENGL_CORE_PROFILE_BIT
#define EGL_CONTEXT_OPENGL_CORE_PROFILE_BIT 0x00000001
#endif

/* Event kind constants matching window.EventType */
enum {
    ZIUI_EV_INVALID = 0,
    ZIUI_EV_MOUSE_MOVE = 1,
    ZIUI_EV_MOUSE_DOWN = 2,
    ZIUI_EV_MOUSE_UP = 3,
    ZIUI_EV_MOUSE_SCROLL = 4,
    ZIUI_EV_KEY_DOWN = 5,
    ZIUI_EV_KEY_UP = 6,
    ZIUI_EV_CHAR = 7,
    ZIUI_EV_CLIPBOARD_PASTED = 8,
    ZIUI_EV_RESIZED = 9,
    ZIUI_EV_FILES_DROPPED = 10,
    ZIUI_EV_QUIT_REQUESTED = 11,
};

/* Mouse button constants matching window.MouseButton */
enum {
    ZIUI_BTN_INVALID = 0,
    ZIUI_BTN_LEFT = 1,
    ZIUI_BTN_RIGHT = 2,
    ZIUI_BTN_MIDDLE = 3,
};

/* Cursor shape constants matching window.CursorShape */
enum {
    ZIUI_CURSOR_DEFAULT = 0,
    ZIUI_CURSOR_POINTER = 1,
    ZIUI_CURSOR_TEXT = 2,
    ZIUI_CURSOR_EW_RESIZE = 3,
    ZIUI_CURSOR_NS_RESIZE = 4,
};

/* Modifier bits matching window.Modifiers */
enum {
    ZIUI_MOD_SHIFT = 1 << 0,
    ZIUI_MOD_CTRL = 1 << 1,
    ZIUI_MOD_ALT = 1 << 2,
    ZIUI_MOD_SUPER = 1 << 3,
};

/* Key code constants matching window.KeyCode */
enum {
    ZIUI_KEY_INVALID = 0,
    ZIUI_KEY_SPACE = 1,
    ZIUI_KEY_APOSTROPHE = 2,
    ZIUI_KEY_COMMA = 3,
    ZIUI_KEY_MINUS = 4,
    ZIUI_KEY_PERIOD = 5,
    ZIUI_KEY_SLASH = 6,
    ZIUI_KEY_0 = 7,
    ZIUI_KEY_1 = 8,
    ZIUI_KEY_2 = 9,
    ZIUI_KEY_3 = 10,
    ZIUI_KEY_4 = 11,
    ZIUI_KEY_5 = 12,
    ZIUI_KEY_6 = 13,
    ZIUI_KEY_7 = 14,
    ZIUI_KEY_8 = 15,
    ZIUI_KEY_9 = 16,
    ZIUI_KEY_SEMICOLON = 17,
    ZIUI_KEY_EQUAL = 18,
    ZIUI_KEY_A = 19,
    ZIUI_KEY_B = 20,
    ZIUI_KEY_C = 21,
    ZIUI_KEY_D = 22,
    ZIUI_KEY_E = 23,
    ZIUI_KEY_F = 24,
    ZIUI_KEY_G = 25,
    ZIUI_KEY_H = 26,
    ZIUI_KEY_I = 27,
    ZIUI_KEY_J = 28,
    ZIUI_KEY_K = 29,
    ZIUI_KEY_L = 30,
    ZIUI_KEY_M = 31,
    ZIUI_KEY_N = 32,
    ZIUI_KEY_O = 33,
    ZIUI_KEY_P = 34,
    ZIUI_KEY_Q = 35,
    ZIUI_KEY_R = 36,
    ZIUI_KEY_S = 37,
    ZIUI_KEY_T = 38,
    ZIUI_KEY_U = 39,
    ZIUI_KEY_V = 40,
    ZIUI_KEY_W = 41,
    ZIUI_KEY_X = 42,
    ZIUI_KEY_Y = 43,
    ZIUI_KEY_Z = 44,
    ZIUI_KEY_LEFT_BRACKET = 45,
    ZIUI_KEY_BACKSLASH = 46,
    ZIUI_KEY_RIGHT_BRACKET = 47,
    ZIUI_KEY_GRAVE_ACCENT = 48,
    ZIUI_KEY_ESCAPE = 49,
    ZIUI_KEY_ENTER = 50,
    ZIUI_KEY_TAB = 51,
    ZIUI_KEY_BACKSPACE = 52,
    ZIUI_KEY_INSERT = 53,
    ZIUI_KEY_DELETE = 54,
    ZIUI_KEY_RIGHT = 55,
    ZIUI_KEY_LEFT = 56,
    ZIUI_KEY_DOWN = 57,
    ZIUI_KEY_UP = 58,
    ZIUI_KEY_PAGE_UP = 59,
    ZIUI_KEY_PAGE_DOWN = 60,
    ZIUI_KEY_HOME = 61,
    ZIUI_KEY_END = 62,
    ZIUI_KEY_KP_ENTER = 63,
    ZIUI_KEY_KP_ADD = 64,
    ZIUI_KEY_KP_SUBTRACT = 65,
    ZIUI_KEY_F1 = 66,
    ZIUI_KEY_F2 = 67,
    ZIUI_KEY_F3 = 68,
    ZIUI_KEY_F4 = 69,
    ZIUI_KEY_F5 = 70,
    ZIUI_KEY_F6 = 71,
    ZIUI_KEY_F7 = 72,
    ZIUI_KEY_F8 = 73,
    ZIUI_KEY_F9 = 74,
    ZIUI_KEY_F10 = 75,
    ZIUI_KEY_F11 = 76,
    ZIUI_KEY_F12 = 77,
};

typedef struct {
    int32_t kind;
    float mouse_x;
    float mouse_y;
    float scroll_x;
    float scroll_y;
    int32_t mouse_button;
    int32_t key_code;
    uint32_t char_code;
    uint8_t key_repeat;
    uint8_t modifiers;
    uint8_t _pad[2];
    int32_t fb_w;
    int32_t fb_h;
    float dpi_scale;
} ZiuiWlEvent;

typedef struct {
    void (*init_cb)(void);
    void (*frame_cb)(void);
    void (*event_cb)(const ZiuiWlEvent *ev);
    void (*cleanup_cb)(void);
    bool (*needs_redraw_cb)(void);
    int32_t width;
    int32_t height;
    int32_t sample_count;
    bool depth_enabled;
    bool high_dpi;
    bool enable_clipboard;
    const char *window_title;
} ZiuiWlDesc;

#define ZIUI_CLIP_BUF_CAP 65536
#define ZIUI_IME_BUF_CAP 512

typedef struct ZiuiOfferMeta {
    struct wl_data_offer *offer;
    int mime_rank; /* 3=text/plain;charset=utf-8, 2=UTF8_STRING, 1=text/plain */
    const char *best_mime;
    struct ZiuiOfferMeta *next;
} ZiuiOfferMeta;

typedef struct {
    ZiuiWlDesc desc;
    bool running;
    bool initialized;
    bool quit_requested;

    /* Wayland core & globals */
    struct wl_display *display;
    struct wl_registry *registry;
    struct wl_compositor *compositor;
    uint32_t compositor_version;
    struct wl_seat *seat;
    uint32_t seat_version;
    struct wl_pointer *pointer;
    struct wl_keyboard *keyboard;
    struct wl_data_device_manager *data_device_manager;
    struct wl_data_device *data_device;

    /* Protocols */
    struct xdg_wm_base *xdg_wm_base;
    struct zxdg_decoration_manager_v1 *decoration_manager;
    struct wp_fractional_scale_manager_v1 *fractional_scale_manager;
    struct wp_viewporter *viewporter;
    struct wp_cursor_shape_manager_v1 *cursor_shape_manager;
    struct zwp_text_input_manager_v3 *text_input_manager;

    /* Surface & window */
    struct wl_surface *surface;
    struct xdg_surface *xdg_surface;
    struct xdg_toplevel *xdg_toplevel;
    struct zxdg_toplevel_decoration_v1 *toplevel_decoration;
    struct wp_fractional_scale_v1 *fractional_scale;
    struct wp_viewport *viewport;
    struct wp_cursor_shape_device_v1 *cursor_shape_device;
    struct zwp_text_input_v3 *text_input;
    struct wl_callback *frame_callback;

    /* Geometry & scaling */
    int32_t logical_w;
    int32_t logical_h;
    int32_t pending_w;
    int32_t pending_h;
    int32_t fb_w;
    int32_t fb_h;
    int32_t buffer_scale;
    float dpi_scale;
    bool configured;
    bool use_fractional_scale;
    bool use_csd;
    bool is_maximized;
    uint32_t csd_hover_edge;

    /* EGL */
    EGLDisplay egl_display;
    EGLConfig egl_config;
    EGLContext egl_context;
    EGLSurface egl_surface;
    struct wl_egl_window *egl_window;
    int32_t actual_sample_count;
    bool actual_depth_enabled;

    /* Frame pacing & timing */
    bool frame_dirty;
    bool frame_callback_pending;
    bool want_next_frame;
    int64_t last_frame_ns;
    double frame_duration_sec;

    /* Pointer & cursor */
    bool pointer_focused;
    uint32_t pointer_enter_serial;
    uint32_t last_input_serial;
    uint32_t last_pointer_button_serial;
    float mouse_x;
    float mouse_y;
    float pending_scroll_x;
    float pending_scroll_y;
    bool has_pending_scroll;
    int32_t cursor_shape;

    /* Keyboard & XKB */
    bool keyboard_focused;
    struct xkb_context *xkb_ctx;
    struct xkb_keymap *xkb_keymap;
    struct xkb_state *xkb_state;
    uint8_t modifiers;
    int32_t repeat_rate;
    int32_t repeat_delay_ms;
    bool repeat_active;
    uint32_t repeat_xkb_code;
    int32_t repeat_key_code;
    int64_t repeat_next_ms;

    /* Clipboard & DnD */
    ZiuiOfferMeta *offers;
    struct wl_data_offer *selection_offer;
    struct wl_data_offer *dnd_offer;
    const char *selection_mime;
    struct wl_data_source *data_source;
    char clip_read_buf[ZIUI_CLIP_BUF_CAP];
    size_t clip_read_len;
    char clip_write_buf[ZIUI_CLIP_BUF_CAP];
    size_t clip_write_len;

    /* IME (zwp_text_input_v3) */
    bool ime_entered;
    bool ime_enabled;
    bool ime_requested_active;
    int32_t ime_rect_x;
    int32_t ime_rect_y;
    int32_t ime_rect_w;
    int32_t ime_rect_h;
    bool ime_rect_valid;

    char ime_pending_preedit[ZIUI_IME_BUF_CAP];
    size_t ime_pending_preedit_len;
    bool ime_pending_has_preedit;
    char ime_pending_commit[ZIUI_IME_BUF_CAP];
    size_t ime_pending_commit_len;
    bool ime_pending_has_commit;

    char ime_ready_preedit[ZIUI_IME_BUF_CAP];
    size_t ime_ready_preedit_len;
    char ime_ready_commit[ZIUI_IME_BUF_CAP];
    size_t ime_ready_commit_len;
} ZiuiWlState;

static ZiuiWlState g_wl = {
    .logical_w = 960,
    .logical_h = 600,
    .fb_w = 960,
    .fb_h = 600,
    .buffer_scale = 1,
    .dpi_scale = 1.0f,
    .actual_sample_count = 1,
    .actual_depth_enabled = true,
    .frame_duration_sec = 1.0 / 60.0,
    .repeat_rate = 25,
    .repeat_delay_ms = 500,
};

/* ---------- Time & UTF-8 helpers ---------- */

static int64_t monotonic_now_ns(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (int64_t)ts.tv_sec * 1000000000LL + (int64_t)ts.tv_nsec;
}

static int64_t monotonic_now_ms(void) {
    return monotonic_now_ns() / 1000000LL;
}

static size_t clamp_utf8_len(const char *utf8, size_t len, size_t max_len) {
    if (len <= max_len) return len;
    size_t n = max_len;
    while (n > 0 && (((uint8_t)utf8[n]) & 0xC0) == 0x80) {
        n--;
    }
    return n;
}

static size_t trim_incomplete_utf8_tail(const char *utf8, size_t len) {
    if (len == 0) return 0;
    size_t i = len;
    size_t cont = 0;
    while (i > 0 && cont < 3 && (((uint8_t)utf8[i - 1]) & 0xC0) == 0x80) {
        i--;
        cont++;
    }
    if (i == 0) return 0;
    uint8_t lead = (uint8_t)utf8[i - 1];
    size_t expected = 0;
    if ((lead & 0x80) == 0x00) {
        expected = 1;
    } else if ((lead & 0xE0) == 0xC0) {
        expected = 2;
    } else if ((lead & 0xF0) == 0xE0) {
        expected = 3;
    } else if ((lead & 0xF8) == 0xF0) {
        expected = 4;
    } else {
        return i - 1;
    }
    size_t actual = len - (i - 1);
    if (actual < expected) {
        return i - 1;
    }
    return len;
}

static void emit_event(ZiuiWlState *st, const ZiuiWlEvent *ev) {
    st->frame_dirty = true;
    if (st->initialized && st->desc.event_cb) {
        st->desc.event_cb(ev);
    }
}

static ZiuiWlEvent make_base_event(const ZiuiWlState *st, int32_t kind) {
    ZiuiWlEvent ev;
    memset(&ev, 0, sizeof(ev));
    ev.kind = kind;
    ev.mouse_x = st->mouse_x;
    ev.mouse_y = st->mouse_y;
    ev.modifiers = st->modifiers;
    ev.fb_w = st->fb_w;
    ev.fb_h = st->fb_h;
    ev.dpi_scale = st->dpi_scale;
    return ev;
}

/* ---------- Geometry & Scaling ---------- */

static void update_surface_geometry(ZiuiWlState *st, bool emit_resize) {
    if (st->logical_w < 1) st->logical_w = 1;
    if (st->logical_h < 1) st->logical_h = 1;
    if (st->dpi_scale < 1.0f) st->dpi_scale = 1.0f;

    int32_t new_fb_w = (int32_t)lroundf((float)st->logical_w * st->dpi_scale);
    int32_t new_fb_h = (int32_t)lroundf((float)st->logical_h * st->dpi_scale);
    if (new_fb_w < 1) new_fb_w = 1;
    if (new_fb_h < 1) new_fb_h = 1;

    if (st->use_fractional_scale && st->viewport) {
        wp_viewport_set_destination(st->viewport, st->logical_w, st->logical_h);
    } else if (st->surface && st->buffer_scale >= 1) {
        wl_surface_set_buffer_scale(st->surface, st->buffer_scale);
    }

    bool changed = (new_fb_w != st->fb_w) || (new_fb_h != st->fb_h);
    st->fb_w = new_fb_w;
    st->fb_h = new_fb_h;

    if (st->egl_window && changed) {
        wl_egl_window_resize(st->egl_window, st->fb_w, st->fb_h, 0, 0);
    }

    if (changed) {
        st->frame_dirty = true;
        if (emit_resize && st->initialized) {
            ZiuiWlEvent ev = make_base_event(st, ZIUI_EV_RESIZED);
            emit_event(st, &ev);
        }
    }
}

/* ---------- Cursor Shape ---------- */

static uint32_t hit_test_csd_resize_edge(const ZiuiWlState *st, float x, float y) {
    if (!st->use_csd || st->is_maximized) return XDG_TOPLEVEL_RESIZE_EDGE_NONE;
    const float border = 6.0f;
    const float w = (float)st->logical_w;
    const float h = (float)st->logical_h;
    if (w < border * 3.0f || h < border * 3.0f) return XDG_TOPLEVEL_RESIZE_EDGE_NONE;

    uint32_t edge = XDG_TOPLEVEL_RESIZE_EDGE_NONE;
    if (y < border) edge |= XDG_TOPLEVEL_RESIZE_EDGE_TOP;
    else if (y > h - border) edge |= XDG_TOPLEVEL_RESIZE_EDGE_BOTTOM;
    if (x < border) edge |= XDG_TOPLEVEL_RESIZE_EDGE_LEFT;
    else if (x > w - border) edge |= XDG_TOPLEVEL_RESIZE_EDGE_RIGHT;
    return edge;
}

static void apply_cursor_shape(ZiuiWlState *st) {
    if (!st->cursor_shape_device || !st->pointer_focused || st->pointer_enter_serial == 0) {
        return;
    }
    uint32_t wl_shape = WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_DEFAULT;
    if (st->csd_hover_edge != XDG_TOPLEVEL_RESIZE_EDGE_NONE) {
        switch (st->csd_hover_edge) {
            case XDG_TOPLEVEL_RESIZE_EDGE_TOP: wl_shape = WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_N_RESIZE; break;
            case XDG_TOPLEVEL_RESIZE_EDGE_BOTTOM: wl_shape = WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_S_RESIZE; break;
            case XDG_TOPLEVEL_RESIZE_EDGE_LEFT: wl_shape = WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_W_RESIZE; break;
            case XDG_TOPLEVEL_RESIZE_EDGE_RIGHT: wl_shape = WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_E_RESIZE; break;
            case XDG_TOPLEVEL_RESIZE_EDGE_TOP_LEFT: wl_shape = WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_NW_RESIZE; break;
            case XDG_TOPLEVEL_RESIZE_EDGE_TOP_RIGHT: wl_shape = WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_NE_RESIZE; break;
            case XDG_TOPLEVEL_RESIZE_EDGE_BOTTOM_LEFT: wl_shape = WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_SW_RESIZE; break;
            case XDG_TOPLEVEL_RESIZE_EDGE_BOTTOM_RIGHT: wl_shape = WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_SE_RESIZE; break;
            default: break;
        }
        wp_cursor_shape_device_v1_set_shape(st->cursor_shape_device, st->pointer_enter_serial, wl_shape);
        return;
    }
    switch (st->cursor_shape) {
        case ZIUI_CURSOR_POINTER:
            wl_shape = WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_POINTER;
            break;
        case ZIUI_CURSOR_TEXT:
            wl_shape = WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_TEXT;
            break;
        case ZIUI_CURSOR_EW_RESIZE:
            wl_shape = WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_EW_RESIZE;
            break;
        case ZIUI_CURSOR_NS_RESIZE:
            wl_shape = WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_NS_RESIZE;
            break;
        case ZIUI_CURSOR_DEFAULT:
        default:
            wl_shape = WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_DEFAULT;
            break;
    }
    wp_cursor_shape_device_v1_set_shape(st->cursor_shape_device, st->pointer_enter_serial, wl_shape);
}

/* ---------- XKB Key Mapping ---------- */

static int32_t map_xkb_keysym(xkb_keysym_t sym) {
    if (sym >= XKB_KEY_A && sym <= XKB_KEY_Z) {
        return ZIUI_KEY_A + (int32_t)(sym - XKB_KEY_A);
    }
    if (sym >= XKB_KEY_a && sym <= XKB_KEY_z) {
        return ZIUI_KEY_A + (int32_t)(sym - XKB_KEY_a);
    }
    if (sym >= XKB_KEY_0 && sym <= XKB_KEY_9) {
        return ZIUI_KEY_0 + (int32_t)(sym - XKB_KEY_0);
    }
    if (sym >= XKB_KEY_F1 && sym <= XKB_KEY_F12) {
        return ZIUI_KEY_F1 + (int32_t)(sym - XKB_KEY_F1);
    }

    switch (sym) {
        case XKB_KEY_space:        return ZIUI_KEY_SPACE;
        case XKB_KEY_apostrophe:
        case XKB_KEY_quotedbl:     return ZIUI_KEY_APOSTROPHE;
        case XKB_KEY_comma:
        case XKB_KEY_less:         return ZIUI_KEY_COMMA;
        case XKB_KEY_minus:
        case XKB_KEY_underscore:   return ZIUI_KEY_MINUS;
        case XKB_KEY_period:
        case XKB_KEY_greater:      return ZIUI_KEY_PERIOD;
        case XKB_KEY_slash:
        case XKB_KEY_question:     return ZIUI_KEY_SLASH;
        case XKB_KEY_semicolon:
        case XKB_KEY_colon:        return ZIUI_KEY_SEMICOLON;
        case XKB_KEY_equal:
        case XKB_KEY_plus:         return ZIUI_KEY_EQUAL;
        case XKB_KEY_bracketleft:
        case XKB_KEY_braceleft:    return ZIUI_KEY_LEFT_BRACKET;
        case XKB_KEY_backslash:
        case XKB_KEY_bar:          return ZIUI_KEY_BACKSLASH;
        case XKB_KEY_bracketright:
        case XKB_KEY_braceright:   return ZIUI_KEY_RIGHT_BRACKET;
        case XKB_KEY_grave:
        case XKB_KEY_asciitilde:   return ZIUI_KEY_GRAVE_ACCENT;
        case XKB_KEY_Escape:       return ZIUI_KEY_ESCAPE;
        case XKB_KEY_Return:       return ZIUI_KEY_ENTER;
        case XKB_KEY_Tab:
        case XKB_KEY_ISO_Left_Tab: return ZIUI_KEY_TAB;
        case XKB_KEY_BackSpace:    return ZIUI_KEY_BACKSPACE;
        case XKB_KEY_Insert:       return ZIUI_KEY_INSERT;
        case XKB_KEY_Delete:       return ZIUI_KEY_DELETE;
        case XKB_KEY_Right:
        case XKB_KEY_KP_Right:     return ZIUI_KEY_RIGHT;
        case XKB_KEY_Left:
        case XKB_KEY_KP_Left:      return ZIUI_KEY_LEFT;
        case XKB_KEY_Down:
        case XKB_KEY_KP_Down:      return ZIUI_KEY_DOWN;
        case XKB_KEY_Up:
        case XKB_KEY_KP_Up:        return ZIUI_KEY_UP;
        case XKB_KEY_Page_Up:
        case XKB_KEY_KP_Page_Up:   return ZIUI_KEY_PAGE_UP;
        case XKB_KEY_Page_Down:
        case XKB_KEY_KP_Page_Down: return ZIUI_KEY_PAGE_DOWN;
        case XKB_KEY_Home:
        case XKB_KEY_KP_Home:      return ZIUI_KEY_HOME;
        case XKB_KEY_End:
        case XKB_KEY_KP_End:       return ZIUI_KEY_END;
        case XKB_KEY_KP_Enter:     return ZIUI_KEY_KP_ENTER;
        case XKB_KEY_KP_Add:       return ZIUI_KEY_KP_ADD;
        case XKB_KEY_KP_Subtract:  return ZIUI_KEY_KP_SUBTRACT;
        default:                   return ZIUI_KEY_INVALID;
    }
}

static int32_t resolve_key_code(const ZiuiWlState *st, uint32_t xkb_code) {
    if (!st->xkb_state || !st->xkb_keymap) return ZIUI_KEY_INVALID;

    /* Prefer unshifted level-0 keysym so Shift+A still reports ZIUI_KEY_A */
    xkb_layout_index_t layout = xkb_state_key_get_layout(st->xkb_state, xkb_code);
    const xkb_keysym_t *syms = NULL;
    int nsyms = xkb_keymap_key_get_syms_by_level(st->xkb_keymap, xkb_code, layout, 0, &syms);
    if (nsyms > 0 && syms != NULL) {
        int32_t mapped = map_xkb_keysym(syms[0]);
        if (mapped != ZIUI_KEY_INVALID) return mapped;
    }

    xkb_keysym_t sym = xkb_state_key_get_one_sym(st->xkb_state, xkb_code);
    return map_xkb_keysym(sym);
}

static void dispatch_key_press(ZiuiWlState *st, uint32_t xkb_code, int32_t key_code, bool is_repeat) {
    ZiuiWlEvent ev = make_base_event(st, ZIUI_EV_KEY_DOWN);
    ev.key_code = key_code;
    ev.key_repeat = is_repeat ? 1 : 0;
    emit_event(st, &ev);

    bool cmd_or_ctrl = (st->modifiers & (ZIUI_MOD_CTRL | ZIUI_MOD_SUPER)) != 0;
    if (cmd_or_ctrl) {
        if (key_code == ZIUI_KEY_V && st->desc.enable_clipboard) {
            ZiuiWlEvent pev = make_base_event(st, ZIUI_EV_CLIPBOARD_PASTED);
            emit_event(st, &pev);
        }
        return;
    }

    if (st->xkb_state) {
        uint32_t cp = xkb_state_key_get_utf32(st->xkb_state, xkb_code);
        if (cp >= 32 && cp != 0x7F && cp <= 0x10FFFF) {
            ZiuiWlEvent cev = make_base_event(st, ZIUI_EV_CHAR);
            cev.char_code = cp;
            cev.key_repeat = is_repeat ? 1 : 0;
            emit_event(st, &cev);
        }
    }
}

/* ---------- wl_pointer listener ---------- */

static void flush_pending_scroll(ZiuiWlState *st) {
    if (!st->has_pending_scroll) return;
    ZiuiWlEvent ev = make_base_event(st, ZIUI_EV_MOUSE_SCROLL);
    ev.scroll_x = st->pending_scroll_x;
    ev.scroll_y = st->pending_scroll_y;
    st->pending_scroll_x = 0.0f;
    st->pending_scroll_y = 0.0f;
    st->has_pending_scroll = false;
    emit_event(st, &ev);
}

static void pointer_enter(void *data, struct wl_pointer *pointer, uint32_t serial,
                          struct wl_surface *surface, wl_fixed_t sx, wl_fixed_t sy) {
    (void)pointer;
    ZiuiWlState *st = (ZiuiWlState *)data;
    if (surface != st->surface) return;
    st->pointer_focused = true;
    st->pointer_enter_serial = serial;
    st->mouse_x = (float)wl_fixed_to_double(sx);
    st->mouse_y = (float)wl_fixed_to_double(sy);
    st->csd_hover_edge = hit_test_csd_resize_edge(st, st->mouse_x, st->mouse_y);
    apply_cursor_shape(st);
    ZiuiWlEvent ev = make_base_event(st, ZIUI_EV_MOUSE_MOVE);
    emit_event(st, &ev);
}

static void pointer_leave(void *data, struct wl_pointer *pointer, uint32_t serial,
                          struct wl_surface *surface) {
    (void)pointer;
    (void)serial;
    (void)surface;
    ZiuiWlState *st = (ZiuiWlState *)data;
    st->pointer_focused = false;
    st->csd_hover_edge = XDG_TOPLEVEL_RESIZE_EDGE_NONE;
}

static void pointer_motion(void *data, struct wl_pointer *pointer, uint32_t time,
                           wl_fixed_t sx, wl_fixed_t sy) {
    (void)pointer;
    (void)time;
    ZiuiWlState *st = (ZiuiWlState *)data;
    st->mouse_x = (float)wl_fixed_to_double(sx);
    st->mouse_y = (float)wl_fixed_to_double(sy);
    uint32_t edge = hit_test_csd_resize_edge(st, st->mouse_x, st->mouse_y);
    if (edge != st->csd_hover_edge) {
        st->csd_hover_edge = edge;
        apply_cursor_shape(st);
    }
    ZiuiWlEvent ev = make_base_event(st, ZIUI_EV_MOUSE_MOVE);
    emit_event(st, &ev);
}

static void pointer_button(void *data, struct wl_pointer *pointer, uint32_t serial,
                           uint32_t time, uint32_t button, uint32_t state) {
    (void)pointer;
    (void)time;
    ZiuiWlState *st = (ZiuiWlState *)data;
    st->last_input_serial = serial;
    if (state == WL_POINTER_BUTTON_STATE_PRESSED) {
        st->last_pointer_button_serial = serial;
    }

    if (button == BTN_LEFT && state == WL_POINTER_BUTTON_STATE_PRESSED &&
        st->use_csd && !st->is_maximized && st->xdg_toplevel && st->seat) {
        uint32_t edge = hit_test_csd_resize_edge(st, st->mouse_x, st->mouse_y);
        if (edge != XDG_TOPLEVEL_RESIZE_EDGE_NONE) {
            xdg_toplevel_resize(st->xdg_toplevel, st->seat, serial, edge);
            wl_display_flush(st->display);
            return;
        }
    }

    int32_t btn = ZIUI_BTN_INVALID;
    if (button == BTN_LEFT) btn = ZIUI_BTN_LEFT;
    else if (button == BTN_RIGHT) btn = ZIUI_BTN_RIGHT;
    else if (button == BTN_MIDDLE) btn = ZIUI_BTN_MIDDLE;
    else return;

    ZiuiWlEvent ev = make_base_event(
        st,
        state == WL_POINTER_BUTTON_STATE_PRESSED ? ZIUI_EV_MOUSE_DOWN : ZIUI_EV_MOUSE_UP
    );
    ev.mouse_button = btn;
    emit_event(st, &ev);
}

static void pointer_axis(void *data, struct wl_pointer *pointer, uint32_t time,
                         uint32_t axis, wl_fixed_t value) {
    (void)pointer;
    (void)time;
    ZiuiWlState *st = (ZiuiWlState *)data;
    /* Wayland axis values are positive downward/rightward in surface-local pixels (~10-15 per step).
       ziui expects positive scroll_y for scrolling up, scaled to smooth scroll units. */
    float delta = -(float)wl_fixed_to_double(value) / 10.0f;
    if (axis == WL_POINTER_AXIS_VERTICAL_SCROLL) {
        st->pending_scroll_y += delta;
        st->has_pending_scroll = true;
    } else if (axis == WL_POINTER_AXIS_HORIZONTAL_SCROLL) {
        st->pending_scroll_x += delta;
        st->has_pending_scroll = true;
    }
    if (st->seat_version < 5) {
        flush_pending_scroll(st);
    }
}

static void pointer_frame(void *data, struct wl_pointer *pointer) {
    (void)pointer;
    ZiuiWlState *st = (ZiuiWlState *)data;
    flush_pending_scroll(st);
}

static void pointer_axis_source(void *data, struct wl_pointer *pointer, uint32_t source) {
    (void)data; (void)pointer; (void)source;
}

static void pointer_axis_stop(void *data, struct wl_pointer *pointer, uint32_t time, uint32_t axis) {
    (void)data; (void)pointer; (void)time; (void)axis;
}

static void pointer_axis_discrete(void *data, struct wl_pointer *pointer, uint32_t axis, int32_t discrete) {
    (void)data; (void)pointer; (void)axis; (void)discrete;
}

#ifdef WL_POINTER_AXIS_VALUE120_SINCE_VERSION
static void pointer_axis_value120(void *data, struct wl_pointer *pointer, uint32_t axis, int32_t value120) {
    (void)data; (void)pointer; (void)axis; (void)value120;
}
#endif

#ifdef WL_POINTER_AXIS_RELATIVE_DIRECTION_SINCE_VERSION
static void pointer_axis_relative_direction(void *data, struct wl_pointer *pointer, uint32_t axis, uint32_t dir) {
    (void)data; (void)pointer; (void)axis; (void)dir;
}
#endif

static const struct wl_pointer_listener g_pointer_listener = {
    .enter = pointer_enter,
    .leave = pointer_leave,
    .motion = pointer_motion,
    .button = pointer_button,
    .axis = pointer_axis,
    .frame = pointer_frame,
    .axis_source = pointer_axis_source,
    .axis_stop = pointer_axis_stop,
    .axis_discrete = pointer_axis_discrete,
#ifdef WL_POINTER_AXIS_VALUE120_SINCE_VERSION
    .axis_value120 = pointer_axis_value120,
#endif
#ifdef WL_POINTER_AXIS_RELATIVE_DIRECTION_SINCE_VERSION
    .axis_relative_direction = pointer_axis_relative_direction,
#endif
};

/* ---------- wl_keyboard listener ---------- */

static void keyboard_keymap(void *data, struct wl_keyboard *keyboard, uint32_t format,
                            int32_t fd, uint32_t size) {
    (void)keyboard;
    ZiuiWlState *st = (ZiuiWlState *)data;
    if (format != WL_KEYBOARD_KEYMAP_FORMAT_XKB_V1 || size == 0) {
        close(fd);
        return;
    }

    char *map_shm = (char *)mmap(NULL, size, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    if (map_shm == MAP_FAILED) return;

    if (!st->xkb_ctx) {
        st->xkb_ctx = xkb_context_new(XKB_CONTEXT_NO_FLAGS);
    }
    struct xkb_keymap *keymap = NULL;
    if (st->xkb_ctx) {
        keymap = xkb_keymap_new_from_string(
            st->xkb_ctx, map_shm, XKB_KEYMAP_FORMAT_TEXT_V1, XKB_KEYMAP_COMPILE_NO_FLAGS
        );
    }
    munmap(map_shm, size);

    if (!keymap) return;
    struct xkb_state *state = xkb_state_new(keymap);
    if (!state) {
        xkb_keymap_unref(keymap);
        return;
    }

    if (st->xkb_state) xkb_state_unref(st->xkb_state);
    if (st->xkb_keymap) xkb_keymap_unref(st->xkb_keymap);
    st->xkb_keymap = keymap;
    st->xkb_state = state;
}

static void keyboard_enter(void *data, struct wl_keyboard *keyboard, uint32_t serial,
                           struct wl_surface *surface, struct wl_array *keys) {
    (void)keyboard;
    (void)keys;
    ZiuiWlState *st = (ZiuiWlState *)data;
    if (surface != st->surface) return;
    st->keyboard_focused = true;
    st->last_input_serial = serial;
    st->frame_dirty = true;
}

static void keyboard_leave(void *data, struct wl_keyboard *keyboard, uint32_t serial,
                           struct wl_surface *surface) {
    (void)keyboard;
    (void)serial;
    (void)surface;
    ZiuiWlState *st = (ZiuiWlState *)data;
    st->keyboard_focused = false;
    st->repeat_active = false;
    st->modifiers = 0;
    st->frame_dirty = true;
}

static void keyboard_key(void *data, struct wl_keyboard *keyboard, uint32_t serial,
                         uint32_t time, uint32_t key, uint32_t state) {
    (void)keyboard;
    (void)time;
    ZiuiWlState *st = (ZiuiWlState *)data;
    st->last_input_serial = serial;

    uint32_t xkb_code = key + 8;
    int32_t key_code = resolve_key_code(st, xkb_code);

    if (state == WL_KEYBOARD_KEY_STATE_PRESSED) {
        dispatch_key_press(st, xkb_code, key_code, false);

        if (st->repeat_rate > 0 && st->xkb_keymap &&
            xkb_keymap_key_repeats(st->xkb_keymap, xkb_code)) {
            st->repeat_active = true;
            st->repeat_xkb_code = xkb_code;
            st->repeat_key_code = key_code;
            int32_t delay = st->repeat_delay_ms > 0 ? st->repeat_delay_ms : 500;
            st->repeat_next_ms = monotonic_now_ms() + delay;
        }
    } else if (state == WL_KEYBOARD_KEY_STATE_RELEASED) {
        if (st->repeat_active && st->repeat_xkb_code == xkb_code) {
            st->repeat_active = false;
        }
        ZiuiWlEvent ev = make_base_event(st, ZIUI_EV_KEY_UP);
        ev.key_code = key_code;
        emit_event(st, &ev);
    }
}

static void keyboard_modifiers(void *data, struct wl_keyboard *keyboard, uint32_t serial,
                               uint32_t mods_depressed, uint32_t mods_latched,
                               uint32_t mods_locked, uint32_t group) {
    (void)keyboard;
    (void)serial;
    ZiuiWlState *st = (ZiuiWlState *)data;
    if (!st->xkb_state) return;

    xkb_state_update_mask(st->xkb_state, mods_depressed, mods_latched, mods_locked, 0, 0, group);

    uint8_t mods = 0;
    if (xkb_state_mod_name_is_active(st->xkb_state, XKB_MOD_NAME_SHIFT, XKB_STATE_MODS_EFFECTIVE) > 0) {
        mods |= ZIUI_MOD_SHIFT;
    }
    if (xkb_state_mod_name_is_active(st->xkb_state, XKB_MOD_NAME_CTRL, XKB_STATE_MODS_EFFECTIVE) > 0) {
        mods |= ZIUI_MOD_CTRL;
    }
    if (xkb_state_mod_name_is_active(st->xkb_state, XKB_MOD_NAME_ALT, XKB_STATE_MODS_EFFECTIVE) > 0) {
        mods |= ZIUI_MOD_ALT;
    }
    if (xkb_state_mod_name_is_active(st->xkb_state, XKB_MOD_NAME_LOGO, XKB_STATE_MODS_EFFECTIVE) > 0) {
        mods |= ZIUI_MOD_SUPER;
    }
    st->modifiers = mods;
}

static void keyboard_repeat_info(void *data, struct wl_keyboard *keyboard, int32_t rate, int32_t delay) {
    (void)keyboard;
    ZiuiWlState *st = (ZiuiWlState *)data;
    st->repeat_rate = rate;
    st->repeat_delay_ms = delay;
}

static const struct wl_keyboard_listener g_keyboard_listener = {
    .keymap = keyboard_keymap,
    .enter = keyboard_enter,
    .leave = keyboard_leave,
    .key = keyboard_key,
    .modifiers = keyboard_modifiers,
    .repeat_info = keyboard_repeat_info,
};

/* ---------- wl_seat listener ---------- */

static void seat_capabilities(void *data, struct wl_seat *seat, uint32_t caps) {
    ZiuiWlState *st = (ZiuiWlState *)data;

    bool has_pointer = (caps & WL_SEAT_CAPABILITY_POINTER) != 0;
    if (has_pointer && !st->pointer) {
        st->pointer = wl_seat_get_pointer(seat);
        wl_pointer_add_listener(st->pointer, &g_pointer_listener, st);
        if (st->cursor_shape_manager && !st->cursor_shape_device) {
            st->cursor_shape_device = wp_cursor_shape_manager_v1_get_pointer(
                st->cursor_shape_manager, st->pointer
            );
        }
    } else if (!has_pointer && st->pointer) {
        if (st->cursor_shape_device) {
            wp_cursor_shape_device_v1_destroy(st->cursor_shape_device);
            st->cursor_shape_device = NULL;
        }
        wl_pointer_destroy(st->pointer);
        st->pointer = NULL;
        st->pointer_focused = false;
    }

    bool has_keyboard = (caps & WL_SEAT_CAPABILITY_KEYBOARD) != 0;
    if (has_keyboard && !st->keyboard) {
        st->keyboard = wl_seat_get_keyboard(seat);
        wl_keyboard_add_listener(st->keyboard, &g_keyboard_listener, st);
    } else if (!has_keyboard && st->keyboard) {
        wl_keyboard_destroy(st->keyboard);
        st->keyboard = NULL;
        st->keyboard_focused = false;
        st->repeat_active = false;
    }
}

static void seat_name(void *data, struct wl_seat *seat, const char *name) {
    (void)data; (void)seat; (void)name;
}

static const struct wl_seat_listener g_seat_listener = {
    .capabilities = seat_capabilities,
    .name = seat_name,
};

/* ---------- Clipboard (wl_data_device_manager) ---------- */

static ZiuiOfferMeta *find_offer_meta(ZiuiWlState *st, struct wl_data_offer *offer) {
    for (ZiuiOfferMeta *m = st->offers; m; m = m->next) {
        if (m->offer == offer) return m;
    }
    return NULL;
}

static void remove_offer_meta(ZiuiWlState *st, struct wl_data_offer *offer, bool destroy_offer) {
    ZiuiOfferMeta **pp = &st->offers;
    while (*pp) {
        if ((*pp)->offer == offer) {
            ZiuiOfferMeta *victim = *pp;
            *pp = victim->next;
            if (destroy_offer && victim->offer) {
                wl_data_offer_destroy(victim->offer);
            }
            free(victim);
            return;
        }
        pp = &(*pp)->next;
    }
    if (destroy_offer && offer) {
        wl_data_offer_destroy(offer);
    }
}

static void data_offer_offer(void *data, struct wl_data_offer *offer, const char *mime_type) {
    ZiuiWlState *st = (ZiuiWlState *)data;
    ZiuiOfferMeta *meta = find_offer_meta(st, offer);
    if (!meta || !mime_type) return;

    int rank = 0;
    const char *canonical = NULL;
    if (strcmp(mime_type, "text/plain;charset=utf-8") == 0) {
        rank = 3;
        canonical = "text/plain;charset=utf-8";
    } else if (strcmp(mime_type, "UTF8_STRING") == 0) {
        rank = 2;
        canonical = "UTF8_STRING";
    } else if (strcmp(mime_type, "text/plain") == 0) {
        rank = 1;
        canonical = "text/plain";
    }

    if (rank > meta->mime_rank) {
        meta->mime_rank = rank;
        meta->best_mime = canonical;
    }
}

static void data_offer_source_actions(void *data, struct wl_data_offer *offer, uint32_t actions) {
    (void)data; (void)offer; (void)actions;
}

static void data_offer_action(void *data, struct wl_data_offer *offer, uint32_t dnd_action) {
    (void)data; (void)offer; (void)dnd_action;
}

static const struct wl_data_offer_listener g_data_offer_listener = {
    .offer = data_offer_offer,
    .source_actions = data_offer_source_actions,
    .action = data_offer_action,
};

static void data_device_data_offer(void *data, struct wl_data_device *dev, struct wl_data_offer *offer) {
    (void)dev;
    ZiuiWlState *st = (ZiuiWlState *)data;
    if (!offer) return;
    ZiuiOfferMeta *meta = (ZiuiOfferMeta *)calloc(1, sizeof(ZiuiOfferMeta));
    if (!meta) {
        wl_data_offer_destroy(offer);
        return;
    }
    meta->offer = offer;
    meta->next = st->offers;
    st->offers = meta;
    wl_data_offer_add_listener(offer, &g_data_offer_listener, st);
}

static void data_device_enter(void *data, struct wl_data_device *dev, uint32_t serial,
                              struct wl_surface *surface, wl_fixed_t x, wl_fixed_t y,
                              struct wl_data_offer *offer) {
    (void)dev; (void)surface; (void)x; (void)y;
    ZiuiWlState *st = (ZiuiWlState *)data;
    if (st->dnd_offer && st->dnd_offer != offer) {
        remove_offer_meta(st, st->dnd_offer, true);
    }
    st->dnd_offer = offer;
    if (offer) {
        wl_data_offer_accept(offer, serial, NULL);
    }
}

static void data_device_leave(void *data, struct wl_data_device *dev) {
    (void)dev;
    ZiuiWlState *st = (ZiuiWlState *)data;
    if (st->dnd_offer) {
        remove_offer_meta(st, st->dnd_offer, true);
        st->dnd_offer = NULL;
    }
}

static void data_device_motion(void *data, struct wl_data_device *dev, uint32_t time,
                               wl_fixed_t x, wl_fixed_t y) {
    (void)data; (void)dev; (void)time; (void)x; (void)y;
}

static void data_device_drop(void *data, struct wl_data_device *dev) {
    (void)dev;
    ZiuiWlState *st = (ZiuiWlState *)data;
    if (st->dnd_offer) {
        remove_offer_meta(st, st->dnd_offer, true);
        st->dnd_offer = NULL;
    }
}

static void data_device_selection(void *data, struct wl_data_device *dev, struct wl_data_offer *offer) {
    (void)dev;
    ZiuiWlState *st = (ZiuiWlState *)data;

    if (st->selection_offer && st->selection_offer != offer) {
        remove_offer_meta(st, st->selection_offer, true);
    }
    st->selection_offer = offer;
    st->selection_mime = NULL;

    if (offer) {
        ZiuiOfferMeta *meta = find_offer_meta(st, offer);
        if (meta && meta->best_mime) {
            st->selection_mime = meta->best_mime;
        }
    }
}

static const struct wl_data_device_listener g_data_device_listener = {
    .data_offer = data_device_data_offer,
    .enter = data_device_enter,
    .leave = data_device_leave,
    .motion = data_device_motion,
    .drop = data_device_drop,
    .selection = data_device_selection,
};

static void data_source_target(void *data, struct wl_data_source *source, const char *mime_type) {
    (void)data; (void)source; (void)mime_type;
}

static void data_source_send(void *data, struct wl_data_source *source, const char *mime_type, int32_t fd) {
    (void)source;
    (void)mime_type;
    ZiuiWlState *st = (ZiuiWlState *)data;
    int flags = fcntl(fd, F_GETFL, 0);
    if (flags >= 0) {
        (void)fcntl(fd, F_SETFL, flags | O_NONBLOCK);
    }
    int64_t deadline_ms = monotonic_now_ms() + 500;
    size_t offset = 0;
    while (offset < st->clip_write_len) {
        ssize_t n = write(fd, st->clip_write_buf + offset, st->clip_write_len - offset);
        if (n > 0) {
            offset += (size_t)n;
        } else if (n < 0 && errno == EINTR) {
            continue;
        } else if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) {
            int64_t rem = deadline_ms - monotonic_now_ms();
            if (rem <= 0) break;
            int wait_ms = (rem > 100) ? 100 : (int)rem;
            struct pollfd pfd = { .fd = fd, .events = POLLOUT };
            int pr = poll(&pfd, 1, wait_ms);
            if (pr < 0 && errno == EINTR) continue;
            if (pr <= 0 || (pfd.revents & (POLLERR | POLLHUP | POLLNVAL))) {
                break;
            }
        } else {
            break;
        }
    }
    close(fd);
}

static void data_source_cancelled(void *data, struct wl_data_source *source) {
    ZiuiWlState *st = (ZiuiWlState *)data;
    if (st->data_source == source) {
        st->data_source = NULL;
    }
    wl_data_source_destroy(source);
}

static void data_source_dnd_drop_performed(void *data, struct wl_data_source *source) {
    (void)data; (void)source;
}

static void data_source_dnd_finished(void *data, struct wl_data_source *source) {
    (void)data; (void)source;
}

static void data_source_action(void *data, struct wl_data_source *source, uint32_t dnd_action) {
    (void)data; (void)source; (void)dnd_action;
}

static const struct wl_data_source_listener g_data_source_listener = {
    .target = data_source_target,
    .send = data_source_send,
    .cancelled = data_source_cancelled,
    .dnd_drop_performed = data_source_dnd_drop_performed,
    .dnd_finished = data_source_dnd_finished,
    .action = data_source_action,
};

/* ---------- Native IME (zwp_text_input_v3) ---------- */

static void ime_commit_state(ZiuiWlState *st, bool send_enable, bool send_disable, bool send_rect) {
    if (!st->text_input) return;
    if (send_enable) {
        zwp_text_input_v3_enable(st->text_input);
    }
    if (send_disable) {
        zwp_text_input_v3_disable(st->text_input);
    }
    if (send_rect && st->ime_rect_valid) {
        zwp_text_input_v3_set_cursor_rectangle(
            st->text_input, st->ime_rect_x, st->ime_rect_y, st->ime_rect_w, st->ime_rect_h
        );
    }
    zwp_text_input_v3_commit(st->text_input);
}

static void text_input_enter(void *data, struct zwp_text_input_v3 *ti, struct wl_surface *surface) {
    (void)ti;
    ZiuiWlState *st = (ZiuiWlState *)data;
    if (surface != st->surface) return;
    st->ime_entered = true;
    if (st->ime_requested_active && !st->ime_enabled) {
        st->ime_enabled = true;
        ime_commit_state(st, true, false, true);
    }
}

static void text_input_leave(void *data, struct zwp_text_input_v3 *ti, struct wl_surface *surface) {
    (void)ti;
    (void)surface;
    ZiuiWlState *st = (ZiuiWlState *)data;
    st->ime_entered = false;
    st->ime_pending_preedit_len = 0;
    st->ime_pending_has_preedit = false;
    st->ime_pending_commit_len = 0;
    st->ime_pending_has_commit = false;
    st->ime_ready_preedit_len = 0;
    if (st->ime_enabled) {
        st->ime_enabled = false;
        ime_commit_state(st, false, true, false);
    }
    st->frame_dirty = true;
}

static void text_input_preedit_string(void *data, struct zwp_text_input_v3 *ti,
                                      const char *text, int32_t cursor_begin, int32_t cursor_end) {
    (void)ti;
    (void)cursor_begin;
    (void)cursor_end;
    ZiuiWlState *st = (ZiuiWlState *)data;
    st->ime_pending_has_preedit = true;
    if (!text || text[0] == '\0') {
        st->ime_pending_preedit_len = 0;
        return;
    }
    size_t n = clamp_utf8_len(text, strlen(text), ZIUI_IME_BUF_CAP);
    memcpy(st->ime_pending_preedit, text, n);
    st->ime_pending_preedit_len = n;
}

static void text_input_commit_string(void *data, struct zwp_text_input_v3 *ti, const char *text) {
    (void)ti;
    ZiuiWlState *st = (ZiuiWlState *)data;
    st->ime_pending_has_commit = true;
    if (!text || text[0] == '\0') {
        st->ime_pending_commit_len = 0;
        return;
    }
    size_t n = clamp_utf8_len(text, strlen(text), ZIUI_IME_BUF_CAP);
    memcpy(st->ime_pending_commit, text, n);
    st->ime_pending_commit_len = n;
}

static void text_input_delete_surrounding_text(void *data, struct zwp_text_input_v3 *ti,
                                               uint32_t before_length, uint32_t after_length) {
    (void)data; (void)ti; (void)before_length; (void)after_length;
}

static void text_input_done(void *data, struct zwp_text_input_v3 *ti, uint32_t serial) {
    (void)ti;
    (void)serial;
    ZiuiWlState *st = (ZiuiWlState *)data;

    if (st->ime_pending_has_commit && st->ime_pending_commit_len > 0) {
        size_t avail = ZIUI_IME_BUF_CAP - st->ime_ready_commit_len;
        size_t n = clamp_utf8_len(st->ime_pending_commit, st->ime_pending_commit_len, avail);
        if (n > 0) {
            memcpy(st->ime_ready_commit + st->ime_ready_commit_len, st->ime_pending_commit, n);
            st->ime_ready_commit_len += n;
        }
    }

    if (st->ime_pending_has_preedit) {
        memcpy(st->ime_ready_preedit, st->ime_pending_preedit, st->ime_pending_preedit_len);
        st->ime_ready_preedit_len = st->ime_pending_preedit_len;
    } else {
        st->ime_ready_preedit_len = 0;
    }

    st->ime_pending_has_preedit = false;
    st->ime_pending_preedit_len = 0;
    st->ime_pending_has_commit = false;
    st->ime_pending_commit_len = 0;
    st->frame_dirty = true;
}

static const struct zwp_text_input_v3_listener g_text_input_listener = {
    .enter = text_input_enter,
    .leave = text_input_leave,
    .preedit_string = text_input_preedit_string,
    .commit_string = text_input_commit_string,
    .delete_surrounding_text = text_input_delete_surrounding_text,
    .done = text_input_done,
};

/* ---------- xdg-shell, decoration, scaling & surface listeners ---------- */

static void xdg_wm_base_ping(void *data, struct xdg_wm_base *wm_base, uint32_t serial) {
    (void)data;
    xdg_wm_base_pong(wm_base, serial);
}

static const struct xdg_wm_base_listener g_xdg_wm_base_listener = {
    .ping = xdg_wm_base_ping,
};

static void xdg_surface_configure(void *data, struct xdg_surface *xdg_surface, uint32_t serial) {
    ZiuiWlState *st = (ZiuiWlState *)data;
    xdg_surface_ack_configure(xdg_surface, serial);

    if (st->pending_w > 0 && st->pending_h > 0) {
        st->logical_w = st->pending_w;
        st->logical_h = st->pending_h;
    }
    st->pending_w = 0;
    st->pending_h = 0;
    st->configured = true;
    st->frame_dirty = true;
    update_surface_geometry(st, st->initialized);
}

static const struct xdg_surface_listener g_xdg_surface_listener = {
    .configure = xdg_surface_configure,
};

static void xdg_toplevel_configure(void *data, struct xdg_toplevel *toplevel,
                                   int32_t width, int32_t height, struct wl_array *states) {
    (void)toplevel;
    ZiuiWlState *st = (ZiuiWlState *)data;
    bool maximized = false;
    if (states) {
        uint32_t *s;
        wl_array_for_each(s, states) {
            if (*s == XDG_TOPLEVEL_STATE_MAXIMIZED) {
                maximized = true;
            }
        }
    }
    st->is_maximized = maximized;
    if (width > 0 && height > 0) {
        st->pending_w = width;
        st->pending_h = height;
    }
}

static void xdg_toplevel_close(void *data, struct xdg_toplevel *toplevel) {
    (void)toplevel;
    ZiuiWlState *st = (ZiuiWlState *)data;
    ZiuiWlEvent ev = make_base_event(st, ZIUI_EV_QUIT_REQUESTED);
    emit_event(st, &ev);
    st->quit_requested = true;
}

static const struct xdg_toplevel_listener g_xdg_toplevel_listener = {
    .configure = xdg_toplevel_configure,
    .close = xdg_toplevel_close,
};

static void decoration_configure(void *data, struct zxdg_toplevel_decoration_v1 *deco, uint32_t mode) {
    (void)deco;
    ZiuiWlState *st = (ZiuiWlState *)data;
    bool next_csd = (mode == ZXDG_TOPLEVEL_DECORATION_V1_MODE_CLIENT_SIDE);
    if (st->use_csd != next_csd) {
        st->use_csd = next_csd;
        st->frame_dirty = true;
    }
}

static const struct zxdg_toplevel_decoration_v1_listener g_decoration_listener = {
    .configure = decoration_configure,
};

static void fractional_scale_preferred_scale(void *data, struct wp_fractional_scale_v1 *fs,
                                             uint32_t scale_120) {
    (void)fs;
    ZiuiWlState *st = (ZiuiWlState *)data;
    if (!st->desc.high_dpi || scale_120 == 0) return;
    st->dpi_scale = (float)scale_120 / 120.0f;
    update_surface_geometry(st, st->initialized);
}

static const struct wp_fractional_scale_v1_listener g_fractional_scale_listener = {
    .preferred_scale = fractional_scale_preferred_scale,
};

static void surface_enter(void *data, struct wl_surface *surface, struct wl_output *output) {
    (void)data; (void)surface; (void)output;
}

static void surface_leave(void *data, struct wl_surface *surface, struct wl_output *output) {
    (void)data; (void)surface; (void)output;
}

#ifdef WL_SURFACE_PREFERRED_BUFFER_SCALE_SINCE_VERSION
static void surface_preferred_buffer_scale(void *data, struct wl_surface *surface, int32_t factor) {
    (void)surface;
    ZiuiWlState *st = (ZiuiWlState *)data;
    if (st->use_fractional_scale || !st->desc.high_dpi || factor < 1) return;
    st->buffer_scale = factor;
    st->dpi_scale = (float)factor;
    update_surface_geometry(st, st->initialized);
}

static void surface_preferred_buffer_transform(void *data, struct wl_surface *surface, uint32_t transform) {
    (void)data; (void)surface; (void)transform;
}
#endif

static const struct wl_surface_listener g_surface_listener = {
    .enter = surface_enter,
    .leave = surface_leave,
#ifdef WL_SURFACE_PREFERRED_BUFFER_SCALE_SINCE_VERSION
    .preferred_buffer_scale = surface_preferred_buffer_scale,
    .preferred_buffer_transform = surface_preferred_buffer_transform,
#endif
};

/* ---------- Registry ---------- */

static void registry_global(void *data, struct wl_registry *registry, uint32_t name,
                            const char *interface, uint32_t version) {
    ZiuiWlState *st = (ZiuiWlState *)data;

    if (strcmp(interface, wl_compositor_interface.name) == 0) {
        uint32_t v = version < 6 ? version : 6;
        st->compositor = (struct wl_compositor *)wl_registry_bind(registry, name, &wl_compositor_interface, v);
        st->compositor_version = v;
    } else if (strcmp(interface, wl_seat_interface.name) == 0) {
        uint32_t v = version < 7 ? version : 7;
        st->seat = (struct wl_seat *)wl_registry_bind(registry, name, &wl_seat_interface, v);
        st->seat_version = v;
        wl_seat_add_listener(st->seat, &g_seat_listener, st);
    } else if (strcmp(interface, wl_data_device_manager_interface.name) == 0) {
        uint32_t v = version < 3 ? version : 3;
        st->data_device_manager = (struct wl_data_device_manager *)wl_registry_bind(
            registry, name, &wl_data_device_manager_interface, v
        );
    } else if (strcmp(interface, xdg_wm_base_interface.name) == 0) {
        uint32_t v = version < 2 ? version : 2;
        st->xdg_wm_base = (struct xdg_wm_base *)wl_registry_bind(registry, name, &xdg_wm_base_interface, v);
        xdg_wm_base_add_listener(st->xdg_wm_base, &g_xdg_wm_base_listener, st);
    } else if (strcmp(interface, zxdg_decoration_manager_v1_interface.name) == 0) {
        st->decoration_manager = (struct zxdg_decoration_manager_v1 *)wl_registry_bind(
            registry, name, &zxdg_decoration_manager_v1_interface, 1
        );
    } else if (strcmp(interface, wp_fractional_scale_manager_v1_interface.name) == 0) {
        st->fractional_scale_manager = (struct wp_fractional_scale_manager_v1 *)wl_registry_bind(
            registry, name, &wp_fractional_scale_manager_v1_interface, 1
        );
    } else if (strcmp(interface, wp_viewporter_interface.name) == 0) {
        st->viewporter = (struct wp_viewporter *)wl_registry_bind(
            registry, name, &wp_viewporter_interface, 1
        );
    } else if (strcmp(interface, wp_cursor_shape_manager_v1_interface.name) == 0) {
        st->cursor_shape_manager = (struct wp_cursor_shape_manager_v1 *)wl_registry_bind(
            registry, name, &wp_cursor_shape_manager_v1_interface, 1
        );
    } else if (strcmp(interface, zwp_text_input_manager_v3_interface.name) == 0) {
        st->text_input_manager = (struct zwp_text_input_manager_v3 *)wl_registry_bind(
            registry, name, &zwp_text_input_manager_v3_interface, 1
        );
    }
}

static void registry_global_remove(void *data, struct wl_registry *registry, uint32_t name) {
    (void)data; (void)registry; (void)name;
}

static const struct wl_registry_listener g_registry_listener = {
    .global = registry_global,
    .global_remove = registry_global_remove,
};

/* ---------- EGL Setup ---------- */

static bool choose_egl_config(EGLDisplay dpy, bool depth_enabled, int32_t sample_count,
                              EGLConfig *out_cfg, bool *out_depth, int32_t *out_samples) {
    EGLint attribs[32];
    int n = 0;
    attribs[n++] = EGL_SURFACE_TYPE;    attribs[n++] = EGL_WINDOW_BIT;
    attribs[n++] = EGL_RENDERABLE_TYPE; attribs[n++] = EGL_OPENGL_BIT;
    attribs[n++] = EGL_RED_SIZE;        attribs[n++] = 8;
    attribs[n++] = EGL_GREEN_SIZE;      attribs[n++] = 8;
    attribs[n++] = EGL_BLUE_SIZE;       attribs[n++] = 8;
    attribs[n++] = EGL_ALPHA_SIZE;      attribs[n++] = 8;
    if (depth_enabled) {
        attribs[n++] = EGL_DEPTH_SIZE;   attribs[n++] = 24;
        attribs[n++] = EGL_STENCIL_SIZE; attribs[n++] = 8;
    }
    if (sample_count > 1) {
        attribs[n++] = EGL_SAMPLE_BUFFERS; attribs[n++] = 1;
        attribs[n++] = EGL_SAMPLES;        attribs[n++] = sample_count;
    }
    attribs[n++] = EGL_NONE;

    EGLint num_configs = 0;
    if (eglChooseConfig(dpy, attribs, out_cfg, 1, &num_configs) && num_configs > 0) {
        *out_depth = depth_enabled;
        *out_samples = sample_count > 1 ? sample_count : 1;
        return true;
    }
    return false;
}

static bool init_egl_once(ZiuiWlState *st, bool quiet) {
    st->egl_display = eglGetDisplay((EGLNativeDisplayType)st->display);
    if (st->egl_display == EGL_NO_DISPLAY) {
        if (!quiet) fprintf(stderr, "ziui(wayland): eglGetDisplay failed\n");
        return false;
    }
    EGLint major = 0, minor = 0;
    if (!eglInitialize(st->egl_display, &major, &minor)) {
        if (!quiet) fprintf(stderr, "ziui(wayland): eglInitialize failed\n");
        st->egl_display = EGL_NO_DISPLAY;
        return false;
    }
    if (!eglBindAPI(EGL_OPENGL_API)) {
        if (!quiet) fprintf(stderr, "ziui(wayland): eglBindAPI(EGL_OPENGL_API) failed\n");
        return false;
    }

    int32_t req_samples = st->desc.sample_count > 1 ? st->desc.sample_count : 1;
    bool req_depth = st->desc.depth_enabled;

    bool ok = choose_egl_config(
        st->egl_display, req_depth, req_samples,
        &st->egl_config, &st->actual_depth_enabled, &st->actual_sample_count
    );
    if (!ok && req_samples > 1) {
        /* Fallback: disable MSAA */
        ok = choose_egl_config(
            st->egl_display, req_depth, 1,
            &st->egl_config, &st->actual_depth_enabled, &st->actual_sample_count
        );
    }
    if (!ok && req_depth) {
        /* Fallback: disable depth/stencil */
        ok = choose_egl_config(
            st->egl_display, false, 1,
            &st->egl_config, &st->actual_depth_enabled, &st->actual_sample_count
        );
    }
    if (!ok) {
        if (!quiet) fprintf(stderr, "ziui(wayland): eglChooseConfig failed\n");
        return false;
    }

    const EGLint ctx_attribs[] = {
        EGL_CONTEXT_MAJOR_VERSION, 3,
        EGL_CONTEXT_MINOR_VERSION, 3,
        EGL_CONTEXT_OPENGL_PROFILE_MASK, EGL_CONTEXT_OPENGL_CORE_PROFILE_BIT,
        EGL_NONE,
    };
    st->egl_context = eglCreateContext(st->egl_display, st->egl_config, EGL_NO_CONTEXT, ctx_attribs);
    if (st->egl_context == EGL_NO_CONTEXT) {
        if (!quiet) fprintf(stderr, "ziui(wayland): eglCreateContext (OpenGL 3.3 Core) failed\n");
        return false;
    }

    st->egl_window = wl_egl_window_create(st->surface, st->fb_w, st->fb_h);
    if (!st->egl_window) {
        if (!quiet) fprintf(stderr, "ziui(wayland): wl_egl_window_create failed\n");
        return false;
    }

    st->egl_surface = eglCreateWindowSurface(
        st->egl_display, st->egl_config, (EGLNativeWindowType)st->egl_window, NULL
    );
    if (st->egl_surface == EGL_NO_SURFACE) {
        if (!quiet) fprintf(stderr, "ziui(wayland): eglCreateWindowSurface failed\n");
        return false;
    }

    if (!eglMakeCurrent(st->egl_display, st->egl_surface, st->egl_surface, st->egl_context)) {
        if (!quiet) fprintf(stderr, "ziui(wayland): eglMakeCurrent failed\n");
        return false;
    }

    /* Non-blocking swap: pacing is handled via wl_surface.frame callback */
    eglSwapInterval(st->egl_display, 0);
    return true;
}

static void reset_egl_partial(ZiuiWlState *st) {
    if (st->egl_display != EGL_NO_DISPLAY) {
        eglMakeCurrent(st->egl_display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
        if (st->egl_surface != EGL_NO_SURFACE) {
            eglDestroySurface(st->egl_display, st->egl_surface);
            st->egl_surface = EGL_NO_SURFACE;
        }
        if (st->egl_context != EGL_NO_CONTEXT) {
            eglDestroyContext(st->egl_display, st->egl_context);
            st->egl_context = EGL_NO_CONTEXT;
        }
        eglTerminate(st->egl_display);
        st->egl_display = EGL_NO_DISPLAY;
    }
    if (st->egl_window) {
        wl_egl_window_destroy(st->egl_window);
        st->egl_window = NULL;
    }
}

static bool init_egl(ZiuiWlState *st) {
    const char *sw = getenv("LIBGL_ALWAYS_SOFTWARE");
    bool already_sw = (sw && sw[0] == '1');
    if (init_egl_once(st, !already_sw)) return true;
    if (already_sw) return false;

    /* Hardware/virtual GPU may lack Desktop OpenGL 3.3 Core (e.g. virgl exposing GL 3.0 + GLES 3.0).
     * Retry once with Mesa llvmpipe software rendering before failing. */
    reset_egl_partial(st);
    setenv("LIBGL_ALWAYS_SOFTWARE", "1", 1);
    return init_egl_once(st, false);
}

/* ---------- Frame Callback & Rendering ---------- */

static void frame_callback_done(void *data, struct wl_callback *cb, uint32_t callback_time) {
    (void)callback_time;
    ZiuiWlState *st = (ZiuiWlState *)data;
    if (st->frame_callback == cb) {
        st->frame_callback = NULL;
    }
    wl_callback_destroy(cb);
    st->frame_callback_pending = false;
    if (st->want_next_frame) {
        st->want_next_frame = false;
        st->frame_dirty = true;
    }
}

static const struct wl_callback_listener g_frame_callback_listener = {
    .done = frame_callback_done,
};

static void render_frame(ZiuiWlState *st) {
    int64_t now_ns = monotonic_now_ns();
    if (st->last_frame_ns > 0) {
        double dt = (double)(now_ns - st->last_frame_ns) / 1e9;
        if (dt < 0.001) dt = 0.001;
        if (dt > 0.1) dt = 0.1;
        st->frame_duration_sec = dt;
    } else {
        st->frame_duration_sec = 1.0 / 60.0;
    }
    st->last_frame_ns = now_ns;

    st->frame_dirty = false;
    if (st->desc.frame_cb) {
        st->desc.frame_cb();
    }

    st->want_next_frame = st->frame_dirty ||
        (st->desc.needs_redraw_cb != NULL && st->desc.needs_redraw_cb());
    if (!st->frame_callback_pending && !st->quit_requested) {
        st->frame_callback = wl_surface_frame(st->surface);
        if (st->frame_callback) {
            wl_callback_add_listener(st->frame_callback, &g_frame_callback_listener, st);
            st->frame_callback_pending = true;
            st->frame_dirty = false;
        }
    }

    eglSwapBuffers(st->egl_display, st->egl_surface);
}

/* ---------- Key Repeat Processing ---------- */

static void process_key_repeat(ZiuiWlState *st) {
    if (!st->repeat_active || st->repeat_rate <= 0) return;
    int64_t now = monotonic_now_ms();
    if (now < st->repeat_next_ms) return;

    dispatch_key_press(st, st->repeat_xkb_code, st->repeat_key_code, true);

    int64_t interval = 1000 / st->repeat_rate;
    if (interval < 1) interval = 1;
    st->repeat_next_ms += interval;
    if (st->repeat_next_ms < now) {
        st->repeat_next_ms = now + interval;
    }
}

/* ---------- Cleanup ---------- */

static void cleanup_wayland(ZiuiWlState *st) {
    if (st->frame_callback) {
        wl_callback_destroy(st->frame_callback);
        st->frame_callback = NULL;
    }
    if (st->egl_display != EGL_NO_DISPLAY) {
        eglMakeCurrent(st->egl_display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
        if (st->egl_surface != EGL_NO_SURFACE) {
            eglDestroySurface(st->egl_display, st->egl_surface);
            st->egl_surface = EGL_NO_SURFACE;
        }
        if (st->egl_context != EGL_NO_CONTEXT) {
            eglDestroyContext(st->egl_display, st->egl_context);
            st->egl_context = EGL_NO_CONTEXT;
        }
        eglTerminate(st->egl_display);
        st->egl_display = EGL_NO_DISPLAY;
    }
    if (st->egl_window) {
        wl_egl_window_destroy(st->egl_window);
        st->egl_window = NULL;
    }
    if (st->text_input) {
        zwp_text_input_v3_destroy(st->text_input);
        st->text_input = NULL;
    }
    if (st->cursor_shape_device) {
        wp_cursor_shape_device_v1_destroy(st->cursor_shape_device);
        st->cursor_shape_device = NULL;
    }
    if (st->fractional_scale) {
        wp_fractional_scale_v1_destroy(st->fractional_scale);
        st->fractional_scale = NULL;
    }
    if (st->viewport) {
        wp_viewport_destroy(st->viewport);
        st->viewport = NULL;
    }
    if (st->toplevel_decoration) {
        zxdg_toplevel_decoration_v1_destroy(st->toplevel_decoration);
        st->toplevel_decoration = NULL;
    }
    if (st->xdg_toplevel) {
        xdg_toplevel_destroy(st->xdg_toplevel);
        st->xdg_toplevel = NULL;
    }
    if (st->xdg_surface) {
        xdg_surface_destroy(st->xdg_surface);
        st->xdg_surface = NULL;
    }
    if (st->surface) {
        wl_surface_destroy(st->surface);
        st->surface = NULL;
    }
    if (st->data_source) {
        wl_data_source_destroy(st->data_source);
        st->data_source = NULL;
    }
    while (st->offers) {
        ZiuiOfferMeta *m = st->offers;
        st->offers = m->next;
        if (m->offer) wl_data_offer_destroy(m->offer);
        free(m);
    }
    st->selection_offer = NULL;
    st->dnd_offer = NULL;
    st->selection_mime = NULL;

    if (st->data_device) {
        wl_data_device_destroy(st->data_device);
        st->data_device = NULL;
    }
    if (st->keyboard) {
        wl_keyboard_destroy(st->keyboard);
        st->keyboard = NULL;
    }
    if (st->pointer) {
        wl_pointer_destroy(st->pointer);
        st->pointer = NULL;
    }
    if (st->xkb_state) {
        xkb_state_unref(st->xkb_state);
        st->xkb_state = NULL;
    }
    if (st->xkb_keymap) {
        xkb_keymap_unref(st->xkb_keymap);
        st->xkb_keymap = NULL;
    }
    if (st->xkb_ctx) {
        xkb_context_unref(st->xkb_ctx);
        st->xkb_ctx = NULL;
    }
    if (st->text_input_manager) {
        zwp_text_input_manager_v3_destroy(st->text_input_manager);
        st->text_input_manager = NULL;
    }
    if (st->cursor_shape_manager) {
        wp_cursor_shape_manager_v1_destroy(st->cursor_shape_manager);
        st->cursor_shape_manager = NULL;
    }
    if (st->viewporter) {
        wp_viewporter_destroy(st->viewporter);
        st->viewporter = NULL;
    }
    if (st->fractional_scale_manager) {
        wp_fractional_scale_manager_v1_destroy(st->fractional_scale_manager);
        st->fractional_scale_manager = NULL;
    }
    if (st->decoration_manager) {
        zxdg_decoration_manager_v1_destroy(st->decoration_manager);
        st->decoration_manager = NULL;
    }
    if (st->xdg_wm_base) {
        xdg_wm_base_destroy(st->xdg_wm_base);
        st->xdg_wm_base = NULL;
    }
    if (st->data_device_manager) {
        wl_data_device_manager_destroy(st->data_device_manager);
        st->data_device_manager = NULL;
    }
    if (st->seat) {
        wl_seat_destroy(st->seat);
        st->seat = NULL;
    }
    if (st->compositor) {
        wl_compositor_destroy(st->compositor);
        st->compositor = NULL;
    }
    if (st->registry) {
        wl_registry_destroy(st->registry);
        st->registry = NULL;
    }
    if (st->display) {
        wl_display_disconnect(st->display);
        st->display = NULL;
    }
    st->running = false;
    st->initialized = false;
}

/* ---------- Public C API ---------- */

void ziui_wl_run(const ZiuiWlDesc *desc) {
    if (!desc) return;

    /* Avoid crashing on EPIPE when an external clipboard receiver closes its pipe early */
    signal(SIGPIPE, SIG_IGN);

    ZiuiWlState *st = &g_wl;
    memset(st, 0, sizeof(*st));
    st->desc = *desc;
    st->logical_w = desc->width > 0 ? desc->width : 960;
    st->logical_h = desc->height > 0 ? desc->height : 600;
    st->fb_w = st->logical_w;
    st->fb_h = st->logical_h;
    st->buffer_scale = 1;
    st->dpi_scale = 1.0f;
    st->actual_sample_count = desc->sample_count > 1 ? desc->sample_count : 1;
    st->actual_depth_enabled = desc->depth_enabled;
    st->frame_duration_sec = 1.0 / 60.0;
    st->repeat_rate = 25;
    st->repeat_delay_ms = 500;
    st->egl_display = EGL_NO_DISPLAY;
    st->egl_context = EGL_NO_CONTEXT;
    st->egl_surface = EGL_NO_SURFACE;
    st->running = true;

    st->display = wl_display_connect(NULL);
    if (!st->display) {
        fprintf(stderr, "ziui(wayland): wl_display_connect failed (is WAYLAND_DISPLAY set?)\n");
        st->running = false;
        return;
    }

    st->registry = wl_display_get_registry(st->display);
    wl_registry_add_listener(st->registry, &g_registry_listener, st);
    wl_display_roundtrip(st->display);
    /* Second roundtrip for seat capabilities & initial globals */
    wl_display_roundtrip(st->display);

    if (!st->compositor || !st->xdg_wm_base) {
        fprintf(stderr, "ziui(wayland): missing required globals (wl_compositor or xdg_wm_base)\n");
        cleanup_wayland(st);
        return;
    }

    if (st->data_device_manager && st->seat) {
        st->data_device = wl_data_device_manager_get_data_device(st->data_device_manager, st->seat);
        wl_data_device_add_listener(st->data_device, &g_data_device_listener, st);
    }

    if (st->text_input_manager && st->seat) {
        st->text_input = zwp_text_input_manager_v3_get_text_input(st->text_input_manager, st->seat);
        zwp_text_input_v3_add_listener(st->text_input, &g_text_input_listener, st);
    }

    if (st->cursor_shape_manager && st->pointer && !st->cursor_shape_device) {
        st->cursor_shape_device = wp_cursor_shape_manager_v1_get_pointer(
            st->cursor_shape_manager, st->pointer
        );
    }

    st->surface = wl_compositor_create_surface(st->compositor);
    wl_surface_add_listener(st->surface, &g_surface_listener, st);

    st->xdg_surface = xdg_wm_base_get_xdg_surface(st->xdg_wm_base, st->surface);
    xdg_surface_add_listener(st->xdg_surface, &g_xdg_surface_listener, st);

    st->xdg_toplevel = xdg_surface_get_toplevel(st->xdg_surface);
    xdg_toplevel_add_listener(st->xdg_toplevel, &g_xdg_toplevel_listener, st);
    xdg_toplevel_set_title(st->xdg_toplevel, desc->window_title ? desc->window_title : "ziui");
    xdg_toplevel_set_app_id(st->xdg_toplevel, "ziui");

    if (st->decoration_manager) {
        st->use_csd = false;
        st->toplevel_decoration = zxdg_decoration_manager_v1_get_toplevel_decoration(
            st->decoration_manager, st->xdg_toplevel
        );
        zxdg_toplevel_decoration_v1_add_listener(st->toplevel_decoration, &g_decoration_listener, st);
        zxdg_toplevel_decoration_v1_set_mode(
            st->toplevel_decoration, ZXDG_TOPLEVEL_DECORATION_V1_MODE_SERVER_SIDE
        );
    } else {
        st->use_csd = true;
    }

    if (st->desc.high_dpi && st->fractional_scale_manager && st->viewporter) {
        st->use_fractional_scale = true;
        st->fractional_scale = wp_fractional_scale_manager_v1_get_fractional_scale(
            st->fractional_scale_manager, st->surface
        );
        wp_fractional_scale_v1_add_listener(st->fractional_scale, &g_fractional_scale_listener, st);
        st->viewport = wp_viewporter_get_viewport(st->viewporter, st->surface);
    }

    /* Commit initial empty surface and wait for the initial xdg_surface.configure */
    wl_surface_commit(st->surface);
    while (!st->configured && !st->quit_requested) {
        if (wl_display_dispatch(st->display) < 0) {
            st->quit_requested = true;
            break;
        }
    }
    if (st->quit_requested) {
        cleanup_wayland(st);
        return;
    }

    update_surface_geometry(st, false);

    if (!init_egl(st)) {
        cleanup_wayland(st);
        return;
    }

    if (st->desc.init_cb) {
        st->desc.init_cb();
    }
    st->initialized = true;
    st->frame_dirty = true;

    /* Deliver initial frame immediately after init */
    render_frame(st);

    int wl_fd = wl_display_get_fd(st->display);
    while (!st->quit_requested) {
        if (wl_display_dispatch_pending(st->display) < 0) {
            break;
        }
        process_key_repeat(st);

        if (st->frame_dirty && !st->frame_callback_pending) {
            render_frame(st);
            if (st->quit_requested) break;
        }

        while (wl_display_prepare_read(st->display) != 0) {
            if (wl_display_dispatch_pending(st->display) < 0) {
                st->quit_requested = true;
                break;
            }
        }
        if (st->quit_requested) break;

        if (wl_display_flush(st->display) < 0 && errno != EAGAIN) {
            wl_display_cancel_read(st->display);
            break;
        }

        int timeout_ms = -1;
        if (st->frame_dirty && !st->frame_callback_pending) {
            timeout_ms = 0;
        } else {
            if (st->ime_requested_active) {
                timeout_ms = 450;
            }
            if (st->repeat_active && st->repeat_rate > 0) {
                int64_t rem = st->repeat_next_ms - monotonic_now_ms();
                if (rem < 0) rem = 0;
                if (timeout_ms < 0 || rem < timeout_ms) {
                    timeout_ms = (int)rem;
                }
            }
        }

        struct pollfd pfd;
        pfd.fd = wl_fd;
        pfd.events = POLLIN;
        pfd.revents = 0;

        int pr = poll(&pfd, 1, timeout_ms);
        if (pr > 0) {
            if (pfd.revents & (POLLERR | POLLHUP | POLLNVAL)) {
                wl_display_cancel_read(st->display);
                break;
            }
            if (wl_display_read_events(st->display) < 0) {
                break;
            }
            if (wl_display_dispatch_pending(st->display) < 0) {
                break;
            }
        } else {
            wl_display_cancel_read(st->display);
            if (pr < 0) {
                if (errno == EINTR) continue;
                break;
            }
            /* Poll timed out */
            if (st->ime_requested_active && !st->repeat_active) {
                st->frame_dirty = true;
            }
        }
    }

    if (st->initialized && st->desc.cleanup_cb) {
        st->desc.cleanup_cb();
    }
    cleanup_wayland(st);
}

int32_t ziui_wl_width(void) {
    return g_wl.fb_w > 0 ? g_wl.fb_w : 1;
}

int32_t ziui_wl_height(void) {
    return g_wl.fb_h > 0 ? g_wl.fb_h : 1;
}

float ziui_wl_dpi_scale(void) {
    return g_wl.dpi_scale > 0.0f ? g_wl.dpi_scale : 1.0f;
}

double ziui_wl_frame_duration(void) {
    return g_wl.frame_duration_sec > 0.0 ? g_wl.frame_duration_sec : (1.0 / 60.0);
}

int32_t ziui_wl_sample_count(void) {
    return g_wl.actual_sample_count > 0 ? g_wl.actual_sample_count : 1;
}

bool ziui_wl_depth_enabled(void) {
    return g_wl.actual_depth_enabled;
}

void ziui_wl_request_quit(void) {
    g_wl.quit_requested = true;
    g_wl.frame_dirty = true;
}

void ziui_wl_set_cursor(int32_t shape) {
    if (g_wl.cursor_shape == shape) return;
    g_wl.cursor_shape = shape;
    apply_cursor_shape(&g_wl);
}

const char *ziui_wl_get_clipboard(size_t *out_len) {
    if (out_len) *out_len = 0;
    ZiuiWlState *st = &g_wl;
    if (!st->desc.enable_clipboard || !st->display) return "";

    /* Fast path: if we currently own the selection, return our local buffer without pipe deadlock */
    if (st->data_source != NULL) {
        if (out_len) *out_len = st->clip_write_len;
        return st->clip_write_buf;
    }

    if (!st->selection_offer || !st->selection_mime) {
        return "";
    }

    int fds[2];
    if (pipe(fds) != 0) {
        return "";
    }
    int flags = fcntl(fds[0], F_GETFL, 0);
    if (flags >= 0) {
        fcntl(fds[0], F_SETFL, flags | O_NONBLOCK);
    }

    wl_data_offer_receive(st->selection_offer, st->selection_mime, fds[1]);
    close(fds[1]);
    wl_display_flush(st->display);

    size_t total = 0;
    int64_t deadline_ms = monotonic_now_ms() + 80;
    while (total + 1 < ZIUI_CLIP_BUF_CAP) {
        int64_t rem = deadline_ms - monotonic_now_ms();
        if (rem <= 0) break;

        struct pollfd pfd;
        pfd.fd = fds[0];
        pfd.events = POLLIN;
        pfd.revents = 0;

        int pr = poll(&pfd, 1, (int)rem);
        if (pr < 0) {
            if (errno == EINTR) continue;
            break;
        }
        if (pr == 0) break;

        ssize_t n = read(fds[0], st->clip_read_buf + total, ZIUI_CLIP_BUF_CAP - 1 - total);
        if (n > 0) {
            total += (size_t)n;
        } else if (n == 0) {
            break;
        } else if (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR) {
            continue;
        } else {
            break;
        }
    }
    close(fds[0]);

    total = trim_incomplete_utf8_tail(st->clip_read_buf, total);
    st->clip_read_buf[total] = '\0';
    st->clip_read_len = total;
    if (out_len) *out_len = total;
    return st->clip_read_buf;
}

void ziui_wl_set_clipboard(const char *utf8, size_t len) {
    ZiuiWlState *st = &g_wl;
    if (!st->desc.enable_clipboard) return;

    size_t n = 0;
    if (utf8 && len > 0) {
        n = clamp_utf8_len(utf8, len, ZIUI_CLIP_BUF_CAP - 1);
        memcpy(st->clip_write_buf, utf8, n);
    }
    st->clip_write_buf[n] = '\0';
    st->clip_write_len = n;

    if (!st->data_device_manager || !st->data_device) return;

    if (st->data_source) {
        wl_data_source_destroy(st->data_source);
        st->data_source = NULL;
    }

    st->data_source = wl_data_device_manager_create_data_source(st->data_device_manager);
    if (!st->data_source) return;

    wl_data_source_add_listener(st->data_source, &g_data_source_listener, st);
    wl_data_source_offer(st->data_source, "text/plain;charset=utf-8");
    wl_data_source_offer(st->data_source, "text/plain");
    wl_data_device_set_selection(st->data_device, st->data_source, st->last_input_serial);
    if (st->display) {
        wl_display_flush(st->display);
    }
}

void ziui_wl_request_redraw(void) {
    g_wl.frame_dirty = true;
}

bool ziui_wl_ime_has_pending(void) {
    return g_wl.ime_ready_commit_len > 0 || g_wl.ime_ready_preedit_len > 0;
}

void ziui_wl_ime_set_active(bool active, float caret_x, float caret_y, float caret_h) {
    ZiuiWlState *st = &g_wl;
    bool was_active = st->ime_requested_active;
    st->ime_requested_active = active;

    int32_t ix = (int32_t)lroundf(caret_x);
    int32_t iy = (int32_t)lroundf(caret_y);
    int32_t ih = caret_h > 4.0f ? (int32_t)lroundf(caret_h) : 18;
    bool rect_changed = !st->ime_rect_valid ||
        st->ime_rect_x != ix || st->ime_rect_y != iy || st->ime_rect_h != ih;

    st->ime_rect_x = ix;
    st->ime_rect_y = iy;
    st->ime_rect_w = 1;
    st->ime_rect_h = ih;
    st->ime_rect_valid = true;

    if (!st->text_input) return;

    if (active) {
        if (st->ime_entered) {
            if (!st->ime_enabled) {
                st->ime_enabled = true;
                ime_commit_state(st, true, false, true);
            } else if (rect_changed) {
                ime_commit_state(st, false, false, true);
            }
        }
    } else if (was_active || st->ime_enabled) {
        st->ime_ready_preedit_len = 0;
        st->ime_pending_preedit_len = 0;
        st->ime_pending_has_preedit = false;
        if (st->ime_enabled) {
            st->ime_enabled = false;
            ime_commit_state(st, false, true, false);
        }
    }
}

void ziui_wl_ime_poll(
    uint8_t *out_commit_utf8,
    size_t commit_cap,
    size_t *out_commit_len,
    uint8_t *out_preedit_utf8,
    size_t preedit_cap,
    size_t *out_preedit_len,
    bool *out_shift_down,
    bool *out_ime_active
) {
    ZiuiWlState *st = &g_wl;
    if (out_commit_len) *out_commit_len = 0;
    if (out_preedit_len) *out_preedit_len = 0;
    if (out_shift_down) *out_shift_down = (st->modifiers & ZIUI_MOD_SHIFT) != 0;
    if (out_ime_active) *out_ime_active = st->ime_requested_active;

    if (st->ime_ready_commit_len > 0 && out_commit_utf8 && commit_cap > 0 && out_commit_len) {
        size_t n = clamp_utf8_len(st->ime_ready_commit, st->ime_ready_commit_len, commit_cap);
        if (n > 0) {
            memcpy(out_commit_utf8, st->ime_ready_commit, n);
            *out_commit_len = n;
            size_t rem = st->ime_ready_commit_len - n;
            if (rem > 0) {
                memmove(st->ime_ready_commit, st->ime_ready_commit + n, rem);
                st->ime_ready_commit_len = rem;
                st->frame_dirty = true;
            } else {
                st->ime_ready_commit_len = 0;
            }
        } else {
            st->ime_ready_commit_len = 0;
        }
    }

    if (st->ime_ready_preedit_len > 0 && out_preedit_utf8 && preedit_cap > 0 && out_preedit_len) {
        size_t n = clamp_utf8_len(st->ime_ready_preedit, st->ime_ready_preedit_len, preedit_cap);
        memcpy(out_preedit_utf8, st->ime_ready_preedit, n);
        *out_preedit_len = n;
    }
}

bool ziui_wl_uses_csd(void) {
    return g_wl.use_csd;
}

void ziui_wl_begin_move(void) {
    ZiuiWlState *st = &g_wl;
    if (st->xdg_toplevel && st->seat && st->last_pointer_button_serial != 0) {
        xdg_toplevel_move(st->xdg_toplevel, st->seat, st->last_pointer_button_serial);
        wl_display_flush(st->display);
        /* Compositor takes an implicit pointer grab and will not deliver matching button release. */
        ZiuiWlEvent ev = make_base_event(st, ZIUI_EV_MOUSE_UP);
        ev.mouse_button = ZIUI_BTN_LEFT;
        emit_event(st, &ev);
    }
}

void ziui_wl_begin_resize(uint32_t edges) {
    ZiuiWlState *st = &g_wl;
    if (st->xdg_toplevel && st->seat && st->last_pointer_button_serial != 0 && edges != 0) {
        xdg_toplevel_resize(st->xdg_toplevel, st->seat, st->last_pointer_button_serial, edges);
        wl_display_flush(st->display);
        ZiuiWlEvent ev = make_base_event(st, ZIUI_EV_MOUSE_UP);
        ev.mouse_button = ZIUI_BTN_LEFT;
        emit_event(st, &ev);
    }
}

void ziui_wl_toggle_maximize(void) {
    ZiuiWlState *st = &g_wl;
    if (!st->xdg_toplevel) return;
    if (st->is_maximized) {
        xdg_toplevel_unset_maximized(st->xdg_toplevel);
    } else {
        xdg_toplevel_set_maximized(st->xdg_toplevel);
    }
    wl_display_flush(st->display);
}
