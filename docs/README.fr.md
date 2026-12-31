<div align="center">

<img src="../pics/icon.png" width="96" alt="icône de sniplite">

# sniplite

**Un outil léger et rapide pour capturer et épingler des images**

[![English](https://img.shields.io/badge/English-eaeef2?style=flat-square)](../README.md) [![简体中文](https://img.shields.io/badge/%E7%AE%80%E4%BD%93%E4%B8%AD%E6%96%87-eaeef2?style=flat-square)](README.zh-CN.md) [![繁體中文](https://img.shields.io/badge/%E7%B9%81%E9%AB%94%E4%B8%AD%E6%96%87-eaeef2?style=flat-square)](README.zh-TW.md) [![日本語](https://img.shields.io/badge/%E6%97%A5%E6%9C%AC%E8%AA%9E-eaeef2?style=flat-square)](README.ja.md) [![한국어](https://img.shields.io/badge/%ED%95%9C%EA%B5%AD%EC%96%B4-eaeef2?style=flat-square)](README.ko.md) [![Français](https://img.shields.io/badge/Fran%C3%A7ais-1677e5?style=flat-square)](README.fr.md) [![Deutsch](https://img.shields.io/badge/Deutsch-eaeef2?style=flat-square)](README.de.md) [![Español](https://img.shields.io/badge/Espa%C3%B1ol-eaeef2?style=flat-square)](README.es.md)

[![version](https://img.shields.io/github/v/release/MrTangLuyao/sniplite?label=version&style=flat-square&color=1677e5)](https://github.com/MrTangLuyao/sniplite/releases) [![système](https://img.shields.io/badge/syst%C3%A8me-Windows%20%2F%20macOS-3b82f6?style=flat-square)](#télécharger) [![licence](https://img.shields.io/badge/licence-MIT-3b82f6?style=flat-square)](../LICENSE)

<a href="https://trendshift.io/repositories/360581" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/trendshift/repositories/360581/weekly?language=Assembly" alt="Trendshift, Classement hebdomadaire Assembly" width="250" height="55"></a>
<a href="https://trendshift.io/repositories/360581" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/trendshift/repositories/360581/daily?language=Assembly" alt="Trendshift, Classement quotidien Assembly" width="250" height="55"></a>
<a href="https://trendshift.io/repositories/360581?utm_source=trendshift-badge&amp;utm_medium=badge&amp;utm_campaign=badge-trendshift-360581" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/trendshift/repositories/360581/daily?language=Zig" alt="MrTangLuyao/sniplite | Trendshift" width="250" height="55"/></a>

[**Télécharger**](#télécharger) | [Raccourcis par défaut](#raccourcis-par-défaut) | [Journal des modifications](../changelog.md)

<a href="../pics/sniplite-2.0.webp"><img src="../pics/sniplite-2.0.webp" width="100%" alt="Nouveautés de sniplite 2.0"></a>

<img src="../pics/demo-edit.png" alt="Sélectionnez une zone et dessinez-y directement des cercles, des flèches, du texte et des numéros" width="66%">
<br>
<img src="../pics/demo-select.png" alt="Avant la capture, la fenêtre ou le contrôle sous la souris est repéré pour vous. La loupe montre les pixels et les couleurs" width="32.5%"> <img src="../pics/demo-pin.png" alt="Épinglez une capture ou du texte à l'écran. La molette zoome" width="32.5%">
<br>
<img src="../pics/demo-ocr.png" alt="Lire le texte de la sélection. Un tableau garde ses colonnes" width="66%">
<br>
<img src="../pics/demo-long.png" alt="Faites défiler une page pour obtenir une seule longue capture" width="66%">

</div>

## Points forts

- **Rapide** Des optimisations de bas niveau propres à chaque plateforme accélèrent la capture.
- **Léger** Le téléchargement de `portable_extreme` pèse moins de 500 KiB et ne nécessite aucun environnement d’exécution supplémentaire.
- **Capture** Capturez une zone, une fenêtre ou un élément de l’interface, même sur plusieurs écrans ou avec défilement.
- **Annotations** Ajoutez des flèches, du texte ou une mosaïque et modifiez-les à tout moment.
- **Épinglage** Épinglez du texte ou une image à l’écran, zoomez à la molette et appuyez sur Espace pour modifier l’image.
- **Pipette** Copiez en un clic la valeur HEX ou RGB de n’importe quel pixel à l’écran.
- **Reconnaissance de texte** Extrayez hors ligne le texte et les tableaux de vos images.
- **Enregistrement vidéo** Enregistrez une zone en MP4 ou en GIF, ou encore en WMV sous Windows.
- **MCP** Laissez votre client MCP capturer et annoter l’écran directement.
- **Ligne de commande** Automatisez par lots les captures, la reconnaissance de texte et l’enregistrement vidéo à l’aide de scripts.
- **Langues** L’interface propose huit langues et suit par défaut celle du système.

> [!NOTE]
> De nombreuses interactions s’inspirent de Snipaste. Merci à son développeur pour le soin apporté à l’ergonomie.

> [!IMPORTANT]
> Ce projet n’est pas lié à [https://github.com/GxDongV/SnipLite](https://github.com/GxDongV/SnipLite).

## Télécharger

Windows 10 2004+ / 11 (x64)　|　macOS 14+ (Apple silicon / Intel)

Mettez à jour l’édition installée depuis l’application et les éditions portables manuellement depuis [Releases](https://github.com/MrTangLuyao/sniplite/releases/latest).

| Édition | Enregistrement | OCR | MCP | Mise à jour intégrée |
| --- | --- | --- | --- | --- |
| Installée | Oui | PP-OCR à la demande | Oui | Oui |
| Portable `portable_full` | Oui | PP-OCRv6 Tiny inclus | Oui | Non |
| Portable `portable_standard` | Oui | Non | Non | Non |
| Portable `portable_extreme` | Non | Non | Non | Non |

Sous Windows, si vous utilisez la version 1.7.0 ou 1.7.1, effectuez cette mise à jour manuellement dans le dossier d’origine.

Sur Mac, glissez sniplite dans Applications, ouvrez l’app et autorisez l’enregistrement de l’écran au premier lancement.

La reconnaissance en ligne envoie l’image au service choisi, comme l’explique le [guide de l’OCR](ocr.md).

## Raccourcis par défaut

| Action | Windows | macOS |
| --- | --- | --- |
| Commencer une capture | `F1` | `F1` |
| Enregistrer l’écran sous le pointeur | `Maj+F1` | `Maj+F1` |
| Épingler le contenu du presse-papiers | `F3` | `F3` |
| Masquer ou afficher les épingles | `Maj+F3` | `Maj+F3` |
| Reconnaître le texte | `F4` | `F4` |
| Reconnaître et copier le texte | `Maj+F4` | `Maj+F4` |
| Choisir la zone à enregistrer ou arrêter l’enregistrement (global) | `Ctrl+Maj+R` | `Ctrl+Maj+R` |
| Copier la sélection | `Entrée` | `Retour` |
| Enregistrer la sélection | `Ctrl+S` | `Cmd+S` |
| Épingler la sélection | `Ctrl+T` | `Cmd+T` |
| Capturer avec défilement | `Ctrl+L` | `Cmd+L` |
| Enregistrer la zone sélectionnée en vidéo | `Ctrl+Maj+R` | `Cmd+Maj+R` |
| Modifier une image épinglée | `Espace` | `Espace` |
| Annuler | `Échap` | `Échap` |

Pour personnaliser les raccourcis, ouvrez **Préférences > Raccourcis** depuis la zone de notification de Windows ou la barre des menus du Mac. Sur certains claviers Mac, maintenez `Fn` pour utiliser les touches de fonction.

<img src="../pics/ui/en.png" alt="Préférences de sniplite" width="66%">

## Historique

Au début d’une capture, appuyez sur `R` pour rétablir la dernière sélection ou sur `PgUp` pour ouvrir l’historique.

Survolez une épingle, maintenez `Alt` (`Option` sur Mac) et utilisez `↑` ou `↓` pour parcourir les images, puis `Esc` pour revenir à l’original.

## Ligne de commande et MCP

| Commande | Résultat |
| --- | --- |
| `sniplite capture` | Lance une capture |
| `sniplite pin` | Épingle le contenu du presse-papiers |
| `sniplite pick` | Ouvre la pipette |
| `sniplite ocr` | Permet de sélectionner une zone pour la reconnaissance de texte |
| `sniplite record select` | Permet de choisir la zone à enregistrer |
| `sniplite mcp config` | Affiche la configuration MCP |
| `sniplite ocr image.png --json` | Renvoie le texte de l’image au format JSON |
| `sniplite capture --full --out shot.png` | Capture tout l’écran et enregistre l’image |
| `sniplite capture --rect 0,0,800,600 --pin` | Capture et épingle la zone indiquée |

Consultez `sniplite help` pour la liste des commandes et le [guide d’automatisation](automation.md) pour d’autres exemples.

## Compilation

Installez Zig 0.17.1 et lancez `zig build` à la racine du projet pour obtenir l’exécutable dans `zig-out/bin`.

Lancez les tests avec `zig build test` et créez les paquets avec `zig build package` en suivant le [guide de compilation](architecture.md#building).

## Licence

sniplite est distribué sous [licence MIT](../LICENSE). Le dépôt [sniplite-ocr](https://github.com/MrTangLuyao/sniplite-ocr) détaille les sources et licences des composants de reconnaissance locale.

- [ONNX Runtime](https://github.com/microsoft/onnxruntime) (MIT) et, sous Windows, les [bibliothèques d’exécution VC++](https://learn.microsoft.com/cpp/windows/redistributing-visual-cpp-files).
- Modèles de [PaddleOCR](https://github.com/PaddlePaddle/PaddleOCR) (Apache 2.0) convertis au format ONNX par [RapidOCR](https://github.com/RapidAI/RapidOCR).
