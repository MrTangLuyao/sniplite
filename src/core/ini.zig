//
// ini.zig
//
// Read and edit the [sniplite] section without reformatting the rest of the file.
//

const std = @import("std");
const features = @import("features");
const types = @import("../platform/platform.zig");
const config = @import("config.zig");
const tools = @import("../editor/tools.zig");
const Config = config.Config;
const Words = @import("words.zig");
const Text = []const u8;
const eq = std.ascii.eqlIgnoreCase;
const bom = "\xef\xbb\xbf";

const languages = Words.init(&.{ "auto", "en", "zh-CN", "zh-TW", "ja", "ko", "fr", "de", "es" });
const ocr_engines = Words.init(&.{ "tiny", "small", "korean", "system", "umi", "space", "vision" });
const themes = Words.init(&.{ "auto", "light", "dark" });
const detects = Words.init(&.{ "controls", "windows", "elements" });
const formats = Words.init(&config.RecFormat.names);
const quality = Words.init(&.{ "auto", "small", "high", "custom" });
const audio = Words.init(&.{ "off", "system", "mic", "both" });
const patterns = Words.init(&.{ "solid", "dashed", "dotted" });
const shapes = Words.init(&.{ "rectangle", "ellipse", "star" });
const shape_ids = [_]u8{ 1, 2, 12 };
const filenames = Words.init(&.{
    "sniplite_yyyy-MM-dd_HH-mm-ss",   "sniplite_yyyyMMdd_HHmmss",
    "Screenshot_yyyy-MM-dd_HH-mm-ss", "Screenshot_yyyyMMdd_HHmmss",
    "yyyy-MM-dd_HH-mm-ss",            "yyyyMMdd_HHmmss",
    "yyyyMMddHHmmss",
});
const hotkeys = [config.HOTKEY_COUNT]Text{
    "hotkey",        "copy_hotkey",   "quick_hotkey",   "pin_hotkey",         "toggle_hotkey",
    "pick_hotkey",   "record_hotkey", "ocr_hotkey",     "ocr_copy_hotkey",    "long_hotkey",
    "window_hotkey", "size_hotkey",   "restore_hotkey", "capture_pin_hotkey",
};

const Key = enum(u8) {
    lang,
    theme,
    tray,
    autostart,
    auto_update,
    open_capture,
    mcp_enabled,
    save_dir,
    quick_save_selection,
    also_save,
    double_click_copy,
    auto_scroll,
    file_name,
    app_name,
    app_title,
    exit_ask,
    exit_ask_right,
    detect,
    rotate,
    remember_tools,
    smart_shapes,
    capture,
    hdr_output,
    image_format,
    jpeg_quality,
    pin_top,
    pin_text,
    pin_border,
    pin_shadow,
    keep_history,
    cache_history_on_disk,
    rec_dir,
    rec_previous,
    last_dir,
    block_apps,
    rec_format,
    rec_hdr,
    rec_fps,
    rec_quality,
    rec_kbps,
    rec_countdown,
    rec_limit_minutes,
    rec_border,
    rec_cursor,
    rec_audio,
    rec_click_fx,
    rec_toolbar,
    rec_include_toolbar,
    color_hex,
    picker_live,
    ocr_engine,
    umi_ocr_address,
    ocr_language,
    ocr_accurate,
    ocr_enabled,
    ocr_preserve_table,
    ocr_live,
    translate_enabled,
    translate_target,
    hotkey_priority,
    block_fullscreen,
    tool_shape,
    tool_brush,
    tool_stroke,
    tool_line_pattern,
    tool_arrow_head,
    tool_arrow_pattern,
    tool_text_bold,
    tool_text_italic,
    tool_text_shadow,
    tool_text_outline,
    tool_text_outline_color,
    ai_url,
    ai_model,
    ai_key,
    translate_provider,
    google_key,
    bing_key,
    bing_region,
    deepl_key,
    deepseek_key,
    deepseek_model,
    siliconflow_key,
    siliconflow_model,
};

const providers = blk: {
    const ids = std.meta.fieldNames(config.TranslateProvider);
    var words: [ids.len]Text = undefined;
    for (ids, 0..) |id, i| words[i] = id;
    break :blk Words.init(&words);
};

fn providerField(key: Key) ?config.ProviderField {
    inline for (comptime std.meta.fieldNames(config.ProviderField)) |name| {
        if (key == @field(Key, name)) return @field(config.ProviderField, name);
    }
    return null;
}
const flags = [_]struct { Key, Text }{
    .{ .tray, "show_tray_icon" },                     .{ .autostart, "autostart" },                      .{ .auto_update, "auto_update" },
    .{ .open_capture, "open_capture_on_launch" },     .{ .also_save, "also_save_on_copy" },              .{ .double_click_copy, "auto_copy_on_double_click" },
    .{ .app_name, "app_name_prefix" },                .{ .rotate, "rotate_selection" },                  .{ .remember_tools, "remember_tools" },
    .{ .hdr_output, "hdr_output" },                   .{ .pin_top, "pin_always_on_top" },                .{ .pin_text, "pin_text_enabled" },
    .{ .pin_border, "pin_border" },                   .{ .pin_shadow, "pin_shadow" },                    .{ .rec_border, "rec_border" },
    .{ .rec_cursor, "rec_cursor" },                   .{ .rec_click_fx, "rec_click_fx" },                .{ .rec_toolbar, "rec_toolbar" },
    .{ .rec_include_toolbar, "rec_include_toolbar" }, .{ .color_hex, "picker_hex_default" },             .{ .picker_live, "picker_live" },
    .{ .ocr_accurate, "ocr_accurate" },               .{ .ocr_enabled, "ocr_enabled" },                  .{ .hotkey_priority, "hotkey_priority" },
    .{ .ocr_preserve_table, "ocr_preserve_table" },   .{ .mcp_enabled, "mcp_enabled" },                  .{ .cache_history_on_disk, "cache_history_on_disk" },
    .{ .keep_history, "keep_history" },               .{ .block_fullscreen, "yield_hotkey_fullscreen" }, .{ .quick_save_selection, "quick_save_selection" },
    .{ .rec_hdr, "rec_hdr" },                         .{ .smart_shapes, "smart_shapes" },                .{ .ocr_live, "ocr_live" },
    .{ .translate_enabled, "translate_enabled" },     .{ .auto_scroll, "auto_scroll" },
};
const hk = std.meta.fieldNames(Key).len;
// A zero entry marks keys outside the flag table. Store offset + 1 so
// a flag at the very beginning of Config is representable too.
const flag_offsets = blk: {
    var offsets: [hk]u16 = @splat(0);
    for (flags) |flag| {
        const id = @backingInt(flag[0]);
        if (@FieldType(Config, flag[1]) != bool or offsets[id] != 0) @compileError("invalid flag");
        offsets[id] = @offsetOf(Config, flag[1]) + 1;
    }
    break :blk offsets;
};
const bind = hk + hotkeys.len;
const swatch = bind + config.EDITOR_COUNT;
const count = swatch + types.PALETTE_SIZE;
// Pack the key names once. Small offsets replace two machine words and a
// relocation per key, including every editor binding and colour swatch.
const names = blk: {
    @setEvalBranchQuota(30000);
    var keys: [count]Text = undefined;
    for (std.meta.fieldNames(Key), 0..) |key, i| keys[i] = key;
    for (hotkeys, hk..) |key, i| keys[i] = key;
    for (config.EDITOR_NAMES, bind..) |key, i| keys[i] = "bind_" ++ key;
    for (swatch..count) |i| keys[i] = std.fmt.comptimePrint("swatch_{d}", .{i - swatch + 1});
    var offsets: [count + 1]u16 = undefined;
    var bytes: Text = "";
    for (keys, 0..) |key, i| {
        offsets[i] = bytes.len;
        if (available(i)) bytes = bytes ++ key;
    }
    offsets[count] = bytes.len;
    break :blk .{ .bytes = bytes, .offsets = offsets };
};

fn name_at(id: usize) Text {
    return names.bytes[names.offsets[id]..names.offsets[id + 1]];
}

fn key_id(key: Text) ?u8 {
    if (key.len == 0) return null;
    for (0..count) |id| if (eq(name_at(id), key)) return @intCast(id);
    return null;
}

fn decimal(value: Text) ?u32 {
    if (value.len == 0) return null;
    var n: u32 = 0;
    for (value) |c| {
        if (!std.ascii.isDigit(c) or n > 200000) return null;
        n = n * 10 + (c - '0');
    }
    return n;
}

// Windows profile integers allow signs, a hexadecimal prefix and trailing comments.
fn boolean(value: Text, preview: bool) bool {
    if (preview and (eq(value, "true") or eq(value, "yes"))) return true;
    var p: usize = @intFromBool(value.len != 0 and (value[0] == '-' or value[0] == '+'));
    const hex = value.len >= p + 2 and eq(value[p..][0..2], "0x");
    if (hex) p += 2;
    const base: u8 = if (hex) 16 else 10;
    var n: u32 = 0;
    for (value[p..]) |c| {
        const d = std.fmt.charToDigit(c, base) catch break;
        n = n *% base +% d;
    }
    return n != 0;
}

// The early 2.0 preview used numeric options and a few different key names.
// Only the reader knows those names. All saves use the original vocabulary.
fn preview_key(key: Text) ?u8 {
    const aliases = Words.aliases(Key, &.{
        .{ "language", .lang },                .{ "name_rule", .file_name },                      .{ "low_memory", .capture },
        .{ "capture_gdi", .capture },          .{ "pin_always_on_top", .pin_top },                .{ "pin_text_enabled", .pin_text },
        .{ "picker_hex_default", .color_hex }, .{ "yield_hotkey_fullscreen", .block_fullscreen }, .{ "shape_tool", .tool_shape },
        .{ "brush_tool", .tool_brush },        .{ "stroke_choice", .tool_stroke },                .{ "uniform_arrow", .tool_arrow_head },
    });
    if (features.record and eq(key, "rec_follow_save")) return @backingInt(Key.rec_previous);
    if (aliases.names.find(key)) |i| return @backingInt(aliases.codes[i]);
    if (std.mem.startsWith(u8, key, "hotkey_")) {
        const n = decimal(key[7..]) orelse return null;
        if (n < hotkeys.len) return @intCast(hk + n);
    }
    if (std.mem.startsWith(u8, key, "color_")) {
        const n = decimal(key[6..]) orelse return null;
        if (n < count - swatch) return @intCast(swatch + n);
    }
    return key_id(key);
}

fn choice(value: Text, words: Words, preview: bool) ?u8 {
    if (!preview) return words.find(value);
    const n = decimal(value) orelse return null;
    return if (n < words.len()) @intCast(n) else null;
}

fn style_bit(key: Key) u8 {
    return switch (key) {
        .tool_text_bold => tools.TEXT_BOLD,
        .tool_text_italic => tools.TEXT_ITALIC,
        .tool_text_outline => tools.TEXT_OUTLINE,
        else => tools.TEXT_SHADOW,
    };
}

// Unavailable settings survive round trips through another edition.
fn available(id: usize) bool {
    if (id >= swatch) return true;
    if (id >= bind) return config.editor_available(id - bind);
    if (id >= hk) return config.global_available(id - hk);
    const key: Key = @fromBackingInt(@intCast(id));
    if (providerField(key) != null) return features.ocr;
    return switch (key) {
        .rec_dir, .rec_previous, .rec_format, .rec_hdr, .rec_fps, .rec_quality, .rec_kbps, .rec_countdown, .rec_limit_minutes, .rec_border, .rec_cursor, .rec_audio, .rec_click_fx, .rec_toolbar, .rec_include_toolbar => features.record,
        .ocr_engine, .umi_ocr_address, .ocr_accurate, .ocr_language, .ocr_enabled, .ocr_preserve_table, .ocr_live, .translate_enabled, .translate_target, .translate_provider, .ai_url, .ai_model, .ai_key => features.ocr,
        .mcp_enabled => features.mcp,
        .auto_update => features.update,
        else => true,
    };
}

fn apply(cfg: *Config, id: u8, value: Text, preview: bool) void {
    if (name_at(id).len == 0) return;
    if (id >= swatch or id == @backingInt(Key.tool_text_outline_color)) {
        const rgb = if (value.len == 7 and value[0] == '#') value[1..] else value;
        if (rgb.len == 0 or rgb.len > 6 or (!preview and rgb.len != 6)) return;
        var color: u32 = 0;
        for (rgb) |c| color = color * 16 + (std.fmt.charToDigit(c, 16) catch return);
        const dest = if (id >= swatch) &cfg.palette[id - swatch] else &cfg.text_outline_color;
        dest.* = color;
        return;
    }
    if (id >= hk) {
        const parsed = config.Hotkey.parse(value) orelse return;
        if (id >= bind) {
            cfg.editor_keys[id - bind] = config.editor_key(parsed.key, parsed.modifiers) orelse return;
        } else {
            var buf: [32]u8 = undefined;
            cfg.set_hotkey(id - hk, parsed.label(&buf) orelse return);
        }
        return;
    }
    const key: Key = @fromBackingInt(id);
    if (key == .last_dir or key == .block_apps) {
        _ = Config.set_text(if (key == .last_dir) &cfg.last_dir else &cfg.block_apps, value);
        return;
    }
    const recording_dir = features.record and key == .rec_dir;
    if (key == .save_dir or recording_dir) {
        if (cfg.set_dir(recording_dir, value) and recording_dir and !preview)
            cfg.rec_follow_save_dir = value.len == 0;
        return;
    }
    if (features.record and key == .rec_previous) {
        if (preview) cfg.rec_follow_save_dir = boolean(value, true) else if (cfg.rec_follow_save_dir) {
            _ = cfg.set_dir(true, value);
        }
        return;
    }
    if (features.ocr and key == .umi_ocr_address) {
        cfg.umi_ocr_address = config.UmiAddress.parse(value) orelse .{};
        return;
    }
    if (features.ocr and key == .translate_provider) {
        // Do not send text to a public default if this version cannot read the provider.
        cfg.translate_provider = @fromBackingInt(choice(value, providers, preview) orelse @backingInt(config.TranslateProvider.custom));
        return;
    }
    if (features.ocr) if (providerField(key)) |field| {
        if (!cfg.set_provider_value(field, value)) {
            // An invalid saved key must not silently enable the public service.
            if (field == .google_key or field == .bing_key) _ = cfg.set_provider_value(field, "!");
        }
        return;
    };
    if (features.ocr and (key == .ai_url or key == .ai_model or key == .ai_key)) {
        _ = cfg.set_ai(switch (key) {
            .ai_url => .url,
            .ai_model => .model,
            else => .key,
        }, value);
        return;
    }
    if (value.len == 0 or value.len >= 64) return;
    const offset = flag_offsets[id];
    if (offset != 0) {
        std.mem.asBytes(cfg)[offset - 1] = @intFromBool(boolean(value, preview));
        return;
    }
    switch (key) {
        .lang => cfg.language = @fromBackingInt(choice(value, languages, preview) orelse 0),
        .theme => cfg.theme = @fromBackingInt(choice(value, themes, preview) orelse return),
        .file_name => cfg.file_name_rule = choice(value, filenames, preview) orelse return,
        .app_title => cfg.app_title_mode = @intFromBool(boolean(value, preview)),
        .exit_ask, .exit_ask_right => {
            if (preview) {
                const n = decimal(value) orelse return;
                if (n <= 3) cfg.exit_ask = @fromBackingInt(@as(i32, @intCast(n)));
            } else {
                const mask: i32 = if (key == .exit_ask) 1 else 2;
                cfg.exit_ask = @fromBackingInt((@backingInt(cfg.exit_ask) & ~mask) | if (boolean(value, false)) mask else 0);
            }
        },
        .ocr_engine => if (features.ocr) {
            cfg.ocr_engine = choice(value, ocr_engines, preview) orelse return;
        },
        .translate_target => if (features.ocr) {
            cfg.translate_target = choice(value, languages, preview) orelse return;
        },
        .ocr_language => if (features.ocr) {
            cfg.ocr_language = choice(value, languages, preview) orelse return;
        },
        .detect => cfg.detect_mode = @fromBackingInt(choice(value, detects, preview) orelse return),
        .capture => cfg.capture_gdi = if (preview) boolean(value, true) else eq(value, "gdi"),
        .jpeg_quality => {
            const q = decimal(value) orelse return;
            if (q <= 100 and std.mem.indexOfScalar(u8, &config.JPEG_QUALITIES, @intCast(q)) != null)
                cfg.jpeg_quality = @intCast(q);
        },
        .image_format => cfg.default_format = if (eq(value, "jpg") or eq(value, "jpeg") or eq(value, "1")) .jpeg else .png,
        .rec_format => if (features.record) {
            const container = choice(value, formats, preview) orelse return;
            cfg.rec_format = config.RecFormat.from_index(@intCast(container)) orelse return;
        },
        .rec_audio => if (features.record) {
            cfg.rec_audio = choice(value, audio, preview) orelse return;
        },
        .rec_quality => if (features.record) {
            cfg.rec_quality = @fromBackingInt(choice(value, quality, preview) orelse return);
        },
        .rec_fps => if (features.record) {
            const n = decimal(value) orelse return;
            if (n > 60) return;
            cfg.rec_fps_index = if (preview)
                std.mem.indexOfScalar(u8, &config.FPS_IDS, @intCast(n)) orelse return
            else
                std.mem.indexOfScalar(i32, &config.RECORD_FPS, @intCast(n)) orelse return;
        },
        .rec_limit_minutes => if (features.record) {
            const n = decimal(value) orelse return;
            cfg.rec_limit_index = std.mem.indexOfScalar(u32, &config.RECORD_LIMIT_MINUTES, n) orelse return;
        },
        .rec_countdown => if (features.record) {
            const n = decimal(value) orelse return;
            if (n <= 9) cfg.rec_countdown = @intCast(n);
        },
        .rec_kbps => if (features.record) {
            const n = decimal(value) orelse return;
            if (n >= 100 and n <= 200000) cfg.rec_kbps = @intCast(n);
        },
        .tool_shape => {
            if (preview) {
                const n = decimal(value) orelse return;
                for (shape_ids) |shape| if (n == shape) {
                    cfg.shape_tool = shape;
                    break;
                };
            } else cfg.shape_tool = shape_ids[shapes.find(value) orelse return];
        },
        .tool_brush => {
            if (preview) {
                const n = decimal(value) orelse return;
                if (n == 5 or n == 6) cfg.brush_tool = @intCast(n);
            } else cfg.brush_tool = if (eq(value, "marker")) 6 else 5;
        },
        .tool_stroke => {
            if (preview) {
                const n = decimal(value) orelse return;
                if (n <= 8) cfg.stroke_choice = @intCast(n);
            } else cfg.stroke_choice = if (eq(value, "arrow")) 3 else 0;
        },
        .tool_line_pattern => if (cfg.stroke_choice < 3) {
            cfg.stroke_choice = patterns.find(value) orelse return;
        },
        .tool_arrow_head => {
            cfg.uniform_arrow = if (preview) boolean(value, true) else eq(value, "uniform");
            if (!preview and cfg.stroke_choice >= 3 and cfg.uniform_arrow) cfg.stroke_choice = 6;
        },
        .tool_arrow_pattern => if (cfg.stroke_choice >= 3) {
            cfg.stroke_choice += patterns.find(value) orelse return;
        },
        .tool_text_bold, .tool_text_italic, .tool_text_shadow, .tool_text_outline => {
            const bit = style_bit(key);
            if (eq(value, "on")) cfg.text_style |= bit else if (eq(value, "off")) cfg.text_style &= ~bit;
        },
        else => unreachable,
    }
}

fn digit(b: bool) Text {
    return if (b) "1" else "0";
}

fn render(cfg: *const Config, id: usize, buf: *[32]u8) ?Text {
    if (name_at(id).len == 0) return null;
    if (id >= swatch or id == @backingInt(Key.tool_text_outline_color)) {
        const color = if (id >= swatch) cfg.palette[id - swatch] else cfg.text_outline_color;
        buf[0..6].* = @import("../graphics/pixel.zig").hex_rgb(color);
        return buf[0..6];
    }
    if (id >= bind) return cfg.editor_keys[id - bind].label(buf);
    if (id >= hk) {
        const value = cfg.hotkey_slice(id - hk);
        if (std.mem.indexOf(u8, value, "Cmd+")) |pos| {
            @memcpy(buf[0..value.len], value);
            @memcpy(buf[pos..][0..3], "Win");
            return buf[0..value.len];
        }
        return value;
    }
    const key: Key = @fromBackingInt(@as(u8, @intCast(id)));
    if (features.ocr) if (providerField(key)) |field| return cfg.provider_value(field);
    const offset = flag_offsets[id];
    if (offset != 0) return digit(std.mem.asBytes(cfg)[offset - 1] != 0);
    return switch (key) {
        .lang => languages.at(@intCast(@backingInt(cfg.language))),
        .theme => themes.at(@intCast(@backingInt(cfg.theme))),
        .save_dir => cfg.save_dir[0..cfg.save_dir_len],
        .last_dir => std.mem.sliceTo(&cfg.last_dir, 0),
        .block_apps => std.mem.sliceTo(&cfg.block_apps, 0),
        .rec_dir => if (!features.record) null else if (cfg.rec_follow_save_dir) "" else cfg.rec_dir[0..cfg.rec_dir_len],
        .rec_previous => if (features.record and cfg.rec_follow_save_dir) cfg.rec_dir[0..cfg.rec_dir_len] else null,
        .file_name => filenames.at(@intCast(cfg.file_name_rule)),
        .app_title => digit(cfg.app_title_mode != 0),
        .exit_ask => digit(@backingInt(cfg.exit_ask) & 1 != 0),
        .exit_ask_right => digit(@backingInt(cfg.exit_ask) & 2 != 0),
        .ocr_engine => if (features.ocr) ocr_engines.at(cfg.ocr_engine) else null,
        .umi_ocr_address => if (!features.ocr or eq(cfg.umi_ocr_address.slice(), config.UmiAddress.default_text)) null else cfg.umi_ocr_address.slice(),
        .translate_provider => if (features.ocr) @tagName(cfg.translate_provider) else null,
        .translate_target => if (features.ocr) languages.at(cfg.translate_target) else null,
        .ocr_language => if (features.ocr) languages.at(cfg.ocr_language) else null,
        .detect => detects.at(@intCast(@backingInt(cfg.detect_mode))),
        .capture => if (cfg.capture_gdi) "gdi" else "dxgi",
        .image_format => if (cfg.default_format == .jpeg) "jpg" else "png",
        .jpeg_quality => std.fmt.bufPrint(buf, "{d}", .{@as(i32, cfg.jpeg_quality)}) catch unreachable,
        .rec_format => if (features.record) formats.at(@intCast(@backingInt(cfg.rec_format))) else null,
        .rec_audio => if (features.record) audio.at(@intCast(cfg.rec_audio)) else null,
        .rec_quality => if (features.record) quality.at(@intCast(@backingInt(cfg.rec_quality))) else null,
        .rec_fps, .rec_countdown, .rec_limit_minutes, .rec_kbps => if (!features.record) null else std.fmt.bufPrint(buf, "{d}", .{switch (key) {
            .rec_fps => config.RECORD_FPS[cfg.rec_fps_index],
            .rec_countdown => cfg.rec_countdown,
            .rec_limit_minutes => @as(i32, @intCast(config.RECORD_LIMIT_MINUTES[cfg.rec_limit_index])),
            else => cfg.rec_kbps,
        }}) catch unreachable,
        .tool_shape => shapes.at(std.mem.indexOfScalar(u8, &shape_ids, cfg.shape_tool) orelse 0),
        .tool_brush => if (cfg.brush_tool == 6) "marker" else "pen",
        .tool_stroke => if (cfg.stroke_choice >= 3) "arrow" else "line",
        .tool_line_pattern => if (cfg.stroke_choice < 3) patterns.at(cfg.stroke_choice) else null,
        .tool_arrow_pattern => if (cfg.stroke_choice >= 3) patterns.at(cfg.stroke_choice % 3) else null,
        .tool_arrow_head => if (cfg.arrow_uniform()) "uniform" else "tapered",
        .tool_text_bold, .tool_text_italic, .tool_text_shadow, .tool_text_outline => if (cfg.text_style & style_bit(key) != 0) "on" else "off",
        .ai_url => if (features.ocr) cfg.ai_url_slice() else null,
        .ai_model => if (features.ocr) cfg.ai_model_slice() else null,
        .ai_key => if (features.ocr) cfg.ai_key_slice() else null,
        else => unreachable,
    };
}

const Lines = struct {
    text: Text,
    pos: usize = 0,

    fn next(self: *Lines) ?Text {
        const start = self.pos;
        if (start == self.text.len) return null;
        const n = start + (std.mem.indexOfAny(u8, self.text[start..], "\r\n") orelse (self.text.len - start));
        self.pos = n;
        if (n < self.text.len and self.text[n] == '\r') self.pos += 1;
        if (self.pos < self.text.len and self.text[self.pos] == '\n') self.pos += 1;
        return std.mem.trim(u8, self.text[start..n], " \t");
    }
};

const Section = struct {
    header: usize = 0,
    preamble: usize = 0,
    start: usize = 0,
    end: usize,
    kind: enum { empty, unknown, preview, sniplite } = .empty,

    fn find(text: Text) Section {
        var s = Section{ .end = text.len };
        var lines = Lines{ .text = text };
        var inside = false;
        var first = text.len;
        while (true) {
            const start = lines.pos;
            const line = lines.next() orelse break;
            if (line.len == 0 or line[0] == ';' or line[0] == '#') continue;
            if (s.kind == .empty) {
                first = start;
                s.kind = .unknown;
            }
            if (line[0] != '[') continue;
            const close = std.mem.indexOfScalar(u8, line, ']') orelse continue;
            if (inside) {
                s.end = start;
                if (s.kind == .sniplite) break;
                inside = false;
            }
            const name = std.mem.trim(u8, line[1..close], " \t");
            const native = eq(name, "sniplite");
            if (native or (s.kind != .preview and eq(name, "sniplite-next"))) {
                s = .{ .header = start, .start = lines.pos, .end = text.len, .kind = if (native) .sniplite else .preview };
                inside = true;
            } else if (s.kind == .unknown) s.end = @min(s.end, start);
        }
        // Drop only the opening comment block of a sniplite file. Keep
        // comments inside sections and any unrelated section before ours.
        if (s.kind == .empty or s.header == first) s.preamble = first;
        return s;
    }
};

const Entry = struct {
    key: Text,
    value: Text,

    fn read(line: Text) ?Entry {
        if (line.len == 0 or line[0] == '#' or line[0] == ';') return null;
        const pos = std.mem.indexOfScalar(u8, line, '=') orelse return null;
        const key = std.mem.trimEnd(u8, line[0..pos], " \t");
        var value = std.mem.trimStart(u8, line[pos + 1 ..], " \t");
        if (value.len >= 2 and (value[0] == '"' or value[0] == '\'') and value[0] == value[value.len - 1])
            value = value[1 .. value.len - 1];
        return .{ .key = key, .value = value };
    }
};

// Store slices, never a second copy of the INI. Ordered slots keep edits in
// source order. Applying in key order makes dependent settings independent
// of whether the corresponding line appeared first or last in the file.
const Entries = struct {
    values: [count]?Text = @splat(null),
    order: [count]u8 = undefined,
    repair: [config.HOTKEY_COUNT]bool = @splat(false),
    legacy_history: bool = false,
    len: usize = 0,

    fn load(self: *Entries, cfg: *Config, section: Text, preview: bool) void {
        var quick: ?Text = null;
        var lines = Lines{ .text = section };
        while (lines.next()) |line| {
            const entry = Entry.read(line) orelse continue;
            if (eq(entry.key, "save_history")) self.legacy_history = true;
            if (quick == null and eq(entry.key, "quick_dir")) quick = entry.value;
            const id = (if (preview) preview_key(entry.key) else key_id(entry.key)) orelse continue;
            if (self.values[id] != null) continue;
            self.values[id] = entry.value;
            self.order[self.len] = id;
            self.len += 1;
        }
        if (!preview) cfg.auto_update = features.update;
        if (self.values[@backingInt(Key.save_dir)] == null) {
            if (quick) |path| _ = cfg.set_dir(false, path);
        }
        for (self.values, 0..) |value, i| {
            if (value) |v| apply(cfg, @intCast(i), v, preview);
        }
        // Preserve existing custom endpoints unless a provider was explicitly chosen.
        if (features.ocr and self.values[@backingInt(Key.translate_provider)] == null and
            (self.values[@backingInt(Key.ai_url)] orelse @as(Text, "")).len != 0)
            cfg.translate_provider = .custom;
        // Resolve old empty bindings after reading all slots, independent of file order.
        for (0..config.HOTKEY_COUNT) |slot| {
            if (!config.HotkeySlot.required(slot)) continue;
            const saved = config.Hotkey.parse(self.values[hk + slot] orelse "");
            self.repair[slot] = saved == null or saved.?.key == 0;
            for (0..config.HOTKEY_COUNT) |other| {
                if (!config.global_available(other) or config.HotkeySlot.required(other)) continue;
                if (std.mem.eql(u8, cfg.hotkey_slice(slot), cfg.hotkey_slice(other))) {
                    cfg.set_hotkey(other, "None");
                    self.repair[other] = true;
                }
            }
        }
    }

    // Persist repairs on the next normal save without overwriting unrelated disk edits.
    fn replacement(self: *const Entries, cfg: *const Config, old: *const Config, disk: *const Config, id: usize, tmp: *[32]u8) ?Text {
        if (id >= hk and id < bind and self.repair[id - hk] and
            std.mem.eql(u8, cfg.hotkey_slice(id - hk), disk.hotkey_slice(id - hk)))
            return render(cfg, id, tmp);
        return changed(cfg, old, id, tmp);
    }
};

fn without_bom(text: Text) Text {
    return if (std.mem.startsWith(u8, text, bom)) text[bom.len..] else text;
}

fn checked(text: Text) !Section {
    if (std.mem.indexOfScalar(u8, text, 0) != null or !std.unicode.utf8ValidateSlice(text))
        return error.InvalidIni;
    const s = Section.find(text);
    if (s.kind == .unknown) return error.InvalidIni;
    return s;
}

pub fn valid(text: Text) bool {
    _ = checked(without_bom(text)) catch return false;
    return true;
}

pub fn parse(cfg: *Config, original: Text) void {
    const body = without_bom(original);
    const section = Section.find(body);
    var entries = Entries{};
    entries.load(cfg, body[section.start..section.end], section.kind != .sniplite);
}

const Output = struct {
    buf: []u8,
    len: usize = 0,

    fn add(self: *Output, value: Text) !void {
        if (value.len > self.buf.len - self.len) return error.NoSpaceLeft;
        @memcpy(self.buf[self.len..][0..value.len], value);
        self.len += value.len;
    }

    // The retired exit setting must never choose the temporary storage mode.
    fn drop_legacy_history(self: *Output, start: usize) void {
        var lines = Lines{ .text = self.buf[start..self.len] };
        self.len = start;
        while (true) {
            const pos = lines.pos;
            const line = lines.next() orelse break;
            if (Entry.read(line)) |entry| {
                if (eq(entry.key, "save_history")) continue;
            }
            const raw = lines.text[pos..lines.pos];
            std.mem.copyForwards(u8, self.buf[self.len..][0..raw.len], raw);
            self.len += raw.len;
        }
    }

    fn newline(self: *Output, eol: Text) !void {
        if (self.len != 0 and self.buf[self.len - 1] != '\n' and self.buf[self.len - 1] != '\r') try self.add(eol);
    }

    fn setting(self: *Output, value: Text, quoted: bool) !void {
        if (std.mem.indexOfAny(u8, value, "\x00\r\n") != null) return error.InvalidIni;
        const quote = !quoted and (std.mem.trim(u8, value, " \t").len != value.len or
            (value.len >= 2 and (value[0] == '"' or value[0] == '\'') and value[value.len - 1] == value[0]));
        if (quote) try self.add("\"");
        try self.add(value);
        if (quote) try self.add("\"");
    }
};

fn changed(cfg: *const Config, old: *const Config, id: usize, buf: *[32]u8) ?Text {
    const value = render(cfg, id, buf) orelse return null;
    var scratch: [32]u8 = undefined;
    const before = render(old, id, &scratch) orelse return value;
    return if (std.mem.eql(u8, value, before)) null else value;
}

pub fn merge(cfg: *const Config, baseline: ?*const Config, original: Text, buf: []u8) !Text {
    const text = without_bom(original);
    const prefix = original.len - text.len;
    const s = try checked(text);
    const eol = if (std.mem.indexOfAny(u8, text, "\r\n")) |p|
        text[p..][0..if (std.mem.startsWith(u8, text[p..], "\r\n")) @as(usize, 2) else 1]
    else if (@import("builtin").os.tag == .windows) "\r\n" else "\n";
    var out = Output{ .buf = buf };
    try out.add(original[0..prefix]);
    var tmp: [32]u8 = undefined;
    var entries = Entries{};
    var disk: Config = undefined;
    const old = baseline orelse &disk;
    if (s.kind == .sniplite or (s.kind == .preview and baseline != null)) {
        config.init_defaults(&disk);
        entries.load(&disk, text[s.start..s.end], s.kind == .preview);
    }
    if (s.kind == .sniplite) {
        var start = s.preamble;
        for (entries.order[0..entries.len]) |id| {
            const value = entries.replacement(cfg, old, &disk, id, &tmp) orelse continue;
            const raw = entries.values[id].?;
            const pos = @intFromPtr(raw.ptr) - @intFromPtr(text.ptr);
            try out.add(text[start..pos]);
            try out.setting(value, text[pos - 1] == '"' or text[pos - 1] == '\'');
            start = pos + raw.len;
        }
        try out.add(text[start..s.end]);
        if (entries.legacy_history) out.drop_legacy_history(prefix + s.start - s.preamble);
    } else {
        // Import the numeric preview once. Only its known keys are replaced.
        try out.add(text[s.preamble..if (s.kind == .preview) s.header else s.end]);
        if (out.len > prefix) try out.newline(eol);
        try out.add("[sniplite]");
        try out.add(eol);
        if (s.kind == .preview) {
            var lines = Lines{ .text = text[s.start..s.end] };
            while (true) {
                const start = lines.pos;
                const line = lines.next() orelse break;
                if (Entry.read(line)) |entry| {
                    if (preview_key(entry.key)) |id| {
                        if (name_at(id).len != 0) continue;
                    }
                }
                try out.add(lines.text[start..lines.pos]);
            }
        }
    }
    for (0..count) |id| {
        if (s.kind == .sniplite and entries.values[id] != null) continue;
        const source = if (s.kind == .preview and baseline != null and changed(cfg, old, id, &tmp) == null) &disk else cfg;
        if (s.kind != .sniplite and id >= bind and id < swatch and
            std.meta.eql(source.editor_keys[id - bind], config.DEFAULT_EDITOR_KEYS[id - bind])) continue;
        const value = (if (s.kind == .sniplite) entries.replacement(cfg, old, &disk, id, &tmp) else render(source, id, &tmp)) orelse continue;
        if (features.ocr and value.len == 0 and id >= @backingInt(Key.ai_url) and id <= @backingInt(Key.siliconflow_model)) continue;
        try out.newline(eol);
        try out.add(name_at(id));
        try out.add("=");
        try out.setting(value, false);
        try out.add(eol);
    }
    try out.add(text[s.end..]);
    return out.buf[0..out.len];
}

pub fn format(cfg: *const Config, buf: []u8) !Text {
    return merge(cfg, null, "", buf);
}
