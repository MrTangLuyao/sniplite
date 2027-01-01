# Changelog

**English** | [简体中文](chagelog_cn.md)

## [2.0.1]

- Remember the caption font between captures and allow turning off the shadow without a frame. (@TheCryGirl, #194)
- Improve scrolling capture in older Windows apps at high DPI and keep completed rows available when the source disappears. (@takenroot, #181)
- Recognize hand-drawn shapes and two-stroke arrows by default, keeping the one-second drawing interval. (@skylineneon, #182)
- Merge pins in rows, columns or grids from the pin menu, CLI or MCP, preserving HDR highlights. (@skylineneon, #184)
- Cut horizontal or vertical strips from a capture and undo or redo each cut. (@skylineneon, #183)
- Translate text directly on the captured image. (@lanmachong, #195)
- Improve short scrolling captures with a moving scrollbar. (@TheCryGirl, #196)
- Start scrolling captures manually by default. Enable automatic scrolling in Preferences. (@TheCryGirl, #197)
- Add an optional shortcut to pin a region immediately after selection. (@TheCryGirl, #198)
- Add a separate quick save shortcut for the current selection. (@TheCryGirl, #199)
- Allow choosing the quality of saved JPEG images. (@TheCryGirl, #200)
- Fix missing translation results on Windows.

## [2.0]

### Added

#### Alt on Windows and Option on Mac

- Hold `Alt` on Windows or `Option` on Mac to draw over an existing annotation.
- With the text tool, hold `Alt` or `Option` and click to place the cursor in existing text, or drag to select words.
- Hover over a pin and press `Alt+↑` or `Alt+↓` on Windows, or `Option+↑` or `Option+↓` on Mac, to browse in the same window.
- Before recording, drag inside the frame to move it. Hold `Alt` or `Option` to interact with the window underneath.
- While recording or paused, hold `Alt` or `Option` and drag to move the recording area within the same display without resizing the video.

#### macOS

- sniplite now runs natively on Apple silicon and Intel Macs with macOS 14 or later.
- Choose a DMG for the installed edition or a ZIP for any of the three portable editions. Each comes in Apple silicon and Intel builds.
- Capture, pin, pick colors, record the screen or recognize text from the Mac menu bar.
- Start sniplite in the background at login, or go straight to capture when you open it manually.
- In the Mac editor, press `Command+S` to save, `Command+T` to pin or `Command+L` to start a scrolling capture.
- Capture across Retina and standard displays at each display’s native resolution.
- Window detection works without Accessibility access. Grant access to detect individual controls and other interface elements.
- With Accessibility access, the top row of the Mac keyboard can trigger capture, pinning and OCR directly.
- Pinch to zoom a pin on the trackpad. Hold `Option` or `Control` and scroll to adjust opacity.
- Press `Space` to edit a pin in place with the desktop still visible around it.
- Record MP4 or GIF on Mac. MP4 recordings can mix system audio and microphone input.

#### Mac permissions

- The Permissions page shows why sniplite needs Screen Recording, Accessibility and Microphone access and which permissions you have granted.
- Open the relevant pane in System Settings directly from the Permissions page.
- A guide follows the System Settings window and docks on either side to fit the available space.
- Drag sniplite from the guide into the permissions list in System Settings.
- The guide confirms when macOS grants access and closes automatically.
- The Permissions page shows the path to the running app and can reveal it in Finder.
- If you launch sniplite from a DMG, it prompts you to drag the app to Applications before granting access.
- After a manual update, the Permissions page prompts you to restart the app and check access again.

#### Capture and color picking

- Press `R` during capture to restore the previous selection.
- Assign a global shortcut to **Selection position and size** to enter exact coordinates and dimensions.
- Enable **Don't ask where to save** to save directly to your default folder.
- Choose PNG or JPG as the default image format.
- Set `double_click_copy=0` in the configuration file to disable double-clicking a selection to copy it.
- Press `Tab` to switch between HEX and RGB during capture or in the standalone color picker. `Shift` still works.

#### HDR screenshots and pins

- **HDR output mode** controls how sniplite copies and saves screenshots. It defaults to SDR (@MrTangLuyao, @Cohenjikan).
- A label next to the selection size shows SDR, HDR or HDR+SDR as the selection moves between displays.
- Save HDR screenshots as 16-bit PNG files with BT.2020 primaries and PQ transfer.
- Copying an HDR screenshot also puts an SDR version on the clipboard for apps that need it.
- Pins retain the original dynamic range. HDR highlights remain visible even if you save screenshots in SDR.
- Pins created from supported HDR PNG files preserve highlights and wide-gamut colors.

#### Annotations and text

- Drag the hollow handle in the middle of a line or arrow to bend it into a curve.
- Hold `Shift` and drag the middle handle to straighten a curve.
- Moving a line and changing its curvature are separate undo steps.
- Drag an existing annotation to move it, even with another drawing tool active.
- Choose any installed font for text annotations.
- Add a background color to text.
- Add an outline to text and right-click the outline control to change its color.
- Copy or cut selected text while editing.
- Undo or redo consecutive typing or deletions as a group. Each paste has its own undo step.
- Type a caption next to a numbered marker.
- Double-click a marker to change its number.
- Move a caption independently of its marker. Automatic placement keeps it clear of the selection edges.
- Add a border to a caption and an optional pointer toward its marker.

#### Pins

- Hide the border on individual pins to line up images side by side (@jiongber, #134).
- Turn the shadow on or off for each pin.
- Choose whether new pins have borders and shadows by default.
- Rotate a pin 90° clockwise or counterclockwise.
- Flip a pin horizontally or vertically.
- Select a pin and use the arrow keys to move it one pixel at a time.
- Hold `Shift` and double-click a pin to shrink it to a thumbnail. Repeat to restore its size.
- Copy the original text from a text pin without running OCR again.

#### History

- Press `PgUp` at the start of a capture to open screenshot history, or open it from the system tray or menu bar.
- Press `PgUp` and `PgDn` or the comma and period keys to browse history in a pin.
- Press `Esc` while browsing from a pin to return to the original image, position and zoom level.
- Restore the last closed pin at its previous position and size.
- Assign a global shortcut to **Restore closed pin**.
- Screenshots and closed pins have separate numbering and share a limit of 24 entries. The oldest entries go first when space runs low.
- By default, history uses up to 1 GiB of temporary disk space. sniplite loads images on demand and deletes the files on exit.
- Disable history or clear it in one click under **Preferences > Pin**.
- Set `cache_history_on_disk=0` in `sniplite.ini` to keep the current session’s history in memory only.

#### Screen recording

- Record HDR video as 10-bit HEVC in an MP4 file on supported Windows PCs and Macs. On Mac, use the native arm64 build on Apple silicon with macOS 15 or later and an HDR display.
- **HDR video format** is separate from **HDR output mode** for screenshots. Both default to SDR.
- Switch between HDR and SDR on the toolbar before recording. The choice applies to that recording only.
- When recording MP4 on an SDR display, the toolbar locks the format to SDR.
- If HDR encoding cannot start, sniplite silently switches to SDR and keeps your default setting.
- The toolbar shows whether the current recording is actually using SDR or HDR.
- If the recording border is hidden, it reappears briefly while you move the recording area.
- The toolbar can hide automatically when recording starts to prevent black rectangles in videos on some Windows 10 systems (@WZHER, #149).
- Choose whether to include the toolbar in the video. It stays out of the recording by default.
- Press the global recording shortcut again to stop and save the recording (@WZHER, #149).
- If the recording shortcut is unavailable and the system tray or menu bar icon is hidden, sniplite shows the toolbar automatically.

#### Text recognition

- The new multilingual PP-OCRv6 Small model includes Japanese.
- A new PP-OCRv5 model recognizes Korean.
- Windows OCR can follow your system language or use a language you select.
- Apple Vision on macOS lets you choose a recognition language and prioritize accuracy.
- On Mac, sniplite falls back to Apple Vision if the local model is missing or its runtime is unavailable.
- Connect to a Umi-OCR HTTP service on your computer or local network.
- Set the IPv4 or IPv6 address and port for Umi-OCR with `umi_ocr_address` in the configuration file.
- Choose Engine 2 or Engine 3 when using OCR.space.
- Use Google Cloud Vision for plain text or document recognition.
- For remote Umi-OCR and online OCR services, Preferences shows where sniplite sends the image.
- Save or delete each provider’s key separately in Windows Credential Manager or macOS Keychain.
- Turn off automatic table columns in PP-OCR or Apple Vision to get plain text.

#### Shortcuts

- Turn on **Prioritize shortcuts** to give sniplite priority for global shortcuts.
- Prefix an app name with `!` to keep sniplite shortcuts active when that app runs full screen.
- On macOS, match full-screen shortcut rules by app name, executable name or bundle identifier.

#### Command line

- `select` opens the capture editor at the coordinates you specify.
- `draw` adds shapes, lines, text and numbered markers at coordinates within the selection.
- Scripts can set annotation colors, stroke widths, fills and curvature.
- Edit scripted annotations with the mouse or undo them individually.
- Use `edit` to change tools, undo, redo or finish a capture.
- `export` saves a copy and keeps the editor open. It preserves existing files with the same name.
- Use `pins` to copy, save, edit or close pins, or shrink them to thumbnails.
- `pins restore` reopens a closed pin and `pins last` pins the last screenshot.
- `save-window` and `save-screen` quickly save the current window or screen.
- `long` starts a scrolling capture.
- `record select` lets you pick an area interactively. `record start` records the primary display or an area you specify.
- Set the output path or record a GIF for one session without changing recording preferences.
- Use `record` to check recording status, pause, resume or stop.
- Run `ocr` on an image file, a specified region, the current selection or the whole screen.
- Noninteractive OCR returns text and writes it to the clipboard only when you pass `--copy`.
- Network OCR requires `--allow-network` for each command or `allow_network` for each MCP call.

#### MCP and developer APIs

- The installed and full portable editions include a local MCP server that uses standard input and output without opening a network port.
- Use 15 MCP tools for capture, annotation, pinning, color picking, OCR, recording and more.
- MCP capture and export tools can return a PNG directly or save it to a file.
- Copy the MCP connection settings or disable MCP calls in Preferences.
- A desktop notification identifies incoming MCP requests and shows the client’s name when available.
- `mcp config` prints the connection settings. `mcp tools` lists the tools and their parameters.
- An in-process event API lets developers subscribe to selection, annotation and recording changes.
- A selection snapshot API provides the current image on demand.
- Developers can check the edit revision to avoid applying asynchronous results to a selection that has since changed.

### Changed

#### Capture and annotations

- Selections, annotations and exports now use the same coordinates across displays for better alignment at different display scales.
- When you move a selection, annotations stay in place. Parts outside the selection dim with the background.
- Window and control snapping runs fewer checks as the pointer moves within the same target.
- Both SDR and HDR captures fill gaps between displays with black.
- Drawing several strokes in a row is less likely to move an earlier stroke or trigger a double-click to copy.
- Thick arrows, ellipses and thick borders are easier to select.
- Drag any edge of a text box to move it or any corner to resize it.
- Numbered markers widen automatically to fit multiple digits.
- The rotation icon and mouse pointers look sharper on high-resolution displays.
- The annotation eyedropper temporarily hides the toolbar so you can sample colors underneath it.
- The magnifier and pointer adjust their positions when you sample colors near the edge of the screen.

#### Color and export

- Selections that cover only SDR displays copy and save in SDR even when HDR output is on.
- HDR to SDR conversion adjusts brightness based only on highlights inside the selection.
- Converting HDR screenshots to SDR preserves more highlight detail and clips fewer bright areas to white.
- Converting wide-gamut content to SDR better preserves brightness and reduces color shifts in saturated areas.
- Captures spanning multiple displays use each display’s reference white to keep brightness more consistent across screens.
- Captures spanning SDR and HDR displays handle highlights consistently to reduce visible color differences at the seams.
- Annotations on HDR images use SDR reference white to keep text and lines from appearing too bright.
- Editing a zoomed HDR pin preserves the original resolution and dynamic range on export.
- If HDR encoding fails, sniplite keeps the selection open and explains what went wrong.

#### Pins and history

- Adjusted the initial and minimum zoom levels for extra-long pins so you can see the whole image.
- When you return to a pin’s source screenshot in history, sniplite reuses the original image to reduce disk reads and memory copies.
- When you start browsing history from a pin, sniplite skips its source screenshot so you do not see the same image twice.
- History keeps the pin’s zoom level and temporarily zooms out to fit oversized images on screen.
- History images save in the background. You can browse them immediately, and sniplite keeps the original in memory if saving fails.
- Restoring a closed pin or removing an old entry leaves the other history numbers unchanged.
- If a pin has unsaved edits, sniplite asks whether to discard them before hiding all pins.

#### Scrolling capture

- Stitching handles pages with large fixed headers and footers more reliably.
- Stitching better distinguishes repeated tables, solid-color cells and similar lines of text.
- Blank areas on pages that load in sections are less likely to overwrite content already captured.
- A waiting indicator appears while the page refreshes to help prevent duplicate sections.
- The confirm button stays at the far right of the scrolling capture toolbar (@WZHER, #147).
- The editor shows a scaled preview of long screenshots and exports annotations at the image’s original size.

#### Recording and audio

- On Windows, sniplite fills in missing color metadata in some HD MP4 recordings encoded with H.264.
- If you turn off HDR in Windows or disconnect the display during HDR recording, sniplite tries to save the video recorded so far.
- On Windows, sniplite tests each new HDR recording configuration once and checks the resulting stream’s bit depth and color metadata.
- On Mac, HDR recording temporarily disables incompatible click highlights and restores your preference when you switch back to SDR.

#### Text recognition

- Additional language models download on demand. The first download also installs the base package if needed.
- Switching OCR engines keeps installed models. You can remove individual language models in Preferences.
- On Mac, sniplite downloads the offline OCR runtime for the app’s architecture. Apple silicon and Intel builds share the same model files.
- After you edit annotations, the OCR panel reads the annotated image again. Older results can no longer replace newer ones.

#### Preferences and notifications

- The redesigned Preferences window uses the same layout on Windows and macOS.
- Click an open drop-down menu again to close it.
- The global recording shortcut defaults to `Ctrl+Shift+R`. Editions with recording support let you change it but require a working shortcut.
- App updates and OCR downloads show a progress bar and percentage, or the amount downloaded if the total size is unknown.
- When the OCR runtime and model download separately, the progress indicator names the current step.
- Copy, save and recording notifications now look the same on Windows and macOS.
- The command line hides routine desktop notifications by default. Use `--notify` to show them for one command.
- sniplite continues to use your 1.x `sniplite.ini` file and preserves unrecognized settings and other sections when saving.
- Saving preferences removes the introductory text at the top of the file and keeps comments inside sections.

#### Performance

- The new Zig core shares screenshot editing, image processing and preferences logic across Windows and macOS.
- Image processing uses AVX2 on x86_64 or NEON on ARM64 when the processor supports it.
- On Windows, all displays share a single capture timeout to reduce delays when a secondary display responds slowly.
- On Windows, sniplite reads a small area around the magnifier first so you can start selecting sooner.
- Exporting a small selection on Windows processes just the required area, reducing full-screen copies.
- Windows recording reuses video buffers for static scenes to reduce copying between frames.
- On multicore Windows PCs, sniplite converts large HDR video frames in parallel.
- HDR to SDR conversion processes large screenshots in parallel tiles and small selections in a single pass.
- On macOS, moving the magnifier over a still screenshot reuses nearby color samples to avoid repeated conversions.
- Large mosaics use faster pixel calculations and fills.
- The editor allocates a full annotation layer only when needed and redraws just the affected areas when you move an annotation.

#### Editions and installation

- The new `portable_extreme` edition omits recording, OCR and MCP.
- The `portable_full` edition includes PP-OCRv6 Tiny, recording and MCP.
- The original portable edition is now `portable_standard`. It includes recording and omits OCR and MCP.
- The Windows installer can upgrade 1.x in place while keeping your settings and optional OCR files.
- The Windows installer creates a desktop shortcut on first install. If you remove it, updates no longer bring it back.
- Uninstalling sniplite on Windows keeps your settings.
- Windows upgrades recognize 1.x startup shortcuts and preserve your launch-at-startup preference.

#### In-app updates

- The updater checks the package size and SHA-256 checksum before installation and stops if either check fails.
- On macOS, the updater downloads the DMG for the app’s architecture and checks the bundle identifier, version and signature before replacing the app.
- If the macOS updater cannot relaunch sniplite, it tries to restore the previous version.
- The updater checks for active tasks before installation to avoid interrupting captures, pins or recordings.

### Fixed

This list includes issues found during 2.0 testing.

#### Selections and annotations

- Fixed an offset at the end of a selection when you released the mouse after dragging quickly across displays.
- Fixed strokes shifting on undo or redo after resizing a selection across displays.
- Fixed scrolling capture and recording staying disabled after moving a selection back onto a single display.
- Fixed text cursor alignment at different font and zoom settings.
- Fixed the magnifier sometimes sampling control handles or pixels from an earlier frame.
- Fixed the spotlight mask shifting out of place after moving or rotating a selection.
- Fixed exported curves and curved arrows differing from the preview when editing a zoomed pin or long screenshot.

#### HDR and color

- Fixed HDR highlights outside the selection darkening screenshots rotated at an angle.
- Fixed a brightness error after rotating a selection by 90° or 270° when one dimension was odd and the other even. The calculation included an extra row or column of pixels.
- Fixed pins appearing darker than the original screen content on macOS.
- Fixed HDR highlights sometimes disappearing when using quick save or restoring an image from history.
- Fixed conflicting settings that prevented some Windows hardware encoders from starting HDR recording.

#### Pins and scrolling capture

- Fixed misplaced annotations and incorrect undo history after moving the pin editor window.
- Fixed history opening an extra window when browsing from an existing pin.
- Fixed a history window getting stuck at `0/0` when you used another window to restore the closed pin on display.
- Fixed stitching errors caused by moving scrollbars in scrolling captures.
- Canceling Save As during a scrolling capture now takes you back to the image stitched so far.
- Fixed missing history entries after copying, saving or pinning an edited scrolling capture.
- Fixed scrolling captures requested from the command line sometimes appearing in manual capture history.

#### Windows recording

- Fixed recordings on some virtual graphics adapters staying black when the first frame was black.
- Fixed color shifts during playback of WMV files and some low-resolution MP4 files.
- Fixed brief audio leaks from paused or muted intervals when resuming or unmuting a recording.
- Fixed recordings sometimes including audio captured before the encoder was ready.
- Fixed the recording toolbar reporting normal audio after some write failures. It now distinguishes a disconnected source from a write failure and identifies the affected track.

#### Window behavior and shortcuts

- Fixed a lockup when the capture overlay covered the macOS color panel or a system dialog.
- Fixed the scrolling capture and recording toolbars intercepting Enter and Esc in Preferences on Windows.
- Fixed scrolling capture and recording previews covering the Preferences close button on Windows.
- Fixed the Preferences window appearing in a scrolling capture when switching to it on Windows.
- Fixed shortcut conflicts after a restart if you changed another shortcut while a temporary override was active.
- Fixed delays in restoring shortcuts on Windows when sniplite misidentified the foreground app as a window was restored.

## [1.7.6] - 2026-12-10

### Added

- Text annotations now support **Bold**, **Italic**, and **soft drop shadow** (on by default, adapting contrast to text color for readability on any background). Style toggles are remembered automatically.

### Fixed

- Fixed lag and stuttering when rotating, moving, or resizing a tilted selection by moving rotated overlay composition onto DirectComposition GPU layers.

## [1.7.5] - 2026-12-10

### Added

- Drag outside the selection to rotate a capture. An up arrow marks the top edge, and the size and angle label follows the frame.
- Snaps near 90° by default. Hold `Shift` for 45° steps, `Alt` for free rotation, or `Esc` to cancel. Can be turned off in Capture settings.

### Changed

- Improved OCR for slanted text. Live OCR updates automatically when rotating a selection.

### Fixed

- Fixed dropdowns in Settings not refreshing immediately after changing a selection.

## [1.7.4] - 2026-12-09

### Added

- Added a star shape and dashed or dotted arrows.
- Select an existing shape, line or arrow to change its type without redrawing it.

### Changed

- Grouped annotation tools into shapes, lines and arrows, and pens. Use the dropdown below the toolbar to switch tools. Each group remembers its last choice by default.
- MP4, WMV and GIF now share one recording button. `Ctrl+Shift+G` still opens GIF mode directly.

### Fixed

- Fixed flicker and outlines left behind when zooming a pin with the mouse wheel.
- Global shortcuts can now share a key combination with editor shortcuts. For example, `Ctrl+1` can start a capture and still work inside the editor.
- Fixed white flashes when dragging the scrollbar in dark mode.

## [1.7.3] - 2026-12-08

### Added

- Record animated GIFs. MP4 recordings can include system audio, microphone audio, or both.
- Press Space to edit a pin on the desktop. Drag any corner to resize it proportionally.
- Added solid fills for rectangles and ellipses, fixed-width arrows, and dashed and dotted lines.

### Changed

- Choose when to confirm before leaving a capture with Esc or right-click.
- Right-click a color swatch to customize it. The magnifier’s source and enlarged view can be moved separately.
- The portable `sniplite.exe` now runs all command-line commands directly.

### Fixed

- Fixed black or washed-out screenshots and recordings on some HDR displays.
- Fixed a crash when selecting a language in Settings.
- Pressing Esc in a shortcut field now clears the shortcut.

## [1.7.2] - 2026-12-07

### Fixed

- Restored the update flow from 1.5.0. In-app and command-line updates work with unsigned official installers again.

## [1.7.1] - 2026-12-07

### Added

- Random mosaic. Click the dice next to the size slider to cover an area with random blocks. Each stroke gets a new pattern. The option starts off for each capture.
- Start recording from the capture toolbar. While recording, use the tray menu to pause, resume or stop.
- Set the recording frame rate, quality or target bitrate. The recording area has a border by default. You can turn it off in Settings.
- Choose where sniplite stores its configuration file.

### Changed

- Settings now has a fixed window size. Hover over the question mark next to a setting to see its description.
- Redrew the pin and recording icons.

### Fixed

- Fixed the language dropdown briefly appearing pressed when switching to the theme dropdown.

## [1.7.0] - 2026-12-07

### Added

- Screen recording. Select an area and press `Ctrl+Shift+R` to record in MP4 (H.264) or WMV. You can pause and resume, and choose where recordings are saved.
- Pick a color from the tray. Click to copy it, or press Shift to switch between HEX and RGB.
- Press Space to edit a pinned image. Long screenshots can also be edited before saving.
- Set a capture-and-copy shortcut to copy the selection as soon as you release the mouse.

### Changed

- Redesigned Settings. Capture, recording, the color picker and OCR have separate pages. Global and editor shortcuts can both be changed on the Hotkeys page.
- Long screenshots can scroll automatically and stitch in either direction. The capture toolbar can be dragged out of the way.
- Annotation tools keep their three width presets. Drag the slider for a custom width and the preset clears. Text annotations now support cursor movement and text selection.
- Window snapping can select the control under the pointer. Use the wheel to switch between detected areas.
- HDR capture now uses the display’s SDR white level when converting screenshots to sRGB.
- All three downloads are EXEs. The standard portable is 440 KiB. Run the offline OCR portable directly, or extract it with 7-Zip to get `sniplite.exe` and the `ocr` folder.

### Fixed

- Esc and right-click both show the exit confirmation when enabled. Continuing keeps the selection.
- Double-clicking an empty part of the selection finishes the capture after drawing an annotation.
- In Edge, Ctrl+S during a long screenshot opens the sniplite save dialog. Link previews no longer repeat down the image.

## [1.6.2] - 2026-12-06

### Added

- While capturing, **Ctrl+R** or a click on the size label above the selection opens a small box where the selection's position and size can be typed in, in pixels as `sniplite capture --rect` takes them, or a preset such as 1920 × 1080 picked. Where there is no room above the selection the label is drawn inside it, and a click there draws or moves as before (#43)
- A text added to a capture can be dragged to another place with the text tool still chosen: a click on a text types into it as before, a drag moves it, and Ctrl+Z puts it back. Over a text the cursor shows that it can be moved (#26)

## [1.6.1] - 2026-12-05

### Added

- "Start the file name with:" (under "File name format" on the Capture page of Settings) now offers the window's title as well as the program's name: pick "the window's title" in the list under it, and a capture is named like `README.md - Notepad_sniplite_2026-12-05_10-15-00.png`, after the window under the middle of the capture. What a file name cannot hold is left out and at most 40 characters are kept; a window without a title gives the program's name (#46)

### Changed

- The capture's tool bar and property bar cost less: a mouse move over them takes about 40 % less time than in 1.6.0, and redrawing them is a little faster too

## [1.6.0] - 2026-12-03

### Added

- Hotkeys can use the Windows key: Settings now records combinations such as Win+Shift+Q, and writes Win first, as Windows does (Win+Ctrl+Alt+Shift+key). Combinations Windows keeps for itself (Win+L, or Win+Shift+S while the Snipping Tool holds it) cannot be registered and are marked as such, like any key another program holds (#41)
- A switch under "File name format", "Start the file name with the program's name", puts the name of the program a capture was taken from in front of its file name, such as `Obsidian_sniplite_2026-12-03_10-15-00.png`: the program whose window is under the middle of the capture. It applies to the save dialog, the quick capture and "Also save each capture as a file". Off by default (#46)
- Command line (#44):
  - `--out` takes a folder: `sniplite capture --full --out D:\shots\` names the file as captures are named, in a folder made when it is missing
  - `sniplite capture` (the capture you select by hand) takes `--out`, `--clip` and `--pin`: confirming the selection (Enter, the copy button, a double-click) sends it to exactly those outputs instead of the clipboard
  - `sniplite capture --wait` returns once the capture is over and says how it ended (copied, pinned, saved, text, long screenshot or cancelled; with `--json` as an object). Exit code 6 means it was cancelled
- "Capture on opening, quit when done" on the General page of Settings: opening sniplite starts a capture right away, without a tray icon or hotkeys, and sniplite quits once the capture is done and its pins are closed. A sniplite started with Windows still stays in the tray, and one that already runs starts a capture instead of showing Settings. Hold Shift while opening sniplite for Settings. `sniplite.exe --once` and `sniplite capture --once` do the same whatever the setting says (#29)

## [1.5.2] - 2026-12-03

### Fixed

- The capture hotkey (F1 by default) works while a maximized program that draws its own title bar is in front, such as Obsidian, Windows Terminal or VS Code. With "Leave the hotkeys to full-screen apps (like games)" turned on, such a window counted as full screen when the taskbar hides itself or on a monitor without one, and the hotkeys were released (#45)
- A hotkey that another program held when sniplite started (Snipaste and PixPin also use F1) is tried again once that program lets it go: when the window in front changes, or when the mouse comes over the tray icon. Until then, the tray tooltip says which key is not registered (#45)
- In fast capture mode (DXGI), captures on a display with Windows 11's automatic color management no longer come out darker and more saturated, with changed text edges. Such displays are captured through GDI, as HDR displays already were (#36)
- Updating over a sniplite that runs as administrator closes it. Before, the old version kept running until a restart, so a newly chosen file name format was not used by the save dialog (#16)
- Uninstalling while sniplite runs as administrator closes it and removes it completely. Before, the uninstaller waited 5 seconds per window, reported success and left sniplite.exe and its folder behind, still running

## [1.5.1] - 2026-11-20

### Added

- "Send to back", beside "Bring to front": puts the selected annotation below the others

### Fixed

- A spotlight can be selected again after it was drawn: with no tool chosen, click inside it, then resize or move it. Annotations inside it still come first
- "Bring to front" is at the left of the property bar whenever an annotation is selected, also with a tool chosen; it used to show only with no tool

## [1.5.0] - 2026-11-20

### Added

- Spotlight and Magnifier on the capture's toolbar: the spotlight dims all but the areas you mark, the magnifier shows what is under it 2, 3 or 4 times larger (#19)
- "Detect" on the Capture page of Settings: what a capture finds under the mouse, "Windows and controls" (as before) or "Windows only" (#19)
- A third choice there, "Windows and UI elements", also finds the parts of a window that are not windows of their own, such as the buttons and links of a web page (@nyakang, #21)
- On the Hotkeys page, the hotkeys can step aside while a full-screen program (such as a game) or a program from a list you keep there is in front (#19)
- "Also save each capture as a file" on the Capture page: a capture you copy or pin goes into a file too (#13)
- "File name format" on the Capture page: a few patterns with the date and time to choose from (#16)
- "Pin clipboard text" on the General page: whether F3 pins copied text (#18)
- "Bring to front": puts the selected annotation on top of the others

### Changed

- The default save location is on the Capture page now and serves quick captures, "Also save each capture as a file" and the save dialog (#13)
- The save dialog opens in the folder you last saved to, also after a restart; the first time, or if that folder is gone, in the default save location if you changed it, else in Pictures (#22)
- "Toolbar theme" is on the General page now
- With a tool chosen you can draw over other annotations, a mosaic included
- Starting sniplite again while it runs opens Settings
- The portable versions no longer look for updates, as they cannot update themselves; "Check for updates automatically" is greyed out there
- Annotations are drawn faster, and pins repaint only what changed
- sniplite.exe is about 320 KB now (was about 280 KB)

### Fixed

- Text recognition works on a PC without the Visual C++ Redistributable: the module carries the runtime files it needs, and a module installed before gets them the first time it reads text (#20)
- A pin no longer flashes white when it appears (@Hunlongyu, #23, fixes #10)
- A pin no longer has a white line along its bottom edge
- Exit from the tray menu closes an open Settings window too
- Many small fixes in text recognition and long screenshots

## [1.4.1] - 2026-11-18

### Added

- After a quick capture (Shift+F1), a notice in the lower right corner says "Screenshot saved" and where; if saving failed, it says that instead

### Changed

- The file is written in the background, so a quick capture no longer holds up the next one
- Hiding the tray icon now lists the two ways to open Settings again

## [1.4.0] - 2026-11-18

### Added

- Quick capture: Shift+F1 saves the screen under the mouse straight to a file. The folder is set in Settings (default: the desktop)
- Dark toolbar: follows Windows, or always light or dark (Settings, Capture)
- Leaving a capture with Esc or the close button asks first; the question has a box to turn it off, and so has Settings
- With the tray icon hidden, Settings open from a pin's right-click menu or by starting sniplite again

### Changed

- "About" in the tray menu opens the About page of Settings

### Fixed

- Pins no longer flash white when they appear

## [1.3.3] - 2026-11-17

### Added

- W A S D work like the arrow keys in a capture: they move the cursor, the selection or the selected annotation by one pixel
- Hold Shift to move by ten pixels

### Changed

- Shrinking the selection by a pixel is now Ctrl+Shift+arrow keys

## [1.3.2] - 2026-11-16

### Added

- The installer lets you choose the folder on a first install (silent: `/S /D=C:\Tools\sniplite`); updates stay where sniplite is
- About has a button that opens the project page

### Changed

- The text recognition module now downloads from this repository, with its licenses
- Portable versions show what they do not offer in gray (start with Windows, updates, the module download), and About says "portable"

### Fixed

- Fixed: confirm and cancel could disappear from the toolbar after the text recognition module was installed

## [1.3.1] - 2026-11-16

### Added

- F4 captures and shows the text of the selection, Shift+F4 captures and copies it. Both can be changed in Settings, and `sniplite ocr` does the same from the command line
- Pins: the middle mouse button pins the capture, pins have a thin outline, and "on top" can be switched off for all pins (in Settings or a pin's menu) or kept for a single one
- Two portable versions, with nothing to install: `sniplite_1.3.1_portable_x64.exe`, and `sniplite_1.3.1_portable_with_OCR_x64.exe`, which carries the text recognition module and unpacks it beside itself the first time it is used

### Changed

- The text buttons are shown only when the text recognition module is installed
- The installer is `sniplite_win_setup_amd64.exe`, as before

## [1.3.0] - 2026-11-14

### Added

- Text recognition: click the text button (Ctrl+O) and the text of the selection appears in a panel beside it, ready to select, edit and copy. Ctrl+Shift+C copies it directly
- Tables keep their columns: they paste into a spreadsheet as cells, or come out as Markdown
- Long screenshots (Ctrl+L): select an area, scroll the page yourself, and it is stitched as you go. Copy, save or pin the result, or read its text
- Text recognition is an optional module (PaddleOCR PP-OCRv6 on ONNX Runtime, a 12 MB download) that runs entirely on your computer. Get it from the new page in Settings, or with the checkbox in the installer

### Changed

- sniplite itself stays under 1 MB, and a capture is as fast as before

## [1.2.1] - 2026-11-14

### Changed

- Pins and the small shared helpers are written in C again. Assembly stays where it makes sniplite faster: capture, composition, drawing and the capture overlay
- No change in features or behavior

## [1.2.0] - 2026-11-14

### Added

- sniplite now supports eight languages: Simplified Chinese, Traditional Chinese, English, Japanese, Korean, French, German and Spanish.
- sniplite follows the Windows display language by default. Choose a different language on the General page of Settings to switch immediately.
- The new language applies to the interface, tray menu, capture toolbar, pin menu, command line, installer and uninstaller.

### Changed

- The main executable is about 220 KB.

## [1.1.2] - 2026-11-11

### Changed

- Settings, the command line, installation, updates and uninstallation are back in C for easier maintenance. Capture, compositing, drawing, the capture overlay and pins still use assembly and run as fast as in 1.1.1.
- Features, hotkeys and configuration files are unchanged. You can install this version over your existing copy.
