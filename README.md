<div align="center">

<img src="pics/icon.png" width="96" alt="sniplite icon">

# sniplite

**A lightweight, fast tool for screenshots and pinning**

[![English](https://img.shields.io/badge/English-1677e5?style=flat-square)](README.md) [![简体中文](https://img.shields.io/badge/%E7%AE%80%E4%BD%93%E4%B8%AD%E6%96%87-eaeef2?style=flat-square)](docs/README.zh-CN.md) [![繁體中文](https://img.shields.io/badge/%E7%B9%81%E9%AB%94%E4%B8%AD%E6%96%87-eaeef2?style=flat-square)](docs/README.zh-TW.md) [![日本語](https://img.shields.io/badge/%E6%97%A5%E6%9C%AC%E8%AA%9E-eaeef2?style=flat-square)](docs/README.ja.md) [![한국어](https://img.shields.io/badge/%ED%95%9C%EA%B5%AD%EC%96%B4-eaeef2?style=flat-square)](docs/README.ko.md) [![Français](https://img.shields.io/badge/Fran%C3%A7ais-eaeef2?style=flat-square)](docs/README.fr.md) [![Deutsch](https://img.shields.io/badge/Deutsch-eaeef2?style=flat-square)](docs/README.de.md) [![Español](https://img.shields.io/badge/Espa%C3%B1ol-eaeef2?style=flat-square)](docs/README.es.md)

[![version](https://img.shields.io/github/v/release/MrTangLuyao/sniplite?label=version&style=flat-square&color=1677e5)](https://github.com/MrTangLuyao/sniplite/releases) [![system](https://img.shields.io/badge/system-Windows%20%2F%20macOS-3b82f6?style=flat-square)](#download) [![license](https://img.shields.io/badge/license-MIT-3b82f6?style=flat-square)](LICENSE)

<a href="https://trendshift.io/repositories/360581" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/trendshift/repositories/360581/weekly?language=Assembly" alt="Trendshift, Assembly repository of the week" width="250" height="55"></a>
<a href="https://trendshift.io/repositories/360581" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/trendshift/repositories/360581/daily?language=Assembly" alt="Trendshift, Assembly repository of the day" width="250" height="55"></a>
<a href="https://trendshift.io/repositories/360581?utm_source=trendshift-badge&amp;utm_medium=badge&amp;utm_campaign=badge-trendshift-360581" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/trendshift/repositories/360581/daily?language=Zig" alt="MrTangLuyao/sniplite | Trendshift" width="250" height="55"/></a>

[**Download**](#download) | [Default shortcuts](#default-shortcuts) | [Changelog](changelog.md)

<a href="pics/sniplite-2.0.webp"><img src="pics/sniplite-2.0.webp" width="100%" alt="What’s new in sniplite 2.0"></a>

<img src="pics/demo-edit.png" alt="Select an area and draw circles, arrows, text and numbers right on it" width="66%">
<br>
<img src="pics/demo-select.png" alt="Before a capture, the window or control under the mouse is found for you. The magnifier shows pixels and colors" width="32.5%"> <img src="pics/demo-pin.png" alt="Pin a screenshot or text on top of the screen. The wheel zooms" width="32.5%">
<br>
<img src="pics/demo-ocr.png" alt="Read the text of what you select. A table keeps its columns" width="66%">
<br>
<img src="pics/demo-long.png" alt="Scroll a page and it is stitched into one long screenshot" width="66%">

</div>

## Features

- **Fast** Low-level optimizations for each platform keep screen capture fast.
- **Lightweight** The `portable_extreme` download is under 500 KiB and needs no extra runtime.
- **Capture** Select a region, window or control, capture across displays or scroll through a long page.
- **Annotate** Add arrows, text or mosaics and edit them later.
- **Smart shapes** In Capture preferences, enable “Recognize shapes drawn with the pen”. Draw a circle, ellipse, triangle, rectangle, line or arrow in one stroke. You can also draw a straight shaft, release the pen, then draw a V or triangular head pointing forward at the end of the line. Undo once to restore the shaft. Unrecognized strokes stay freehand.
- **Pin** Keep images or text on top, scroll to zoom and press `Space` to edit.
- **Merge pins** Right-click a pin and choose **Merge pins** for a row, column or grid. By default all visible pins are used. To limit the set, check **Include in merge** on at least two pins. The new pin preserves HDR highlights and opens alongside the originals.
- **Pick colors** Click any pixel to copy its HEX or RGB value.
- **OCR** Read text and tables from images offline.
- **Record** Record a region as MP4 or GIF, or as WMV on Windows.
- **MCP** Capture and annotate images with 15 built-in MCP tools.
- **Command line** Use scripts to take screenshots, read text or record video.
- **Languages** Choose from eight languages or follow the system setting.

> [!NOTE]
> Many of sniplite’s interactions were inspired by Snipaste. Thanks to its developer for making screen capture feel so natural.

> [!IMPORTANT]
> This project is not affiliated with [https://github.com/GxDongV/SnipLite](https://github.com/GxDongV/SnipLite).

## Download

Windows 10 2004+ / 11 (x64)　|　macOS 14+ (Apple silicon / Intel)

Update the installed edition in the app or download a new portable copy from [Releases](https://github.com/MrTangLuyao/sniplite/releases/latest).

| Edition | Recording | OCR | MCP | In-app updates |
| --- | --- | --- | --- | --- |
| Installer | Yes | PP-OCR on demand | Yes | Yes |
| Portable `portable_full` | Yes | PP-OCRv6 Tiny included | Yes | No |
| Portable `portable_standard` | Yes | No | No | No |
| Portable `portable_extreme` | No | No | No | No |

If you use sniplite 1.7.0 or 1.7.1 on Windows, run the installer once in the original folder.

On Mac, drag sniplite to Applications, open it and allow Screen Recording.

Online OCR sends images to the selected service, as explained in the [OCR guide](docs/ocr.md).

## Default shortcuts

| Action | Windows | macOS |
| --- | --- | --- |
| Start a capture | `F1` | `F1` |
| Save the display under the pointer | `Shift+F1` | `Shift+F1` |
| Pin an image or text from the clipboard | `F3` | `F3` |
| Hide or show all pins | `Shift+F3` | `Shift+F3` |
| Select an area for OCR | `F4` | `F4` |
| Recognize text and copy it | `Shift+F4` | `Shift+F4` |
| Select a recording area or stop recording (global) | `Ctrl+Shift+R` | `Ctrl+Shift+R` |
| Copy the selection | `Enter` | `Return` |
| Save the selection | `Ctrl+S` | `Cmd+S` |
| Pin the selection | `Ctrl+T` | `Cmd+T` |
| Start a scrolling capture | `Ctrl+L` | `Cmd+L` |
| Record the selection | `Ctrl+Shift+R` | `Cmd+Shift+R` |
| Edit a pinned image | `Space` | `Space` |
| Cancel | `Esc` | `Esc` |

Open **Preferences > Hotkeys** from the Windows system tray or the Mac menu bar to customize shortcuts. On some Mac keyboards, hold `Fn` to use the function keys.

<img src="pics/ui/en.png" alt="sniplite preferences" width="66%">

For timed recording, open **Preferences > Recording > Stop after** and choose 30 minutes, 1 hour or 2 hours. The toolbar counts down from the first frame, excluding pauses. At zero the recording uses the usual stop and save action. The limit is off by default and does not apply to direct `record start` commands.

## History

At the start of a capture, press `R` to restore the last selection or `PgUp` to open history.

Hover over a pin and use `PgUp` and `PgDn` to browse, then press `Esc` to return to the original.

You can also hold `Alt` (`Option` on Mac) and press `↑` or `↓`.

## Command line and MCP

| Command | Action |
| --- | --- |
| `sniplite capture` | Start a capture |
| `sniplite pin` | Pin the clipboard contents |
| `sniplite pick` | Open the color picker |
| `sniplite ocr` | Select an area for OCR |
| `sniplite record select` | Select a recording area |
| `sniplite mcp config` | Print the MCP configuration |
| `sniplite ocr image.png --json` | Read text from an image and return JSON |
| `sniplite capture --full --out shot.png` | Save a full-screen capture |
| `sniplite capture --rect 0,0,800,600 --pin` | Capture and pin a region |

Run `sniplite help` for all commands or see the [automation guide](docs/automation.md) for examples.

## Build

Install Zig 0.17.1 and run `zig build` in the project root to get the executable in `zig-out/bin`.

Use `zig build test` for tests and `zig build package` for packaging. The [build guide](docs/architecture.md#building) lists the tools you need.

## License

sniplite is available under the [MIT License](LICENSE). The optional [offline OCR package](https://github.com/MrTangLuyao/sniplite-ocr) uses the following components.

- [ONNX Runtime](https://github.com/microsoft/onnxruntime) (MIT) and, on Windows, the [VC++ runtime](https://learn.microsoft.com/cpp/windows/redistributing-visual-cpp-files).
- [PaddleOCR](https://github.com/PaddlePaddle/PaddleOCR) models (Apache 2.0) converted to ONNX by [RapidOCR](https://github.com/RapidAI/RapidOCR).
