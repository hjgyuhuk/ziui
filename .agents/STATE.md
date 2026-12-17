---
name: state
description: Current work state — focus, verified progress, blockers/unverified hypotheses, temporary guardrails for the active task, and next steps. Written as a handoff for the next session. Keep under ~100 lines: promote durable lessons to DECISIONS.md, delete superseded progress and expired guardrails.
---

# Now
- Focus: `ziui` core engine, built-in desktop widget set, macOS IME/clipboard support, dual examples (`examples/demo.zig`, `examples/image_viewer.zig`), and bilingual docs (`README.md`, `README_ZH.md`) are complete and clean.

# Progress
- [Done] Core retained tree (`src/ui_tree.zig`), single-pass 2D batch renderer (`src/renderer2d.zig`, MSL/GLSL/HLSL, 20B vertices, nested scissor stack, 256-batch `(view, sampler, R8/RGBA8)` switching), and shared `1024×1024` `R8` font atlas (`src/font_atlas.zig`, `src/font_backend/`) — verified by `zig build test && zig build && zig build -Dtarget=x86_64-windows`.
- [Done] Platform integration (`src/platform/platform.zig`, `src/platform/macos.m`): macOS `NSTextInputClient` CJK IME (UTF-16 `markedRange`, Shift+Arrows/Home/End, `Cmd+A/C/V/X` in `keyDown:`, `out_ime_active` shift sync), `sapp` clipboard, `CAMetalLayer.maximumDrawableCount` control — verified by `zig build test && zig build`.
- [Done] Built-in widgets (`src/widgets/`): layout (`beginColumn`, `beginRow`, `beginCard`, `beginScrollArea`/`endScrollArea`, `verticalSplitter`, `spacer`, `separator`), display & overlay (`label`, `section`, `metricRow`, `progressBar`, `badge`, `image`, `tooltip` with composite-widget coverage & narrow-window clipping), controls (`button`, `toggle`, `checkbox`, `radio`, `tabs`, `segmented`, `collapsibleHeader`, `stepperInt`, `slider`, `select`, `textInput`), and global Dark/Light theme switching (`src/style.zig`) — verified by `zig build test && zig build && zig build -Dtarget=x86_64-windows`.
- [Done] Examples (`examples/demo.zig`, `examples/image_viewer.zig` with drag-and-drop, crop + PNG export, live `ctx.image()` thumbnail, `ctx.tooltip()`, idle redraw fast-path) and docs (`README.md`, `README_ZH.md`) — verified by `zig build && zig build -Dtarget=x86_64-windows`.

# Active Guardrails
- None active; all planned tasks are complete.

# Next
- Optional future enhancements (unscheduled):
  - Hover delay timer (~0.4s) for `tooltip` if instant hover feels too sensitive.
  - Real Windows `DirectWrite` font backend implementation in `src/font_backend/windows.zig`.
  - Linux end-to-end runtime verification with FreeType2/Fontconfig.
