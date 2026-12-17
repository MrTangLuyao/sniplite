#!/usr/bin/env bash
set -euo pipefail
app="${1:-zig-out/sniplite.app}"
bin="$app/Contents/MacOS/sniplite"
plist="$app/Contents/Info.plist"
plutil -lint "$plist"
codesign --verify --strict "$app"
min_os=$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$plist")
test "${min_os%%.*}" -ge 15
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")" = io.github.mrtangluyao.sniplite-next
arch=$(lipo -archs "$bin")
case "$arch" in arm64|x86_64) ;; *) exit 1 ;; esac
binary_os=$(xcrun vtool -show-build "$bin" | awk '$1 == "minos" {print $2}')
test "$binary_os" = "$min_os"
if otool -L "$bin" | grep -Eq 'onnx|@rpath|/opt/homebrew|/usr/local'; then
    echo "Unexpected non-system runtime dependency" >&2
    exit 1
fi
# Do not start the app or trigger privacy prompts during package verification.
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")
test "$("$bin" version --json | plutil -extract version raw -o - -)" = "$version"
"$bin" --help >/dev/null
echo "Verified $arch / macOS $min_os / executable $(stat -f %z "$bin") bytes"
if [ -n "${2:-}" ]; then hdiutil verify -quiet "$2"; fi
