//! Exposes the target's ANGLE headers (`include`), link libraries (`lib`), and shared libraries (`runtime`).
const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{}).result;
    const name: ?[]const u8 = switch (target.os.tag) {
        .macos => switch (target.cpu.arch) {
            .aarch64, .x86_64 => "angle_macos",
            else => null,
        },
        .linux => if (!target.isGnuLibC()) null else switch (target.cpu.arch) {
            .x86_64 => "angle_linux_x86_64",
            .aarch64 => "angle_linux_aarch64",
            else => null,
        },
        .windows => switch (target.cpu.arch) {
            .x86_64 => "angle_windows_x86_64",
            .aarch64 => "angle_windows_aarch64",
            else => null,
        },
        else => null,
    };
    const package = b.lazyDependency(name orelse std.debug.panic(
        "ANGLE isn't built for {t}-{t}-{t}",
        .{ target.cpu.arch, target.os.tag, target.abi },
    ), .{}) orelse return;
    b.addNamedLazyPath("include", package.path("include"));
    b.addNamedLazyPath("lib", package.path("lib"));
    b.addNamedLazyPath("runtime", package.path(if (target.os.tag == .windows) "bin" else "lib"));
}
