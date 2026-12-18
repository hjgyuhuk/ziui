---
name: decisions
description: Distilled engineering knowledge — generalized anti-patterns, confirmed patterns, and architectural trade-offs. Raw logs never land here. When a new decision reverses an old one, replace or remove the obsolete entry (rely on git history for archaeology).
---

# Anti-patterns
- ❌ **Relying on `performKeyEquivalent:` for `Cmd+A/C/V/X` in a `sokol_app` macOS subview** — `_sapp_macos_view.performKeyEquivalent:` returns `NO` without calling `super`, so child `NSView` overrides are dead code, and `interpretKeyEvents:` does not dispatch Edit menu selectors without an Edit `NSMenu` — intercept `Cmd+A/C/V/X` at the top of `ZiuiImeView.keyDown:` before `interpretKeyEvents:`.
- ❌ **Using `write_transient` for cross-frame persistent textures (like glyph atlases)** — in `sokol_gfx`, transient buffers/textures do not survive across frames — use `.copy_dst = true` + a staging buffer + `sg.copyBufferToImage` for incremental dirty-row uploads.
- ❌ **One-way `if (polled.shift_down) self.shift_down = true` sync from native IME** — while `ZiuiImeView` is firstResponder, `sokol_app` receives no key events, so releasing Shift leaves `shift_down` stuck `true` — expose `out_ime_active` from native IME polling and overwrite `self.shift_down = polled.shift_down` whenever IME is active.
- ❌ **Destroying or replacing `sg.View` / `sg.Image` after recording draw calls in the same frame** — triggers `sokol_gfx` `VALIDATE_ABND_VIEW_ALIVE` panic — defer texture swaps to a `PendingAction` executed at the start of `frame()` before any draw recording.
- ❌ **Zig 0.17 portability pitfalls**: never name identifiers `u0`/`u1` (primitive integer types in Zig 0.17), never use removed `std.fmt.bufPrintZ` (use `std.fmt.bufPrint`), and never call `proc_init.minimal.args.iterate()` in cross-platform code (`@compileError` on Windows; use `iterateAllocator`).

# Confirmed Patterns
- ✅ **Branchless dual-mode fragment shader (`R8` + `RGBA8`) with reserved `2×2` white block**: reserving a `2×2` opaque block at `(0,0)` in the `R8` font atlas and blending `mix(vec4(1,1,1,s.r), s, mode.x)` keeps `Vertex2D` at 20 bytes and lets `Renderer2D` draw solid rects, glyph masks, and embedded `RGBA8` textures in a single pipeline/pass.
- ✅ **Restoring `tree.last_acquired` inside `UiTree.popParent()`**: setting `last_acquired` to the popped container node makes `ctx.tooltip()` and `ctx.contextMenu()` naturally cover the full bounding box of composite widgets (`stepperInt`, `tabs`, `segmented`, `metricRow`, `progressBar`, `tableRow`) and containers after `endContainer()`.
- ✅ **Two-pass $O(N)$ layout with comptime text-wrap callback (`Constraints Down, Sizes Up`)**: passing a comptime height callback into `UiTree.layoutTreeWithMeasure` resolves `.fit` containers, `.fit` badges/buttons, and frame-1 `textWrapped` heights while keeping `src/ui_tree.zig` decoupled from `sokol` and `FontAtlas`.
- ✅ **Reserved `scrollbar_gutter` (`10px`) across layout, scissor, and hit-clip**: subtracting the scrollbar gutter consistently in `layoutChildren`/`placeSubtree`, `renderNode`, and `beginScrollArea` keeps scrollbar thumbs draggable without ever overlapping row content.
- ✅ **Positive modulo in cross-platform shaders + backend-aware perspective depth**: using `t - 6.0 * floor(t / 6.0)` in MSL/HLSL/GLSL avoids negative hue `fmod` artifacts, and querying `sg.queryBackend()` for `[0,1]` vs `[-1,1]` NDC Z preserves near-plane precision across Metal/D3D11/OpenGL.
- ✅ **Same-frame `popup_dismissed_this_frame` latch**: including `popup_dismissed_this_frame` alongside `open_popup_key != 0` in `isPointerCaptured()` and `interactWithNode()` prevents outside-click dismissal from falling through to later widgets or host canvases in the same frame.
- ✅ **Demand-driven idle redraw + `maximumDrawableCount = 2` + `depth_format = .NONE`**: skipping swapchain passes when idle and capping Metal drawable count substantially lowers idle CPU and resident memory in utility apps like `examples/image_viewer.zig`.

# Decisions & Trade-offs
- **Immediate-Mode API + Persistent Retained Cache Tree over VDOM/Signals**: each frame rewires only `u32` topology indices while keeping layout rects, hover/active damping, scroll/caret state, and text measurement caches inside `UiNode`, giving zero manual lifecycle management at the cost of 1-frame layout lag for newly appearing nodes.
- **Numeric handle IDs (`u32`) on `UiNode` for embedded textures**: `UiNode` stores raw `img_view_id` / `img_sampler_id` instead of `sokol.gfx` types, keeping `src/ui_tree.zig` decoupled from `sokol` and reconstructing `sg.View` / `sg.Sampler` at the `src/ui_render.zig` render boundary.
- **On-demand re-decode for PNG export in `image_viewer`**: releasing CPU pixel memory immediately after GPU upload keeps steady-state memory low for large images, trading a brief disk read + decode when exporting a cropped PNG.
