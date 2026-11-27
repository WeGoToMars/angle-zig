//! Checks the backend extension and verifies an offscreen OpenGL ES 3 clear by pixel readback.
const std = @import("std");
const builtin = @import("builtin");
const c = @import("c");

const backend = switch (builtin.os.tag) {
    .macos => .{ .extension = "EGL_ANGLE_platform_angle_metal", .type = c.EGL_PLATFORM_ANGLE_TYPE_METAL_ANGLE },
    .linux => .{ .extension = "EGL_ANGLE_platform_angle_vulkan", .type = c.EGL_PLATFORM_ANGLE_TYPE_VULKAN_ANGLE },
    .windows => .{ .extension = "EGL_ANGLE_platform_angle_d3d", .type = c.EGL_PLATFORM_ANGLE_TYPE_D3D11_ANGLE },
    else => @compileError("ANGLE isn't built for this system"),
};

pub fn main() !void {
    const extensions = std.mem.span(c.eglQueryString(c.EGL_NO_DISPLAY, c.EGL_EXTENSIONS) orelse
        return fail("eglQueryString(EGL_EXTENSIONS)"));
    for ([_][]const u8{ "EGL_ANGLE_platform_angle", backend.extension }) |e| {
        var it = std.mem.tokenizeScalar(u8, extensions, ' ');
        while (it.next()) |have| {
            if (std.mem.eql(u8, have, e)) break;
        } else {
            std.debug.print("missing client extension {s}; have: {s}\n", .{ e, extensions });
            return error.TestFailed;
        }
    }

    // Some macOS runners expose a Metal device below ANGLE's minimum GPU family.
    if (builtin.os.tag == .macos) {
        if (!try hasSupportedMetalDevice()) {
            std.debug.print("ANGLE loads and offers Metal. Drawing requires a Mac family 2 GPU.\n", .{});
            return;
        }
    }

    const display_attribs = [_]c.EGLAttrib{ c.EGL_PLATFORM_ANGLE_TYPE_ANGLE, backend.type } ++ switch (builtin.os.tag) {
        .linux => [_]c.EGLAttrib{ c.EGL_PLATFORM_ANGLE_NATIVE_PLATFORM_TYPE_ANGLE, c.EGL_PLATFORM_VULKAN_DISPLAY_MODE_HEADLESS_ANGLE },
        // Use software rendering on GPU-less runners.
        .windows => [_]c.EGLAttrib{ c.EGL_PLATFORM_ANGLE_DEVICE_TYPE_ANGLE, c.EGL_PLATFORM_ANGLE_DEVICE_TYPE_D3D_WARP_ANGLE },
        else => [_]c.EGLAttrib{},
    } ++ [_]c.EGLAttrib{c.EGL_NONE};
    const display = c.eglGetPlatformDisplay(c.EGL_PLATFORM_ANGLE_ANGLE, null, &display_attribs);
    if (display == c.EGL_NO_DISPLAY) return fail("eglGetPlatformDisplay");
    var major: c.EGLint = 0;
    var minor: c.EGLint = 0;
    if (c.eglInitialize(display, &major, &minor) != c.EGL_TRUE) return fail("eglInitialize");
    defer _ = c.eglTerminate(display);

    const config_attribs = [_]c.EGLint{
        c.EGL_RENDERABLE_TYPE, c.EGL_OPENGL_ES3_BIT,
        c.EGL_SURFACE_TYPE,    c.EGL_PBUFFER_BIT,
        c.EGL_RED_SIZE,        8,
        c.EGL_GREEN_SIZE,      8,
        c.EGL_BLUE_SIZE,       8,
        c.EGL_ALPHA_SIZE,      8,
        c.EGL_NONE,
    };
    var config: c.EGLConfig = undefined;
    var configs: c.EGLint = 0;
    if (c.eglChooseConfig(display, &config_attribs, &config, 1, &configs) != c.EGL_TRUE or configs == 0)
        return fail("eglChooseConfig");
    const surface_attribs = [_]c.EGLint{ c.EGL_WIDTH, 4, c.EGL_HEIGHT, 4, c.EGL_NONE };
    const surface = c.eglCreatePbufferSurface(display, config, &surface_attribs);
    if (surface == c.EGL_NO_SURFACE) return fail("eglCreatePbufferSurface");
    const context_attribs = [_]c.EGLint{ c.EGL_CONTEXT_MAJOR_VERSION, 3, c.EGL_NONE };
    const context = c.eglCreateContext(display, config, c.EGL_NO_CONTEXT, &context_attribs);
    if (context == c.EGL_NO_CONTEXT) return fail("eglCreateContext");
    if (c.eglMakeCurrent(display, surface, surface, context) != c.EGL_TRUE) return fail("eglMakeCurrent");

    c.glClearColor(0, 1, 0, 1);
    c.glClear(c.GL_COLOR_BUFFER_BIT);
    var pixel: [4]u8 = @splat(0);
    c.glReadPixels(1, 1, 1, 1, c.GL_RGBA, c.GL_UNSIGNED_BYTE, &pixel);
    const gl_error = c.glGetError();
    if (gl_error != c.GL_NO_ERROR or !std.mem.eql(u8, &pixel, &.{ 0, 255, 0, 255 })) {
        std.debug.print("cleared to green, read back {any} (GL error 0x{x})\n", .{ pixel, gl_error });
        return error.TestFailed;
    }
    std.debug.print("EGL {d}.{d}, {s}, {s}: draws\n", .{ major, minor, c.glGetString(c.GL_VERSION), c.glGetString(c.GL_RENDERER) });
}

// libEGL already loads Metal and the Objective-C runtime.
fn hasSupportedMetalDevice() !bool {
    const create_symbol = c.dlsym(c.RTLD_DEFAULT, "MTLCreateSystemDefaultDevice") orelse return error.MissingMetalProbe;
    const selector_symbol = c.dlsym(c.RTLD_DEFAULT, "sel_registerName") orelse return error.MissingMetalProbe;
    const message_symbol = c.dlsym(c.RTLD_DEFAULT, "objc_msgSend") orelse return error.MissingMetalProbe;
    const createDevice: *const fn () callconv(.c) ?*anyopaque = @ptrCast(@alignCast(create_symbol));
    const registerSelector: *const fn ([*:0]const u8) callconv(.c) *const anyopaque = @ptrCast(@alignCast(selector_symbol));
    const supportsFamily: *const fn (*anyopaque, *const anyopaque, c_long) callconv(.c) u8 = @ptrCast(@alignCast(message_symbol));
    const mac_family_2 = 2002; // MTLGPUFamilyMac2
    const device = createDevice() orelse return false;
    return supportsFamily(device, registerSelector("supportsFamily:"), mac_family_2) != 0;
}

fn fail(call: []const u8) error{TestFailed} {
    std.debug.print("{s} failed: EGL error 0x{x}\n", .{ call, c.eglGetError() });
    return error.TestFailed;
}
