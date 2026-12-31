<div align="center">

<img src="../pics/icon.png" width="96" alt="sniplite-Symbol">

# sniplite

**Ein schlankes, schnelles Werkzeug zum Aufnehmen und Anheften von Screenshots**

[![English](https://img.shields.io/badge/English-eaeef2?style=flat-square)](../README.md) [![简体中文](https://img.shields.io/badge/%E7%AE%80%E4%BD%93%E4%B8%AD%E6%96%87-eaeef2?style=flat-square)](README.zh-CN.md) [![繁體中文](https://img.shields.io/badge/%E7%B9%81%E9%AB%94%E4%B8%AD%E6%96%87-eaeef2?style=flat-square)](README.zh-TW.md) [![日本語](https://img.shields.io/badge/%E6%97%A5%E6%9C%AC%E8%AA%9E-eaeef2?style=flat-square)](README.ja.md) [![한국어](https://img.shields.io/badge/%ED%95%9C%EA%B5%AD%EC%96%B4-eaeef2?style=flat-square)](README.ko.md) [![Français](https://img.shields.io/badge/Fran%C3%A7ais-eaeef2?style=flat-square)](README.fr.md) [![Deutsch](https://img.shields.io/badge/Deutsch-1677e5?style=flat-square)](README.de.md) [![Español](https://img.shields.io/badge/Espa%C3%B1ol-eaeef2?style=flat-square)](README.es.md)

[![Version](https://img.shields.io/github/v/release/MrTangLuyao/sniplite?label=Version&style=flat-square&color=1677e5)](https://github.com/MrTangLuyao/sniplite/releases) [![System](https://img.shields.io/badge/System-Windows%20%2F%20macOS-3b82f6?style=flat-square)](#download) [![Lizenz](https://img.shields.io/badge/Lizenz-MIT-3b82f6?style=flat-square)](../LICENSE)

<a href="https://trendshift.io/repositories/360581" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/trendshift/repositories/360581/weekly?language=Assembly" alt="Trendshift, Assembly-Wochenrangliste" width="250" height="55"></a>
<a href="https://trendshift.io/repositories/360581" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/trendshift/repositories/360581/daily?language=Assembly" alt="Trendshift, Assembly-Tagesrangliste" width="250" height="55"></a>
<a href="https://trendshift.io/repositories/360581?utm_source=trendshift-badge&amp;utm_medium=badge&amp;utm_campaign=badge-trendshift-360581" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/trendshift/repositories/360581/daily?language=Zig" alt="MrTangLuyao/sniplite | Trendshift" width="250" height="55"/></a>

[**Download**](#download) | [Standardtastenkürzel](#standardtastenkürzel) | [Änderungsprotokoll](../changelog.md)

<a href="../pics/sniplite-2.0.webp"><img src="../pics/sniplite-2.0.webp" width="100%" alt="Neues in sniplite 2.0"></a>

<img src="../pics/demo-edit.png" alt="Einen Bereich wählen und direkt darauf Kreise, Pfeile, Text und Nummern zeichnen" width="66%">
<br>
<img src="../pics/demo-select.png" alt="Vor der Aufnahme wird das Fenster oder Element unter der Maus erkannt. Die Lupe zeigt Pixel und Farben" width="32.5%"> <img src="../pics/demo-pin.png" alt="Einen Screenshot oder Text über allen Fenstern anheften. Das Mausrad zoomt" width="32.5%">
<br>
<img src="../pics/demo-ocr.png" alt="Den Text der Auswahl lesen. Eine Tabelle behält ihre Spalten" width="66%">
<br>
<img src="../pics/demo-long.png" alt="Eine ganze Seite beim Scrollen als langen Screenshot aufnehmen" width="66%">

</div>

## Funktionen

- **Schnell** Die Bildschirmaufnahme ist für jedes Betriebssystem bis ins Detail optimiert.
- **Schlank** Der Download von `portable_extreme` ist kleiner als 500 KiB und benötigt keine zusätzliche Laufzeitumgebung.
- **Screenshots** Nehmen Sie Bereiche, Fenster oder Bedienelemente auf, auch über mehrere Bildschirme hinweg oder beim Scrollen.
- **Anmerkungen** Fügen Sie Pfeile, Text oder Mosaike hinzu und bearbeiten Sie sie jederzeit.
- **Anheften** Heften Sie Bilder oder Text an, zoomen Sie mit dem Mausrad und drücken Sie zum Bearbeiten die Leertaste.
- **Farbpipette** Kopieren Sie mit einem Klick den HEX- oder RGB-Wert eines beliebigen Bildschirmpixels.
- **Texterkennung** Erkennen Sie Text und Tabellen in Bildern auch offline.
- **Bildschirmvideo** Nehmen Sie einen Bereich als MP4 oder GIF auf, unter Windows auch als WMV.
- **MCP** Ihr MCP-Client kann direkt Screenshots erstellen und mit Anmerkungen versehen.
- **Befehlszeile** Mit Skripten können Sie Screenshots, Texterkennung und Videoaufnahmen in Serie ausführen.
- **Sprachen** Die Oberfläche unterstützt acht Sprachen und verwendet standardmäßig die Systemsprache.

> [!NOTE]
> Viele Bedienideen stammen aus Snipaste. Vielen Dank an den Entwickler für die durchdachte Bedienung.

> [!IMPORTANT]
> Dieses Projekt steht in keiner Verbindung zu [https://github.com/GxDongV/SnipLite](https://github.com/GxDongV/SnipLite).

## Download

Windows 10 2004+ / 11 (x64)　|　macOS 14+ (Apple silicon / Intel)

Die installierte Ausgabe aktualisieren Sie direkt in der App, portable Ausgaben manuell über [Releases](https://github.com/MrTangLuyao/sniplite/releases/latest).

| Ausgabe | Bildschirmvideo | OCR | MCP | Integrierte Updates |
| --- | --- | --- | --- | --- |
| Installiert | Ja | PP-OCR bei Bedarf | Ja | Ja |
| Portabel `portable_full` | Ja | PP-OCRv6 Tiny enthalten | Ja | Nein |
| Portabel `portable_standard` | Ja | Nein | Nein | Nein |
| Portabel `portable_extreme` | Nein | Nein | Nein | Nein |

Wenn Sie unter Windows Version 1.7.0 oder 1.7.1 verwenden, installieren Sie das Update einmal manuell im bisherigen Ordner.

Ziehen Sie sniplite auf dem Mac in den Ordner „Programme“ und erlauben Sie beim ersten Start die Bildschirmaufnahme.

Die Online-Texterkennung sendet das Bild an den gewählten Dienst, wie in der [OCR-Anleitung](ocr.md) beschrieben.

## Standardtastenkürzel

| Aktion | Windows | macOS |
| --- | --- | --- |
| Screenshot starten | `F1` | `F1` |
| Bildschirm unter dem Mauszeiger speichern | `Umschalt+F1` | `Umschalt+F1` |
| Inhalt der Zwischenablage anheften | `F3` | `F3` |
| Angeheftete Bilder ein- oder ausblenden | `Umschalt+F3` | `Umschalt+F3` |
| Text erkennen | `F4` | `F4` |
| Text erkennen und kopieren | `Umschalt+F4` | `Umschalt+F4` |
| Aufnahmebereich wählen oder Videoaufnahme stoppen (global) | `Strg+Umschalt+R` | `Control+Umschalt+R` |
| Auswahl kopieren | `Eingabe` | `Return` |
| Auswahl speichern | `Strg+S` | `Cmd+S` |
| Auswahl anheften | `Strg+T` | `Cmd+T` |
| Scrollaufnahme starten | `Strg+L` | `Cmd+L` |
| Auswahl als Video aufnehmen | `Strg+Umschalt+R` | `Cmd+Umschalt+R` |
| Angeheftetes Bild bearbeiten | `Leertaste` | `Leertaste` |
| Abbrechen | `Esc` | `Esc` |

Öffnen Sie **Einstellungen > Tastenkürzel** über das Symbol im Infobereich von Windows oder in der Menüleiste von macOS. Je nach Mac-Tastatur brauchen Sie für die Funktionstasten zusätzlich `Fn`.

<img src="../pics/ui/en.png" alt="Einstellungen von sniplite" width="66%">

## Verlauf

Zu Beginn einer Aufnahme stellt `R` die letzte Auswahl wieder her und `PgUp` öffnet den Verlauf.

Über einem angehefteten Bild blättern Sie bei gedrückter `Alt`-Taste (Mac `Option`) mit `↑` oder `↓` und kehren mit `Esc` zum Original zurück.

## Befehlszeile und MCP

| Befehl | Ergebnis |
| --- | --- |
| `sniplite capture` | Startet einen Screenshot |
| `sniplite pin` | Heftet den Inhalt der Zwischenablage an |
| `sniplite pick` | Öffnet die Farbpipette |
| `sniplite ocr` | Lässt Sie einen Bereich für die Texterkennung auswählen |
| `sniplite record select` | Lässt Sie den Aufnahmebereich auswählen |
| `sniplite mcp config` | Gibt die MCP-Konfiguration aus |
| `sniplite ocr image.png --json` | Erkennt Text im Bild und gibt ihn als JSON aus |
| `sniplite capture --full --out shot.png` | Speichert einen Screenshot des gesamten Bildschirms |
| `sniplite capture --rect 0,0,800,600 --pin` | Nimmt den angegebenen Bereich auf und heftet ihn an |

Alle Befehle finden Sie unter `sniplite help`, weitere Beispiele in der [Anleitung zur Automatisierung](automation.md).

## Selbst kompilieren

Installieren Sie Zig 0.17.1 und führen Sie im Projektstamm `zig build` aus, um die Programmdatei in `zig-out/bin` zu erstellen.

Führen Sie mit `zig build test` die Tests aus und erstellen Sie mit `zig build package` die Pakete wie in der [Anleitung zum Kompilieren](architecture.md#building) beschrieben.

## Lizenz

sniplite steht unter der [MIT-Lizenz](../LICENSE). Die Quellen und Lizenzen der optionalen lokalen Texterkennung finden Sie unter [sniplite-ocr](https://github.com/MrTangLuyao/sniplite-ocr).

- [ONNX Runtime](https://github.com/microsoft/onnxruntime) (MIT) und unter Windows die [VC++-Laufzeitbibliotheken](https://learn.microsoft.com/cpp/windows/redistributing-visual-cpp-files).
- Modelle von [PaddleOCR](https://github.com/PaddlePaddle/PaddleOCR) (Apache 2.0), von [RapidOCR](https://github.com/RapidAI/RapidOCR) ins ONNX-Format konvertiert.
