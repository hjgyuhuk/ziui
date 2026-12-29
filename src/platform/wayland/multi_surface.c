/*
 * ziui Multi-Surface Wayland + EGL (GLES 3.0) host for Linux desktop shell.
 * Manages one wl_display + one shared EGLContext (8-bit RGBA alpha, eglSwapInterval(0))
 * serving up to ZIUI_MS_MAX_SURFACES independent wl_surfaces with per-surface
 * wl_surface.frame pacing, input region control, and unified poll() event loop.
 */
#define _POSIX_C_SOURCE 200809L

#include <wayland-client.h>
#ifndef ZIUI_USE_VULKAN
#include <wayland-egl.h>
#include <EGL/egl.h>
#endif
#include <xkbcommon/xkbcommon.h>
#include "wayland_protocols.h"

#include <errno.h>
#include <fcntl.h>
#include <linux/input-event-codes.h>
#include <math.h>
#include <poll.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

#ifdef ZIUI_USE_VULKAN
extern bool ziui_vk_init(struct wl_display *wl_display);
extern void ziui_vk_shutdown(void);
extern bool ziui_vk_surface_create(int32_t id, struct wl_surface *wl_surface, int32_t fb_w, int32_t fb_h);
extern void ziui_vk_surface_resize(int32_t id, int32_t fb_w, int32_t fb_h);
extern void ziui_vk_surface_destroy(int32_t id);
extern bool ziui_vk_set_current_surface(int32_t id);
#endif

#ifndef EGL_OPENGL_ES3_BIT
#define EGL_OPENGL_ES3_BIT 0x00000040
#endif

#define ZIUI_MS_MAX_SURFACES 64
#define ZIUI_MS_EVENT_CAP 256

/* Event kind / button / modifier / key constants matching window.EventType */
enum {
    MS_EV_INVALID = 0,
    MS_EV_MOUSE_MOVE = 1,
    MS_EV_MOUSE_DOWN = 2,
    MS_EV_MOUSE_UP = 3,
    MS_EV_MOUSE_SCROLL = 4,
    MS_EV_KEY_DOWN = 5,
    MS_EV_KEY_UP = 6,
    MS_EV_CHAR = 7,
    MS_EV_RESIZED = 9,
    MS_EV_QUIT_REQUESTED = 11,
};

typedef struct {
    int32_t surface_id;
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
} ZiuiMsEvent;

typedef struct {
    bool in_use;
    int32_t id;
    bool transparent;
    bool configured;
    bool closed;
    bool frame_pending;
    bool needs_redraw;

    int32_t logical_w;
    int32_t logical_h;
    int32_t fb_w;
    int32_t fb_h;
    uint32_t scale_120; /* fractional-scale * 120 (default 120 = 1.0x) */
    float dpi_scale;

    struct wl_surface *wl_surface;
    struct xdg_surface *xdg_surface;
    struct xdg_toplevel *xdg_toplevel;
    struct zxdg_toplevel_decoration_v1 *decoration;
    struct wp_viewport *viewport;
    struct wp_fractional_scale_v1 *fractional_scale;
    struct wl_callback *frame_cb;
#ifndef ZIUI_USE_VULKAN
    struct wl_egl_window *egl_window;
    EGLSurface egl_surface;
#else
    bool has_vk_surface;
#endif
    struct wl_buffer *shm_buffer;
    bool shm_buffer_released;
} ZiuiMsSurface;

static struct {
    bool initialized;
    struct wl_display *display;
    struct wl_registry *registry;
    struct wl_compositor *compositor;
    struct wl_shm *shm;
    struct xdg_wm_base *xdg_wm_base;
    struct zxdg_decoration_manager_v1 *decoration_mgr;
    struct wp_viewporter *viewporter;
    struct wp_fractional_scale_manager_v1 *frac_scale_mgr;
    struct wp_cursor_shape_manager_v1 *cursor_shape_mgr;
    struct zwp_text_input_manager_v3 *text_input_mgr;
    struct wl_seat *seat;
    struct wl_pointer *pointer;
    struct wl_keyboard *keyboard;
    struct wp_cursor_shape_device_v1 *cursor_shape_dev;
    struct zwp_text_input_v3 *text_input;

    /* Native IME (zwp_text_input_v3) state shared across surfaces */
    int32_t ime_surface_id;
    int32_t ime_req_surface_id;
    bool ime_enabled;
    bool ime_rect_valid;
    int32_t ime_rect_x;
    int32_t ime_rect_y;
    int32_t ime_rect_w;
    int32_t ime_rect_h;
    char ime_pending_preedit[256];
    size_t ime_pending_preedit_len;
    bool ime_pending_has_preedit;
    char ime_pending_commit[256];
    size_t ime_pending_commit_len;
    bool ime_pending_has_commit;
    char ime_ready_preedit[256];
    size_t ime_ready_preedit_len;
    char ime_ready_commit[256];
    size_t ime_ready_commit_len;

    struct xkb_context *xkb_ctx;
    struct xkb_keymap *xkb_keymap;
    struct xkb_state *xkb_state;
    uint8_t mods;

#ifndef ZIUI_USE_VULKAN
    EGLDisplay egl_display;
    EGLConfig egl_config;
    EGLContext egl_context;
#endif

    ZiuiMsSurface surfaces[ZIUI_MS_MAX_SURFACES];
    int32_t pointer_surface_id;
    int32_t keyboard_surface_id;
    float pointer_x;
    float pointer_y;
    uint32_t pointer_enter_serial;
    uint32_t last_cursor_shape;
    uint32_t last_cursor_serial;

    ZiuiMsEvent events[ZIUI_MS_EVENT_CAP];
    uint32_t ev_head;
    uint32_t ev_tail;
} g_ms;

static void push_event(const ZiuiMsEvent *ev) {
    uint32_t next = (g_ms.ev_tail + 1) % ZIUI_MS_EVENT_CAP;
    if (next == g_ms.ev_head) {
        g_ms.ev_head = (g_ms.ev_head + 1) % ZIUI_MS_EVENT_CAP;
    }
    g_ms.events[g_ms.ev_tail] = *ev;
    g_ms.ev_tail = next;
}

static ZiuiMsSurface *find_surface_by_wl(struct wl_surface *wl_surf) {
    if (!wl_surf) return NULL;
    for (int i = 0; i < ZIUI_MS_MAX_SURFACES; ++i) {
        if (g_ms.surfaces[i].in_use && g_ms.surfaces[i].wl_surface == wl_surf) {
            return &g_ms.surfaces[i];
        }
    }
    return NULL;
}

static void update_surface_geometry(ZiuiMsSurface *s) {
    if (s->logical_w < 1) s->logical_w = 1;
    if (s->logical_h < 1) s->logical_h = 1;
    s->dpi_scale = (float)s->scale_120 / 120.0f;
    if (s->dpi_scale < 1.0f) s->dpi_scale = 1.0f;

    int32_t new_fb_w = (int32_t)lroundf((float)s->logical_w * s->dpi_scale);
    int32_t new_fb_h = (int32_t)lroundf((float)s->logical_h * s->dpi_scale);
    if (new_fb_w < 1) new_fb_w = 1;
    if (new_fb_h < 1) new_fb_h = 1;

    bool changed = (new_fb_w != s->fb_w || new_fb_h != s->fb_h);
    s->fb_w = new_fb_w;
    s->fb_h = new_fb_h;

    if (s->viewport) {
        wp_viewport_set_destination(s->viewport, s->logical_w, s->logical_h);
    } else {
        wl_surface_set_buffer_scale(s->wl_surface, (int32_t)lroundf(s->dpi_scale));
    }
#ifndef ZIUI_USE_VULKAN
    if (s->egl_window) {
        wl_egl_window_resize(s->egl_window, s->fb_w, s->fb_h, 0, 0);
    }
#else
    if (s->has_vk_surface) {
        ziui_vk_surface_resize(s->id, s->fb_w, s->fb_h);
    }
#endif
    if (changed) {
        s->needs_redraw = true;
        ZiuiMsEvent ev = {0};
        ev.surface_id = s->id;
        ev.kind = MS_EV_RESIZED;
        ev.fb_w = s->fb_w;
        ev.fb_h = s->fb_h;
        ev.dpi_scale = s->dpi_scale;
        push_event(&ev);
    }
}

/* ---- Frame pacing callback ---- */

static void on_frame_done(void *data, struct wl_callback *cb, uint32_t time) {
    (void)time;
    ZiuiMsSurface *s = (ZiuiMsSurface *)data;
    if (s->frame_cb == cb) {
        s->frame_cb = NULL;
    }
    wl_callback_destroy(cb);
    s->frame_pending = false;
}

static const struct wl_callback_listener k_frame_listener = {
    .done = on_frame_done,
};

/* ---- Fractional scale ---- */

static void on_preferred_scale(void *data, struct wp_fractional_scale_v1 *fs, uint32_t scale) {
    (void)fs;
    ZiuiMsSurface *s = (ZiuiMsSurface *)data;
    if (scale >= 120 && scale != s->scale_120) {
        s->scale_120 = scale;
        update_surface_geometry(s);
    }
}

static const struct wp_fractional_scale_v1_listener k_frac_scale_listener = {
    .preferred_scale = on_preferred_scale,
};

/* ---- XDG shell ---- */

static void on_xdg_wm_base_ping(void *data, struct xdg_wm_base *base, uint32_t serial) {
    (void)data;
    xdg_wm_base_pong(base, serial);
}

static const struct xdg_wm_base_listener k_xdg_wm_base_listener = {
    .ping = on_xdg_wm_base_ping,
};

static void on_xdg_surface_configure(void *data, struct xdg_surface *xdg_surf, uint32_t serial) {
    ZiuiMsSurface *s = (ZiuiMsSurface *)data;
    xdg_surface_ack_configure(xdg_surf, serial);
    s->configured = true;
    s->needs_redraw = true;
    update_surface_geometry(s);
}

static const struct xdg_surface_listener k_xdg_surface_listener = {
    .configure = on_xdg_surface_configure,
};

static void on_xdg_toplevel_configure(void *data, struct xdg_toplevel *tl, int32_t w, int32_t h, struct wl_array *states) {
    (void)tl;
    (void)states;
    ZiuiMsSurface *s = (ZiuiMsSurface *)data;
    if (w > 0 && h > 0) {
        s->logical_w = w;
        s->logical_h = h;
    }
}

static void on_xdg_toplevel_close(void *data, struct xdg_toplevel *tl) {
    (void)tl;
    ZiuiMsSurface *s = (ZiuiMsSurface *)data;
    s->closed = true;
    ZiuiMsEvent ev = {0};
    ev.surface_id = s->id;
    ev.kind = MS_EV_QUIT_REQUESTED;
    push_event(&ev);
}

static void on_xdg_toplevel_configure_bounds(void *data, struct xdg_toplevel *tl, int32_t w, int32_t h) {
    (void)data; (void)tl; (void)w; (void)h;
}

static void on_xdg_toplevel_wm_caps(void *data, struct xdg_toplevel *tl, struct wl_array *caps) {
    (void)data; (void)tl; (void)caps;
}

static const struct xdg_toplevel_listener k_xdg_toplevel_listener = {
    .configure = on_xdg_toplevel_configure,
    .close = on_xdg_toplevel_close,
    .configure_bounds = on_xdg_toplevel_configure_bounds,
    .wm_capabilities = on_xdg_toplevel_wm_caps,
};

/* ---- Pointer ---- */

static void on_pointer_enter(void *data, struct wl_pointer *p, uint32_t serial, struct wl_surface *surf, wl_fixed_t sx, wl_fixed_t sy) {
    (void)data; (void)p;
    ZiuiMsSurface *s = find_surface_by_wl(surf);
    g_ms.pointer_enter_serial = serial;
    g_ms.pointer_surface_id = s ? s->id : -1;
    g_ms.pointer_x = (float)wl_fixed_to_double(sx);
    g_ms.pointer_y = (float)wl_fixed_to_double(sy);
    if (s && g_ms.cursor_shape_dev) {
        wp_cursor_shape_device_v1_set_shape(g_ms.cursor_shape_dev, serial, WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_DEFAULT);
        g_ms.last_cursor_shape = WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_DEFAULT;
        g_ms.last_cursor_serial = serial;
    }
    if (s) {
        s->needs_redraw = true;
        ZiuiMsEvent ev = {0};
        ev.surface_id = s->id;
        ev.kind = MS_EV_MOUSE_MOVE;
        ev.mouse_x = g_ms.pointer_x;
        ev.mouse_y = g_ms.pointer_y;
        ev.modifiers = g_ms.mods;
        push_event(&ev);
    }
}

static void on_pointer_leave(void *data, struct wl_pointer *p, uint32_t serial, struct wl_surface *surf) {
    (void)data; (void)p; (void)serial;
    ZiuiMsSurface *s = find_surface_by_wl(surf);
    if (s && g_ms.pointer_surface_id == s->id) {
        if (g_ms.cursor_shape_dev && g_ms.last_cursor_shape != 0 && g_ms.last_cursor_shape != WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_DEFAULT) {
            wp_cursor_shape_device_v1_set_shape(g_ms.cursor_shape_dev, g_ms.pointer_enter_serial, WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_DEFAULT);
        }
        g_ms.pointer_surface_id = -1;
        g_ms.last_cursor_shape = 0;
        s->needs_redraw = true;
        ZiuiMsEvent ev = {0};
        ev.surface_id = s->id;
        ev.kind = MS_EV_MOUSE_MOVE;
        ev.mouse_x = -10000.0f;
        ev.mouse_y = -10000.0f;
        ev.modifiers = g_ms.mods;
        push_event(&ev);
    }
}

static void on_pointer_motion(void *data, struct wl_pointer *p, uint32_t time, wl_fixed_t sx, wl_fixed_t sy) {
    (void)data; (void)p; (void)time;
    g_ms.pointer_x = (float)wl_fixed_to_double(sx);
    g_ms.pointer_y = (float)wl_fixed_to_double(sy);
    if (g_ms.pointer_surface_id >= 0 && g_ms.pointer_surface_id < ZIUI_MS_MAX_SURFACES) {
        ZiuiMsSurface *s = &g_ms.surfaces[g_ms.pointer_surface_id];
        if (s->in_use) {
            s->needs_redraw = true;
            ZiuiMsEvent ev = {0};
            ev.surface_id = s->id;
            ev.kind = MS_EV_MOUSE_MOVE;
            ev.mouse_x = g_ms.pointer_x;
            ev.mouse_y = g_ms.pointer_y;
            ev.modifiers = g_ms.mods;
            push_event(&ev);
        }
    }
}

static void on_pointer_button(void *data, struct wl_pointer *p, uint32_t serial, uint32_t time, uint32_t button, uint32_t state) {
    (void)data; (void)p; (void)serial; (void)time;
    if (g_ms.pointer_surface_id < 0 || g_ms.pointer_surface_id >= ZIUI_MS_MAX_SURFACES) return;
    ZiuiMsSurface *s = &g_ms.surfaces[g_ms.pointer_surface_id];
    if (!s->in_use) return;

    int32_t btn = 0;
    if (button == BTN_LEFT) btn = 1;
    else if (button == BTN_RIGHT) btn = 2;
    else if (button == BTN_MIDDLE) btn = 3;
    else return;

    s->needs_redraw = true;
    ZiuiMsEvent ev = {0};
    ev.surface_id = s->id;
    ev.kind = (state == WL_POINTER_BUTTON_STATE_PRESSED) ? MS_EV_MOUSE_DOWN : MS_EV_MOUSE_UP;
    ev.mouse_x = g_ms.pointer_x;
    ev.mouse_y = g_ms.pointer_y;
    ev.mouse_button = btn;
    ev.modifiers = g_ms.mods;
    push_event(&ev);
}

static void on_pointer_axis(void *data, struct wl_pointer *p, uint32_t time, uint32_t axis, wl_fixed_t value) {
    (void)data; (void)p; (void)time;
    if (g_ms.pointer_surface_id < 0 || g_ms.pointer_surface_id >= ZIUI_MS_MAX_SURFACES) return;
    ZiuiMsSurface *s = &g_ms.surfaces[g_ms.pointer_surface_id];
    if (!s->in_use) return;

    float v = -(float)wl_fixed_to_double(value) / 10.0f;
    s->needs_redraw = true;
    ZiuiMsEvent ev = {0};
    ev.surface_id = s->id;
    ev.kind = MS_EV_MOUSE_SCROLL;
    ev.mouse_x = g_ms.pointer_x;
    ev.mouse_y = g_ms.pointer_y;
    if (axis == WL_POINTER_AXIS_VERTICAL_SCROLL) ev.scroll_y = v;
    else ev.scroll_x = v;
    ev.modifiers = g_ms.mods;
    push_event(&ev);
}

static void on_pointer_frame(void *d, struct wl_pointer *p) { (void)d; (void)p; }
static void on_pointer_axis_source(void *d, struct wl_pointer *p, uint32_t s) { (void)d; (void)p; (void)s; }
static void on_pointer_axis_stop(void *d, struct wl_pointer *p, uint32_t t, uint32_t a) { (void)d; (void)p; (void)t; (void)a; }
static void on_pointer_axis_discrete(void *d, struct wl_pointer *p, uint32_t a, int32_t s) { (void)d; (void)p; (void)a; (void)s; }
static void on_pointer_axis_v120(void *d, struct wl_pointer *p, uint32_t a, int32_t v) { (void)d; (void)p; (void)a; (void)v; }
static void on_pointer_axis_rel_dir(void *d, struct wl_pointer *p, uint32_t a, uint32_t dir) { (void)d; (void)p; (void)a; (void)dir; }

static const struct wl_pointer_listener k_pointer_listener = {
    .enter = on_pointer_enter,
    .leave = on_pointer_leave,
    .motion = on_pointer_motion,
    .button = on_pointer_button,
    .axis = on_pointer_axis,
    .frame = on_pointer_frame,
    .axis_source = on_pointer_axis_source,
    .axis_stop = on_pointer_axis_stop,
    .axis_discrete = on_pointer_axis_discrete,
    .axis_value120 = on_pointer_axis_v120,
    .axis_relative_direction = on_pointer_axis_rel_dir,
};

/* ---- Keyboard ---- */

static int32_t map_evdev_key(uint32_t key) {
    switch (key) {
        case KEY_ESC: return 49;
        case KEY_ENTER: return 50;
        case KEY_TAB: return 51;
        case KEY_BACKSPACE: return 52;
        case KEY_DELETE: return 54;
        case KEY_RIGHT: return 55;
        case KEY_LEFT: return 56;
        case KEY_DOWN: return 57;
        case KEY_UP: return 58;
        case KEY_HOME: return 61;
        case KEY_END: return 62;
        case KEY_SPACE: return 1;
        default: return 0;
    }
}

static void on_kb_keymap(void *data, struct wl_keyboard *kb, uint32_t fmt, int32_t fd, uint32_t size) {
    (void)data; (void)kb;
    if (fmt != WL_KEYBOARD_KEYMAP_FORMAT_XKB_V1 || !g_ms.xkb_ctx) {
        close(fd);
        return;
    }
    char *map = mmap(NULL, size, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    if (map == MAP_FAILED) return;

    if (g_ms.xkb_state) xkb_state_unref(g_ms.xkb_state);
    if (g_ms.xkb_keymap) xkb_keymap_unref(g_ms.xkb_keymap);
    g_ms.xkb_keymap = xkb_keymap_new_from_string(g_ms.xkb_ctx, map, XKB_KEYMAP_FORMAT_TEXT_V1, XKB_KEYMAP_COMPILE_NO_FLAGS);
    munmap(map, size);
    g_ms.xkb_state = g_ms.xkb_keymap ? xkb_state_new(g_ms.xkb_keymap) : NULL;
}

static void on_kb_enter(void *data, struct wl_keyboard *kb, uint32_t serial, struct wl_surface *surf, struct wl_array *keys) {
    (void)data; (void)kb; (void)serial; (void)keys;
    ZiuiMsSurface *s = find_surface_by_wl(surf);
    g_ms.keyboard_surface_id = s ? s->id : -1;
}

static void on_kb_leave(void *data, struct wl_keyboard *kb, uint32_t serial, struct wl_surface *surf) {
    (void)data; (void)kb; (void)serial;
    ZiuiMsSurface *s = find_surface_by_wl(surf);
    if (s && g_ms.keyboard_surface_id == s->id) {
        g_ms.keyboard_surface_id = -1;
    }
}

static void on_kb_key(void *data, struct wl_keyboard *kb, uint32_t serial, uint32_t time, uint32_t key, uint32_t state) {
    (void)data; (void)kb; (void)serial; (void)time;
    if (g_ms.keyboard_surface_id < 0 || g_ms.keyboard_surface_id >= ZIUI_MS_MAX_SURFACES) return;
    ZiuiMsSurface *s = &g_ms.surfaces[g_ms.keyboard_surface_id];
    if (!s->in_use) return;

    bool pressed = (state == WL_KEYBOARD_KEY_STATE_PRESSED);
    s->needs_redraw = true;

    ZiuiMsEvent ev = {0};
    ev.surface_id = s->id;
    ev.kind = pressed ? MS_EV_KEY_DOWN : MS_EV_KEY_UP;
    ev.key_code = map_evdev_key(key);
    ev.modifiers = g_ms.mods;
    push_event(&ev);

    if (pressed && g_ms.xkb_state) {
        uint32_t cp = xkb_state_key_get_utf32(g_ms.xkb_state, key + 8);
        if (cp >= 32 && cp != 127) {
            ZiuiMsEvent cev = {0};
            cev.surface_id = s->id;
            cev.kind = MS_EV_CHAR;
            cev.char_code = cp;
            cev.modifiers = g_ms.mods;
            push_event(&cev);
        }
    }
}

static void on_kb_modifiers(void *data, struct wl_keyboard *kb, uint32_t serial, uint32_t dep, uint32_t lat, uint32_t lck, uint32_t grp) {
    (void)data; (void)kb; (void)serial;
    if (!g_ms.xkb_state) return;
    xkb_state_update_mask(g_ms.xkb_state, dep, lat, lck, 0, 0, grp);
    uint8_t m = 0;
    if (xkb_state_mod_name_is_active(g_ms.xkb_state, XKB_MOD_NAME_SHIFT, XKB_STATE_MODS_EFFECTIVE) > 0) m |= 1 << 0;
    if (xkb_state_mod_name_is_active(g_ms.xkb_state, XKB_MOD_NAME_CTRL, XKB_STATE_MODS_EFFECTIVE) > 0) m |= 1 << 1;
    if (xkb_state_mod_name_is_active(g_ms.xkb_state, XKB_MOD_NAME_ALT, XKB_STATE_MODS_EFFECTIVE) > 0) m |= 1 << 2;
    if (xkb_state_mod_name_is_active(g_ms.xkb_state, XKB_MOD_NAME_LOGO, XKB_STATE_MODS_EFFECTIVE) > 0) m |= 1 << 3;
    if (m != g_ms.mods && g_ms.keyboard_surface_id >= 0 && g_ms.keyboard_surface_id < ZIUI_MS_MAX_SURFACES) {
        if (g_ms.surfaces[g_ms.keyboard_surface_id].in_use) {
            g_ms.surfaces[g_ms.keyboard_surface_id].needs_redraw = true;
        }
    }
    g_ms.mods = m;
}

static void on_kb_repeat_info(void *d, struct wl_keyboard *k, int32_t r, int32_t del) { (void)d; (void)k; (void)r; (void)del; }

static const struct wl_keyboard_listener k_keyboard_listener = {
    .keymap = on_kb_keymap,
    .enter = on_kb_enter,
    .leave = on_kb_leave,
    .key = on_kb_key,
    .modifiers = on_kb_modifiers,
    .repeat_info = on_kb_repeat_info,
};

/* ---- Native IME (zwp_text_input_v3) ---- */

static size_t ms_clamp_utf8_len(const char *s, size_t len, size_t max_bytes) {
    if (len <= max_bytes) return len;
    size_t n = max_bytes;
    while (n > 0 && (((uint8_t)s[n]) & 0xC0) == 0x80) n--;
    return n;
}

static void ms_ime_commit_state(bool send_enable, bool send_disable, bool send_rect) {
    if (!g_ms.text_input) return;
    if (send_enable) zwp_text_input_v3_enable(g_ms.text_input);
    if (send_disable) zwp_text_input_v3_disable(g_ms.text_input);
    if (send_rect && g_ms.ime_rect_valid) {
        zwp_text_input_v3_set_cursor_rectangle(
            g_ms.text_input, g_ms.ime_rect_x, g_ms.ime_rect_y, g_ms.ime_rect_w, g_ms.ime_rect_h
        );
    }
    zwp_text_input_v3_commit(g_ms.text_input);
}

static void on_text_input_enter(void *data, struct zwp_text_input_v3 *ti, struct wl_surface *surface) {
    (void)data;
    (void)ti;
    ZiuiMsSurface *s = find_surface_by_wl(surface);
    g_ms.ime_surface_id = s ? s->id : -1;
    if (s && g_ms.ime_req_surface_id == s->id && !g_ms.ime_enabled) {
        g_ms.ime_enabled = true;
        ms_ime_commit_state(true, false, true);
    }
}

static void ms_ime_clear_buffers(void) {
    g_ms.ime_pending_preedit_len = 0;
    g_ms.ime_pending_has_preedit = false;
    g_ms.ime_pending_commit_len = 0;
    g_ms.ime_pending_has_commit = false;
    g_ms.ime_ready_preedit_len = 0;
    g_ms.ime_ready_commit_len = 0;
}

static void on_text_input_leave(void *data, struct zwp_text_input_v3 *ti, struct wl_surface *surface) {
    (void)data;
    (void)ti;
    ZiuiMsSurface *s = find_surface_by_wl(surface);
    if (s && g_ms.ime_surface_id == s->id) {
        s->needs_redraw = true;
    } else if (g_ms.ime_surface_id >= 0 && g_ms.ime_surface_id < ZIUI_MS_MAX_SURFACES && g_ms.surfaces[g_ms.ime_surface_id].in_use) {
        g_ms.surfaces[g_ms.ime_surface_id].needs_redraw = true;
    }
    g_ms.ime_surface_id = -1;
    ms_ime_clear_buffers();
    if (g_ms.ime_enabled) {
        g_ms.ime_enabled = false;
        ms_ime_commit_state(false, true, false);
    }
}

static void on_text_input_preedit_string(void *data, struct zwp_text_input_v3 *ti,
                                         const char *text, int32_t cursor_begin, int32_t cursor_end) {
    (void)data;
    (void)ti;
    (void)cursor_begin;
    (void)cursor_end;
    g_ms.ime_pending_has_preedit = true;
    if (!text || text[0] == '\0') {
        g_ms.ime_pending_preedit_len = 0;
        return;
    }
    size_t n = ms_clamp_utf8_len(text, strlen(text), sizeof(g_ms.ime_pending_preedit));
    memcpy(g_ms.ime_pending_preedit, text, n);
    g_ms.ime_pending_preedit_len = n;
}

static void on_text_input_commit_string(void *data, struct zwp_text_input_v3 *ti, const char *text) {
    (void)data;
    (void)ti;
    g_ms.ime_pending_has_commit = true;
    if (!text || text[0] == '\0') {
        g_ms.ime_pending_commit_len = 0;
        return;
    }
    size_t n = ms_clamp_utf8_len(text, strlen(text), sizeof(g_ms.ime_pending_commit));
    memcpy(g_ms.ime_pending_commit, text, n);
    g_ms.ime_pending_commit_len = n;
}

static void on_text_input_delete_surrounding_text(void *data, struct zwp_text_input_v3 *ti,
                                                  uint32_t before_length, uint32_t after_length) {
    (void)data; (void)ti; (void)before_length; (void)after_length;
}

static void on_text_input_done(void *data, struct zwp_text_input_v3 *ti, uint32_t serial) {
    (void)data;
    (void)ti;
    (void)serial;

    if (g_ms.ime_pending_has_commit && g_ms.ime_pending_commit_len > 0) {
        size_t avail = sizeof(g_ms.ime_ready_commit) - g_ms.ime_ready_commit_len;
        size_t n = ms_clamp_utf8_len(g_ms.ime_pending_commit, g_ms.ime_pending_commit_len, avail);
        if (n > 0) {
            memcpy(g_ms.ime_ready_commit + g_ms.ime_ready_commit_len, g_ms.ime_pending_commit, n);
            g_ms.ime_ready_commit_len += n;
        }
    }

    if (g_ms.ime_pending_has_preedit) {
        memcpy(g_ms.ime_ready_preedit, g_ms.ime_pending_preedit, g_ms.ime_pending_preedit_len);
        g_ms.ime_ready_preedit_len = g_ms.ime_pending_preedit_len;
    } else {
        g_ms.ime_ready_preedit_len = 0;
    }

    g_ms.ime_pending_has_preedit = false;
    g_ms.ime_pending_preedit_len = 0;
    g_ms.ime_pending_has_commit = false;
    g_ms.ime_pending_commit_len = 0;

    if (g_ms.ime_surface_id >= 0 && g_ms.ime_surface_id < ZIUI_MS_MAX_SURFACES && g_ms.surfaces[g_ms.ime_surface_id].in_use) {
        g_ms.surfaces[g_ms.ime_surface_id].needs_redraw = true;
    }
}

static const struct zwp_text_input_v3_listener k_text_input_listener = {
    .enter = on_text_input_enter,
    .leave = on_text_input_leave,
    .preedit_string = on_text_input_preedit_string,
    .commit_string = on_text_input_commit_string,
    .delete_surrounding_text = on_text_input_delete_surrounding_text,
    .done = on_text_input_done,
};

static void ensure_text_input_bound(void) {
    if (g_ms.text_input_mgr && g_ms.seat && !g_ms.text_input) {
        g_ms.text_input = zwp_text_input_manager_v3_get_text_input(g_ms.text_input_mgr, g_ms.seat);
        if (g_ms.text_input) {
            zwp_text_input_v3_add_listener(g_ms.text_input, &k_text_input_listener, NULL);
        }
    }
}

/* ---- Seat & Registry ---- */

static void on_seat_capabilities(void *data, struct wl_seat *seat, uint32_t caps) {
    (void)data;
    if ((caps & WL_SEAT_CAPABILITY_POINTER) && !g_ms.pointer) {
        g_ms.pointer = wl_seat_get_pointer(seat);
        wl_pointer_add_listener(g_ms.pointer, &k_pointer_listener, NULL);
        if (g_ms.cursor_shape_mgr && !g_ms.cursor_shape_dev) {
            g_ms.cursor_shape_dev = wp_cursor_shape_manager_v1_get_pointer(g_ms.cursor_shape_mgr, g_ms.pointer);
        }
    } else if (!(caps & WL_SEAT_CAPABILITY_POINTER) && g_ms.pointer) {
        if (g_ms.cursor_shape_dev) {
            wp_cursor_shape_device_v1_destroy(g_ms.cursor_shape_dev);
            g_ms.cursor_shape_dev = NULL;
        }
        wl_pointer_destroy(g_ms.pointer);
        g_ms.pointer = NULL;
        g_ms.pointer_surface_id = -1;
        g_ms.last_cursor_shape = 0;
    }
    if ((caps & WL_SEAT_CAPABILITY_KEYBOARD) && !g_ms.keyboard) {
        g_ms.keyboard = wl_seat_get_keyboard(seat);
        wl_keyboard_add_listener(g_ms.keyboard, &k_keyboard_listener, NULL);
    } else if (!(caps & WL_SEAT_CAPABILITY_KEYBOARD) && g_ms.keyboard) {
        wl_keyboard_destroy(g_ms.keyboard);
        g_ms.keyboard = NULL;
        g_ms.keyboard_surface_id = -1;
    }
}

static void on_seat_name(void *d, struct wl_seat *s, const char *n) { (void)d; (void)s; (void)n; }

static const struct wl_seat_listener k_seat_listener = {
    .capabilities = on_seat_capabilities,
    .name = on_seat_name,
};

static void on_registry_global(void *data, struct wl_registry *reg, uint32_t name, const char *iface, uint32_t ver) {
    (void)data;
    if (strcmp(iface, wl_compositor_interface.name) == 0) {
        g_ms.compositor = wl_registry_bind(reg, name, &wl_compositor_interface, ver < 4 ? ver : 4);
    } else if (strcmp(iface, wl_shm_interface.name) == 0) {
        g_ms.shm = wl_registry_bind(reg, name, &wl_shm_interface, 1);
    } else if (strcmp(iface, xdg_wm_base_interface.name) == 0) {
        g_ms.xdg_wm_base = wl_registry_bind(reg, name, &xdg_wm_base_interface, ver < 2 ? ver : 2);
        xdg_wm_base_add_listener(g_ms.xdg_wm_base, &k_xdg_wm_base_listener, NULL);
    } else if (strcmp(iface, zxdg_decoration_manager_v1_interface.name) == 0) {
        g_ms.decoration_mgr = wl_registry_bind(reg, name, &zxdg_decoration_manager_v1_interface, 1);
    } else if (strcmp(iface, wp_viewporter_interface.name) == 0) {
        g_ms.viewporter = wl_registry_bind(reg, name, &wp_viewporter_interface, 1);
    } else if (strcmp(iface, wp_fractional_scale_manager_v1_interface.name) == 0) {
        g_ms.frac_scale_mgr = wl_registry_bind(reg, name, &wp_fractional_scale_manager_v1_interface, 1);
    } else if (strcmp(iface, wp_cursor_shape_manager_v1_interface.name) == 0) {
        g_ms.cursor_shape_mgr = wl_registry_bind(reg, name, &wp_cursor_shape_manager_v1_interface, 1);
        if (g_ms.pointer && !g_ms.cursor_shape_dev) {
            g_ms.cursor_shape_dev = wp_cursor_shape_manager_v1_get_pointer(g_ms.cursor_shape_mgr, g_ms.pointer);
        }
    } else if (strcmp(iface, zwp_text_input_manager_v3_interface.name) == 0) {
        g_ms.text_input_mgr = wl_registry_bind(reg, name, &zwp_text_input_manager_v3_interface, 1);
        ensure_text_input_bound();
    } else if (strcmp(iface, wl_seat_interface.name) == 0) {
        g_ms.seat = wl_registry_bind(reg, name, &wl_seat_interface, ver < 5 ? ver : 5);
        wl_seat_add_listener(g_ms.seat, &k_seat_listener, NULL);
        ensure_text_input_bound();
    }
}

static void on_registry_remove(void *d, struct wl_registry *r, uint32_t n) { (void)d; (void)r; (void)n; }

static const struct wl_registry_listener k_registry_listener = {
    .global = on_registry_global,
    .global_remove = on_registry_remove,
};

/* ---- Public C API ---- */

void ziui_ms_shutdown(void);

bool ziui_ms_init(void) {
    if (g_ms.initialized) return true;
    memset(&g_ms, 0, sizeof(g_ms));
    g_ms.pointer_surface_id = -1;
    g_ms.keyboard_surface_id = -1;
    g_ms.ime_surface_id = -1;
    g_ms.ime_req_surface_id = -1;

    g_ms.display = wl_display_connect(NULL);
    if (!g_ms.display) return false;

    g_ms.xkb_ctx = xkb_context_new(XKB_CONTEXT_NO_FLAGS);
    g_ms.registry = wl_display_get_registry(g_ms.display);
    wl_registry_add_listener(g_ms.registry, &k_registry_listener, NULL);
    wl_display_roundtrip(g_ms.display);
    wl_display_roundtrip(g_ms.display);

    if (!g_ms.compositor || !g_ms.xdg_wm_base) goto fail;

#ifndef ZIUI_USE_VULKAN
    g_ms.egl_display = eglGetDisplay((EGLNativeDisplayType)g_ms.display);
    if (g_ms.egl_display == EGL_NO_DISPLAY) goto fail;
    if (!eglInitialize(g_ms.egl_display, NULL, NULL)) {
        g_ms.egl_display = EGL_NO_DISPLAY;
        goto fail;
    }
    if (!eglBindAPI(EGL_OPENGL_ES_API)) goto fail;

    const EGLint cfg_attribs[] = {
        EGL_SURFACE_TYPE, EGL_WINDOW_BIT,
        EGL_RENDERABLE_TYPE, EGL_OPENGL_ES3_BIT,
        EGL_RED_SIZE, 8,
        EGL_GREEN_SIZE, 8,
        EGL_BLUE_SIZE, 8,
        EGL_ALPHA_SIZE, 8,
        EGL_NONE,
    };
    EGLint num_cfg = 0;
    if (!eglChooseConfig(g_ms.egl_display, cfg_attribs, &g_ms.egl_config, 1, &num_cfg) || num_cfg < 1) {
        goto fail;
    }

    const EGLint ctx_attribs[] = {
        EGL_CONTEXT_CLIENT_VERSION, 3,
        EGL_NONE,
    };
    g_ms.egl_context = eglCreateContext(g_ms.egl_display, g_ms.egl_config, EGL_NO_CONTEXT, ctx_attribs);
    if (g_ms.egl_context == EGL_NO_CONTEXT) goto fail;
#else
    if (!ziui_vk_init(g_ms.display)) goto fail;
#endif

    g_ms.initialized = true;
    return true;

fail:
    g_ms.initialized = true;
    ziui_ms_shutdown();
    return false;
}

void ziui_ms_destroy_surface(int32_t id) {
    if (id < 0 || id >= ZIUI_MS_MAX_SURFACES) return;
    ZiuiMsSurface *s = &g_ms.surfaces[id];
    if (!s->in_use) return;

    if (g_ms.pointer_surface_id == id) {
        if (g_ms.cursor_shape_dev && g_ms.last_cursor_shape != 0 && g_ms.last_cursor_shape != WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_DEFAULT) {
            wp_cursor_shape_device_v1_set_shape(g_ms.cursor_shape_dev, g_ms.pointer_enter_serial, WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_DEFAULT);
        }
        g_ms.pointer_surface_id = -1;
        g_ms.last_cursor_shape = 0;
    }
    if (g_ms.keyboard_surface_id == id) g_ms.keyboard_surface_id = -1;
    if (g_ms.ime_surface_id == id || g_ms.ime_req_surface_id == id) {
        if (g_ms.ime_surface_id == id) g_ms.ime_surface_id = -1;
        if (g_ms.ime_req_surface_id == id) g_ms.ime_req_surface_id = -1;
        ms_ime_clear_buffers();
        if (g_ms.ime_enabled) {
            g_ms.ime_enabled = false;
            ms_ime_commit_state(false, true, false);
        }
    }

    if (s->frame_cb) wl_callback_destroy(s->frame_cb);
#ifndef ZIUI_USE_VULKAN
    if (s->egl_surface != EGL_NO_SURFACE) {
        if (eglGetCurrentSurface(EGL_DRAW) == s->egl_surface ||
            eglGetCurrentSurface(EGL_READ) == s->egl_surface)
        {
            eglMakeCurrent(g_ms.egl_display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
        }
        eglDestroySurface(g_ms.egl_display, s->egl_surface);
    }
    if (s->egl_window) wl_egl_window_destroy(s->egl_window);
#else
    if (s->has_vk_surface) {
        ziui_vk_surface_destroy(id);
        s->has_vk_surface = false;
    }
#endif
    if (s->shm_buffer) wl_buffer_destroy(s->shm_buffer);
    if (s->decoration) zxdg_toplevel_decoration_v1_destroy(s->decoration);
    if (s->xdg_toplevel) xdg_toplevel_destroy(s->xdg_toplevel);
    if (s->xdg_surface) xdg_surface_destroy(s->xdg_surface);
    if (s->fractional_scale) wp_fractional_scale_v1_destroy(s->fractional_scale);
    if (s->viewport) wp_viewport_destroy(s->viewport);
    if (s->wl_surface) wl_surface_destroy(s->wl_surface);

    memset(s, 0, sizeof(*s));
}

void ziui_ms_shutdown(void) {
    if (!g_ms.initialized) return;
    for (int i = 0; i < ZIUI_MS_MAX_SURFACES; ++i) {
        if (g_ms.surfaces[i].in_use) ziui_ms_destroy_surface(i);
    }
#ifndef ZIUI_USE_VULKAN
    if (g_ms.egl_display != EGL_NO_DISPLAY) {
        eglMakeCurrent(g_ms.egl_display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
        if (g_ms.egl_context != EGL_NO_CONTEXT) eglDestroyContext(g_ms.egl_display, g_ms.egl_context);
        eglTerminate(g_ms.egl_display);
    }
#else
    ziui_vk_shutdown();
#endif
    if (g_ms.text_input) zwp_text_input_v3_destroy(g_ms.text_input);
    if (g_ms.cursor_shape_dev) wp_cursor_shape_device_v1_destroy(g_ms.cursor_shape_dev);
    if (g_ms.pointer) wl_pointer_destroy(g_ms.pointer);
    if (g_ms.keyboard) wl_keyboard_destroy(g_ms.keyboard);
    if (g_ms.seat) wl_seat_destroy(g_ms.seat);
    if (g_ms.text_input_mgr) zwp_text_input_manager_v3_destroy(g_ms.text_input_mgr);
    if (g_ms.cursor_shape_mgr) wp_cursor_shape_manager_v1_destroy(g_ms.cursor_shape_mgr);
    if (g_ms.frac_scale_mgr) wp_fractional_scale_manager_v1_destroy(g_ms.frac_scale_mgr);
    if (g_ms.viewporter) wp_viewporter_destroy(g_ms.viewporter);
    if (g_ms.decoration_mgr) zxdg_decoration_manager_v1_destroy(g_ms.decoration_mgr);
    if (g_ms.xdg_wm_base) xdg_wm_base_destroy(g_ms.xdg_wm_base);
    if (g_ms.shm) wl_shm_destroy(g_ms.shm);
    if (g_ms.compositor) wl_compositor_destroy(g_ms.compositor);
    if (g_ms.registry) wl_registry_destroy(g_ms.registry);
    if (g_ms.xkb_state) xkb_state_unref(g_ms.xkb_state);
    if (g_ms.xkb_keymap) xkb_keymap_unref(g_ms.xkb_keymap);
    if (g_ms.xkb_ctx) xkb_context_unref(g_ms.xkb_ctx);
    if (g_ms.display) wl_display_disconnect(g_ms.display);
    memset(&g_ms, 0, sizeof(g_ms));
}

int32_t ziui_ms_create_window(const char *title, int32_t width, int32_t height, bool transparent) {
    if (!g_ms.initialized) return -1;
    int32_t id = -1;
    for (int i = 0; i < ZIUI_MS_MAX_SURFACES; ++i) {
        if (!g_ms.surfaces[i].in_use) { id = i; break; }
    }
    if (id < 0) return -1;

    ZiuiMsSurface *s = &g_ms.surfaces[id];
    memset(s, 0, sizeof(*s));
    s->in_use = true;
    s->id = id;
    s->transparent = transparent;
    s->logical_w = width > 0 ? width : 400;
    s->logical_h = height > 0 ? height : 300;
    s->scale_120 = 120;
    s->dpi_scale = 1.0f;
    s->fb_w = s->logical_w;
    s->fb_h = s->logical_h;
    s->needs_redraw = true;

    s->wl_surface = wl_compositor_create_surface(g_ms.compositor);
    if (!s->wl_surface) { ziui_ms_destroy_surface(id); return -1; }

    if (!transparent) {
        struct wl_region *opaque = wl_compositor_create_region(g_ms.compositor);
        wl_region_add(opaque, 0, 0, INT32_MAX, INT32_MAX);
        wl_surface_set_opaque_region(s->wl_surface, opaque);
        wl_region_destroy(opaque);
    }

    if (g_ms.viewporter) {
        s->viewport = wp_viewporter_get_viewport(g_ms.viewporter, s->wl_surface);
    }
    if (g_ms.frac_scale_mgr) {
        s->fractional_scale = wp_fractional_scale_manager_v1_get_fractional_scale(g_ms.frac_scale_mgr, s->wl_surface);
        wp_fractional_scale_v1_add_listener(s->fractional_scale, &k_frac_scale_listener, s);
    }

    s->xdg_surface = xdg_wm_base_get_xdg_surface(g_ms.xdg_wm_base, s->wl_surface);
    xdg_surface_add_listener(s->xdg_surface, &k_xdg_surface_listener, s);
    s->xdg_toplevel = xdg_surface_get_toplevel(s->xdg_surface);
    xdg_toplevel_add_listener(s->xdg_toplevel, &k_xdg_toplevel_listener, s);
    if (title) xdg_toplevel_set_title(s->xdg_toplevel, title);

    if (g_ms.decoration_mgr && !transparent) {
        s->decoration = zxdg_decoration_manager_v1_get_toplevel_decoration(g_ms.decoration_mgr, s->xdg_toplevel);
        zxdg_toplevel_decoration_v1_set_mode(s->decoration, ZXDG_TOPLEVEL_DECORATION_V1_MODE_SERVER_SIDE);
    }

#ifndef ZIUI_USE_VULKAN
    s->egl_window = wl_egl_window_create(s->wl_surface, s->fb_w, s->fb_h);
    s->egl_surface = eglCreateWindowSurface(g_ms.egl_display, g_ms.egl_config, (EGLNativeWindowType)s->egl_window, NULL);
    if (s->egl_surface == EGL_NO_SURFACE) {
        ziui_ms_destroy_surface(id);
        return -1;
    }
#else
    if (!ziui_vk_surface_create(id, s->wl_surface, s->fb_w, s->fb_h)) {
        ziui_ms_destroy_surface(id);
        return -1;
    }
    s->has_vk_surface = true;
#endif

    wl_surface_commit(s->wl_surface);
    wl_display_roundtrip(g_ms.display);
    return id;
}

void *ziui_ms_get_display(void) {
    return g_ms.display;
}

void *ziui_ms_get_wl_surface(int32_t id) {
    if (id < 0 || id >= ZIUI_MS_MAX_SURFACES || !g_ms.surfaces[id].in_use) return NULL;
    return g_ms.surfaces[id].wl_surface;
}

/* Creates a bare wl_surface + EGLSurface without xdg_surface (for river_shell_surface_v1). */
int32_t ziui_ms_create_shell_surface(int32_t width, int32_t height, bool transparent) {
    if (!g_ms.initialized) return -1;
    int32_t id = -1;
    for (int i = 0; i < ZIUI_MS_MAX_SURFACES; ++i) {
        if (!g_ms.surfaces[i].in_use) { id = i; break; }
    }
    if (id < 0) return -1;

    ZiuiMsSurface *s = &g_ms.surfaces[id];
    memset(s, 0, sizeof(*s));
    s->in_use = true;
    s->id = id;
    s->transparent = transparent;
    s->configured = true; /* river_shell_surface_v1 has no xdg_surface configure handshake */
    s->logical_w = width > 0 ? width : 400;
    s->logical_h = height > 0 ? height : 40;
    s->scale_120 = 120;
    s->dpi_scale = 1.0f;
    s->fb_w = s->logical_w;
    s->fb_h = s->logical_h;
    s->needs_redraw = true;

    s->wl_surface = wl_compositor_create_surface(g_ms.compositor);
    if (!s->wl_surface) { ziui_ms_destroy_surface(id); return -1; }

    if (!transparent) {
        struct wl_region *opaque = wl_compositor_create_region(g_ms.compositor);
        wl_region_add(opaque, 0, 0, INT32_MAX, INT32_MAX);
        wl_surface_set_opaque_region(s->wl_surface, opaque);
        wl_region_destroy(opaque);
    }
    if (g_ms.viewporter) {
        s->viewport = wp_viewporter_get_viewport(g_ms.viewporter, s->wl_surface);
        wp_viewport_set_destination(s->viewport, s->logical_w, s->logical_h);
    }
    if (g_ms.frac_scale_mgr) {
        s->fractional_scale = wp_fractional_scale_manager_v1_get_fractional_scale(g_ms.frac_scale_mgr, s->wl_surface);
        wp_fractional_scale_v1_add_listener(s->fractional_scale, &k_frac_scale_listener, s);
    }

#ifndef ZIUI_USE_VULKAN
    s->egl_window = wl_egl_window_create(s->wl_surface, s->fb_w, s->fb_h);
    s->egl_surface = eglCreateWindowSurface(g_ms.egl_display, g_ms.egl_config, (EGLNativeWindowType)s->egl_window, NULL);
    if (s->egl_surface == EGL_NO_SURFACE) {
        ziui_ms_destroy_surface(id);
        return -1;
    }
#else
    if (!ziui_vk_surface_create(id, s->wl_surface, s->fb_w, s->fb_h)) {
        ziui_ms_destroy_surface(id);
        return -1;
    }
    s->has_vk_surface = true;
#endif
    return id;
}

static uint32_t g_shm_seq = 0;

static void on_shm_buffer_release(void *data, struct wl_buffer *buf) {
    (void)data;
    for (int i = 0; i < ZIUI_MS_MAX_SURFACES; ++i) {
        if (g_ms.surfaces[i].in_use && g_ms.surfaces[i].shm_buffer == buf) {
            g_ms.surfaces[i].shm_buffer_released = true;
            return;
        }
    }
    wl_buffer_destroy(buf);
}

static const struct wl_buffer_listener k_shm_buffer_listener = {
    .release = on_shm_buffer_release,
};

static struct wl_buffer *create_shm_buffer_from_bytes(int32_t w, int32_t h, uint32_t format, const void *pixels, size_t byte_len) {
    if (!g_ms.shm || w <= 0 || h <= 0 || !pixels || byte_len == 0) return NULL;
    char name_buf[64];
    snprintf(name_buf, sizeof(name_buf), "/ziui-shm-%d-%u", (int)getpid(), ++g_shm_seq);
    int fd = shm_open(name_buf, O_RDWR | O_CREAT | O_EXCL, 0600);
    if (fd < 0) return NULL;
    shm_unlink(name_buf);
    if (ftruncate(fd, (off_t)byte_len) != 0) {
        close(fd);
        return NULL;
    }
    void *mapped = mmap(NULL, byte_len, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (mapped == MAP_FAILED) {
        close(fd);
        return NULL;
    }
    memcpy(mapped, pixels, byte_len);
    munmap(mapped, byte_len);

    struct wl_shm_pool *pool = wl_shm_create_pool(g_ms.shm, fd, (int32_t)byte_len);
    close(fd);
    if (!pool) return NULL;
    struct wl_buffer *buf = wl_shm_pool_create_buffer(pool, 0, w, h, w * 4, format);
    wl_shm_pool_destroy(pool);
    if (buf) {
        wl_buffer_add_listener(buf, &k_shm_buffer_listener, NULL);
    }
    return buf;
}

static void replace_shm_buffer(ZiuiMsSurface *s, struct wl_buffer *new_buf) {
    if (s->shm_buffer) {
        if (s->shm_buffer_released) {
            wl_buffer_destroy(s->shm_buffer);
        }
        /* Otherwise on_shm_buffer_release will destroy it once the compositor releases it */
    }
    s->shm_buffer = new_buf;
    s->shm_buffer_released = false;
}

/* Creates a click-through, opaque wl_shm-backed surface (no EGL context) for static wallpapers. */
int32_t ziui_ms_create_shm_surface(int32_t logical_w, int32_t logical_h) {
    if (!g_ms.initialized || !g_ms.shm || !g_ms.viewporter) return -1;
    int32_t id = -1;
    for (int i = 0; i < ZIUI_MS_MAX_SURFACES; ++i) {
        if (!g_ms.surfaces[i].in_use) { id = i; break; }
    }
    if (id < 0) return -1;

    ZiuiMsSurface *s = &g_ms.surfaces[id];
    memset(s, 0, sizeof(*s));
    s->in_use = true;
    s->id = id;
    s->transparent = false;
    s->configured = true;
    s->logical_w = logical_w > 0 ? logical_w : 1280;
    s->logical_h = logical_h > 0 ? logical_h : 720;
    s->scale_120 = 120;
    s->dpi_scale = 1.0f;
    s->fb_w = s->logical_w;
    s->fb_h = s->logical_h;

    s->wl_surface = wl_compositor_create_surface(g_ms.compositor);
    if (!s->wl_surface) { ziui_ms_destroy_surface(id); return -1; }

    /* Empty input region so pointer events pass through to windows/desktop */
    struct wl_region *empty = wl_compositor_create_region(g_ms.compositor);
    if (empty) {
        wl_surface_set_input_region(s->wl_surface, empty);
        wl_region_destroy(empty);
    }
    s->viewport = wp_viewporter_get_viewport(g_ms.viewporter, s->wl_surface);
    if (s->viewport) {
        wp_viewport_set_destination(s->viewport, s->logical_w, s->logical_h);
    }
    if (g_ms.frac_scale_mgr) {
        s->fractional_scale = wp_fractional_scale_manager_v1_get_fractional_scale(g_ms.frac_scale_mgr, s->wl_surface);
        wp_fractional_scale_v1_add_listener(s->fractional_scale, &k_frac_scale_listener, s);
    }
    return id;
}

bool ziui_ms_commit_shm_solid(int32_t id, int32_t logical_w, int32_t logical_h, uint32_t xrgb8888) {
    if (id < 0 || id >= ZIUI_MS_MAX_SURFACES) return false;
    ZiuiMsSurface *s = &g_ms.surfaces[id];
    if (!s->in_use || !s->wl_surface) return false;
    if (logical_w < 1) logical_w = 1;
    if (logical_h < 1) logical_h = 1;

    uint32_t px = xrgb8888 | 0xFF000000u;
    struct wl_buffer *buf = create_shm_buffer_from_bytes(1, 1, WL_SHM_FORMAT_XRGB8888, &px, 4);
    if (!buf) return false;

    replace_shm_buffer(s, buf);
    s->logical_w = logical_w;
    s->logical_h = logical_h;
    if (s->viewport) {
        wp_viewport_set_destination(s->viewport, logical_w, logical_h);
    }
    struct wl_region *opaque = wl_compositor_create_region(g_ms.compositor);
    if (opaque) {
        wl_region_add(opaque, 0, 0, logical_w, logical_h);
        wl_surface_set_opaque_region(s->wl_surface, opaque);
        wl_region_destroy(opaque);
    }
    wl_surface_attach(s->wl_surface, buf, 0, 0);
    wl_surface_damage_buffer(s->wl_surface, 0, 0, 1, 1);
    wl_surface_commit(s->wl_surface);
    s->needs_redraw = false;
    return true;
}

bool ziui_ms_commit_shm_xrgb(int32_t id, int32_t logical_w, int32_t logical_h, int32_t buf_w, int32_t buf_h, const uint8_t *xrgb_pixels) {
    if (id < 0 || id >= ZIUI_MS_MAX_SURFACES || !xrgb_pixels || buf_w <= 0 || buf_h <= 0) return false;
    ZiuiMsSurface *s = &g_ms.surfaces[id];
    if (!s->in_use || !s->wl_surface) return false;
    if (logical_w < 1) logical_w = 1;
    if (logical_h < 1) logical_h = 1;

    size_t byte_len = (size_t)buf_w * (size_t)buf_h * 4;
    struct wl_buffer *buf = create_shm_buffer_from_bytes(buf_w, buf_h, WL_SHM_FORMAT_XRGB8888, xrgb_pixels, byte_len);
    if (!buf) return false;

    replace_shm_buffer(s, buf);
    s->logical_w = logical_w;
    s->logical_h = logical_h;
    if (s->viewport) {
        wp_viewport_set_destination(s->viewport, logical_w, logical_h);
    }
    struct wl_region *opaque = wl_compositor_create_region(g_ms.compositor);
    if (opaque) {
        wl_region_add(opaque, 0, 0, logical_w, logical_h);
        wl_surface_set_opaque_region(s->wl_surface, opaque);
        wl_region_destroy(opaque);
    }
    wl_surface_attach(s->wl_surface, buf, 0, 0);
    wl_surface_damage_buffer(s->wl_surface, 0, 0, buf_w, buf_h);
    wl_surface_commit(s->wl_surface);
    s->needs_redraw = false;
    return true;
}

void ziui_ms_set_shm_viewport(int32_t id, int32_t logical_w, int32_t logical_h) {
    if (id < 0 || id >= ZIUI_MS_MAX_SURFACES) return;
    ZiuiMsSurface *s = &g_ms.surfaces[id];
    if (!s->in_use || !s->wl_surface || !s->shm_buffer) return;
    if (logical_w < 1) logical_w = 1;
    if (logical_h < 1) logical_h = 1;
    s->logical_w = logical_w;
    s->logical_h = logical_h;
    if (s->viewport) {
        wp_viewport_set_destination(s->viewport, logical_w, logical_h);
    }
    struct wl_region *opaque = wl_compositor_create_region(g_ms.compositor);
    if (opaque) {
        wl_region_add(opaque, 0, 0, logical_w, logical_h);
        wl_surface_set_opaque_region(s->wl_surface, opaque);
        wl_region_destroy(opaque);
    }
    wl_surface_commit(s->wl_surface);
}

/* Creates a 4-byte 1x1 transparent wl_shm surface stretched via wp_viewporter for click-outside dismissal. */
int32_t ziui_ms_create_backdrop_surface(int32_t logical_w, int32_t logical_h) {
    if (!g_ms.initialized || !g_ms.shm || !g_ms.viewporter) return -1;
    int32_t id = -1;
    for (int i = 0; i < ZIUI_MS_MAX_SURFACES; ++i) {
        if (!g_ms.surfaces[i].in_use) { id = i; break; }
    }
    if (id < 0) return -1;

    char name_buf[64];
    snprintf(name_buf, sizeof(name_buf), "/ziui-backdrop-%d-%d", (int)getpid(), id);
    int fd = shm_open(name_buf, O_RDWR | O_CREAT | O_EXCL, 0600);
    if (fd < 0) return -1;
    shm_unlink(name_buf);
    if (ftruncate(fd, 4) != 0) {
        close(fd);
        return -1;
    }
    uint32_t zero = 0;
    if (write(fd, &zero, 4) != 4) {
        close(fd);
        return -1;
    }

    struct wl_shm_pool *pool = wl_shm_create_pool(g_ms.shm, fd, 4);
    close(fd);
    if (!pool) return -1;
    struct wl_buffer *buf = wl_shm_pool_create_buffer(pool, 0, 1, 1, 4, WL_SHM_FORMAT_ARGB8888);
    wl_shm_pool_destroy(pool);
    if (!buf) return -1;

    ZiuiMsSurface *s = &g_ms.surfaces[id];
    memset(s, 0, sizeof(*s));
    s->in_use = true;
    s->id = id;
    s->transparent = true;
    s->configured = true;
    s->logical_w = logical_w > 0 ? logical_w : 1280;
    s->logical_h = logical_h > 0 ? logical_h : 720;
    s->scale_120 = 120;
    s->dpi_scale = 1.0f;
    s->fb_w = 1;
    s->fb_h = 1;
    s->shm_buffer = buf;

    s->wl_surface = wl_compositor_create_surface(g_ms.compositor);
    if (!s->wl_surface) { ziui_ms_destroy_surface(id); return -1; }

    s->viewport = wp_viewporter_get_viewport(g_ms.viewporter, s->wl_surface);
    wp_viewport_set_destination(s->viewport, s->logical_w, s->logical_h);
    return id;
}

/* Commits the 1x1 transparent wl_shm buffer AFTER river_shell_surface_v1 role is attached. */
void ziui_ms_commit_backdrop_surface(int32_t id) {
    if (id < 0 || id >= ZIUI_MS_MAX_SURFACES) return;
    ZiuiMsSurface *s = &g_ms.surfaces[id];
    if (!s->in_use || !s->wl_surface || !s->shm_buffer) return;
    wl_surface_attach(s->wl_surface, s->shm_buffer, 0, 0);
    wl_surface_damage_buffer(s->wl_surface, 0, 0, 1, 1);
    wl_surface_commit(s->wl_surface);
}

void ziui_ms_set_cursor_shape(uint32_t shape) {
    if (!g_ms.initialized || !g_ms.cursor_shape_dev || g_ms.pointer_surface_id < 0) return;
    if (g_ms.last_cursor_serial == g_ms.pointer_enter_serial && g_ms.last_cursor_shape == shape) return;
    wp_cursor_shape_device_v1_set_shape(g_ms.cursor_shape_dev, g_ms.pointer_enter_serial, shape);
    g_ms.last_cursor_serial = g_ms.pointer_enter_serial;
    g_ms.last_cursor_shape = shape;
}

void ziui_ms_resize_surface(int32_t id, int32_t logical_w, int32_t logical_h) {
    if (id < 0 || id >= ZIUI_MS_MAX_SURFACES || !g_ms.surfaces[id].in_use) return;
    ZiuiMsSurface *s = &g_ms.surfaces[id];
    if (logical_w <= 0 || logical_h <= 0) return;
    if (s->logical_w == logical_w && s->logical_h == logical_h) return;
    s->logical_w = logical_w;
    s->logical_h = logical_h;
    update_surface_geometry(s);
}

bool ziui_ms_make_current(int32_t id) {
    if (id < 0 || id >= ZIUI_MS_MAX_SURFACES) return false;
    ZiuiMsSurface *s = &g_ms.surfaces[id];
#ifndef ZIUI_USE_VULKAN
    if (!s->in_use || s->egl_surface == EGL_NO_SURFACE) return false;
    if (!eglMakeCurrent(g_ms.egl_display, s->egl_surface, s->egl_surface, g_ms.egl_context)) {
        return false;
    }
    eglSwapInterval(g_ms.egl_display, 0);
    return true;
#else
    if (!s->in_use || !s->has_vk_surface) return false;
    return ziui_vk_set_current_surface(id);
#endif
}

void ziui_ms_prepare_present(int32_t id) {
    if (id < 0 || id >= ZIUI_MS_MAX_SURFACES) return;
    ZiuiMsSurface *s = &g_ms.surfaces[id];
    if (!s->in_use || !s->wl_surface) return;
    if (!s->frame_cb) {
        s->frame_cb = wl_surface_frame(s->wl_surface);
        wl_callback_add_listener(s->frame_cb, &k_frame_listener, s);
        s->frame_pending = true;
    }
    s->needs_redraw = false;
}

void ziui_ms_cancel_present(int32_t id) {
    if (id < 0 || id >= ZIUI_MS_MAX_SURFACES) return;
    ZiuiMsSurface *s = &g_ms.surfaces[id];
    if (!s->in_use) return;
    if (s->frame_cb) {
        wl_callback_destroy(s->frame_cb);
        s->frame_cb = NULL;
    }
    s->frame_pending = false;
    s->needs_redraw = true;
}

void ziui_ms_swap(int32_t id) {
    if (id < 0 || id >= ZIUI_MS_MAX_SURFACES) return;
    ZiuiMsSurface *s = &g_ms.surfaces[id];
#ifndef ZIUI_USE_VULKAN
    if (!s->in_use || s->egl_surface == EGL_NO_SURFACE) return;

    if (!s->frame_cb) {
        s->frame_cb = wl_surface_frame(s->wl_surface);
        wl_callback_add_listener(s->frame_cb, &k_frame_listener, s);
        s->frame_pending = true;
    }
    s->needs_redraw = false;
    eglSwapBuffers(g_ms.egl_display, s->egl_surface);
#else
    (void)s;
#endif
}

void ziui_ms_set_input_region(int32_t id, int32_t x, int32_t y, int32_t w, int32_t h) {
    if (id < 0 || id >= ZIUI_MS_MAX_SURFACES) return;
    ZiuiMsSurface *s = &g_ms.surfaces[id];
    if (!s->in_use || !s->wl_surface) return;
    if (w < 0 || h < 0) {
        wl_surface_set_input_region(s->wl_surface, NULL);
        return;
    }
    struct wl_region *reg = wl_compositor_create_region(g_ms.compositor);
    if (w > 0 && h > 0) {
        wl_region_add(reg, x, y, w, h);
    }
    wl_surface_set_input_region(s->wl_surface, reg);
    wl_region_destroy(reg);
}

bool ziui_ms_can_draw(int32_t id) {
    if (id < 0 || id >= ZIUI_MS_MAX_SURFACES) return false;
    ZiuiMsSurface *s = &g_ms.surfaces[id];
    return s->in_use && s->configured && !s->closed && !s->frame_pending;
}

bool ziui_ms_needs_redraw(int32_t id) {
    if (id < 0 || id >= ZIUI_MS_MAX_SURFACES) return false;
    return g_ms.surfaces[id].in_use &&
           (g_ms.surfaces[id].needs_redraw ||
            (g_ms.ime_surface_id == id && g_ms.ime_ready_commit_len > 0));
}

void ziui_ms_request_redraw(int32_t id) {
    if (id < 0 || id >= ZIUI_MS_MAX_SURFACES) return;
    if (g_ms.surfaces[id].in_use) g_ms.surfaces[id].needs_redraw = true;
}

bool ziui_ms_is_closed(int32_t id) {
    if (id < 0 || id >= ZIUI_MS_MAX_SURFACES) return true;
    return !g_ms.surfaces[id].in_use || g_ms.surfaces[id].closed;
}

void ziui_ms_get_size(int32_t id, int32_t *fb_w, int32_t *fb_h, float *logical_w, float *logical_h, float *dpi_scale) {
    if (id < 0 || id >= ZIUI_MS_MAX_SURFACES || !g_ms.surfaces[id].in_use) {
        if (fb_w) *fb_w = 1;
        if (fb_h) *fb_h = 1;
        if (logical_w) *logical_w = 1.0f;
        if (logical_h) *logical_h = 1.0f;
        if (dpi_scale) *dpi_scale = 1.0f;
        return;
    }
    ZiuiMsSurface *s = &g_ms.surfaces[id];
    if (fb_w) *fb_w = s->fb_w;
    if (fb_h) *fb_h = s->fb_h;
    if (logical_w) *logical_w = (float)s->logical_w;
    if (logical_h) *logical_h = (float)s->logical_h;
    if (dpi_scale) *dpi_scale = s->dpi_scale;
}

#define ZIUI_MS_MAX_EXTRA_FDS 4

bool ziui_ms_poll_fds(int32_t timeout_ms, const int32_t *extra_fds, bool *out_ready, int32_t extra_count) {
    if (extra_count < 0) extra_count = 0;
    if (extra_count > ZIUI_MS_MAX_EXTRA_FDS) extra_count = ZIUI_MS_MAX_EXTRA_FDS;
    if (out_ready) {
        for (int32_t i = 0; i < extra_count; ++i) out_ready[i] = false;
    }
    if (!g_ms.initialized || !g_ms.display) return false;

    bool dispatched_pending = false;
    while (wl_display_prepare_read(g_ms.display) != 0) {
        if (wl_display_dispatch_pending(g_ms.display) < 0) return false;
        dispatched_pending = true;
    }

    bool flush_eagain = false;
    if (wl_display_flush(g_ms.display) < 0) {
        if (errno == EAGAIN) {
            flush_eagain = true;
        } else {
            wl_display_cancel_read(g_ms.display);
            return false;
        }
    }

    /* Events read into libwayland's default queue (e.g. during eglSwapBuffers) were
     * just dispatched into our ring buffers. Return immediately so River manage_start /
     * render_start transactions are never stranded behind poll(). */
    if (dispatched_pending || g_ms.ev_head != g_ms.ev_tail) {
        wl_display_cancel_read(g_ms.display);
        return true;
    }

    struct pollfd pfds[1 + ZIUI_MS_MAX_EXTRA_FDS];
    int32_t pfd_to_extra[1 + ZIUI_MS_MAX_EXTRA_FDS];
    pfds[0].fd = wl_display_get_fd(g_ms.display);
    pfds[0].events = (short)(POLLIN | (flush_eagain ? POLLOUT : 0));
    pfds[0].revents = 0;
    nfds_t nfds = 1;

    for (int32_t i = 0; i < extra_count; ++i) {
        int32_t fd = extra_fds ? extra_fds[i] : -1;
        if (fd >= 0) {
            pfds[nfds].fd = fd;
            pfds[nfds].events = POLLIN;
            pfds[nfds].revents = 0;
            pfd_to_extra[nfds] = i;
            nfds++;
        }
    }

    int ret = poll(pfds, nfds, timeout_ms);
    if (ret > 0) {
        if (pfds[0].revents & (POLLIN | POLLERR | POLLHUP)) {
            if (wl_display_read_events(g_ms.display) < 0) return false;
        } else {
            wl_display_cancel_read(g_ms.display);
        }
        if (flush_eagain && (pfds[0].revents & POLLOUT)) {
            if (wl_display_flush(g_ms.display) < 0 && errno != EAGAIN) return false;
        }
        if (out_ready) {
            for (nfds_t k = 1; k < nfds; ++k) {
                if (pfds[k].revents & (POLLIN | POLLERR | POLLHUP)) {
                    out_ready[pfd_to_extra[k]] = true;
                }
            }
        }
    } else {
        wl_display_cancel_read(g_ms.display);
    }
    return wl_display_dispatch_pending(g_ms.display) >= 0;
}

bool ziui_ms_poll_ex(int32_t timeout_ms, int32_t extra_fd, bool *out_extra_ready) {
    bool ready = false;
    bool ok = ziui_ms_poll_fds(timeout_ms, &extra_fd, &ready, (extra_fd >= 0) ? 1 : 0);
    if (out_extra_ready) *out_extra_ready = ready;
    return ok;
}

bool ziui_ms_poll(int32_t timeout_ms) {
    return ziui_ms_poll_fds(timeout_ms, NULL, NULL, 0);
}

bool ziui_ms_pop_event(ZiuiMsEvent *out_ev) {
    if (g_ms.ev_head == g_ms.ev_tail) return false;
    *out_ev = g_ms.events[g_ms.ev_head];
    g_ms.ev_head = (g_ms.ev_head + 1) % ZIUI_MS_EVENT_CAP;
    return true;
}

double ziui_ms_monotonic_sec(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec + (double)ts.tv_nsec * 1e-9;
}

void ziui_ms_ime_set_active(int32_t surface_id, bool active, float caret_x, float caret_y, float caret_h) {
    if (!g_ms.initialized || !g_ms.text_input) return;
    if (active && surface_id >= 0 && surface_id < ZIUI_MS_MAX_SURFACES && g_ms.surfaces[surface_id].in_use) {
        int32_t rx = (int32_t)lroundf(caret_x);
        int32_t ry = (int32_t)lroundf(caret_y);
        int32_t rw = 2;
        int32_t rh = (int32_t)lroundf(caret_h > 1.0f ? caret_h : 18.0f);
        if (rx < 0) rx = 0;
        if (ry < 0) ry = 0;

        bool rect_changed = (!g_ms.ime_rect_valid ||
                             g_ms.ime_rect_x != rx || g_ms.ime_rect_y != ry ||
                             g_ms.ime_rect_w != rw || g_ms.ime_rect_h != rh);
        g_ms.ime_rect_x = rx;
        g_ms.ime_rect_y = ry;
        g_ms.ime_rect_w = rw;
        g_ms.ime_rect_h = rh;
        g_ms.ime_rect_valid = true;
        g_ms.ime_req_surface_id = surface_id;

        if (g_ms.ime_surface_id == surface_id) {
            if (!g_ms.ime_enabled) {
                g_ms.ime_enabled = true;
                ms_ime_commit_state(true, false, true);
            } else if (rect_changed) {
                ms_ime_commit_state(false, false, true);
            }
        }
    } else if (surface_id < 0 || g_ms.ime_req_surface_id == surface_id) {
        g_ms.ime_req_surface_id = -1;
        ms_ime_clear_buffers();
        if (g_ms.ime_enabled) {
            g_ms.ime_enabled = false;
            ms_ime_commit_state(false, true, false);
        }
    }
}

void ziui_ms_ime_poll(
    int32_t surface_id,
    uint8_t *out_commit,
    size_t commit_cap,
    size_t *out_commit_len,
    uint8_t *out_preedit,
    size_t preedit_cap,
    size_t *out_preedit_len
) {
    if (out_commit_len) *out_commit_len = 0;
    if (out_preedit_len) *out_preedit_len = 0;
    if (!g_ms.initialized || surface_id < 0 || g_ms.ime_surface_id != surface_id) return;

    if (g_ms.ime_ready_commit_len > 0 && out_commit && commit_cap > 0) {
        size_t n = ms_clamp_utf8_len(g_ms.ime_ready_commit, g_ms.ime_ready_commit_len, commit_cap);
        if (n > 0) {
            memcpy(out_commit, g_ms.ime_ready_commit, n);
            if (out_commit_len) *out_commit_len = n;
            size_t rem = g_ms.ime_ready_commit_len - n;
            if (rem > 0) {
                memmove(g_ms.ime_ready_commit, g_ms.ime_ready_commit + n, rem);
            }
            g_ms.ime_ready_commit_len = rem;
        } else {
            g_ms.ime_ready_commit_len = 0;
        }
    }

    if (g_ms.ime_ready_preedit_len > 0 && out_preedit && preedit_cap > 0) {
        size_t n = ms_clamp_utf8_len(g_ms.ime_ready_preedit, g_ms.ime_ready_preedit_len, preedit_cap);
        if (n > 0) {
            memcpy(out_preedit, g_ms.ime_ready_preedit, n);
            if (out_preedit_len) *out_preedit_len = n;
        }
    }
}

uint8_t ziui_ms_current_modifiers(void) {
    return g_ms.mods;
}

int32_t ziui_ms_keyboard_surface_id(void) {
    return g_ms.keyboard_surface_id;
}
