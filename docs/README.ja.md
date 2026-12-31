<div align="center">

<img src="../pics/icon.png" width="96" alt="sniplite のアイコン">

# sniplite

**軽くて速いスクリーンショットとピン留めのツール**

[![English](https://img.shields.io/badge/English-eaeef2?style=flat-square)](../README.md) [![简体中文](https://img.shields.io/badge/%E7%AE%80%E4%BD%93%E4%B8%AD%E6%96%87-eaeef2?style=flat-square)](README.zh-CN.md) [![繁體中文](https://img.shields.io/badge/%E7%B9%81%E9%AB%94%E4%B8%AD%E6%96%87-eaeef2?style=flat-square)](README.zh-TW.md) [![日本語](https://img.shields.io/badge/%E6%97%A5%E6%9C%AC%E8%AA%9E-1677e5?style=flat-square)](README.ja.md) [![한국어](https://img.shields.io/badge/%ED%95%9C%EA%B5%AD%EC%96%B4-eaeef2?style=flat-square)](README.ko.md) [![Français](https://img.shields.io/badge/Fran%C3%A7ais-eaeef2?style=flat-square)](README.fr.md) [![Deutsch](https://img.shields.io/badge/Deutsch-eaeef2?style=flat-square)](README.de.md) [![Español](https://img.shields.io/badge/Espa%C3%B1ol-eaeef2?style=flat-square)](README.es.md)

[![バージョン](https://img.shields.io/github/v/release/MrTangLuyao/sniplite?label=%E3%83%90%E3%83%BC%E3%82%B8%E3%83%A7%E3%83%B3&style=flat-square&color=1677e5)](https://github.com/MrTangLuyao/sniplite/releases) [![対応 OS](https://img.shields.io/badge/%E5%AF%BE%E5%BF%9C%20OS-Windows%20%2F%20macOS-3b82f6?style=flat-square)](#ダウンロード) [![ライセンス](https://img.shields.io/badge/%E3%83%A9%E3%82%A4%E3%82%BB%E3%83%B3%E3%82%B9-MIT-3b82f6?style=flat-square)](../LICENSE)

<a href="https://trendshift.io/repositories/360581" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/trendshift/repositories/360581/weekly?language=Assembly" alt="Trendshift Assembly 週間ランキング" width="250" height="55"></a>
<a href="https://trendshift.io/repositories/360581" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/trendshift/repositories/360581/daily?language=Assembly" alt="Trendshift Assembly 日間ランキング" width="250" height="55"></a>
<a href="https://trendshift.io/repositories/360581?utm_source=trendshift-badge&amp;utm_medium=badge&amp;utm_campaign=badge-trendshift-360581" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/trendshift/repositories/360581/daily?language=Zig" alt="MrTangLuyao/sniplite | Trendshift" width="250" height="55"/></a>

[**ダウンロード**](#ダウンロード) | [基本ショートカット](#基本ショートカット) | [変更履歴](../changelog.md)

<a href="../pics/sniplite-2.0.webp"><img src="../pics/sniplite-2.0.webp" width="100%" alt="sniplite 2.0 の新機能"></a>

<img src="../pics/demo-edit.png" alt="範囲を選んで、その上に丸、矢印、文字、番号を直接描けます" width="66%">
<br>
<img src="../pics/demo-select.png" alt="キャプチャ前にマウスの下のウィンドウやコントロールを自動で検出。拡大鏡でピクセルと色を確認できます" width="32.5%"> <img src="../pics/demo-pin.png" alt="スクリーンショットや文字を画面の最前面にピン留め。ホイールで拡大縮小" width="32.5%">
<br>
<img src="../pics/demo-ocr.png" alt="選択範囲の文字を読み取ります。表は列を保ちます" width="66%">
<br>
<img src="../pics/demo-long.png" alt="ページをスクロールすると 1 枚の長いスクリーンショットになります" width="66%">

</div>

## 特長

- **高速**　各 OS に合わせて内部処理を最適化し、高速に画面をキャプチャします。
- **軽量**　`portable_extreme` のダウンロードサイズは 500 KiB 未満で、追加のランタイムは不要です。
- **スクリーンショット**　範囲やウィンドウ、ボタンなどを選んで撮影でき、複数画面にまたがるキャプチャやスクロールキャプチャにも対応します。
- **注釈**　矢印や文字、モザイクを加えた後も、個別に編集できます。
- **ピン留め**　画像やテキストを画面に固定し、ホイールで拡大縮小、スペースキーで編集できます。
- **スポイト**　画面上のどの色でも、クリックひとつで HEX または RGB の値をコピーできます。
- **文字認識**　画像内の文字や表をオフラインで読み取ります。
- **画面録画**　選んだ範囲を MP4 や GIF で録画でき、Windows では WMV にも対応します。
- **MCP**　MCP クライアントから直接画面をキャプチャし、注釈を加えられます。
- **コマンドライン**　スクリプトで画面のキャプチャや文字認識、録画をまとめて実行できます。
- **多言語対応**　8 言語に対応し、既定ではシステムの言語に合わせます。

> [!NOTE]
> sniplite の操作は、直感的で使いやすい Snipaste をお手本にしています。Snipaste の開発者に敬意を表します。

> [!IMPORTANT]
> このプロジェクトは [https://github.com/GxDongV/SnipLite](https://github.com/GxDongV/SnipLite) とは無関係です。

## ダウンロード

Windows 10 2004+ / 11 (x64)　|　macOS 14+ (Apple シリコン / Intel)

インストール版はアプリ内で更新でき、ポータブル版は [Releases](https://github.com/MrTangLuyao/sniplite/releases/latest) から最新版をダウンロードして手動で更新します。

| エディション | 録画 | OCR | MCP | アプリ内更新 |
| --- | --- | --- | --- | --- |
| インストール版 | 対応 | 必要に応じてダウンロード | 対応 | 対応 |
| `portable_full` | 対応 | PP-OCRv6 Tiny を同梱 | 対応 | なし |
| `portable_standard` | 対応 | なし | なし | なし |
| `portable_extreme` | なし | なし | なし | なし |

Windows 版 1.7.0 または 1.7.1 をお使いの方は、今回のみ従来と同じフォルダーに手動でインストールしてください。

Mac で初めて使うときは、sniplite をアプリケーションフォルダにドラッグし、起動してから画面収録を許可してください。

オンライン OCR では、選んだサービスに画像が送信されます。詳しくは [OCR ガイド](ocr.md)をご覧ください。

## 基本ショートカット

| 操作 | Windows | macOS |
| --- | --- | --- |
| キャプチャを開始 | `F1` | `F1` |
| ポインタのある画面を保存 | `Shift+F1` | `Shift+F1` |
| クリップボードの画像や文字をピン留め | `F3` | `F3` |
| すべてのピンを表示または非表示 | `Shift+F3` | `Shift+F3` |
| 文字認識 | `F4` | `F4` |
| 認識した文字を直接コピー | `Shift+F4` | `Shift+F4` |
| 録画範囲の選択、録画の停止（グローバル） | `Ctrl+Shift+R` | `Control+Shift+R` |
| 選択範囲をコピー | `Enter` | `Return` |
| 選択範囲を保存 | `Ctrl+S` | `Command+S` |
| 選択範囲をピン留め | `Ctrl+T` | `Command+T` |
| スクロールキャプチャ | `Ctrl+L` | `Command+L` |
| 選択範囲を録画 | `Ctrl+Shift+R` | `Command+Shift+R` |
| ピン留めした画像を編集 | `Space` | `Space` |
| キャンセル | `Esc` | `Esc` |

Windows の通知領域または Mac のメニューバーから **設定 > ホットキー** を開くと、ショートカットを変更できます。Mac のファンクションキーは、キーボードの設定によっては `Fn` を押しながら使います。

<img src="../pics/ui/en.png" alt="sniplite 設定" width="66%">

## 履歴

キャプチャ開始時に `R` で前回の選択範囲を復元でき、`PgUp` で履歴が開きます。

ピン留めした画像にポインタを合わせ、Windows では `Alt`、Mac では `Option` を押しながら `↑` と `↓` で履歴をたどり、`Esc` で元の画像に戻れます。

## コマンドラインと MCP

| コマンド | 操作 |
| --- | --- |
| `sniplite capture` | キャプチャを開始 |
| `sniplite pin` | クリップボードの内容をピン留め |
| `sniplite pick` | スポイトを開く |
| `sniplite ocr` | 範囲を選んで文字を認識 |
| `sniplite record select` | 録画範囲を選択 |
| `sniplite mcp config` | MCP の接続設定を出力 |
| `sniplite ocr image.png --json` | 画像の文字を認識して結果を JSON で返す |
| `sniplite capture --full --out shot.png` | 画面全体をキャプチャして保存 |
| `sniplite capture --rect 0,0,800,600 --pin` | 指定範囲をキャプチャしてピン留め |

コマンド一覧は `sniplite help` で確認できます。その他の使用例は[自動化ガイド](automation.md)をご覧ください。

## ビルド

Zig 0.17.1 をインストールし、プロジェクトのルートで `zig build` を実行すると、`zig-out/bin` に実行ファイルが生成されます。

`zig build test` でテストを実行し、`zig build package` でパッケージを作成します。詳しくは[ビルド手順](architecture.md#building)をご覧ください。

## ライセンス

[MIT ライセンス](../LICENSE)で公開しています。[オフライン OCR の配布元とライセンス](https://github.com/MrTangLuyao/sniplite-ocr)もご確認ください。

- [ONNX Runtime](https://github.com/microsoft/onnxruntime)（MIT）および Windows 用の [VC++ ランタイム](https://learn.microsoft.com/cpp/windows/redistributing-visual-cpp-files)
- [PaddleOCR](https://github.com/PaddlePaddle/PaddleOCR) の PP-OCR モデル（Apache 2.0）、ONNX 変換は [RapidOCR](https://github.com/RapidAI/RapidOCR) より
