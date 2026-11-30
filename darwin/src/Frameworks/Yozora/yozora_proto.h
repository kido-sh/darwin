/*
 * Copyright (c) 2026 The kido authors
 * SPDX-License-Identifier: Apache-2.0
 *
 * Yozora: Open Window & Compositor Wire Protocol for KidoDarwin.
 * Transport: Unix Domain Socket (YOZORA_DISPLAY) authenticated via Darwin
 * LOCAL_PEERTOKEN (audit_token_t), framed binary messages, bounded per-client
 * queues, per-connection private object namespaces, 128-bit IOSurface tokens.
 */
#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define YZ_MAGIC        0x5A525A59u /* "YZRZ" */
#define YZ_PROTO_VER    1u
#define YZ_MAX_PAYLOAD  (1024u * 1024u)
#define YZ_MAX_QUEUE    256u
#define YZ_MAX_DAMAGE   64u
#define YZ_TOKEN_LEN    16u
#define YZ_ENV_DISPLAY  "YOZORA_DISPLAY"

/* Rational fractional scaling in 1/120 units (zero 2x downsample blur). */
#define YZ_SCALE_BASE   120u
#define YZ_SCALE_1X     120u
#define YZ_SCALE_125X   150u
#define YZ_SCALE_150X   180u
#define YZ_SCALE_175X   210u
#define YZ_SCALE_2X     240u

static inline uint32_t yz_scale_phys(uint32_t logical, uint32_t scale_120)
{
    if (scale_120 == 0)
        scale_120 = YZ_SCALE_1X;
    uint64_t v = ((uint64_t)logical * (uint64_t)scale_120 + (YZ_SCALE_BASE / 2ULL)) / YZ_SCALE_BASE;
    return v > UINT32_MAX ? UINT32_MAX : (uint32_t)v;
}

/* Reserved display color spaces & EDR headroom (1000 = 1.0x SDR). */
enum yz_color_space {
    YZ_CS_SRGB = 0,
    YZ_CS_DISPLAY_P3 = 1,
    YZ_CS_EXT_LIN_SRGB = 2,
    YZ_CS_HDR10_PQ = 3,
};

#define YZ_EDR_SDR_MILLI 1000u

/* Protocol domains. */
enum yz_domain {
    YZ_DOM_CORE = 0,
    YZ_DOM_OUTPUT = 1,
    YZ_DOM_SURFACE = 2,
    YZ_DOM_WINDOW = 3,
    YZ_DOM_MENU = 4,
    YZ_DOM_INPUT = 5,
    YZ_DOM_DATA = 6,
    YZ_DOM_APPEARANCE = 7,
    YZ_DOM_SEMANTIC = 8,
};

/* Core domain ops. */
enum yz_core_op {
    YZ_OP_HELLO = 1,
    YZ_OP_WELCOME = 2,
    YZ_OP_PING = 3,
    YZ_OP_PONG = 4,
    YZ_OP_ERROR = 5,
};

/* Output domain ops (rational scale_120 + uncapped nanosecond refresh + color/EDR). */
enum yz_output_op {
    YZ_OP_OUT_INFO = 1,
    YZ_OP_OUT_HOTPLUG = 2,
};

/* Surface domain ops (128-bit IOSurface token + MTLSharedEvent explicit sync). */
enum yz_surface_op {
    YZ_OP_SURF_CREATE = 1,
    YZ_OP_SURF_DESTROY = 2,
    YZ_OP_SURF_ATTACH = 3,
    YZ_OP_SURF_DAMAGE = 4,
    YZ_OP_SURF_COMMIT = 5,
    YZ_OP_SURF_FRAME_DONE = 6,
};

/* Window domain ops & roles. */
enum yz_window_op {
    YZ_OP_WIN_CREATE = 1,
    YZ_OP_WIN_DESTROY = 2,
    YZ_OP_WIN_CONFIG = 3,
    YZ_OP_WIN_TITLE = 4,
    YZ_OP_WIN_ACK_CONFIG = 5,
};

enum yz_win_role {
    YZ_WIN_NORMAL = 0,
    YZ_WIN_PANEL = 1,
    YZ_WIN_SHEET = 2,
    YZ_WIN_POPOVER = 3,
    YZ_WIN_POPUP = 4,
    YZ_WIN_TOOLTIP = 5,
    YZ_WIN_STATUS_ITEM = 6,
};

#define YZ_STYLE_TITLED      (1u << 0)
#define YZ_STYLE_CLOSABLE    (1u << 1)
#define YZ_STYLE_MINIATURIZE (1u << 2)
#define YZ_STYLE_RESIZABLE   (1u << 3)
#define YZ_STYLE_FULL_CONTENT (1u << 4)
#define YZ_STYLE_BORDERLESS  (1u << 5)

/* Window behavior & z-level flags carried in yz_win_config_t.flags (append-only). */
#define YZ_WIN_FLAG_MOVABLE_BG   (1u << 0)
#define YZ_WIN_FLAG_TRANSPARENT  (1u << 1)
#define YZ_WIN_FLAG_NO_SHADOW    (1u << 2)
#define YZ_WIN_FLAG_FLOATING     (1u << 3)
#define YZ_WIN_FLAG_STATUS_LEVEL (1u << 4)
#define YZ_WIN_FLAG_POPUP_LEVEL  (1u << 5)
#define YZ_WIN_FLAG_SUBSURFACE   (1u << 6)

#define YZ_TILED_LEFT   (1u << 0)
#define YZ_TILED_RIGHT  (1u << 1)
#define YZ_TILED_TOP    (1u << 2)
#define YZ_TILED_BOTTOM (1u << 3)

/* Menu domain ops. */
enum yz_menu_op {
    YZ_OP_MENU_SET = 1,
    YZ_OP_MENU_INVOKE = 2,
};

#define YZ_MENU_ENABLED   (1u << 0)
#define YZ_MENU_CHECKED   (1u << 1)
#define YZ_MENU_SEPARATOR (1u << 2)
#define YZ_MENU_SUBMENU   (1u << 3)

/* Input & first-class IME domain ops. */
enum yz_input_op {
    YZ_OP_IN_EVENT = 1,
    YZ_OP_IME_ANCHOR = 2,
    YZ_OP_IME_PREEDIT = 3,
    YZ_OP_IME_COMMIT = 4,
};

/* Data (clipboard / drag-and-drop UTI/MIME) domain ops. */
enum yz_data_op {
    YZ_OP_DATA_OFFER = 1,
    YZ_OP_DATA_REQUEST = 2,
    YZ_OP_DATA_TRANSFER = 3,
};

/* Appearance semantic theme tokens domain ops. */
enum yz_appear_op {
    YZ_OP_APPEAR_UPDATE = 1,
};

enum yz_color_scheme {
    YZ_SCHEME_LIGHT = 0,
    YZ_SCHEME_DARK = 1,
    YZ_SCHEME_HIGH_CONTRAST = 2,
};

enum yz_density {
    YZ_DENSITY_COMPACT = 0,
    YZ_DENSITY_REGULAR = 1,
    YZ_DENSITY_COZY = 2,
};

/* Semantic domain ops (carries Suisei IR deltas, actions, and Mio control RPC). */
enum yz_semantic_op {
    YZ_OP_SEM_DIFF = 1,
    YZ_OP_SEM_ACTION = 2,
    YZ_OP_SEM_RESULT = 3,
    YZ_OP_SEM_SUBSCRIBE = 4,
    YZ_OP_SEM_QUERY = 5,
    YZ_OP_SEM_REPLY = 6,
};

#define YZ_CAP_MIO (1u << 8)

/* --- Fixed-size 8-byte-aligned Wire Structs --- */

typedef struct yz_rect {
    int32_t x;
    int32_t y;
    int32_t w;
    int32_t h;
} yz_rect_t; /* 16 bytes */

typedef struct yz_insets {
    uint16_t top;
    uint16_t left;
    uint16_t bottom;
    uint16_t right;
} yz_insets_t; /* 8 bytes */

/* Framed binary message header (24 bytes). */
typedef struct yz_frame_hdr {
    uint32_t magic;
    uint16_t version;
    uint16_t domain;
    uint16_t op;
    uint16_t flags;
    uint32_t obj_id;
    uint32_t seq;
    uint32_t payload_len;
} yz_frame_hdr_t; /* 24 bytes */

/* CORE: HELLO (client -> server, 64 bytes). */
typedef struct yz_hello {
    uint32_t proto_ver;
    uint32_t client_caps;
    char app_id[56];
} yz_hello_t; /* 64 bytes */

/* CORE: WELCOME (server -> client, 32 bytes). */
typedef struct yz_welcome {
    uint32_t proto_ver;
    uint32_t server_caps;
    uint32_t client_id;
    int32_t peer_pid;
    uint32_t peer_euid;
    uint32_t max_queue;
    uint32_t reserved[2];
} yz_welcome_t; /* 32 bytes */

/* OUTPUT: OUT_INFO (64 bytes, uncapped nanosecond refresh + scale_120 + color/EDR). */
typedef struct yz_output_info {
    uint32_t output_id;
    uint32_t scale_120;
    uint32_t logical_w;
    uint32_t logical_h;
    uint32_t phys_w;
    uint32_t phys_h;
    uint64_t min_frame_interval_ns;
    uint64_t max_frame_interval_ns;
    uint64_t target_present_time_ns;
    uint8_t vrr_enabled;
    uint8_t color_space;
    uint16_t flags;
    uint32_t edr_headroom_milli;
    uint32_t reserved[2];
} yz_output_info_t; /* 64 bytes */

/* SURFACE: SURF_ATTACH (72 bytes). */
typedef struct yz_surf_attach {
    uint8_t iosurface_token[YZ_TOKEN_LEN];
    uint32_t width;
    uint32_t height;
    uint32_t pixel_format;
    uint32_t bytes_per_row;
    uint32_t scale_120;
    uint32_t flags;
    uint64_t acquire_event_id;
    uint64_t acquire_value;
    uint64_t release_event_id;
    uint64_t release_value;
} yz_surf_attach_t; /* 72 bytes */

/* SURFACE: SURF_FRAME_DONE (32 bytes). */
typedef struct yz_surf_frame_done {
    uint64_t target_present_time_ns;
    uint64_t min_frame_interval_ns;
    uint64_t release_value;
    uint32_t flags;
    uint32_t reserved;
} yz_surf_frame_done_t; /* 32 bytes */

/* WINDOW: WIN_CREATE / WIN_CONFIG (64 bytes). */
typedef struct yz_win_config {
    uint32_t role;
    uint32_t style_mask;
    uint32_t tiled;
    uint32_t flags;
    uint32_t parent_win_id;
    uint32_t surface_id;
    yz_rect_t logical_bounds;
    uint32_t phys_w;
    uint32_t phys_h;
    uint32_t scale_120;
    uint32_t reserved;
    yz_insets_t safe_insets;
} yz_win_config_t; /* 64 bytes */

/* MENU: Header + N yz_menu_item_t records (each followed by title_len UTF-8 bytes). */
typedef struct yz_menu_hdr {
    uint32_t item_count;
    uint32_t reserved;
} yz_menu_hdr_t; /* 8 bytes */

typedef struct yz_menu_item {
    uint32_t item_id;
    uint32_t parent_id;
    uint32_t flags;
    uint32_t key_mods;
    char key_equiv[8];
    uint16_t title_len;
    uint16_t reserved[3];
} yz_menu_item_t; /* 32 bytes */

/* MENU: Compositor -> client menu item invocation (8 bytes). */
typedef struct yz_menu_invoke {
    uint32_t item_id;
    uint32_t reserved;
} yz_menu_invoke_t; /* 8 bytes */

/* INPUT: IN_EVENT (40 bytes, nanosecond monotonic timestamp matching raw input ring). */
typedef struct yz_input_ev {
    uint64_t timestamp_ns;
    uint32_t window_id;
    uint16_t type;
    uint16_t code;
    uint32_t flags;
    int32_t x_q16;
    int32_t y_q16;
    int32_t dx_q16;
    int32_t dy_q16;
    uint32_t reserved;
} yz_input_ev_t; /* 40 bytes */

/* INPUT / IME: Pre-edit anchor rect (24 bytes). */
typedef struct yz_ime_anchor {
    uint32_t window_id;
    uint32_t flags;
    yz_rect_t caret_rect;
} yz_ime_anchor_t; /* 24 bytes */

/* INPUT / IME: Pre-edit state header (24 bytes + text_len UTF-8 + cand_bytes). */
typedef struct yz_ime_preedit {
    uint32_t window_id;
    uint32_t cursor_utf8;
    uint32_t sel_start;
    uint32_t sel_end;
    uint16_t text_len;
    uint16_t cand_count;
    uint32_t flags;
} yz_ime_preedit_t; /* 24 bytes */

/* INPUT / IME: Committed text header (8 bytes + text_len UTF-8). */
typedef struct yz_ime_commit {
    uint32_t window_id;
    uint32_t text_len;
} yz_ime_commit_t; /* 8 bytes */

/* DATA: UTI/MIME clipboard/DnD payload header (16 bytes + uti_len + data_len). */
typedef struct yz_data_hdr {
    uint32_t offer_id;
    uint32_t flags;
    uint32_t uti_len;
    uint32_t data_len;
} yz_data_hdr_t; /* 16 bytes */

/* APPEARANCE: Semantic theme token broadcast (72 bytes). */
typedef struct yz_appear {
    uint8_t color_scheme;
    uint8_t density;
    uint8_t motion_curve;
    uint8_t app_lock_flags;
    uint32_t accent_rgba;
    uint32_t bg_rgba;
    uint32_t fg_rgba;
    uint32_t surface_rgba;
    uint32_t corner_radius_q16;
    uint32_t flags;
    char font_hint[36];
    uint32_t reserved[2];
} yz_appear_t; /* 72 bytes */

/* SEMANTIC: Action invocation from compositor/Mio -> client (32 bytes + value_len). */
typedef struct yz_sem_action {
    uint64_t sem_id;
    uint64_t expected_rev;
    uint32_t window_id;
    uint32_t action;
    uint32_t value_len;
    uint32_t flags;
} yz_sem_action_t; /* 32 bytes */

/* SEMANTIC: Action result from client -> compositor/Mio (24 bytes). */
typedef struct yz_sem_result {
    int32_t status;
    uint32_t window_id;
    uint64_t sem_id;
    uint64_t current_rev;
} yz_sem_result_t; /* 24 bytes */

#ifdef __cplusplus
}
#endif
