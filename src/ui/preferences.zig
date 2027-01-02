//
// preferences.zig
//
// Unified 10-page declarative preferences schema (including embedded macOS
// permissions page) materialized inside a single Preferences window on each OS.
//

const types = @import("../platform/platform.zig");
const config = @import("../core/config.zig");
const i18n = @import("../core/i18n.zig");

pub const PREF_ID_AUTO_COPY: u32 = 101;
pub const PREF_ID_ALSO_SAVE: u32 = 102;
pub const PREF_ID_PIN_TOP: u32 = 103;
pub const PREF_ID_YIELD_FULLSCREEN: u32 = 104;
pub const PREF_ID_LOW_MEMORY: u32 = 105;
pub const PREF_ID_OCR_ENABLED: u32 = 106;
pub const PREF_ID_UNIFORM_ARROW: u32 = 107;
pub const PREF_ID_LANGUAGE: u32 = 109;
pub const PREF_ID_THEME: u32 = 110;
pub const PREF_ID_PICKER_HEX: u32 = 111;
pub const PREF_ID_PIN_TEXT: u32 = 112;
pub const PREF_ID_IMAGE_FORMAT: u32 = 113;
pub const PREF_ID_AUTO_UPDATE: u32 = 114;
pub const PREF_ID_PIN_BORDER: u32 = 115;
pub const PREF_ID_PIN_SHADOW: u32 = 116;
pub const PREF_ID_HOTKEY_PRIORITY: u32 = 117;
pub const PREF_ID_TRANSLATE_ENABLED: u32 = 118;
pub const PREF_ID_PIN_DOUBLE_CLICK_COPY: u32 = 119;

pub const PAGE_GENERAL: u32 = 0;
pub const PAGE_CAPTURE: u32 = 1;
pub const PAGE_PIN: u32 = 2;
pub const PAGE_RECORD: u32 = 3;
pub const PAGE_PICKER: u32 = 4;
pub const PAGE_OCR: u32 = 5;
pub const PAGE_HOTKEYS: u32 = 6;
pub const PAGE_PERMISSIONS: u32 = 7;
pub const PAGE_UPDATE: u32 = 8;
pub const PAGE_ABOUT: u32 = 9;
pub const PAGE_TRANSLATE: u32 = 10;

// Mutable snapshot buffer backing the C ABI PrefSchema pointer.
pub const SchemaBuilder = struct {
    page_titles: [11][*:0]const u8 = undefined,
    items: [24]types.PrefItem = undefined,

    // Populate the unified declarative schema from live runtime config.
    pub fn build(self: *SchemaBuilder, cfg: *const config.Config) types.PrefSchema {
        const lang = cfg.active_language();
        const schema = @import("labels").schema;
        const col = i18n.column_index(lang);
        self.page_titles = .{
            i18n.text(lang, .page_general),
            i18n.text(lang, .page_capture),
            i18n.text(lang, .page_pin),
            i18n.text(lang, .page_record),
            i18n.text(lang, .page_picker),
            i18n.text(lang, .page_ocr),
            i18n.text(lang, .page_hotkeys),
            i18n.text(lang, .page_permissions),
            i18n.text(lang, .page_update),
            i18n.text(lang, .page_about),
            i18n.text(lang, .translate_service),
        };

        self.items = .{
            // Page 0: General
            .{
                .item_id = PREF_ID_LANGUAGE,
                .page_index = PAGE_GENERAL,
                .kind = .choice,
                .platform_mask = types.PLAT_ALL,
                .label_utf8 = schema.pref_language[col],
                .int_value = @backingInt(cfg.language),
                .text_value = i18n.text(lang, .language_choices),
            },
            .{
                .item_id = PREF_ID_THEME,
                .page_index = PAGE_GENERAL,
                .kind = .choice,
                .platform_mask = types.PLAT_ALL,
                .label_utf8 = i18n.text(lang, .theme),
                .int_value = @backingInt(cfg.theme),
                .text_value = schema.theme_choices[col],
            },
            .{
                .item_id = PREF_ID_LOW_MEMORY,
                .page_index = PAGE_CAPTURE,
                .kind = .toggle,
                .platform_mask = types.PLAT_WINDOWS,
                .label_utf8 = schema.pref_low_memory[col],
                .bool_value = cfg.capture_gdi,
            },
            // Page 1: Capture
            .{
                .item_id = PREF_ID_AUTO_COPY,
                .page_index = PAGE_CAPTURE,
                .kind = .toggle,
                .platform_mask = types.PLAT_ALL,
                .label_utf8 = schema.pref_auto_copy[col],
                .bool_value = cfg.auto_copy_on_double_click,
            },
            .{
                .item_id = PREF_ID_ALSO_SAVE,
                .page_index = PAGE_CAPTURE,
                .kind = .toggle,
                .platform_mask = types.PLAT_ALL,
                .label_utf8 = schema.pref_also_save[col],
                .bool_value = cfg.also_save_on_copy,
            },
            .{
                .item_id = PREF_ID_IMAGE_FORMAT,
                .page_index = PAGE_CAPTURE,
                .kind = .choice,
                .platform_mask = types.PLAT_ALL,
                .label_utf8 = i18n.text(lang, .pref_image_format),
                .int_value = @backingInt(cfg.default_format),
                .text_value = "PNG|JPG",
            },
            .{
                .item_id = PREF_ID_UNIFORM_ARROW,
                .page_index = PAGE_CAPTURE,
                .kind = .toggle,
                .platform_mask = types.PLAT_ALL,
                .label_utf8 = schema.pref_uniform_arrow[col],
                .bool_value = cfg.uniform_arrow,
            },
            // Page 2: Pin
            .{
                .item_id = PREF_ID_PIN_TOP,
                .page_index = PAGE_PIN,
                .kind = .toggle,
                .platform_mask = types.PLAT_ALL,
                .label_utf8 = schema.pref_pin_top[col],
                .bool_value = cfg.pin_always_on_top,
            },
            .{
                .item_id = PREF_ID_PIN_TEXT,
                .page_index = PAGE_PIN,
                .kind = .toggle,
                .platform_mask = types.PLAT_ALL,
                .label_utf8 = schema.pref_pin_text[col],
                .bool_value = cfg.pin_text_enabled,
            },
            .{
                .item_id = PREF_ID_PIN_BORDER,
                .page_index = PAGE_PIN,
                .kind = .toggle,
                .platform_mask = types.PLAT_ALL,
                .label_utf8 = i18n.text(lang, .pin_border),
                .bool_value = cfg.pin_border,
            },
            .{
                .item_id = PREF_ID_PIN_SHADOW,
                .page_index = PAGE_PIN,
                .kind = .toggle,
                .platform_mask = types.PLAT_ALL,
                .label_utf8 = i18n.text(lang, .pin_shadow),
                .bool_value = cfg.pin_shadow,
            },
            .{
                .item_id = PREF_ID_PIN_DOUBLE_CLICK_COPY,
                .page_index = PAGE_PIN,
                .kind = .toggle,
                .platform_mask = types.PLAT_ALL,
                .label_utf8 = i18n.text(lang, .pin_double_click_copy),
                .bool_value = cfg.pin_double_click_copy,
            },
            // Page 3: Record
            .{
                .item_id = 301,
                .page_index = PAGE_RECORD,
                .kind = .section,
                .platform_mask = types.PLAT_ALL,
                .label_utf8 = schema.pref_record_hint[col],
            },
            // Page 4: Color Picker
            .{
                .item_id = PREF_ID_PICKER_HEX,
                .page_index = PAGE_PICKER,
                .kind = .toggle,
                .platform_mask = types.PLAT_ALL,
                .label_utf8 = schema.pref_picker_hex[col],
                .bool_value = cfg.picker_hex_default,
            },
            // Page 5: OCR
            .{
                .item_id = PREF_ID_OCR_ENABLED,
                .page_index = PAGE_OCR,
                .kind = .toggle,
                .platform_mask = types.PLAT_ALL,
                .label_utf8 = i18n.text(lang, .pref_ocr_enabled),
                .bool_value = cfg.ocr_enabled,
            },
            .{
                .item_id = PREF_ID_TRANSLATE_ENABLED,
                .page_index = PAGE_TRANSLATE,
                .kind = .toggle,
                .platform_mask = types.PLAT_ALL,
                .label_utf8 = i18n.text(lang, .pref_translate_enabled),
                .bool_value = cfg.translate_enabled,
            },
            // Page 6: Hotkeys
            .{
                .item_id = PREF_ID_HOTKEY_PRIORITY,
                .page_index = PAGE_HOTKEYS,
                .kind = .toggle,
                .platform_mask = types.PLAT_ALL,
                .label_utf8 = i18n.text(lang, .hotkey_priority),
                .bool_value = cfg.hotkey_priority,
            },
            .{
                .item_id = PREF_ID_YIELD_FULLSCREEN,
                .page_index = PAGE_HOTKEYS,
                .kind = .toggle,
                .platform_mask = types.PLAT_WINDOWS,
                .label_utf8 = schema.pref_yield_fullscreen[col],
                .bool_value = cfg.yield_hotkey_fullscreen,
            },
            .{
                .item_id = 201,
                .page_index = PAGE_HOTKEYS,
                .kind = .hotkey,
                .platform_mask = types.PLAT_ALL,
                .label_utf8 = schema.pref_hotkey_capture[col],
                .text_value = @ptrCast(&cfg.hotkeys[0]),
            },
            .{
                .item_id = 202,
                .page_index = PAGE_HOTKEYS,
                .kind = .hotkey,
                .platform_mask = types.PLAT_ALL,
                .label_utf8 = schema.pref_hotkey_pin[col],
                .text_value = @ptrCast(&cfg.hotkeys[3]),
            },
            .{
                .item_id = 203,
                .page_index = PAGE_HOTKEYS,
                .kind = .hotkey,
                .platform_mask = types.PLAT_ALL,
                .label_utf8 = schema.pref_hotkey_ocr[col],
                .text_value = @ptrCast(&cfg.hotkeys[7]),
            },
            // Page 8: Update
            .{
                .item_id = 701,
                .page_index = PAGE_UPDATE,
                .kind = .action,
                .platform_mask = types.PLAT_ALL,
                .label_utf8 = schema.pref_update_check[col],
            },
            .{
                .item_id = PREF_ID_AUTO_UPDATE,
                .page_index = PAGE_UPDATE,
                .kind = .toggle,
                .platform_mask = types.PLAT_ALL,
                .label_utf8 = i18n.text(lang, .pref_auto_update),
                .bool_value = cfg.auto_update,
            },
            // Page 9: About
            .{
                .item_id = 801,
                .page_index = PAGE_ABOUT,
                .kind = .section,
                .platform_mask = types.PLAT_ALL,
                .label_utf8 = config.product,
            },
        };

        var count: usize = 0;
        for (self.items) |item| {
            if (!config.page_available(item.page_index) or (!@import("features").ocr and item.item_id == 203)) continue;
            self.items[count] = item;
            count += 1;
        }
        for (&self.page_titles, 0..) |*title, page| {
            if (!config.page_available(page)) title.* = "";
        }
        return .{
            .page_count = self.page_titles.len,
            .page_titles_utf8 = &self.page_titles,
            .item_count = @intCast(count),
            .items = &self.items,
        };
    }
};

// Apply a preference toggle or choice mutation back to the live configuration.
pub fn apply_change(cfg: *config.Config, item_id: u32, bool_value: bool, int_value: i32) void {
    switch (item_id) {
        PREF_ID_AUTO_COPY => cfg.auto_copy_on_double_click = bool_value,
        PREF_ID_AUTO_UPDATE => cfg.auto_update = @import("features").update and bool_value,
        PREF_ID_ALSO_SAVE => cfg.also_save_on_copy = bool_value,
        PREF_ID_IMAGE_FORMAT => cfg.default_format = if (int_value == 1) .jpeg else .png,
        PREF_ID_PIN_TOP => cfg.pin_always_on_top = bool_value,
        PREF_ID_PIN_TEXT => cfg.pin_text_enabled = bool_value,
        PREF_ID_PIN_BORDER => cfg.pin_border = bool_value,
        PREF_ID_PIN_SHADOW => cfg.pin_shadow = bool_value,
        PREF_ID_PIN_DOUBLE_CLICK_COPY => cfg.pin_double_click_copy = bool_value,
        PREF_ID_HOTKEY_PRIORITY => cfg.hotkey_priority = bool_value,
        PREF_ID_YIELD_FULLSCREEN => cfg.yield_hotkey_fullscreen = bool_value,
        PREF_ID_LOW_MEMORY => cfg.capture_gdi = bool_value,
        PREF_ID_OCR_ENABLED => cfg.ocr_enabled = @import("features").ocr and bool_value,
        PREF_ID_TRANSLATE_ENABLED => cfg.translate_enabled = @import("features").ocr and bool_value,
        PREF_ID_UNIFORM_ARROW => cfg.uniform_arrow = bool_value,
        PREF_ID_PICKER_HEX => cfg.picker_hex_default = bool_value,
        PREF_ID_LANGUAGE => {
            cfg.language = i18n.language(int_value);
        },
        PREF_ID_THEME => {
            cfg.theme = switch (int_value) {
                1 => .light,
                2 => .dark,
                else => .auto,
            };
        },
        else => {},
    }
}
