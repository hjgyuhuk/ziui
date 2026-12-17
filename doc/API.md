# ziui API Reference

Complete public API reference for the `ziui` Zig module (`@import("ziui")`).

---

## 1. Frame Lifecycle

`ziui` uses an **Immediate-Mode API + Persistent Retained Cache Tree**. Widgets are declared each frame between `beginFrame()` and `endFrame()`, and submitted inside a `sokol_gfx` render pass via `render()`.

```zig
const ziui = @import("ziui");
const sg = ziui.sokol.gfx;
const sapp = ziui.sokol.app;

var ui_ctx: ziui.Context = .{};

export fn init() void {
    // After sg.setup(...)
    ziui.setMaxDrawables(2); // Optional: lower Metal swapchain memory
    ui_ctx.setupResources(sapp.dpiScale());
}

export fn event(ev: [*c]const sapp.Event) void {
    ui_ctx.handleSokolEvent(&ev.*, sapp.dpiScale());
}

export fn frame() void {
    const dpi = @max(1.0, sapp.dpiScale());
    const logical_w = sapp.widthf() / dpi;
    const logical_h = sapp.heightf() / dpi;
    const dt: f32 = @floatCast(std.math.clamp(sapp.frameDuration(), 0.0, 0.1));

    ui_ctx.beginFrame(sapp.width(), sapp.height(), logical_w, logical_h, dt);
    // Declare containers and widgets here...
    ui_ctx.endFrame();

    sg.beginPass(.{ .action = pass_action, .swapchain = sglue.swapchain() });
    ui_ctx.render();
    sg.endPass();
    sg.commit();
}

export fn cleanup() void {
    ui_ctx.shutdownResources();
}
```

---

## 2. Keys & `##salt` Convention

Every widget is persisted across frames in a flat node pool keyed by `hash(parent_key, label_with_salt)`.

- **Display vs. Key**: Text before `##` is displayed; the full string (including `##...`) is hashed as the node key.
  - Example: `ctx.button("Reset##crop", false)` displays `Reset` while staying distinct from `ctx.button("Reset##view", false)`.
- **Uniqueness**: Sibling nodes under the same parent must have unique keys within a frame. Duplicate sibling keys trigger an assertion in Debug builds and are skipped in Release builds to prevent linked-list cycles.
- **Auto-pruning**: Nodes not touched during a frame are automatically recycled at `endFrame()`.

---

## 3. Core Types

Exported directly from `ziui`:

| Type | Definition / Fields | Notes |
|---|---|---|
| `Context` | Alias for `ui.UiContext` | Main UI state, input, theme, tree, renderer, and font atlas |
| `Rect` | `{ x: f32, y: f32, w: f32, h: f32 }` | Methods: `containsPoint(px, py)`, `inset(pad)`, `intersect(other)`, `isEmpty()` |
| `Axis` | `enum { vertical, horizontal }` | Layout direction |
| `SizeSpec` | `union(enum) { pixels: f32, grow: f32 }` | Fixed logical pixels or proportional flex weight |
| `TextStyle` | `enum { title, body, caption }` | Maps to shared `15pt / 13pt / 11pt` atlas slots |
| `Tone` | `enum { neutral, accent, success, warning, danger }` | Semantic status color |
| `ThemeMode` | `enum { dark, light }` | Global theme preset selector |
| `Color` | `{ r: f32, g: f32, b: f32, a: f32 = 1.0 }` | Constructors: `Color.fromHex(u24, alpha)`, `Color.fromHsv(h, s, v)`, `Color.mix(a, b, t)` |
| `Theme` | Semantic palette struct | Constructors: `Theme.dark()`, `Theme.light()`, `Theme.forMode(mode)`, `theme.toneColor(tone)` |
| `Signal` | `{ hovered, pressed, released, clicked, dragging: bool }` | Returned by `interactWithNode` |
| `FrameStats` | Tree & cache telemetry struct | Returned by `ctx.stats()` |

### `ContainerOpts`

```zig
pub const ContainerOpts = struct {
    size_x: SizeSpec = .{ .grow = 1.0 },
    size_y: SizeSpec = .{ .grow = 1.0 },
    padding: f32 = 0.0,
    gap: f32 = 0.0,
    draw_bg: bool = false,
    draw_surface_bg: bool = false,
    draw_border: bool = false,
    draw_right_border: bool = false,
};
```

---

## 4. `ziui.Context` Methods

### Lifecycle & Rendering

| Method | Signature | Description |
|---|---|---|
| `setupResources` | `fn (*Context, dpi_scale: f32) void` | Initializes 2D renderer pipeline and shared `R8` font atlas. Call after `sg.setup()`. |
| `shutdownResources` | `fn (*Context) void` | Releases platform IME hooks, font atlas, and GPU resources. Call before `sg.shutdown()`. |
| `handleSokolEvent` | `fn (*Context, ev: *const sapp.Event, dpi_scale: f32) void` | Feeds `sokol_app` mouse, wheel, keyboard, char, and clipboard events into `ctx.input`. |
| `beginFrame` | `fn (*Context, fb_w: i32, fb_h: i32, logical_w: f32, logical_h: f32, dt: f32) void` | Updates DPI scaling, polls native IME, resets per-frame state, and opens the root node. |
| `endFrame` | `fn (*Context) void` | Runs 2-pass layout, prunes stale nodes, builds batched 2D vertices, emits overlays/popups/tooltips, and uploads GPU buffers. Call **before** `sg.beginPass()`. |
| `render` | `fn (*Context) void` | Issues batched `sokol_gfx` draw calls. Call **inside** `sg.beginPass() .. sg.endPass()`. |

### Theme & Queries

| Method | Signature | Description |
|---|---|---|
| `setThemeMode` | `fn (*Context, mode: ThemeMode) void` | Switches `ctx.theme` and `ctx.theme_mode` to `.dark` or `.light`. |
| `toggleThemeMode` | `fn (*Context) ThemeMode` | Toggles between `.dark` and `.light` and returns the new mode. |
| `isPointerCaptured` | `fn (*const Context) bool` | `true` when any widget is hovered/active or a popup is open/dismissed this frame. Use to gate host canvas mouse input. |
| `isKeyboardCaptured` | `fn (*const Context) bool` | `true` when a text input is focused or a popup is open/dismissed this frame. Use to gate host shortcuts (e.g. `Esc`). |
| `hasPendingImeActivity` | `fn () bool` | Static check for pending native IME commit/preedit/command events (useful for waking demand-driven render loops). |
| `needsRedraw` | `fn (*const Context) bool` | `true` if the font atlas reset mid-frame and demand-driven hosts should schedule one more frame. |
| `stats` | `fn (*const Context) FrameStats` | Returns previous frame's node/cache statistics. |
| `fontBackendName` | `fn () []const u8` | Returns active font backend name (e.g. `"CoreText"`, `"FreeType2"`, `"DirectWrite (stub)"`). |
| `measureStyleText` | `fn (*Context, text_style: TextStyle, text: []const u8) f32` | Measures logical pixel width of UTF-8 text in the given style. |
| `drawOverlayText` | `fn (*Context, text_style: TextStyle, px: f32, py: f32, text: []const u8, color: Color) void` | Queues top-level text drawn after the UI tree (up to 8 per frame, UTF-8 safe). |

---

## 5. Built-in Widgets

### Layout & Containers

| Method | Signature | Description |
|---|---|---|
| `beginColumn` | `fn (*Context, id: []const u8, opts: ContainerOpts) void` | Opens a vertical flex container. Pair with `endContainer()`. |
| `beginRow` | `fn (*Context, id: []const u8, opts: ContainerOpts) void` | Opens a horizontal flex container. Pair with `endContainer()`. |
| `beginCard` | `fn (*Context, id: []const u8, size_y: SizeSpec) void` | Opens a padded, bordered surface card column. Pair with `endContainer()`. |
| `beginScrollArea` | `fn (*Context, id: []const u8, opts: ContainerOpts) void` | Opens a vertically scrollable, scissor-clipped column with scrollbar and wheel capture. Pair with `endScrollArea()`. |
| `endScrollArea` | `fn (*Context) void` | Closes the current scroll area and pops its hit-test clip rect. |
| `endContainer` | `fn (*Context) void` | Closes the current `beginColumn` / `beginRow` / `beginCard` container. Restores `last_acquired` to the closed container so `tooltip()` covers it. |
| `verticalSplitter` | `fn (*Context, id: []const u8, left_width: *f32, min_w: f32, max_w: f32) bool` | Draggable vertical divider that updates `left_width.*` within `[min_w, max_w]`. Returns `true` while dragged. |
| `spacer` | `fn (*Context, id: []const u8, size_y: SizeSpec) void` | Invisible vertical spacing block. |
| `separator` | `fn (*Context, id: []const u8) void` | 1px horizontal divider line. |

### Display & Overlay

| Method | Signature | Description |
|---|---|---|
| `label` | `fn (*Context, id_with_salt: []const u8, text: []const u8, text_style: TextStyle, muted: bool) void` | Single-line text label. |
| `section` | `fn (*Context, title: []const u8) void` | Muted uppercase-style section heading. |
| `metricRow` | `fn (*Context, label_text: []const u8, value_text: []const u8) void` | Key/value row (left label, right-aligned value). |
| `progressBar` | `fn (*Context, id: []const u8, fraction: f32) void` | Horizontal progress bar (`fraction` clamped to `[0.0, 1.0]`). |
| `badge` | `fn (*Context, id_with_salt: []const u8, text: []const u8, tone: Tone) void` | Compact status pill colored by `tone`. |
| `image` | `fn (*Context, id: []const u8, view: sg.View, sampler: sg.Sampler, size_x: SizeSpec, size_y: SizeSpec, bordered: bool) void` | Embeds an external `RGBA8` `sokol_gfx` texture view natively inside any layout or scroll container. |
| `tooltip` | `fn (*Context, text: []const u8) void` | Attaches a floating tooltip to the immediately preceding widget (or closed container/composite widget). Automatically suppresses while dragging/pressing or when a popup is open, and clamps/clips to window bounds. |

### Interactive Controls

All interactive controls return `true` on the frame their state changes or they are activated.

| Method | Signature | Description |
|---|---|---|
| `button` | `fn (*Context, label_with_salt: []const u8, selected: bool) bool` | Clickable button; highlighted with accent style when `selected` is `true`. |
| `toggle` | `fn (*Context, label_with_salt: []const u8, value: *bool) bool` | Pill toggle switch bound to `value.*`. |
| `checkbox` | `fn (*Context, label_with_salt: []const u8, checked: *bool) bool` | Checkbox bound to `checked.*`. |
| `radio` | `fn (*Context, label_with_salt: []const u8, selected: bool) bool` | Radio option; returns `true` when clicked. |
| `tabs` | `fn (*Context, id: []const u8, labels: []const []const u8, active_idx: *usize) bool` | Horizontal tab strip bound to `active_idx.*`. |
| `segmented` | `fn (*Context, id: []const u8, labels: []const []const u8, active_idx: *usize) bool` | Compact segmented control bound to `active_idx.*`. |
| `collapsibleHeader` | `fn (*Context, label_with_salt: []const u8, expanded: *bool) bool` | Clickable fold header toggling `expanded.*`. |
| `stepperInt` | `fn (*Context, label_with_salt: []const u8, value: *i32, min_val: i32, max_val: i32, step: i32) bool` | `-` / value / `+` integer stepper clamped to `[min_val, max_val]`. |
| `slider` | `fn (*Context, label_with_salt: []const u8, value: *f32, min_val: f32, max_val: f32) bool` | Draggable float slider over `[min_val, max_val]`. |
| `select` | `fn (*Context, label_with_salt: []const u8, items: []const []const u8, active_idx: *usize) bool` | Dropdown selector with a top-level popup menu that blocks click/keyboard fall-through. |
| `textInput` | `fn (*Context, label_with_salt: []const u8, buf: []u8, len: *usize) bool` | Single-line UTF-8 text input with click/drag selection, `Shift` + Arrow/Home/End selection, `Cmd/Ctrl + A/C/V/X` clipboard, scissor-clipped horizontal scrolling, and native macOS CJK IME support. |

---

## 6. Utilities & Platform Helpers

| Symbol | Signature | Description |
|---|---|---|
| `ziui.formatLabel` | `fn (buf: []u8, comptime fmt: []const u8, args: anytype, fallback: []const u8) []const u8` | Stack-buffer `std.fmt.bufPrint` wrapper returning `fallback` on overflow. |
| `ziui.normalizeRange` | `fn (v: f32, min_val: f32, max_val: f32) f32` | Maps `v` in `[min_val, max_val]` to `[0.0, 1.0]`. |
| `ziui.lerp` | `fn (a: f32, b: f32, t: f32) f32` | Linear interpolation `a + (b - a) * t`. |
| `ziui.setMaxDrawables` | `fn (count: u32) void` | On macOS, sets `CAMetalLayer.maximumDrawableCount` (e.g. `2`) to reduce swapchain memory. No-op on other platforms. |

---

## 7. Demand-Driven Idle Rendering

For utility apps (see `examples/image_viewer.zig`) that do not need 60/120 FPS continuous redraws:

1. Reset a short `redraw_cooldown` (e.g. `0.45s`) on every `sapp.Event`, active drag, or when `ziui.Context.hasPendingImeActivity()` is `true`.
2. When `redraw_cooldown <= 0`, return early from `frame()` without rebuilding UI or submitting a GPU pass.
3. After `ui_ctx.endFrame()`, if `ui_ctx.needsRedraw()` is `true` (e.g. font atlas reset mid-frame), extend `redraw_cooldown` so one clean redraw follows immediately.
