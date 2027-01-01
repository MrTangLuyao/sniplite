<div align="center">

<img src="../pics/icon.png" width="96" alt="sniplite 图标">

# sniplite

**轻量快速的截图贴图工具**

[![English](https://img.shields.io/badge/English-eaeef2?style=flat-square)](../README.md) [![简体中文](https://img.shields.io/badge/%E7%AE%80%E4%BD%93%E4%B8%AD%E6%96%87-1677e5?style=flat-square)](README.zh-CN.md) [![繁體中文](https://img.shields.io/badge/%E7%B9%81%E9%AB%94%E4%B8%AD%E6%96%87-eaeef2?style=flat-square)](README.zh-TW.md) [![日本語](https://img.shields.io/badge/%E6%97%A5%E6%9C%AC%E8%AA%9E-eaeef2?style=flat-square)](README.ja.md) [![한국어](https://img.shields.io/badge/%ED%95%9C%EA%B5%AD%EC%96%B4-eaeef2?style=flat-square)](README.ko.md) [![Français](https://img.shields.io/badge/Fran%C3%A7ais-eaeef2?style=flat-square)](README.fr.md) [![Deutsch](https://img.shields.io/badge/Deutsch-eaeef2?style=flat-square)](README.de.md) [![Español](https://img.shields.io/badge/Espa%C3%B1ol-eaeef2?style=flat-square)](README.es.md)

[![版本](https://img.shields.io/github/v/release/MrTangLuyao/sniplite?label=%E7%89%88%E6%9C%AC&style=flat-square&color=1677e5)](https://github.com/MrTangLuyao/sniplite/releases) [![系统](https://img.shields.io/badge/%E7%B3%BB%E7%BB%9F-Windows%2010%20%2F%2011%20%2B%20macOS%2014%2B-3b82f6?style=flat-square)](#下载) [![许可证](https://img.shields.io/badge/%E8%AE%B8%E5%8F%AF%E8%AF%81-MIT-3b82f6?style=flat-square)](../LICENSE)

<a href="https://trendshift.io/repositories/360581" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/trendshift/repositories/360581/weekly?language=Assembly" alt="Trendshift Assembly 周榜" width="250" height="55"></a>
<a href="https://trendshift.io/repositories/360581" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/trendshift/repositories/360581/daily?language=Assembly" alt="Trendshift Assembly 日榜" width="250" height="55"></a>
<a href="https://trendshift.io/repositories/360581?utm_source=trendshift-badge&amp;utm_medium=badge&amp;utm_campaign=badge-trendshift-360581" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/trendshift/repositories/360581/daily?language=Zig" alt="MrTangLuyao/sniplite | Trendshift" width="250" height="55"/></a>

[**下载**](#下载) | [默认快捷键](#默认快捷键) | [贴图历史](#贴图历史) | [更新日志](../chagelog_cn.md)

<a href="../pics/sniplite-2.0-cn.webp"><img src="../pics/sniplite-2.0-cn.webp" width="100%" alt="sniplite 2.0 新功能"></a>

<img src="../pics/zh/demo-edit.png" alt="框选一块区域，直接在上面画圈、箭头、文字和序号" width="66%">
<br>
<img src="../pics/zh/demo-select.png" alt="截图前自动识别鼠标下的窗口和控件，放大镜能看清像素和颜色" width="32.5%"> <img src="../pics/zh/demo-pin.png" alt="把截图或文字钉在屏幕最上层，滚轮缩放" width="32.5%">
<br>
<img src="../pics/zh/demo-ocr.png" alt="识别选区里的文字，表格保持分列" width="66%">
<br>
<img src="../pics/zh/demo-long.png" alt="滚动页面，自动拼成一张长截图" width="66%">

</div>

## 特色

- **快**　针对各平台做底层优化，追求极致的截图性能。
- **轻**　无需额外运行库，极简版 `portable_extreme` 下载体积不到 500 KiB。
- **截图**　框选区域或自动识别窗口和控件，支持跨屏和滚动截图。
- **标注**　画箭头、加文字、打马赛克，画完还能改。在“首选项 → 截图”开启“智能识别画笔手绘图形”后，用画笔一笔画出圆、椭圆、三角形、矩形、直线或箭头，松开鼠标即可自动规整。画箭头也可以分两笔：先画直线并松开，再在收笔端画一个指向前方的尖角或三角形。两笔自动合并，撤销一次可恢复直线。未识别的笔迹保持原样。
- **贴图**　把图片或文字钉在屏幕上，滚轮缩放，空格编辑。
- **取色**　单击屏幕任意一点，复制 HEX 或 RGB 色值。
- **文字识别**　离线识别图片里的文字和表格。
- **录屏**　框选区域录成 MP4 或 GIF，Windows 还支持 WMV。
- **MCP**　内置 15 个工具，支持截图、标注和贴图。
- **命令行**　用脚本截图、识别文字或录屏。
- **多语言**　内置 8 种语言，默认跟随系统。

> [!NOTE]
> sniplite 的许多交互都借鉴了 Snipaste，向 Snipaste 的开发者致敬。

> [!IMPORTANT]
> 本项目与 [https://github.com/GxDongV/SnipLite](https://github.com/GxDongV/SnipLite) 无关

## 下载

Windows 10 2004+ / 11 (x64)　|　macOS 14+ (Apple 芯片或 Intel)

前往 [Releases](https://github.com/MrTangLuyao/sniplite/releases/latest) 下载，安装版可在应用内更新，便携版需手动更新。

| 版本 | 录屏 | 文字识别 | MCP | 应用内更新 |
| --- | --- | --- | --- | --- |
| 安装版 | 有 | 按需下载 | 有 | 有 |
| 便携完整版 `portable_full` | 有 | 内置 PP-OCRv6 Tiny | 有 | 无 |
| 便携标准版 `portable_standard` | 有 | 无 | 无 | 无 |
| 便携极简版 `portable_extreme` | 无 | 无 | 无 | 无 |

Windows 版 1.7.0 和 1.7.1 需要手动覆盖安装一次。

首次在 Mac 上使用，请把 sniplite 拖到“应用程序”，打开后允许屏幕录制。

在线识别会将图片发给所选服务，详见[文字识别指南](ocr.md)。

## 默认快捷键

| 操作 | Windows | macOS |
| --- | --- | --- |
| 截图 | `F1` | `F1` |
| 保存鼠标所在屏幕 | `Shift+F1` | `Shift+F1` |
| 贴出剪贴板图片或文字 | `F3` | `F3` |
| 隐藏或显示所有贴图 | `Shift+F3` | `Shift+F3` |
| 框选识字 | `F4` | `F4` |
| 识字后直接复制 | `Shift+F4` | `Shift+F4` |
| 选择录屏区域，录制中再按停止 | `Ctrl+Shift+R` | `Control+Shift+R` |
| 复制选区 | `Enter` | `Return` |
| 保存选区 | `Ctrl+S` | `Command+S` |
| 将选区贴到屏幕上 | `Ctrl+T` | `Command+T` |
| 开始滚动截图 | `Ctrl+L` | `Command+L` |
| 录制当前选区 | `Ctrl+Shift+R` | `Command+Shift+R` |
| 编辑贴图 | `空格` | `空格` |
| 取消 | `Esc` | `Esc` |

从 Windows 托盘或 Mac 菜单栏打开“首选项 > 快捷键”即可修改。部分 Mac 键盘需要按住 `Fn` 才能使用功能键。

<img src="../pics/ui/zh-CN.png" alt="sniplite 首选项" width="66%">

在**首选项 > 录屏 > 定时停止**中可选择 30 分钟、1 小时或 2 小时。工具栏从录到第一帧开始倒计时，暂停时停止计时。到点后会自动停止并按正常流程保存。默认关闭，命令行直接执行 `record start` 时不受影响。

## 贴图历史

截图时按 `R` 恢复上次选区，按 `PgUp` 打开历史。

鼠标移到贴图上，用 `PgUp` 和 `PgDn` 翻页，按 `Esc` 回到原图。

没有翻页键时，按住 `Alt`（Mac 用 `Option`），再按 `↑` 或 `↓`。

## 合并贴图

右键点击贴图，打开“合并贴图”，选择横向、纵向或网格拼接。默认使用所有可见贴图。只合并其中几张时，先在每张目标贴图上勾选“选中此贴图参与合并”，至少选两张。合并成功后自动清除勾选，原贴图仍在。

横向按窗口从左到右排列，纵向和网格按从上到下、同高从左到右排列。使用原图分辨率，空白处填白。合并时保留 HDR 高光。

## 命令行与 MCP

| 命令 | 作用 |
| --- | --- |
| `sniplite capture` | 开始截图 |
| `sniplite pin` | 贴出剪贴板里的图片或文字 |
| `sniplite pick` | 打开取色器 |
| `sniplite ocr` | 框选识别文字 |
| `sniplite record select` | 选择录屏区域 |
| `sniplite mcp config` | 输出 MCP 配置 |
| `sniplite ocr image.png --json` | 识别图片并返回 JSON |
| `sniplite capture --full --out shot.png` | 全屏截图并保存 |
| `sniplite capture --rect 0,0,800,600 --pin` | 截取指定区域并贴图 |

用 `sniplite help` 查看全部命令，更多示例见[自动化指南](automation.md)。

## 编译

装好 Zig 0.17.1，在项目根目录运行 `zig build`，编译好的程序就在 `zig-out/bin` 里。

跑测试用 `zig build test`，打包用 `zig build package`，具体要求见[编译说明](architecture.md#building)。

## 许可证

sniplite 以 [MIT](../LICENSE) 协议开源。[离线 OCR 资源](https://github.com/MrTangLuyao/sniplite-ocr) 使用以下组件。

- [ONNX Runtime](https://github.com/microsoft/onnxruntime)（MIT），Windows 版还包含 [VC++ 运行库](https://learn.microsoft.com/cpp/windows/redistributing-visual-cpp-files)。
- [PaddleOCR](https://github.com/PaddlePaddle/PaddleOCR) 模型（Apache 2.0），由 [RapidOCR](https://github.com/RapidAI/RapidOCR) 转换为 ONNX 格式。
