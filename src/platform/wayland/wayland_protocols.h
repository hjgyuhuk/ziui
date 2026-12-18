#ifndef ZIUI_WAYLAND_PROTOCOLS_H
#define ZIUI_WAYLAND_PROTOCOLS_H

#include <stddef.h>
#include <stdint.h>
#include <wayland-client-core.h>
#include <wayland-client-protocol.h>

#ifdef __cplusplus
extern "C" {
#endif

/* =========================================================================
 * 1. xdg-shell (v1..v6)
 * ========================================================================= */

struct xdg_wm_base;
struct xdg_positioner;
struct xdg_surface;
struct xdg_toplevel;
struct xdg_popup;

extern const struct wl_interface xdg_wm_base_interface;
extern const struct wl_interface xdg_positioner_interface;
extern const struct wl_interface xdg_surface_interface;
extern const struct wl_interface xdg_toplevel_interface;
extern const struct wl_interface xdg_popup_interface;

/* --- xdg_wm_base --- */

enum xdg_wm_base_error {
    XDG_WM_BASE_ERROR_ROLE = 0,
    XDG_WM_BASE_ERROR_DEFUNCT_SURFACES = 1,
    XDG_WM_BASE_ERROR_NOT_THE_TOPMOST_POPUP = 2,
    XDG_WM_BASE_ERROR_INVALID_POPUP_PARENT = 3,
    XDG_WM_BASE_ERROR_INVALID_SURFACE_STATE = 4,
    XDG_WM_BASE_ERROR_INVALID_POSITIONER = 5,
    XDG_WM_BASE_ERROR_UNRESPONSIVE = 6,
};

struct xdg_wm_base_listener {
    void (*ping)(void *data,
                 struct xdg_wm_base *xdg_wm_base,
                 uint32_t serial);
};

#define XDG_WM_BASE_DESTROY 0
#define XDG_WM_BASE_CREATE_POSITIONER 1
#define XDG_WM_BASE_GET_XDG_SURFACE 2
#define XDG_WM_BASE_PONG 3

#define XDG_WM_BASE_PING_SINCE_VERSION 1
#define XDG_WM_BASE_DESTROY_SINCE_VERSION 1
#define XDG_WM_BASE_CREATE_POSITIONER_SINCE_VERSION 1
#define XDG_WM_BASE_GET_XDG_SURFACE_SINCE_VERSION 1
#define XDG_WM_BASE_PONG_SINCE_VERSION 1

static inline int
xdg_wm_base_add_listener(struct xdg_wm_base *xdg_wm_base,
                         const struct xdg_wm_base_listener *listener,
                         void *data)
{
    return wl_proxy_add_listener((struct wl_proxy *)xdg_wm_base,
                                 (void (**)(void))listener, data);
}

static inline void
xdg_wm_base_destroy(struct xdg_wm_base *xdg_wm_base)
{
    wl_proxy_marshal_flags((struct wl_proxy *)xdg_wm_base,
                           XDG_WM_BASE_DESTROY, NULL,
                           wl_proxy_get_version((struct wl_proxy *)xdg_wm_base),
                           WL_MARSHAL_FLAG_DESTROY);
}

static inline struct xdg_positioner *
xdg_wm_base_create_positioner(struct xdg_wm_base *xdg_wm_base)
{
    struct wl_proxy *id;
    id = wl_proxy_marshal_flags((struct wl_proxy *)xdg_wm_base,
                                XDG_WM_BASE_CREATE_POSITIONER,
                                &xdg_positioner_interface,
                                wl_proxy_get_version((struct wl_proxy *)xdg_wm_base),
                                0, NULL);
    return (struct xdg_positioner *)id;
}

static inline struct xdg_surface *
xdg_wm_base_get_xdg_surface(struct xdg_wm_base *xdg_wm_base,
                            struct wl_surface *surface)
{
    struct wl_proxy *id;
    id = wl_proxy_marshal_flags((struct wl_proxy *)xdg_wm_base,
                                XDG_WM_BASE_GET_XDG_SURFACE,
                                &xdg_surface_interface,
                                wl_proxy_get_version((struct wl_proxy *)xdg_wm_base),
                                0, NULL, surface);
    return (struct xdg_surface *)id;
}

static inline void
xdg_wm_base_pong(struct xdg_wm_base *xdg_wm_base, uint32_t serial)
{
    wl_proxy_marshal_flags((struct wl_proxy *)xdg_wm_base,
                           XDG_WM_BASE_PONG, NULL,
                           wl_proxy_get_version((struct wl_proxy *)xdg_wm_base),
                           0, serial);
}

/* --- xdg_surface --- */

enum xdg_surface_error {
    XDG_SURFACE_ERROR_NOT_CONSTRUCTED = 1,
    XDG_SURFACE_ERROR_ALREADY_CONSTRUCTED = 2,
    XDG_SURFACE_ERROR_UNCONFIGURED_BUFFER = 3,
    XDG_SURFACE_ERROR_INVALID_SERIAL = 4,
    XDG_SURFACE_ERROR_INVALID_SIZE = 5,
    XDG_SURFACE_ERROR_DEFUNCT_ROLE_OBJECT = 6,
};

struct xdg_surface_listener {
    void (*configure)(void *data,
                      struct xdg_surface *xdg_surface,
                      uint32_t serial);
};

#define XDG_SURFACE_DESTROY 0
#define XDG_SURFACE_GET_TOPLEVEL 1
#define XDG_SURFACE_GET_POPUP 2
#define XDG_SURFACE_SET_WINDOW_GEOMETRY 3
#define XDG_SURFACE_ACK_CONFIGURE 4

#define XDG_SURFACE_CONFIGURE_SINCE_VERSION 1
#define XDG_SURFACE_DESTROY_SINCE_VERSION 1
#define XDG_SURFACE_GET_TOPLEVEL_SINCE_VERSION 1
#define XDG_SURFACE_GET_POPUP_SINCE_VERSION 1
#define XDG_SURFACE_SET_WINDOW_GEOMETRY_SINCE_VERSION 1
#define XDG_SURFACE_ACK_CONFIGURE_SINCE_VERSION 1

static inline int
xdg_surface_add_listener(struct xdg_surface *xdg_surface,
                         const struct xdg_surface_listener *listener,
                         void *data)
{
    return wl_proxy_add_listener((struct wl_proxy *)xdg_surface,
                                 (void (**)(void))listener, data);
}

static inline void
xdg_surface_destroy(struct xdg_surface *xdg_surface)
{
    wl_proxy_marshal_flags((struct wl_proxy *)xdg_surface,
                           XDG_SURFACE_DESTROY, NULL,
                           wl_proxy_get_version((struct wl_proxy *)xdg_surface),
                           WL_MARSHAL_FLAG_DESTROY);
}

static inline struct xdg_toplevel *
xdg_surface_get_toplevel(struct xdg_surface *xdg_surface)
{
    struct wl_proxy *id;
    id = wl_proxy_marshal_flags((struct wl_proxy *)xdg_surface,
                                XDG_SURFACE_GET_TOPLEVEL,
                                &xdg_toplevel_interface,
                                wl_proxy_get_version((struct wl_proxy *)xdg_surface),
                                0, NULL);
    return (struct xdg_toplevel *)id;
}

static inline void
xdg_surface_set_window_geometry(struct xdg_surface *xdg_surface,
                                int32_t x, int32_t y,
                                int32_t width, int32_t height)
{
    wl_proxy_marshal_flags((struct wl_proxy *)xdg_surface,
                           XDG_SURFACE_SET_WINDOW_GEOMETRY, NULL,
                           wl_proxy_get_version((struct wl_proxy *)xdg_surface),
                           0, x, y, width, height);
}

static inline void
xdg_surface_ack_configure(struct xdg_surface *xdg_surface, uint32_t serial)
{
    wl_proxy_marshal_flags((struct wl_proxy *)xdg_surface,
                           XDG_SURFACE_ACK_CONFIGURE, NULL,
                           wl_proxy_get_version((struct wl_proxy *)xdg_surface),
                           0, serial);
}

/* --- xdg_toplevel --- */

enum xdg_toplevel_resize_edge {
    XDG_TOPLEVEL_RESIZE_EDGE_NONE = 0,
    XDG_TOPLEVEL_RESIZE_EDGE_TOP = 1,
    XDG_TOPLEVEL_RESIZE_EDGE_BOTTOM = 2,
    XDG_TOPLEVEL_RESIZE_EDGE_LEFT = 4,
    XDG_TOPLEVEL_RESIZE_EDGE_TOP_LEFT = 5,
    XDG_TOPLEVEL_RESIZE_EDGE_BOTTOM_LEFT = 6,
    XDG_TOPLEVEL_RESIZE_EDGE_RIGHT = 8,
    XDG_TOPLEVEL_RESIZE_EDGE_TOP_RIGHT = 9,
    XDG_TOPLEVEL_RESIZE_EDGE_BOTTOM_RIGHT = 10,
};

enum xdg_toplevel_state {
    XDG_TOPLEVEL_STATE_MAXIMIZED = 1,
    XDG_TOPLEVEL_STATE_FULLSCREEN = 2,
    XDG_TOPLEVEL_STATE_RESIZING = 3,
    XDG_TOPLEVEL_STATE_ACTIVATED = 4,
    XDG_TOPLEVEL_STATE_TILED_LEFT = 5,
    XDG_TOPLEVEL_STATE_TILED_RIGHT = 6,
    XDG_TOPLEVEL_STATE_TILED_TOP = 7,
    XDG_TOPLEVEL_STATE_TILED_BOTTOM = 8,
    XDG_TOPLEVEL_STATE_SUSPENDED = 9,
};

enum xdg_toplevel_wm_capabilities {
    XDG_TOPLEVEL_WM_CAPABILITIES_WINDOW_MENU = 1,
    XDG_TOPLEVEL_WM_CAPABILITIES_MAXIMIZE = 2,
    XDG_TOPLEVEL_WM_CAPABILITIES_FULLSCREEN = 3,
    XDG_TOPLEVEL_WM_CAPABILITIES_MINIMIZE = 4,
};

struct xdg_toplevel_listener {
    void (*configure)(void *data,
                      struct xdg_toplevel *xdg_toplevel,
                      int32_t width,
                      int32_t height,
                      struct wl_array *states);
    void (*close)(void *data,
                  struct xdg_toplevel *xdg_toplevel);
    void (*configure_bounds)(void *data,
                             struct xdg_toplevel *xdg_toplevel,
                             int32_t width,
                             int32_t height);
    void (*wm_capabilities)(void *data,
                            struct xdg_toplevel *xdg_toplevel,
                            struct wl_array *capabilities);
};

#define XDG_TOPLEVEL_DESTROY 0
#define XDG_TOPLEVEL_SET_PARENT 1
#define XDG_TOPLEVEL_SET_TITLE 2
#define XDG_TOPLEVEL_SET_APP_ID 3
#define XDG_TOPLEVEL_SHOW_WINDOW_MENU 4
#define XDG_TOPLEVEL_MOVE 5
#define XDG_TOPLEVEL_RESIZE 6
#define XDG_TOPLEVEL_SET_MAX_SIZE 7
#define XDG_TOPLEVEL_SET_MIN_SIZE 8
#define XDG_TOPLEVEL_SET_MAXIMIZED 9
#define XDG_TOPLEVEL_UNSET_MAXIMIZED 10
#define XDG_TOPLEVEL_SET_FULLSCREEN 11
#define XDG_TOPLEVEL_UNSET_FULLSCREEN 12
#define XDG_TOPLEVEL_SET_MINIMIZED 13

#define XDG_TOPLEVEL_CONFIGURE_SINCE_VERSION 1
#define XDG_TOPLEVEL_CLOSE_SINCE_VERSION 1
#define XDG_TOPLEVEL_CONFIGURE_BOUNDS_SINCE_VERSION 4
#define XDG_TOPLEVEL_WM_CAPABILITIES_SINCE_VERSION 5

static inline int
xdg_toplevel_add_listener(struct xdg_toplevel *xdg_toplevel,
                          const struct xdg_toplevel_listener *listener,
                          void *data)
{
    return wl_proxy_add_listener((struct wl_proxy *)xdg_toplevel,
                                 (void (**)(void))listener, data);
}

static inline void
xdg_toplevel_destroy(struct xdg_toplevel *xdg_toplevel)
{
    wl_proxy_marshal_flags((struct wl_proxy *)xdg_toplevel,
                           XDG_TOPLEVEL_DESTROY, NULL,
                           wl_proxy_get_version((struct wl_proxy *)xdg_toplevel),
                           WL_MARSHAL_FLAG_DESTROY);
}

static inline void
xdg_toplevel_set_parent(struct xdg_toplevel *xdg_toplevel,
                        struct xdg_toplevel *parent)
{
    wl_proxy_marshal_flags((struct wl_proxy *)xdg_toplevel,
                           XDG_TOPLEVEL_SET_PARENT, NULL,
                           wl_proxy_get_version((struct wl_proxy *)xdg_toplevel),
                           0, parent);
}

static inline void
xdg_toplevel_set_title(struct xdg_toplevel *xdg_toplevel, const char *title)
{
    wl_proxy_marshal_flags((struct wl_proxy *)xdg_toplevel,
                           XDG_TOPLEVEL_SET_TITLE, NULL,
                           wl_proxy_get_version((struct wl_proxy *)xdg_toplevel),
                           0, title);
}

static inline void
xdg_toplevel_set_app_id(struct xdg_toplevel *xdg_toplevel, const char *app_id)
{
    wl_proxy_marshal_flags((struct wl_proxy *)xdg_toplevel,
                           XDG_TOPLEVEL_SET_APP_ID, NULL,
                           wl_proxy_get_version((struct wl_proxy *)xdg_toplevel),
                           0, app_id);
}

static inline void
xdg_toplevel_move(struct xdg_toplevel *xdg_toplevel,
                  struct wl_seat *seat, uint32_t serial)
{
    wl_proxy_marshal_flags((struct wl_proxy *)xdg_toplevel,
                           XDG_TOPLEVEL_MOVE, NULL,
                           wl_proxy_get_version((struct wl_proxy *)xdg_toplevel),
                           0, seat, serial);
}

static inline void
xdg_toplevel_resize(struct xdg_toplevel *xdg_toplevel,
                    struct wl_seat *seat, uint32_t serial, uint32_t edges)
{
    wl_proxy_marshal_flags((struct wl_proxy *)xdg_toplevel,
                           XDG_TOPLEVEL_RESIZE, NULL,
                           wl_proxy_get_version((struct wl_proxy *)xdg_toplevel),
                           0, seat, serial, edges);
}

static inline void
xdg_toplevel_set_max_size(struct xdg_toplevel *xdg_toplevel,
                          int32_t width, int32_t height)
{
    wl_proxy_marshal_flags((struct wl_proxy *)xdg_toplevel,
                           XDG_TOPLEVEL_SET_MAX_SIZE, NULL,
                           wl_proxy_get_version((struct wl_proxy *)xdg_toplevel),
                           0, width, height);
}

static inline void
xdg_toplevel_set_min_size(struct xdg_toplevel *xdg_toplevel,
                          int32_t width, int32_t height)
{
    wl_proxy_marshal_flags((struct wl_proxy *)xdg_toplevel,
                           XDG_TOPLEVEL_SET_MIN_SIZE, NULL,
                           wl_proxy_get_version((struct wl_proxy *)xdg_toplevel),
                           0, width, height);
}

static inline void
xdg_toplevel_set_maximized(struct xdg_toplevel *xdg_toplevel)
{
    wl_proxy_marshal_flags((struct wl_proxy *)xdg_toplevel,
                           XDG_TOPLEVEL_SET_MAXIMIZED, NULL,
                           wl_proxy_get_version((struct wl_proxy *)xdg_toplevel),
                           0);
}

static inline void
xdg_toplevel_unset_maximized(struct xdg_toplevel *xdg_toplevel)
{
    wl_proxy_marshal_flags((struct wl_proxy *)xdg_toplevel,
                           XDG_TOPLEVEL_UNSET_MAXIMIZED, NULL,
                           wl_proxy_get_version((struct wl_proxy *)xdg_toplevel),
                           0);
}

static inline void
xdg_toplevel_set_fullscreen(struct xdg_toplevel *xdg_toplevel,
                            struct wl_output *output)
{
    wl_proxy_marshal_flags((struct wl_proxy *)xdg_toplevel,
                           XDG_TOPLEVEL_SET_FULLSCREEN, NULL,
                           wl_proxy_get_version((struct wl_proxy *)xdg_toplevel),
                           0, output);
}

static inline void
xdg_toplevel_unset_fullscreen(struct xdg_toplevel *xdg_toplevel)
{
    wl_proxy_marshal_flags((struct wl_proxy *)xdg_toplevel,
                           XDG_TOPLEVEL_UNSET_FULLSCREEN, NULL,
                           wl_proxy_get_version((struct wl_proxy *)xdg_toplevel),
                           0);
}

static inline void
xdg_toplevel_set_minimized(struct xdg_toplevel *xdg_toplevel)
{
    wl_proxy_marshal_flags((struct wl_proxy *)xdg_toplevel,
                           XDG_TOPLEVEL_SET_MINIMIZED, NULL,
                           wl_proxy_get_version((struct wl_proxy *)xdg_toplevel),
                           0);
}

/* =========================================================================
 * 2. xdg-decoration-unstable-v1 (v1)
 * ========================================================================= */

struct zxdg_decoration_manager_v1;
struct zxdg_toplevel_decoration_v1;

extern const struct wl_interface zxdg_decoration_manager_v1_interface;
extern const struct wl_interface zxdg_toplevel_decoration_v1_interface;

#define ZXDG_DECORATION_MANAGER_V1_DESTROY 0
#define ZXDG_DECORATION_MANAGER_V1_GET_TOPLEVEL_DECORATION 1

static inline void
zxdg_decoration_manager_v1_destroy(
    struct zxdg_decoration_manager_v1 *zxdg_decoration_manager_v1)
{
    wl_proxy_marshal_flags(
        (struct wl_proxy *)zxdg_decoration_manager_v1,
        ZXDG_DECORATION_MANAGER_V1_DESTROY, NULL,
        wl_proxy_get_version((struct wl_proxy *)zxdg_decoration_manager_v1),
        WL_MARSHAL_FLAG_DESTROY);
}

static inline struct zxdg_toplevel_decoration_v1 *
zxdg_decoration_manager_v1_get_toplevel_decoration(
    struct zxdg_decoration_manager_v1 *zxdg_decoration_manager_v1,
    struct xdg_toplevel *toplevel)
{
    struct wl_proxy *id;
    id = wl_proxy_marshal_flags(
        (struct wl_proxy *)zxdg_decoration_manager_v1,
        ZXDG_DECORATION_MANAGER_V1_GET_TOPLEVEL_DECORATION,
        &zxdg_toplevel_decoration_v1_interface,
        wl_proxy_get_version((struct wl_proxy *)zxdg_decoration_manager_v1),
        0, NULL, toplevel);
    return (struct zxdg_toplevel_decoration_v1 *)id;
}

enum zxdg_toplevel_decoration_v1_error {
    ZXDG_TOPLEVEL_DECORATION_V1_ERROR_UNCONFIGURED_BUFFER = 0,
    ZXDG_TOPLEVEL_DECORATION_V1_ERROR_ALREADY_CONSTRUCTED = 1,
    ZXDG_TOPLEVEL_DECORATION_V1_ERROR_ORPHANED = 2,
};

enum zxdg_toplevel_decoration_v1_mode {
    ZXDG_TOPLEVEL_DECORATION_V1_MODE_CLIENT_SIDE = 1,
    ZXDG_TOPLEVEL_DECORATION_V1_MODE_SERVER_SIDE = 2,
};

struct zxdg_toplevel_decoration_v1_listener {
    void (*configure)(
        void *data,
        struct zxdg_toplevel_decoration_v1 *zxdg_toplevel_decoration_v1,
        uint32_t mode);
};

#define ZXDG_TOPLEVEL_DECORATION_V1_DESTROY 0
#define ZXDG_TOPLEVEL_DECORATION_V1_SET_MODE 1
#define ZXDG_TOPLEVEL_DECORATION_V1_UNSET_MODE 2

static inline int
zxdg_toplevel_decoration_v1_add_listener(
    struct zxdg_toplevel_decoration_v1 *zxdg_toplevel_decoration_v1,
    const struct zxdg_toplevel_decoration_v1_listener *listener,
    void *data)
{
    return wl_proxy_add_listener((struct wl_proxy *)zxdg_toplevel_decoration_v1,
                                 (void (**)(void))listener, data);
}

static inline void
zxdg_toplevel_decoration_v1_destroy(
    struct zxdg_toplevel_decoration_v1 *zxdg_toplevel_decoration_v1)
{
    wl_proxy_marshal_flags(
        (struct wl_proxy *)zxdg_toplevel_decoration_v1,
        ZXDG_TOPLEVEL_DECORATION_V1_DESTROY, NULL,
        wl_proxy_get_version((struct wl_proxy *)zxdg_toplevel_decoration_v1),
        WL_MARSHAL_FLAG_DESTROY);
}

static inline void
zxdg_toplevel_decoration_v1_set_mode(
    struct zxdg_toplevel_decoration_v1 *zxdg_toplevel_decoration_v1,
    uint32_t mode)
{
    wl_proxy_marshal_flags(
        (struct wl_proxy *)zxdg_toplevel_decoration_v1,
        ZXDG_TOPLEVEL_DECORATION_V1_SET_MODE, NULL,
        wl_proxy_get_version((struct wl_proxy *)zxdg_toplevel_decoration_v1),
        0, mode);
}

static inline void
zxdg_toplevel_decoration_v1_unset_mode(
    struct zxdg_toplevel_decoration_v1 *zxdg_toplevel_decoration_v1)
{
    wl_proxy_marshal_flags(
        (struct wl_proxy *)zxdg_toplevel_decoration_v1,
        ZXDG_TOPLEVEL_DECORATION_V1_UNSET_MODE, NULL,
        wl_proxy_get_version((struct wl_proxy *)zxdg_toplevel_decoration_v1),
        0);
}

/* =========================================================================
 * 3. fractional-scale-v1 (v1)
 * ========================================================================= */

struct wp_fractional_scale_manager_v1;
struct wp_fractional_scale_v1;

extern const struct wl_interface wp_fractional_scale_manager_v1_interface;
extern const struct wl_interface wp_fractional_scale_v1_interface;

enum wp_fractional_scale_manager_v1_error {
    WP_FRACTIONAL_SCALE_MANAGER_V1_ERROR_FRACTIONAL_SCALE_EXISTS = 0,
};

#define WP_FRACTIONAL_SCALE_MANAGER_V1_DESTROY 0
#define WP_FRACTIONAL_SCALE_MANAGER_V1_GET_FRACTIONAL_SCALE 1

static inline void
wp_fractional_scale_manager_v1_destroy(
    struct wp_fractional_scale_manager_v1 *wp_fractional_scale_manager_v1)
{
    wl_proxy_marshal_flags(
        (struct wl_proxy *)wp_fractional_scale_manager_v1,
        WP_FRACTIONAL_SCALE_MANAGER_V1_DESTROY, NULL,
        wl_proxy_get_version((struct wl_proxy *)wp_fractional_scale_manager_v1),
        WL_MARSHAL_FLAG_DESTROY);
}

static inline struct wp_fractional_scale_v1 *
wp_fractional_scale_manager_v1_get_fractional_scale(
    struct wp_fractional_scale_manager_v1 *wp_fractional_scale_manager_v1,
    struct wl_surface *surface)
{
    struct wl_proxy *id;
    id = wl_proxy_marshal_flags(
        (struct wl_proxy *)wp_fractional_scale_manager_v1,
        WP_FRACTIONAL_SCALE_MANAGER_V1_GET_FRACTIONAL_SCALE,
        &wp_fractional_scale_v1_interface,
        wl_proxy_get_version((struct wl_proxy *)wp_fractional_scale_manager_v1),
        0, NULL, surface);
    return (struct wp_fractional_scale_v1 *)id;
}

struct wp_fractional_scale_v1_listener {
    void (*preferred_scale)(
        void *data,
        struct wp_fractional_scale_v1 *wp_fractional_scale_v1,
        uint32_t scale);
};

#define WP_FRACTIONAL_SCALE_V1_DESTROY 0

static inline int
wp_fractional_scale_v1_add_listener(
    struct wp_fractional_scale_v1 *wp_fractional_scale_v1,
    const struct wp_fractional_scale_v1_listener *listener,
    void *data)
{
    return wl_proxy_add_listener((struct wl_proxy *)wp_fractional_scale_v1,
                                 (void (**)(void))listener, data);
}

static inline void
wp_fractional_scale_v1_destroy(
    struct wp_fractional_scale_v1 *wp_fractional_scale_v1)
{
    wl_proxy_marshal_flags(
        (struct wl_proxy *)wp_fractional_scale_v1,
        WP_FRACTIONAL_SCALE_V1_DESTROY, NULL,
        wl_proxy_get_version((struct wl_proxy *)wp_fractional_scale_v1),
        WL_MARSHAL_FLAG_DESTROY);
}

/* =========================================================================
 * 4. viewporter (v1)
 * ========================================================================= */

struct wp_viewporter;
struct wp_viewport;

extern const struct wl_interface wp_viewporter_interface;
extern const struct wl_interface wp_viewport_interface;

enum wp_viewporter_error {
    WP_VIEWPORTER_ERROR_VIEWPORT_EXISTS = 0,
};

#define WP_VIEWPORTER_DESTROY 0
#define WP_VIEWPORTER_GET_VIEWPORT 1

static inline void
wp_viewporter_destroy(struct wp_viewporter *wp_viewporter)
{
    wl_proxy_marshal_flags((struct wl_proxy *)wp_viewporter,
                           WP_VIEWPORTER_DESTROY, NULL,
                           wl_proxy_get_version((struct wl_proxy *)wp_viewporter),
                           WL_MARSHAL_FLAG_DESTROY);
}

static inline struct wp_viewport *
wp_viewporter_get_viewport(struct wp_viewporter *wp_viewporter,
                           struct wl_surface *surface)
{
    struct wl_proxy *id;
    id = wl_proxy_marshal_flags((struct wl_proxy *)wp_viewporter,
                                WP_VIEWPORTER_GET_VIEWPORT,
                                &wp_viewport_interface,
                                wl_proxy_get_version((struct wl_proxy *)wp_viewporter),
                                0, NULL, surface);
    return (struct wp_viewport *)id;
}

enum wp_viewport_error {
    WP_VIEWPORT_ERROR_BAD_VALUE = 0,
    WP_VIEWPORT_ERROR_BAD_SIZE = 1,
    WP_VIEWPORT_ERROR_OUT_OF_BUFFER = 2,
    WP_VIEWPORT_ERROR_NO_SURFACE = 3,
};

#define WP_VIEWPORT_DESTROY 0
#define WP_VIEWPORT_SET_SOURCE 1
#define WP_VIEWPORT_SET_DESTINATION 2

static inline void
wp_viewport_destroy(struct wp_viewport *wp_viewport)
{
    wl_proxy_marshal_flags((struct wl_proxy *)wp_viewport,
                           WP_VIEWPORT_DESTROY, NULL,
                           wl_proxy_get_version((struct wl_proxy *)wp_viewport),
                           WL_MARSHAL_FLAG_DESTROY);
}

static inline void
wp_viewport_set_source(struct wp_viewport *wp_viewport,
                       wl_fixed_t x, wl_fixed_t y,
                       wl_fixed_t width, wl_fixed_t height)
{
    wl_proxy_marshal_flags((struct wl_proxy *)wp_viewport,
                           WP_VIEWPORT_SET_SOURCE, NULL,
                           wl_proxy_get_version((struct wl_proxy *)wp_viewport),
                           0, x, y, width, height);
}

static inline void
wp_viewport_set_destination(struct wp_viewport *wp_viewport,
                            int32_t width, int32_t height)
{
    wl_proxy_marshal_flags((struct wl_proxy *)wp_viewport,
                           WP_VIEWPORT_SET_DESTINATION, NULL,
                           wl_proxy_get_version((struct wl_proxy *)wp_viewport),
                           0, width, height);
}

/* =========================================================================
 * 5. cursor-shape-v1 (v1)
 * ========================================================================= */

struct wp_cursor_shape_manager_v1;
struct wp_cursor_shape_device_v1;

extern const struct wl_interface wp_cursor_shape_manager_v1_interface;
extern const struct wl_interface wp_cursor_shape_device_v1_interface;

#define WP_CURSOR_SHAPE_MANAGER_V1_DESTROY 0
#define WP_CURSOR_SHAPE_MANAGER_V1_GET_POINTER 1
#define WP_CURSOR_SHAPE_MANAGER_V1_GET_TABLET_TOOL_V2 2

static inline void
wp_cursor_shape_manager_v1_destroy(
    struct wp_cursor_shape_manager_v1 *wp_cursor_shape_manager_v1)
{
    wl_proxy_marshal_flags(
        (struct wl_proxy *)wp_cursor_shape_manager_v1,
        WP_CURSOR_SHAPE_MANAGER_V1_DESTROY, NULL,
        wl_proxy_get_version((struct wl_proxy *)wp_cursor_shape_manager_v1),
        WL_MARSHAL_FLAG_DESTROY);
}

static inline struct wp_cursor_shape_device_v1 *
wp_cursor_shape_manager_v1_get_pointer(
    struct wp_cursor_shape_manager_v1 *wp_cursor_shape_manager_v1,
    struct wl_pointer *pointer)
{
    struct wl_proxy *id;
    id = wl_proxy_marshal_flags(
        (struct wl_proxy *)wp_cursor_shape_manager_v1,
        WP_CURSOR_SHAPE_MANAGER_V1_GET_POINTER,
        &wp_cursor_shape_device_v1_interface,
        wl_proxy_get_version((struct wl_proxy *)wp_cursor_shape_manager_v1),
        0, NULL, pointer);
    return (struct wp_cursor_shape_device_v1 *)id;
}

enum wp_cursor_shape_device_v1_shape {
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_DEFAULT = 1,
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_CONTEXT_MENU = 2,
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_HELP = 3,
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_POINTER = 4,
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_PROGRESS = 5,
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_WAIT = 6,
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_CELL = 7,
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_CROSSHAIR = 8,
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_TEXT = 9,
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_VERTICAL_TEXT = 10,
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_ALIAS = 11,
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_COPY = 12,
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_MOVE = 13,
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_NO_DROP = 14,
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_NOT_ALLOWED = 15,
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_GRAB = 16,
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_GRABBING = 17,
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_E_RESIZE = 18,
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_N_RESIZE = 19,
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_NE_RESIZE = 20,
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_NW_RESIZE = 21,
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_S_RESIZE = 22,
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_SE_RESIZE = 23,
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_SW_RESIZE = 24,
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_W_RESIZE = 25,
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_EW_RESIZE = 26,
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_NS_RESIZE = 27,
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_NESW_RESIZE = 28,
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_NWSE_RESIZE = 29,
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_COL_RESIZE = 30,
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_ROW_RESIZE = 31,
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_ALL_SCROLL = 32,
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_ZOOM_IN = 33,
    WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_ZOOM_OUT = 34,
};

enum wp_cursor_shape_device_v1_error {
    WP_CURSOR_SHAPE_DEVICE_V1_ERROR_INVALID_SHAPE = 1,
};

#define WP_CURSOR_SHAPE_DEVICE_V1_DESTROY 0
#define WP_CURSOR_SHAPE_DEVICE_V1_SET_SHAPE 1

static inline void
wp_cursor_shape_device_v1_destroy(
    struct wp_cursor_shape_device_v1 *wp_cursor_shape_device_v1)
{
    wl_proxy_marshal_flags(
        (struct wl_proxy *)wp_cursor_shape_device_v1,
        WP_CURSOR_SHAPE_DEVICE_V1_DESTROY, NULL,
        wl_proxy_get_version((struct wl_proxy *)wp_cursor_shape_device_v1),
        WL_MARSHAL_FLAG_DESTROY);
}

static inline void
wp_cursor_shape_device_v1_set_shape(
    struct wp_cursor_shape_device_v1 *wp_cursor_shape_device_v1,
    uint32_t serial, uint32_t shape)
{
    wl_proxy_marshal_flags(
        (struct wl_proxy *)wp_cursor_shape_device_v1,
        WP_CURSOR_SHAPE_DEVICE_V1_SET_SHAPE, NULL,
        wl_proxy_get_version((struct wl_proxy *)wp_cursor_shape_device_v1),
        0, serial, shape);
}

/* =========================================================================
 * 6. text-input-unstable-v3 (v1)
 * ========================================================================= */

struct zwp_text_input_manager_v3;
struct zwp_text_input_v3;

extern const struct wl_interface zwp_text_input_manager_v3_interface;
extern const struct wl_interface zwp_text_input_v3_interface;

#define ZWP_TEXT_INPUT_MANAGER_V3_DESTROY 0
#define ZWP_TEXT_INPUT_MANAGER_V3_GET_TEXT_INPUT 1

static inline void
zwp_text_input_manager_v3_destroy(
    struct zwp_text_input_manager_v3 *zwp_text_input_manager_v3)
{
    wl_proxy_marshal_flags(
        (struct wl_proxy *)zwp_text_input_manager_v3,
        ZWP_TEXT_INPUT_MANAGER_V3_DESTROY, NULL,
        wl_proxy_get_version((struct wl_proxy *)zwp_text_input_manager_v3),
        WL_MARSHAL_FLAG_DESTROY);
}

static inline struct zwp_text_input_v3 *
zwp_text_input_manager_v3_get_text_input(
    struct zwp_text_input_manager_v3 *zwp_text_input_manager_v3,
    struct wl_seat *seat)
{
    struct wl_proxy *id;
    id = wl_proxy_marshal_flags(
        (struct wl_proxy *)zwp_text_input_manager_v3,
        ZWP_TEXT_INPUT_MANAGER_V3_GET_TEXT_INPUT,
        &zwp_text_input_v3_interface,
        wl_proxy_get_version((struct wl_proxy *)zwp_text_input_manager_v3),
        0, NULL, seat);
    return (struct zwp_text_input_v3 *)id;
}

enum zwp_text_input_v3_change_cause {
    ZWP_TEXT_INPUT_V3_CHANGE_CAUSE_INPUT_METHOD = 0,
    ZWP_TEXT_INPUT_V3_CHANGE_CAUSE_OTHER = 1,
};

enum zwp_text_input_v3_content_hint {
    ZWP_TEXT_INPUT_V3_CONTENT_HINT_NONE = 0x0,
    ZWP_TEXT_INPUT_V3_CONTENT_HINT_COMPLETION = 0x1,
    ZWP_TEXT_INPUT_V3_CONTENT_HINT_SPELLCHECK = 0x2,
    ZWP_TEXT_INPUT_V3_CONTENT_HINT_AUTO_CAPITALIZATION = 0x4,
    ZWP_TEXT_INPUT_V3_CONTENT_HINT_LOWERCASE = 0x8,
    ZWP_TEXT_INPUT_V3_CONTENT_HINT_UPPERCASE = 0x10,
    ZWP_TEXT_INPUT_V3_CONTENT_HINT_TITLECASE = 0x20,
    ZWP_TEXT_INPUT_V3_CONTENT_HINT_HIDDEN_TEXT = 0x40,
    ZWP_TEXT_INPUT_V3_CONTENT_HINT_SENSITIVE_DATA = 0x80,
    ZWP_TEXT_INPUT_V3_CONTENT_HINT_LATIN = 0x100,
    ZWP_TEXT_INPUT_V3_CONTENT_HINT_MULTILINE = 0x200,
};

enum zwp_text_input_v3_content_purpose {
    ZWP_TEXT_INPUT_V3_CONTENT_PURPOSE_NORMAL = 0,
    ZWP_TEXT_INPUT_V3_CONTENT_PURPOSE_ALPHA = 1,
    ZWP_TEXT_INPUT_V3_CONTENT_PURPOSE_DIGITS = 2,
    ZWP_TEXT_INPUT_V3_CONTENT_PURPOSE_NUMBER = 3,
    ZWP_TEXT_INPUT_V3_CONTENT_PURPOSE_PHONE = 4,
    ZWP_TEXT_INPUT_V3_CONTENT_PURPOSE_URL = 5,
    ZWP_TEXT_INPUT_V3_CONTENT_PURPOSE_EMAIL = 6,
    ZWP_TEXT_INPUT_V3_CONTENT_PURPOSE_NAME = 7,
    ZWP_TEXT_INPUT_V3_CONTENT_PURPOSE_PASSWORD = 8,
    ZWP_TEXT_INPUT_V3_CONTENT_PURPOSE_PIN = 9,
    ZWP_TEXT_INPUT_V3_CONTENT_PURPOSE_DATE = 10,
    ZWP_TEXT_INPUT_V3_CONTENT_PURPOSE_TIME = 11,
    ZWP_TEXT_INPUT_V3_CONTENT_PURPOSE_DATETIME = 12,
    ZWP_TEXT_INPUT_V3_CONTENT_PURPOSE_TERMINAL = 13,
};

struct zwp_text_input_v3_listener {
    void (*enter)(void *data,
                  struct zwp_text_input_v3 *zwp_text_input_v3,
                  struct wl_surface *surface);
    void (*leave)(void *data,
                  struct zwp_text_input_v3 *zwp_text_input_v3,
                  struct wl_surface *surface);
    void (*preedit_string)(void *data,
                           struct zwp_text_input_v3 *zwp_text_input_v3,
                           const char *text,
                           int32_t cursor_begin,
                           int32_t cursor_end);
    void (*commit_string)(void *data,
                          struct zwp_text_input_v3 *zwp_text_input_v3,
                          const char *text);
    void (*delete_surrounding_text)(void *data,
                                    struct zwp_text_input_v3 *zwp_text_input_v3,
                                    uint32_t before_length,
                                    uint32_t after_length);
    void (*done)(void *data,
                 struct zwp_text_input_v3 *zwp_text_input_v3,
                 uint32_t serial);
};

#define ZWP_TEXT_INPUT_V3_DESTROY 0
#define ZWP_TEXT_INPUT_V3_ENABLE 1
#define ZWP_TEXT_INPUT_V3_DISABLE 2
#define ZWP_TEXT_INPUT_V3_SET_SURROUNDING_TEXT 3
#define ZWP_TEXT_INPUT_V3_SET_TEXT_CHANGE_CAUSE 4
#define ZWP_TEXT_INPUT_V3_SET_CONTENT_TYPE 5
#define ZWP_TEXT_INPUT_V3_SET_CURSOR_RECTANGLE 6
#define ZWP_TEXT_INPUT_V3_COMMIT 7

static inline int
zwp_text_input_v3_add_listener(
    struct zwp_text_input_v3 *zwp_text_input_v3,
    const struct zwp_text_input_v3_listener *listener,
    void *data)
{
    return wl_proxy_add_listener((struct wl_proxy *)zwp_text_input_v3,
                                 (void (**)(void))listener, data);
}

static inline void
zwp_text_input_v3_destroy(struct zwp_text_input_v3 *zwp_text_input_v3)
{
    wl_proxy_marshal_flags(
        (struct wl_proxy *)zwp_text_input_v3,
        ZWP_TEXT_INPUT_V3_DESTROY, NULL,
        wl_proxy_get_version((struct wl_proxy *)zwp_text_input_v3),
        WL_MARSHAL_FLAG_DESTROY);
}

static inline void
zwp_text_input_v3_enable(struct zwp_text_input_v3 *zwp_text_input_v3)
{
    wl_proxy_marshal_flags(
        (struct wl_proxy *)zwp_text_input_v3,
        ZWP_TEXT_INPUT_V3_ENABLE, NULL,
        wl_proxy_get_version((struct wl_proxy *)zwp_text_input_v3),
        0);
}

static inline void
zwp_text_input_v3_disable(struct zwp_text_input_v3 *zwp_text_input_v3)
{
    wl_proxy_marshal_flags(
        (struct wl_proxy *)zwp_text_input_v3,
        ZWP_TEXT_INPUT_V3_DISABLE, NULL,
        wl_proxy_get_version((struct wl_proxy *)zwp_text_input_v3),
        0);
}

static inline void
zwp_text_input_v3_set_surrounding_text(
    struct zwp_text_input_v3 *zwp_text_input_v3,
    const char *text, int32_t cursor, int32_t anchor)
{
    wl_proxy_marshal_flags(
        (struct wl_proxy *)zwp_text_input_v3,
        ZWP_TEXT_INPUT_V3_SET_SURROUNDING_TEXT, NULL,
        wl_proxy_get_version((struct wl_proxy *)zwp_text_input_v3),
        0, text, cursor, anchor);
}

static inline void
zwp_text_input_v3_set_text_change_cause(
    struct zwp_text_input_v3 *zwp_text_input_v3,
    uint32_t cause)
{
    wl_proxy_marshal_flags(
        (struct wl_proxy *)zwp_text_input_v3,
        ZWP_TEXT_INPUT_V3_SET_TEXT_CHANGE_CAUSE, NULL,
        wl_proxy_get_version((struct wl_proxy *)zwp_text_input_v3),
        0, cause);
}

static inline void
zwp_text_input_v3_set_content_type(
    struct zwp_text_input_v3 *zwp_text_input_v3,
    uint32_t hint, uint32_t purpose)
{
    wl_proxy_marshal_flags(
        (struct wl_proxy *)zwp_text_input_v3,
        ZWP_TEXT_INPUT_V3_SET_CONTENT_TYPE, NULL,
        wl_proxy_get_version((struct wl_proxy *)zwp_text_input_v3),
        0, hint, purpose);
}

static inline void
zwp_text_input_v3_set_cursor_rectangle(
    struct zwp_text_input_v3 *zwp_text_input_v3,
    int32_t x, int32_t y, int32_t width, int32_t height)
{
    wl_proxy_marshal_flags(
        (struct wl_proxy *)zwp_text_input_v3,
        ZWP_TEXT_INPUT_V3_SET_CURSOR_RECTANGLE, NULL,
        wl_proxy_get_version((struct wl_proxy *)zwp_text_input_v3),
        0, x, y, width, height);
}

static inline void
zwp_text_input_v3_commit(struct zwp_text_input_v3 *zwp_text_input_v3)
{
    wl_proxy_marshal_flags(
        (struct wl_proxy *)zwp_text_input_v3,
        ZWP_TEXT_INPUT_V3_COMMIT, NULL,
        wl_proxy_get_version((struct wl_proxy *)zwp_text_input_v3),
        0);
}

#ifdef __cplusplus
}
#endif

#endif /* ZIUI_WAYLAND_PROTOCOLS_H */
