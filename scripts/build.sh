#!/usr/bin/env bash
# Usage: scripts/build.sh <work dir>
# Reuses the checkout and builds in <work dir>/angle/out/{arm64,x64}.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
source "$root/versions.env"
source "$root/scripts/common.sh"
mkdir -p "$1"
work=$(cd "$1" && pwd)
cd "$work"

if [ "$os" = win ]; then
    # Preserve checkout line endings and ignore file mode changes in child Git processes.
    export GIT_CONFIG_COUNT=2
    export GIT_CONFIG_KEY_0=core.autocrlf GIT_CONFIG_VALUE_0=false
    export GIT_CONFIG_KEY_1=core.filemode GIT_CONFIG_VALUE_1=false
fi

# Release versions use the full commit count.
if [ ! -d angle ]; then
    git clone --filter=blob:none --no-checkout --single-branch --branch "$ANGLE_BRANCH" \
        https://chromium.googlesource.com/angle/angle.git angle
fi
git -C angle fetch --filter=blob:none origin "$ANGLE_BRANCH"
git -C angle checkout --quiet --detach "$ANGLE_COMMIT"

# Use the depot_tools revision pinned by ANGLE.
if [ ! -d depot_tools ]; then
    git init --quiet depot_tools
    git -C depot_tools remote add origin https://chromium.googlesource.com/chromium/tools/depot_tools.git
fi
git -C depot_tools fetch --depth 1 origin "$(git -C angle rev-parse HEAD:third_party/depot_tools)"
git -C depot_tools checkout --quiet --detach FETCH_HEAD
export PATH="$work/depot_tools:$PATH" DEPOT_TOOLS_UPDATE=0
# The bootstrap scripts require absolute paths.
if [ "$os" = win ]; then
    cmd //c "$(cygpath -w "$work/depot_tools/bootstrap/win_tools.bat")"
fi
"$work/depot_tools/ensure_bootstrap"

cp "$root/scripts/gclient.config" .gclient
gclient sync --no-history --jobs 8
df -h . | tail -n 1

cd angle
case "$os" in
    # DEPS installs only the x64 Debian sysroot.
    linux) python3 build/linux/sysroot_scripts/install-sysroot.py --arch=arm64 ;;
    win) powershell -NoProfile -ExecutionPolicy Bypass -File "$(cygpath -w "$root/scripts/windows-sdk.ps1")" build/vs_toolchain.py ;;
esac
for cpu in arm64 x64; do
    mkdir -p "out/$cpu"
    { cat "$root/args/common.gn" "$root/args/$os.gn"; echo "target_cpu = \"$cpu\""; } > "out/$cpu/args.gn"
    gn gen "out/$cpu"
    autoninja -C "out/$cpu" libEGL libGLESv2
    df -h . | tail -n 1
done
