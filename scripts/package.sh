#!/usr/bin/env bash
# Usage: scripts/package.sh <work dir> <out dir>
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
source "$root/scripts/common.sh"
exec "$python" "$root/scripts/package.py" "$@"
