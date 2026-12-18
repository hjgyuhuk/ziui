const std = @import("std");
const protocol = @import("protocol.zig");

const MicroRole = protocol.MicroRole;
const MotionRole = protocol.MotionRole;
const Phase = protocol.Phase;
const PoseRequest = protocol.PoseRequest;
const Pose2D = protocol.Pose2D;
const MotionEngine = protocol.MotionEngine;

/// Configurable Windows Phone / Metro 2D motion backend.
/// Pure 2D asymmetric curves (fast exponential entrance, snappy accelerating exit), zero overshoot.
pub const WpConfig = struct {
    speed_scale: f32 = 1.0,
    distance_scale: f32 = 1.0,
    stagger_step: f32 = 0.018,
    max_stagger_index: u32 = 12,

    pub fn engine(self: *const WpConfig) MotionEngine {
        return .{
            .ptr = @ptrCast(@constCast(self)),
            .vtable = &wp_vtable,
        };
    }
};

const default_cfg: WpConfig = .{};

fn configFromPtr(ptr: ?*anyopaque) WpConfig {
    if (ptr) |p| {
        const cfg: *const WpConfig = @ptrCast(@alignCast(p));
        return cfg.*;
    }
    return default_cfg;
}

fn evalCubic(a: f32, b: f32, c: f32, u: f32) f32 {
    return ((a * u + b) * u + c) * u;
}

fn evalCubicDeriv(a: f32, b: f32, c: f32, u: f32) f32 {
    return (3.0 * a * u + 2.0 * b) * u + c;
}

/// Evaluates a monotonic cubic-bezier(x1, y1, x2, y2) at normalized time `t` in [0, 1].
/// Uses 4 Newton-Raphson iterations with bracketed bisection fallback (< 1e-5 error, zero overshoot).
pub fn cubicBezierY(x1: f32, y1: f32, x2: f32, y2: f32, t: f32) f32 {
    if (t <= 0.0) return 0.0;
    if (t >= 1.0) return 1.0;

    const cx = 3.0 * x1;
    const bx = 3.0 * (x2 - x1) - cx;
    const ax = 1.0 - cx - bx;

    const cy = 3.0 * y1;
    const by = 3.0 * (y2 - y1) - cy;
    const ay = 1.0 - cy - by;

    var lo: f32 = 0.0;
    var hi: f32 = 1.0;
    var u: f32 = t;

    for (0..4) |_| {
        const x = evalCubic(ax, bx, cx, u) - t;
        if (@abs(x) < 1e-5) break;
        if (x < 0.0) {
            lo = u;
        } else {
            hi = u;
        }
        const dx = evalCubicDeriv(ax, bx, cx, u);
        if (@abs(dx) > 1e-6) {
            const next = u - x / dx;
            u = if (next > lo and next < hi) next else (lo + hi) * 0.5;
        } else {
            u = (lo + hi) * 0.5;
        }
    }

    // Refine with up to 6 bisection steps if residual is still above 1e-5 near steep regions
    var x_rem = evalCubic(ax, bx, cx, u) - t;
    if (@abs(x_rem) >= 1e-5) {
        for (0..6) |_| {
            if (x_rem < 0.0) lo = u else hi = u;
            u = (lo + hi) * 0.5;
            x_rem = evalCubic(ax, bx, cx, u) - t;
            if (@abs(x_rem) < 1e-5) break;
        }
    }

    return std.math.clamp(evalCubic(ay, by, cy, u), 0.0, 1.0);
}

/// Strong initial velocity + magnetic long-tail deceleration.
pub fn wpEaseOut(t: f32) f32 {
    return cubicBezierY(0.10, 0.90, 0.20, 1.00, t);
}

/// High exponential decay (reaches 80%+ almost immediately).
pub fn wpExpoOut(t: f32) f32 {
    return cubicBezierY(0.05, 0.92, 0.15, 1.00, t);
}

/// Snappy accelerating exit without lingering.
pub fn wpEaseIn(t: f32) f32 {
    return cubicBezierY(0.70, 0.00, 0.90, 0.15, t);
}

fn wpDefaultDurationRaw(role: MotionRole, phase: Phase) f32 {
    return switch (role) {
        .toast => switch (phase) {
            .enter => 0.26,
            .exit => 0.18,
        },
        .popup => switch (phase) {
            .enter => 0.18,
            .exit => 0.0,
        },
        .modal => switch (phase) {
            .enter => 0.26,
            .exit => 0.0,
        },
        .tooltip => switch (phase) {
            .enter => 0.14,
            .exit => 0.0,
        },
        .panel => switch (phase) {
            .enter => 0.28,
            .exit => 0.19,
        },
        .list_item => switch (phase) {
            .enter => 0.30,
            .exit => 0.18,
        },
    };
}

fn wpDefaultDuration(ptr: ?*anyopaque, role: MotionRole, phase: Phase) f32 {
    const raw = wpDefaultDurationRaw(role, phase);
    if (raw <= 0.0) return 0.0;
    const speed = std.math.clamp(configFromPtr(ptr).speed_scale, 0.05, 20.0);
    return raw / speed;
}

fn wpApproach(ptr: ?*anyopaque, role: MicroRole, cur: f32, target: f32, dt: f32) f32 {
    if (dt <= 0.0) return cur;
    const entering = target > cur;
    const base_rate: f32 = switch (role) {
        .press => if (entering) 38.0 else 18.0,
        .hover => if (entering) 26.0 else 16.0,
        .focus => if (entering) 28.0 else 18.0,
        .toggle => if (entering) 26.0 else 24.0,
        .scroll_thumb => if (entering) 24.0 else 12.0,
    };
    const speed = std.math.clamp(configFromPtr(ptr).speed_scale, 0.05, 20.0);
    const rate = 1.0 - @exp(-base_rate * speed * dt);
    return cur + (target - cur) * rate;
}

fn panelEnterDistance(size_w: f32, dist_scale: f32) f32 {
    const base = if (size_w > 0.0) std.math.clamp(size_w * 0.08, 14.0, 36.0) else 24.0;
    return base * dist_scale;
}

fn wpEvalPose(ptr: ?*anyopaque, req: PoseRequest) Pose2D {
    const cfg = configFromPtr(ptr);
    const speed = std.math.clamp(cfg.speed_scale, 0.05, 20.0);
    const dist = std.math.clamp(cfg.distance_scale, 0.0, 4.0);
    const dur = if (req.duration > 0.0) req.duration else wpDefaultDuration(ptr, req.role, req.phase);
    if (dur <= 0.0) {
        return .{
            .alpha = if (req.phase == .exit) 0.0 else 1.0,
            .done = true,
        };
    }

    const delay: f32 = if (req.role == .list_item and req.phase == .enter) blk: {
        const clamped_idx = @min(req.index, cfg.max_stagger_index);
        const step = @max(0.0, cfg.stagger_step);
        break :blk (@as(f32, @floatFromInt(clamped_idx)) * step) / speed;
    } else 0.0;

    const eff_elapsed = req.elapsed - delay;
    if (eff_elapsed <= 0.0) {
        if (req.phase == .exit) {
            return .{ .alpha = 1.0, .done = false };
        }
        return switch (req.role) {
            .toast => .{ .dx = 24.0 * dist, .alpha = 0.0, .done = false },
            .popup => .{ .dy = -6.0 * dist, .scale_y = 0.92, .alpha = 0.0, .done = false },
            .modal => .{ .dy = 18.0 * dist, .alpha = 0.0, .done = false },
            .tooltip => .{ .dy = 6.0 * dist, .alpha = 0.0, .done = false },
            .panel => .{ .dx = panelEnterDistance(req.size_w, dist), .alpha = 0.0, .done = false },
            .list_item => .{ .dx = 22.0 * dist, .alpha = 0.0, .done = false },
        };
    }

    const raw_t = std.math.clamp(eff_elapsed / dur, 0.0, 1.0);
    const done = raw_t >= 1.0;

    if (req.phase == .exit) {
        const k = wpEaseIn(raw_t);
        return switch (req.role) {
            .toast => .{ .dx = 16.0 * dist * k, .alpha = 1.0 - k, .done = done },
            .panel => .{ .dx = -18.0 * dist * k, .alpha = 1.0 - k, .done = done },
            .list_item => .{ .dx = -14.0 * dist * k, .alpha = 1.0 - k, .done = done },
            else => .{ .alpha = 1.0 - k, .done = done },
        };
    }

    return switch (req.role) {
        .toast => blk: {
            const k = wpExpoOut(raw_t);
            break :blk .{ .dx = 24.0 * dist * (1.0 - k), .alpha = k, .done = done };
        },
        .popup => blk: {
            const k = wpExpoOut(raw_t);
            break :blk .{
                .dy = -6.0 * dist * (1.0 - k),
                .scale_y = 0.92 + 0.08 * k,
                .alpha = k,
                .done = done,
            };
        },
        .modal => blk: {
            const k = wpEaseOut(raw_t);
            break :blk .{ .dy = 18.0 * dist * (1.0 - k), .alpha = k, .done = done };
        },
        .tooltip => blk: {
            const k = wpEaseOut(raw_t);
            break :blk .{ .dy = 6.0 * dist * (1.0 - k), .alpha = k, .done = done };
        },
        .panel => blk: {
            const k = wpEaseOut(raw_t);
            break :blk .{ .dx = panelEnterDistance(req.size_w, dist) * (1.0 - k), .alpha = k, .done = done };
        },
        .list_item => blk: {
            const k = wpExpoOut(raw_t);
            break :blk .{ .dx = 22.0 * dist * (1.0 - k), .alpha = k, .done = done };
        },
    };
}

const wp_vtable: MotionEngine.VTable = .{
    .approach = wpApproach,
    .evalPose = wpEvalPose,
    .defaultDuration = wpDefaultDuration,
};

/// Default Windows Phone / Metro 2D motion backend.
pub const wp: MotionEngine = .{
    .ptr = null,
    .vtable = &wp_vtable,
};

test "WP cubic bezier curves are monotonic, bounded in [0, 1], and asymmetric" {
    try std.testing.expectEqual(@as(f32, 0.0), wpEaseOut(0.0));
    try std.testing.expectEqual(@as(f32, 1.0), wpEaseOut(1.0));
    try std.testing.expectEqual(@as(f32, 0.0), wpExpoOut(0.0));
    try std.testing.expectEqual(@as(f32, 1.0), wpExpoOut(1.0));
    try std.testing.expectEqual(@as(f32, 0.0), wpEaseIn(0.0));
    try std.testing.expectEqual(@as(f32, 1.0), wpEaseIn(1.0));

    // Strong initial velocity on wpExpoOut / wpEaseOut vs slow start on wpEaseIn
    try std.testing.expect(wpExpoOut(0.25) > 0.78);
    try std.testing.expect(wpEaseOut(0.25) > 0.65);
    try std.testing.expect(wpEaseIn(0.25) < 0.10);

    var prev: f32 = 0.0;
    for (1..20) |i| {
        const t = @as(f32, @floatFromInt(i)) / 20.0;
        const y = wpExpoOut(t);
        try std.testing.expect(y >= prev and y <= 1.0);
        prev = y;
    }
}

test "motion.wp uses asymmetric micro-interaction rates and capped stagger" {
    const dt: f32 = 0.016;
    const press_in = wp.approach(.press, 0.0, 1.0, dt);
    const press_out_delta = 1.0 - wp.approach(.press, 1.0, 0.0, dt);
    try std.testing.expect(press_in > press_out_delta * 1.5);

    // Popup starts scaled vertically at 0.92 and converges to 1.0
    const p0 = wp.evalPose(.{ .role = .popup, .phase = .enter, .elapsed = 0.0 });
    try std.testing.expect(!p0.done);
    try std.testing.expectApproxEqAbs(@as(f32, 0.92), p0.scale_y, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, -6.0), p0.dy, 1e-5);

    const p1 = wp.evalPose(.{ .role = .popup, .phase = .enter, .elapsed = 0.25 });
    try std.testing.expect(p1.done);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), p1.scale_y, 1e-5);

    // Stagger caps at max_stagger_index (12)
    const s12 = wp.evalPose(.{ .role = .list_item, .phase = .enter, .elapsed = 0.25, .index = 12 });
    const s99 = wp.evalPose(.{ .role = .list_item, .phase = .enter, .elapsed = 0.25, .index = 99 });
    try std.testing.expectApproxEqAbs(s12.alpha, s99.alpha, 1e-5);
    try std.testing.expectApproxEqAbs(s12.dx, s99.dx, 1e-5);

    // WpConfig distance_scale & speed_scale
    const compact_cfg = WpConfig{ .speed_scale = 0.5, .distance_scale = 0.5 };
    const compact = compact_cfg.engine();
    try std.testing.expectApproxEqAbs(@as(f32, 0.52), compact.defaultDuration(.toast, .enter), 1e-5);
    const t0 = compact.evalPose(.{ .role = .toast, .phase = .enter, .elapsed = 0.0 });
    try std.testing.expectApproxEqAbs(@as(f32, 12.0), t0.dx, 1e-5);
}
