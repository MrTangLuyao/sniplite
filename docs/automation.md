# Automation

Run `sniplite help` to see the commands in your edition. Use `sniplite.exe` on Windows or the binary inside the app bundle on macOS. A command starts the local instance as needed. Use the same edition for the client and the running instance.

Commands suppress routine desktop notifications by default. Add `--notify` to show them for one command. This does not change terminal output, exit codes, MCP request notices or recording warnings.

## Capture and edit

Bind **Capture and pin** under **Preferences > Hotkeys** to pin a region as soon as you select it. It starts unassigned. The clipboard pin shortcut stays on `F3` by default. For a temporary binding, use `sniplite start --capture-pin-hotkey Alt+F3`.

```sh
sniplite capture --rect 40,60,900,600 --out shot.png --clip --pin
sniplite select 40,60,900,600
sniplite draw rect 10,20,120,90 --color 4488FF --fill
sniplite draw line 40,310,380,320 --bend 0,35
sniplite draw arrow 40,200,380,210 --bend 20,-50 --size 4
sniplite draw number 360,220 --text "Next"
sniplite draw text 18,280 --text "Example" --color FF5500
sniplite edit undo
sniplite edit redo
sniplite export annotated.png
sniplite edit pin
```

- `capture` takes a screenshot. Combine destinations, or use `--wait` for an interactive selection.
- `select` opens a single-display editor. The rectangle is desktop x, y, width, height in pixels.
- `draw` uses two points relative to the selection. Text and number take one point. Sizes use logical pixels. For a line or arrow, `--bend dx,dy` moves the hollow handle by the given pixel offset. Each annotation is one undo step.
- `export` saves a copy and keeps the editor open. Existing files are preserved.
- `pins edit` edits the latest pin. Use `pins restore` for a closed pin and `pins last` for the latest screenshot when history is enabled.

## Merge pins

Run `sniplite pins horizontal`, `sniplite pins vertical` or `sniplite pins grid` to create a new pin from at least two visible pins. The commands respect the merge selection in the pin context menu. With no selection, all visible pins participate. A successful merge clears the selection and leaves the sources open.

The MCP tool `sniplite_pins` accepts the same three values for `action`. Merging keeps the source resolution and any HDR highlights.

## OCR

```sh
sniplite ocr image.png --json
sniplite ocr --rect 40,60,900,600
sniplite ocr --selection --json
sniplite ocr --full --copy
sniplite ocr image.png --copy --notify
```

Choose one source to return text. Omit it for the interactive picker. The MCP tool `sniplite_ocr` accepts `image`, `rect`, `selection: true` or `full: true`. Automatic recognition preserves the clipboard unless you pass `--copy` or `copy: true`. If you selected a network provider in Preferences, confirm sending the image with `--allow-network` or `allow_network: true` for that call. The same rule applies to OCR actions on pins and selections, including `pins ocr --allow-network` and `edit ocr-copy --allow-network`.

## Record

```sh
sniplite record start --rect 40,60,900,600 --out demo.mp4
sniplite record status --json
sniplite record pause
sniplite record resume
sniplite record stop
```

Omit the rectangle for the primary screen. Use `record select` for the interactive picker. Use `--gif --out demo.gif` for GIF. Direct recording skips the countdown and preserves recording preferences. Start and stop are asynchronous. Wait for state 1 before pausing and state 0 before opening the output file.

| State | Meaning |
| --- | --- |
| 0 | Idle |
| 1 | Running |
| 2 | Paused |
| 3 | Stop only |
| -1 | Busy |

Commands support `--json`. Exit codes are 0 success, 1 failed, 2 invalid arguments, 3 not running, 4 clipboard empty, 5 hotkey unavailable and 6 canceled. Check the output file after recording finishes.

## Local MCP

Full and installer editions include a stdio server. Register the absolute executable path with the single argument `mcp` in a trusted client. Run `sniplite mcp config` to print a configuration with the current executable path, or `sniplite mcp tools` to inspect the schemas. The client starts the server and discovers the tools. No network listener or separate runtime is needed.

Use Preferences to copy the configuration or disable MCP calls. A connected client can see the screen and control the editor. Review its tool permissions. Calls sent to the running application show a notice with the client-supplied name when available. A name is not proof of identity.

Use `sniplite_capture` for an inline PNG. Set `rect` to limit the area, or `out` for a file. Inline images use a temporary PNG removed after reading and have a 32 MiB limit. The clipboard changes only when requested. Use `sniplite_select`, `sniplite_draw` and `sniplite_export` for a preview before committing edits. For interactive OCR, scrolling and color picking the user completes the selection in the app.
