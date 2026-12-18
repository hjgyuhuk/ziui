pub const protocol = @import("protocol.zig");
pub const basic_impl = @import("basic.zig");
pub const wp_impl = @import("wp.zig");

pub const MicroRole = protocol.MicroRole;
pub const MotionRole = protocol.MotionRole;
pub const Phase = protocol.Phase;
pub const PoseRequest = protocol.PoseRequest;
pub const Pose2D = protocol.Pose2D;
pub const MotionEngine = protocol.MotionEngine;

pub const BasicConfig = basic_impl.BasicConfig;
pub const basic = basic_impl.basic;
pub const none = basic_impl.none;

pub const WpConfig = wp_impl.WpConfig;
pub const wp = wp_impl.wp;

test {
    _ = protocol;
    _ = basic_impl;
    _ = wp_impl;
}
