/// Pure 2D motion protocol (Client <-> Protocol <-> Compositor).
/// Zero allocations, zero UI-tree/renderer/platform dependencies.

/// Continuous micro-interaction roles (converging toward 0..1 target each frame).
pub const MicroRole = enum {
    hover, // Button / list row / menu item hover
    press, // Button / slider / splitter press
    focus, // Text input / select focus
    scroll_thumb, // Scrollbar thumb highlight & widening
    toggle, // Toggle / checkbox / radio binary transition
};

/// Discrete transient roles (2D enter/exit or staggered entrance with explicit start).
pub const MotionRole = enum {
    toast, // Bottom-right toast notification
    popup, // Select dropdown / context menu / menu bar popup
    modal, // Modal dialog & backdrop
    tooltip, // Hover tooltip
    panel, // Sidebar / collapsible / banner / tab content
    list_item, // Staggered list / nav item entrance
};

pub const Phase = enum {
    enter,
    exit,
};

/// Semantic motion query submitted by Client -> Protocol.
pub const PoseRequest = struct {
    role: MotionRole,
    phase: Phase = .enter,
    elapsed: f32 = 0.0, // Seconds elapsed in current phase
    duration: f32 = 0.0, // 0 uses backend defaultDuration(role, phase)
    index: u32 = 0, // Stagger item index (used by list_item)
    size_w: f32 = 0.0, // Target logical width (for proportional offsets)
    size_h: f32 = 0.0, // Target logical height
};

/// Unified 2D affine + opacity output returned by Compositor -> Client.
pub const Pose2D = struct {
    dx: f32 = 0.0,
    dy: f32 = 0.0,
    scale_x: f32 = 1.0,
    scale_y: f32 = 1.0,
    alpha: f32 = 1.0,
    done: bool = true, // When false, Client marks has_active_anim = true
};

/// Zero-allocation VTable handle (idiomatic Zig, akin to std.mem.Allocator).
pub const MotionEngine = struct {
    ptr: ?*anyopaque = null,
    vtable: *const VTable,

    pub const VTable = struct {
        /// Steps a continuous micro-interaction value toward `target`; convergence snap is owned by Client.
        approach: *const fn (ptr: ?*anyopaque, role: MicroRole, cur: f32, target: f32, dt: f32) f32,
        /// Evaluates a discrete 2D enter/exit pose.
        evalPose: *const fn (ptr: ?*anyopaque, req: PoseRequest) Pose2D,
        /// Queries the backend's default duration (seconds) for a role & phase.
        defaultDuration: *const fn (ptr: ?*anyopaque, role: MotionRole, phase: Phase) f32,
    };

    pub inline fn approach(self: MotionEngine, role: MicroRole, cur: f32, target: f32, dt: f32) f32 {
        return self.vtable.approach(self.ptr, role, cur, target, dt);
    }

    pub inline fn evalPose(self: MotionEngine, req: PoseRequest) Pose2D {
        return self.vtable.evalPose(self.ptr, req);
    }

    pub inline fn defaultDuration(self: MotionEngine, role: MotionRole, phase: Phase) f32 {
        return self.vtable.defaultDuration(self.ptr, role, phase);
    }
};
