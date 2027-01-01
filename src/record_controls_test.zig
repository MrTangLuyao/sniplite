const std = @import("std");
const config = @import("core/config.zig");
const ini = @import("core/ini.zig");
const Prefs = @import("ui/views/preferences.zig").PrefsUi;
const session = @import("record/session.zig");
const toolbar = @import("ui/views/record_bar.zig");
const Stream = @import("core/events.zig").Stream;
const expect = std.testing.expect;
const equal = std.testing.expectEqualStrings;
const record = @backingInt(config.HotkeySlot.record);
const pick = @backingInt(config.HotkeySlot.color_pick);

test "recording limits persist in minutes and reset independently of the start countdown" {
    var cfg = config.Config{};
    ini.parse(&cfg, "[sniplite]\nrec_limit_minutes=90\nrec_countdown=7\n");
    try expect(cfg.rec_limit_index == 0);
    var ui = Prefs{ .active_page = 3 };
    ui.layout(&cfg, &.{}, 900, 1200, 1);
    for (ui.widgets[0..ui.widget_count]) |widget| {
        if (widget.id != .rec_limit) continue;
        try expect(widget.enabled and widget.choices.len == config.RECORD_LIMIT_MINUTES.len);
        var changed = false;
        const x = widget.rect.left + 10;
        _ = ui.on_mouse(&cfg, .down, x, widget.rect.top + 10, 0, 0, &changed);
        _ = ui.on_mouse(&cfg, .down, x, widget.rect.bottom + 105, 0, 0, &changed);
        try expect(changed and cfg.rec_limit_index == 3);
        break;
    } else return error.MissingRecordingLimit;
    var buf: [8192]u8 = undefined;
    const text = try ini.format(&cfg, &buf);
    try expect(std.mem.indexOf(u8, text, "rec_limit_minutes=120") != null);
    var saved = config.Config{};
    ini.parse(&saved, text);
    try expect(saved.rec_limit_index == 3 and saved.rec_countdown == 7);
    saved.restore_page_defaults(3);
    try expect(saved.rec_limit_index == 0);
}

test "time limit starts on frame one, pauses with the stream and uses the normal save action" {
    const cfg = config.Config{ .rec_countdown = 3, .rec_limit_index = 3 };
    var bar: session.Bar = undefined;
    session.init(&bar, &cfg, false, true);
    var stream = Stream{};
    var buf: [32]u8 = undefined;
    const start = @backingInt(session.Control.start);
    const pause = @backingInt(session.Control.pause);
    try expect(session.dispatch(&bar, start, 2000, true, &stream) == .countdown);
    try expect(session.tick(&bar, 5000) == .begin);
    try expect(session.dispatch(&bar, start, 5000, true, &stream) == .start_counted);
    try expect(session.started(&bar, 8000));
    try equal("-2:00:00", toolbar.clock_text(&buf, &bar));
    try expect(session.tick(&bar, 9000) == .measure);
    try equal("-1:59:59", toolbar.clock_text(&buf, &bar));
    try expect(session.dispatch(&bar, pause, 9000, true, &stream) == .pause_stream);
    try expect(session.acknowledge(&bar, true, 9000, &stream));
    const resume_at = 9_009_000;
    try expect(session.tick(&bar, resume_at) == .idle);
    try expect(session.dispatch(&bar, pause, resume_at, true, &stream) == .resume_stream);
    try expect(session.acknowledge(&bar, true, resume_at, &stream));
    const end = resume_at + 7_199_000;
    try expect(session.tick(&bar, end - 1) == .measure);
    try equal("-00:01", toolbar.clock_text(&buf, &bar));
    try expect(session.tick(&bar, end) == .stop);
    try expect(session.dispatch(&bar, @backingInt(session.Control.stop), end, true, &stream) == .save);
    try expect(session.finish(&bar));
    try expect(session.tick(&bar, end + 100) == .idle);
}

test "unlimited recording counts up and a late tick still stops a recovering timed recording" {
    for (config.RECORD_LIMIT_MINUTES, 0..) |minutes, i| {
        const cfg = config.Config{ .rec_limit_index = i };
        var bar: session.Bar = undefined;
        session.init(&bar, &cfg, true, true);
        bar.phase = .preparing;
        try expect(session.started(&bar, 100));
        if (minutes == 0) {
            var buf: [32]u8 = undefined;
            try expect(session.tick(&bar, 7_201_100) == .measure);
            try equal("2:00:01", toolbar.clock_text(&buf, &bar));
        } else {
            try expect(session.recovering(&bar, true));
            try expect(session.tick(&bar, 100 + @as(u64, minutes) * 60_000 + 250) == .stop);
        }
    }
}

test "HDR toolbar uses the painted hit region and changes only this recording" {
    const id = @backingInt(session.Control.hdr);
    var cfg = config.Config{ .rec_click_fx = true };
    var stream = Stream{};
    for ([_]f32{ 1, 1.25, 1.5, 2 }) |scale| {
        var bar: session.Bar = undefined;
        session.init(&bar, &cfg, false, true);
        const width = toolbar.layout(&bar, scale, -1, -1, null, &.{}, &cfg, true, null);
        const y = @divTrunc(toolbar.total_height(&bar, scale), 2);
        const hit = for (0..@intCast(width)) |x| {
            const hit = toolbar.layout(&bar, scale, @intCast(x), y, null, &.{}, &cfg, true, null);
            if (hit == id) break hit;
        } else return error.MissingHdrButton;
        _ = session.pointer(&bar, .down, hit, true);
        try expect(session.pointer(&bar, .up, hit, true).action == 0);
        try expect(session.dispatch(&bar, hit, 0, true, &stream) == .ignore and !bar.hdr);
        session.set_hdr_support(&bar, true);
        _ = session.pointer(&bar, .down, hit, true);
        const click = session.pointer(&bar, .up, hit, true);
        try expect(click.action == id and session.dispatch(&bar, click.action, 0, true, &stream) == .redraw);
        try expect(bar.hover == 0 and bar.pressed == 0);
        try expect(bar.hdr and session.disabled(&bar, .click) == (@import("builtin").os.tag == .macos));
        try expect(toolbar.layout(&bar, scale, -1, -1, null, &.{}, &cfg, true, null) == width);
        try expect(!session.remember(&cfg, &bar, true) and !cfg.rec_hdr and cfg.rec_click_fx);
        _ = session.pointer(&bar, .down, hit, true);
        session.set_hdr_support(&bar, false);
        try expect(bar.hover == 0 and bar.pressed == 0);
        try expect(!bar.hdr and !session.disabled(&bar, .click));
        session.set_hdr_support(&bar, true);
        try expect(bar.hdr);
    }
}

test "HDR toolbar respects format changes and locks at countdown" {
    var cfg = config.Config{ .rec_hdr = true, .rec_countdown = 3 };
    var bar: session.Bar = undefined;
    var stream = Stream{};
    const hdr = @backingInt(session.Control.hdr);
    session.init(&bar, &cfg, false, true);
    session.set_hdr_support(&bar, true);
    try expect(bar.hdr);
    for (0..config.RecFormat.count) |_| {
        try expect(session.dispatch(&bar, @backingInt(session.Control.format), 0, true, &stream) == .layout);
        try expect(bar.hdr == (bar.format == .mp4));
        if (bar.format == .mp4) continue;
        try expect(!session.visible(&bar, .hdr, true));
        try expect(session.dispatch(&bar, hdr, 0, true, &stream) == .ignore);
    }
    try expect(session.dispatch(&bar, hdr, 0, true, &stream) == .redraw and !bar.hdr);
    try expect(session.dispatch(&bar, @backingInt(session.Control.start), 0, true, &stream) == .countdown);
    for ([_]session.Phase{ .countdown, .preparing, .recording, .paused, .recovering, .finalizing }) |phase| {
        bar.phase = phase;
        bar.live = phase != .countdown and phase != .preparing;
        try expect(session.dispatch(&bar, hdr, 0, true, &stream) == .ignore and !bar.hdr);
    }
    _ = session.remember(&cfg, &bar, true);
    try expect(cfg.rec_hdr);
}

test "video HDR is opt-in, saved separately from screenshot HDR and reset by the recording page" {
    var cfg = config.Config{ .hdr_output = true };
    var ui = Prefs{ .active_page = 3, .rec_hdr_available = true };
    ui.layout(&cfg, &.{}, 900, 1200, 1);
    for (ui.widgets[0..ui.widget_count]) |widget| {
        if (widget.id != .rec_hdr) continue;
        try expect(widget.enabled and !cfg.rec_hdr);
        try equal("SDR", widget.value_text);
        var changed = false;
        const x = widget.rect.left + 10;
        _ = ui.on_mouse(&cfg, .down, x, widget.rect.top + 10, 0, 0, &changed);
        _ = ui.on_mouse(&cfg, .down, x, widget.rect.bottom + 45, 0, 0, &changed);
        try expect(changed and cfg.rec_hdr);
        break;
    } else return error.MissingRecordingFormat;
    cfg.restore_page_defaults(1);
    try expect(!cfg.hdr_output and cfg.rec_hdr);
    var bytes: [8192]u8 = undefined;
    var saved = config.Config{};
    ini.parse(&saved, try ini.format(&cfg, &bytes));
    try expect(saved.rec_hdr and !saved.hdr_output);
    saved.hdr_output = true;
    saved.restore_page_defaults(3);
    try expect(saved.hdr_output and !saved.rec_hdr);
}

test "recording format and host support gate HDR without losing the user's choices" {
    var cfg = config.Config{ .rec_hdr = true, .rec_click_fx = true };
    var ui = Prefs{ .active_page = 3 };
    for ([_]bool{ true, false }) |available| {
        ui.rec_hdr_available = available;
        for (0..config.RecFormat.count) |index| {
            cfg.rec_format = config.RecFormat.from_index(index).?;
            const hdr = available and cfg.rec_format == .mp4;
            const clicks = !hdr or @import("builtin").os.tag != .macos;
            ui.layout(&cfg, &.{}, 900, 1200, 1);
            var found: usize = 0;
            for (ui.widgets[0..ui.widget_count]) |w| {
                switch (w.id) {
                    .rec_format => try equal(if (available) "MP4 (HEVC)" else "MP4 (H.264)", w.choices[0]),
                    .rec_hdr => {
                        try expect(w.enabled == hdr);
                        try equal(if (hdr) "HDR" else "SDR", w.value_text);
                        if (!w.enabled) {
                            var changed = false;
                            _ = ui.on_mouse(&cfg, .down, w.rect.left + 10, w.rect.top + 10, 0, 0, &changed);
                            try expect(!changed and ui.open_combo_id == .none);
                        }
                    },
                    .rec_click_fx => try expect(w.enabled == clicks and w.checked == clicks),
                    else => continue,
                }
                found += 1;
            }
            try expect(found == 3 and cfg.rec_hdr and cfg.rec_click_fx);
        }
    }
}

test "legacy empty record binding wins conflicts and repairs the INI on save" {
    for ([_][]const u8{ "", "record_hotkey=None\n", "record_hotkey=off\n", "record_hotkey=\n", "record_hotkey=invalid\n" }) |line| {
        var text: [256]u8 = undefined;
        const original = try std.fmt.bufPrint(&text, "[sniplite]\npick_hotkey=Shift+Ctrl+R\n{s}custom=keep\n", .{line});
        var cfg = config.Config{};
        ini.parse(&cfg, original);
        try equal("Ctrl+Shift+R", cfg.hotkey_slice(record));
        try equal("None", cfg.hotkey_slice(pick));
        var buf: [4096]u8 = undefined;
        const saved = try ini.merge(&cfg, &cfg, original, &buf);
        try expect(std.mem.indexOf(u8, saved, "pick_hotkey=None") != null);
        try expect(std.mem.indexOf(u8, saved, "record_hotkey=Ctrl+Shift+R") != null);
        try expect(std.mem.indexOf(u8, saved, "custom=keep") != null);
    }
}

test "required hotkeys cancel clearing, optional shortcuts still clear" {
    var cfg = config.Config{};
    ini.parse(&cfg, "[sniplite]\nrecord_hotkey=F9\npick_hotkey=Ctrl+Shift+R\n");
    var ui = Prefs{};
    var changed = false;
    for ([_]u32{ 27, 8 }) |key| {
        ui.recording_hk_slot = record;
        try expect(ui.on_key(&cfg, key, 0, &changed));
        try expect(!changed and ui.recording_hk_slot == -1);
        try equal("F9", cfg.hotkey_slice(record));
    }
    ui.recording_hk_slot = pick;
    try expect(ui.on_key(&cfg, 27, 0, &changed) and changed);
    try equal("None", cfg.hotkey_slice(pick));
    ui.recording_hk_slot = record;
    try expect(ui.on_key(&cfg, 0x79, 0, &changed) and changed);
    try equal("F10", cfg.hotkey_slice(record));
    cfg.restore_page_defaults(6);
    try equal("Ctrl+Shift+R", cfg.hotkey_slice(record));
}

test "recording toolbar is visible and excluded by default, hiding retains the capture choice" {
    var cfg = config.Config{};
    try expect(cfg.rec_toolbar and !cfg.rec_include_toolbar);
    ini.parse(&cfg, "[sniplite]\nrec_toolbar=0\nrec_include_toolbar=1\n");
    try expect(!cfg.rec_toolbar and cfg.rec_include_toolbar);
    var ui = Prefs{ .active_page = 3 };
    ui.layout(&cfg, &.{}, 900, 1200, 1);
    for (ui.widgets[0..ui.widget_count], 0..) |widget, i| {
        if (widget.id != .rec_include_toolbar) continue;
        try expect(!widget.enabled and ui.widgets[i + 1].kind == .help);
        var changed = false;
        _ = ui.on_mouse(&cfg, .down, widget.rect.left + 1, widget.rect.top + 1, 0, 0, &changed);
        try expect(!changed and cfg.rec_include_toolbar);
        cfg.restore_page_defaults(3);
        try expect(cfg.rec_toolbar and !cfg.rec_include_toolbar);
        return;
    }
    return error.MissingCheckbox;
}

test "only required global fields have a nonempty binding hint to the right" {
    var cfg = config.Config{};
    var ui = Prefs{ .active_page = 6 };
    for ([_]f32{ 1, 1.5, 2 }) |scale| {
        ui.layout(&cfg, &.{}, @intFromFloat(714 * scale), @intFromFloat(575 * scale), scale);
        var global: usize = 0;
        for (ui.widgets[0..ui.widget_count], 0..) |widget, i| {
            if (widget.kind != .hotkey) continue;
            if (global >= config.HOTKEY_COUNT) break;
            const next = ui.widgets[i + 1];
            if (config.HotkeySlot.required(global)) {
                try expect(next.kind == .help and next.hint.len > 0);
                try expect(next.rect.left >= widget.rect.right and next.rect.right < ui.last_width);
                var changed = false;
                _ = ui.on_mouse(&cfg, .move, next.rect.left + 1, next.rect.top + 1, 0, 0, &changed);
                try expect(ui.hovered_help_idx == i + 1);
            } else try expect(next.kind != .help or next.rect.top >= widget.rect.bottom);
            global += 1;
        }
        try expect(global == config.HOTKEY_COUNT);
    }
}

test "the capture editor recording key remains optional" {
    var cfg = config.Config{};
    const index = @backingInt(config.EditorAction.record) - 1;
    var ui = Prefs{ .recording_hk_slot = config.HOTKEY_COUNT + index };
    var changed = false;
    try expect(ui.on_key(&cfg, 8, 0, &changed) and changed);
    try expect(cfg.editor_keys[index].key == 0);
    try equal("Ctrl+Shift+R", cfg.hotkey_slice(record));
}

test "OCR providers preserve explicit model, language and precision across upgrades" {
    if (!@import("features").ocr) return;
    _ = @import("capture/ocr_http.zig");
    const original = "[sniplite]\nocr_enabled=1\nocr_preserve_table=1\n";
    var cfg = config.Config{};
    ini.parse(&cfg, original);
    try expect(cfg.ocr_engine == 0 and cfg.ocr_language == 0);
    const base = cfg;
    cfg.ocr_engine = 1;
    cfg.ocr_language = 4;
    cfg.ocr_accurate = false;
    var buf: [4096]u8 = undefined;
    const saved = try ini.merge(&cfg, &base, original, &buf);
    var loaded = config.Config{};
    ini.parse(&loaded, saved);
    try expect(loaded.ocr_engine == 1 and loaded.ocr_language == 4 and !loaded.ocr_accurate);
    ini.parse(&loaded, "[sniplite]\nocr_engine=unknown\nocr_language=bad\n");
    try expect(loaded.ocr_engine < 7 and loaded.ocr_language < 9);
}

test "only cloud OCR offers a key field and provider switching isolates credentials" {
    if (!@import("features").ocr) return;
    var cfg = config.Config{};
    var ui = Prefs{ .active_page = 5 };
    for ([_]f32{ 1, 1.5, 2 }) |scale| {
        for ([_]u8{ 0, 1, 2, 3, 4, 5, 6, 0 }) |engine| {
            cfg.ocr_engine = engine;
            ui.ocr_state = if (engine <= 2) 1 else 4;
            ui.layout(&cfg, &.{}, @intFromFloat(714 * scale), @intFromFloat(575 * scale), scale);
            const field = ui.native_field_rect();
            if (engine < 5) {
                try expect(ui.field == .none and field.is_empty());
            } else {
                try expect(@backingInt(ui.field) == 25 + @as(u32, engine));
                try expect(field.width() > 100 and field.height() > 0);
            }
            var seen = false;
            for (ui.widgets[0..ui.widget_count]) |widget| {
                if (widget.id == .ocr_engine) {
                    try expect(widget.choices.len == 7 and widget.choice_idx == engine);
                    try equal("PP-OCRv6 Tiny", widget.choices[0]);
                    seen = true;
                } else if (widget.id == .ocr_language) {
                    try expect(widget.choices.len == 9);
                } else if (widget.id == .clear_ocr_key) {
                    try expect(engine >= 5 and widget.rect.left >= field.right);
                }
            }
            try expect(seen);
        }
    }
}

test "macOS keeps recognition available without a local model" {
    if (!@import("features").ocr or @import("builtin").os.tag != .macos) return;
    var cfg = config.Config{ .ocr_engine = 0 };
    for ([_]c_int{ 0, 2, 3 }) |status| {
        var ui = Prefs{ .active_page = 5, .ocr_state = status };
        ui.layout(&cfg, &.{}, 714, 575, 1);
        var enabled = false;
        var download = false;
        for (ui.widgets[0..ui.widget_count]) |widget| {
            if (widget.id == .ocr_enabled) enabled = widget.enabled;
            if (widget.id == .ocr_install) download = true;
        }
        try expect(enabled and download == (status != 2));
    }
}

test "resizing the recording caption matches a full toolbar repaint" {
    const types = @import("platform/platform.zig");
    // One mask byte per character makes the dimensions visible without a system font.
    const Font = struct {
        fn measure(_: ?*anyopaque, _: *const types.Font, _: [*]const u8, len: usize) callconv(.c) types.Size {
            return .{ .width = @intCast(len), .height = 1 };
        }
        fn raster(_: ?*anyopaque, _: *const types.Font, text: [*]const u8, _: usize, mask: [*]u8, w: i32, _: i32, _: i32) callconv(.c) void {
            @memcpy(mask[0..@intCast(w)], text[0..@intCast(w)]);
        }
    };
    const platform = types.Platform{ .text_measure = Font.measure, .text_rasterize = Font.raster };
    const alloc = std.testing.allocator;
    for ([_]config.Theme{ .light, .dark }) |theme| {
        const cfg = config.Config{ .theme = theme };
        var bar: session.Bar = undefined;
        session.init(&bar, &cfg, false, true);
        for ([_]f32{ 1, 1.25, 1.5, 2 }) |scale| {
            const size = toolbar.caption(&bar, scale, null, &platform, &cfg);
            const width = toolbar.layout(&bar, scale, -1, -1, null, &platform, &cfg, true, null);
            try expect(size.width > 0 and size.width < width and size.height == toolbar.total_height(&bar, scale));
            const full = try alloc.alloc(u32, @intCast(width * size.height));
            defer alloc.free(full);
            const strip = try alloc.alloc(u32, @intCast(size.width * size.height));
            defer alloc.free(strip);
            for ([_]i32{ 3840, 32 }) |side| {
                bar.width = side;
                bar.height = side;
                _ = toolbar.layout(&bar, scale, -1, -1, full.ptr, &platform, &cfg, true, null);
                try std.testing.expectEqual(size, toolbar.caption(&bar, scale, strip.ptr, &platform, &cfg));
                const w: usize = @intCast(size.width);
                for (0..@intCast(size.height)) |y| {
                    const start = y * @as(usize, @intCast(width));
                    try std.testing.expectEqualSlices(u32, full[start..][0..w], strip[y * w ..][0..w]);
                }
            }
        }
    }
}

test "recording caption skips non-editable and warning layouts" {
    const cfg = config.Config{};
    var bar: session.Bar = undefined;
    session.init(&bar, &cfg, false, true);
    for ([_]session.Phase{ .countdown, .preparing, .recording, .paused, .recovering, .finalizing }) |phase| {
        bar.phase = phase;
        try expect(toolbar.caption(&bar, 1, null, &.{}, &cfg).width == 0);
    }
    bar.phase = .idle;
    bar.live = true;
    try expect(toolbar.caption(&bar, 1, null, &.{}, &cfg).width == 0);
    bar.live = false;
    bar.missing_audio = 1;
    try expect(toolbar.caption(&bar, 1, null, &.{}, &cfg).width == 0);
}

test "GIF palette map preserves nearest colors and first index on ties" {
    const palette = @import("record/palette.zig");
    var colors: [256]u32 = undefined;
    var map: [32768 + 256]u8 = undefined;
    for ([_]u32{ 0, 8, 9, 108 }) |count| {
        for (&colors, 0..) |*c, i| c.* = 0xff000000 | ((@as(u32, @intCast(i)) *% 2654435761) & 0xffffff);
        colors[1] = colors[0];
        palette.snip_gif_palette(&colors, count, &map);
        for (map, 0..) |actual, i| {
            const v: i32 = @intCast(i);
            const gray = v - 32768;
            const r = if (gray >= 0) gray else (v >> 10) * 8 + 4;
            const g = if (gray >= 0) gray else ((v >> 5) & 31) * 8 + 4;
            const b = if (gray >= 0) gray else (v & 31) * 8 + 4;
            var closest: i32 = std.math.maxInt(i32);
            var index: usize = 0;
            for (colors, 0..) |c, j| {
                const dr = r - @as(i32, @intCast((c >> 16) & 255));
                const dg = g - @as(i32, @intCast((c >> 8) & 255));
                const db = b - @as(i32, @intCast(c & 255));
                const dist = dr * dr + dg * dg + db * db;
                if (dist < closest) {
                    closest = dist;
                    index = j;
                }
            }
            try std.testing.expectEqual(index, actual);
        }
    }
}
