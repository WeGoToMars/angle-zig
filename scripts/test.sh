#!/usr/bin/env bash
# Usage: scripts/test.sh <out dir>
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
source "$root/scripts/common.sh"
out=$(cd "$1" && pwd)
version=$(cat "$out/version.txt")
cd "$root/test"

rm -rf angle zig-pkg
mkdir angle
cp "$root/build.zig" "$root/README.md" "$root/LICENSE" angle/
cp "$out"/angle-"$version"-*.tar.xz angle/
"$root/scripts/zon.sh" angle/build.zig.zon file: angle/angle-*.tar.xz

# Use the runner's actual architecture even if its shell or Zig runs under emulation.
case "${RUNNER_ARCH:-}" in
    X64) host=x86_64 ;;
    ARM64) host=aarch64 ;;
    *) host=$(zig env | sed -n 's/^ *\.target = "\([a-z0-9_]*\)-.*/\1/p') ;;
esac
for cpu in x86_64 aarch64; do
    target=$cpu-$zig_os
    # ANGLE requires glibc.
    [ "$zig_os" = linux ] && target+=-gnu
    rm -rf "zig-out/$cpu"
    zig build -Dtarget="$target" -Doptimize=ReleaseSafe --prefix "zig-out/$cpu"
    if [ "$cpu" != "$host" ]; then
        case "$zig_os-$cpu" in
            macos-x86_64) if ! arch -x86_64 /usr/bin/true 2> /dev/null; then
                echo "$cpu: built; not run, as Rosetta isn't installed"
                continue
            fi ;;
            windows-x86_64) ;;
            *) echo "$cpu: built; can't run here"; continue ;;
        esac
    fi
    echo "$cpu:"
    "zig-out/$cpu/bin/angle_test"
done
