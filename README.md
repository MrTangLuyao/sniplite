<div align="center">

<img src="pics/icon.png" width="96" alt="sniplite icon">

# sniplite

**Ultra-light, blazing-fast screenshot and pin tool**

**Windows and macOS**: native Apple Silicon and Intel builds for macOS 15+,
with on-demand Apple Vision OCR and no bundled OCR runtime or models.
[macOS build and installation guide](docs/MACOS.md).

[![English](https://img.shields.io/badge/English-1677e5?style=flat-square)](README.md) [![简体中文](https://img.shields.io/badge/%E7%AE%80%E4%BD%93%E4%B8%AD%E6%96%87-eaeef2?style=flat-square)](docs/README.zh-CN.md) [![繁體中文](https://img.shields.io/badge/%E7%B9%81%E9%AB%94%E4%B8%AD%E6%96%87-eaeef2?style=flat-square)](docs/README.zh-TW.md) [![日本語](https://img.shields.io/badge/%E6%97%A5%E6%9C%AC%E8%AA%9E-eaeef2?style=flat-square)](docs/README.ja.md) [![한국어](https://img.shields.io/badge/%ED%95%9C%EA%B5%AD%EC%96%B4-eaeef2?style=flat-square)](docs/README.ko.md) [![Français](https://img.shields.io/badge/Fran%C3%A7ais-eaeef2?style=flat-square)](docs/README.fr.md) [![Deutsch](https://img.shields.io/badge/Deutsch-eaeef2?style=flat-square)](docs/README.de.md) [![Español](https://img.shields.io/badge/Espa%C3%B1ol-eaeef2?style=flat-square)](docs/README.es.md)

[![version](https://img.shields.io/github/v/tag/MrTangLuyao/sniplite?sort=date&label=version&style=flat-square&color=1677e5)](https://github.com/MrTangLuyao/sniplite/releases) [![system](https://img.shields.io/badge/system-Windows%2010%20%2F%2011%20%7C%20macOS%2015%2B-3b82f6?style=flat-square)](#download) [![license](https://img.shields.io/badge/license-MIT-3b82f6?style=flat-square)](LICENSE)

<a href="https://trendshift.io/repositories/360581" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/trendshift/repositories/360581/weekly?language=Assembly" alt="Trendshift — Assembly repository of the week" width="250" height="55"></a>
<a href="https://trendshift.io/repositories/360581" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/trendshift/repositories/360581/daily?language=Assembly" alt="Trendshift — Assembly repository of the day" width="250" height="55"></a>

[**Download**](#download) | [Basic shortcuts](#basic-shortcuts) | [Performance](#performance)

<img src="pics/demo-edit.png" alt="Select an area and draw circles, arrows, text and numbers right on it" width="66%">
<br>
<img src="pics/demo-select.png" alt="Before a capture, the window or control under the mouse is found for you; the magnifier shows pixels and colors" width="32.5%"> <img src="pics/demo-pin.png" alt="Pin a screenshot or text on top of the screen; the wheel zooms" width="32.5%">
<br>
<img src="pics/demo-ocr.png" alt="Read the text of what you select; a table keeps its columns" width="66%">
<br>
<img src="pics/demo-long.png" alt="Scroll a page and it is stitched into one long screenshot" width="66%">

</div>

## Features

- **Fast**: Native Windows and AppKit/ScreenCaptureKit backends, ARM64 NEON and Intel SSE2/AVX2
- **Light**: Size-optimized, architecture-specific executables; only system libraries
- **Pin**: Pin screenshots or text on top of any window, zoom with the scroll wheel
- **Annotate**: Arrows, shapes, text, mosaic, spotlight, magnifier, color picker
- **Edit**: Re-edit existing annotations and reorder layers
- **OCR**: Offline text and table recognition; built-in Apple Vision on macOS, optional OCR module on Windows
- **Long screenshot**: Auto-scrolls and stitches pages on the fly
- **Record**: Record a region to MP4/H.264 or GIF (WMV is Windows-only)
- **Clean**: Free, open source, no ads, no telemetry
- **Multilingual**: 8 built-in languages, follows the system by default

> [!IMPORTANT]
> Many interactions in this project are borrowed from Snipaste — its UX is simply too good. Huge respect to the Snipaste developer.

## Download

Download from [Releases](https://github.com/MrTangLuyao/sniplite/releases/latest),
or build locally. CI produces the portable Windows executable and both DMGs.
Version tags create a release draft with SHA-256 checksums for maintainer review;
branch builds provide [CI artifacts](https://github.com/MrTangLuyao/sniplite/actions/workflows/macos.yml).

- **Apple Silicon**: `sniplite-macOS-arm64.dmg`
- **Intel**: `sniplite-macOS-x86_64.dmg`
- **Windows x64 (portable)**: `sniplite.exe`
- **Windows installer / OCR bundle**: built separately with `zig build package`
  on Windows; not included in the three-file CI release draft.

Drag the app into Applications before granting Screen Recording permission.
Local/CI macOS builds use ad hoc signing and are **not Apple-notarized**.
Developer ID signing and notarization are recommended for public distribution.
See the [macOS guide](docs/MACOS.md).

CI cross-compiles the Windows executable without Authenticode signing or runtime
testing. The existing Windows installer and optional OCR packaging remain available.

## Compatibility

- **OS**: Windows 10 2004+ or macOS 15+
- **Architecture**: Windows x86-64; macOS arm64 (Apple Silicon) and x86_64 (Intel), separate packages
- **Display**: Multi-monitor, mixed Retina scaling, and supported HDR capture
- **Dependencies**: Zero extra runtimes
- **Limitations**: Records one monitor at a time; DRM-protected content is not supported

## Basic shortcuts

| Key | Action |
| --- | --- |
| `F1` | Capture |
| `F3` | Pin clipboard image or text |
| `Shift+F3` | Hide / show all pins |
| `F4` | Capture & OCR (built in on macOS; optional module on Windows) |
| `Enter` | Copy capture |
| `Ctrl+S` / `Command+S` | Save capture (Windows / macOS) |
| `Ctrl+T` / `Command+T` / `Middle click` | Pin directly |
| `Ctrl+L` / `Command+L` | Long screenshot |
| `Ctrl+Shift+R` / `Command+Shift+R` | Record screen (WMV is Windows-only) |
| `Esc` | Cancel |

Open tray icon > **Settings** on Windows, or menu bar > **Preferences** on macOS,
for more shortcuts and options. Most shortcuts can be remapped. Apple top-row
keys may require Fn or Accessibility permission.

<img src="pics/ui/en.png" alt="sniplite Settings" width="66%">

## Command line

Works from terminals or scripts in both installed and portable builds. Run `sniplite help` for usage.

| Command | Action |
| --- | --- |
| `sniplite capture` | Interactive capture (same as `F1`) |
| `sniplite capture --full --out a.png` | Headless full-screen capture to file |
| `sniplite capture --rect 0,0,800,600` | Headless region capture to clipboard |
| `sniplite capture --wait --once` | Wait until done; quit afterwards if not already running |
| `sniplite pin [image]` | Pin an image (or clipboard if omitted) |
| `sniplite pick` | Open color picker |
| `sniplite ocr [--copy]` | Select area for OCR (`--copy` copies right away) |
| `sniplite settings [page]` | Open Settings (`ocr`, `hotkeys`, `record`, etc.) |
| `sniplite update [--install]` | Check for updates (`--install` updates automatically) |
| `sniplite status` / `quit` / `version` | Status / quit / version |

<sub>CLI support will keep expanding in future releases.</sub>

- **Mix outputs**: `capture` lets you combine `--out <file|dir>`, `--clip`, and `--pin`
- **Script-friendly**: Supports `--json` output and standard exit codes (`0` ok, `6` cancelled, etc.)
- **macOS CLI**: `/Applications/sniplite.app/Contents/MacOS/sniplite`; GDI/DXGI options are Windows-only

## Windows Performance

The following table is historical Windows data, not a macOS benchmark.
See [macOS size and performance](docs/MACOS.md#size-and-performance) for the
native implementation and measurement guidance.

| Tool | Download | Idle memory | Hotkey to ready |
| --- | --- | --- | --- |
| **sniplite** | 0.4 MB | 11 MB | 12 ms |
| Snipaste 2.11.3 | 19 MB | 50 MB | 121 ms |
| PixPin 3.6.6 | 66 MB | 31 MB | 142 ms |
| Greenshot 1.3.328 | 4 MB | 16 MB | 252 ms |
| Flameshot 15.0.0 | 18 MB | 6 MB | N/A |
| ShareX 22.4.0 | 139 MB | 58 MB | N/A |

<sub>Casual benchmark — for reference only.</sub>

## Build

Install Xcode/Command Line Tools and [Zig 0.17.1](https://ziglang.org/download/):

```sh
bash scripts/macos/build.sh
zig build test test-macos
```

See [docs/MACOS.md](docs/MACOS.md) for architecture selection, build profiles,
signing and CI. Windows builds still use the existing `zig build package` graph
with a Windows target and NSIS, not the obsolete `build.bat`.

## License

Open source under the [MIT](LICENSE) License.

The macOS application only uses Apple system frameworks and system zlib.
The optional Windows OCR module includes:

- [ONNX Runtime](https://github.com/microsoft/onnxruntime) (MIT) and the [VC++ runtime](https://learn.microsoft.com/cpp/windows/redistributing-visual-cpp-files)
- [PaddleOCR](https://github.com/PaddlePaddle/PaddleOCR) PP-OCRv6 models (Apache 2.0), ONNX conversion from [RapidOCR](https://github.com/RapidAI/RapidOCR)
