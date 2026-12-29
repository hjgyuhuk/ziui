# ziui API Reference

Complete public API reference for the `ziui` Zig module (`@import("ziui")`).

---

## 1. Frame Lifecycle

`ziui` uses an **Immediate-Mode API + Persistent Retained Cache Tree**. Widgets are declared each frame between `beginFrame()` and `endFrame()`, and submitted inside a `sokol_gfx` render pass via `render()`.

```zig
const ziui = @import("ziui");
const win = ziui.window;
const sg = ziui.sokol.gfx;

var ui_ctx: ziui.Context = .{};

fn init() void {
    sg.setup(.{ .environment = win.environment() });
    ziui.setMaxDrawables(2); // Optional: lower Metal swapchain memory on macOS
    ui_ctx.setupResources(win.dpiScale()); // Syncs initial Dark/Light theme to system
}

fn event(ev: *const ziui.Event) void {
    if (ziui.isFileDialogOpen()) return;
    ui_ctx.handleEvent(ev);
}

fn frame() void {
    if (ziui.isFileDialogOpen()) return;
    const dpi = @max(1.0, win.dpiScale());
    const logical_w = win.widthf() / dpi;
    const logical_h = win.heightf() / dpi;
    const dt: f32 = @floatCast(std.math.clamp(win.frameDuration(), 0.0, 0.1));

    ui_ctx.beginFrame(win.width(), win.height(), logical_w, logical_h, dt);
    // Declare containers and widgets here...
    ui_ctx.endFrame();

    sg.beginPass(.{ .action = pass_action, .swapchain = win.swapchain() });
    ui_ctx.render();
    sg.endPass();
    sg.commit();
}

fn cleanup() void {
    ui_ctx.shutdownResources();
    sg.shutdown();
}

pub fn main() void {
    win.run(.{
        .init_cb = init,
        .frame_cb = frame,
        .event_cb = event,
        .cleanup_cb = cleanup,
        .window_title = "My ziui App",
    });
}
```

---

## 2. Keys & `##salt` Convention

Every widget is persisted across frames in a flat node pool keyed by `hash(parent_key, label_with_salt)`.

- **Display vs. Key**: Text before `##` is displayed; when `##` has a non-empty suffix, **only the suffix** is hashed as the node key (completely replacing the visible prefix for hashing, so `"Save##btn_save"` and `"保存##btn_save"` share the exact same persistent node across live language switches). Because the prefix is excluded from the key, sibling widgets under the same parent must use distinct `##` suffixes (e.g. `"Cancel##modal_cancel"` and `"Confirm##modal_confirm"`, not `"##modal"` for both). Without `##`, the full string is hashed.
  - Example: `ctx.button("Reset##crop", false)` displays `Reset` while staying distinct from `ctx.button("Reset##view", false)` and preserving state when localized to `"重置##crop"`.
- **Uniqueness**: Sibling nodes under the same parent must have unique keys within a frame. Duplicate sibling keys trigger an assertion in Debug builds and are skipped in Release builds to prevent linked-list cycles.
- **Auto-pruning**: Nodes not touched during a frame are automatically recycled at `endFrame()`.

---

## 3. Core Types

Exported directly from `ziui`:

| Type | Definition / Fields | Notes |
|---|---|---|
| `Context` | Alias for `ui.UiContext` | Main UI state, input, theme, tree, renderer, and font atlas |
| `SharedUiResources` | Shared font atlas, 2D renderer, theme, locale, and strings | Enables multiple independent `SurfaceContext` instances sharing one GPU/CPU atlas |
| `SurfaceContext` | Alias for `ui.UiContext` (initialized via `initShared`) | Per-surface UI tree & input bound to a `SharedUiResources` with custom node capacity |
| `Rect` | `{ x: f32, y: f32, w: f32, h: f32 }` | Methods: `containsPoint(px, py)`, `inset(pad)`, `intersect(other)`, `isEmpty()` |
| `Axis` | `enum { vertical, horizontal }` | Layout direction |
| `SizeSpec` | `union(enum) { pixels: f32, grow: f32, fit }` | Fixed logical pixels, proportional flex weight, or intrinsic content-fit size |
| `TextStyle` | `enum { title, body, caption, mono }` | Maps to shared `15pt / 13pt / 11pt / 12.5pt (monospace)` atlas slots (`lineHeight()` returns `22 / 18 / 15 / 17`). |
| `FontWeight` | `enum(u8) { regular, medium, semibold, bold }` | Cross-platform font weight (CoreText / FreeType2 + Fontconfig / DirectWrite stub) |
| `Tone` | `enum { neutral, accent, success, warning, danger }` | Semantic status color |
| `ThemeMode` | `enum { dark, light }` | Global theme preset selector |
| `Color` | `{ r: f32, g: f32, b: f32, a: f32 = 1.0 }` | Constructors: `Color.fromHex(u24, alpha)`, `Color.fromHsv(h, s, v)`, `Color.mix(a, b, t)` |
| `Theme` | Semantic palette + corner tokens (`radius_sm = 3`, `radius_md = 5`, `radius_lg = 8`) | Constructors: `Theme.dark()`, `Theme.light()`, `Theme.forMode(mode)`, `theme.toneColor(tone)` |
| `UiStrings` | Zero-allocation `[]const u8` string table | Stored on `ctx.strings`; override to localize built-in placeholders and diagnostics labels |
| `MotionEngine` | Zero-allocation VTable (`approach`, `evalPose`, `defaultDuration`) | Hot-swappable on `ctx.motion` (`ziui.motion.basic`, `ziui.motion.wp`, `ziui.motion.none`, `BasicConfig.engine()`, `WpConfig.engine()`, or custom backend) |
| `Signal` | `{ hovered, pressed, released, clicked, dragging: bool }` | Returned by `interactWithNode` |
| `FrameStats` | Tree & cache telemetry struct | Returned by `ctx.stats()` |
| `PerfStats` | `{ fps, frame_ms, fb_w, fb_h, dpi_scale, active_nodes, free_nodes, quads, batches, text_cache_hit_pct, atlas_glyphs, atlas_usage_pct }` | Returned by `ctx.perfStats()` |
| `VirtualListRange` | `{ first, last: usize, top_pad, bottom_pad, row_h, gap: f32 }` | Returned by `beginVirtualList`; pass back to `endVirtualList` |
| `RowResult` | `{ clicked, double_clicked, right_clicked: bool }` | Returned by `selectableRow` and `tableRow` |
| `TreeNodeResult` | `{ clicked, toggled, double_clicked, right_clicked: bool }` | Returned by `treeNode` |
| `TableColumn` | `{ label: []const u8, width: SizeSpec }` | Column spec for `tableHeader` and `tableRow` |
| `TableSort` | `{ column: ?usize = null, ascending: bool = true }` | Sort state mutated by `tableHeader` |
| `MenuItem` | `{ label: []const u8 = "", shortcut: []const u8 = "", enabled: bool = true, separator: bool = false }` | Item spec for `contextMenu`, `beginMenu`, and `menuButton` |
| `NavIcon` | `enum(u8) { none, cube, grid, list }` | Built-in geometric vector icons for `navItemWithIcon` |
| `NavShell` | Zero-allocation composite layout skeleton (`pane_open`, `pane_t`, `active_tab`, `tab_enter_time`) | Scoped `begin`/`end`, `beginHeader`/`endHeader`, `beginBody`/`endBody`, `beginPane`/`endPane`, `beginContent`/`endContent`, `tabBar` driven by `ctx.motion` |
| `FileFilter` | `{ name: []const u8, extensions: []const u8 }` | Filter entry for native file dialogs (comma-separated extensions, e.g. `"png,jpg"`) |
| `FileDialogOpts` | `{ title: []const u8 = "", default_name: []const u8 = "", filters: []const FileFilter = &.{} }` | Options for `openFileDialog` and `saveFileDialog` |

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
    radius: f32 = 0.0,
};
```

---

## 4. `ziui.Context` Methods

### Lifecycle & Rendering

| Method | Signature | Description |
|---|---|---|
| `setupResources` | `fn (*Context, dpi_scale: f32) void` | Syncs initial theme to system appearance, initializes 2D renderer pipeline and shared `R8` font atlas. Call after `sg.setup()`. |
| `shutdownResources` | `fn (*Context) void` | Releases platform IME hooks, font atlas, and GPU resources. Call before `sg.shutdown()`. |
| `initShared` | `fn (shared: *SharedUiResources, allocator: Allocator, tree_capacity: usize) !SurfaceContext` | Creates a lightweight surface context backed by `shared` with a dynamically sized `UiTree`. |
| `deinitSurface` | `fn (*SurfaceContext) void` | Releases the per-surface `UiTree` without tearing down `SharedUiResources`. |
| `fontAtlas` / `renderer2dPtr` | `fn (*Context) *FontAtlas` / `fn (*Context) *Renderer2D` | Direct access to the underlying font atlas or 2D batch renderer (e.g. for custom SDF primitives or external GPU backends). |
| `handleEvent` | `fn (*Context, ev: *const Event) void` | Feeds unified `ziui.window.Event` (mouse, wheel, keyboard, char, clipboard) into `ctx.input`. |
| `handleSokolEvent` | `fn (*Context, ev: *const sapp.Event, dpi_scale: f32) void` | Legacy compatibility wrapper translating `sokol_app` events into `handleEvent()`. |
| `beginFrame` | `fn (*Context, fb_w: i32, fb_h: i32, logical_w: f32, logical_h: f32, dt: f32) void` | Updates DPI scaling & EMA frame timing, ticks toasts, polls native IME, resets per-frame state, and opens the root node. |
| `endFrame` | `fn (*Context) void` | Cycles `Tab`/`Shift+Tab` focus, runs 2-pass `Constraints Down, Sizes Up` layout, prunes stale nodes, builds batched 2D vertices, emits modal/popup/tooltip/toast/perf HUD layers, and uploads GPU buffers. Call **before** `sg.beginPass()`. |
| `render` | `fn (*Context) void` | Issues batched `sokol_gfx` draw calls. Call **inside** `sg.beginPass() .. sg.endPass()`. |

### Theme, State, Navigation & Diagnostics

| Method | Signature | Description |
|---|---|---|
| `setThemeMode` | `fn (*Context, mode: ThemeMode) void` | Switches `ctx.theme`, `ctx.theme_mode`, and R8 glyph gamma (`0.78` Light / `1.08` Dark), preserving any custom accent color. |
| `setAccentColor` | `fn (*Context, rgb: u32) void` | Overrides theme `accent` / `accent_hover` / `text_on_accent` (`0x00RRGGBB`, or `0` to reset to the theme default); propagates to bound `SharedUiResources`. |
| `toggleThemeMode` | `fn (*Context) ThemeMode` | Toggles between `.dark` and `.light` and returns the new mode. |
| `setLocale` | `fn (*Context, locale: []const u8) void` | Sets BCP-47 font locale (e.g. `"en"`, `"zh-CN"`, `"zh-TW"`, `"ja"`), updates CoreText/Fontconfig language fallback, clears the glyph atlas, invalidates text caches, and triggers a redraw. |
| `locale` | `fn (*const Context) []const u8` | Returns the active locale tag set via `setLocale()`. |
| `approachMicro` | `fn (*Context, role: MicroRole, cur: f32, target: f32) f32` | Steps a continuous micro-interaction (`hover`/`press`/`focus`/`scroll_thumb`/`toggle`) through `ctx.motion` and marks `has_active_anim = true` until converged. |
| `evalMotion` | `fn (*Context, req: PoseRequest) Pose2D` | Evaluates a discrete 2D enter/exit/stagger pose (`toast`/`popup`/`modal`/`tooltip`/`panel`/`list_item`) through `ctx.motion` and marks `has_active_anim = true` until `pose.done`. |
| `beginDisabled` | `fn (*Context, disabled: bool) void` | Opens a nested disabled scope (up to depth 16). Disabled widgets render dimmed and ignore interaction. |
| `endDisabled` | `fn (*Context) void` | Closes the current `beginDisabled()` scope. |
| `isDisabled` | `fn (*const Context) bool` | Returns `true` if inside an active disabled scope. |
| `handleListNav` | `fn (*const Context, selected_idx: *usize, total_count: usize) bool` | Handles `↑`/`↓` keyboard navigation when no text input, popup, or blocking modal is active. |
| `isPointerCaptured` | `fn (*const Context) bool` | `true` when any widget is hovered/active, a popup is open/dismissed, or a modal is active/dismissed this frame. Use to gate host canvas mouse input. |
| `isKeyboardCaptured` | `fn (*const Context) bool` | `true` when a text input is focused, a popup is open/dismissed, or a modal is active/dismissed this frame. Use to gate host shortcuts (e.g. `Esc`). |
| `hasPendingImeActivity` | `fn () bool` | Static check for pending native IME commit/preedit/command events (wakes demand-driven render loops). |
| `needsRedraw` | `fn (*const Context) bool` | `true` if the font atlas reset mid-frame, hover/active/toast animations are active, or `Tab` focus needs next-frame paint. |
| `stats` | `fn (*const Context) FrameStats` | Returns previous frame's node/cache statistics. |
| `perfStats` | `fn (*const Context) PerfStats` | Returns smoothed FPS, frame ms, resolution/DPI, node pool, draw batches, text cache, and font atlas telemetry. |
| `fontBackendName` | `fn () []const u8` | Returns active font backend name (e.g. `"CoreText"`, `"FreeType2"`, `"DirectWrite (stub)"`). |
| `measureStyleText` | `fn (*Context, text_style: TextStyle, text: []const u8) f32` | Measures logical pixel width of UTF-8 text in the given style (default weight). |
| `measureWeightedText` | `fn (*Context, text_style: TextStyle, weight: ?FontWeight, text: []const u8) f32` | Measures logical pixel width of UTF-8 text with an explicit `FontWeight` override. |
| `measureWrappedTextHeight` | `fn (*Context, text_style: TextStyle, weight: ?FontWeight, text: []const u8, max_w: f32) f32` | Measures logical wrapped height for UTF-8 text within `max_w`. |
| `drawOverlayText` | `fn (*Context, text_style: TextStyle, px: f32, py: f32, text: []const u8, color: Color) void` | Queues top-level text drawn after the UI tree (up to 8 per frame, UTF-8 safe). |

---

## 5. Built-in Widgets

### Layout, Virtualization, Splitters & Modals

| Method | Signature | Description |
|---|---|---|
| `beginColumn` | `fn (*Context, id: []const u8, opts: ContainerOpts) void` | Opens a vertical flex container. Pair with `endContainer()`. |
| `beginRow` | `fn (*Context, id: []const u8, opts: ContainerOpts) void` | Opens a horizontal flex container. Pair with `endContainer()`. |
| `beginCard` | `fn (*Context, id: []const u8, size_y: SizeSpec) void` | Opens a padded, bordered surface card column (pass `.fit` for auto-height). Pair with `endContainer()`. |
| `beginScrollArea` | `fn (*Context, id: []const u8, opts: ContainerOpts) void` | Opens a vertically scrollable, scissor-clipped column with a dedicated right scrollbar gutter (wheel + thumb drag + track jump). Pair with `endScrollArea()`. |
| `endScrollArea` | `fn (*Context) void` | Closes the current scroll area and pops its hit-test clip rect. |
| `beginVirtualList` | `fn (*Context, id: []const u8, total_count: usize, row_h: f32, opts: ContainerOpts) VirtualListRange` | Opens a virtualized scroll list that only instantiates visible rows `[range.first, range.last)` with spacer padding. Pair with `endVirtualList(range)`. |
| `endVirtualList` | `fn (*Context, range: VirtualListRange) void` | Closes the virtual list, inserts bottom spacer, and closes the scroll area. |
| `beginModal` | `fn (*Context, id: []const u8, title: []const u8, open: *bool, width: f32, height: f32) bool` | Centered modal dialog over a dimmed backdrop that clears/locks background interaction and closes on `Esc`. If it returns `true`, render contents and pair with `endModal()`. |
| `endModal` | `fn (*Context) void` | Closes the active modal dialog container. |
| `endContainer` | `fn (*Context) void` | Closes `beginColumn` / `beginRow` / `beginCard`. Restores `last_acquired` so `tooltip()` / `contextMenu()` cover it. |
| `verticalSplitter` | `fn (*Context, id: []const u8, left_width: *f32, min_w: f32, max_w: f32) bool` | Draggable 6px vertical divider updating `left_width.*` within `[min_w, max_w]`. |
| `horizontalSplitter` | `fn (*Context, id: []const u8, top_height: *f32, min_h: f32, max_h: f32) bool` | Draggable 6px horizontal divider updating `top_height.*` within `[min_h, max_h]`. |
| `spacer` | `fn (*Context, id: []const u8, size_y: SizeSpec) void` | Invisible vertical spacing block. |
| `separator` | `fn (*Context, id: []const u8) void` | 1px horizontal divider line. |
| `windowTitleBar` | `fn (*Context, id: []const u8, title: []const u8) bool` | Minimal 32px client-side title bar (drag-to-move, double-click to toggle maximize, close button) rendered only when `ziui.window.usesClientSideDecoration()` is `true` (e.g. GNOME Wayland). |

### Display, Tables, Overlays & Diagnostics

| Method | Signature | Description |
|---|---|---|
| `label` | `fn (*Context, id_with_salt: []const u8, text: []const u8, text_style: TextStyle, muted: bool) void` | Single-line text label. |
| `labelWithWeight` | `fn (*Context, id_with_salt: []const u8, text: []const u8, text_style: TextStyle, weight: FontWeight, muted: bool) void` | Single-line text label with explicit `FontWeight`. |
| `labelEllipsis` | `fn (*Context, id_with_salt: []const u8, text: []const u8, text_style: TextStyle, muted: bool) void` | Single-line label that truncates at a UTF-8 codepoint boundary with `...` when overflowing width. |
| `labelEllipsisWithWeight` | `fn (*Context, id_with_salt: []const u8, text: []const u8, text_style: TextStyle, weight: FontWeight, muted: bool) void` | Single-line ellipsis label with explicit `FontWeight`. |
| `textWrapped` | `fn (*Context, id_with_salt: []const u8, text: []const u8, text_style: TextStyle, muted: bool) void` | Multi-line read-only wrapped text (up to 256 UTF-8 bytes) auto-sized on frame 1 during Pass 1 layout. |
| `textWrappedWithWeight` | `fn (*Context, id_with_salt: []const u8, text: []const u8, text_style: TextStyle, weight: FontWeight, muted: bool) void` | Multi-line wrapped text with explicit `FontWeight`. |
| `selectableRow` | `fn (*Context, id_with_salt: []const u8, text: []const u8, selected: bool) RowResult` | Selectable list row with hover/selected highlight, ellipsis truncation, double-click (`0.35s`), and right-click detection. |
| `treeNode` | `fn (*Context, label_with_salt: []const u8, depth: u16, expanded: ?*bool, selected: bool) TreeNodeResult` | Indented hierarchy row (`14px * depth`); pass `?*bool` for parent nodes (renders disclosure arrow) or `null` for leaves. |
| `tableHeader` | `fn (*Context, id: []const u8, cols: []const TableColumn, sort: ?*TableSort, right_gutter: f32) bool` | Clickable sortable column header aligned by `cols`. Pass `ui_tree.scrollbar_gutter + padding` as `right_gutter` when paired with a scrollable body. |
| `tableRow` | `fn (*Context, id: []const u8, cols: []const TableColumn, cells: []const []const u8, selected: bool) RowResult` | Multi-column table row aligned to `cols` with per-cell ellipsis truncation; works inside `beginVirtualList`. |
| `section` | `fn (*Context, title: []const u8) void` | Muted section heading. |
| `metricRow` | `fn (*Context, label_text: []const u8, value_text: []const u8) void` | Key/value row (left label, right-aligned value). |
| `progressBar` | `fn (*Context, id: []const u8, fraction: f32) void` | Horizontal progress bar (`fraction` clamped to `[0.0, 1.0]`). |
| `spinner` | `fn (*Context, id: []const u8, size_px: f32) void` | Indeterminate rotating activity indicator (`size_px` clamped to `>= 10px`). Marks `has_active_anim = true` for `needsRedraw()`. |
| `badge` | `fn (*Context, id_with_salt: []const u8, text: []const u8, tone: Tone) void` | Compact content-fit status pill colored by `tone` (uses `theme.radius_sm` by default; custom `NodeSpec.radius` supported on direct `.badge` nodes). |
| `banner` | `fn (*Context, id_with_salt: []const u8, text: []const u8, tone: Tone) void` | Inline contextual status banner with wrapped UTF-8 text (up to 256 bytes) and left 3px tone accent bar. |
| `dismissibleBanner` | `fn (*Context, id_with_salt: []const u8, text: []const u8, tone: Tone) bool` | Inline status banner with a top-right `×` dismiss button; returns `true` on click (visibility managed by caller). |
| `navItem` | `fn (*Context, label_with_salt: []const u8, active: bool) bool` | 30px sidebar navigation row with active accent bar, smooth hover transition, and UTF-8 ellipsis truncation. Returns `true` when clicked. |
| `navItemWithBadge` | `fn (*Context, label_with_salt: []const u8, badge_text: []const u8, active: bool) bool` | Sidebar navigation row with an optional right-aligned caption badge pill. Returns `true` when clicked. |
| `navItemWithIcon` | `fn (*Context, label_with_salt: []const u8, icon: NavIcon, badge_text: []const u8, active: bool) bool` | 32px sidebar navigation row with a built-in geometric vector icon and optional right-aligned caption badge. Returns `true` when clicked. |
| `image` | `fn (*Context, id: []const u8, view: sg.View, sampler: sg.Sampler, size_x: SizeSpec, size_y: SizeSpec, bordered: bool) void` | Embeds an external `RGBA8` `sokol_gfx` texture view natively inside any layout or scroll container. |
| `tooltip` | `fn (*Context, text: []const u8) void` | Attaches a floating tooltip to the immediately preceding widget (or closed container/composite widget). Suppressed while dragging or when blocked by popups/modals. |
| `showToast` | `fn (*Context, text: []const u8, tone: Tone, duration_sec: f32) void` | Pushes a bottom-right auto-dismissing toast notification (up to 3 stacked chronologically, `0.3s` fade-out). |
| `perfPanel` | `fn (*Context, id: []const u8) void` | Embedded `.fit` diagnostics card showing FPS, frame ms, framebuffer/DPI, node pool, draw batches, text cache, and atlas usage. |
| `perfOverlay` | `fn (*Context, visible: bool) void` | Non-blocking top-right floating FPS & performance HUD (auto-hides on narrow windows `< 244px`). |

### Interactive Controls

All interactive controls (except `contextMenu` which returns `?usize`) return `true` on the frame their state changes or they are activated.

| Method | Signature | Description |
|---|---|---|
| `button` | `fn (*Context, label_with_salt: []const u8, selected: bool) bool` | Clickable button with SDF rounded corners and ellipsis overflow; highlighted with accent style when `selected` is `true` (direct `.button` nodes also support `NodeSpec.borderless` and `NodeSpec.radius`). |
| `toggle` | `fn (*Context, label_with_salt: []const u8, value: *bool) bool` | Pill toggle switch bound to `value.*`. |
| `checkbox` | `fn (*Context, label_with_salt: []const u8, checked: *bool) bool` | Checkbox bound to `checked.*`. |
| `radio` | `fn (*Context, label_with_salt: []const u8, selected: bool) bool` | Radio option; returns `true` when clicked. |
| `tabs` | `fn (*Context, id: []const u8, labels: []const []const u8, active_idx: *usize) bool` | Horizontal tab strip bound to `active_idx.*`. |
| `segmented` | `fn (*Context, id: []const u8, labels: []const []const u8, active_idx: *usize) bool` | Compact segmented control bound to `active_idx.*`. |
| `collapsibleHeader` | `fn (*Context, label_with_salt: []const u8, expanded: *bool) bool` | Clickable fold header toggling `expanded.*`. |
| `stepperInt` | `fn (*Context, label_with_salt: []const u8, value: *i32, min_val: i32, max_val: i32, step: i32) bool` | `-` / value / `+` integer stepper clamped to `[min_val, max_val]`. |
| `slider` | `fn (*Context, label_with_salt: []const u8, value: *f32, min_val: f32, max_val: f32) bool` | Draggable float slider over `[min_val, max_val]`. |
| `sliderInt` | `fn (*Context, label_with_salt: []const u8, value: *i32, min_val: i32, max_val: i32) bool` | Draggable integer slider over `[min_val, max_val]` with rounded step snapping. |
| `select` | `fn (*Context, label_with_salt: []const u8, items: []const []const u8, active_idx: *usize) bool` | Dropdown selector with a top-level popup menu (`↑`/`↓` + `Enter` + click outside to cancel). |
| `contextMenu` | `fn (*Context, id: []const u8, items: []const MenuItem) ?usize` | Right-click context menu bound to the preceding widget/container; supports shortcuts, separators, and disabled items. Returns clicked item index or `null`. |
| `beginMenuBar` | `fn (*Context, id: []const u8) void` | Opens a 28px horizontal top menu bar container. Pair with `endMenuBar()`. |
| `endMenuBar` | `fn (*Context) void` | Closes the current top menu bar container. |
| `beginMenu` | `fn (*Context, label_with_salt: []const u8, items: []const MenuItem) ?usize` | Top menu bar trigger backed by `PopupMenuCmd`; supports hover-to-switch across sibling menus, `↑`/`↓`/`Enter`/`Esc`, shortcuts, separators, and disabled items. Returns clicked item index or `null`. |
| `menuButton` | `fn (*Context, label_with_salt: []const u8, items: []const MenuItem) ?usize` | Content-fit action button with dropdown indicator backed by `PopupMenuCmd`; opens downward (auto-flips upward near window bottom) and supports shortcuts, separators, disabled items, and keyboard nav. Returns clicked item index or `null`. |
| `textInput` | `fn (*Context, label_with_salt: []const u8, buf: []u8, len: *usize) bool` | Single-line UTF-8 text input (default `"Type here..."` placeholder) with click/drag selection, `Shift` + Arrow/Home/End selection, `Cmd/Ctrl + A/C/V/X` clipboard, `Tab`/`Shift+Tab` focus cycling, horizontal scrolling, and native macOS CJK IME. |
| `textInputWithPlaceholder` | `fn (*Context, label_with_salt: []const u8, placeholder: []const u8, buf: []u8, len: *usize) bool` | Single-line UTF-8 text input with a custom placeholder string. |
| `searchInput` | `fn (*Context, id_with_salt: []const u8, placeholder: []const u8, buf: []u8, len: *usize) bool` | Compact 28px single-line search input with custom placeholder (defaults to `"Search..."`) and an inline `×` clear button when non-empty. |

---

## 6. Utilities & Platform Helpers

| Symbol | Signature | Description |
|---|---|---|
| `ziui.formatLabel` | `fn (buf: []u8, comptime fmt: []const u8, args: anytype, fallback: []const u8) []const u8` | Stack-buffer `std.mem.print` wrapper returning `fallback` on overflow. |
| `ziui.normalizeRange` | `fn (v: f32, min_val: f32, max_val: f32) f32` | Maps `v` in `[min_val, max_val]` to `[0.0, 1.0]`. |
| `ziui.lerp` | `fn (a: f32, b: f32, t: f32) f32` | Linear interpolation `a + (b - a) * t`. |
| `ziui.setMaxDrawables` | `fn (count: i32) void` | On macOS, sets `CAMetalLayer.maximumDrawableCount` (valid `2..3`) to reduce swapchain memory. No-op on other platforms. |
| `ziui.platform.isSystemDarkMode` | `fn () bool` | Returns `true` when OS dark mode is active on macOS (`true` fallback elsewhere). |
| `ziui.platform.setImeForwardControlKeys` | `fn (enable: bool) void` | On macOS, opts into forwarding `Control+<key>` shortcuts out of the native IME subview (default `false` so Cocoa text-editing shortcuts like `Ctrl+A/E/B/F/D/H` remain intact; unhandled `Command+<key>` shortcuts are always forwarded when not composing). No-op on other platforms. |
| `ziui.openFileDialog` | `fn (out_buf: []u8, opts: FileDialogOpts) ?[]const u8` | Opens a native file open dialog (macOS `NSOpenPanel`, Linux `xdg-desktop-portal`, Windows stub returning `null`). Call outside `beginFrame()..endFrame()` (e.g. after `sg.commit()`) and guard `frame()`/`event()` with `ziui.isFileDialogOpen()`. |
| `ziui.saveFileDialog` | `fn (out_buf: []u8, opts: FileDialogOpts) ?[]const u8` | Opens a native file save dialog (macOS `NSSavePanel`, Linux `xdg-desktop-portal`, Windows stub returning `null`). Call outside `beginFrame()..endFrame()` and guard `frame()`/`event()` with `ziui.isFileDialogOpen()`. |
| `ziui.isFileDialogOpen` | `fn () bool` | Returns `true` while a native modal file dialog is active; return early from `frame()`/`event()` callbacks to prevent macOS `runModal` re-entrancy into `sokol_gfx`. |
| `ziui.window.run` | `fn (desc: AppDesc) void` | Starts the platform window loop (`sokol_app` on macOS/Windows, native Wayland + EGL on Linux). |
| `ziui.window.environment` / `swapchain` | `fn () sg.Environment` / `fn () sg.Swapchain` | Provides backend-appropriate `sokol_gfx` setup environment and per-frame swapchain. |
| `ziui.window.usesClientSideDecoration` | `fn () bool` | Returns `true` when the Linux Wayland compositor requires CSD (e.g. GNOME without `xdg-decoration`). |
| `ziui.window.beginWindowMove` / `toggleMaximize` / `requestQuit` | `fn () void` | Window management actions for CSD title bars and shortcuts. |

---

## 7. Demand-Driven Idle Rendering

For utility apps (see `examples/image_viewer.zig`) that do not need continuous 60/120 FPS redraws:

1. Reset a short `redraw_cooldown` (e.g. `0.45s`) on every `sapp.Event`, active drag, or when `ziui.Context.hasPendingImeActivity()` is `true`.
2. When `redraw_cooldown <= 0`, return early from `frame()` without rebuilding UI or submitting a GPU pass.
3. After `ui_ctx.endFrame()`, if `ui_ctx.needsRedraw()` is `true` (atlas reset mid-frame, active hover/active/toast animation, or `Tab` focus transition), extend `redraw_cooldown` so animations finish smoothly before idling at ~0% CPU.

---

## 8. Multi-Surface & Low-Level 2D Primitives

### `SharedUiResources`

For multi-window or multi-surface apps (see `examples/multi_surface.zig`):

| Method | Signature | Description |
|---|---|---|
| `setupSokol` / `setupCpuOnly` | `fn (*SharedUiResources, dpi_scale: f32) bool` | Initializes shared `FontAtlas` + `Renderer2D` (use `setupCpuOnly` when driving an external GLES3/EGL backend or unit tests). |
| `shutdown` | `fn (*SharedUiResources) void` | Releases shared atlas and renderer resources. |
| `prepareFrame` | `fn (*SharedUiResources, dpi_scale: f32, allow_dpi_shrink: bool) void` | Updates DPI scale and resets font atlas if needed before rendering surfaces. |
| `setThemeMode` / `toggleThemeMode` | `fn (*SharedUiResources, mode: ThemeMode) void` / `fn (*SharedUiResources) ThemeMode` | Updates shared theme and R8 glyph gamma across all bound surfaces. |
| `setAccentColor` | `fn (*SharedUiResources, rgb: u32) void` | Applies a custom accent RGB (`0x00RRGGBB`, or `0` for default) to the shared theme. |
| `setLocale` / `locale` | `fn (*SharedUiResources, locale_tag: []const u8) bool` / `fn (*const SharedUiResources) []const u8` | Sets shared BCP-47 font locale and invalidates the shared glyph atlas. |

### `ziui.wayland_multi.MultiSurfaceHost` (Linux)

Wayland multi-surface 2D host (`src/platform/wayland_multi.zig`, no-op/error stubs on non-Linux targets), backed by native **Vulkan 2D** (`-Dvulkan=true`, default) or shared-`EGLContext` **GLES3/EGL** (`-Dvulkan=false`):

- **Lifecycle & Surfaces**: `init()`, `deinit()`, `createWindow(title, w, h, transparent)`, `createShellSurface(w, h, transparent)`, `createBackdropSurface(w, h)`, `commitBackdropSurface(id)`, `createShmSurface(w, h)`, `commitShmSolid(id, w, h, xrgb8888)`, `commitShmXrgb(id, w, h, buf_w, buf_h, xrgb_pixels)`, `setShmViewport(id, logical_w, logical_h)`, `resizeSurface(id, w, h)`, `destroySurface(id)`, `setInputRegion(id, ?Rect)`, `setCursorShape(shape)`.
- **Event Loop, Input & Rendering**: `poll(timeout_ms)`, `pollWithFd(timeout_ms, extra_fd, out_ready)`, `pollWithFds(timeout_ms, extra_fds, out_ready)`, `nextEvent()`, `canDraw(id)`, `needsRedraw(id)`, `requestRedraw(id)`, `surfaceSize(id)`, `currentModifiers()`, `keyboardSurfaceId()`, `pollSurfaceIme(id, ctx)`, `syncSurfaceIme(id, ctx)`, `renderSurface(id, ctx, clear_color)`, `renderSurfaceWithOpacity(id, ctx, clear_color, opacity)`, `monotonicSeconds()`.

### `Renderer2D` SDF & Texture Primitives

Low-level drawing helpers on `ctx.renderer2dPtr()` (`src/renderer2d.zig`):

| Method | Signature | Description |
|---|---|---|
| `pushRoundedRect` | `fn (*Renderer2D, x, y, w, h, radius: f32, fill_rgba: u32, border_w: f32, border_rgba: u32) void` | Pushes an instanced analytic SDF rounded rectangle with optional anti-aliased inner border. |
| `pushRoundedRectEx` | `fn (*Renderer2D, x, y, w, h: f32, radii: [4]f32, fill_rgba: u32, border_w: f32, border_rgba: u32, softness: f32) void` | Per-corner SDF rounded rect (`radii` order: `top_left, top_right, bottom_right, bottom_left`) with optional feathering. |
| `pushSoftShadow` | `fn (*Renderer2D, x, y, w, h, radius, blur: f32, rgba: u32) void` | Pushes a soft analytic drop shadow behind a rounded rectangle. |
| `pushImageRegion` | `fn (*Renderer2D, x, y, w, h, uv_x0, uv_y0, uv_x1, uv_y1: f32, view: sg.View, sampler: sg.Sampler) void` | Draws a sub-rectangle UV region of an `RGBA8` texture view (e.g. sprite/icon atlas). `.image_box` nodes in `UiNode` also expose `img_u0`/`img_v0`/`img_u1`/`img_v1` (default `0..1`) and render through `pushImageRegion`. |
