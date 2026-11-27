#!/usr/bin/env bash
# Usage: scripts/zon.sh <file> <url prefix> <package.tar.xz>...
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
source "$root/scripts/common.sh"
exec "$python" "$root/scripts/zon.py" "$@"
