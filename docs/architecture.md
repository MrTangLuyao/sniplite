# Architecture

## Ownership

The C ABI in [snip_core.h](../include/snip_core.h) is the host-facing entry point. The native host owns its event loop and implements [snip_platform.h](../include/snip_platform.h). Only the UI thread calls the core. Host callbacks must finish using borrowed memory before returning or explicitly copy the required data.

- `src/core/overlay.zig` owns one capture session. Selection, rotation, annotation edits, keyboard and pointer input follow the same state transitions on both hosts.
- `toolbar.zig` and `prefs_ui.zig` produce the rectangles used for drawing and hit testing. Menu entries share a control with the closed field. A second press on the active field dismisses it. Preferences own the ripple animation.
- `annotation.zig` owns the edit history. The preview uses the bounds of active marks. An empty selection needs no annotation backing store. A lens or spotlight can require the entire selection. Exports render from the source and the document, excluding control handles.
- `pin.zig`, `rotation.zig`, `stitcher.zig` and `gif_enc.zig` handle image transforms, rotation, scrolling capture and GIF output. `cpu.zig` selects native or scalar pixel kernels.
- Native code controls global shortcuts, windows, permissions, system dialogs, clipboard formats, recording devices and OCR. Windows uses DXGI, GDI and Windows Graphics Capture with a dirty-region compositor. macOS uses ScreenCaptureKit and Core Animation layers. Rendering and capture costs differ between the hosts.

The selection OCR panel uses the same revision check expected of other integrations. It keeps one read in flight. Moving the selection while recognition runs invalidates that result and requests the latest region when the worker finishes. Esc dismisses the attached panel. A detached result from a scrolling capture has its own lifetime.

## Color

SDR is the default. The host supplies BGRA pixels for the editor and optionally a linear RGBA16F source with its own stride. HDR capture retains that source until export or cancellation. The HDR encoder samples the original crop and rotation, composites the annotation layer, then writes an RGB16 PNG with full-range BT.2020 primaries and PQ transfer (cICP 9, 16, 0, 1). The SDR preview is never relabeled as HDR.

Clipboard consumers may select the SDR image even when an HDR PNG is present. A selection spanning displays uses one highlight curve for its SDR rendition. The Mac host maps the composited crop with Core Graphics. Without an HDR source, both file and clipboard output stay SDR. A failed HDR encoding is an error.

For JPEG files, choose JPG in the capture preferences to reveal the quality setting. Auto keeps the platform encoder default. The preset values are 75, 85, 90, 95 and 100 percent. The INI key is `jpeg_quality`, with `0` for Auto. JPEG can lose detail even at the highest setting. Use PNG to preserve the captured pixels.

Pins retain linear highlights independently of the export preference. Color sampling and scrolling captures use SDR. Recording has a separate HDR preference and defaults to SDR. On supported displays and encoders, MP4 can use 10-bit HEVC with BT.2020 primaries and PQ transfer. If HDR cannot start, the recorder retries in SDR without changing the saved preference. Mac HDR capture and recording require the native arm64 build on Apple silicon, macOS 15 or later and an HDR display.

## Session history

Screenshots and closed pins share up to 24 entries. History stores BGRA or linear RGBA16F with its reference white and any original text. By default each entry uses a temporary file, with a shared 1 GiB disk limit. Only the requested image is read back. macOS unlinks files on creation. Windows uses exclusive delete-on-close handles and removes stale slots at startup. Neither host reloads previous sessions. Startup also removes the previous INI history file and its staging file, even when history is disabled.

The UI publishes each entry before a single background writer saves its pixels. While a write is pending, paging reads the in-memory source. The writer releases that source only after the complete file is readable. A failed write keeps the source available. Clearing history, disabling it or exiting cancels queued writes and waits for at most one active write.

Set `cache_history_on_disk=0` in the `[sniplite]` section of `sniplite.ini` for memory-only history. The default is `1`. The shared memory budget is equivalent to 64 MiB of SDR or 128 MiB of HDR. Pending writes count toward this budget. Disk mode can stage a single larger image up to the disk limit. Changing storage modes keeps the newest entries that fit.

Screenshots and closed pins have separate session counters. The badge shows the original entry number and the latest number assigned in that group. Adding a fourth screenshot changes the third screenshot's badge from 3/3 to 3/4. Restoring, clearing or evicting entries never reuses their numbers until the application restarts.

With the pointer over a pin, Alt or Option plus Up and Down browses history. The native hosts register these two shortcuts only during hover. Paging updates the existing pin in place. Its original image stays available for Escape without a pixel copy. The first page skips its source capture. If no other capture is available, closed pins can be browsed without consuming a restore. The two hosts share page selection and sizing.

## Local integrations

The in-process API provides a seam for future OCR, translation, model and MCP adapters. This build starts no model service, listener or network transport. An adapter must supply its own explicit user activation, permission checks, data policy, cancellation and worker lifetime.

1. Subscribe on the UI thread with `snip_core_subscribe(1, mask)`. The default mask is zero. There is one subscription per core. Replacing it clears the queue. A host with multiple consumers should fan out events outside the core.
2. Poll with `snip_core_poll`. The 64-entry ring holds metadata. Consecutive moves and scrolling frame notices coalesce. New events replace the oldest on overflow. A sequence gap means the consumer should re-read current state. This stream is unsuitable for replaying every input. It carries no pixels or committed text. Key codes, screen coordinates and modifiers can still be sensitive.
3. During a settled edit, record the session, current selection and nonzero `snip_core_revision(session)`. Request a snapshot with `snip_core_snapshot`. The caller provides a tightly packed BGRA destination and capacity in pixels. The call rejects stale sessions, changed bounds, short buffers and transient editing states. Copy only on demand. Keep at most one expensive request pending per consumer.
4. Process the owned snapshot off the UI thread. On the UI thread discard a result if the session ended, the revision changed or the editor became busy. Apply a toolbar action through `snip_core_invoke` so that local input and adapter commands use the same implementation. Never re-enter the core from a capture callback. Discard all outstanding work on host shutdown.
5. For a one-shot result use `snip_core_capture_to`. Full desktop and explicit rectangles are mutually exclusive. Supplying neither opens interactive selection. A rejected request returns false without a callback. Accepted direct captures may complete before the function returns. A null pixel pointer signals cancellation. Consume or copy BGRA and optional PNG bytes inside the callback. Regions are display-local for a single display and desktop-relative for a combined capture with index -1.

The Windows command client uses the same capture sink. Its message format contains a fixed list of commands. It does not load third-party code. Output files are created beside the destination and moved into place without replacing an existing image.

## Settings

`ini.zig` edits the existing `[sniplite]` section in `sniplite.ini`. The host resolves the file and handles encoding and replacement. On Windows the directory marker and writer mutex match 1.x. Reading a file does not rewrite it. Before saving, the core reads it again and merges only fields that differ from the last successful save. Unknown keys and other sections survive. A preview file can seed a missing configuration but never overrides an existing one.

Scrolling captures start in manual mode by default (`auto_scroll=0`). Enable automatic scrolling in capture preferences or set `auto_scroll=1` in `[sniplite]` to start scrolling when the target is in the foreground. The toolbar can still start and pause automatic scrolling when available.

The build packs the shared and host-specific eight-language tables together. Update the corresponding `labels.tsv` when adding messages. The generated catalog must keep its language order in sync with `config.Language`.

## Updates

The core compares the numeric components of a release tag with `config.version`. A missing patch component is zero. The hosts check `MrTangLuyao/sniplite/releases/latest` on request or once a day if enabled. Installation always requires a click.

Publish a stable tag matching the app version with a leading `v`. Mark it as latest only once all assets are available. Both 2.x hosts require the release asset size and SHA-256 from GitHub. The installer and DMG retain their original names. Portable editions omit the updater.

| File | Consumer |
| --- | --- |
| `sniplite_win_setup_amd64.exe` | Installed Windows copies. The 1.x updater requests this exact name. Versions 1.7.0 and 1.7.1 require a one-time manual upgrade in the original folder. The installer preserves settings and optional OCR files. |
| `sniplite-macOS-arm64.dmg` | Apple Silicon. The updater checks bundle identity, version and signature before swapping the bundles on the same volume. |
| `sniplite-macOS-x86_64.dmg` | Intel Macs. The same checks apply to the Intel app. |

For macOS distribution, set `SIGN_ID` explicitly so the build machine cannot silently select a different local identity. Keep the bundle identifier stable. Test both DMGs from a writable installation of the previous release. A new signed app must satisfy the previous app's designated requirement. Ad hoc builds check the new signature without pinning the old build's identity.

Before a stable release, run these Windows checks with unsigned builds.

1. Upgrade 1.7.0 and 1.7.1 manually, including a custom folder without a Start menu shortcut. Those clients reject unsigned installers before setup starts.
2. Exercise the original updater in 1.7.2 and 1.7.6. Test the launch step separately from running setup directly.
3. From an upgraded 2.x installation, install a simulated successor through Preferences and the CLI. A matching GitHub asset digest must allow an unsigned installer. A mismatched digest must leave the installed files intact.
4. Confirm executable hashes, launch and uninstall entries, configuration and offline OCR. Verify all three portable editions independently. Keep simulated successors out of distribution.

## Building

Use Zig 0.17.1. Run `zig build` for the size-optimized executable in `zig-out/bin`, or `zig build -Doptimize=debug` for debugging. The language compiler runs on the build host. Ordinary builds need no OCR downloads or installer tools.

Use `src/version.zig` for the version shared by the application, version resources, installer and portable filenames. Set `-Dedition=installer`, `portable_full`, `portable_standard` or `portable_extreme` to select a single edition. The default executable uses the installer feature set. Run `zig build test` to exercise the shared code and legacy INI migration.

| Edition | Recording | OCR | MCP | Updates |
| --- | --- | --- | --- | --- |
| installer | Yes | On demand | Yes | Yes |
| portable_full | Yes | Default PP-OCR bundled | Yes | No |
| portable_standard | Yes | No | No | No |
| portable_extreme | No | No | No | No |

- Windows builds use x86-64 baseline and the GNU ABI. `zig build package` creates the installer and three versioned portable executables in `zig-out/packages`. Only the installer needs NSIS 3. Use `-Dmakensis=path` for a custom compiler location. To produce only the smallest executable, run `zig build package -Dedition=portable_extreme`.
- On macOS, run `zig build package` with Xcode command line tools and an active Finder session to build the signed app and DMG. Select a portable edition to produce a ZIP instead. The full portable ZIP bundles the PP-OCR runtime for the target architecture, arm64 or x86_64. The model files are shared between architectures.
- Full packaging verifies the pinned OCR archive in `zig-out/ocr-2` using SHA-256. A missing archive is fetched with curl. Other editions need no OCR download at build time. The build warns when the executable exceeds its size target.
