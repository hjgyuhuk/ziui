const std = @import("std");
const protocol = @import("protocol.zig");

const MicroRole = protocol.MicroRole;
const MotionRole = protocol.MotionRole;
const Phase = protocol.Phase;
const PoseRequest = protocol.PoseRequest;
const Pose2D = protocol.Pose2D;
const MotionEngine = protocol.MotionEngine;

/// Optional configuration bound via `MotionEngine.ptr` for speed scaling / slow-mo debugging.
pub const BasicConfig = struct {
    speed_scale: f32 = 1.0,

    pub fn engine(self: *const BasicConfig) MotionEngine {
        return .{
            .ptr = @ptrCast(@constCast(self)),
            .vtable = &basic_vtable,
        };
    }
};

fn speedScaleFromPtr(ptr: ?*anyopaque) f32 {
    if (ptr) |p| {
        const cfg: *const BasicConfig = @ptrCast(@alignCast(p));
        return std.math.clamp(cfg.speed_scale, 0.05, 20.0);
    }
    return 1.0;
}

fn easeOutQuad(t: f32) f32 {
    const u = 1.0 - t;
    return 1.0 - u * u;
}

fn easeInQuad(t: f32) f32 {
    return t * t;
}

fn basicDefaultDurationRaw(role: MotionRole, phase: Phase) f32 {
    return switch (role) {
        .toast => switch (phase) {
            .enter => 0.18,
            .exit => 0.30,
        },
        .popup => switch (phase) {
            .enter => 0.12,
            .exit => 0.0,
        },
        .modal => switch (phase) {
            .enter => 0.16,
            .exit => 0.0,
        },
        .tooltip => switch (phase) {
            .enter => 0.10,
            .exit => 0.0,
        },
        .panel, .list_item => switch (phase) {
            .enter => 0.20,
            .exit => 0.14,
        },
    };
}

fn basicDefaultDuration(ptr: ?*anyopaque, role: MotionRole, phase: Phase) f32 {
    const raw = basicDefaultDurationRaw(role, phase);
    if (raw <= 0.0) return 0.0;
    return raw / speedScaleFromPtr(ptr);
}

fn basicApproach(ptr: ?*anyopaque, role: MicroRole, cur: f32, target: f32, dt: f32) f32 {
    if (dt <= 0.0) return cur;
    const base_rate: f32 = switch (role) {
        .hover => 18.0,
        .press => 22.0,
        .focus => 20.0,
        .scroll_thumb => 18.0,
        .toggle => 20.0,
    };
    const rate = 1.0 - @exp(-base_rate * speedScaleFromPtr(ptr) * dt);
    return cur + (target - cur) * rate;
}

fn basicEvalPose(ptr: ?*anyopaque, req: PoseRequest) Pose2D {
    const dur = if (req.duration > 0.0) req.duration else basicDefaultDuration(ptr, req.role, req.phase);
    if (dur <= 0.0) {
        return .{
            .alpha = if (req.phase == .exit) 0.0 else 1.0,
            .done = true,
        };
    }

    const delay: f32 = if (req.role == .list_item and req.phase == .enter)
        (@as(f32, @floatFromInt(req.index)) * 0.015) / speedScaleFromPtr(ptr)
    else
        0.0;

    const eff_elapsed = req.elapsed - delay;
    if (eff_elapsed <= 0.0) {
        if (req.phase == .exit) {
            return .{ .alpha = 1.0, .done = false };
        }
        return switch (req.role) {
            .toast => .{ .dy = 6.0, .alpha = 0.0, .done = false },
            .popup => .{ .dy = -4.0, .alpha = 0.0, .done = false },
            .modal => .{ .dy = 8.0, .alpha = 0.0, .done = false },
            .tooltip => .{ .dy = 3.0, .alpha = 0.0, .done = false },
            .panel => .{ .dx = 10.0, .alpha = 0.0, .done = false },
            .list_item => .{ .dx = 12.0, .alpha = 0.0, .done = false },
        };
    }

    const raw_t = std.math.clamp(eff_elapsed / dur, 0.0, 1.0);
    const done = raw_t >= 1.0;

    if (req.phase == .exit) {
        const k = easeInQuad(raw_t);
        return .{
            .alpha = 1.0 - k,
            .done = done,
        };
    }

    const k = easeOutQuad(raw_t);
    const inv = 1.0 - k;
    return switch (req.role) {
        .toast => .{ .dy = 6.0 * inv, .alpha = k, .done = done },
        .popup => .{ .dy = -4.0 * inv, .alpha = k, .done = done },
        .modal => .{ .dy = 8.0 * inv, .alpha = k, .done = done },
        .tooltip => .{ .dy = 3.0 * inv, .alpha = k, .done = done },
        .panel => .{ .dx = 10.0 * inv, .alpha = k, .done = done },
        .list_item => .{ .dx = 12.0 * inv, .alpha = k, .done = done },
    };
}

const basic_vtable: MotionEngine.VTable = .{
    .approach = basicApproach,
    .evalPose = basicEvalPose,
    .defaultDuration = basicDefaultDuration,
};

/// Default restrained desktop motion backend.
pub const basic: MotionEngine = .{
    .ptr = null,
    .vtable = &basic_vtable,
};

fn noneApproach(_: ?*anyopaque, _: MicroRole, _: f32, target: f32, _: f32) f32 {
    return target;
}

fn noneEvalPose(_: ?*anyopaque, req: PoseRequest) Pose2D {
    return .{
        .alpha = if (req.phase == .exit) 0.0 else 1.0,
        .done = true,
    };
}

fn noneDefaultDuration(_: ?*anyopaque, _: MotionRole, _: Phase) f32 {
    return 0.0;
}

const none_vtable: MotionEngine.VTable = .{
    .approach = noneApproach,
    .evalPose = noneEvalPose,
    .defaultDuration = noneDefaultDuration,
};

/// Reduced-motion / zero-animation backend (instant snap, identity poses).
pub const none: MotionEngine = .{
    .ptr = null,
    .vtable = &none_vtable,
};

test "motion.none snaps immediately and returns identity poses" {
    try std.testing.expectEqual(@as(f32, 1.0), none.approach(.hover, 0.0, 1.0, 0.016));
    try std.testing.expectEqual(@as(f32, 0.0), none.defaultDuration(.toast, .enter));
    const p = none.evalPose(.{ .role = .modal, .phase = .enter, .elapsed = 0.05 });
    try std.testing.expect(p.done);
    try std.testing.expectEqual(@as(f32, 0.0), p.dx);
    try std.testing.expectEqual(@as(f32, 0.0), p.dy);
    try std.testing.expectEqual(@as(f32, 1.0), p.alpha);

    const p_exit = none.evalPose(.{ .role = .panel, .phase = .exit, .elapsed = 0.0 });
    try std.testing.expect(p_exit.done);
    try std.testing.expectEqual(@as(f32, 0.0), p_exit.alpha);
}

test "motion.basic evaluates enter/exit poses and respects BasicConfig speed_scale" {
    const start_p = basic.evalPose(.{ .role = .popup, .phase = .enter, .elapsed = 0.0 });
    try std.testing.expect(!start_p.done);
    try std.testing.expectApproxEqAbs(@as(f32, -4.0), start_p.dy, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), start_p.alpha, 1e-5);

    const end_p = basic.evalPose(.{ .role = .popup, .phase = .enter, .elapsed = 0.20 });
    try std.testing.expect(end_p.done);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), end_p.dy, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), end_p.alpha, 1e-5);

    const stagger_0 = basic.evalPose(.{ .role = .list_item, .phase = .enter, .elapsed = 0.02, .index = 0 });
    const stagger_2 = basic.evalPose(.{ .role = .list_item, .phase = .enter, .elapsed = 0.02, .index = 2 });
    try std.testing.expect(stagger_0.alpha > 0.0);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), stagger_2.alpha, 1e-5);

    const half_speed = BasicConfig{ .speed_scale = 0.5 };
    const slow = half_speed.engine();
    try std.testing.expectApproxEqAbs(@as(f32, 0.24), slow.defaultDuration(.popup, .enter), 1e-5);
}
