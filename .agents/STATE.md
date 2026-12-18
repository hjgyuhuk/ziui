---
name: state
description: Current work state — focus, verified progress, blockers/unverified hypotheses, temporary guardrails for the active task, and next steps. Written as a handoff for the next session. Keep under ~100 lines: promote durable lessons to DECISIONS.md, delete superseded progress and expired guardrails.
---

# Now
- Focus: Full desktop widget suite, two-pass `.fit` layout, GPU-instanced 3D stress demo, diagnostics HUD, system theme detection, and updated docs (`README.md`, `README_ZH.md`, `doc/API.md`) are complete.

# Progress
- [Done] Core retained tree (`src/ui_tree.zig`): two-pass $O(N)$ layout (`Constraints Down, Sizes Up`) with `.pixels` / `.grow` / `.fit`, horizontal `.grow` width splitting, `modal_root_idx`, `scrollbar_gutter`, and `disabled_depth` — verified by `zig build test`.
- [Done] 2D renderer & atlas (`src/renderer2d.zig`, `src/font_atlas.zig`): `16,000` quad capacity (with Debug overflow warning), `256` batches, theme-aware R8 glyph gamma (`0.78` Light / `1.08` Dark, branchless `step` guard), glyph count & usage telemetry — verified by `zig build test && zig build && zig build -Dtarget=x86_64-windows`.
- [Done] Composite Navigation Shell (`src/widgets/nav_shell.zig`, `ziui.NavShell`): zero-allocation value-type state machine (`begin`/`end`, `beginHeader`/`endHeader`, `beginBody`/`endBody`, `beginPane`/`endPane`, `beginContent`/`endContent`, `tabBar`) driven by `ctx.motion` (`MicroRole.toggle` for interruptible pane open/close + `MotionRole.panel` via clipped `NodeSpec.offset_x` for non-squashing tab transitions).
- [Done] 2D Motion Protocol & Backends (`src/motion/protocol.zig`, `src/motion/basic.zig`, `src/motion/wp.zig`, `src/motion/motion.zig`): zero-allocation `MotionEngine` VTable (`approach`, `evalPose`, `defaultDuration`) with built-in `motion.basic` (+ `BasicConfig`), `motion.wp` (+ `WpConfig` Metro asymmetric cubic-bezier curves), and `motion.none`, hot-swappable via `ctx.motion`; all 5 `MicroRole`s (`hover`/`press`/`focus`/`scroll_thumb`/`toggle`) and overlay `MotionRole`s (`modal`/`popup`/`tooltip`/`toast`, plus `panel` animated sidebar in `examples/demo.zig`) integrated with synced scissor rects and zero `UiNode`/shader changes.
- [Done] Internationalization (`src/ui_tree.zig`, `src/font_backend/`, `src/font_atlas.zig`, `src/style.zig`, `src/ui.zig`): decoupled `##stable_id` key hashing from visible text, locale-aware CoreText (`CTFontCreateUIFontForLanguage` / `CTFontCreateForStringWithLanguage`) & Fontconfig (`FC_LANG`) CJK variant fallback, `ctx.setLocale()` atlas/text-cache invalidation + redraw trigger, zero-allocation `UiStrings` override table, and live EN/中文/日本語 switching in `examples/demo.zig`.
- [Done] Platform window abstraction & Linux native Wayland backend (`src/platform/window.zig`, `src/platform/sokol_backend.zig`, `src/platform/wayland_backend.zig`, `src/platform/wayland/wayland_protocols.{h,c}`, `src/platform/wayland/wayland_backend.c`): decoupled core UI/input and examples from `sokol_app`/`sokol_glue`; macOS/Windows stay on `sokol_app`; Linux uses native Wayland + EGL OpenGL 3.3 Core (`sokol_gfx`), `zxdg_decoration_manager_v1` SSD, `wp_fractional_scale_v1` + `wp_viewporter`, `wp_cursor_shape_v1`, `wl_data_device_manager` clipboard, `zwp_text_input_v3` IME, key repeat timer, and demand-driven `poll()` + `wl_surface.frame` pacing (`eglSwapInterval(0)`).
- [Done] Widgets & input (`src/widgets/`, `src/input.zig`, `src/platform/`): `beginVirtualList`, `selectableRow`, `treeNode`, `tableHeader` / `tableRow`, `contextMenu`, `beginMenuBar` / `endMenuBar` / `beginMenu`, `menuButton`, `banner` / `dismissibleBanner`, `navItem` / `navItemWithBadge`, `beginModal` / `endModal`, `textWrapped`, `labelEllipsis`, `horizontalSplitter`, `showToast`, `perfPanel`, `perfOverlay`, `spinner`, `textInputWithPlaceholder`, `searchInput`, `beginDisabled` / `endDisabled`, draggable scrollbar thumb, keyboard nav (`Tab`/`Shift+Tab`, `↑`/`↓`/`Enter`, `handleListNav`), `needsRedraw()` animation convergence, macOS system dark/light detection (`ziui_macos_is_dark_mode` with `@autoreleasepool`), and native file dialog bridges (`openFileDialog` / `saveFileDialog` via macOS `NSOpenPanel`/`NSSavePanel` + Linux `xdg-desktop-portal` D-Bus + Windows stub) — verified by `zig build test && zig build && zig build -Dtarget=x86_64-windows` and Linux type-check.
- [Done] Examples & docs: `examples/canvas.zig` rewritten as native `sokol_gfx` GPU instancing (`1 .. 500,000` instances across `Orbit`/`Wave`/`Vortex`/`Torus`, backend-aware `mat4Perspective` depth, branchless positive `hsv2rgb`); `README.md`, `README_ZH.md`, and `doc/API.md` synchronized — verified by `zig build test && zig build && zig build -Dtarget=x86_64-windows`.

# Active Guardrails
- None active; ready for commit when requested.

# Next
- Optional future enhancements (unscheduled):
  - Visual polish pass: analytic SDF rounded-rect + anti-aliased stroke + soft shadow pipeline (as an independent pipeline separate from 20B text vertices).
  - Real Windows `DirectWrite` font backend implementation in `src/font_backend/windows.zig`.
  - Linux end-to-end runtime verification with FreeType2/Fontconfig.
