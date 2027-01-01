//
// config.zig
//
// Complete INI configuration model matching original sniplite's config.h.
//

const std = @import("std");
const features = @import("features");
const LabelBuffer = @import("label_buffer.zig");
const types = @import("../platform/platform.zig");
const editor_tools = @import("../editor/tools.zig");

// Validate once on load. Both platforms use the same numeric address and
// never accept credentials, hostnames or URL paths in this setting.
pub const UmiAddress = extern struct {
    pub const default_text = "127.0.0.1:1224";

    text: [54]u8 = default_text.* ++ @as([54 - default_text.len]u8, @splat(0)),
    port: u16 = 1224,
    host_len: u8 = "127.0.0.1".len,
    remote: bool = false,

    pub fn parse(value: []const u8) ?UmiAddress {
        var address = UmiAddress{};
        if (value.len >= address.text.len) return null;
        const colon = std.mem.lastIndexOfScalar(u8, value, ':') orelse return null;
        const digits = value[colon + 1 ..];
        if (digits.len == 0 or digits.len > 5) return null;
        for (digits) |c| if (!std.ascii.isDigit(c)) return null;
        const ip = std.Io.net.IpAddress.parseLiteral(value) catch return null;
        address.port = ip.getPort();
        if (address.port == 0) return null;
        address.remote = switch (ip) {
            .ip4 => |v| v.bytes[0] != 127,
            .ip6 => |v| !v.eql(.loopback(address.port)),
        };
        address.host_len = @intCast(colon);
        @memcpy(address.text[0..value.len], value);
        address.text[value.len] = 0;
        return address;
    }

    pub fn slice(self: *const UmiAddress) []const u8 {
        return std.mem.sliceTo(&self.text, 0);
    }
};

pub const version = @import("../version.zig").number;
pub const product = "sniplite " ++ version;
pub const display_product = if (features.update) product else product ++ " " ++ features.edition;

pub const TranslateProvider = enum(u8) {
    google,
    bing,
    memory,
    deepl,
    deepseek,
    siliconflow,
    custom,

    pub fn endpoint(self: TranslateProvider) []const u8 {
        return switch (self) {
            .google => "https://translation.googleapis.com/language/translate/v2",
            .bing => "https://api.cognitive.microsofttranslator.com/translate",
            .memory => "https://api.mymemory.translated.net/get",
            .deepl => "https://api.deepl.com/v2/translate",
            .deepseek => "https://api.deepseek.com",
            .siliconflow => "https://api.siliconflow.cn",
            .custom => "",
        };
    }

    fn keyField(self: TranslateProvider) ?ProviderField {
        return switch (self) {
            .google => .google_key,
            .bing => .bing_key,
            .deepl => .deepl_key,
            .deepseek => .deepseek_key,
            .siliconflow => .siliconflow_key,
            else => null,
        };
    }

    fn modelField(self: TranslateProvider) ?ProviderField {
        return switch (self) {
            .bing => .bing_region,
            .deepseek => .deepseek_model,
            .siliconflow => .siliconflow_model,
            else => null,
        };
    }
};

const ProviderSettings = struct {
    google_key: [1152]u8 = @splat(0),
    bing_key: [1152]u8 = @splat(0),
    bing_region: [64]u8 = @splat(0),
    deepl_key: [1152]u8 = @splat(0),
    deepseek_key: [1152]u8 = @splat(0),
    deepseek_model: [64]u8 = @splat(0),
    siliconflow_key: [1152]u8 = @splat(0),
    siliconflow_model: [64]u8 = @splat(0),
};
pub const ProviderField = std.meta.FieldEnum(ProviderSettings);

pub const Language = enum(i32) {
    system = 0,
    en = 1,
    zh_cn = 2,
    zh_tw = 3,
    ja = 4,
    ko = 5,
    fr = 6,
    de = 7,
    es = 8,
};

pub const Theme = enum(i32) {
    auto = 0,
    light = 1,
    dark = 2,
};

pub const DetectMode = enum(i32) {
    controls = 0,
    windows = 1,
    elements = 2,
};

pub const ExitAskMode = enum(i32) {
    never = 0,
    esc_only = 1,
    right_only = 2,
    both = 3,
};

const record_settings = @import("../record/settings.zig");
pub const RecFormat = record_settings.RecFormat;
pub const RecQuality = record_settings.RecQuality;
pub const RECORD_FPS = record_settings.RECORD_FPS;
pub const RECORD_LIMIT_MINUTES = [_]u32{ 0, 30, 60, 120 };
pub const FPS_IDS = record_settings.FPS_IDS;

// Zero leaves the JPEG encoder at its platform default.
pub const JPEG_QUALITIES = [_]u8{ 0, 75, 85, 90, 95, 100 };

const actions = @import("action.zig");
pub const HOTKEY_COUNT = actions.HOTKEY_COUNT;
pub const global_available = actions.global_available;
pub const editor_available = actions.editor_available;
pub const page_available = actions.page_available;
pub const TemporaryKeys = actions.TemporaryKeys;
pub const HotkeySlot = actions.HotkeySlot;
pub const DEFAULT_HOTKEYS = actions.DEFAULT_HOTKEYS;
pub const Hotkey = actions.Hotkey;
pub const EditorAction = actions.EditorAction;
pub const EDITOR_NAMES = actions.EDITOR_NAMES;
pub const EDITOR_COUNT = actions.EDITOR_COUNT;
pub const DEFAULT_EDITOR_KEYS = actions.DEFAULT_EDITOR_KEYS;
pub const editor_key = actions.editor_key;

// Initialize large structs field by field so the binary doesn't carry empty
// path buffers or an entire widget array as static data.
pub noinline fn init_defaults(dst: anytype) void {
    const T = @TypeOf(dst.*);
    inline for (comptime std.meta.fieldNames(T)) |name| {
        @field(dst, name) = @field(T{}, name);
    }
}

// User settings shared across platforms.
pub const Config = struct {
    // General
    language: Language = .system,
    theme: Theme = .auto,
    system_dark: bool = false,
    system_language: Language = .en,
    show_tray_icon: bool = true,
    autostart: bool = false,
    auto_update: bool = false,
    open_capture_on_launch: bool = false,
    mcp_enabled: bool = true,

    // Capture
    quick_save_selection: bool = false,
    also_save_on_copy: bool = false,
    auto_copy_on_double_click: bool = true,
    auto_scroll: bool = false,
    file_name_rule: i32 = 0,
    app_name_prefix: bool = false,
    app_title_mode: i32 = 0,
    exit_ask: ExitAskMode = .esc_only,
    detect_mode: DetectMode = .controls,
    rotate_selection: bool = true,
    remember_tools: bool = true,
    smart_shapes: bool = true,
    shape_tool: u8 = 1,
    brush_tool: u8 = 5,
    stroke_choice: u8 = 0,
    text_style: u8 = editor_tools.TEXT_SHADOW,
    text_outline_color: u32 = 0,
    capture_gdi: bool = false,
    hdr_output: bool = false,
    uniform_arrow: bool = false,
    default_format: types.ImageFormat = .png,
    jpeg_quality: u8 = 0,

    // Pin
    pin_always_on_top: bool = true,
    pin_text_enabled: bool = true,
    pin_border: bool = true,
    pin_shadow: bool = true,
    keep_history: bool = true,
    cache_history_on_disk: bool = true,

    // Record
    rec_follow_save_dir: bool = true,
    rec_format: RecFormat = .mp4,
    rec_hdr: bool = false,
    rec_fps_index: usize = 4,
    rec_quality: RecQuality = .auto,
    rec_kbps: i32 = 8000,
    rec_countdown: i32 = 3,
    rec_limit_index: usize = 0,
    rec_border: bool = true,
    rec_cursor: bool = true,
    rec_click_fx: bool = false,
    rec_toolbar: bool = true,
    rec_include_toolbar: bool = false,
    rec_audio: i32 = 0,

    // Color Picker
    picker_hex_default: bool = true,
    picker_live: bool = false,

    // Translation endpoint, model and platform-protected credential.
    translate_target: u8 = 0,
    translate_provider: TranslateProvider = .google,
    providers: if (features.ocr) ProviderSettings else struct {} = .{},
    ai_url: [if (features.ocr) 192 else 0]u8 = @splat(0),
    ai_url_len: usize = 0,
    ai_model: [if (features.ocr) 64 else 0]u8 = @splat(0),
    ai_model_len: usize = 0,
    ai_key: [if (features.ocr) 1152 else 0]u8 = @splat(0),
    ai_key_len: usize = 0,

    // OCR
    ocr_engine: u8 = 0,
    umi_ocr_address: UmiAddress = .{},
    ocr_live: bool = false,
    ocr_language: u8 = 0,
    ocr_accurate: bool = true,
    ocr_enabled: bool = features.ocr,
    translate_enabled: bool = features.ocr,
    ocr_preserve_table: bool = true,

    // Hotkeys & Exclusions
    hotkey_priority: bool = true,
    yield_hotkey_fullscreen: bool = false,
    block_apps: [1024]u8 = @splat(0),

    // Fixed-capacity UTF-8 buffers for paths and custom hotkeys
    pictures: [1024]u8 = @splat(0),
    last_dir: [1024]u8 = @splat(0),
    save_dir: [1024]u8 = @splat(0),
    save_dir_len: usize = 0,
    rec_dir: [if (features.record) 1024 else 0]u8 = @splat(0),
    rec_dir_len: usize = 0,
    hotkeys: [HOTKEY_COUNT][32]u8 = init_default_hotkeys(),
    hotkey_lens: [HOTKEY_COUNT]usize = init_default_hotkey_lens(),
    editor_keys: [EDITOR_COUNT]Hotkey = DEFAULT_EDITOR_KEYS,
    palette: [types.PALETTE_SIZE]u32 = editor_tools.DEFAULT_PALETTE,

    pub fn editor_binding(self: *const Config, event: *const types.KeyEvent) EditorAction {
        return actions.editor_binding(&self.editor_keys, event);
    }

    pub fn editor_label(self: *const Config, action: EditorAction, buf: *[32]u8) []const u8 {
        if (action == .none or !editor_available(@backingInt(action) - 1)) return "";
        var hk = self.editor_keys[@backingInt(action) - 1];
        if (hk.key == 0) return "";
        if (@import("builtin").os.tag == .macos and hk.modifiers & types.MOD_CTRL != 0)
            hk.modifiers = (hk.modifiers & ~types.MOD_CTRL) | types.MOD_SUPER;
        return hk.label(buf) orelse "";
    }

    pub fn is_dark(self: *const Config) bool {
        return self.theme == .dark or (self.theme == .auto and self.system_dark);
    }

    pub fn active_language(self: *const Config) Language {
        return if (self.language == .system) self.system_language else self.language;
    }

    fn init_default_hotkeys() [HOTKEY_COUNT][32]u8 {
        var out: [HOTKEY_COUNT][32]u8 = @splat(@splat(0));
        for (0..HOTKEY_COUNT) |i| {
            const s = DEFAULT_HOTKEYS[i];
            @memcpy(out[i][0..s.len], s);
        }
        return out;
    }

    fn init_default_hotkey_lens() [HOTKEY_COUNT]usize {
        var out: [HOTKEY_COUNT]usize = @splat(0);
        for (0..HOTKEY_COUNT) |i| {
            out[i] = DEFAULT_HOTKEYS[i].len;
        }
        return out;
    }

    // A process override must never leak into the INI. The preferences
    // view and the editor see the same shortcut as the host registration.
    pub fn effective_key(self: *const Config, overrides: ?*const TemporaryKeys, idx: usize) []const u8 {
        if (!global_available(idx)) return "None";
        if (overrides) |keys| {
            if (idx < keys.len and keys[idx][0] != 0) return std.mem.sliceTo(&keys[idx], 0);
        }
        return self.hotkey_slice(idx);
    }

    // Return the saved shortcut even if a temporary binding is active.
    pub fn hotkey_slice(self: *const Config, idx: usize) []const u8 {
        if (idx >= HOTKEY_COUNT) return "None";
        const n = @min(self.hotkey_lens[idx], self.hotkeys[idx].len);
        return if (n > 0) self.hotkeys[idx][0..n] else "None";
    }

    // Set a hotkey string into slot idx.
    pub fn set_hotkey(self: *Config, idx: usize, text: []const u8) void {
        if (idx >= HOTKEY_COUNT) return;
        if (HotkeySlot.required(idx) and (Hotkey.parse(text) orelse return).key == 0) return;
        const n = @min(text.len, self.hotkeys[idx].len - 1);
        @memset(&self.hotkeys[idx], 0);
        @memcpy(self.hotkeys[idx][0..n], text[0..n]);
        self.hotkey_lens[idx] = n;
    }

    // Restore settings for one page index back to original sniplite defaults.
    pub fn restore_page_defaults(self: *Config, page_index: u32) void {
        const def = Config{};
        switch (page_index) {
            0 => {
                self.language = def.language;
                self.theme = def.theme;
                self.show_tray_icon = def.show_tray_icon;
                self.autostart = def.autostart;
                self.mcp_enabled = def.mcp_enabled;
                self.open_capture_on_launch = def.open_capture_on_launch;
            },
            1 => {
                _ = self.set_dir(false, "");
                self.quick_save_selection = def.quick_save_selection;
                self.also_save_on_copy = def.also_save_on_copy;
                self.auto_copy_on_double_click = def.auto_copy_on_double_click;
                self.auto_scroll = def.auto_scroll;
                self.file_name_rule = def.file_name_rule;
                self.app_name_prefix = def.app_name_prefix;
                self.app_title_mode = def.app_title_mode;
                self.exit_ask = def.exit_ask;
                self.detect_mode = def.detect_mode;
                self.rotate_selection = def.rotate_selection;
                self.remember_tools = def.remember_tools;
                self.smart_shapes = def.smart_shapes;
                self.shape_tool = def.shape_tool;
                self.brush_tool = def.brush_tool;
                self.stroke_choice = def.stroke_choice;
                self.text_style = def.text_style;
                self.text_outline_color = def.text_outline_color;
                self.palette = def.palette;
                self.capture_gdi = def.capture_gdi;
                self.hdr_output = def.hdr_output;
                self.default_format = def.default_format;
                self.jpeg_quality = def.jpeg_quality;
                self.uniform_arrow = def.uniform_arrow;
            },
            2 => {
                self.pin_always_on_top = def.pin_always_on_top;
                self.pin_text_enabled = def.pin_text_enabled;
                self.pin_border = def.pin_border;
                self.pin_shadow = def.pin_shadow;
                self.keep_history = def.keep_history;
            },
            3 => if (features.record) {
                self.rec_follow_save_dir = def.rec_follow_save_dir;
                _ = self.set_dir(true, "");
                self.rec_format = def.rec_format;
                self.rec_hdr = def.rec_hdr;
                self.rec_fps_index = def.rec_fps_index;
                self.rec_quality = def.rec_quality;
                self.rec_kbps = def.rec_kbps;
                self.rec_countdown = def.rec_countdown;
                self.rec_limit_index = def.rec_limit_index;
                self.rec_border = def.rec_border;
                self.rec_cursor = def.rec_cursor;
                self.rec_click_fx = def.rec_click_fx;
                self.rec_toolbar = def.rec_toolbar;
                self.rec_include_toolbar = def.rec_include_toolbar;
                self.rec_audio = def.rec_audio;
            },
            4 => {
                self.picker_hex_default = def.picker_hex_default;
                self.picker_live = def.picker_live;
            },
            5 => if (features.ocr) {
                self.ocr_engine = def.ocr_engine;
                self.ocr_language = def.ocr_language;
                self.ocr_accurate = def.ocr_accurate;
                self.ocr_enabled = def.ocr_enabled;
                self.ocr_preserve_table = def.ocr_preserve_table;
                self.ocr_live = def.ocr_live;
            },
            6 => {
                self.hotkey_priority = def.hotkey_priority;
                self.yield_hotkey_fullscreen = def.yield_hotkey_fullscreen;
                self.block_apps[0] = 0;
                self.hotkeys = def.hotkeys;
                self.hotkey_lens = def.hotkey_lens;
                self.editor_keys = def.editor_keys;
            },
            8 => self.auto_update = def.auto_update,
            else => {},
        }
    }

    pub fn ai_url_slice(self: *const Config) []const u8 {
        return self.ai_url[0..self.ai_url_len];
    }

    pub fn ai_model_slice(self: *const Config) []const u8 {
        return self.ai_model[0..self.ai_model_len];
    }

    pub fn ai_key_slice(self: *const Config) []const u8 {
        return self.ai_key[0..self.ai_key_len];
    }

    fn translation_host(url: []const u8) enum { invalid, local, remote } {
        for (url) |c| if (c <= ' ' or c == 127 or c == '\\') return .invalid;
        const uri = std.Uri.parse(url) catch return .invalid;
        if (uri.user != null or uri.password != null or uri.fragment != null or uri.port == 0) return .invalid;
        const host = (uri.host orelse return .invalid).percent_encoded;
        if (host.len == 0 or std.mem.indexOfScalar(u8, host, '%') != null) return .invalid;
        const https = std.ascii.eqlIgnoreCase(uri.scheme, "https");
        if (!https and !std.ascii.eqlIgnoreCase(uri.scheme, "http")) return .invalid;
        if (std.ascii.eqlIgnoreCase(host, "localhost") or std.mem.eql(u8, host, "127.0.0.1") or
            std.mem.eql(u8, host, "[::1]")) return .local;
        return if (https) .remote else .invalid;
    }

    pub fn provider_value(self: *const Config, field: ProviderField) []const u8 {
        if (!features.ocr) return "";
        switch (field) {
            inline else => |f| return std.mem.sliceTo(&@field(self.providers, @tagName(f)), 0),
        }
    }

    pub fn set_provider_value(self: *Config, field: ProviderField, text: []const u8) bool {
        if (!features.ocr) return false;
        const dest: []u8 = switch (field) {
            inline else => |f| &@field(self.providers, @tagName(f)),
        };
        if (!valid_ai_text(text, dest.len)) return false;
        if (field == .bing_region) {
            for (text) |c| if (!std.ascii.isAlphanumeric(c) and c != '-') return false;
        }
        @memcpy(dest[0..text.len], text);
        @memset(dest[text.len..], 0);
        return true;
    }

    pub fn active_url(self: *const Config) []const u8 {
        return if (self.translate_provider == .custom) self.ai_url_slice() else self.translate_provider.endpoint();
    }

    pub fn active_model(self: *const Config) []const u8 {
        if (self.translate_provider == .custom) return self.ai_model_slice();
        const text = self.provider_value(self.translate_provider.modelField() orelse return "");
        if (text.len != 0) return text;
        return switch (self.translate_provider) {
            .deepseek => "deepseek-flash",
            .siliconflow => "Qwen/Qwen2.5-7B-Instruct",
            else => "",
        };
    }

    pub fn active_key(self: *const Config) []const u8 {
        if (self.translate_provider == .custom) return self.ai_key_slice();
        return self.provider_value(self.translate_provider.keyField() orelse return "");
    }

    pub fn save_provider(self: *Config, url: []const u8, model: []const u8, sealed_key: ?[]const u8) bool {
        const provider = self.translate_provider;
        if (provider == .custom) return self.set_translation(url, model, sealed_key);
        if (!std.mem.eql(u8, url, self.active_url())) return false;
        const field = provider.keyField() orelse return false;
        if (sealed_key) |key| if (!valid_ai_text(key, self.ai_key.len)) return false;
        if (provider.modelField()) |m| {
            if (!self.set_provider_value(m, std.mem.trim(u8, model, " \t"))) return false;
        }
        if (sealed_key) |key| return self.set_provider_value(field, key);
        return true;
    }

    pub fn ai_configured(self: *const Config) bool {
        if (!features.ocr) return false;
        switch (self.translate_provider) {
            .google, .bing, .memory => return true,
            .deepl, .deepseek, .siliconflow => return self.active_key().len != 0,
            .custom => if (self.ai_model_len == 0) return false,
        }
        return switch (translation_host(self.ai_url_slice())) {
            .invalid => false,
            .local => true,
            .remote => self.ai_key_len != 0,
        };
    }

    // An omitted key is reusable only for the same endpoint, while an empty key clears it.
    pub fn set_translation(self: *Config, address: []const u8, model: []const u8, sealed_key: ?[]const u8) bool {
        if (!features.ocr) return false;
        const url = std.mem.trim(u8, address, " \t");
        const name = std.mem.trim(u8, model, " \t");
        if (url.len == 0 and name.len == 0) {
            self.translate_provider = .custom;
            return self.set_ai(.url, "") and self.set_ai(.model, "") and self.set_ai(.key, "");
        }
        if (name.len == 0 or !valid_ai_text(url, self.ai_url.len) or !valid_ai_text(name, self.ai_model.len) or
            translation_host(url) == .invalid) return false;
        if (sealed_key) |key| if (!valid_ai_text(key, self.ai_key.len)) return false;
        self.translate_provider = .custom;
        const changed = !std.mem.eql(u8, url, self.ai_url_slice());
        if (!self.set_ai(.url, url) or !self.set_ai(.model, name)) return false;
        if (sealed_key) |key| return self.set_ai(.key, key);
        return !changed or self.set_ai(.key, "");
    }

    fn valid_ai_text(text: []const u8, cap: usize) bool {
        return text.len < cap and std.unicode.utf8ValidateSlice(text) and std.mem.indexOfAny(u8, text, "\x00\r\n") == null;
    }

    // INI entries can occur in any order. Check the tuple before dispatch.
    pub fn set_ai(self: *Config, field: enum { url, model, key }, value: []const u8) bool {
        const text = std.mem.trim(u8, value, " \t\r\n");
        if (!features.ocr) return false;
        const dest = switch (field) {
            .url => &self.ai_url,
            .model => &self.ai_model,
            .key => &self.ai_key,
        };
        const len_ptr = switch (field) {
            .url => &self.ai_url_len,
            .model => &self.ai_model_len,
            .key => &self.ai_key_len,
        };
        if (!valid_ai_text(text, dest.len)) return false;
        @memset(dest, 0);
        @memcpy(dest[0..text.len], text);
        len_ptr.* = text.len;
        return true;
    }

    // Reject overlong UTF-8 paths instead of storing a partial folder name.
    pub fn set_text(buf: *[1024]u8, path: []const u8) bool {
        if (path.len >= buf.len or !std.unicode.utf8ValidateSlice(path) or std.mem.indexOfAny(u8, path, "\x00\r\n") != null) return false;
        @memcpy(buf[0..path.len], path);
        buf[path.len] = 0;
        return true;
    }

    pub fn set_dir(self: *Config, recording: bool, path: []const u8) bool {
        if (recording) {
            if (!features.record or !set_text(&self.rec_dir, path)) return false;
            self.rec_dir_len = path.len;
        } else {
            if (!set_text(&self.save_dir, path)) return false;
            self.save_dir_len = path.len;
        }
        return true;
    }

    pub fn output_dir(self: *const Config, recording: bool) [:0]const u8 {
        if (features.record and recording and !self.rec_follow_save_dir and self.rec_dir_len != 0) return self.rec_dir[0..self.rec_dir_len :0];
        if (self.save_dir_len != 0) return self.save_dir[0..self.save_dir_len :0];
        return self.pictures[0..std.mem.sliceTo(&self.pictures, 0).len :0];
    }

    // Match the seven timestamp formats shown in the capture settings.
    pub fn file_stem(self: *const Config, date: *const [6]u16, buf: []u8) ![]const u8 {
        const rule = self.file_name_rule;
        const prefix = if (rule < 2) "sniplite_" else if (rule < 4) "Screenshot_" else "";
        const dash = if (rule & 1 == 0 and rule < 6) "-" else "";
        var out: LabelBuffer = .{ .buf = buf };
        try out.add(prefix);
        try out.decimal(date[0], 4);
        for (date[1..], 1..) |part, i| {
            const sep = if (i == 3) (if (rule == 6) "" else "_") else dash;
            try out.add(sep);
            try out.decimal(part, 2);
        }
        return buf[0..out.len];
    }

    // Only these settings can change in the overlay. Keep paths and hotkeys
    // out of the snapshot taken after each successful preference change.
    pub const Tools = struct {
        palette: [types.PALETTE_SIZE]u32,
        picker_hex_default: bool,
        uniform_arrow: bool,
        smart_shapes: bool,
        shape_tool: u8,
        brush_tool: u8,
        stroke_choice: u8,
        text_style: u8,
        text_outline_color: u32,
    };

    pub fn tools(self: *const Config) Tools {
        var result: Tools = undefined;
        inline for (comptime std.meta.fieldNames(Tools)) |name| {
            @field(result, name) = @field(self, name);
        }
        result.uniform_arrow = self.arrow_uniform();
        return result;
    }

    pub fn arrow_uniform(self: *const Config) bool {
        return if (self.stroke_choice >= 3) self.stroke_choice >= 6 else self.uniform_arrow;
    }

    // Only cache the last-used variants when the user opts in.
    pub fn tool_settings_changed(self: *const Config, saved: *const Tools) bool {
        return self.picker_hex_default != saved.picker_hex_default or self.arrow_uniform() != saved.uniform_arrow or
            self.smart_shapes != saved.smart_shapes or self.text_outline_color != saved.text_outline_color or
            !std.mem.eql(u32, &self.palette, &saved.palette) or
            (self.remember_tools and (self.shape_tool != saved.shape_tool or
                self.brush_tool != saved.brush_tool or self.stroke_choice != saved.stroke_choice or self.text_style != saved.text_style));
    }

    // GIF stores hundredths of a second, so use the nearest supported rate.
    pub fn frame_rate_index(self: *const Config) usize {
        return self.rec_format.rate_index(self.rec_fps_index);
    }
};
