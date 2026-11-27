"""Package the ANGLE libraries in a build directory for the current platform."""

import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile

ROOT = Path(__file__).resolve().parent.parent
LIBRARIES = ("libEGL", "libGLESv2")
ARCHITECTURES = {"x64": "x86_64", "arm64": "aarch64"}
# Keep each package's identity stable across releases.
FINGERPRINTS = {
    "macos": "0x2d234d23033bb192",
    "linux-x86_64": "0xd6f7b5c96184d04",
    "linux-aarch64": "0xb3b31163cd8c342",
    "windows-x86_64": "0xcbb8eca18d41a3d0",
    "windows-aarch64": "0xc8f1682046501473",
}


def output(*args, cwd=None):
    return subprocess.check_output(args, cwd=cwd, encoding="utf-8")


def check_exports(library, symbols):
    # Allow Chromium's libc++ namespace and global new/delete operators.
    conflicts = [
        symbol
        for symbol in symbols
        if re.match(r"^(_Z|__cxa_|__gxx_)", symbol)
        and not re.match(r"^_Z(n[wa]|d[la])|^_Z(T[ISV])?N?K?St4__Cr", symbol)
    ]
    if conflicts:
        raise SystemExit(f"{library} exports conflicting C++ symbols: {', '.join(conflicts)}")


def version_parts(version):
    return tuple(map(int, version.split(".")))


def mac_libraries(angle, package):
    minimums = []
    for library in LIBRARIES:
        name = f"{library}.dylib"
        dylib = package / "lib" / name
        # Changing the install name invalidates the signature required on arm64.
        commands = [
            (
                "lipo", "-create", angle / "out/arm64" / name, angle / "out/x64" / name,
                "-output", dylib,
            ),
            ("codesign", "--remove-signature", dylib),
            ("install_name_tool", "-id", f"@rpath/{name}", dylib),
            ("codesign", "--sign", "-", dylib),
        ]
        for command in commands:
            subprocess.run(command, check=True)
        for arch in ("arm64", "x86_64"):
            symbols = output("nm", "-gjU", "-arch", arch, dylib).splitlines()
            check_exports(f"{library} ({arch})", (symbol.removeprefix("_") for symbol in symbols))
            load_commands = output("otool", "-arch", arch, "-l", dylib)
            minimums.append(re.search(r"^\s*minos\s+([\d.]+)", load_commands, re.M)[1])
    minimum = max(minimums, key=version_parts)
    return (
        f"macOS {minimum} or newer",
        "`lib/libEGL.dylib` and `lib/libGLESv2.dylib` are universal (arm64 and x86_64), ad hoc signed, and use `@rpath` install names.",
    )


def linux_libraries(angle, package, cpu):
    versions = []
    for library in LIBRARIES:
        so = package / "lib" / f"{library}.so"
        shutil.copyfile(angle / "out" / cpu / so.name, so)
        table = output("readelf", "--dyn-syms", "--wide", so)
        symbols = re.findall(
            r"\b(?:GLOBAL|WEAK)[ \t]+DEFAULT[ \t]+(?!UND\b)\S+[ \t]+([^@\s]+)", table
        )
        check_exports(f"{library} ({ARCHITECTURES[cpu]})", symbols)
        versions.extend(re.findall(r"\bGLIBC_([\d.]+)", table))
        needed = re.findall(r"\(NEEDED\).*?\[(.*?)\]", output("readelf", "-d", so))
        print(f"{library} ({ARCHITECTURES[cpu]}) loads: {' '.join(needed)}")
    minimum = max(versions, key=version_parts)
    return (
        f"glibc {minimum} or newer, libgcc_s.so.1, libxcb.so.1, and a Vulkan driver",
        "`lib/libEGL.so` and `lib/libGLESv2.so` ship with a built-in Vulkan loader.",
    )


def windows_libraries(angle, package, cpu):
    (package / "bin").mkdir()
    for library in LIBRARIES:
        build = angle / "out" / cpu
        shutil.copyfile(build / f"{library}.dll", package / "bin" / f"{library}.dll")
        shutil.copyfile(build / f"{library}.dll.lib", package / "lib" / f"{library[3:]}.lib")
    return (
        "Windows 10 or newer with Direct3D 11",
        "Link against `lib/EGL.lib` and `lib/GLESv2.lib`. Ship `bin/libEGL.dll` and `bin/libGLESv2.dll`.",
    )


def copy_notice(source, directory):
    directory.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source, directory / source.name)


def copy_notices(angle, package, gn, cpus, platform):
    shutil.copyfile(angle / "LICENSE", package / "LICENSE")
    third_party = package / "third_party"
    chromium = third_party / "chromium-base"
    chromium.mkdir(parents=True)
    shutil.copyfile(ROOT / "licenses/chromium-base.txt", chromium / "LICENSE")

    dependencies = {"src/common/third_party/xxhash"}
    for cpu in cpus:
        for library in LIBRARIES:
            target = f"//:{library}"
            result = output(
                *gn, "desc", f"out/{cpu}", target, "deps", "--all", "--format=json", cwd=angle
            )
            # GN can print build-argument warnings before the JSON.
            payload = re.search(r"^\{", result, re.M)
            if not payload:
                raise SystemExit(f"GN did not describe {target}:\n{result}")
            if payload.start():
                print(result[:payload.start()].rstrip(), file=sys.stderr)
            for label in json.loads(result[payload.start():])[target]["deps"]:
                match = re.match(r"^//(.*third_party/[^/:]+)", label)
                if match:
                    dependencies.add(match[1])

    if platform == "linux":
        shaders = "src/libANGLE/renderer/vulkan/shaders/src/third_party"
        dependencies.update((f"{shaders}/etc_decoder", f"{shaders}/ffx_spd"))
        cjson = (angle / "third_party/vulkan-loader/src/loader/cJSON.c").read_text(encoding="utf-8")
        notice = re.match(r"/\*\n(.*?)\*/", cjson, re.S)[1]
        directory = third_party / "cjson"
        directory.mkdir()
        (directory / "LICENSE").write_text(
            "".join(line.removeprefix("  ") for line in notice.splitlines(keepends=True)),
            encoding="utf-8", newline="\n",
        )

    for name in sorted(dependencies):
        dep = angle / name
        sources = [dep, dep / "src"]
        if name.startswith("buildtools/"):
            source = angle / name.removeprefix("buildtools/")
            sources.extend((source, source / "src"))
        for source in sources:
            for pattern in ("LICENSE*", "COPYING*", "NOTICE*"):
                for notice in source.glob(pattern):
                    if notice.is_file():
                        copy_notice(notice, third_party / dep.name)


def write_package(angle, package, gn, version, pins, platform, args_name, cpus, suffix):
    (package / "lib").mkdir(parents=True)
    if platform == "macos":
        system, backend = "macOS", "Metal"
        requires, about = mac_libraries(angle, package)
    else:
        cpu, = cpus
        if platform == "linux":
            system, backend = f"Linux ({ARCHITECTURES[cpu]})", "Vulkan"
            requires, about = linux_libraries(angle, package, cpu)
        else:
            system, backend = f"Windows ({ARCHITECTURES[cpu]})", "Direct3D 11"
            requires, about = windows_libraries(angle, package, cpu)

    for directory in ("EGL", "GLES2", "GLES3", "KHR"):
        source = angle / "include" / directory
        headers = sorted(source.rglob("*.h"))
        if not headers:
            raise SystemExit(f"No headers found in {source}")
        for header in headers:
            target = package / header.relative_to(angle)
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(header, target)
    copy_notices(angle, package, gn, cpus, platform)

    args = "".join((ROOT / "args" / f"{name}.gn").read_text(encoding="utf-8") for name in ("common", args_name))
    name = "angle_" + suffix.replace("-", "_")
    (package / "README.md").write_text(f"""# ANGLE {version} for {system}

OpenGL ES 3 and EGL on {backend}. Requires {requires}.

{about}

Chrome {pins["CHROME_VERSION"]} uses [ANGLE commit {pins["ANGLE_COMMIT"][:12]}](https://chromium.googlesource.com/angle/angle/+/{pins["ANGLE_COMMIT"]}) on `{pins["ANGLE_BRANCH"]}`.

## GN build arguments

`target_cpu` is set per build ({", ".join(f"`{cpu}`" for cpu in cpus)}).

```
{args.rstrip()}
```
""", encoding="utf-8", newline="\n")
    (package / "build.zig.zon").write_text(f""".{{
    .name = .{name},
    .version = "{version}",
    .fingerprint = {FINGERPRINTS[suffix]},
    .paths = .{{""}},
}}
""", encoding="utf-8", newline="\n")
    return name, requires


def tar_metadata(member):
    # Normalize archive metadata across build hosts.
    member.uid = member.gid = member.mtime = 0
    member.uname = member.gname = ""
    member.mode = 0o755 if member.isdir() or member.name.endswith((".dylib", ".so", ".dll")) else 0o644
    return member


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("work", type=Path)
    parser.add_argument("out", type=Path)
    options = parser.parse_args()
    platform, args_name = {"darwin": ("macos", "mac"), "linux": ("linux", "linux"), "win32": ("windows", "win")}[sys.platform]
    work, out = options.work.resolve(), options.out.resolve()
    angle = work / "angle"
    depot_tools = work / "depot_tools"
    os.environ["PATH"] = str(depot_tools) + os.pathsep + os.environ["PATH"]
    os.environ["DEPOT_TOOLS_UPDATE"] = "0"
    if platform == "windows":
        os.environ["DEPOT_TOOLS_WIN_TOOLCHAIN"] = "0"
    gn = (sys.executable, depot_tools / "gn.py")

    pins = dict(
        line.split("=", 1)
        for line in (ROOT / "versions.env").read_text(encoding="utf-8").splitlines()
        if line and not line.startswith("#")
    )
    commit = output("git", "rev-parse", "HEAD", cwd=angle).strip()
    if commit != pins["ANGLE_COMMIT"]:
        raise SystemExit(f"Checkout is at {commit}, expected {pins['ANGLE_COMMIT']} from versions.env")
    version = "2.1." + output("git", "rev-list", "--count", "HEAD", cwd=angle).strip()

    targets = [("macos", ("arm64", "x64"))] if platform == "macos" else [
        (f"{platform}-{arch}", (cpu,)) for cpu, arch in ARCHITECTURES.items()
    ]
    out.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out) as staging:
        for suffix, cpus in targets:
            package = Path(staging) / f"angle-{version}-{suffix}"
            name, requires = write_package(angle, package, gn, version, pins, platform, args_name, cpus, suffix)
            filename = f"{package.name}.tar.xz"
            archive = Path(staging) / filename
            with tarfile.open(archive, "w:xz") as tar:
                tar.add(package, arcname=package.name, filter=tar_metadata)
            archive.replace(out / filename)
            (out / f"{name}.requires").write_text(requires + "\n", encoding="utf-8", newline="\n")
            print(out / filename)
    (out / "version.txt").write_text(version + "\n", encoding="utf-8", newline="\n")


if __name__ == "__main__":
    main()
