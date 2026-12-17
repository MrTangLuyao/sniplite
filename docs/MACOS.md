# sniplite for macOS

This fork targets macOS 15 or later, with separate native arm64 (Apple Silicon)
and x86_64 (Intel) packages. It keeps the Zig core and Objective-C/AppKit host.
There is no Electron, Qt, Swift runtime bundle, ONNX runtime or bundled OCR model.

## Build

Install Xcode (or Command Line Tools with the macOS SDK) and
[Zig 0.17.1](https://ziglang.org/download/), then:

```sh
bash scripts/macos/build.sh
```

The default is size-optimized (`-Doptimize=small`) for the host architecture.
Outputs are `zig-out/sniplite.app` and `zig-out/sniplite-macOS-arm64.dmg`
or `zig-out/sniplite-macOS-x86_64.dmg`.

```sh
# Choose an architecture explicitly. Use separate output folders.
bash scripts/macos/build.sh -Dtarget=aarch64-macos -p zig-out/arm64
bash scripts/macos/build.sh -Dtarget=x86_64-macos -p zig-out/intel

# Compare a speed-optimized build with the smaller default.
bash scripts/macos/build.sh -Doptimize=fast -p zig-out/fast

# Headless packaging, without scripting Finder.
DMG_FINDER_LAYOUT=0 bash scripts/macos/build.sh

zig build test test-macos --summary all
bash scripts/macos/verify.sh zig-out/sniplite.app zig-out/sniplite-macOS-arm64.dmg
```

`ZIG=/absolute/path/to/zig` selects a compiler without changing your PATH.
CI builds both macOS architectures and the Windows x64 portable executable.
Branch builds upload workflow artifacts; version tags also publish a GitHub Release.
`test-macos` is a host-native integration test; run it without a cross target.

## Install And Permissions

Drag `sniplite.app` into Applications, then launch it from there. It runs in
the menu bar without a Dock icon. Do not grant permissions to the copy on the DMG.

- Screen Recording is required for screenshots and recording.
- Accessibility is optional for system top-row key interception, precise control
  detection and automatic scrolling. Ordinary registered hotkeys work without it.
- Microphone access is requested only when you choose microphone audio.

Open menu bar > Preferences > Permissions to manage access. Local builds use
ad hoc signing unless `SIGN_ID` names an installed signing certificate. Replacing
an ad hoc build can invalidate macOS privacy grants.

For public distribution, use a Developer ID Application certificate:

```sh
SIGN_ID="Developer ID Application: Your Name (TEAMID)" bash scripts/macos/build.sh
xcrun notarytool submit zig-out/sniplite-macOS-arm64.dmg --keychain-profile YOUR_PROFILE --wait
xcrun stapler staple zig-out/sniplite-macOS-arm64.dmg
```

Public downloads should be signed and notarized; current artifacts and releases
are ad hoc-signed test builds, not notarized releases. This fork uses the independent bundle ID
`io.github.nkbai.sniplite`, so privacy grants are separate from upstream.

## Shortcuts And CLI

Defaults remain F1 (capture), F3 (pin clipboard), Shift+F3 (toggle pins) and F4
(OCR). On an Apple keyboard these may need Fn, or Accessibility permission to
intercept the system action. Remap global bindings in Preferences if preferred.
In the screenshot editor use Command+S to save, Command+T to pin, Command+L
for scrolling capture, and Command+Shift+R to record. Enter copies, Esc cancels.

```sh
/Applications/sniplite.app/Contents/MacOS/sniplite capture --full --out ~/Desktop/capture.png
/Applications/sniplite.app/Contents/MacOS/sniplite capture --rect 0,0,800,600 --out ~/Desktop/region.png
/Applications/sniplite.app/Contents/MacOS/sniplite ocr --copy
/Applications/sniplite.app/Contents/MacOS/sniplite status --json
```

Regions use physical desktop pixels, not AppKit points. Multi-screen layouts
preserve each display's native resolution. MP4/H.264 and GIF recording are
supported; WMV is Windows-only. Protected content cannot be captured.

## Size And Performance

- Release builds strip symbols and dead code. Single-architecture packages avoid
  shipping the second executable slice. The signed binary has a 560 KiB warning
  budget; bundle and DMG sizes are reported/measured separately.
- ARM64 uses existing NEON pixel kernels; Intel uses runtime SSE2/AVX2 dispatch.
- ScreenCaptureKit screenshots stay as native CGImages until CPU pixels are
  actually needed. Displays are requested concurrently. On macOS 15.2+ the
  existing direct screenshot path avoids shareable-content enumeration for SDR.
- Explicit region captures skip displays that cannot intersect the region.
  Display-ID quick saves and interactive captures still keep their own selection
  rules. Idle capture does not maintain a continuously recording screen stream.
- OCR loads Apple Vision only on first use, on a bounded serial queue. It stays offline
  and never writes screenshot pixels to disk. Table recovery is heuristic and
  depends on Vision's text boxes; it is not identical to PaddleOCR.

Windows benchmark numbers in older translations are not macOS measurements.
For comparisons record OS, hardware, display resolution, build mode, signed
binary bytes, bundle bytes, idle RSS and repeated hotkey-to-overlay latency.
The CLI `status --json` includes the last interactive capture timing.

### Local Verification

Measured on an Apple Silicon Mac running macOS 26.4.1, Zig 0.17.1, small build:

| Artifact | Bytes |
| --- | ---: |
| Signed arm64 executable | 595,840 |
| arm64 DMG | 558,650 |
| Signed x86_64 executable | 677,040 |
| x86_64 DMG | 591,839 |
| Unsigned arm64 fast executable | 761,352 |

Before opening Preferences or performing OCR, idle RSS was approximately
48 MiB and CPU read 0.0%; `vmmap` reported about 25 MiB physical footprint.
These are local observations, not memory guarantees or macOS 15 benchmarks.
The unsigned arm64 small executable was 580,664 bytes, versus 596,952 bytes
for the unmodified upstream source built with the same compiler.

Core regression tests, real Vision OCR, bundle signatures, deployment targets,
CLI region output (320 x 240) and interactive capture/cancel were verified
locally. macOS 15 hardware, mixed-scale multiple monitors, HDR and Intel
hardware still need manual verification; the Intel build was cross-compiled.

## Releases

Application updates on both platforms point to `nkbai/sniplite`. macOS selects
the matching architecture's DMG. Push a stable `v<version>` tag matching
`src/core/config.zig`; CI publishes the two DMGs, portable `sniplite.exe` and
`SHA256SUMS` after all builds pass. Release notes come from `docs/RELEASE.md`;
update them with the version before tagging.

To publish already-built files locally, place the three exact filenames in
one directory and run `bash scripts/release.sh v<version> /path/to/assets`.
The script requires an authenticated GitHub CLI, checks that the remote tag
matches the checkout, and refuses to overwrite an existing release.

The old optional macOS OCR packaging scripts remain as upstream reference;
they are not used by this build. Existing OCR files outside the app are left
untouched. Settings remain in `~/Library/Application Support/sniplite/sniplite.ini`.
