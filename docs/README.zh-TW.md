<div align="center">

<img src="../pics/icon.png" width="96" alt="sniplite 圖示">

# sniplite

**輕巧快速的截圖貼圖工具**

[![English](https://img.shields.io/badge/English-eaeef2?style=flat-square)](../README.md) [![简体中文](https://img.shields.io/badge/%E7%AE%80%E4%BD%93%E4%B8%AD%E6%96%87-eaeef2?style=flat-square)](README.zh-CN.md) [![繁體中文](https://img.shields.io/badge/%E7%B9%81%E9%AB%94%E4%B8%AD%E6%96%87-1677e5?style=flat-square)](README.zh-TW.md) [![日本語](https://img.shields.io/badge/%E6%97%A5%E6%9C%AC%E8%AA%9E-eaeef2?style=flat-square)](README.ja.md) [![한국어](https://img.shields.io/badge/%ED%95%9C%EA%B5%AD%EC%96%B4-eaeef2?style=flat-square)](README.ko.md) [![Français](https://img.shields.io/badge/Fran%C3%A7ais-eaeef2?style=flat-square)](README.fr.md) [![Deutsch](https://img.shields.io/badge/Deutsch-eaeef2?style=flat-square)](README.de.md) [![Español](https://img.shields.io/badge/Espa%C3%B1ol-eaeef2?style=flat-square)](README.es.md)

[![版本](https://img.shields.io/github/v/release/MrTangLuyao/sniplite?label=%E7%89%88%E6%9C%AC&style=flat-square&color=1677e5)](https://github.com/MrTangLuyao/sniplite/releases) [![系統](https://img.shields.io/badge/%E7%B3%BB%E7%B5%B1-Windows%20%2F%20macOS-3b82f6?style=flat-square)](#下載) [![授權](https://img.shields.io/badge/%E6%8E%88%E6%AC%8A-MIT-3b82f6?style=flat-square)](../LICENSE)

<a href="https://trendshift.io/repositories/360581" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/trendshift/repositories/360581/weekly?language=Assembly" alt="Trendshift, Assembly 週榜" width="250" height="55"></a>
<a href="https://trendshift.io/repositories/360581" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/trendshift/repositories/360581/daily?language=Assembly" alt="Trendshift, Assembly 日榜" width="250" height="55"></a>
<a href="https://trendshift.io/repositories/360581?utm_source=trendshift-badge&amp;utm_medium=badge&amp;utm_campaign=badge-trendshift-360581" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/trendshift/repositories/360581/daily?language=Zig" alt="MrTangLuyao/sniplite | Trendshift" width="250" height="55"/></a>

[**下載**](#下載) | [預設快速鍵](#預設快速鍵) | [更新日誌](../chagelog_cn.md)

<a href="../pics/sniplite-2.0-cn.webp"><img src="../pics/sniplite-2.0-cn.webp" width="100%" alt="sniplite 2.0 新功能"></a>

<img src="../pics/zh/demo-edit.png" alt="框選一塊區域，直接在上面畫圈、箭頭、文字和序號" width="66%">
<br>
<img src="../pics/zh/demo-select.png" alt="截圖前自動辨識滑鼠下的視窗和控制項，放大鏡能看清像素和顏色" width="32.5%"> <img src="../pics/zh/demo-pin.png" alt="把截圖或文字釘在螢幕最上層，滾輪縮放" width="32.5%">
<br>
<img src="../pics/zh/demo-ocr.png" alt="辨識選取範圍裡的文字，表格保持分欄" width="66%">
<br>
<img src="../pics/zh/demo-long.png" alt="捲動頁面，自動拼成一張長截圖" width="66%">

</div>

## 特色

- **快**　針對各平台的底層做最佳化，追求極致的截圖效能。
- **輕**　無需額外安裝執行環境，極簡版 `portable_extreme` 下載大小不到 500 KiB。
- **截圖**　框選範圍或自動辨識視窗和控制項，支援跨螢幕與捲動截圖。
- **標註**　畫箭頭、加文字、打馬賽克，畫完還能改。
- **貼圖**　把圖片或文字釘在螢幕上，用滾輪縮放，按空白鍵編輯。
- **取色**　按一下就能複製螢幕上任一點的 HEX 或 RGB 色碼。
- **文字辨識**　離線辨識圖片中的文字和表格。
- **錄影**　框選範圍錄成 MP4 或 GIF，Windows 也支援 WMV。
- **MCP**　內建 15 個工具，支援截圖、標註和貼圖。
- **命令列**　用指令碼截圖、辨識文字或錄影。
- **多語言**　內建 8 種語言，預設跟隨系統。

> [!NOTE]
> sniplite 的許多操作都受到 Snipaste 啟發。感謝它的開發者把截圖體驗做得如此順手。

> [!IMPORTANT]
> 本專案與 [https://github.com/GxDongV/SnipLite](https://github.com/GxDongV/SnipLite) 無關

## 下載

Windows 10 2004+ / 11 (x64)　|　macOS 14+ (Apple 晶片或 Intel)

前往 [Releases](https://github.com/MrTangLuyao/sniplite/releases/latest) 下載，安裝版可在程式內更新，可攜版請手動更新。

| 版本 | 錄影 | 文字辨識 | MCP | 程式內更新 |
| --- | --- | --- | --- | --- |
| 安裝版 | 有 | PP-OCR 按需下載 | 有 | 有 |
| 可攜完整版 `portable_full` | 有 | 內含 PP-OCRv6 Tiny | 有 | 無 |
| 可攜標準版 `portable_standard` | 有 | 無 | 無 | 無 |
| 可攜極簡版 `portable_extreme` | 無 | 無 | 無 | 無 |

Windows 版 1.7.0 或 1.7.1 的使用者請手動安裝到原資料夾一次。

初次使用 Mac 版時，將 sniplite 拖到“應用程式”，開啟後允許螢幕錄製。

線上辨識會將圖片傳送給所選服務，詳見[文字辨識指南](ocr.md)。

## 預設快速鍵

| 操作 | Windows | macOS |
| --- | --- | --- |
| 開始截圖 | `F1` | `F1` |
| 儲存滑鼠指標所在螢幕的畫面 | `Shift+F1` | `Shift+F1` |
| 將剪貼簿裡的圖片或文字貼到螢幕上 | `F3` | `F3` |
| 隱藏或顯示所有貼圖 | `Shift+F3` | `Shift+F3` |
| 框選辨識文字 | `F4` | `F4` |
| 辨識並複製文字 | `Shift+F4` | `Shift+F4` |
| 選擇錄影範圍或停止錄影（全域） | `Ctrl+Shift+R` | `Ctrl+Shift+R` |
| 複製選取範圍 | `Enter` | `Return` |
| 儲存選取範圍 | `Ctrl+S` | `Cmd+S` |
| 將選取範圍貼到螢幕上 | `Ctrl+T` | `Cmd+T` |
| 開始捲動截圖 | `Ctrl+L` | `Cmd+L` |
| 錄製選取範圍 | `Ctrl+Shift+R` | `Cmd+Shift+R` |
| 編輯貼圖 | `空白鍵` | `空白鍵` |
| 取消 | `Esc` | `Esc` |

從 Windows 系統匣或 Mac 選單列開啟 **偏好設定 > 快速鍵**，即可自訂快速鍵。部分 Mac 鍵盤需按住 `Fn` 才能使用功能鍵。

<img src="../pics/ui/zh-CN.png" alt="sniplite 偏好設定" width="66%">

## 歷史紀錄

截圖時按 `R` 恢復上次選取的範圍，按 `PgUp` 開啟歷史紀錄。

將滑鼠移到貼圖上，用 `PgUp` 和 `PgDn` 翻頁，按 `Esc` 回到原圖。

沒有翻頁鍵也可以按住 `Alt`（Mac 用 `Option`），再按 `↑` 或 `↓`。

## 命令列與 MCP

| 指令 | 用途 |
| --- | --- |
| `sniplite capture` | 開始截圖 |
| `sniplite pin` | 釘選剪貼簿裡的圖片或文字 |
| `sniplite pick` | 開啟取色器 |
| `sniplite ocr` | 框選辨識文字 |
| `sniplite record select` | 選擇錄影範圍 |
| `sniplite mcp config` | 輸出 MCP 設定 |
| `sniplite ocr image.png --json` | 辨識圖片並傳回 JSON |
| `sniplite capture --full --out shot.png` | 擷取全螢幕並儲存 |
| `sniplite capture --rect 0,0,800,600 --pin` | 擷取指定範圍並釘選 |

用 `sniplite help` 查看所有指令，更多範例請見[自動化指南](automation.md)。

## 編譯

安裝 Zig 0.17.1，在專案根目錄執行 `zig build`，編譯好的程式就在 `zig-out/bin` 裡。

用 `zig build test` 執行測試，用 `zig build package` 打包，詳見[編譯說明](architecture.md#building)。

## 授權

sniplite 採用 [MIT 授權條款](../LICENSE)。選用的[離線 OCR 模組](https://github.com/MrTangLuyao/sniplite-ocr)使用以下元件。

- [ONNX Runtime](https://github.com/microsoft/onnxruntime)（MIT），Windows 另含 [VC++ 執行階段](https://learn.microsoft.com/cpp/windows/redistributing-visual-cpp-files)。
- [PaddleOCR](https://github.com/PaddlePaddle/PaddleOCR) 模型（Apache 2.0），由 [RapidOCR](https://github.com/RapidAI/RapidOCR) 轉換成 ONNX 格式。
