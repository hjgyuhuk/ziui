const std = @import("std");

pub fn clampToUtf8Boundary(slice: []const u8, pos: usize) usize {
    var i = @min(pos, slice.len);
    while (i > 0 and i < slice.len and (slice[i] & 0xC0) == 0x80) : (i -= 1) {}
    return i;
}

pub const NodeIdx = u32;
pub const null_node: NodeIdx = std.math.maxInt(NodeIdx);
pub const max_nodes: usize = 512;
pub const max_tree_capacity: usize = 65536;
pub const max_parent_depth: usize = 32;
pub const max_label_bytes: usize = 64;
pub const max_value_bytes: usize = 256;
pub const scrollbar_gutter: f32 = 10.0; // 4px thumb + 2px right margin + 4px content gap

pub const Rect = struct {
    x: f32 = 0.0,
    y: f32 = 0.0,
    w: f32 = 0.0,
    h: f32 = 0.0,

    pub fn containsPoint(self: Rect, px: f32, py: f32) bool {
        return px >= self.x and px <= self.x + self.w and
            py >= self.y and py <= self.y + self.h;
    }

    pub fn inset(self: Rect, pad: f32) Rect {
        return .{
            .x = self.x + pad,
            .y = self.y + pad,
            .w = @max(0.0, self.w - pad * 2.0),
            .h = @max(0.0, self.h - pad * 2.0),
        };
    }

    pub fn intersect(a: Rect, b: Rect) Rect {
        const x0 = @max(a.x, b.x);
        const y0 = @max(a.y, b.y);
        const x1 = @min(a.x + a.w, b.x + b.w);
        const y1 = @min(a.y + a.h, b.y + b.h);
        return .{
            .x = x0,
            .y = y0,
            .w = @max(0.0, x1 - x0),
            .h = @max(0.0, y1 - y0),
        };
    }

    pub fn isEmpty(self: Rect) bool {
        return self.w <= 0.0 or self.h <= 0.0;
    }
};

pub const Axis = enum {
    vertical,
    horizontal,
};

pub const SizeSpec = union(enum) {
    pixels: f32,
    grow: f32,
    fit,
};

pub const WidgetKind = enum {
    container,
    splitter,
    label,
    separator,
    metric_row,
    button,
    toggle,
    checkbox,
    radio,
    tab_item,
    collapsible,
    select_box,
    slider,
    progress_bar,
    text_input,
    badge,
    image_box,
    selectable_row,
    wrapped_text,
    tree_node,
    table_header_cell,
    menu_bar_item,
    spinner,
    banner,
    nav_item,
    hamburger,
};

pub const Tone = enum {
    neutral,
    accent,
    success,
    warning,
    danger,
};

pub const NavIcon = enum(u8) {
    none,
    cube,
    grid,
    list,
};

pub const TextStyle = enum {
    title,
    body,
    caption,
    mono,

    pub fn lineHeight(self: TextStyle) f32 {
        return switch (self) {
            .title => 22.0,
            .body => 18.0,
            .caption => 15.0,
            .mono => 18.0,
        };
    }
};

pub const FontWeight = enum(u8) {
    regular = 0,
    medium = 1,
    semibold = 2,
    bold = 3,
};

pub const Signal = struct {
    hovered: bool = false,
    pressed: bool = false,
    released: bool = false,
    clicked: bool = false,
    dragging: bool = false,
};

pub const NodeSpec = struct {
    kind: WidgetKind = .container,
    axis: Axis = .vertical,
    size_x: SizeSpec = .{ .grow = 1.0 },
    size_y: SizeSpec = .{ .pixels = 0.0 },
    padding: f32 = 0.0,
    gap: f32 = 0.0,
    draw_bg: bool = false,
    draw_surface_bg: bool = false,
    draw_border: bool = false,
    borderless: bool = false,
    draw_right_border: bool = false,
    clip_scroll: bool = false,
    text_style: TextStyle = .body,
    font_weight: ?FontWeight = null,
    muted_text: bool = false,
    ellipsis: bool = false,
    selected: bool = false,
    checked: bool = false,
    focused: bool = false,
    disabled: bool = false,
    has_children: bool = false,
    indent_px: f32 = 0.0,
    sort_dir: i8 = 0, // -1 = desc, 0 = none, 1 = asc
    compact_input: bool = false,
    show_clear_btn: bool = false,
    clear_hovered: bool = false,
    has_dropdown: bool = false,
    nav_icon: NavIcon = .none,
    tone: Tone = .neutral,
    fraction: f32 = 0.0,
    offset_x: f32 = 0.0,
    radius: f32 = 0.0,
};

pub const UiNode = struct {
    // Pool & identity
    alive: bool = false,
    key: u64 = 0,
    last_touched_frame: u64 = 0,
    first_touched_frame: u64 = 0,

    // Rebuilt every frame (pure u32 indices, zero allocations)
    parent: NodeIdx = null_node,
    first_child: NodeIdx = null_node,
    last_child: NodeIdx = null_node,
    next_sibling: NodeIdx = null_node,

    // Layout & rendering spec for current frame
    spec: NodeSpec = .{},

    // Retained across frames
    rect: Rect = .{},
    measured_w: f32 = 0.0,
    measured_h: f32 = 0.0,
    hover_t: f32 = 0.0,
    active_t: f32 = 0.0,
    cursor_pos: u16 = 0,
    sel_anchor: u16 = 0,
    scroll_x: f32 = 0.0,
    /// Shared per-node scalar: scroll offset for scrollable containers, drag anchor for horizontal splitters,
    /// and 0..1 micro-motion state (`toggle` / `focus`) for leaf controls (`toggle`, `checkbox`, `radio`, `text_input`, `select_box`).
    scroll_y: f32 = 0.0,
    content_h: f32 = 0.0,
    cached_caret_w: f32 = 0.0,
    cached_sel_start_w: f32 = 0.0,
    cached_sel_end_w: f32 = 0.0,
    cached_preedit_w: f32 = 0.0,
    img_view_id: u32 = 0,
    img_sampler_id: u32 = 0,
    img_u0: f32 = 0.0,
    img_v0: f32 = 0.0,
    img_u1: f32 = 1.0,
    img_v1: f32 = 1.0,

    // Retained text measurement cache
    text_hash: u64 = 0,
    cached_text_w: f32 = 0.0,
    text_len: u8 = 0,
    text_buf: [max_label_bytes]u8 = undefined,

    value_hash: u64 = 0,
    cached_value_w: f32 = 0.0,
    value_len: u16 = 0,
    value_buf: [max_value_bytes]u8 = undefined,

    placeholder_len: u8 = 0,
    placeholder_buf: [max_label_bytes]u8 = undefined,

    pub fn textSlice(self: *const UiNode) []const u8 {
        return self.text_buf[0..self.text_len];
    }

    pub fn valueSlice(self: *const UiNode) []const u8 {
        return self.value_buf[0..self.value_len];
    }

    pub fn placeholderSlice(self: *const UiNode) []const u8 {
        return self.placeholder_buf[0..self.placeholder_len];
    }

    pub fn hasLayoutFromPrevFrame(self: *const UiNode, current_frame: u64) bool {
        return self.first_touched_frame < current_frame;
    }

    pub fn hasVerticalScrollbar(self: *const UiNode) bool {
        if (!self.spec.clip_scroll or self.spec.axis != .vertical) return false;
        const inner_h = @max(0.0, self.rect.h - self.spec.padding * 2.0);
        return self.content_h > inner_h + 1.0 and inner_h > 16.0;
    }
};

pub const FrameStats = struct {
    active_nodes: u32 = 0,
    pool_high_water: u32 = 0,
    free_list_len: u32 = 0,
    pruned_last_frame: u32 = 0,
    text_cache_hits: u32 = 0,
    text_cache_misses: u32 = 0,

    pub fn textCacheHitRate(self: FrameStats) f32 {
        const total = self.text_cache_hits + self.text_cache_misses;
        if (total == 0) return 100.0;
        return (@as(f32, @floatFromInt(self.text_cache_hits)) / @as(f32, @floatFromInt(total))) * 100.0;
    }
};

/// Open-addressed hash table with backward-shift deletion (no tombstones, zero degradation).
const KeyTable = struct {
    keys: []u64 = &.{},
    vals: []NodeIdx = &.{},
    occupied: []bool = &.{},
    count: usize = 0,
    allocator: ?std.mem.Allocator = null,

    fn initCapacity(allocator: std.mem.Allocator, min_entries: usize) !KeyTable {
        if (min_entries > max_tree_capacity) return error.CapacityTooLarge;
        const cap = try std.math.ceilPowerOfTwo(usize, @max(@as(usize, 16), min_entries * 2));
        const keys = try allocator.alloc(u64, cap);
        errdefer allocator.free(keys);
        const vals = try allocator.alloc(NodeIdx, cap);
        errdefer allocator.free(vals);
        const occupied = try allocator.alloc(bool, cap);
        @memset(keys, 0);
        @memset(vals, null_node);
        @memset(occupied, false);
        return .{
            .keys = keys,
            .vals = vals,
            .occupied = occupied,
            .count = 0,
            .allocator = allocator,
        };
    }

    fn deinit(self: *KeyTable) void {
        if (self.allocator) |alloc| {
            if (self.keys.len > 0) alloc.free(self.keys);
            if (self.vals.len > 0) alloc.free(self.vals);
            if (self.occupied.len > 0) alloc.free(self.occupied);
        }
        self.* = .{};
    }

    fn get(self: *const KeyTable, key: u64) ?NodeIdx {
        const cap = self.keys.len;
        if (cap == 0) return null;
        const mask = cap - 1;
        var idx: usize = @intCast(key & mask);
        var probes: usize = 0;
        while (probes < cap) : (probes += 1) {
            if (!self.occupied[idx]) return null;
            if (self.keys[idx] == key) return self.vals[idx];
            idx = (idx + 1) & mask;
        }
        return null;
    }

    fn put(self: *KeyTable, key: u64, val: NodeIdx) bool {
        const cap = self.keys.len;
        if (cap == 0) return false;
        const mask = cap - 1;
        var idx: usize = @intCast(key & mask);
        var probes: usize = 0;
        while (probes < cap) : (probes += 1) {
            if (!self.occupied[idx]) {
                self.keys[idx] = key;
                self.vals[idx] = val;
                self.occupied[idx] = true;
                self.count += 1;
                return true;
            }
            if (self.keys[idx] == key) {
                self.vals[idx] = val;
                return true;
            }
            idx = (idx + 1) & mask;
        }
        return false;
    }

    fn remove(self: *KeyTable, key: u64) void {
        const cap = self.keys.len;
        if (cap == 0) return;
        const mask = cap - 1;
        var idx: usize = @intCast(key & mask);
        var probes: usize = 0;
        while (probes < cap) : (probes += 1) {
            if (!self.occupied[idx]) return;
            if (self.keys[idx] == key) {
                // Backward-shift subsequent displaced entries to fill the hole
                var hole = idx;
                var scan = (hole + 1) & mask;
                while (self.occupied[scan]) {
                    const home: usize = @intCast(self.keys[scan] & mask);
                    const dist_scan = (scan -% home) & mask;
                    const dist_hole = (scan -% hole) & mask;
                    if (dist_scan >= dist_hole) {
                        self.keys[hole] = self.keys[scan];
                        self.vals[hole] = self.vals[scan];
                        hole = scan;
                    }
                    scan = (scan + 1) & mask;
                    if (scan == idx) break;
                }
                self.occupied[hole] = false;
                self.vals[hole] = null_node;
                self.count -= 1;
                return;
            }
            idx = (idx + 1) & mask;
        }
    }
};

pub const UiTree = struct {
    nodes: []UiNode = &.{},
    used_count: u32 = 0,
    free_list: []NodeIdx = &.{},
    free_len: u32 = 0,
    key_map: KeyTable = .{},
    allocator: ?std.mem.Allocator = null,

    frame_idx: u64 = 0,
    text_cache_epoch: u32 = 1,
    root_idx: NodeIdx = null_node,
    modal_root_idx: NodeIdx = null_node,
    last_acquired: NodeIdx = null_node,
    parent_stack: [max_parent_depth]NodeIdx = @splat(null_node),
    parent_depth: usize = 0,
    disabled_depth: u16 = 0,

    stats: FrameStats = .{},
    prev_stats: FrameStats = .{},

    /// Allocates a UiTree sized for `cap` persistent nodes (e.g. 32 for titlebars, 128 for taskbars, 512 for full apps).
    pub fn initCapacity(allocator: std.mem.Allocator, cap: usize) !UiTree {
        if (cap > max_tree_capacity) return error.CapacityTooLarge;
        const node_cap = @max(@as(usize, 8), cap);
        const nodes = try allocator.alloc(UiNode, node_cap);
        errdefer allocator.free(nodes);
        const free_list = try allocator.alloc(NodeIdx, node_cap);
        errdefer allocator.free(free_list);
        const key_map = try KeyTable.initCapacity(allocator, node_cap);
        @memset(nodes, UiNode{});
        @memset(free_list, null_node);
        return .{
            .nodes = nodes,
            .free_list = free_list,
            .key_map = key_map,
            .allocator = allocator,
        };
    }

    pub fn deinit(self: *UiTree) void {
        self.key_map.deinit();
        if (self.allocator) |alloc| {
            if (self.nodes.len > 0) alloc.free(self.nodes);
            if (self.free_list.len > 0) alloc.free(self.free_list);
        }
        self.* = .{};
    }

    pub fn capacity(self: *const UiTree) usize {
        return self.nodes.len;
    }

    fn ensureInitialized(self: *UiTree) bool {
        if (self.nodes.len > 0) return true;
        const initialized = UiTree.initCapacity(std.heap.c_allocator, max_nodes) catch return false;
        self.nodes = initialized.nodes;
        self.free_list = initialized.free_list;
        self.key_map = initialized.key_map;
        self.allocator = initialized.allocator;
        return true;
    }

    pub fn invalidateTextCache(self: *UiTree) void {
        self.text_cache_epoch +%= 1;
    }

    pub fn beginFrame(self: *UiTree, root_rect: Rect) void {
        if (!self.ensureInitialized()) return;
        self.frame_idx += 1;
        self.parent_depth = 0;
        self.disabled_depth = 0;
        self.modal_root_idx = null_node;
        self.last_acquired = null_node;
        self.stats.text_cache_hits = 0;
        self.stats.text_cache_misses = 0;

        self.root_idx = self.acquireNodeWithKey(hashBytes(0xCBF29CE484222325, "__root__"), .{
            .kind = .container,
            .axis = .horizontal,
            .size_x = .{ .pixels = root_rect.w },
            .size_y = .{ .pixels = root_rect.h },
        }, false);

        if (self.root_idx != null_node) {
            self.nodes[self.root_idx].rect = root_rect;
            self.pushParent(self.root_idx);
        }
    }

    /// Acquires a detached root container for a modal dialog rendered above the main UI tree.
    pub fn beginModalRoot(self: *UiTree, id: []const u8, modal_rect: Rect, spec: NodeSpec) NodeIdx {
        const key = hashBytes(0x9E3779B97F4A7C15, id);
        const idx = self.acquireNodeWithKey(key, spec, false);
        if (idx != null_node) {
            self.nodes[idx].rect = modal_rect;
            self.modal_root_idx = idx;
            self.last_acquired = idx;
            self.pushParent(idx);
        }
        return idx;
    }

    pub fn currentParent(self: *const UiTree) NodeIdx {
        if (self.parent_depth == 0) return null_node;
        return self.parent_stack[self.parent_depth - 1];
    }

    pub fn pushParent(self: *UiTree, idx: NodeIdx) void {
        if (idx == null_node or self.parent_depth >= max_parent_depth) return;
        self.parent_stack[self.parent_depth] = idx;
        self.parent_depth += 1;
    }

    pub fn popParent(self: *UiTree) void {
        if (self.parent_depth > 1) {
            self.parent_depth -= 1;
            self.last_acquired = self.parent_stack[self.parent_depth];
        }
    }

    /// Acquires (or creates) a persistent node keyed by `parent.key + keyPart(label_with_salt)`.
    /// Only rewires u32 topology indices; preserves cross-frame state (`rect`, `hover_t`, `text_hash`).
    pub fn acquireNode(self: *UiTree, label_with_salt: []const u8, spec: NodeSpec) NodeIdx {
        const parent_idx = self.currentParent();
        const parent_key: u64 = if (parent_idx != null_node) self.nodes[parent_idx].key else 0xCBF29CE484222325;
        const key = hashBytes(parent_key, keyPart(label_with_salt));
        var final_spec = spec;
        if (self.disabled_depth > 0) {
            final_spec.disabled = true;
        }
        const idx = self.acquireNodeWithKey(key, final_spec, true);
        self.last_acquired = idx;
        return idx;
    }

    fn acquireNodeWithKey(self: *UiTree, key: u64, spec: NodeSpec, attach_to_parent: bool) NodeIdx {
        const idx = if (self.key_map.get(key)) |existing| blk: {
            // Prevent same-frame duplicate-key cycle in sibling linked list
            if (self.nodes[existing].last_touched_frame == self.frame_idx) {
                std.debug.assert(false);
                return null_node;
            }
            break :blk existing;
        } else blk: {
            const slot = self.allocSlot() orelse return null_node;
            if (!self.key_map.put(key, slot)) {
                self.free_list[self.free_len] = slot;
                self.free_len += 1;
                return null_node;
            }
            self.nodes[slot] = .{
                .alive = true,
                .key = key,
                .first_touched_frame = self.frame_idx,
                .last_touched_frame = self.frame_idx,
            };
            break :blk slot;
        };

        var node = &self.nodes[idx];
        node.last_touched_frame = self.frame_idx;
        node.spec = spec;
        node.parent = null_node;
        node.first_child = null_node;
        node.last_child = null_node;
        node.next_sibling = null_node;

        if (attach_to_parent) {
            const parent_idx = self.currentParent();
            if (parent_idx != null_node) {
                node.parent = parent_idx;
                var parent = &self.nodes[parent_idx];
                if (parent.first_child == null_node) {
                    parent.first_child = idx;
                    parent.last_child = idx;
                } else {
                    self.nodes[parent.last_child].next_sibling = idx;
                    parent.last_child = idx;
                }
            }
        }

        return idx;
    }

    fn allocSlot(self: *UiTree) ?NodeIdx {
        if (self.free_len > 0) {
            self.free_len -= 1;
            return self.free_list[self.free_len];
        }
        if (self.used_count < self.nodes.len) {
            const idx = self.used_count;
            self.used_count += 1;
            return idx;
        }
        return null;
    }

    /// Updates cached primary text & width only when content hash, style, weight, or DPI epoch changes.
    pub fn syncTextCache(
        self: *UiTree,
        idx: NodeIdx,
        text: []const u8,
        style: TextStyle,
        measure_ctx: anytype,
        comptime measure_fn: fn (@TypeOf(measure_ctx), TextStyle, []const u8) f32,
    ) void {
        if (idx == null_node) return;
        var node = &self.nodes[idx];
        const copy_len = clampToUtf8Boundary(text, max_label_bytes);
        const h = hashTextWithStyleAndWeight(text, style, node.spec.font_weight, self.text_cache_epoch);
        if (node.text_hash == h and node.text_len == copy_len) {
            self.stats.text_cache_hits += 1;
            return;
        }

        self.stats.text_cache_misses += 1;
        @memcpy(node.text_buf[0..copy_len], text[0..copy_len]);
        node.text_len = @intCast(copy_len);
        node.text_hash = h;
        node.cached_text_w = measure_fn(measure_ctx, style, node.textSlice());
    }

    /// Updates cached primary text & width using an explicit font weight.
    pub fn syncTextCacheWeighted(
        self: *UiTree,
        idx: NodeIdx,
        text: []const u8,
        style: TextStyle,
        weight: ?FontWeight,
        measure_ctx: anytype,
        comptime measure_fn: fn (@TypeOf(measure_ctx), TextStyle, ?FontWeight, []const u8) f32,
    ) void {
        if (idx == null_node) return;
        var node = &self.nodes[idx];
        const copy_len = clampToUtf8Boundary(text, max_label_bytes);
        const h = hashTextWithStyleAndWeight(text, style, weight, self.text_cache_epoch);
        if (node.text_hash == h and node.text_len == copy_len) {
            self.stats.text_cache_hits += 1;
            return;
        }

        self.stats.text_cache_misses += 1;
        @memcpy(node.text_buf[0..copy_len], text[0..copy_len]);
        node.text_len = @intCast(copy_len);
        node.text_hash = h;
        node.cached_text_w = measure_fn(measure_ctx, style, weight, node.textSlice());
    }

    /// Updates cached secondary value text & width (used by metric rows and sliders).
    pub fn syncValueCache(
        self: *UiTree,
        idx: NodeIdx,
        value_text: []const u8,
        style: TextStyle,
        measure_ctx: anytype,
        comptime measure_fn: fn (@TypeOf(measure_ctx), TextStyle, []const u8) f32,
    ) void {
        if (idx == null_node) return;
        var node = &self.nodes[idx];
        const copy_len = clampToUtf8Boundary(value_text, max_value_bytes);
        const h = hashTextWithStyle(value_text, style, self.text_cache_epoch);
        if (node.value_hash == h and node.value_len == copy_len) {
            self.stats.text_cache_hits += 1;
            return;
        }

        self.stats.text_cache_misses += 1;
        @memcpy(node.value_buf[0..copy_len], value_text[0..copy_len]);
        node.value_len = @intCast(copy_len);
        node.value_hash = h;
        node.cached_value_w = measure_fn(measure_ctx, style, node.valueSlice());
    }

    fn noopWrappedHeight(_: void, text_style: TextStyle, _: ?FontWeight, _: []const u8, _: f32) f32 {
        return text_style.lineHeight();
    }

    /// Computes screen-space Rects using two-pass O(N) layout (Constraints Down, Sizes Up -> Place).
    pub fn layoutTree(self: *UiTree) void {
        self.layoutTreeWithMeasure({}, noopWrappedHeight);
    }

    /// Two-pass O(N) layout with a comptime text-wrap height callback (keeps `ui_tree` free of GPU/font imports).
    pub fn layoutTreeWithMeasure(
        self: *UiTree,
        measure_ctx: anytype,
        comptime measure_wrapped_h_fn: fn (@TypeOf(measure_ctx), TextStyle, ?FontWeight, []const u8, f32) f32,
    ) void {
        if (self.root_idx != null_node) {
            const root_w = self.nodes[self.root_idx].rect.w;
            self.measureSubtree(self.root_idx, root_w, measure_ctx, measure_wrapped_h_fn);
            self.placeSubtree(self.root_idx);
        }
        if (self.modal_root_idx != null_node) {
            const modal_w = self.nodes[self.modal_root_idx].rect.w;
            self.measureSubtree(self.modal_root_idx, modal_w, measure_ctx, measure_wrapped_h_fn);
            self.placeSubtree(self.modal_root_idx);
        }
    }

    /// Pass 1 (Constraints Down, Sizes Up): propagates known width constraints downward
    /// and bubbles `.fit` intrinsic sizes upward in strict O(N).
    fn measureSubtree(
        self: *UiTree,
        idx: NodeIdx,
        avail_w: f32,
        measure_ctx: anytype,
        comptime measure_wrapped_h_fn: fn (@TypeOf(measure_ctx), TextStyle, ?FontWeight, []const u8, f32) f32,
    ) void {
        var node = &self.nodes[idx];
        const constrained_w = switch (node.spec.size_x) {
            .pixels => |px| px,
            .grow, .fit => avail_w,
        };

        if (node.first_child == null_node) {
            const intrinsic_w: f32 = switch (node.spec.kind) {
                .badge => node.cached_text_w + 16.0,
                .button => node.cached_text_w + @max(node.spec.padding * 2.0, 16.0) + (if (node.spec.has_dropdown) @as(f32, 14.0) else 0.0),
                .label => node.cached_text_w + node.spec.padding * 2.0,
                .menu_bar_item => node.cached_text_w + 18.0,
                else => 0.0,
            };
            const intrinsic_h: f32 = switch (node.spec.kind) {
                .wrapped_text => measure_wrapped_h_fn(
                    measure_ctx,
                    node.spec.text_style,
                    node.spec.font_weight,
                    node.valueSlice(),
                    @max(16.0, constrained_w),
                ),
                .banner => blk: {
                    const right_pad: f32 = if (node.spec.show_clear_btn) 32.0 else 10.0;
                    const text_w = @max(16.0, constrained_w - 12.0 - right_pad);
                    const wrapped_h = measure_wrapped_h_fn(
                        measure_ctx,
                        node.spec.text_style,
                        node.spec.font_weight,
                        node.valueSlice(),
                        text_w,
                    );
                    break :blk @max(32.0, wrapped_h + 16.0);
                },
                else => 0.0,
            };
            node.measured_w = switch (node.spec.size_x) {
                .pixels => |px| px,
                .fit => intrinsic_w,
                .grow => 0.0,
            };
            node.measured_h = switch (node.spec.size_y) {
                .pixels => |px| px,
                .fit => intrinsic_h,
                .grow => 0.0,
            };
            return;
        }

        const axis = node.spec.axis;
        const gap = node.spec.gap;
        const pad2 = node.spec.padding * 2.0;
        const gutter: f32 = if (node.hasVerticalScrollbar()) scrollbar_gutter else 0.0;
        const inner_w = @max(0.0, constrained_w - pad2 - gutter);

        var child_count: u32 = 0;
        var sum_w: f32 = 0.0;
        var sum_h: f32 = 0.0;
        var max_w: f32 = 0.0;
        var max_h: f32 = 0.0;

        if (axis == .vertical) {
            var c = node.first_child;
            while (c != null_node) : (c = self.nodes[c].next_sibling) {
                child_count += 1;
                self.measureSubtree(c, inner_w, measure_ctx, measure_wrapped_h_fn);
                const ch = &self.nodes[c];
                sum_w += ch.measured_w;
                sum_h += ch.measured_h;
                max_w = @max(max_w, ch.measured_w);
                max_h = @max(max_h, ch.measured_h);
            }
        } else {
            // Horizontal container: measure non-.grow children first so .grow columns get exact remaining width (still O(N), 1 recursion per child)
            var fixed_w: f32 = 0.0;
            var total_grow: f32 = 0.0;
            var c = node.first_child;
            while (c != null_node) : (c = self.nodes[c].next_sibling) {
                child_count += 1;
                switch (self.nodes[c].spec.size_x) {
                    .grow => |w| total_grow += @max(0.0, w),
                    .pixels, .fit => {
                        self.measureSubtree(c, inner_w, measure_ctx, measure_wrapped_h_fn);
                        const ch = &self.nodes[c];
                        fixed_w += ch.measured_w;
                        sum_w += ch.measured_w;
                        sum_h += ch.measured_h;
                        max_w = @max(max_w, ch.measured_w);
                        max_h = @max(max_h, ch.measured_h);
                    },
                }
            }
            const horiz_gap = if (child_count > 1) gap * @as(f32, @floatFromInt(child_count - 1)) else 0.0;
            const remain_w = @max(0.0, inner_w - fixed_w - horiz_gap);
            c = node.first_child;
            while (c != null_node) : (c = self.nodes[c].next_sibling) {
                if (self.nodes[c].spec.size_x == .grow) {
                    const weight = @max(0.0, self.nodes[c].spec.size_x.grow);
                    const col_w = if (total_grow > 0.0) remain_w * (weight / total_grow) else 0.0;
                    self.measureSubtree(c, col_w, measure_ctx, measure_wrapped_h_fn);
                    const ch = &self.nodes[c];
                    sum_w += ch.measured_w;
                    sum_h += ch.measured_h;
                    max_w = @max(max_w, ch.measured_w);
                    max_h = @max(max_h, ch.measured_h);
                }
            }
        }

        const total_gap = if (child_count > 1) gap * @as(f32, @floatFromInt(child_count - 1)) else 0.0;
        const fit_w = (if (axis == .horizontal) sum_w + total_gap else max_w) + pad2;
        const fit_h = (if (axis == .vertical) sum_h + total_gap else max_h) + pad2;

        node = &self.nodes[idx];
        node.measured_w = switch (node.spec.size_x) {
            .pixels => |px| px,
            .fit => fit_w,
            .grow => 0.0,
        };
        node.measured_h = switch (node.spec.size_y) {
            .pixels => |px| px,
            .fit => fit_h,
            .grow => 0.0,
        };
    }

    /// Pass 2 (Place): distributes remaining space to `.grow` children and assigns final screen Rects.
    fn placeSubtree(self: *UiTree, parent_idx: NodeIdx) void {
        const parent = &self.nodes[parent_idx];
        const inner = parent.rect.inset(parent.spec.padding);
        const axis = parent.spec.axis;
        const gap = parent.spec.gap;

        var child_count: u32 = 0;
        var fixed_main: f32 = 0.0;
        var total_grow: f32 = 0.0;

        var c = parent.first_child;
        while (c != null_node) : (c = self.nodes[c].next_sibling) {
            child_count += 1;
            const ch = &self.nodes[c];
            const size_main = if (axis == .vertical) ch.spec.size_y else ch.spec.size_x;
            switch (size_main) {
                .pixels => |px| fixed_main += px,
                .fit => fixed_main += if (axis == .vertical) ch.measured_h else ch.measured_w,
                .grow => |w| total_grow += @max(0.0, w),
            }
        }

        if (child_count == 0) return;

        const total_gap = gap * @as(f32, @floatFromInt(child_count - 1));
        const avail_main = if (axis == .vertical) inner.h else inner.w;
        const remain_main = @max(0.0, avail_main - fixed_main - total_gap);

        if (parent.spec.clip_scroll and axis == .vertical) {
            const total_content_h = fixed_main + total_gap;
            parent.content_h = total_content_h;
            const max_scroll = @max(0.0, total_content_h - inner.h);
            parent.scroll_y = std.math.clamp(parent.scroll_y, 0.0, max_scroll);
        }

        const content_w = if (parent.hasVerticalScrollbar())
            @max(0.0, inner.w - scrollbar_gutter)
        else
            inner.w;

        var cursor = if (axis == .vertical)
            (if (parent.spec.clip_scroll) inner.y - parent.scroll_y else inner.y)
        else
            inner.x;
        c = parent.first_child;
        while (c != null_node) : (c = self.nodes[c].next_sibling) {
            var child = &self.nodes[c];

            const w = switch (child.spec.size_x) {
                .pixels => |px| px,
                .fit => child.measured_w,
                .grow => |weight| if (axis == .horizontal)
                    (if (total_grow > 0.0) remain_main * (weight / total_grow) else 0.0)
                else
                    content_w,
            };
            const h = switch (child.spec.size_y) {
                .pixels => |px| px,
                .fit => child.measured_h,
                .grow => |weight| if (axis == .vertical)
                    (if (total_grow > 0.0) remain_main * (weight / total_grow) else 0.0)
                else
                    inner.h,
            };

            child.rect = if (axis == .vertical)
                .{ .x = inner.x, .y = cursor, .w = w, .h = h }
            else
                .{ .x = cursor, .y = inner.y, .w = w, .h = h };

            cursor += (if (axis == .vertical) h else w) + gap;

            if (child.first_child != null_node) {
                self.placeSubtree(c);
            }
        }
    }

    /// Automatically prunes any node not touched during the current frame back into free_list.
    pub fn pruneStaleNodes(self: *UiTree) void {
        var active: u32 = 0;
        var pruned: u32 = 0;

        for (0..self.used_count) |i| {
            const idx: NodeIdx = @intCast(i);
            if (!self.nodes[idx].alive) continue;

            if (self.nodes[idx].last_touched_frame < self.frame_idx) {
                self.key_map.remove(self.nodes[idx].key);
                self.nodes[idx] = .{};
                self.free_list[self.free_len] = idx;
                self.free_len += 1;
                pruned += 1;
            } else {
                active += 1;
            }
        }

        self.stats.active_nodes = active;
        self.stats.pool_high_water = self.used_count;
        self.stats.free_list_len = self.free_len;
        self.stats.pruned_last_frame = pruned;
        self.prev_stats = self.stats;
    }
};

/// Splits `"Display Text##unique_salt"` into visible display slice (`"Display Text"`).
pub fn visibleLabel(label_with_salt: []const u8) []const u8 {
    if (std.mem.find(u8, label_with_salt, "##")) |sep| {
        return label_with_salt[0..sep];
    }
    return label_with_salt;
}

/// Extracts the stable key portion from `"Display Text##stable_id"`.
/// When `"##"` is present with a non-empty suffix, only the suffix is hashed so changing
/// localized display text preserves node identity, focus, hover, scroll, and fold state.
pub fn keyPart(label_with_salt: []const u8) []const u8 {
    if (std.mem.find(u8, label_with_salt, "##")) |sep| {
        const suffix = label_with_salt[sep + 2 ..];
        if (suffix.len > 0) return suffix;
    }
    return label_with_salt;
}

pub fn hashBytes(seed: u64, bytes: []const u8) u64 {
    var h: u64 = seed;
    for (bytes) |b| {
        h ^= b;
        h *%= 0x100000001B3;
    }
    h ^= 0xFF;
    h *%= 0x100000001B3;
    return h;
}

fn hashTextWithStyle(text: []const u8, style: TextStyle, epoch: u32) u64 {
    return hashTextWithStyleAndWeight(text, style, null, epoch);
}

fn hashTextWithStyleAndWeight(text: []const u8, style: TextStyle, weight: ?FontWeight, epoch: u32) u64 {
    const w_bits: u64 = if (weight) |w| (@as(u64, @intFromEnum(w)) + 1) else 0;
    const seed: u64 = 0x9E3779B97F4A7C15 ^ (@as(u64, epoch) << 8) ^ (@as(u64, @backingInt(style)) << 3) ^ w_bits;
    return hashBytes(seed, text);
}

fn dummyMeasure(_: void, _: TextStyle, text: []const u8) f32 {
    return @as(f32, @floatFromInt(text.len)) * 8.0;
}

test "UiTree reuses persistent nodes across frames and preserves state" {
    var tree: UiTree = .{};
    defer tree.deinit();
    const root_rect = Rect{ .x = 0, .y = 0, .w = 300, .h = 600 };

    tree.beginFrame(root_rect);
    const btn_f1 = tree.acquireNode("Apply", .{ .kind = .button, .size_y = .{ .pixels = 28 } });
    tree.nodes[btn_f1].hover_t = 0.75;
    tree.layoutTree();
    tree.pruneStaleNodes();

    tree.beginFrame(root_rect);
    const btn_f2 = tree.acquireNode("Apply", .{ .kind = .button, .size_y = .{ .pixels = 28 } });
    try std.testing.expectEqual(btn_f1, btn_f2);
    try std.testing.expectApproxEqAbs(@as(f32, 0.75), tree.nodes[btn_f2].hover_t, 1e-6);
    try std.testing.expect(tree.nodes[btn_f2].hasLayoutFromPrevFrame(tree.frame_idx));
    tree.layoutTree();
    tree.pruneStaleNodes();
}

test "UiTree prunes untouched branch nodes into free_list and recycles slots" {
    var tree: UiTree = .{};
    defer tree.deinit();
    const root_rect = Rect{ .x = 0, .y = 0, .w = 300, .h = 600 };

    tree.beginFrame(root_rect);
    const cond_idx = tree.acquireNode("ConditionalBtn", .{ .kind = .button, .size_y = .{ .pixels = 28 } });
    tree.layoutTree();
    tree.pruneStaleNodes();
    try std.testing.expectEqual(@as(u32, 2), tree.stats.active_nodes);

    tree.beginFrame(root_rect);
    tree.layoutTree();
    tree.pruneStaleNodes();
    try std.testing.expectEqual(@as(u32, 1), tree.stats.active_nodes);
    try std.testing.expectEqual(@as(u32, 1), tree.stats.pruned_last_frame);
    try std.testing.expectEqual(@as(u32, 1), tree.stats.free_list_len);

    tree.beginFrame(root_rect);
    const reused_idx = tree.acquireNode("NewBtn", .{ .kind = .button, .size_y = .{ .pixels = 28 } });
    try std.testing.expectEqual(cond_idx, reused_idx);
    tree.layoutTree();
    tree.pruneStaleNodes();
    try std.testing.expectEqual(@as(u32, 0), tree.stats.free_list_len);
}

test "KeyTable backward-shift deletion handles heavy churn without tombstones" {
    var kt = try KeyTable.initCapacity(std.testing.allocator, 512);
    defer kt.deinit();
    // Insert colliding keys (same low 10 bits) and delete middle entries repeatedly
    for (0..2000) |round| {
        const base: u64 = @intCast(round * 1024);
        try std.testing.expect(kt.put(base + 7, 1));
        try std.testing.expect(kt.put(base + 1024 + 7, 2));
        try std.testing.expect(kt.put(base + 2048 + 7, 3));
        kt.remove(base + 7);
        try std.testing.expectEqual(@as(?NodeIdx, null), kt.get(base + 7));
        try std.testing.expectEqual(@as(?NodeIdx, 2), kt.get(base + 1024 + 7));
        try std.testing.expectEqual(@as(?NodeIdx, 3), kt.get(base + 2048 + 7));
        kt.remove(base + 1024 + 7);
        kt.remove(base + 2048 + 7);
    }
    try std.testing.expectEqual(@as(usize, 0), kt.count);
}

test "UiTree text cache skips re-measuring unchanged text and invalidates on epoch bump" {
    var tree: UiTree = .{};
    defer tree.deinit();
    const root_rect = Rect{ .x = 0, .y = 0, .w = 300, .h = 600 };

    tree.beginFrame(root_rect);
    const lbl = tree.acquireNode("title", .{ .kind = .label, .size_y = .{ .pixels = 20 } });
    tree.syncTextCache(lbl, "Hello", .body, {}, dummyMeasure);
    try std.testing.expectEqual(@as(u32, 1), tree.stats.text_cache_misses);
    tree.pruneStaleNodes();

    tree.beginFrame(root_rect);
    const lbl2 = tree.acquireNode("title", .{ .kind = .label, .size_y = .{ .pixels = 20 } });
    tree.syncTextCache(lbl2, "Hello", .body, {}, dummyMeasure);
    try std.testing.expectEqual(@as(u32, 0), tree.stats.text_cache_misses);
    try std.testing.expectEqual(@as(u32, 1), tree.stats.text_cache_hits);
    tree.pruneStaleNodes();

    // DPI change invalidates cache epoch
    tree.invalidateTextCache();
    tree.beginFrame(root_rect);
    const lbl3 = tree.acquireNode("title", .{ .kind = .label, .size_y = .{ .pixels = 20 } });
    tree.syncTextCache(lbl3, "Hello", .body, {}, dummyMeasure);
    try std.testing.expectEqual(@as(u32, 1), tree.stats.text_cache_misses);
    tree.pruneStaleNodes();
}

test "visibleLabel strips ## salt suffix" {
    try std.testing.expectEqualStrings("Reset", visibleLabel("Reset##btn_1"));
    try std.testing.expectEqualStrings("Plain", visibleLabel("Plain"));
    try std.testing.expectEqualStrings("btn_1", keyPart("Reset##btn_1"));
    try std.testing.expectEqualStrings("btn_1", keyPart("重置##btn_1"));
    try std.testing.expectEqualStrings("Plain", keyPart("Plain"));
}

test "UiTree preserves node state across display label localization when ##id stays stable" {
    var tree: UiTree = .{};
    defer tree.deinit();
    tree.beginFrame(.{ .x = 0, .y = 0, .w = 400, .h = 300 });
    const idx_en = tree.acquireNode("Save##btn_save", .{ .kind = .button, .size_y = .{ .pixels = 28 } });
    tree.nodes[idx_en].hover_t = 0.75;
    tree.nodes[idx_en].cursor_pos = 4;
    tree.pruneStaleNodes();

    tree.beginFrame(.{ .x = 0, .y = 0, .w = 400, .h = 300 });
    const idx_zh = tree.acquireNode("保存##btn_save", .{ .kind = .button, .size_y = .{ .pixels = 28 } });
    try std.testing.expectEqual(idx_en, idx_zh);
    try std.testing.expectApproxEqAbs(@as(f32, 0.75), tree.nodes[idx_zh].hover_t, 1e-6);
    try std.testing.expectEqual(@as(u16, 4), tree.nodes[idx_zh].cursor_pos);
}

fn dummyWrappedMeasure(_: void, _: TextStyle, _: ?FontWeight, text: []const u8, max_w: f32) f32 {
    const chars_per_line = @max(@as(f32, 1.0), @floor(max_w / 10.0));
    const lines = @ceil(@as(f32, @floatFromInt(text.len)) / chars_per_line);
    return @max(@as(f32, 1.0), lines) * 18.0;
}

test "Two-pass layout resolves .fit card height, .fit badge width, and wrapped text on frame 1" {
    var tree: UiTree = .{};
    defer tree.deinit();
    tree.beginFrame(.{ .x = 0, .y = 0, .w = 240, .h = 600 });

    const col = tree.acquireNode("sidebar", .{
        .kind = .container,
        .axis = .vertical,
        .size_x = .{ .pixels = 220 },
        .size_y = .{ .grow = 1.0 },
        .padding = 10,
        .gap = 8,
    });
    tree.pushParent(col);

    // Card with .fit height containing 1 fixed row (20px) + 1 wrapped text (width = 220 - 20 - 20 = 180px -> 18 chars/line)
    const card = tree.acquireNode("card", .{
        .kind = .container,
        .axis = .vertical,
        .size_x = .{ .grow = 1.0 },
        .size_y = .fit,
        .padding = 10,
        .gap = 6,
    });
    tree.pushParent(card);

    const badge = tree.acquireNode("b1", .{
        .kind = .badge,
        .size_x = .fit,
        .size_y = .{ .pixels = 20 },
    });
    tree.syncTextCache(badge, "Ready", .caption, {}, dummyMeasure); // 5 * 8 = 40 -> +16 = 56

    const wt = tree.acquireNode("wt", .{
        .kind = .wrapped_text,
        .size_x = .{ .grow = 1.0 },
        .size_y = .fit,
        .text_style = .body,
    });
    const sample = "123456789012345678901234567890123456"; // 36 chars @ 180px (18/line) => 2 lines => 36px
    @memcpy(tree.nodes[wt].value_buf[0..sample.len], sample);
    tree.nodes[wt].value_len = @intCast(sample.len);

    tree.popParent(); // card
    tree.popParent(); // sidebar

    tree.layoutTreeWithMeasure({}, dummyWrappedMeasure);

    try std.testing.expectApproxEqAbs(@as(f32, 56.0), tree.nodes[badge].rect.w, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 36.0), tree.nodes[wt].rect.h, 1e-4);
    // card height = padding(20) + badge(20) + gap(6) + wt(36) = 82px
    try std.testing.expectApproxEqAbs(@as(f32, 82.0), tree.nodes[card].rect.h, 1e-4);
}

test "Horizontal container splits avail_w across .pixels and .grow columns in Pass 1" {
    var tree: UiTree = .{};
    defer tree.deinit();
    tree.beginFrame(.{ .x = 0, .y = 0, .w = 300, .h = 200 });

    const row = tree.acquireNode("row", .{
        .kind = .container,
        .axis = .horizontal,
        .size_x = .{ .pixels = 300 },
        .size_y = .fit,
        .gap = 10,
    });
    tree.pushParent(row);

    _ = tree.acquireNode("fixed_col", .{
        .kind = .container,
        .size_x = .{ .pixels = 190 },
        .size_y = .{ .pixels = 20 },
    });
    // Remaining width for grow_col = 300 - 190 - 10 = 100px -> 10 chars/line -> 30 chars = 3 lines = 54px
    const wt = tree.acquireNode("grow_wt", .{
        .kind = .wrapped_text,
        .size_x = .{ .grow = 1.0 },
        .size_y = .fit,
        .text_style = .body,
    });
    const sample = "123456789012345678901234567890";
    @memcpy(tree.nodes[wt].value_buf[0..sample.len], sample);
    tree.nodes[wt].value_len = @intCast(sample.len);

    tree.popParent();
    tree.layoutTreeWithMeasure({}, dummyWrappedMeasure);

    try std.testing.expectApproxEqAbs(@as(f32, 100.0), tree.nodes[wt].rect.w, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 54.0), tree.nodes[wt].rect.h, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 54.0), tree.nodes[row].rect.h, 1e-4);
}

test "UiTree.initCapacity allocates tailored small pool and enforces capacity bound" {
    var tree = try UiTree.initCapacity(std.testing.allocator, 32);
    defer tree.deinit();
    try std.testing.expectEqual(@as(usize, 32), tree.capacity());
    try std.testing.expectEqual(@as(usize, 64), tree.key_map.keys.len);

    tree.beginFrame(.{ .x = 0, .y = 0, .w = 320, .h = 28 });
    var buf: [16]u8 = undefined;
    for (0..31) |i| {
        const key = std.mem.print(&buf, "n{d}", .{i}) catch unreachable;
        const idx = tree.acquireNode(key, .{ .kind = .button, .size_x = .{ .pixels = 10 }, .size_y = .{ .pixels = 20 } });
        try std.testing.expect(idx != null_node);
    }
    // 32nd node (plus root = 33rd) exceeds 32-node capacity and cleanly returns null_node
    try std.testing.expectEqual(null_node, tree.acquireNode("overflow", .{ .kind = .button }));
    tree.pruneStaleNodes();
    try std.testing.expectEqual(@as(u32, 32), tree.stats.active_nodes);
}
