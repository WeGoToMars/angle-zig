# shellcheck shell=bash disable=SC2034 # Callers use the platform variables.
python=python3
case "$(uname -s)" in
    Darwin) os=mac zig_os=macos ;;
    Linux) os=linux zig_os=linux ;;
    MINGW* | MSYS*)
        os=win zig_os=windows python=python
        # Use the locally installed Visual Studio toolchain.
        export DEPOT_TOOLS_WIN_TOOLCHAIN=0
        ;;
    *) echo "unsupported system: $(uname -s)" >&2; exit 1 ;;
esac
