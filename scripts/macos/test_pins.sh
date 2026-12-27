#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
zig build core -p "$tmp"
xcrun clang -Iinclude -fobjc-arc -mmacosx-version-min=14.0 -Oz -Wl,-dead_strip \
    -Dmain=sniplite_main -DSNIP_HAS_RECORD=1 -DSNIP_HAS_OCR=1 -DSNIP_HAS_MCP=1 -DSNIP_HAS_UPDATE=1 \
    src/platform/macos/macos_{main,pin_test,permissions,capture,compositor,text,image,bar,update,record,ocr}.m \
    "$tmp/lib/libsniplite_core.a" -lz -framework Cocoa -framework Security -framework QuartzCore \
    -framework CoreGraphics -framework CoreVideo -framework CoreMedia -framework AVFoundation -framework VideoToolbox \
    -framework AudioToolbox -framework CoreText -framework ImageIO -framework UniformTypeIdentifiers \
    -framework Carbon -framework ServiceManagement -framework ApplicationServices -framework ScreenCaptureKit \
    -framework Vision -o "$tmp/pin_test"
"$tmp/pin_test"
