# sniplite for macOS

The macOS backend targets macOS 15 or later, with separate native arm64 (Apple Silicon)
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
Branch builds upload workflow artifacts; upstream version tags also create a
GitHub Release draft for maintainer review.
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

Public downloads should be signed and notarized; default artifacts are
ad hoc-signed test builds, not notarized releases. The existing bundle ID
`io.github.mrtangluyao.sniplite-next` is preserved.

### Gatekeeper Troubleshooting

An unnotarized download can be blocked with an "is damaged" or "move to Trash"
message even when its signature is intact. First verify the release's
`SHA256SUMS` and check the installed bundle:

```sh
# Run inside the directory containing the three downloads and SHA256SUMS.
shasum -a 256 -c SHA256SUMS
codesign --verify --strict --verbose=2 /Applications/sniplite.app
```

Use Privacy & Security > Open Anyway if available. Only if you trust the source,
the checks above pass, and that option does not work, remove quarantine from
this application alone:

```sh
xattr -dr com.apple.quarantine /Applications/sniplite.app
open /Applications/sniplite.app
```

Do not disable Gatekeeper globally, re-sign an unexplained damaged download,
or remove quarantine from unrelated files. This exception is not notarization;
browser downloads of later test builds may need the same verification again.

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
| Signed arm64 executable | 595,856 |
| arm64 DMG | 558,694 |
| Signed x86_64 executable | 677,056 |
| x86_64 DMG | 592,224 |

Before opening Preferences or performing OCR, idle RSS was approximately
48 MiB and CPU read 0.0%; `vmmap` reported about 25 MiB physical footprint.
These are local observations, not memory guarantees or macOS 15 benchmarks.

Core regression tests, real Vision OCR, bundle signatures, deployment targets,
CLI region output (320 x 240) and interactive capture/cancel were verified
locally. macOS 15 hardware, mixed-scale multiple monitors, HDR and Intel
hardware still need manual verification; the Intel build was cross-compiled.

## Releases

Application updates on both platforms continue to point to `MrTangLuyao/sniplite`. macOS selects
the matching architecture's DMG. Push a stable `v<version>` tag matching
`src/core/config.zig`; upstream CI creates a draft with the two DMGs, portable
`sniplite.exe` and `SHA256SUMS` after all builds pass. It does not publish the
draft or replace the latest release automatically. Maintainers can add the
existing Windows installer/OCR packages, sign/notarize macOS packages and
update checksums before publication. Release notes come from `docs/RELEASE.md`;
update them with the version before tagging.

To publish already-built files locally, place the three exact filenames in
one directory and run `bash scripts/release.sh v<version> /path/to/assets`.
The script requires an authenticated GitHub CLI, checks that the remote tag
matches the checkout, and refuses to overwrite an existing release.
`RELEASE_REPO=owner/repo` overrides the repository (default: `GITHUB_REPOSITORY`,
or `MrTangLuyao/sniplite` outside Actions). Set `PUBLISH_RELEASE=1` only when
the three-file release is ready to be public and marked as latest.

The old optional macOS OCR packaging scripts remain as upstream reference;
they are not used by this build. Existing OCR files outside the app are left
untouched. Settings remain in `~/Library/Application Support/sniplite/sniplite.ini`.
