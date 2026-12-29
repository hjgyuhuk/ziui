---
name: context
description: Static facts of this project — goal, global invariants, and environment boundaries valid for months. Update only when a durable fact changes. Never add tasks, progress, temporary rules, or file/line locations here.
---

# Goal
- `ziui`: a lightweight Zig GUI library built on `sokol-zig` using an **Immediate-Mode API + Persistent Retained Cache Tree** architecture, packaged as a reusable Zig module with two showcase apps (`demo` and `image_viewer`).

# Invariants
- **Core graphics isolation**: Core library renders directly through `sokol_gfx` with zero `sokol.gl` dependency; the retained UI tree module (`src/ui_tree.zig`) has zero `sokol` dependency.
- **Persistent tree safety**: Flat node pool + `free_list` + open-addressed `KeyTable` with backward-shift deletion (no tombstone degradation); same-frame duplicate keys must never form sibling cycles; untouched branches are pruned automatically at frame end.
- **UTF-8 boundary safety**: All text truncation, caret movement, selection, clipboard copy/paste, and overlay labels must align to UTF-8 codepoint boundaries.
- **GPU resource lifetime**: Destroying or swapping `sg.Image` / `sg.View` resources must happen before recording draw calls for the frame (never mid-pass or after draw commands reference the old view).
- **Input & overlay isolation**: Widget hit-testing must intersect with the active scroll clip stack; active or same-frame-dismissed top-level popups must block click/keyboard fall-through to underlying widgets and host canvases.

# Environment & Boundaries
- **Toolchain**: Zig `0.17.1`.
- **Dependencies**: `sokol-zig` (required); `zigimg` (lazy dependency used only by the image viewer example).
- **Platform targets**:
  - macOS: `sokol_app` + Metal + CoreText + `NSTextInputClient` native IME (verified).
  - Linux: Native Wayland (`wl_compositor` / `xdg-shell` / `xdg-decoration-v1` / `fractional-scale-v1` / `viewporter` / `cursor-shape-v1` / `text-input-v3` / `wl_data_device`) + EGL OpenGL 3.3 Core (`sokol_gfx`) + multi-surface Vulkan 2D (`-Dvulkan=true`, default) or GLES3/EGL (`-Dvulkan=false`) (`wayland_multi`) + FreeType2 + Fontconfig (requires `libwayland-client`, `libwayland-egl`, `libEGL`, `libGLESv2`, `libvulkan` when `-Dvulkan=true`, `libxkbcommon`, `libfreetype`, `libfontconfig`).
  - Windows: `sokol_app` + D3D11 + DirectWrite stub (must continue to cross-compile cleanly with `zig build -Dtarget=x86_64-windows`).
- **Standard verification commands**: `zig build test`, `zig build`, `zig build -Dtarget=x86_64-windows`, `zig build -Dvulkan=false` (Linux), `zig build -Dvulkan=true` (Linux), `zig build run`, `zig build run-viewer`, `zig build run-multi` (Linux).
