# ziui

English | [中文](README_ZH.md) | [API Reference](doc/API.md) | [Motion Protocol](doc/MOTION.md)

A lightweight GUI library built with Zig `0.17.1` and `sokol-zig`, designed around an **Immediate-Mode API + Persistent Retained Cache Tree** architecture (inspired by Ryan Fleury / RAD Debugger).

<img width="1284" height="934" alt="image" src="https://github.com/user-attachments/assets/b9044935-413c-42e2-a918-94fe6ca3b502" />


## Highlights

- **Immediate-Mode API + Persistent Retained Tree** (`src/ui_tree.zig`)
  - Flat node pool + `free_list` + open-addressed hash map with backward-shift deletion (no tombstone degradation)
  - Two-pass $O(N)$ layout (`Constraints Down, Sizes Up`) supporting `.pixels`, `.grow`, and `.fit` (auto-sized cards/badges and zero-flicker wrapped text on frame 1)
  - Rewires only `u32` parent/child/sibling indices per frame while retaining layout rects, `hover_t` / `active_t` damped animations, text cursor/scroll state, and text width measurement caches across frames
  - Automatic end-of-frame pruning for untouched branches (zero manual lifecycle management) and same-frame duplicate-key cycle protection
- **Single-Pass 2D Batch Renderer** (`src/renderer2d.zig`)
  - Built directly on `sokol_gfx` (core library has zero `sokol.gl` dependency) with inline Metal MSL, OpenGL GLSL, and D3D11 HLSL shaders
  - Compact 20-byte vertices (`pos + uv + UBYTE4N`), `16,000` quad capacity, and `256` batches; solid primitives sample a reserved `2×2` white block in the font atlas for a branchless fragment shader
  - Theme-aware R8 glyph gamma correction (sharper light/dark text contrast), nested scissor stack, and automatic `(view, sampler, R8/RGBA8)` batch switching
- **Unified Window Layer & Native Linux Wayland** (`src/platform/window.zig`, `src/platform/wayland/`)
  - Core UI, input, and examples depend only on `ziui.window` + `sokol_gfx` (macOS & Windows use the `sokol_app` adapter; Linux runs a native Wayland + EGL OpenGL 3.3 Core backend with zero X11 dependency and automatic `LIBGL_ALWAYS_SOFTWARE=1` fallback on VM/legacy GPUs)
  - Linux Wayland stack: `xdg-shell`, `zxdg_decoration_manager_v1` SSD with minimal 32px CSD fallback (`windowTitleBar` + 8-edge resize for GNOME), `wp_fractional_scale_v1` + `wp_viewporter`, `wp_cursor_shape_v1`, `wl_data_device_manager` non-blocking clipboard, `zwp_text_input_v3` CJK IME, key repeat timer, demand-driven `poll()` + `wl_surface.frame` pacing (`eglSwapInterval(0)`), plus a shared-`EGLContext` multi-surface GLES3/EGL host (`ziui.wayland_multi.MultiSurfaceHost` + `SharedUiResources`/`SurfaceContext` + `pollWithFds`, multi-surface IME, `wl_shm` bitmap surfaces, and `renderSurfaceWithOpacity`)
- **Shared `R8` Multi-Size Font Atlas, i18n & Native IME** (`src/font_atlas.zig`, `src/font_backend/`, `src/platform/`)
  - Title, Body, and Caption share a single `1024×1024` `R8` texture updated incrementally by dirty row bands via `copy_dst` + staging buffer, with runtime DPI rescaling, physical-pixel baseline snapping, and clean shelf reset on overflow
  - Locale-aware CJK variant fallback via `ctx.setLocale()` (`CoreText` `CTFontCreateUIFontForLanguage`/`CTFontCreateForStringWithLanguage` on macOS, `Fontconfig` `FC_LANG` + `.ttc` `FC_INDEX` on Linux), stable `##id` key decoupling, and zero-allocation `UiStrings` overrides
  - Native CJK IME on macOS (`NSTextInputClient`) and Linux Wayland (`zwp_text_input_v3`), plus native file open/save dialogs (`NSOpenPanel`/`NSSavePanel` on macOS, `xdg-desktop-portal` D-Bus on Linux)
- **Built-in Widgets & Interaction** (`src/widgets/`)
  - Layout & Containers: `NavShell` (zero-allocation header/collapsible pane/animated content/tabBar skeleton), `beginColumn`, `beginRow`, `beginCard`, `beginScrollArea` / `endScrollArea` (reserved right gutter, draggable thumb), `beginVirtualList` / `endVirtualList`, `beginModal` / `endModal`, `windowTitleBar` (CSD fallback), `endContainer`, `verticalSplitter`, `horizontalSplitter`, `spacer`, `separator`
  - Display, Navigation & Diagnostics: `label`, `labelEllipsis`, `textWrapped`, `section`, `metricRow`, `progressBar`, `spinner`, `badge`, `banner` / `dismissibleBanner`, `navItem` / `navItemWithBadge` / `navItemWithIcon` (`NavIcon`), `image`, `selectableRow`, `treeNode`, `tableHeader` / `tableRow`, `tooltip`, `showToast`, `perfPanel`, `perfOverlay`
  - Controls & Menus: `button` (with `borderless` support), `toggle`, `checkbox`, `radio`, `tabs`, `segmented`, `collapsibleHeader`, `stepperInt`, `slider` / `sliderInt`, `select` (`↑`/`↓` + `Enter`), `beginMenuBar` / `endMenuBar` / `beginMenu`, `menuButton`, `contextMenu`, `textInput` / `textInputWithPlaceholder` / `searchInput` (UTF-8, click/drag & `Shift`+arrow selection, `Cmd/Ctrl+A/C/V/X` clipboard, `Tab`/`Shift+Tab` focus cycling), plus nested `beginDisabled` / `endDisabled` and `handleListNav`
- **Pluggable 2D Motion Protocol** (`src/motion/`, [doc/MOTION.md](doc/MOTION.md))
  - Client ↔ Protocol ↔ Compositor separation via zero-allocation `MotionEngine` VTable (`approach`, `evalPose`, `defaultDuration`); hot-swappable on `ctx.motion` (`ziui.motion.basic`, `ziui.motion.wp` Metro backend, `ziui.motion.none`, `BasicConfig`/`WpConfig`, or custom backends) with zero `UiNode`/shader changes
- **System-Synced Light / Dark Themes**: `setupResources()` automatically matches system appearance (macOS Light/Dark), with runtime switching via `ctx.setThemeMode()` / `ctx.toggleThemeMode()`

## Platform Support

| Platform | Window / Graphics | Font Backend | CJK IME & File Dialogs | Status |
|---|---|---|---|---|
| macOS | `sokol_app` + Metal | CoreText + CGBitmapContext | `NSTextInputClient` / `NSOpenPanel`+`NSSavePanel` | Verified |
| Linux | Native Wayland + EGL (OpenGL 3.3 Core & Multi-Surface GLES3) | FreeType2 + Fontconfig (`FC_LANG` + `.ttc`) | `zwp_text_input_v3` / `xdg-desktop-portal` | Verified (requires `wayland-client`, `wayland-egl`, `EGL`, `GLESv2`, `xkbcommon`, `freetype`, `fontconfig`) |
| Windows | `sokol_app` + D3D11 | DirectWrite | Reserved | Stubbed (cross-compiles) |

## Project Layout

```text
├── build.zig / build.zig.zon    # Package manifest (exports `ziui`; `zigimg` is a lazy example dep)
├── src/
│   ├── root.zig                 # Public library entry point
│   ├── ui.zig                   # UiContext lifecycle, hit-testing, and widget delegates
│   ├── ui_tree.zig              # Persistent node pool, KeyTable, layout, and auto-pruning
│   ├── ui_render.zig            # Pre-order retained tree renderer
│   ├── renderer2d.zig           # Single-pass 2D batch renderer (MSL / GLSL / HLSL)
│   ├── style.zig                # Color, Theme (Dark/Light), UiStrings, math helpers
│   ├── input.zig                # InputState, unified Event handler, UTF-8 editing
│   ├── font_atlas.zig           # Shared R8 multi-size dynamic glyph atlas (DPI & locale aware)
│   ├── widgets/                 # Modular widgets (layout / display / controls / select / text_input / nav_shell)
│   ├── motion/                  # 2D motion protocol & built-in backends (basic / wp / none)
│   ├── font_backend/            # macOS / Linux / Windows font backends
│   └── platform/                # Window abstraction (sokol_app / native Linux Wayland), IME, file dialogs
└── examples/
    ├── demo.zig                 # GPU-instanced 3D stress test (up to 500K instances) + full widget showcase
    ├── canvas.zig               # Native sokol_gfx GPU-instanced 3D scene renderer (Orbit/Wave/Vortex/Torus)
    ├── image_viewer.zig         # zigimg-powered image viewer with crop & PNG export
    └── multi_surface.zig        # Linux Wayland multi-surface + transparent GLES3/EGL showcase
```

## Integrating into Another Zig Project

1. Add `ziui` to your `build.zig.zon`:

```sh
zig fetch --save git+https://github.com/hjgyuhuk/ziui.git
# Or use a local path dependency: .ziui = .{ .path = "../ziui" }
```

2. Wire the module in `build.zig`:

```zig
const dep_ziui = b.dependency("ziui", .{
    .target = target,
    .optimize = optimize,
});
exe.root_module.addImport("ziui", dep_ziui.module("ziui"));
```

3. Minimal frame lifecycle:

```zig
const ziui = @import("ziui");
const win = ziui.window;
// init:    sg.setup(.{ .environment = win.environment() }); ui_ctx.setupResources(win.dpiScale());
// event:   ui_ctx.handleEvent(ev);
// frame:
//   ui_ctx.beginFrame(win.width(), win.height(), win.widthf() / dpi, win.heightf() / dpi, dt);
//   ... call ui_ctx.beginMenuBar / beginColumn / navItem / button / searchInput ...
//   ui_ctx.endFrame();
//   sg.beginPass(.{ .action = pass_action, .swapchain = win.swapchain() });
//   ui_ctx.render();
//   sg.endPass();
//   sg.commit();
// cleanup: ui_ctx.shutdownResources(); sg.shutdown();
// main:    win.run(.{ .init_cb = init, .frame_cb = frame, .event_cb = event, .cleanup_cb = cleanup });
```

See [doc/API.md](doc/API.md) for the complete API reference (types, widgets, lifecycle, and demand-driven rendering).

## Building & Running Examples

Requires Zig `0.17.1`:

```sh
# Run unit tests
zig build test

# Run the GPU-instanced 3D stress test (up to 500K instances) + widget showcase demo
zig build run

# Run the image viewer demo (drag-and-drop, interactive crop, PNG export)
zig build run-viewer
zig build run-viewer -- /path/to/image.png

# Run the Linux Wayland multi-surface GLES3/EGL demo (Linux only)
zig build run-multi

# Run with ReleaseFast optimizations
zig build run -Doptimize=ReleaseFast
zig build run-viewer -Doptimize=ReleaseFast
```
