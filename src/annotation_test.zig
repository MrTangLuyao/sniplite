const std = @import("std");
const types = @import("platform/platform.zig");
const config = @import("core/config.zig");
const Session = @import("capture/session.zig").OverlaySession;
const Tool = @import("editor/tools.zig").ToolKind;
const expect = std.testing.expect;
const equal = std.testing.expectEqual;
const alt = types.MOD_ALT;

test {
    _ = @import("desktop_test.zig");
}

test "a tall pin can always zoom back to its initial fit" {
    const zoom = @import("capture/pin.zig").zoom;
    const fit: f32 = 936.0 / 24000.0;
    try equal(fit, zoom(fit, -1, 24000, fit));
    const larger = zoom(fit, 1, 24000, fit);
    try expect(larger > fit and larger < 0.05);
    try equal(@as(f32, 936), @round(24000 * zoom(larger, -1, 24000, fit)));
    try equal(fit, zoom(0.1, -40, 24000, fit));
    try equal(fit, zoom(-1, 0, 24000, fit));
    try equal(@as(f32, 0.05), zoom(0.05, -1, 800, 1));
    try equal(@as(f32, 0.99), zoom(0.99, 0, 800, 1));
    try equal(@as(f32, 1), zoom(0.95, 1, 800, 1));
    try equal(@as(f32, 0.5), zoom(1, 0, 32000, fit));
}

fn measure(_: ?*anyopaque, _: *const types.Font, _: [*]const u8, len: usize) callconv(.c) types.Size {
    return .{ .width = @intCast(len * 12), .height = 32 };
}

fn editor(cfg: *config.Config, tool: Tool) Session {
    var s = Session.init(std.testing.allocator, &.{ .text_measure = measure }, cfg);
    s.displays.count = 1;
    s.displays.displays[0] = .{ .pixel_width = 1200, .pixel_height = 900 };
    s.phase = .editing;
    s.selection = .{ .left = 20, .top = 20, .right = 1100, .bottom = 800 };
    s.active_tool = tool;
    return s;
}

fn pointer(s: *Session, kind: types.PointerKind, x: i32, y: i32, mods: u32) void {
    s.on_pointer(&.{ .kind = kind, .button = if (kind == .move) .none else .left, .x = x, .y = y, .modifiers = mods });
}

fn drag(s: *Session, x: i32, y: i32, dx: i32, dy: i32, mods: u32) void {
    pointer(s, .down, x, y, mods);
    pointer(s, .move, x + dx, y + dy, mods);
    pointer(s, .up, x + dx, y + dy, mods);
}

test "drag an older line with another tool, undo once, then draw across the same line" {
    var cfg = config.Config{ .smart_shapes = false };
    var s = editor(&cfg, .line);
    defer s.deinit();
    drag(&s, 100, 200, 250, 0, 0);
    drag(&s, 100, 310, 250, 0, 0);
    s.active_tool = .pen;
    try equal(types.Cursor.move, s.cursor_at(0, .{ .x = 200, .y = 200 }));
    drag(&s, 200, 200, 10, 30, 0);
    try equal(2, s.annotations.items.items.len);
    try equal(230, s.annotations.items.items[0].start.y);
    try equal(310, s.annotations.items.items[1].start.y);
    s.trigger_toolbar_button(.action_undo);
    try equal(200, s.annotations.items.items[0].start.y);
    s.trigger_toolbar_button(.action_redo);
    try equal(230, s.annotations.items.items[0].start.y);
    pointer(&s, .move, 200, 230, alt);
    try equal(types.Cursor.cross, s.cursor_at(0, .{ .x = 200, .y = 230 }));
    drag(&s, 200, 230, 0, 140, alt);
    try equal(3, s.annotations.items.items.len);
    try equal(Tool.pen, s.annotations.items.items[2].tool);
    try equal(230, s.annotations.items.items[0].start.y);
}

test "Alt bypasses selected endpoints and shape handles, gestures stay fixed after press" {
    var cfg = config.Config{};
    var s = editor(&cfg, .line);
    defer s.deinit();
    drag(&s, 100, 150, 200, 0, 0);
    drag(&s, 300, 150, 30, 0, 0);
    try equal(330, s.annotations.items.items[0].end.x);
    pointer(&s, .down, 330, 150, alt);
    pointer(&s, .move, 430, 230, 0);
    pointer(&s, .up, 430, 230, 0);
    try equal(2, s.annotations.items.items.len);
    try equal(330, s.annotations.items.items[0].end.x);
    try equal(330, s.annotations.items.items[1].start.x);
    try equal(430, s.annotations.items.items[1].end.x);
    s.active_tool = .rect;
    drag(&s, 500, 300, 180, 160, 0);
    drag(&s, 500, 300, 90, 90, alt);
    try equal(4, s.annotations.items.items.len);
    try equal(500, s.annotations.items.items[2].start.x);
    try equal(500, s.annotations.items.items[3].start.x);
    // The middle handle resizes, the adjacent stroke moves the rectangle.
    pointer(&s, .down, 545, 300, 0);
    try expect(s.resize_anno == .top);
    pointer(&s, .up, 545, 300, 0);
    pointer(&s, .down, 525, 300, 0);
    try expect(s.resize_anno == .none);
    pointer(&s, .move, 555, 310, alt);
    pointer(&s, .up, 555, 310, alt);
    try equal(4, s.annotations.items.items.len);
    try equal(530, s.annotations.items.items[3].start.x);
}

test "text frame moves on all sides at different display scales, corners resize" {
    for ([_]f32{ 1, 1.5, 2 }) |scale| {
        var cfg = config.Config{};
        var s = editor(&cfg, .text);
        defer s.deinit();
        s.displays.displays[0].scale_factor = scale;
        drag(&s, 270, 260, 0, 0, 0);
        s.on_text_input("hello world");
        const a = &s.annotations.items.items[0];
        for (0..4) |side| {
            const box = a.handle_box(scale).?;
            const x = switch (side) {
                0 => box.left,
                1 => box.right,
                else => @divTrunc(box.left + box.right, 2),
            };
            const y = switch (side) {
                2 => box.top,
                3 => box.bottom,
                else => @divTrunc(box.top + box.bottom, 2),
            };
            const old = a.start;
            try equal(types.Cursor.move, s.cursor_at(0, .{ .x = x, .y = y }));
            drag(&s, x, y, 20, 10, 0);
            try equal(old.x + 20, a.start.x);
            try equal(old.y + 10, a.start.y);
            try expect(s.text_caret(0) != null);
        }
        const box = a.handle_box(scale).?;
        pointer(&s, .down, box.left, box.top, 0);
        try expect(s.resize_anno != .none);
        pointer(&s, .up, box.left, box.top, 0);
        // The outer half of a corner grip also belongs to the same text.
        drag(&s, box.left - @as(i32, @intFromFloat(4 * scale)), box.top, 0, 0, alt);
        try equal(1, s.annotations.items.items.len);
        try equal(0, s.text_cursor.offset);
    }
}

test "Alt selects text instead of moving it, switches caret and creates text only on empty space" {
    var cfg = config.Config{};
    var s = editor(&cfg, .text);
    defer s.deinit();
    drag(&s, 200, 200, 0, 0, 0);
    s.on_text_input("abcdefgh");
    const before = s.annotations.items.items[0].start;
    drag(&s, 224, before.y + 16, 24, 0, 0);
    try equal(2, s.text_cursor.anchor);
    try equal(4, s.text_cursor.offset);
    drag(&s, 500, 300, 0, 0, alt);
    s.on_text_input("second");
    const box = s.annotations.items.items[0].handle_box(1).?;
    drag(&s, box.left, box.top, 36, 16, alt);
    try equal(2, s.annotations.items.items.len);
    try equal(0, s.picked_anno.?);
    try equal(before, s.annotations.items.items[0].start);
    try expect(s.text_cursor.offset > s.text_cursor.anchor);
    drag(&s, 236, before.y + 16, 0, 0, alt);
    try equal(3, s.text_cursor.offset);
    s.on_text_input("X");
    try std.testing.expectEqualStrings("abcXdefgh", s.annotations.items.items[0].text_utf8.items);
}

test "all drawing tools grab an existing object by default and bypass it with Alt" {
    for ([_]Tool{ .rect, .ellipse, .star, .line, .arrow, .pen, .marker, .spot, .mosaic, .lens, .number }) |tool| {
        var cfg = config.Config{ .smart_shapes = false };
        var s = editor(&cfg, .line);
        defer s.deinit();
        drag(&s, 160, 220, 300, 0, 0);
        s.picked_anno = null;
        s.active_tool = tool;
        drag(&s, 300, 220, 40, 30, 0);
        try equal(1, s.annotations.items.items.len);
        try equal(250, s.annotations.items.items[0].start.y);
        drag(&s, 320, 250, 110, 100, alt);
        try equal(2, s.annotations.items.items.len);
        try equal(tool, s.annotations.items.items[1].tool);
        try equal(250, s.annotations.items.items[0].start.y);
    }
}

test "startup hint remains accessible next to the checkbox on both preference layouts" {
    var cfg = config.Config{};
    for ([_]bool{ false, true }) |permissions| {
        var ui = @import("ui/views/preferences.zig").PrefsUi{ .include_permissions_page = permissions };
        ui.layout(&cfg, &.{}, 714, 575, 1);
        var found = false;
        for (ui.widgets[0..ui.widget_count], 0..) |w, i| {
            if (w.id != .autostart) continue;
            const hint = ui.widgets[i + 1];
            try expect(hint.kind == .help and hint.hint.len > 0);
            try expect(hint.rect.left >= w.rect.right);
            const saved = cfg.autostart;
            var changed = false;
            _ = ui.on_mouse(&cfg, .down, hint.rect.left + 1, hint.rect.top + 1, 0, 0, &changed);
            try expect(!changed and saved == cfg.autostart);
            found = true;
        }
        try expect(found);
    }
}

fn clock(ctx: ?*anyopaque) callconv(.c) f64 {
    const ms: *const f64 = @ptrCast(@alignCast(ctx.?));
    return ms.*;
}

test "quick brush strokes restart the one second window even on a double click" {
    for ([_]Tool{ .pen, .marker }) |tool| {
        var ms: f64 = 100;
        const host = types.Platform{ .context = &ms, .now_ms = clock };
        var cfg = config.Config{ .auto_copy_on_double_click = true };
        var s = editor(&cfg, tool);
        s.platform = &host;
        defer s.deinit();
        drag(&s, 160, 220, 300, 0, 0);
        ms += 80;
        pointer(&s, .double_click, 160, 220, 0);
        pointer(&s, .move, 160, 300, 0);
        pointer(&s, .up, 160, 300, 0);
        try equal(2, s.annotations.items.items.len);
        ms += 999;
        const p = types.Point{ .x = 300, .y = 220 };
        try equal(if (tool == .pen) types.Cursor.cross else types.Cursor.marker, s.cursor_at(0, p));
        pointer(&s, .down, p.x, p.y, 0);
        ms += 1200;
        pointer(&s, .move, p.x, 400, 0);
        pointer(&s, .up, p.x, 400, 0);
        try equal(3, s.annotations.items.items.len);
        ms += 1000;
        try equal(types.Cursor.move, s.cursor_at(0, p));
        drag(&s, p.x, p.y, 40, 0, 0);
        try equal(3, s.annotations.items.items.len);
        try equal(340, s.annotations.items.items[2].start.x);
        drag(&s, 340, 220, 100, 100, alt);
        try equal(4, s.annotations.items.items.len);
        drag(&s, 200, 220, 0, 30, types.MOD_CTRL);
        try equal(4, s.annotations.items.items.len);
        try equal(250, s.annotations.items.items[0].start.y);
    }
}

const PreviewHost = struct {
    uploads: usize = 0,
    magnifier_uploads: usize = 0,
    drag_uploads: usize = 0,
    drag_box: types.Rect = .{},
    toolbar: bool = false,
    properties: bool = false,
    dim_left: types.Rect = .{},

    fn get(_: ?*anyopaque, _: i32, kind: types.LayerKind) callconv(.c) types.LayerHandle {
        return @intCast(@backingInt(kind));
    }

    fn box(ctx: ?*anyopaque, layer: types.LayerHandle, r: types.Rect, _: u8, visible: bool) callconv(.c) void {
        const self: *PreviewHost = @ptrCast(@alignCast(ctx.?));
        if (layer == @backingInt(types.LayerKind.dim_left)) self.dim_left = if (visible) r else .{};
        if (layer == @backingInt(types.LayerKind.drag)) self.drag_box = if (visible) r else .{};
        if (layer == @backingInt(types.LayerKind.toolbar)) self.toolbar = visible;
        if (layer == @backingInt(types.LayerKind.propbar)) self.properties = visible;
    }

    fn upload(ctx: ?*anyopaque, layer: types.LayerHandle, _: types.Rect, _: [*]const u32, _: i32, _: i32, _: i32) callconv(.c) void {
        const self: *PreviewHost = @ptrCast(@alignCast(ctx.?));
        if (layer == @backingInt(types.LayerKind.canvas)) self.uploads += 1;
        if (layer == @backingInt(types.LayerKind.drag)) self.drag_uploads += 1;
        if (layer == @backingInt(types.LayerKind.magnifier)) self.magnifier_uploads += 1;
    }

    fn platform(self: *PreviewHost) types.Platform {
        return .{ .context = self, .layer_get = get, .layer_set_box = box, .layer_upload_dirty = upload, .text_measure = measure };
    }
};

test "drag the foreground once per texture while keeping older marks in their original order" {
    var cfg = config.Config{};
    var s = editor(&cfg, .arrow);
    defer s.deinit();
    var host = PreviewHost{};
    const platform = host.platform();
    s.platform = &platform;
    s.displays.displays[0].retained_layers = true;
    drag(&s, 120, 130, 180, 0, 0);
    drag(&s, 120, 230, 180, 0, 0);
    pointer(&s, .down, 160, 230, 0);
    try expect(!host.drag_box.is_empty());
    const first = host.drag_box;
    const uploads = host.uploads;
    for (0..40) |i| pointer(&s, .move, 160 + @as(i32, @intCast(i)), 250, 0);
    try equal(uploads, host.uploads);
    try equal(1, host.drag_uploads);
    try equal(first.left + 39, host.drag_box.left);
    try equal(first.top + 20, host.drag_box.top);
    pointer(&s, .up, 199, 250, 0);
    try expect(host.drag_box.is_empty());
    try equal(159, s.annotations.items.items[1].start.x);
    try expect(s.annotations.undo(std.testing.allocator));
    try equal(120, s.annotations.items.items[1].start.x);
    drag(&s, 160, 130, 10, 0, 0);
    try equal(1, host.drag_uploads);
}

fn click_property(s: *Session, action: @import("ui/views/capture_bar.zig").PropActionId) !void {
    const r = s.tb_layout.action_rect(action);
    try expect(!r.is_empty());
    drag(s, r.left + 2, r.top + 2, 0, 0, 0);
}

test "number caption shadow follows its own toolbar setting while the frame is off" {
    const shadow = @import("editor/annotation.zig").TEXT_SHADOW;
    var cfg = config.Config{};
    var s = editor(&cfg, .number);
    defer s.deinit();
    var host = PreviewHost{};
    const platform = host.platform();
    s.platform = &platform;
    drag(&s, 200, 250, 0, 0, 0);
    s.on_text_input("first");
    const marks = &s.annotations.items;
    try equal(1, marks.items.len);
    try expect(marks.items[0].caption_frame);
    try click_property(&s, .text_shadow);
    try expect(marks.items[0].text_style & shadow != 0);
    try click_property(&s, .caption_frame);
    try expect(!marks.items[0].caption_frame and marks.items[0].text_style & shadow != 0);
    try click_property(&s, .text_shadow);
    try expect(marks.items[0].text_style & shadow == 0);
    try expect(s.text_style & shadow != 0 and cfg.text_style & shadow != 0);

    drag(&s, 500, 350, 0, 0, 0);
    s.on_text_input("second");
    try equal(2, marks.items.len);
    try expect(!marks.items[1].caption_frame and marks.items[1].text_style & shadow == 0);
    try click_property(&s, .text_shadow);
    try expect(marks.items[1].text_style & shadow != 0 and marks.items[0].text_style & shadow == 0);
}

test "remember the selected caption font for the next capture" {
    const Fonts = struct {
        fn list(add: *const fn (?*anyopaque, [*:0]const u8) callconv(.c) void, ctx: ?*anyopaque) callconv(.c) void {
            add(ctx, "Test Sans");
        }

        fn changed(add: *const fn (?*anyopaque, [*:0]const u8) callconv(.c) void, ctx: ?*anyopaque) callconv(.c) void {
            add(ctx, "Zulu");
            add(ctx, "TEST SANS");
            add(ctx, "Alpha");
            add(ctx, "test sans");
        }

        fn removed(_: *const fn (?*anyopaque, [*:0]const u8) callconv(.c) void, _: ?*anyopaque) callconv(.c) void {}

        fn capture(_: ?*anyopaque, out: *types.DisplayList) callconv(.c) bool {
            out.count = 1;
            out.displays[0] = .{ .bounds = .{ .right = 1200, .bottom = 900 }, .pixel_width = 1200, .pixel_height = 900 };
            return true;
        }
    };
    var cfg = config.Config{};
    var s = editor(&cfg, .number);
    defer s.deinit();
    var host = PreviewHost{};
    var platform = host.platform();
    platform.list_fonts = Fonts.list;
    platform.capture_begin = Fonts.capture;
    s.platform = &platform;
    drag(&s, 200, 250, 0, 0, 0);
    s.on_text_input("first");
    try click_property(&s, .select_font);
    try equal(2, s.popup.count);
    const row = s.popup.item(1);
    drag(&s, row.left + 2, row.top + 2, 0, 0, 0);
    const marks = &s.annotations.items;
    try expect(marks.items[0].family != null);
    drag(&s, 500, 350, 0, 0, 0);
    try equal(2, marks.items.len);
    try expect(marks.items[1].family == marks.items[0].family);

    const box = s.selection;
    s.cancel();
    platform.list_fonts = Fonts.changed;
    try expect(s.begin_region(box));
    s.active_tool = .number;
    drag(&s, 200, 250, 0, 0, 0);
    try equal(1, marks.items.len);
    try expect(marks.items[0].family != null);
    try std.testing.expectEqualStrings("Test Sans", std.mem.span(marks.items[0].family.?));
    try equal(0, s.families.items.len);
    try click_property(&s, .select_font);
    try equal(4, s.popup.count);
    try equal(2, s.popup.selected);
    const undo_count = s.annotations.undo_ops.items.len;
    s.on_key(&.{ .key = .enter, .is_down = true });
    try equal(undo_count, s.annotations.undo_ops.items.len);

    s.cancel();
    platform.list_fonts = Fonts.removed;
    try expect(s.begin_region(box));
    s.active_tool = .number;
    drag(&s, 200, 250, 0, 0, 0);
    try expect(marks.items[0].family != null);
    try equal(0, s.families.items.len);
    try click_property(&s, .select_font);
    try equal(1, s.popup.count);
    const system = s.popup.item(0);
    drag(&s, system.left + 2, system.top + 2, 0, 0, 0);
    try expect(marks.items[0].family == null and s.family == null);
    s.trigger_toolbar_button(.action_undo);
    try std.testing.expectEqualStrings("TEST SANS", std.mem.span(marks.items[0].family.?));
    s.trigger_toolbar_button(.action_redo);
    try expect(marks.items[0].family == null);
    s.cancel();
    platform.list_fonts = Fonts.list;
    try expect(s.begin_region(box));
    s.active_tool = .number;
    drag(&s, 200, 250, 0, 0, 0);
    try expect(marks.items[0].family == null);
    try click_property(&s, .select_font);
    drag(&s, row.left + 2, row.top + 2, 0, 0, 0);
    try expect(marks.items[0].family != null);

    cfg.remember_tools = false;
    s.cancel();
    try expect(s.begin_region(box));
    s.active_tool = .number;
    drag(&s, 200, 250, 0, 0, 0);
    try expect(marks.items[0].family == null);
}

test "the eyedropper exposes the toolbar area and restores both bars on cancel" {
    var cfg = config.Config{};
    var s = editor(&cfg, .rect);
    defer s.deinit();
    var host = PreviewHost{};
    const platform = host.platform();
    s.platform = &platform;
    s.dirty_layers = true;
    s.dirty_toolbar = true;
    s.flush_layers();
    const r = s.tb_layout.action_rect(.color_sampler);
    try expect(!r.is_empty() and host.toolbar and host.properties);
    drag(&s, r.left + 2, r.top + 2, 0, 0, 0);
    try expect(s.sampling_color and !host.toolbar and !host.properties);
    pointer(&s, .move, r.left, r.top, 0);
    try expect(!s.magnifier_rect.is_empty());
    s.on_key(&.{ .key = .escape, .virtual_key = 27, .is_down = true });
    try expect(!s.sampling_color and host.toolbar and host.properties and s.magnifier_rect.is_empty());
}

const Stitcher = @import("capture/stitcher.zig").Stitcher;

fn page_rows(dst: []u32, width: usize, offset: usize, top: usize, bottom: usize) void {
    for (0..dst.len / width) |i| {
        const row = dst[i * width ..][0..width];
        @memset(row, 0xffffffff);
        if (i < top or i >= dst.len / width - bottom) {
            @memset(row, 0xff123456);
        } else if ((offset + i) % 13 < 6) {
            // Flat cells have identical scanlines that the strip index skips.
            @memset(row[5..24], 0xff000000 | @as(u32, @intCast((offset + i) / 13)));
        }
    }
}

test "small viewport with a fixed upper half and footer scrolls both ways" {
    const w = 80;
    const h = 196;
    var st = try Stitcher.init(std.testing.allocator, w, h);
    defer st.deinit();
    var frame: [w * h]u32 = undefined;
    for ([_]usize{ 15, 43, 67, 43, 15, 0 }) |pos| {
        page_rows(&frame, w, pos, 98, 12);
        try expect(st.feed_frame(&frame, w));
        try expect(!st.feed_frame(&frame, w));
    }
    var expected: [w * (h + 67)]u32 = undefined;
    page_rows(&expected, w, 0, 98, 12);
    try std.testing.expectEqualSlices(u32, &expected, st.result_pixels());
    page_rows(&frame, w, 600, 98, 12);
    try expect(!st.feed_frame(&frame, w) and st.lost);
    try std.testing.expectEqualSlices(u32, &expected, st.result_pixels());
    page_rows(&frame, w, 20, 98, 12);
    try expect(st.feed_frame(&frame, w) and !st.lost);
}

test "a moving scrollbar does not displace the text in a short view" {
    const w = 80;
    const h = 160;
    var st = try Stitcher.init(std.testing.allocator, w, h);
    defer st.deinit();
    var frame: [w * h]u32 = undefined;
    for ([_]usize{ 0, 19, 38, 57 }) |pos| {
        page_rows(&frame, w, pos, 80, 0);
        for (80..h) |y| {
            const from = 85 + pos / 8;
            if (y >= from and y < from + 10) frame[y * w + w - 1] = 0xff00ff00;
        }
        try expect(st.feed_frame(&frame, w));
        try equal(h + pos, st.total_rows());
    }
}

test "touching scroll thumb positions may cover the entire overlap" {
    const w = 80;
    const h = 160;
    var frame: [w * h]u32 = undefined;
    for ([_]usize{ 0, w - 1 }) |edge| {
        for ([_]bool{ false, true }) |other_column| {
            var st = try Stitcher.init(std.testing.allocator, w, h);
            defer st.deinit();
            for ([_]usize{ 0, 27 }) |pos| {
                @memset(&frame, 0xffffffff);
                const first = 85 + pos / 2;
                for (80..h) |y| {
                    const row = frame[y * w ..][0..w];
                    if ((y + pos) % 13 < 6) @memset(row[15..34], @intCast((y + pos) / 13));
                    if (y >= first and y < first + 40) row[edge] = 0xff00ff00;
                    if (pos != 0 and other_column) row[edge] = 0xffff0000;
                }
                try equal(pos == 0 or !other_column, st.feed_frame(&frame, w));
            }
            try equal(if (other_column) @as(usize, h) else h + 27, st.total_rows());
        }
    }
}

test "a moving thumb cannot choose between repeated rows in a tall view" {
    const w = 80;
    const h = 320;
    var frame: [w * h]u32 = undefined;
    for ([_]usize{ 0, w - 1 }) |edge| {
        const label = if (edge == 0) @as(usize, 1) else w - 2;
        for ([_]bool{ false, true }) |unique| {
            var st = try Stitcher.init(std.testing.allocator, w, h);
            defer st.deinit();
            for ([_]usize{ 0, 42 }) |pos| {
                for (0..h) |y| {
                    const row = frame[y * w ..][0..w];
                    @memset(row, 0xffffffff);
                    const phase = (y + pos) % 100;
                    if (phase >= 20 and phase < 40) row[label] = @intCast(if (unique) y + pos else phase);
                    if (phase >= 60 and phase < 62) row[w / 2] = @intCast(phase);
                    if (y >= 4 + pos / 3 and y < 101 + pos / 3) row[edge] = 0xff777777;
                }
                // With identical labels the thumb used to make +42 look like -58.
                try equal(pos == 0 or unique, st.feed_frame(&frame, w));
            }
            try equal(if (unique) @as(i32, 42) else 0, st.last_pos);
            try equal(if (unique) @as(usize, h + 42) else h, st.total_rows());
        }
    }
}

test "a periodic grid without a unique offset does not extend the image" {
    var st = try Stitcher.init(std.testing.allocator, 32, 128);
    defer st.deinit();
    var frame: [128 * 32]u32 = undefined;
    for (0..2) |step| {
        for (0..128) |y| @memset(frame[y * 32 ..][0..32], if ((y + step) % 8 < 4) 0xffffffff else 0xff000000);
        try equal(step == 0, st.feed_frame(&frame, 32));
    }
    try equal(128, st.total_rows());
}

test "moving the crop only moves the mask and export stays inside the crop" {
    var cfg = config.Config{};
    var s = editor(&cfg, .line);
    defer s.deinit();
    var host = PreviewHost{};
    const platform = host.platform();
    s.platform = &platform;
    const pixels = try std.testing.allocator.alloc(u32, 1200 * 900);
    defer std.testing.allocator.free(pixels);
    @memset(pixels, 0xffffffff);
    s.displays.displays[0].pixels_bgra = pixels.ptr;
    s.displays.displays[0].stride_pixels = 1200;
    drag(&s, 100, 200, 640, 0, 0);
    s.trigger_toolbar_button(.tool_line);
    s.flush_layers();
    drag(&s, 180, 200, 0, 0, 0);
    try equal(Tool.none, s.active_tool);
    try expect(s.picked_anno != null);
    pointer(&s, .down, 20, 410, 0);
    try expect(!s.magnifier_rect.is_empty());
    const previews = host.magnifier_uploads;
    try expect(previews > 0);
    const before = host.uploads;
    const rev = s.revision;
    try expect(before > 0);
    try expect(@backingInt(types.LayerKind.canvas) < @backingInt(types.LayerKind.dim_top));
    pointer(&s, .move, 400, 410, 0);
    try expect(host.magnifier_uploads > previews);
    pointer(&s, .up, 400, 410, 0);
    try expect(s.magnifier_rect.is_empty());
    try equal(400, host.dim_left.right);
    try equal(before, host.uploads);
    try expect(s.revision != rev);
    const area = s.canvas_bounds;
    try expect(area.contains(150, 200) and area.width() < 1200);
    try expect(s.canvas_buf[@intCast((200 - area.top) * area.width() + 150 - area.left)] != 0);
    const image = s.build_output_image() orelse return error.MissingImage;
    defer std.testing.allocator.free(image.pixels);
    try equal(700, image.width);
    try equal(780, image.height);
    try expect(image.pixels[180 * 700 + 10] != 0xffffffff);
    try equal(0xffffffff, image.pixels[180 * 700 + 500]);
    drag(&s, 400, 410, -380, 0, 0);
    try equal(before, host.uploads);
    try equal(20, host.dim_left.right);
}

test "the brush grace period leaves crop handles available" {
    var cfg = config.Config{};
    var ms: f64 = 100;
    const host = types.Platform{ .context = &ms, .now_ms = clock };
    var s = editor(&cfg, .pen);
    s.platform = &host;
    defer s.deinit();
    drag(&s, 140, 200, 320, 0, 0);
    ms += 10;
    drag(&s, 20, 410, 260, 0, 0);
    try equal(280, s.selection.left);
    try equal(1, s.annotations.items.items.len);
}

test "rotated shading dims the already composited pixels in an offset band" {
    const rotation = @import("capture/rotation.zig");
    const pixel = @import("graphics/pixel.zig");
    const corners = [_]types.Point{ .{ .x = 160, .y = 100 }, .{ .x = 200, .y = 140 }, .{ .x = 160, .y = 180 }, .{ .x = 120, .y = 140 } };
    var band: [128 * 3]u32 = @splat(0xffffffff);
    const ink = 0xffff3040;
    band[128 + 5] = ink;
    band[128 + 60] = ink;
    var expected: [1]u32 = undefined;
    pixel.dim_row(&expected, &.{ink}, 1);
    rotation.shade(&corners, .{ .left = 100, .top = 139, .right = 220, .bottom = 142 }, &band, 128, 2, 0xff0000);
    try equal(expected[0], band[128 + 5]);
    try equal(ink, band[128 + 60]);
    try equal(0xffffffff, band[128 + 125]);
}

test "spotlight mask follows the crop without covering marks outside it" {
    var cfg = config.Config{};
    var s = editor(&cfg, .line);
    defer s.deinit();
    var host = PreviewHost{};
    const platform = host.platform();
    s.platform = &platform;
    drag(&s, 110, 200, 600, 0, 0);
    s.trigger_toolbar_button(.tool_spot);
    drag(&s, 500, 260, 200, 120, 0);
    drag(&s, 20, 410, 360, 0, 0);
    try equal(380, host.dim_left.right);
    try expect(s.canvas_tracks_selection);
    const r = s.canvas_bounds;
    try expect(r.contains(150, 200) and r.contains(600, 300));
    const preview = @import("graphics/draw.zig").Surface{
        .pixels = s.canvas_buf.ptr,
        .stride = r.width(),
        .origin_x = r.left,
        .origin_y = r.top,
        .clip = r,
    };
    try equal(0, preview.pixel_ptr(150, 280)[0]);
    try expect(preview.pixel_ptr(150, 200)[0] != 0);
    try expect(preview.pixel_ptr(430, 280)[0] != 0);
    try equal(0, preview.pixel_ptr(600, 300)[0]);
}

test "bend a line or arrow, move it, undo twice and straighten it" {
    for ([_]Tool{ .line, .arrow }) |tool| {
        var cfg = config.Config{};
        var s = editor(&cfg, tool);
        defer s.deinit();
        drag(&s, 100, 200, 300, 0, 0);
        drag(&s, 200, 200, 0, 80, 0);
        try equal(1, s.annotations.items.items.len);
        const a = &s.annotations.items.items[0];
        try equal(80, a.bend.y);
        try expect(a.hit_test(250, 290, 1));
        try expect(!a.hit_test(250, 200, 1));
        drag(&s, 250, 290, 15, 20, 0);
        try equal(115, a.start.x);
        try equal(220, a.start.y);
        try equal(80, a.bend.y);
        s.trigger_toolbar_button(.action_undo);
        try equal(100, s.annotations.items.items[0].start.x);
        s.trigger_toolbar_button(.action_undo);
        try equal(0, s.annotations.items.items[0].bend.y);
        s.trigger_toolbar_button(.action_redo);
        s.picked_anno = 0;
        drag(&s, 200, 280, 0, -78, 0);
        try equal(0, s.annotations.items.items[0].bend.y);
        s.trigger_toolbar_button(.action_undo);
        s.picked_anno = 0;
        drag(&s, 200, 280, 12, 30, types.MOD_SHIFT);
        try equal(0, s.annotations.items.items[0].bend.y);
        try equal(0, s.annotations.items.items[0].bend.x);
    }
}

test "a curved line has round caps and no arrowhead" {
    const Annotation = @import("editor/annotation.zig").Annotation;
    var a = Annotation{ .tool = .line, .start = .{ .x = 40, .y = 200 }, .end = .{ .x = 580, .y = 200 }, .bend = .{ .y = -60 }, .color_rgb = 0, .custom_size = 16 };
    try expect(a.hit_test(585, 202, 1));
    try expect(!a.hit_test(517, 194, 1));
    a.tool = .arrow;
    try expect(a.hit_test(517, 194, 1));
}

test "scaled pins and stitched pages export curves at source resolution" {
    const draw = @import("graphics/draw.zig");
    const Annotation = @import("editor/annotation.zig").Annotation;
    const alloc = std.testing.allocator;
    const bg = try alloc.alloc(u32, 384 * 256);
    defer alloc.free(bg);
    @memset(bg, 0xffffffff);
    const expected = try alloc.alloc(u32, bg.len);
    defer alloc.free(expected);
    const dst = draw.Surface{ .pixels = expected.ptr, .stride = 384, .clip = .{ .right = 384, .bottom = 256 } };
    var cfg = config.Config{};
    for ([_]Tool{ .line, .arrow }) |tool| for ([_]i32{ -1, 0, 1 }) |dir| {
        var s = editor(&cfg, tool);
        defer s.deinit();
        s.pin_edit = true;
        s.selection = .{ .left = 6, .top = 8, .right = 198, .bottom = 136 };
        s.displays.pin_size = .{ .width = 384, .height = 256 };
        s.displays.pin_pixels = bg.ptr;
        try s.annotations.push(alloc, .{ .tool = tool, .start = .{ .x = 24, .y = 72 }, .end = .{ .x = 174, .y = 72 }, .bend = .{ .x = 7 * dir, .y = 30 * dir }, .color_rgb = 0xff0000 });
        const result = s.build_output_image() orelse return error.ExportFailed;
        defer alloc.free(result.pixels);

        @memcpy(expected, bg);
        const original = Annotation{ .tool = tool, .start = .{ .x = 36, .y = 128 }, .end = .{ .x = 336, .y = 128 }, .bend = .{ .x = 14 * dir, .y = 60 * dir }, .color_rgb = 0xff0000 };
        original.render(&dst, null, 2, null);
        try expect(!std.mem.eql(u32, expected, bg));
        try expect(std.mem.eql(u32, expected, result.pixels));
    };
}

test "curved line and arrow rendering is invariant under partial repaint" {
    const draw = @import("graphics/draw.zig");
    const annotation = @import("editor/annotation.zig");
    const full = try std.testing.allocator.alloc(u32, 640 * 420);
    defer std.testing.allocator.free(full);
    const parts = try std.testing.allocator.alloc(u32, full.len);
    defer std.testing.allocator.free(parts);
    for ([_]Tool{ .line, .arrow, .arrow }, [_]bool{ false, false, true }) |tool, uniform| for (0..3) |style| {
        @memset(full, 0);
        @memset(parts, 0);
        const a = annotation.Annotation{ .tool = tool, .start = .{ .x = 30, .y = 250 }, .end = .{ .x = 600, .y = 280 }, .bend = .{ .x = 25, .y = -150 }, .alpha = 127, .color_rgb = 0xff0000, .line_style = @fromBackingInt(@intCast(style)), .uniform_arrow = uniform };
        var s = draw.Surface{ .pixels = full.ptr, .stride = 640, .clip = .{ .right = 640, .bottom = 420 } };
        a.render(&s, null, 1, null);
        try expect(std.mem.count(u32, full, &.{0}) < full.len);
        s.pixels = parts.ptr;
        for (0..8) |i| {
            s.clip.left = @intCast(i * 80);
            s.clip.right = s.clip.left + 80;
            a.render(&s, null, 1, null);
        }
        try expect(std.mem.eql(u32, full, parts));
    };
}

test "drawing tool hints use the same name and shortcut as the rectangle" {
    const bar = @import("ui/views/capture_bar.zig");
    const Locale = @import("core/i18n.zig").Locale;
    var cfg = config.Config{};
    var buf: [256]u8 = undefined;
    var expected: [256]u8 = undefined;
    var key: [32]u8 = undefined;
    for ([_]config.Language{ .zh_cn, .zh_tw, .en, .ja, .ko, .fr, .de, .es }) |language| {
        cfg.language = language;
        const locale = Locale{ .language = language };
        for ([_]bar.ToolbarButtonId{ .tool_rect, .tool_text, .tool_number, .tool_line, .tool_arrow }) |id| {
            const action = bar.button_keys[@backingInt(id)];
            const hover = bar.Hover{ .item = .{ .button = id } };
            const name = locale.editor_name(action);
            const shortcut = cfg.editor_label(action, &key);
            const label = if (shortcut.len == 0) name else try std.fmt.bufPrint(&expected, "{s}  {s}", .{ name, shortcut });
            try std.testing.expectEqualStrings(label, hover.label(&cfg, .{}, &buf));
            const binding = &cfg.editor_keys[@backingInt(action) - 1];
            const saved = binding.*;
            binding.key = 0;
            try std.testing.expectEqualStrings(name, hover.label(&cfg, .{ .pin_edit = true }, &buf));
            binding.* = saved;
        }
    }
}

test "HDR pins keep highlights and draw annotations at SDR white" {
    const hdr = @import("graphics/hdr.zig");
    const pixels = [_]f16{ 0, 0, 0, 1, 5.075, 2.5375, 0, 1, 0, 0, 0, 1 };
    const disp = types.Display{
        .pixel_width = 3,
        .pixel_height = 1,
        .hdr_stride_pixels = 3,
        .hdr_rgba16f = @ptrCast(&pixels),
    };
    var result: [8]u16 = undefined;
    const box = types.Rect{ .left = 1, .right = 3, .bottom = 1 };
    try expect(hdr.render_pin(&result, &disp, box, .{}, &.{ 0, 0xffffffff }));
    const values: [8]f16 = @bitCast(result);
    for (values, [_]f16{ 2, 1, 0, 1, 1, 1, 1, 1 }) |v, expected| {
        try expect(@abs(v - expected) < 0.002);
    }
    try expect(!hdr.render_pin(&result, &disp, box, .{}, &.{0}));
}

test "scRGB pins respect padded rows, negative channels, rotation and monitor white" {
    const hdr = @import("graphics/hdr.zig");
    const pixels = [_]f16{
        0, 0, 0, 1, -0.25, 0.5, 4, 1, 99, 99, 99, 1,
        0, 0, 0, 1, 12.5,  2,   1, 1, 99, 99, 99, 1,
    };
    const disp = types.Display{
        .pixel_width = 2,
        .pixel_height = 2,
        .hdr_stride_pixels = 3,
        .hdr_rgba16f = @ptrCast(&pixels),
        .hdr_white = 2,
    };
    const box = types.Rect{ .left = 1, .right = 2, .bottom = 2 };
    var result: [8]u16 = undefined;
    try expect(hdr.render_pin(&result, &disp, box, .{}, null));
    try equal([8]f16{ -0.25, 0.5, 4, 1, 12.5, 2, 1, 1 }, @as([8]f16, @bitCast(result)));
    try expect(hdr.render_pin(&result, &disp, box, .{ .radians = std.math.pi, .c = -1 }, &.{ 0, 0xffffffff }));
    try equal([8]f16{ 12.5, 2, 1, 1, 2, 2, 2, 1 }, @as([8]f16, @bitCast(result)));
    try expect(!hdr.extended(&disp, .{ .right = 1, .bottom = 2 }, true));
    try expect(hdr.render_pin(&result, &disp, box, .{}, &.{ 0, 0x80800000 }));
    const mixed: [8]f16 = @bitCast(result);
    try expect(@abs(mixed[4] - (12.5 * 127 + 2 * 128) / 255.0) < 0.005);
    try expect(@abs(mixed[5] - 2.0 * 127 / 255.0) < 0.001);
}

test "SDR mapping only softens highlights in the selected HDR region" {
    const hdr = @import("graphics/hdr.zig");
    const pixels = [_]f16{
        0.5, 0.5, 0.5, 1, 2, 2, 2, 1, 4,     4, 4, 1,
        10,  10,  10,  1, 8, 4, 2, 1, -0.25, 1, 1, 1,
    };
    const disp = types.Display{
        .pixel_width = 6,
        .pixel_height = 1,
        .hdr_stride_pixels = 6,
        .hdr_rgba16f = @ptrCast(&pixels),
        .hdr_white = 2,
    };
    var out = [_]u32{ 0xff898989, 0xffffffff, 0xffffffff, 0xffffffff, 0xffffffff };
    hdr.map_sdr(&disp, .{ .right = 2, .bottom = 1 }, &out, 5, false);
    try equal(@as(u32, 0xffffffff), out[1]);
    hdr.map_sdr(&disp, .{ .right = 5, .bottom = 1 }, &out, 5, false);
    try equal(@as(u32, 0xff898989), out[0]);
    try expect(out[1] < out[2] and out[2] < out[3]);
    try expect(out[4] >> 16 & 255 > out[4] >> 8 & 255 and out[4] >> 8 & 255 > out[4] & 255);
    const wide = types.Rect{ .left = 5, .right = 6, .bottom = 1 };
    try expect(hdr.extended(&disp, wide, true));
    try expect(!hdr.extended(&disp, wide, false));
    var preview: [6]u32 = undefined;
    hdr.map_sdr(&disp, .{ .right = 6, .bottom = 1 }, &preview, 6, true);
    try std.testing.expectEqualSlices(u32, &out, preview[0..5]);
    // After neutral compression, green and blue alone carry the input
    // luminance (0.73425 / 0.7874). At white 2 this is sRGB code 182.
    try equal(@as(u32, 0xff00b6b6), preview[5]);
    var only_wide = [1]u32{0xff00bcbc};
    hdr.map_sdr(&disp, wide, &only_wide, 1, false);
    try equal(preview[5], only_wide[0]);
}

test "large SDR conversion preserves padding and matches serial rows including the final partial batch" {
    const hdr = @import("graphics/hdr.zig");
    const width = 1025;
    const height = 513;
    const stride = width + 3;
    const input = try std.testing.allocator.alloc([4]u16, stride * height);
    defer std.testing.allocator.free(input);
    const output = try std.testing.allocator.alloc(u32, stride * height);
    defer std.testing.allocator.free(output);
    @memset(output, 0x11223344);
    for (input, 0..) |*pixel, i| pixel.* = .{ @truncate(i), 0x3c00, 0x4900, 0xffff };
    const frame = types.Display{ .pixel_width = width, .pixel_height = height, .hdr_rgba16f = @ptrCast(input.ptr), .hdr_stride_pixels = stride, .hdr_white = 2 };
    hdr.map_sdr(&frame, .{ .right = width, .bottom = height }, output.ptr, stride, true);
    var serial: [width]u32 = undefined;
    for (0..height) |y| {
        const row: i32 = @intCast(y);
        hdr.map_sdr(&frame, .{ .right = width, .top = row, .bottom = row + 1 }, &serial, width, true);
        const actual = output[y * stride ..][0..stride];
        try std.testing.expectEqualSlices(u32, &serial, actual[0..width]);
        for (actual[width..]) |padding| try equal(@as(u32, 0x11223344), padding);
    }
}

test "zoomed pin export keeps the unscaled HDR source alongside the SDR editor" {
    var cfg: config.Config = .{};
    var s = editor(&cfg, .rect);
    s.pin_edit = true;
    s.selection = .{ .left = 15, .top = 15, .right = 85, .bottom = 50 };
    const pixels = [_]f16{ 1, 2, 4, 1, 6, 8, 10, 1 };
    s.displays.pin_size = .{ .width = 2, .height = 1 };
    s.displays.pin_hdr = @ptrCast(&pixels);
    s.displays.displays[0].hdr_white = 1.5;
    const original = try s.hdr_frame(&s.displays.displays[0]);
    try equal(@as(i32, 2), original.rect.width());
    try equal(@as(i32, 1), original.rect.height());
    try equal(@as(i32, 2), original.source.hdr_stride_pixels);
    try equal(@as(f32, 1.5), original.source.hdr_white);
    try expect(original.source.hdr_rgba16f == s.displays.pin_hdr);
    s.displays.pin_hdr = null;
    try std.testing.expectError(error.NoHdr, s.hdr_frame(&s.displays.displays[0]));
}

test "PQ RGB16 expands in place at absolute luminance and preserves wide gamut" {
    const hdr = @import("graphics/hdr.zig");
    var codes = [_]u16{ 0, 0, 0, 31841, 31841, 31841, 49271, 49271, 49271, 31841, 0, 0, 0, 0, 0, 0 };
    hdr.decode_pq(&codes, 4);
    const values: [16]f16 = @bitCast(codes);
    for ([_]f16{ 0, 1, 12.5 }, 0..) |expected, i| {
        for (0..3) |c| try expect(@abs(values[i * 4 + c] - expected) < 0.002);
        try equal(@as(f16, 1), values[i * 4 + 3]);
    }
    try expect(values[12] > 1.65 and values[13] < -0.12 and values[14] < 0);
    const png = try hdr.encode(std.testing.allocator, &.{
        .pixel_width = 4,
        .pixel_height = 1,
        .hdr_stride_pixels = 4,
        .hdr_rgba16f = &codes,
    }, .{ .right = 4, .bottom = 1 }, .{}, null);
    defer std.testing.allocator.free(png);
    try std.testing.expectEqualSlices(u8, &.{ 16, 2 }, png[24..26]);
    try std.testing.expectEqualSlices(u8, "cICP\x09\x10\x00\x01", png[37..45]);
}

test "pin history shows the configured storage hint without a second checkbox" {
    for ([_]bool{ false, true }) |permissions| {
        for ([_]bool{ false, true }) |disk| {
            var cfg = config.Config{ .language = .zh_cn, .cache_history_on_disk = disk };
            var ui = @import("ui/views/preferences.zig").PrefsUi{ .include_permissions_page = permissions };
            ui.set_page(2);
            ui.layout(&cfg, &.{}, 714, 575, 1);
            var found = false;
            for (ui.widgets[0..ui.widget_count], 0..) |w, i| {
                if (w.id != .keep_history) continue;
                try std.testing.expectEqualStrings("启用贴图历史回溯", w.label);
                const hint = ui.widgets[i + 1];
                try expect(hint.kind == .help and hint.rect.left >= w.rect.right);
                try expect(std.mem.indexOf(u8, hint.hint, if (disk) "硬盘" else "仅保存在内存") != null);
                try expect(ui.widgets[i + 2].id == .clear_history);
                var changed = false;
                _ = ui.on_mouse(&cfg, .down, w.rect.left + 4, w.rect.top + 4, 0, 0, &changed);
                try expect(changed and !cfg.keep_history and cfg.cache_history_on_disk == disk);
                found = true;
            }
            try expect(found);
        }
    }
}

fn tracePen(s: *Session, points: []const [2]i32) void {
    pointer(s, .down, points[0][0], points[0][1], 0);
    for (points[1..]) |p| pointer(s, .move, p[0], p[1], 0);
    const last = points[points.len - 1];
    pointer(s, .up, last[0], last[1], 0);
}

test "smart pen recognizes native shapes in one undo step" {
    const Case = struct { tool: Tool, points: []const [2]i32 };
    for ([_]Case{
        .{ .tool = .rect, .points = &.{ .{ 102, 100 }, .{ 200, 101 }, .{ 299, 103 }, .{ 300, 201 }, .{ 100, 200 }, .{ 102, 106 } } },
        .{ .tool = .line, .points = &.{ .{ 300, 300 }, .{ 245, 246 }, .{ 180, 178 }, .{ 100, 100 } } },
        .{ .tool = .arrow, .points = &.{ .{ 100, 200 }, .{ 200, 202 }, .{ 300, 200 }, .{ 255, 178 }, .{ 303, 201 }, .{ 257, 220 } } },
        .{ .tool = .arrow, .points = &.{ .{ 180, 255 }, .{ 200, 300 }, .{ 220, 255 }, .{ 200, 300 }, .{ 200, 100 } } },
    }) |case| {
        var cfg = config.Config{ .smart_shapes = true };
        var s = editor(&cfg, .pen);
        defer s.deinit();
        tracePen(&s, case.points);
        try equal(case.tool, s.annotations.items.items[0].tool);
        try equal(Tool.pen, s.active_tool);
        try equal(0, s.annotations.items.items[0].stroke_points.items.len);
        s.trigger_toolbar_button(.action_undo);
        try equal(0, s.annotations.items.items.len);
        s.trigger_toolbar_button(.action_redo);
        try equal(case.tool, s.annotations.items.items[0].tool);
    }
}

test "smart pen snaps nearly round loops but preserves wide ellipses" {
    for ([_]i32{ 96, 50 }) |ry| {
        var cfg = config.Config{ .smart_shapes = true };
        var s = editor(&cfg, .pen);
        defer s.deinit();
        var pts: [33][2]i32 = undefined;
        for (&pts, 0..) |*p, i| {
            const angle = @as(f32, @floatFromInt(i)) * std.math.pi / 16;
            const y: f32 = @floatFromInt(ry);
            p.* = .{ 300 + @as(i32, @intFromFloat(100 * @cos(angle))), 300 + @as(i32, @intFromFloat(y * @sin(angle))) };
        }
        tracePen(&s, &pts);
        const a = s.annotations.items.items[0];
        try equal(Tool.ellipse, a.tool);
        try equal(ry == 96, a.end.x - a.start.x == a.end.y - a.start.y);
    }
}

test "disabled pen, marker, tiny marks and unrecognized strokes keep every point" {
    const line = &[_][2]i32{ .{ 100, 100 }, .{ 150, 100 }, .{ 300, 100 } };
    const Case = struct { points: []const [2]i32, enabled: bool = true, tool: Tool = .pen };
    for ([_]Case{
        .{ .points = line, .enabled = false },
        .{ .points = line, .tool = .marker },
        .{ .points = &.{ .{ 100, 100 }, .{ 108, 101 } } },
        .{ .points = &.{ .{ 100, 100 }, .{ 200, 200 }, .{ 300, 100 }, .{ 400, 200 }, .{ 500, 100 } } },
        .{ .points = &.{ .{ 100, 100 }, .{ 200, 120 }, .{ 300, 230 }, .{ 250, 300 }, .{ 100, 300 } } },
        .{ .points = &.{ .{ 100, 100 }, .{ 300, 100 }, .{ 200, 300 }, .{ 180, 230 } } },
        .{ .points = &.{ .{ 100, 100 }, .{ 300, 100 }, .{ 260, 130 }, .{ 280, 110 }, .{ 255, 138 } } },
        .{ .points = &.{ .{ 100, 100 }, .{ 300, 300 }, .{ 100, 300 }, .{ 300, 100 }, .{ 100, 100 } } },
    }) |case| {
        var cfg = config.Config{ .smart_shapes = case.enabled };
        var s = editor(&cfg, case.tool);
        defer s.deinit();
        tracePen(&s, case.points);
        const a = s.annotations.items.items[0];
        try equal(case.tool, a.tool);
        try equal(case.points.len * 2, a.stroke_points.items.len);
        for (case.points, 0..) |p, i| {
            try equal(@as(f32, @floatFromInt(p[0])), a.stroke_points.items[2 * i]);
            try equal(@as(f32, @floatFromInt(p[1])), a.stroke_points.items[2 * i + 1]);
        }
    }
}

test "triangles close gaps and straighten noisy edges even starting mid-side" {
    const cases = [_][]const [2]i32{
        &.{ .{ 100, 100 }, .{ 300, 100 }, .{ 200, 300 }, .{ 100, 100 } },
        &.{ .{ 100, 100 }, .{ 198, 107 }, .{ 300, 100 }, .{ 258, 205 }, .{ 200, 300 }, .{ 145, 203 }, .{ 115, 117 } },
        &.{ .{ 300, 200 }, .{ 210, 251 }, .{ 100, 300 }, .{ 104, 208 }, .{ 100, 100 }, .{ 203, 143 }, .{ 282, 193 } },
        &.{ .{ 206, 300 }, .{ 100, 300 }, .{ 151, 197 }, .{ 200, 100 }, .{ 300, 300 }, .{ 195, 298 } },
    };
    for (cases) |pts| {
        var cfg = config.Config{ .smart_shapes = true };
        var s = editor(&cfg, .pen);
        defer s.deinit();
        tracePen(&s, pts);
        const a = s.annotations.items.items[0];
        try equal(Tool.pen, a.tool);
        const xy = a.stroke_points.items;
        try equal(8, xy.len);
        try expect(xy[0] == xy[6] and xy[1] == xy[7]);
        const area = (xy[2] - xy[0]) * (xy[5] - xy[1]) - (xy[4] - xy[0]) * (xy[3] - xy[1]);
        try equal(@as(f32, 40000), @abs(area));
        s.trigger_toolbar_button(.action_undo);
        try equal(0, s.annotations.items.items.len);
        s.trigger_toolbar_button(.action_redo);
        try equal(8, s.annotations.items.items[0].stroke_points.items.len);
    }
}

test "arrows allow a rounded return, uneven wings, a closed head and reverse drawing" {
    const cases = [_][]const [2]i32{
        &.{ .{ 100, 200 }, .{ 175, 213 }, .{ 300, 200 }, .{ 245, 170 }, .{ 275, 190 }, .{ 282, 205 }, .{ 273, 217 } },
        &.{ .{ 100, 200 }, .{ 300, 200 }, .{ 250, 165 }, .{ 250, 235 }, .{ 299, 201 } },
        &.{ .{ 100, 200 }, .{ 300, 200 }, .{ 250, 165 }, .{ 250, 235 } },
        &.{ .{ 250, 235 }, .{ 274, 210 }, .{ 291, 202 }, .{ 254, 175 }, .{ 300, 200 }, .{ 100, 200 } },
    };
    for (cases) |pts| {
        var cfg = config.Config{ .smart_shapes = true };
        var s = editor(&cfg, .pen);
        defer s.deinit();
        tracePen(&s, pts);
        const a = s.annotations.items.items[0];
        try equal(Tool.arrow, a.tool);
        try equal(100, a.start.x);
        try equal(300, a.end.x);
    }
}

test "dense diagonal arrow survives a shaky pass through the tip" {
    var cfg = config.Config{ .smart_shapes = true };
    var s = editor(&cfg, .pen);
    defer s.deinit();
    pointer(&s, .down, 200, 200, 0);
    for (1..101) |i| {
        const d: i32 = @intCast(i * 2);
        pointer(&s, .move, 200 + d, 200 + d + @mod(d, 3), 0);
    }
    const head = [_][2]i32{ .{ 399, 370 }, .{ 396, 330 }, .{ 399, 365 }, .{ 384, 399 }, .{ 399, 385 }, .{ 395, 399 }, .{ 369, 398 }, .{ 330, 397 } };
    for (head) |pt| pointer(&s, .move, pt[0], pt[1], 0);
    pointer(&s, .up, 330, 397, 0);
    try equal(Tool.arrow, s.annotations.items.items[0].tool);
}

test "two-stroke arrows preserve shaft direction and undo only the head" {
    var ms: f64 = 100;
    const host = types.Platform{ .context = &ms, .now_ms = clock };
    const Case = struct { shaft: [2][2]i32, head: []const [2]i32 };
    for ([_]Case{
        .{ .shaft = .{ .{ 100, 200 }, .{ 300, 200 } }, .head = &.{ .{ 258, 174 }, .{ 301, 198 }, .{ 264, 224 } } },
        .{ .shaft = .{ .{ 300, 200 }, .{ 100, 200 } }, .head = &.{ .{ 134, 228 }, .{ 98, 202 }, .{ 145, 180 } } },
        .{ .shaft = .{ .{ 200, 100 }, .{ 200, 300 } }, .head = &.{ .{ 200, 300 }, .{ 177, 255 }, .{ 199, 298 }, .{ 220, 260 } } },
        .{ .shaft = .{ .{ 100, 100 }, .{ 300, 300 } }, .head = &.{ .{ 296, 250 }, .{ 302, 303 }, .{ 246, 296 }, .{ 296, 250 } } },
        .{ .shaft = .{ .{ 200, 400 }, .{ 200, 200 } }, .head = &.{ .{ 185, 222 }, .{ 195, 211 }, .{ 203, 205 }, .{ 211, 216 }, .{ 218, 229 } } },
    }) |case| {
        var cfg = config.Config{ .smart_shapes = true };
        var s = editor(&cfg, .pen);
        s.platform = &host;
        defer s.deinit();
        tracePen(&s, &case.shaft);
        try equal(Tool.line, s.annotations.items.items[0].tool);
        const shaft = s.annotations.items.items[0];
        tracePen(&s, case.head);
        try equal(1, s.annotations.items.items.len);
        const arrow = s.annotations.items.items[0];
        try equal(Tool.arrow, arrow.tool);
        try equal(shaft.start, arrow.start);
        try equal(shaft.end, arrow.end);
        try equal(shaft.color_rgb, arrow.color_rgb);
        s.trigger_toolbar_button(.action_undo);
        try equal(Tool.line, s.annotations.items.items[0].tool);
        s.trigger_toolbar_button(.action_redo);
        try equal(Tool.arrow, s.annotations.items.items[0].tool);
    }
}

test "nearby marks and unrelated arrowheads stay separate" {
    var ms: f64 = 100;
    const host = types.Platform{ .context = &ms, .now_ms = clock };
    const cases = [_][]const [2]i32{
        &.{ .{ 150, 160 }, .{ 190, 200 }, .{ 150, 240 } },
        &.{ .{ 255, 160 }, .{ 300, 200 }, .{ 270, 185 } },
        &.{ .{ 300, 165 }, .{ 300, 200 }, .{ 300, 235 } },
        &.{ .{ 330, 170 }, .{ 300, 200 }, .{ 330, 230 } },
        &.{ .{ 265, 180 }, .{ 297, 180 }, .{ 300, 220 }, .{ 265, 220 }, .{ 265, 180 } },
    };
    for (cases) |pts| {
        var cfg = config.Config{ .smart_shapes = true };
        var s = editor(&cfg, .pen);
        s.platform = &host;
        defer s.deinit();
        drag(&s, 100, 200, 200, 0, 0);
        tracePen(&s, pts);
        try equal(2, s.annotations.items.items.len);
        try equal(Tool.line, s.annotations.items.items[0].tool);
    }
}

test "a two-stroke arrow checks the deadline on press and restarts it on release" {
    var ms: f64 = 100;
    const host = types.Platform{ .context = &ms, .now_ms = clock };
    var cfg = config.Config{ .smart_shapes = true };
    var s = editor(&cfg, .pen);
    s.platform = &host;
    defer s.deinit();
    drag(&s, 100, 200, 200, 0, 0);
    ms += 999;
    pointer(&s, .down, 258, 174, 0);
    ms += 1200;
    pointer(&s, .move, 301, 198, 0);
    pointer(&s, .move, 264, 224, 0);
    pointer(&s, .up, 264, 224, 0);
    try equal(Tool.arrow, s.annotations.items.items[0].tool);
    ms += 999;
    drag(&s, 200, 200, 0, 75, 0);
    try equal(2, s.annotations.items.items.len);
    try equal(200, s.annotations.items.items[0].start.y);
}

test "a pen line becomes draggable at the deadline and no longer accepts an arrowhead" {
    for ([_]bool{ true, false }) |move| {
        var ms: f64 = 100;
        const host = types.Platform{ .context = &ms, .now_ms = clock };
        var cfg = config.Config{ .smart_shapes = true };
        var s = editor(&cfg, .pen);
        s.platform = &host;
        defer s.deinit();
        drag(&s, 100, 200, 200, 0, 0);
        ms += 1000;
        try equal(types.Cursor.move, s.cursor_at(0, .{ .x = 300, .y = 200 }));
        if (move) {
            drag(&s, 300, 200, 0, 40, 0);
            try equal(1, s.annotations.items.items.len);
            try equal(240, s.annotations.items.items[0].start.y);
        } else {
            tracePen(&s, &.{ .{ 258, 174 }, .{ 301, 198 }, .{ 264, 224 } });
            try equal(2, s.annotations.items.items.len);
            try equal(Tool.line, s.annotations.items.items[0].tool);
        }
    }
}

test "Ctrl drags a fresh shaft and Alt keeps the next stroke separate" {
    var ms: f64 = 100;
    const host = types.Platform{ .context = &ms, .now_ms = clock };
    var cfg = config.Config{ .smart_shapes = true };
    var s = editor(&cfg, .pen);
    s.platform = &host;
    defer s.deinit();
    drag(&s, 100, 200, 200, 0, 0);
    drag(&s, 200, 200, 0, 50, types.MOD_CTRL);
    try equal(1, s.annotations.items.items.len);
    try equal(250, s.annotations.items.items[0].start.y);
    drag(&s, 100, 400, 200, 0, 0);
    pointer(&s, .down, 258, 374, alt);
    pointer(&s, .move, 301, 398, 0);
    pointer(&s, .move, 264, 424, 0);
    pointer(&s, .up, 264, 424, 0);
    try equal(3, s.annotations.items.items.len);
    try equal(Tool.line, s.annotations.items.items[1].tool);
}

test "quarter turn crops match the sampler with padding, clipping and partial output" {
    const Rotation = @import("graphics/transform.zig").Rotation;
    const move = @import("capture/desktop.zig").move;
    const full = types.Rect{ .right = 48, .bottom = 43 };
    var input: [48 * 43]u32 = undefined;
    for (&input, 0..) |*v, i| v.* = @intCast(i);
    var out: [43 * 43]u32 = undefined;
    for ([_]f32{ std.math.pi / 2.0, -std.math.pi / 2.0 }) |angle| {
        const rotation = Rotation.from_angle(angle, .{});
        for ([_]i32{ 1, 3, 4, 31, 32, 39 }) |width| {
            const left = 24 - @divTrunc(width, 2);
            for ([_]types.Rect{ full, .{ .right = 36, .bottom = 43 }, move(full, -100, -100) }) |bounds| {
                const rect = move(.{ .left = left, .top = 4, .right = left + width, .bottom = 39 }, bounds.left, bounds.top);
                const area = rotation.bounds(rect, bounds);
                for ([_]usize{ 0, 1 }) |skip| {
                    const pixels = out[0 .. @as(usize, @intCast(width * 35)) - skip];
                    rotation.crop_rows(rect, area, &input, 48, pixels);
                    for (pixels, 0..) |v, i| {
                        const w: usize = @intCast(width);
                        const p = rotation.sample(rect, area, @intCast(i % w), @intCast(i / w));
                        try equal(input[p.indices(48)[0]], v);
                    }
                }
            }
        }
    }
}

test "overlapping spotlight holes preserve padded rows and premultiplied alpha" {
    const draw = @import("graphics/draw.zig");
    const Holes = struct {
        i: usize = 0,
        pub fn next(self: *@This()) ?types.Rect {
            const holes = [_]types.Rect{
                .{ .left = -4, .right = 23, .top = 4, .bottom = 8 },
                .{ .left = 15, .right = 32, .top = 5, .bottom = 10 },
                .{ .left = 36, .right = 40, .top = 5, .bottom = 9 },
            };
            if (self.i == holes.len) return null;
            defer self.i += 1;
            return holes[self.i];
        }
    };
    var pixels: [64 * 12]u32 = @splat(0x7f654321);
    const clip = types.Rect{ .left = 1, .top = 2, .right = 60, .bottom = 11 };
    draw.draw_spotlight(&.{ .pixels = &pixels, .stride = 64, .clip = clip }, Holes{});
    var blended = [1]u32{0x7f654321};
    @import("graphics/cpu.zig").snip_scalar_blend_mask_span(&blended, &.{255}, 1, 0, draw.spotlight_alpha);
    for (pixels, 0..) |v, i| {
        const x: i32 = @intCast(i % 64);
        const y: i32 = @intCast(i / 64);
        var dim = clip.contains(x, y);
        var it = Holes{};
        while (it.next()) |hole| {
            if (hole.contains(x, y)) dim = false;
        }
        try equal(if (dim) blended[0] else @as(u32, 0x7f654321), v);
    }
}

test "fragmented spotlight rows dim every exposed pixel exactly once" {
    const draw = @import("graphics/draw.zig");
    const Stripes = struct {
        x: i32 = 1,
        pub fn next(self: *@This()) ?types.Rect {
            if (self.x >= 64) return null;
            defer self.x += 2;
            return .{ .left = self.x, .right = self.x + 1, .bottom = 5 };
        }
    };
    var pixels: [64 * 5]u32 = @splat(0xffffffff);
    draw.draw_spotlight(&.{ .pixels = &pixels, .stride = 64, .clip = .{ .right = 64, .bottom = 5 } }, Stripes{});
    var dim = [1]u32{0xffffffff};
    @import("graphics/cpu.zig").snip_scalar_blend_mask_span(&dim, &.{255}, 1, 0, draw.spotlight_alpha);
    for (pixels, 0..) |v, i| try equal(if (i % 2 == 0) dim[0] else @as(u32, 0xffffffff), v);
}

test "HDR Sub filter matches per-pixel encoding across flat runs, changes and row padding" {
    const hdr = @import("graphics/hdr.zig");
    var raw: [3 * 76 + 1]u16 = undefined;
    for (raw[1..], 0..) |*v, i| {
        const x = i / 4 % 19;
        const y = i / 76;
        v.* = if (i % 4 != y) 0x3c00 else if (x < 12 or x % 2 == 0) 0x4000 else 0x4400;
    }
    const d = types.Display{ .pixel_width = 17, .pixel_height = 3, .hdr_stride_pixels = 19, .hdr_white = 2, .hdr_rgba16f = raw[1..].ptr };
    const rect = types.Rect{ .right = 17, .bottom = 3 };
    const alloc = std.testing.allocator;
    const plain = try hdr.encode(alloc, &d, rect, .{}, null);
    defer alloc.free(plain);
    const transparent: [17 * 3]u32 = @splat(0);
    const layered = try hdr.encode(alloc, &d, rect, .{}, &transparent);
    defer alloc.free(layered);
    try std.testing.expectEqualSlices(u8, plain, layered);
}
