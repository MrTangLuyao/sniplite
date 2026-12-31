<div align="center">

<img src="../pics/icon.png" width="96" alt="icono de sniplite">

# sniplite

**Una herramienta ligera y rápida para capturar y fijar imágenes**

[![English](https://img.shields.io/badge/English-eaeef2?style=flat-square)](../README.md) [![简体中文](https://img.shields.io/badge/%E7%AE%80%E4%BD%93%E4%B8%AD%E6%96%87-eaeef2?style=flat-square)](README.zh-CN.md) [![繁體中文](https://img.shields.io/badge/%E7%B9%81%E9%AB%94%E4%B8%AD%E6%96%87-eaeef2?style=flat-square)](README.zh-TW.md) [![日本語](https://img.shields.io/badge/%E6%97%A5%E6%9C%AC%E8%AA%9E-eaeef2?style=flat-square)](README.ja.md) [![한국어](https://img.shields.io/badge/%ED%95%9C%EA%B5%AD%EC%96%B4-eaeef2?style=flat-square)](README.ko.md) [![Français](https://img.shields.io/badge/Fran%C3%A7ais-eaeef2?style=flat-square)](README.fr.md) [![Deutsch](https://img.shields.io/badge/Deutsch-eaeef2?style=flat-square)](README.de.md) [![Español](https://img.shields.io/badge/Espa%C3%B1ol-1677e5?style=flat-square)](README.es.md)

[![versión](https://img.shields.io/github/v/release/MrTangLuyao/sniplite?label=versi%C3%B3n&style=flat-square&color=1677e5)](https://github.com/MrTangLuyao/sniplite/releases) [![sistema](https://img.shields.io/badge/sistema-Windows%20%2F%20macOS-3b82f6?style=flat-square)](#descargar) [![licencia](https://img.shields.io/badge/licencia-MIT-3b82f6?style=flat-square)](../LICENSE)

<a href="https://trendshift.io/repositories/360581" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/trendshift/repositories/360581/weekly?language=Assembly" alt="Trendshift, Clasificación semanal de Assembly" width="250" height="55"></a>
<a href="https://trendshift.io/repositories/360581" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/trendshift/repositories/360581/daily?language=Assembly" alt="Trendshift, Clasificación diaria de Assembly" width="250" height="55"></a>
<a href="https://trendshift.io/repositories/360581?utm_source=trendshift-badge&amp;utm_medium=badge&amp;utm_campaign=badge-trendshift-360581" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/trendshift/repositories/360581/daily?language=Zig" alt="MrTangLuyao/sniplite | Trendshift" width="250" height="55"/></a>

[**Descargar**](#descargar) | [Atajos predeterminados](#atajos-predeterminados) | [Historial de cambios](../changelog.md)

<a href="../pics/sniplite-2.0.webp"><img src="../pics/sniplite-2.0.webp" width="100%" alt="Novedades de sniplite 2.0"></a>

<img src="../pics/demo-edit.png" alt="Selecciona una zona y dibuja encima círculos, flechas, texto y números" width="66%">
<br>
<img src="../pics/demo-select.png" alt="Antes de capturar, se detecta la ventana o el control bajo el cursor. La lupa muestra píxeles y colores" width="32.5%"> <img src="../pics/demo-pin.png" alt="Fija en pantalla una captura o un texto. La rueda hace zoom" width="32.5%">
<br>
<img src="../pics/demo-ocr.png" alt="Lee el texto de la selección. Una tabla conserva sus columnas" width="66%">
<br>
<img src="../pics/demo-long.png" alt="Desplaza una página y se convierte en una sola captura larga" width="66%">

</div>

## Características

- **Rápida** Las optimizaciones de bajo nivel para cada plataforma aceleran las capturas.
- **Ligera** La descarga de `portable_extreme` ocupa menos de 500 KiB y no requiere instalar ningún entorno de ejecución adicional.
- **Capturas** Captura una zona, una ventana o un elemento de la interfaz, incluso en varios monitores o con desplazamiento.
- **Anotaciones** Añade flechas, texto o mosaicos y edítalos cuando quieras.
- **Fijar en pantalla** Fija imágenes o texto en pantalla, ajusta el zoom con la rueda y pulsa Espacio para editar la imagen.
- **Cuentagotas** Copia con un clic el valor HEX o RGB de cualquier píxel de la pantalla.
- **Reconocimiento de texto** Extrae texto y tablas de imágenes sin conexión.
- **Grabación** Graba una zona en MP4 o GIF y, en Windows, también en WMV.
- **MCP** Permite que tu cliente MCP haga capturas y las anote directamente.
- **Línea de comandos** Usa scripts para automatizar por lotes las capturas, el reconocimiento de texto y las grabaciones.
- **Idiomas** La interfaz ofrece ocho idiomas y usa el del sistema de forma predeterminada.

> [!NOTE]
> Muchas de las interacciones de sniplite se inspiran en Snipaste. Gracias a su desarrollador por cuidar tanto la experiencia de uso.

> [!IMPORTANT]
> Este proyecto no tiene relación con [https://github.com/GxDongV/SnipLite](https://github.com/GxDongV/SnipLite).

## Descargar

Windows 10 2004+ / 11 (x64)　|　macOS 14+ (Apple silicon / Intel)

Actualiza la edición instalada desde la aplicación y las portátiles manualmente desde [Releases](https://github.com/MrTangLuyao/sniplite/releases/latest).

| Edición | Grabación | OCR | MCP | Actualización desde la aplicación |
| --- | --- | --- | --- | --- |
| Instalada | Sí | PP-OCR bajo demanda | Sí | Sí |
| Portátil `portable_full` | Sí | Incluye PP-OCRv6 Tiny | Sí | No |
| Portátil `portable_standard` | Sí | No | No | No |
| Portátil `portable_extreme` | No | No | No | No |

Si usas la versión 1.7.0 o 1.7.1 en Windows, instala la actualización manualmente una vez en la carpeta original.

En Mac, arrastra sniplite a Aplicaciones y permite la grabación de pantalla al abrir la aplicación por primera vez.

El reconocimiento en línea envía la imagen al servicio elegido, como explica la [guía de OCR](ocr.md).

## Atajos predeterminados

| Acción | Windows | macOS |
| --- | --- | --- |
| Iniciar una captura | `F1` | `F1` |
| Guardar la pantalla bajo el puntero | `Mayús+F1` | `Mayús+F1` |
| Fijar el contenido del portapapeles | `F3` | `F3` |
| Ocultar o mostrar las imágenes fijadas | `Mayús+F3` | `Mayús+F3` |
| Reconocer texto | `F4` | `F4` |
| Reconocer y copiar texto | `Mayús+F4` | `Mayús+F4` |
| Elegir la zona de grabación o detener la grabación (global) | `Ctrl+Mayús+R` | `Control+Mayús+R` |
| Copiar la selección | `Intro` | `Retorno` |
| Guardar la selección | `Ctrl+S` | `Cmd+S` |
| Fijar la selección | `Ctrl+T` | `Cmd+T` |
| Capturar con desplazamiento | `Ctrl+L` | `Cmd+L` |
| Grabar la selección en vídeo | `Ctrl+Mayús+R` | `Cmd+Mayús+R` |
| Editar una imagen fijada | `Espacio` | `Espacio` |
| Cancelar | `Esc` | `Esc` |

Abre **Ajustes > Atajos** desde el área de notificación de Windows o la barra de menús del Mac. En algunos teclados de Mac tendrás que mantener pulsada `Fn` para usar las teclas de función.

<img src="../pics/ui/en.png" alt="Ajustes de sniplite" width="66%">

## Historial

Al iniciar una captura, pulsa `R` para recuperar la última selección o `PgUp` para abrir el historial.

Con el puntero sobre una imagen fijada, mantén pulsada `Alt` (`Option` en Mac) y usa `↑` o `↓` para recorrer el historial, o pulsa `Esc` para volver a la original.

## Línea de comandos y MCP

| Comando | Resultado |
| --- | --- |
| `sniplite capture` | Inicia una captura |
| `sniplite pin` | Fija el contenido del portapapeles |
| `sniplite pick` | Abre el cuentagotas |
| `sniplite ocr` | Permite seleccionar una zona para reconocer texto |
| `sniplite record select` | Permite elegir la zona de grabación |
| `sniplite mcp config` | Muestra la configuración de MCP |
| `sniplite ocr image.png --json` | Reconoce el texto de una imagen y lo devuelve en JSON |
| `sniplite capture --full --out shot.png` | Guarda una captura de pantalla completa |
| `sniplite capture --rect 0,0,800,600 --pin` | Captura la zona indicada y la fija en pantalla |

Consulta `sniplite help` para ver todos los comandos y la [guía de automatización](automation.md) para ver más ejemplos.

## Compilar

Instala Zig 0.17.1 y ejecuta `zig build` en la raíz del proyecto para generar el ejecutable en `zig-out/bin`.

Ejecuta `zig build test` para las pruebas y `zig build package` para crear los paquetes, según la [guía de compilación](architecture.md#building).

## Licencia

sniplite se distribuye bajo la [licencia MIT](../LICENSE). En [sniplite-ocr](https://github.com/MrTangLuyao/sniplite-ocr) puedes consultar el origen y las licencias del módulo opcional de reconocimiento local.

- [ONNX Runtime](https://github.com/microsoft/onnxruntime) (MIT) y, en Windows, las [bibliotecas de ejecución de VC++](https://learn.microsoft.com/cpp/windows/redistributing-visual-cpp-files).
- Modelos de [PaddleOCR](https://github.com/PaddlePaddle/PaddleOCR) (Apache 2.0) convertidos a ONNX por [RapidOCR](https://github.com/RapidAI/RapidOCR).
