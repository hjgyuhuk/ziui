const std = @import("std");

fn attachPlatformFontBackend(b: *std.Build, mod: *std.Build.Module, target: std.Build.ResolvedTarget, use_vulkan: bool) void {
    mod.link_libc = true;
    switch (target.result.os.tag) {
        .macos => {
            mod.addCSourceFile(.{
                .file = b.path("src/font_backend/coretext_atlas.c"),
                .flags = &.{"-std=c11"},
            });
            mod.addCSourceFile(.{
                .file = b.path("src/platform/macos.m"),
                .flags = &.{"-fobjc-arc"},
            });
            mod.linkFramework("AppKit", .{});
            mod.linkFramework("QuartzCore", .{});
            mod.linkFramework("CoreFoundation", .{});
            mod.linkFramework("CoreGraphics", .{});
            mod.linkFramework("CoreText", .{});
        },
        .linux => {
            mod.addCSourceFile(.{
                .file = b.path("src/font_backend/freetype_atlas.c"),
                .flags = &.{"-std=c11"},
            });
            mod.addCSourceFile(.{
                .file = b.path("src/platform/wayland/wayland_protocols.c"),
                .flags = &.{"-std=c11"},
            });
            mod.addCSourceFile(.{
                .file = b.path("src/platform/wayland/wayland_backend.c"),
                .flags = &.{"-std=c11"},
            });
            if (use_vulkan) {
                mod.addCSourceFile(.{
                    .file = b.path("src/platform/wayland/vk_renderer.c"),
                    .flags = &.{"-std=c11"},
                });
                mod.addCSourceFile(.{
                    .file = b.path("src/platform/wayland/multi_surface.c"),
                    .flags = &.{ "-std=c11", "-DZIUI_USE_VULKAN=1" },
                });
                mod.linkSystemLibrary("vulkan", .{});
            } else {
                mod.addCSourceFile(.{
                    .file = b.path("src/platform/wayland/gles3_renderer.c"),
                    .flags = &.{"-std=c11"},
                });
                mod.addCSourceFile(.{
                    .file = b.path("src/platform/wayland/multi_surface.c"),
                    .flags = &.{"-std=c11"},
                });
            }
            mod.linkSystemLibrary("freetype", .{});
            mod.linkSystemLibrary("fontconfig", .{});
            mod.linkSystemLibrary("wayland-client", .{});
            mod.linkSystemLibrary("wayland-egl", .{});
            mod.linkSystemLibrary("EGL", .{});
            mod.linkSystemLibrary("GLESv2", .{});
            mod.linkSystemLibrary("xkbcommon", .{});
        },
        .windows => {
            // DirectWrite backend is currently a stub in src/font_backend/windows.zig.
        },
        else => {},
    }
}

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const use_vulkan = b.option(bool, "vulkan", "Use Vulkan 2D backend for Linux Wayland multi-surface (default: true)") orelse true;

    const build_opts = b.addOptions();
    build_opts.addOption(bool, "use_vulkan", use_vulkan);

    const dep_sokol = if (target.result.os.tag == .linux)
        b.dependency("sokol", .{
            .target = target,
            .optimize = optimize,
            .x11 = false,
            .wayland = true,
            .egl = true,
        })
    else
        b.dependency("sokol", .{
            .target = target,
            .optimize = optimize,
        });

    // Public library module consumed by downstream Zig projects via:
    //   const dep_ziui = b.dependency("ziui", .{ .target = target, .optimize = optimize });
    //   exe.root_module.addImport("ziui", dep_ziui.module("ziui"));
    const ziui_mod = b.addModule("ziui", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "sokol", .module = dep_sokol.module("sokol") },
        },
    });
    ziui_mod.addOptions("build_options", build_opts);
    attachPlatformFontBackend(b, ziui_mod, target, use_vulkan);

    // Demo executable consuming the `ziui` module
    const demo_exe = b.addExecutable(.{
        .name = "ziui_demo",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/demo.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "ziui", .module = ziui_mod },
            },
        }),
    });
    if (target.result.os.tag == .linux) demo_exe.linker_allow_shlib_undefined = true;
    b.installArtifact(demo_exe);

    const run_cmd = b.addRunArtifact(demo_exe);
    run_cmd.step.dependOn(b.getInstallStep());
    run_cmd.addPassthruArgs();

    const run_step = b.step("run", "Run the ziui example demo");
    run_step.dependOn(&run_cmd.step);

    // Linux Wayland multi-surface + transparent GLES3/EGL showcase
    if (target.result.os.tag == .linux) {
        const multi_exe = b.addExecutable(.{
            .name = "ziui_multi_surface",
            .root_module = b.createModule(.{
                .root_source_file = b.path("examples/multi_surface.zig"),
                .target = target,
                .optimize = optimize,
                .imports = &.{
                    .{ .name = "ziui", .module = ziui_mod },
                },
            }),
        });
        multi_exe.linker_allow_shlib_undefined = true;
        b.installArtifact(multi_exe);

        const run_multi_cmd = b.addRunArtifact(multi_exe);
        run_multi_cmd.step.dependOn(b.getInstallStep());
        const run_multi_step = b.step("run-multi", "Run the Linux Wayland multi-surface demo");
        run_multi_step.dependOn(&run_multi_cmd.step);
    }

    // Image viewer example consuming `ziui` + lazy `zigimg`
    if (b.lazyDependency("zigimg", .{
        .target = target,
        .optimize = optimize,
    })) |dep_zigimg| {
        const viewer_exe = b.addExecutable(.{
            .name = "ziui_image_viewer",
            .root_module = b.createModule(.{
                .root_source_file = b.path("examples/image_viewer.zig"),
                .target = target,
                .optimize = optimize,
                .imports = &.{
                    .{ .name = "ziui", .module = ziui_mod },
                    .{ .name = "zigimg", .module = dep_zigimg.module("zigimg") },
                },
            }),
        });
        if (target.result.os.tag == .linux) viewer_exe.linker_allow_shlib_undefined = true;
        b.installArtifact(viewer_exe);

        const run_viewer_cmd = b.addRunArtifact(viewer_exe);
        run_viewer_cmd.step.dependOn(b.getInstallStep());
        run_viewer_cmd.addPassthruArgs();

        const run_viewer_step = b.step("run-viewer", "Run the ziui + zigimg image viewer demo");
        run_viewer_step.dependOn(&run_viewer_cmd.step);
    }

    // Unit tests for the `ziui` library module
    const lib_tests = b.addTest(.{
        .root_module = ziui_mod,
    });
    if (target.result.os.tag == .linux) lib_tests.linker_allow_shlib_undefined = true;
    const run_lib_tests = b.addRunArtifact(lib_tests);

    const test_step = b.step("test", "Run ziui unit tests");
    test_step.dependOn(&run_lib_tests.step);
}
