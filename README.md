# ANGLE for Zig

Prebuilt [ANGLE](https://chromium.googlesource.com/angle/angle) (OpenGL ES 3 and EGL) libraries for Zig on `x86_64` and `aarch64`. Releases track the ANGLE revision in Chrome stable for Mac.

| Target | Backend | Libraries |
| --- | --- | --- |
| macOS | Metal | Universal dylibs with `@rpath` install names |
| Linux (glibc) | Vulkan | Shared libraries with a built-in Vulkan loader |
| Windows | Direct3D 11 | `libEGL.dll` and `libGLESv2.dll` with import libraries |

See the [release notes](https://github.com/WeGoToMars/angle-zig/releases) for system requirements (minimum OS, glibc, and driver versions).

## Use in a Zig project

With Zig 0.17.1, run the following command to add or update ANGLE. Replace `#main` with a release tag to pin a version.

```sh
zig fetch --save=angle git+https://github.com/WeGoToMars/angle-zig#main
```

Set `.lazy = true` on the `angle` dependency in your `build.zig.zon` to skip the download when a build does not use ANGLE. When requested, the wrapper fetches the package for the selected target.

In `build.zig`, the `angle` dependency provides three named paths: `include` (`EGL`, `GLES2`, `GLES3`, and `KHR` headers), `lib` (link libraries), and `runtime` (shared libraries to ship alongside your binary). Link your executable and install the runtime libraries beside it:

```zig
if (b.lazyDependency("angle", .{ .target = target })) |angle| {
    const mod = exe.root_module;
    mod.addIncludePath(angle.namedLazyPath("include"));
    mod.addLibraryPath(angle.namedLazyPath("lib"));
    // Bypass pkg-config so Linux builds don't pick up the system's EGL.
    mod.linkSystemLibrary("EGL", .{ .use_pkg_config = .no });
    mod.linkSystemLibrary("GLESv2", .{ .use_pkg_config = .no });

    // Load shared libraries from the executable's directory at runtime.
    switch (target.result.os.tag) {
        .macos => mod.addRPathSpecial("@executable_path"),
        .linux => mod.addRPathSpecial("$ORIGIN"),
        else => {},
    }
    exe.each_lib_rpath = false; // Keep the Zig package cache out of the runtime search path.
    b.installDirectory(.{
        .source_dir = angle.namedLazyPath("runtime"),
        .install_dir = .bin,
        .install_subdir = "",
    });
}
```

The [working example](test/) selects a backend with `eglGetPlatformDisplay` and reads back a pixel from an offscreen surface.

- **macOS app bundles.** Install the dylibs in `Contents/Frameworks` and set the rpath to `@executable_path/../Frameworks`. For Hardened Runtime or notarization, re-sign the dylibs with your app's signing certificate (the prebuilt dylibs are ad hoc signed).
- **Linux.** Supports X11, Wayland, and headless rendering (`EGL_PLATFORM_VULKAN_DISPLAY_MODE_HEADLESS_ANGLE`). Libraries that `dlopen` EGL at runtime may load the system's `libEGL.so.1` instead of ANGLE; for GLFW, define `_GLFW_EGL_LIBRARY="libEGL.so"` and `_GLFW_GLESV2_LIBRARY="libGLESv2.so"`.

## Build locally

Requires Git, Python 3.10 or newer, and Zig 0.17.1. On macOS, use Xcode with the macOS 15 SDK or newer. On Windows, use Git Bash and Visual Studio 2022 or 2026 with ARM64 build tools (the build script installs Chromium's required Windows SDK if needed).

```sh
scripts/build.sh work         # Build both architectures for the host OS.
scripts/package.sh work dist  # Write the archives to dist/.
scripts/test.sh dist          # Build the example and run it on compatible architectures.
```

On macOS and Linux, packaging checks that no unexpected C++ symbols are exported (only Chromium's isolated `std::__Cr` namespace and global `new`/`delete` operators are allowed).

## License

The wrapper and build scripts use the [MIT License](LICENSE). When redistributing the libraries, include the archive's `LICENSE` and `third_party/` notices.
