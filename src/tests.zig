const std = @import("std");
const cpu = @import("graphics/cpu.zig");
const table = @import("capture/ocr_table.zig");
const update = @import("core/update.zig");
const config = @import("core/config.zig");
const types = @import("platform/platform.zig");
const prefs = @import("ui/views/preferences.zig");
const i18n = @import("core/i18n.zig");

test "native SIMD matches scalar pixels including short tails" {
    var source: [73]u32 = undefined;
    var coverage: [73]u8 = undefined;
    for (&source, &coverage, 0..) |*pixel, *mask, i| {
        pixel.* = @truncate(i *% 0x391713af);
        mask.* = @truncate(i *% 43);
    }
    const kernels = cpu.kernels();
    for (0..source.len + 1) |n| {
        var reference: [73]u32 = undefined;
        var native: [73]u32 = undefined;
        cpu.snip_scalar_dim_row(&reference, &source, n);
        kernels.dim_row(&native, &source, n);
        try std.testing.expectEqualSlices(u32, reference[0..n], native[0..n]);
        try std.testing.expectEqual(cpu.snip_scalar_row_hash_strip(&source, n), kernels.row_hash_strip(&source, n));
        for ([_]u32{ 0, 1, 128, 255 }) |alpha| {
            reference = source;
            native = source;
            cpu.snip_scalar_blend_mask_span(&reference, &coverage, n, 0x4567ab, alpha);
            kernels.blend_mask_span(&native, &coverage, n, 0x4567ab, alpha);
            try std.testing.expectEqualSlices(u32, reference[0..n], native[0..n]);
        }
        var reference_packed: [219]u8 = undefined;
        var native_packed: [219]u8 = undefined;
        cpu.snip_scalar_bgra_to_rgb24(&reference_packed, &source, n);
        kernels.bgra_to_rgb24(&native_packed, &source, n);
        try std.testing.expectEqualSlices(u8, reference_packed[0 .. n * 3], native_packed[0 .. n * 3]);
    }
}

test "OCR restores table columns and reading order" {
    const lines = [_]table.OcrLine{
        .{ .rect = .{ .left = 200, .top = 50, .right = 280, .bottom = 70 }, .text = "42" },
        .{ .rect = .{ .left = 10, .top = 10, .right = 90, .bottom = 30 }, .text = "Name" },
        .{ .rect = .{ .left = 200, .top = 10, .right = 280, .bottom = 30 }, .text = "Value" },
        .{ .rect = .{ .left = 10, .top = 50, .right = 90, .bottom = 70 }, .text = "Apple" },
    };
    const text = try table.format_ocr_output(std.testing.allocator, &lines);
    defer std.testing.allocator.free(text);
    try std.testing.expectEqualStrings("Name\tValue\nApple\t42", text);
    const markdown = try table.format_markdown_from_tsv(std.testing.allocator, text);
    defer std.testing.allocator.free(markdown);
    try std.testing.expectEqualStrings("| Name | Value |\n| --- | --- |\n| Apple | 42 |", markdown);
    const empty = try table.format_ocr_output(std.testing.allocator, &.{});
    defer std.testing.allocator.free(empty);
    try std.testing.expectEqual(@as(usize, 0), empty.len);
}

test "updates accept only this platform's repository and stable tags" {
    var tag: [24]u8 = undefined;
    const base = "https://github.com/" ++ update.repository ++ "/releases/tag/";
    try std.testing.expectEqual(update.Status.available, update.check_release(base ++ "v99.0.0", &tag));
    try std.testing.expectEqualStrings("v99.0.0", std.mem.sliceTo(&tag, 0));
    try std.testing.expectEqual(update.Status.latest, update.check_release(base ++ "v2.0", &tag));
    inline for ([_][]const u8{ "v2.1-beta", "v01.2", "v2.1/extra", "v65536.1", "v2.1.2.3" }) |bad|
        try std.testing.expectEqual(update.Status.invalid, update.check_release(base ++ bad, &tag));
    try std.testing.expectEqual(update.Status.invalid, update.check_release("https://github.com/untrusted/sniplite/releases/tag/v99.0", &tag));
    try std.testing.expectEqual(update.Status.invalid, update.check_release("https://github.com/nkbai/sniplite/releases/tag/v99.0", &tag));
}

test "macOS built-in OCR page does not expose module installation" {
    if (@import("builtin").os.tag != .macos) return;
    var ui = prefs.PrefsUi{ .ocr_state = 4 };
    ui.set_page(5);
    const cfg = config.Config{};
    const platform = std.mem.zeroes(types.Platform);
    ui.layout(&cfg, &platform, 740, 520, 1);
    for (ui.widgets[0..ui.widget_count]) |widget| {
        try std.testing.expect(!std.mem.eql(u8, widget.label, (i18n.Locale{ .language = .en }).tr(.ocr_get)));
        try std.testing.expect(!std.mem.eql(u8, widget.label, (i18n.Locale{ .language = .en }).tr(.ocr_uninstall)));
    }
}

test "region capture skips unrelated screens without skipping display-ID saves" {
    const OverlaySession = @import("capture/session.zig").OverlaySession;
    var cfg = config.Config{};
    const platform = std.mem.zeroes(types.Platform);
    var session = OverlaySession.init(std.testing.allocator, &platform, &cfg);
    const primary = types.Rect{ .right = 1000, .bottom = 800 };
    const secondary = types.Rect{ .left = 1000, .right = 2000, .bottom = 800 };
    try std.testing.expect(!session.skips_display(primary));
    try std.testing.expect(!session.skips_display(secondary));
    session.capture_target = .desktop;
    try std.testing.expect(!session.skips_display(secondary));
    session.capture_target = .{ .region = .{ .left = 10, .top = 10, .right = 500, .bottom = 500 } };
    try std.testing.expect(!session.skips_display(primary));
    try std.testing.expect(session.skips_display(secondary));
    session.capture_target = .{ .region = .{ .left = 900, .right = 1100, .bottom = 100 } };
    try std.testing.expect(!session.skips_display(primary));
    try std.testing.expect(!session.skips_display(secondary));
}
