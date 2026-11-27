const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const angle = b.lazyDependency("angle", .{ .target = target }) orelse return;

    const c = b.addTranslateC(.{ .root_source_file = b.path("c.h"), .target = target, .optimize = optimize });
    c.addIncludePath(angle.namedLazyPath("include"));

    const mod = b.createModule(.{
        .root_source_file = b.path("main.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{.{ .name = "c", .module = c.createModule() }},
    });
    mod.addLibraryPath(angle.namedLazyPath("lib"));
    // Disable pkg-config so Linux builds do not pick up the system EGL.
    mod.linkSystemLibrary("EGL", .{ .use_pkg_config = .no });
    mod.linkSystemLibrary("GLESv2", .{ .use_pkg_config = .no });
    // Windows already searches the executable directory.
    switch (target.result.os.tag) {
        .macos => mod.addRPathSpecial("@executable_path"),
        .linux => mod.addRPathSpecial("$ORIGIN"),
        else => {},
    }

    const exe = b.addExecutable(.{ .name = "angle_test", .root_module = mod });
    exe.each_lib_rpath = false; // Keep the package cache out of the runtime search path.
    b.installArtifact(exe);
    b.installDirectory(.{ .source_dir = angle.namedLazyPath("runtime"), .install_dir = .bin, .install_subdir = "" });
}
