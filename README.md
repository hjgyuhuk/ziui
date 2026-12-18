# ziui

English | [中文](README_ZH.md) | [API Reference](doc/API.md)

A lightweight GUI library built with Zig `0.17.1` and `sokol-zig`, designed around an **Immediate-Mode API + Persistent Retained Cache Tree** architecture (inspired by Ryan Fleury / RAD Debugger).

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
- **Shared `R8` Multi-Size Font Atlas & Native IME** (`src/font_atlas.zig`, `src/font_backend/`, `src/platform/`)
  - Title, Body, and Caption share a single `1024×1024` `R8` texture updated incrementally by dirty row bands via `copy_dst` + staging buffer, with runtime DPI rescaling and clean shelf reset on overflow
  - macOS native `CoreText` (automatic CJK fallback such as PingFang SC) + `NSTextInputClient` IME (caret-aligned candidate window and preedit preview)
  - Linux native `Fontconfig` + `FreeType2` with persistent handle caching
  - Windows `DirectWrite` backend stub reserved (cross-compiles cleanly)
- **Built-in Widgets & Interaction** (`src/widgets/`)
  - Layout & Containers: `beginColumn`, `beginRow`, `beginCard`, `beginScrollArea` / `endScrollArea` (reserved right gutter, draggable thumb), `beginVirtualList` / `endVirtualList`, `beginModal` / `endModal`, `endContainer`, `verticalSplitter`, `horizontalSplitter`, `spacer`, `separator`
  - Display, Tables & Diagnostics: `label`, `labelEllipsis`, `textWrapped`, `section`, `metricRow`, `progressBar`, `badge`, `image`, `selectableRow`, `treeNode`, `tableHeader` / `tableRow`, `tooltip`, `showToast`, `perfPanel`, `perfOverlay`
  - Controls & Navigation: `button`, `toggle`, `checkbox`, `radio`, `tabs`, `segmented`, `collapsibleHeader`, `stepperInt`, `slider`, `select` (`↑`/`↓` + `Enter`), `contextMenu` (shortcuts, separators, disabled items), `textInput` (UTF-8, click/drag & `Shift`+arrow selection, `Cmd/Ctrl+A/C/V/X` clipboard, `Tab`/`Shift+Tab` focus cycling), plus nested `beginDisabled` / `endDisabled` and `handleListNav`
- **System-Synced Light / Dark Themes**: `setupResources()` automatically matches system appearance (macOS Light/Dark), with runtime switching via `ctx.setThemeMode()` / `ctx.toggleThemeMode()`

## Platform Support

| Platform | Graphics | Font Backend | CJK IME | Status |
|---|---|---|---|---|
| macOS | Metal | CoreText + CGBitmapContext | `NSTextInputClient` | Verified |
| Linux | OpenGL | FreeType2 + Fontconfig | Basic char input | Ready (requires `libfreetype-dev`, `libfontconfig-dev`) |
| Windows | D3D11 | DirectWrite | Reserved | Stubbed (cross-compiles) |

## Project Layout

```text
├── build.zig / build.zig.zon    # Package manifest (exports `ziui`; `zigimg` is a lazy example dep)
├── src/
│   ├── root.zig                 # Public library entry point
│   ├── ui.zig                   # UiContext lifecycle, hit-testing, and widget delegates
│   ├── ui_tree.zig              # Persistent node pool, KeyTable, layout, and auto-pruning
│   ├── ui_render.zig            # Pre-order retained tree renderer
│   ├── renderer2d.zig           # Single-pass 2D batch renderer (MSL / GLSL / HLSL)
│   ├── style.zig                # Color, Theme (Dark/Light), math helpers
│   ├── input.zig                # InputState, sokol event adapter, UTF-8 editing
│   ├── font_atlas.zig           # Shared R8 multi-size dynamic glyph atlas
│   ├── widgets/                 # Modular widgets (layout / display / controls / select / text_input)
│   ├── font_backend/            # macOS / Linux / Windows font backends
│   └── platform/                # Platform hooks (macOS IME & CAMetalLayer control)
└── examples/
    ├── demo.zig                 # GPU-instanced 3D stress test (up to 500K instances) + full widget showcase
    ├── canvas.zig               # Native sokol_gfx GPU-instanced 3D scene renderer (Orbit/Wave/Vortex/Torus)
    └── image_viewer.zig         # zigimg-powered image viewer with crop & PNG export
```

## Integrating into Another Zig Project

1. Add `ziui` to your `build.zig.zon`:

```sh
zig fetch --save git+https://github.com/<your-org>/ziui.git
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
// init: ui_ctx.setupResources(sapp.dpiScale());
// event: ui_ctx.handleSokolEvent(&ev, sapp.dpiScale());
// frame:
//   ui_ctx.beginFrame(fb_w, fb_h, logical_w, logical_h, dt);
//   ... call ui_ctx.beginColumn / button / slider / textInput ...
//   ui_ctx.endFrame();
//   sg.beginPass(...);
//   ui_ctx.render();
//   sg.endPass();
//   sg.commit();
// cleanup: ui_ctx.shutdownResources();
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

# Run with ReleaseFast optimizations
zig build run -Doptimize=ReleaseFast
zig build run-viewer -Doptimize=ReleaseFast
```
