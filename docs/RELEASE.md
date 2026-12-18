# sniplite for macOS 15+ and Windows

Native macOS 15+ packages alongside the existing Windows implementation.
This draft contains the three CI-built downloads. Maintainers should review
signing, release notes and additional Windows installer/OCR packages before
publishing it.

## Downloads

| Platform | File |
| --- | --- |
| Windows x64, portable | `sniplite.exe` |
| macOS 15+, Apple Silicon | `sniplite-macOS-arm64.dmg` |
| macOS 15+, Intel | `sniplite-macOS-x86_64.dmg` |

`SHA256SUMS` contains SHA-256 checksums for all three downloads.
The Windows download is a portable executable, not an installer or an
OCR-bundled edition. Optional Windows OCR still downloads its verified model
archive from the upstream project.

## Changes

- Native Zig and AppKit application, with size-optimized, single-architecture
  macOS packages. No Electron or bundled third-party OCR runtime.
- Built-in offline Apple Vision OCR, loaded on first use, with table column
  recovery and a bounded background queue.
- Region capture avoids requesting unrelated displays.
- Both platforms continue to check for updates in `MrTangLuyao/sniplite`.
- Version tags automatically build all three downloads and create a release
  draft for review, without changing the public latest release.

## Installation And Verification

**The macOS apps use ad hoc signing and are NOT Apple-notarized.** These are
community test builds, not Developer ID-signed distribution packages.
Gatekeeper may block opening them. Verify the checksum and source before
using the macOS Privacy & Security "Open Anyway" option; do not disable
Gatekeeper globally.

If macOS says the application is damaged despite a valid release checksum and
`codesign --verify --strict /Applications/sniplite.app` passing, see
`docs/MACOS.md` for the application-scoped quarantine troubleshooting steps.

Drag `sniplite.app` into Applications, launch that copy and grant Screen
Recording permission. Accessibility is optional for advanced input features.
Privacy grants may need to be renewed when replacing an ad hoc-signed build.
The Windows executable is not Authenticode-signed and may trigger SmartScreen.

Core regression tests and real English/Chinese Vision OCR passed locally.
The Apple Silicon app was checked on macOS 26.4.1, including region capture.
Intel and Windows packages were cross-compiled; runtime behavior on those
platforms and on macOS 15 hardware has not yet been manually verified.
