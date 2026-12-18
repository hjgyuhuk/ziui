#include "wayland_protocols.h"

/*
 * Shared null-type slots for messages with up to 4 non-object arguments
 * (e.g. "", "u", "s", "ii", "uu", "iia", "sii", "?sii", "?s", "iiii", "ffff").
 */
static const struct wl_interface *ziui_wl_null_types[] = {
    NULL,
    NULL,
    NULL,
    NULL,
};

/* =========================================================================
 * 1. xdg-shell (v6)
 * ========================================================================= */

/* --- xdg_wm_base --- */

static const struct wl_interface *xdg_wm_base_create_positioner_types[] = {
    &xdg_positioner_interface,
};

static const struct wl_interface *xdg_wm_base_get_xdg_surface_types[] = {
    &xdg_surface_interface,
    &wl_surface_interface,
};

static const struct wl_message xdg_wm_base_requests[] = {
    { "destroy", "", ziui_wl_null_types },
    { "create_positioner", "n", xdg_wm_base_create_positioner_types },
    { "get_xdg_surface", "no", xdg_wm_base_get_xdg_surface_types },
    { "pong", "u", ziui_wl_null_types },
};

static const struct wl_message xdg_wm_base_events[] = {
    { "ping", "u", ziui_wl_null_types },
};

const struct wl_interface xdg_wm_base_interface = {
    "xdg_wm_base", 6,
    4, xdg_wm_base_requests,
    1, xdg_wm_base_events,
};

/* --- xdg_positioner --- */

static const struct wl_message xdg_positioner_requests[] = {
    { "destroy", "", ziui_wl_null_types },
    { "set_size", "ii", ziui_wl_null_types },
    { "set_anchor_rect", "iiii", ziui_wl_null_types },
    { "set_anchor", "u", ziui_wl_null_types },
    { "set_gravity", "u", ziui_wl_null_types },
    { "set_constraint_adjustment", "u", ziui_wl_null_types },
    { "set_offset", "ii", ziui_wl_null_types },
    { "set_reactive", "3", ziui_wl_null_types },
    { "set_parent_size", "3ii", ziui_wl_null_types },
    { "set_parent_configure", "3u", ziui_wl_null_types },
};

const struct wl_interface xdg_positioner_interface = {
    "xdg_positioner", 6,
    10, xdg_positioner_requests,
    0, NULL,
};

/* --- xdg_surface --- */

static const struct wl_interface *xdg_surface_get_toplevel_types[] = {
    &xdg_toplevel_interface,
};

static const struct wl_interface *xdg_surface_get_popup_types[] = {
    &xdg_popup_interface,
    &xdg_surface_interface,
    &xdg_positioner_interface,
};

static const struct wl_message xdg_surface_requests[] = {
    { "destroy", "", ziui_wl_null_types },
    { "get_toplevel", "n", xdg_surface_get_toplevel_types },
    { "get_popup", "n?oo", xdg_surface_get_popup_types },
    { "set_window_geometry", "iiii", ziui_wl_null_types },
    { "ack_configure", "u", ziui_wl_null_types },
};

static const struct wl_message xdg_surface_events[] = {
    { "configure", "u", ziui_wl_null_types },
};

const struct wl_interface xdg_surface_interface = {
    "xdg_surface", 6,
    5, xdg_surface_requests,
    1, xdg_surface_events,
};

/* --- xdg_toplevel --- */

static const struct wl_interface *xdg_toplevel_set_parent_types[] = {
    &xdg_toplevel_interface,
};

static const struct wl_interface *xdg_toplevel_show_window_menu_types[] = {
    &wl_seat_interface,
    NULL,
    NULL,
    NULL,
};

static const struct wl_interface *xdg_toplevel_move_types[] = {
    &wl_seat_interface,
    NULL,
};

static const struct wl_interface *xdg_toplevel_resize_types[] = {
    &wl_seat_interface,
    NULL,
    NULL,
};

static const struct wl_interface *xdg_toplevel_set_fullscreen_types[] = {
    &wl_output_interface,
};

static const struct wl_message xdg_toplevel_requests[] = {
    { "destroy", "", ziui_wl_null_types },
    { "set_parent", "?o", xdg_toplevel_set_parent_types },
    { "set_title", "s", ziui_wl_null_types },
    { "set_app_id", "s", ziui_wl_null_types },
    { "show_window_menu", "ouii", xdg_toplevel_show_window_menu_types },
    { "move", "ou", xdg_toplevel_move_types },
    { "resize", "ouu", xdg_toplevel_resize_types },
    { "set_max_size", "ii", ziui_wl_null_types },
    { "set_min_size", "ii", ziui_wl_null_types },
    { "set_maximized", "", ziui_wl_null_types },
    { "unset_maximized", "", ziui_wl_null_types },
    { "set_fullscreen", "?o", xdg_toplevel_set_fullscreen_types },
    { "unset_fullscreen", "", ziui_wl_null_types },
    { "set_minimized", "", ziui_wl_null_types },
};

static const struct wl_message xdg_toplevel_events[] = {
    { "configure", "iia", ziui_wl_null_types },
    { "close", "", ziui_wl_null_types },
    { "configure_bounds", "4ii", ziui_wl_null_types },
    { "wm_capabilities", "5a", ziui_wl_null_types },
};

const struct wl_interface xdg_toplevel_interface = {
    "xdg_toplevel", 6,
    14, xdg_toplevel_requests,
    4, xdg_toplevel_events,
};

/* --- xdg_popup --- */

static const struct wl_interface *xdg_popup_grab_types[] = {
    &wl_seat_interface,
    NULL,
};

static const struct wl_interface *xdg_popup_reposition_types[] = {
    &xdg_positioner_interface,
    NULL,
};

static const struct wl_message xdg_popup_requests[] = {
    { "destroy", "", ziui_wl_null_types },
    { "grab", "ou", xdg_popup_grab_types },
    { "reposition", "3ou", xdg_popup_reposition_types },
};

static const struct wl_message xdg_popup_events[] = {
    { "configure", "iiii", ziui_wl_null_types },
    { "popup_done", "", ziui_wl_null_types },
    { "repositioned", "3u", ziui_wl_null_types },
};

const struct wl_interface xdg_popup_interface = {
    "xdg_popup", 6,
    3, xdg_popup_requests,
    3, xdg_popup_events,
};

/* =========================================================================
 * 2. xdg-decoration-unstable-v1 (v1)
 * ========================================================================= */

static const struct wl_interface *
zxdg_decoration_manager_v1_get_toplevel_decoration_types[] = {
    &zxdg_toplevel_decoration_v1_interface,
    &xdg_toplevel_interface,
};

static const struct wl_message zxdg_decoration_manager_v1_requests[] = {
    { "destroy", "", ziui_wl_null_types },
    {
        "get_toplevel_decoration",
        "no",
        zxdg_decoration_manager_v1_get_toplevel_decoration_types,
    },
};

const struct wl_interface zxdg_decoration_manager_v1_interface = {
    "zxdg_decoration_manager_v1", 1,
    2, zxdg_decoration_manager_v1_requests,
    0, NULL,
};

static const struct wl_message zxdg_toplevel_decoration_v1_requests[] = {
    { "destroy", "", ziui_wl_null_types },
    { "set_mode", "u", ziui_wl_null_types },
    { "unset_mode", "", ziui_wl_null_types },
};

static const struct wl_message zxdg_toplevel_decoration_v1_events[] = {
    { "configure", "u", ziui_wl_null_types },
};

const struct wl_interface zxdg_toplevel_decoration_v1_interface = {
    "zxdg_toplevel_decoration_v1", 1,
    3, zxdg_toplevel_decoration_v1_requests,
    1, zxdg_toplevel_decoration_v1_events,
};

/* =========================================================================
 * 3. fractional-scale-v1 (v1)
 * ========================================================================= */

static const struct wl_interface *
wp_fractional_scale_manager_v1_get_fractional_scale_types[] = {
    &wp_fractional_scale_v1_interface,
    &wl_surface_interface,
};

static const struct wl_message wp_fractional_scale_manager_v1_requests[] = {
    { "destroy", "", ziui_wl_null_types },
    {
        "get_fractional_scale",
        "no",
        wp_fractional_scale_manager_v1_get_fractional_scale_types,
    },
};

const struct wl_interface wp_fractional_scale_manager_v1_interface = {
    "wp_fractional_scale_manager_v1", 1,
    2, wp_fractional_scale_manager_v1_requests,
    0, NULL,
};

static const struct wl_message wp_fractional_scale_v1_requests[] = {
    { "destroy", "", ziui_wl_null_types },
};

static const struct wl_message wp_fractional_scale_v1_events[] = {
    { "preferred_scale", "u", ziui_wl_null_types },
};

const struct wl_interface wp_fractional_scale_v1_interface = {
    "wp_fractional_scale_v1", 1,
    1, wp_fractional_scale_v1_requests,
    1, wp_fractional_scale_v1_events,
};

/* =========================================================================
 * 4. viewporter (v1)
 * ========================================================================= */

static const struct wl_interface *wp_viewporter_get_viewport_types[] = {
    &wp_viewport_interface,
    &wl_surface_interface,
};

static const struct wl_message wp_viewporter_requests[] = {
    { "destroy", "", ziui_wl_null_types },
    { "get_viewport", "no", wp_viewporter_get_viewport_types },
};

const struct wl_interface wp_viewporter_interface = {
    "wp_viewporter", 1,
    2, wp_viewporter_requests,
    0, NULL,
};

static const struct wl_message wp_viewport_requests[] = {
    { "destroy", "", ziui_wl_null_types },
    { "set_source", "ffff", ziui_wl_null_types },
    { "set_destination", "ii", ziui_wl_null_types },
};

const struct wl_interface wp_viewport_interface = {
    "wp_viewport", 1,
    3, wp_viewport_requests,
    0, NULL,
};

/* =========================================================================
 * 5. cursor-shape-v1 (v1)
 * ========================================================================= */

static const struct wl_interface *
wp_cursor_shape_manager_v1_get_pointer_types[] = {
    &wp_cursor_shape_device_v1_interface,
    &wl_pointer_interface,
};

/*
 * tablet-v2 is not bundled; libwayland treats a NULL object type slot as
 * untyped when marshaling, and ziui does not invoke get_tablet_tool_v2.
 */
static const struct wl_interface *
wp_cursor_shape_manager_v1_get_tablet_tool_v2_types[] = {
    &wp_cursor_shape_device_v1_interface,
    NULL,
};

static const struct wl_message wp_cursor_shape_manager_v1_requests[] = {
    { "destroy", "", ziui_wl_null_types },
    { "get_pointer", "no", wp_cursor_shape_manager_v1_get_pointer_types },
    {
        "get_tablet_tool_v2",
        "no",
        wp_cursor_shape_manager_v1_get_tablet_tool_v2_types,
    },
};

const struct wl_interface wp_cursor_shape_manager_v1_interface = {
    "wp_cursor_shape_manager_v1", 1,
    3, wp_cursor_shape_manager_v1_requests,
    0, NULL,
};

static const struct wl_message wp_cursor_shape_device_v1_requests[] = {
    { "destroy", "", ziui_wl_null_types },
    { "set_shape", "uu", ziui_wl_null_types },
};

const struct wl_interface wp_cursor_shape_device_v1_interface = {
    "wp_cursor_shape_device_v1", 1,
    2, wp_cursor_shape_device_v1_requests,
    0, NULL,
};

/* =========================================================================
 * 6. text-input-unstable-v3 (v1)
 * ========================================================================= */

static const struct wl_interface *
zwp_text_input_manager_v3_get_text_input_types[] = {
    &zwp_text_input_v3_interface,
    &wl_seat_interface,
};

static const struct wl_message zwp_text_input_manager_v3_requests[] = {
    { "destroy", "", ziui_wl_null_types },
    {
        "get_text_input",
        "no",
        zwp_text_input_manager_v3_get_text_input_types,
    },
};

const struct wl_interface zwp_text_input_manager_v3_interface = {
    "zwp_text_input_manager_v3", 1,
    2, zwp_text_input_manager_v3_requests,
    0, NULL,
};

static const struct wl_interface *zwp_text_input_v3_surface_types[] = {
    &wl_surface_interface,
};

static const struct wl_message zwp_text_input_v3_requests[] = {
    { "destroy", "", ziui_wl_null_types },
    { "enable", "", ziui_wl_null_types },
    { "disable", "", ziui_wl_null_types },
    { "set_surrounding_text", "sii", ziui_wl_null_types },
    { "set_text_change_cause", "u", ziui_wl_null_types },
    { "set_content_type", "uu", ziui_wl_null_types },
    { "set_cursor_rectangle", "iiii", ziui_wl_null_types },
    { "commit", "", ziui_wl_null_types },
};

static const struct wl_message zwp_text_input_v3_events[] = {
    { "enter", "o", zwp_text_input_v3_surface_types },
    { "leave", "o", zwp_text_input_v3_surface_types },
    { "preedit_string", "?sii", ziui_wl_null_types },
    { "commit_string", "?s", ziui_wl_null_types },
    { "delete_surrounding_text", "uu", ziui_wl_null_types },
    { "done", "u", ziui_wl_null_types },
};

const struct wl_interface zwp_text_input_v3_interface = {
    "zwp_text_input_v3", 1,
    8, zwp_text_input_v3_requests,
    6, zwp_text_input_v3_events,
};
