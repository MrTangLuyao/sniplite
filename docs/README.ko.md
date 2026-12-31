<div align="center">

<img src="../pics/icon.png" width="96" alt="sniplite 아이콘">

# sniplite

**가볍고 빠른 화면 캡처 및 고정 도구**

[![English](https://img.shields.io/badge/English-eaeef2?style=flat-square)](../README.md) [![简体中文](https://img.shields.io/badge/%E7%AE%80%E4%BD%93%E4%B8%AD%E6%96%87-eaeef2?style=flat-square)](README.zh-CN.md) [![繁體中文](https://img.shields.io/badge/%E7%B9%81%E9%AB%94%E4%B8%AD%E6%96%87-eaeef2?style=flat-square)](README.zh-TW.md) [![日本語](https://img.shields.io/badge/%E6%97%A5%E6%9C%AC%E8%AA%9E-eaeef2?style=flat-square)](README.ja.md) [![한국어](https://img.shields.io/badge/%ED%95%9C%EA%B5%AD%EC%96%B4-1677e5?style=flat-square)](README.ko.md) [![Français](https://img.shields.io/badge/Fran%C3%A7ais-eaeef2?style=flat-square)](README.fr.md) [![Deutsch](https://img.shields.io/badge/Deutsch-eaeef2?style=flat-square)](README.de.md) [![Español](https://img.shields.io/badge/Espa%C3%B1ol-eaeef2?style=flat-square)](README.es.md)

[![버전](https://img.shields.io/github/v/release/MrTangLuyao/sniplite?label=%EB%B2%84%EC%A0%84&style=flat-square&color=1677e5)](https://github.com/MrTangLuyao/sniplite/releases) [![시스템](https://img.shields.io/badge/%EC%8B%9C%EC%8A%A4%ED%85%9C-Windows%20%2F%20macOS-3b82f6?style=flat-square)](#다운로드) [![라이선스](https://img.shields.io/badge/%EB%9D%BC%EC%9D%B4%EC%84%A0%EC%8A%A4-MIT-3b82f6?style=flat-square)](../LICENSE)

<a href="https://trendshift.io/repositories/360581" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/trendshift/repositories/360581/weekly?language=Assembly" alt="Trendshift Assembly 주간 순위" width="250" height="55"></a>
<a href="https://trendshift.io/repositories/360581" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/trendshift/repositories/360581/daily?language=Assembly" alt="Trendshift Assembly 일간 순위" width="250" height="55"></a>
<a href="https://trendshift.io/repositories/360581?utm_source=trendshift-badge&amp;utm_medium=badge&amp;utm_campaign=badge-trendshift-360581" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/trendshift/repositories/360581/daily?language=Zig" alt="MrTangLuyao/sniplite | Trendshift" width="250" height="55"/></a>

[**다운로드**](#다운로드) | [기본 단축키](#기본-단축키) | [변경 기록](../changelog.md)

<a href="../pics/sniplite-2.0.webp"><img src="../pics/sniplite-2.0.webp" width="100%" alt="sniplite 2.0의 새 기능"></a>

<img src="../pics/demo-edit.png" alt="영역을 선택하고 그 위에 바로 원, 화살표, 텍스트, 번호를 그립니다" width="66%">
<br>
<img src="../pics/demo-select.png" alt="캡처 전에 마우스 아래의 창과 컨트롤을 자동으로 찾아 주고, 돋보기로 픽셀과 색을 확인할 수 있습니다" width="32.5%"> <img src="../pics/demo-pin.png" alt="스크린샷이나 텍스트를 모든 창 위에 고정하고 휠로 확대/축소합니다" width="32.5%">
<br>
<img src="../pics/demo-ocr.png" alt="선택한 영역의 글자를 읽습니다. 표는 열을 유지합니다" width="66%">
<br>
<img src="../pics/demo-long.png" alt="페이지를 스크롤하면 하나의 긴 스크린샷으로 이어집니다" width="66%">

</div>

## 특징

- **빠른 캡처** 각 운영체제에 맞춰 내부 처리를 최적화해 화면을 빠르게 캡처합니다.
- **작은 용량** `portable_extreme`의 다운로드 크기는 500 KiB 미만이며 별도 런타임이 필요 없습니다.
- **화면 캡처** 영역, 창, 버튼 등을 선택해 캡처할 수 있으며 여러 화면에 걸친 캡처와 스크롤 캡처도 지원합니다.
- **주석** 화살표와 글자를 추가하거나 모자이크로 가린 뒤에도 각각 수정할 수 있습니다.
- **화면 고정** 이미지나 텍스트를 화면에 고정하고 휠로 크기를 조절하거나 스페이스바로 편집할 수 있습니다.
- **색상 추출** 화면 어디든 한 번 클릭해 HEX 또는 RGB 색상 값을 복사합니다.
- **글자 인식** 이미지 속 글자와 표를 오프라인으로 읽어 냅니다.
- **화면 녹화** 선택한 영역을 MP4나 GIF로 녹화할 수 있으며 Windows에서는 WMV도 지원합니다.
- **MCP** MCP 클라이언트에서 직접 화면을 캡처하고 주석을 달 수 있습니다.
- **명령줄** 스크립트로 화면 캡처, 글자 인식, 녹화를 일괄 처리할 수 있습니다.
- **다국어 지원** 8개 언어를 지원하며 기본적으로 시스템 언어를 따릅니다.

> [!NOTE]
> sniplite의 조작 방식은 직관적이고 사용하기 편한 Snipaste에서 많은 영감을 받았습니다. Snipaste 개발자분께 깊은 경의를 표합니다.

> [!IMPORTANT]
> 이 프로젝트는 [https://github.com/GxDongV/SnipLite](https://github.com/GxDongV/SnipLite)와 무관합니다.

## 다운로드

Windows 10 2004+ / 11 (x64)　|　macOS 14+ (Apple Silicon / Intel)

설치형은 앱에서 바로 업데이트할 수 있고 포터블 버전은 [Releases](https://github.com/MrTangLuyao/sniplite/releases/latest)에서 최신 버전을 받아 직접 업데이트합니다.

| 버전 | 녹화 | OCR | MCP | 앱 내 업데이트 |
| --- | --- | --- | --- | --- |
| 설치형 | 지원 | 필요할 때 다운로드 | 지원 | 지원 |
| `portable_full` | 지원 | PP-OCRv6 Tiny 포함 | 지원 | 미지원 |
| `portable_standard` | 지원 | 미지원 | 미지원 | 미지원 |
| `portable_extreme` | 미지원 | 미지원 | 미지원 | 미지원 |

Windows용 1.7.0 또는 1.7.1을 사용 중이라면 이번 한 번만 기존 폴더에 직접 설치하세요.

Mac에서 처음 사용할 때는 sniplite를 응용 프로그램 폴더로 드래그한 뒤 앱을 열고 화면 기록을 허용하세요.

온라인 OCR을 사용하면 선택한 서비스로 이미지가 전송됩니다. 자세한 내용은 [OCR 안내](ocr.md)를 참고하세요.

## 기본 단축키

| 동작 | Windows | macOS |
| --- | --- | --- |
| 캡처 시작 | `F1` | `F1` |
| 포인터가 있는 화면 저장 | `Shift+F1` | `Shift+F1` |
| 클립보드의 이미지나 글자 고정 | `F3` | `F3` |
| 고정 이미지 모두 표시 또는 숨기기 | `Shift+F3` | `Shift+F3` |
| 글자 인식 | `F4` | `F4` |
| 인식한 글자 바로 복사 | `Shift+F4` | `Shift+F4` |
| 녹화 영역 선택 또는 녹화 중지(전역) | `Ctrl+Shift+R` | `Control+Shift+R` |
| 선택 영역 복사 | `Enter` | `Return` |
| 선택 영역 저장 | `Ctrl+S` | `Command+S` |
| 선택 영역 고정 | `Ctrl+T` | `Command+T` |
| 스크롤 캡처 | `Ctrl+L` | `Command+L` |
| 선택 영역 녹화 | `Ctrl+Shift+R` | `Command+Shift+R` |
| 고정 이미지 편집 | `Space` | `Space` |
| 취소 | `Esc` | `Esc` |

Windows 알림 영역이나 Mac 메뉴 막대에서 **설정 > 단축키**를 열어 단축키를 바꿀 수 있습니다. Mac 키보드 설정에 따라 기능 키를 누를 때 `Fn`을 함께 눌러야 할 수 있습니다.

<img src="../pics/ui/en.png" alt="sniplite 설정" width="66%">

## 기록

캡처를 시작한 뒤 `R`을 누르면 이전 선택 영역이 복원되고 `PgUp`을 누르면 기록이 열립니다.

고정 이미지에 포인터를 놓고 Windows에서는 `Alt`, Mac에서는 `Option`을 누른 채 `↑`와 `↓`로 기록을 넘겨 보고 `Esc`로 원래 이미지로 돌아갈 수 있습니다.

## 명령줄과 MCP

| 명령어 | 동작 |
| --- | --- |
| `sniplite capture` | 화면 캡처 시작 |
| `sniplite pin` | 클립보드 내용을 화면에 고정 |
| `sniplite pick` | 색상 추출기 열기 |
| `sniplite ocr` | 영역을 선택해 글자 인식 |
| `sniplite record select` | 녹화 영역 선택 |
| `sniplite mcp config` | MCP 연결 설정 출력 |
| `sniplite ocr image.png --json` | 이미지 속 글자를 인식해 JSON으로 결과 반환 |
| `sniplite capture --full --out shot.png` | 전체 화면을 캡처해 저장 |
| `sniplite capture --rect 0,0,800,600 --pin` | 지정한 영역을 캡처해 화면에 고정 |

전체 명령어는 `sniplite help`로 확인할 수 있습니다. 더 많은 예시는 [자동화 안내](automation.md)를 참고하세요.

## 빌드

Zig 0.17.1을 설치하고 프로젝트 루트에서 `zig build`를 실행하면 `zig-out/bin`에 실행 파일이 생성됩니다.

`zig build test`로 테스트를 실행하고 `zig build package`로 패키지를 만듭니다. 자세한 내용은 [빌드 안내](architecture.md#building)를 참고하세요.

## 라이선스

sniplite는 [MIT 라이선스](../LICENSE)로 공개합니다. [오프라인 OCR 리소스 출처와 라이선스](https://github.com/MrTangLuyao/sniplite-ocr)도 참고하세요.

- [ONNX Runtime](https://github.com/microsoft/onnxruntime)(MIT) 및 Windows용 [VC++ 런타임](https://learn.microsoft.com/cpp/windows/redistributing-visual-cpp-files)
- [PaddleOCR](https://github.com/PaddlePaddle/PaddleOCR)의 PP-OCR 모델(Apache 2.0), ONNX 변환은 [RapidOCR](https://github.com/RapidAI/RapidOCR) 제공
