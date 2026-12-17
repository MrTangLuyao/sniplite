#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."

ZIG="${ZIG:-zig}"
if ! command -v "$ZIG" >/dev/null; then
    echo "Install Zig 0.17.1 from https://ziglang.org/download/ and add it to PATH, or set ZIG=/path/to/zig." >&2
    exit 1
fi
if [ "$("$ZIG" version)" != 0.17.1 ]; then
    echo "This build is tested with Zig 0.17.1." >&2
    exit 1
fi
xcrun --find clang >/dev/null
exec "$ZIG" build package "$@"
