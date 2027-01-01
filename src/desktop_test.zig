const std = @import("std");
const t = @import("platform/platform.zig");
const Session = @import("capture/session.zig").OverlaySession;
const Config = @import("core/config.zig").Config;
const Action = @import("core/action.zig").CaptureAction;
const expect = std.testing.expect;
const equal = std.testing.expectEqual;
const alloc = std.testing.allocator;
const Rect = t.Rect;
const red = 0xffff0000;
const blue = 0xff0000ff;

const Fixture = struct {
    sdr: [132 * 128]u32 = @splat(red),
    hdr: [132 * 128]u32 = @splat(blue),
    raw: [132 * 128][4]u16 = @splat(.{ 0, 0, 0x4400, 0x3c00 }),
    top: [2]Rect = @splat(.{}),
    seen: usize = 0,
    png: bool = false,
    box: Rect = .{},
    index: i32 = 0,
    fn get(ctx: ?*anyopaque) *Fixture {
        return @ptrCast(@alignCast(ctx.?));
    }
    fn begin(ctx: ?*anyopaque, list: *t.DisplayList) callconv(.c) bool {
        const f = get(ctx);
        list.count = 2;
        list.displays[0] = .{ .bounds = .{ .left = -128, .top = -32, .right = 0, .bottom = 96 }, .pixel_width = 128, .pixel_height = 128, .pixels_bgra = &f.sdr, .stride_pixels = 132, .scale_factor = 1 };
        list.displays[1] = .{ .bounds = .{ .right = 128, .bottom = 128 }, .pixel_width = 128, .pixel_height = 128, .pixels_bgra = &f.hdr, .stride_pixels = 132, .is_hdr = true, .hdr_rgba16f = @ptrCast(&f.raw), .hdr_stride_pixels = 132, .hdr_white = 2, .scale_factor = 1.5 };
        return true;
    }
    fn sink(ctx: ?*anyopaque, i: i32, box: Rect, pixels: ?[*]const u32, png: ?[*]const u8, len: usize, _: Action, _: bool) callconv(.c) bool {
        const f = get(ctx);
        if (pixels == null) return false;
        f.seen += 1;
        f.index = i;
        f.box = box;
        f.png = if (png) |p| len > 40 and p[24] == 16 and std.mem.indexOf(u8, p[0..len], "cICP") != null else false;
        return true;
    }
    fn layer(_: ?*anyopaque, i: i32, kind: t.LayerKind) callconv(.c) t.LayerHandle {
        return @intCast(i * 32 + @backingInt(kind));
    }
    fn place(ctx: ?*anyopaque, handle: t.LayerHandle, r: Rect, _: u8, visible: bool) callconv(.c) void {
        if (handle % 32 == @backingInt(t.LayerKind.frame_top)) get(ctx).top[handle / 32] = if (visible) r else .{};
    }
    fn record(ctx: ?*anyopaque, index: i32, box: Rect, _: bool) callconv(.c) void {
        const f = get(ctx);
        f.index = index;
        f.box = box;
        f.seen += 1;
    }

    fn scroll(ctx: ?*anyopaque, index: i32, box: Rect) callconv(.c) bool {
        record(ctx, index, box, false);
        return true;
    }

    fn platform(f: *Fixture) t.Platform {
        return .{ .context = f, .capture_begin = begin };
    }
};
fn pointer(s: *Session, i: i32, kind: t.PointerKind, x: i32, y: i32) void {
    s.on_pointer(&.{ .kind = kind, .button = if (kind == .move) .none else .left, .display_index = i, .x = x, .y = y });
}
const mixed = Rect{ .left = -80, .top = 10, .right = 80, .bottom = 90 };

test "captured drag, destination window, release without last move and a cross-screen stroke" {
    var f = Fixture{};
    var cfg = Config{};
    var platform = f.platform();
    var s = Session.init(alloc, &platform, &cfg);
    defer s.deinit();
    for (0..2) |i| {
        try expect(s.begin(.edit));
        pointer(&s, 0, .down, 48, 42);
        if (i == 0) pointer(&s, 0, .move, 200, 119);
        if (i == 0) pointer(&s, 0, .up, 207, 121) else pointer(&s, 1, .up, 79, 89);
        try expect(s.phase == .editing and s.output_rect().equals(mixed));
        try equal(-1, s.output_index());
        try expect(s.view.?.native.len == 0 and s.view.?.background.len == 0);
        const img = s.build_output_image().?;
        defer alloc.free(img.pixels);
        try equal(160, img.width);
        try equal(80, img.height);
        // The SDR tile shares the highlight curve, but its original and
        // the linear pin stay at reference white.
        try equal(0xfff00000, img.pixels[79]);
        try equal(red, f.sdr[42 * 132 + 127]);
        try expect(img.pixels[80] != red);
        try equal(@as(f32, 2), s.pin_white());
        const raw = s.view.?.native;
        try equal(0x4000, raw[79 * 4]);
        try equal(0x4400, raw[80 * 4 + 2]);
        s.active_tool = .line;
        pointer(&s, 0, .down, 80, 82);
        pointer(&s, 1, .move, 45, 50);
        pointer(&s, 1, .up, 45, 50);
        try equal(1, s.annotations.items.items.len);
        try equal(173, s.annotations.items.items[0].end.x);
        s.rotation = @import("capture/rotation.zig").from_angle(std.math.pi / 2.0, 0);
        const png = try s.encode_hdr(&s.displays.displays[0]);
        alloc.free(png);
        s.cancel();
        try expect(s.view == null);
    }
}

test "HDR is chosen by the final crop, including a single pixel at the seam" {
    var f = Fixture{};
    var cfg = Config{ .hdr_output = true };
    const platform = f.platform();
    var s = Session.init(alloc, &platform, &cfg);
    defer s.deinit();
    var box = mixed;
    box.right = 0;
    try expect(s.capture_to(false, &box, Fixture.sink, &f, true));
    try expect(f.seen == 1 and !f.png and f.index == 0);
    box.right = 1;
    try expect(s.capture_to(false, &box, Fixture.sink, &f, true));
    try expect(f.seen == 2 and f.png and f.index == -1 and f.box.equals(box));
    try expect(s.capture_to(true, null, Fixture.sink, &f, true));
    try expect(f.seen == 3 and f.png and f.box.left == -128 and f.box.top == -32);
    try expect(s.capture_to(false, &mixed, Fixture.sink, &f, false));
    try expect(f.seen == 4 and !f.png);
    cfg.hdr_output = false;
    try expect(s.capture_to(false, &mixed, Fixture.sink, &f, true));
    try expect(f.seen == 5 and !f.png);
    try expect(s.begin(.edit));
    pointer(&s, 0, .down, 20, 40);
    pointer(&s, 0, .move, 140, 80);
    pointer(&s, 0, .up, 120, 80);
    try expect(!s.has_hdr(&s.displays.displays[0]));
    try equal(@as(f32, 0), s.pin_white());
    s.cancel();
}

test "CLI notice policy follows the selection and expires with it" {
    var f = Fixture{};
    const platform = f.platform();
    var cfg = Config{};
    var s = Session.init(alloc, &platform, &cfg);
    defer s.deinit();
    s.command_notices = false;
    try expect(s.begin_region(mixed));
    s.command_notices = null;
    try expect(!s.notices_enabled());
    s.command_notices = true;
    try expect(s.notices_enabled());
    s.command_notices = null;
    try expect(!s.notices_enabled());
    s.cancel();
    try expect(s.notices_enabled());
    try expect(s.begin(.edit));
    try expect(s.notices_enabled());
    s.cancel();
}

test "the quick save shortcut leaves ordinary save and a failed selection alone" {
    const Host = struct {
        fn save(ctx: ?*anyopaque, _: [*:0]const u8, _: t.ImageFormat, _: [*]const u32, w: i32, h: i32, _: i32) callconv(.c) bool {
            const f = Fixture.get(ctx);
            f.seen += 1;
            return f.png and w == mixed.width() and h == mixed.height();
        }
        fn dialog(ctx: ?*anyopaque, _: [*:0]const u8, _: [*]const u32, _: i32, _: i32, _: i32) callconv(.c) bool {
            Fixture.get(ctx).index += 1;
            return true;
        }
    };
    var f = Fixture{};
    var platform = f.platform();
    platform.image_save_file = Host.save;
    platform.image_save_dialog = Host.dialog;
    var cfg = Config{};
    const quick = t.KeyEvent{ .virtual_key = 'S', .modifiers = t.MOD_CTRL | t.MOD_SHIFT, .is_down = true };
    try expect(cfg.editor_binding(&quick) == .none);
    @import("core/ini.zig").parse(&cfg, "[sniplite]\nbind_quick_save=Ctrl+Shift+S\n");
    var s = Session.init(alloc, &platform, &cfg);
    defer s.deinit();
    try expect(s.begin_region(mixed));
    s.on_key(&quick);
    try expect(s.is_active() and f.seen == 1 and f.index == 0);
    f.png = true;
    s.on_key(&quick);
    try expect(!s.is_active() and f.seen == 2 and f.index == 0);
    try expect(!cfg.quick_save_selection and s.begin_region(mixed));
    s.on_key(&.{ .virtual_key = 'S', .modifiers = t.MOD_CTRL, .is_down = true });
    try expect(!s.is_active() and f.seen == 2 and f.index == 1);
}

test "direct HDR saves update history and restore the selection only on success" {
    const Host = struct {
        fn save(ctx: ?*anyopaque, png: ?[*]const u8, len: usize, mode: i32, _: ?[*]const u32, _: i32, _: i32) callconv(.c) bool {
            const f = Fixture.get(ctx);
            f.index = mode;
            return f.png and png != null and len > 40;
        }
        fn history(ctx: ?*anyopaque, cmd: i32, _: ?[*]const u32, w: i32, h: i32) callconv(.c) bool {
            if (cmd != 0) return false;
            const f = Fixture.get(ctx);
            f.seen += 1;
            return w == mixed.width() and h == mixed.height();
        }
    };
    var f = Fixture{};
    var platform = f.platform();
    platform.hdr_output = Host.save;
    platform.history = Host.history;
    var cfg = Config{ .hdr_output = true, .quick_save_selection = false };
    try expect(cfg.keep_history and cfg.cache_history_on_disk);
    var s = Session.init(alloc, &platform, &cfg);
    defer s.deinit();
    try expect(s.begin_region(mixed));
    s.finish_save();
    try expect(s.is_active() and s.last_region.is_empty() and f.seen == 0);
    f.png = true;
    s.finish_save();
    try expect(!s.is_active() and f.index == 1 and !s.last_region.is_empty() and f.seen == 1);
    try expect(s.begin(.edit));
    s.on_key(&.{ .virtual_key = 'R', .is_down = true });
    try expect(s.phase == .editing and s.output_rect().equals(mixed));
    try expect(s.finish_quick_save() and f.index == 0 and f.seen == 2);
    try expect(s.quick_save_area(mixed) and !s.is_active() and f.seen == 3);
    cfg.keep_history = false;
    try expect(s.begin_region(mixed));
    try expect(s.finish_quick_save() and f.seen == 3);
    f.png = false;
    try expect(!s.quick_save_area(mixed) and !s.is_active() and f.seen == 3);
}

test "native mixed export can read HDR without a full SDR staging bitmap" {
    var f = Fixture{};
    var cfg = Config{};
    const platform = f.platform();
    var s = Session.init(alloc, &platform, &cfg);
    defer s.deinit();
    try expect(s.begin_region(mixed));
    const view = s.view.?;
    const panel = &view.list.displays[1];
    panel.pixels_bgra = null;
    panel.stride_pixels = 0;
    const frame = try view.linear(s.selection, null);
    try expect(panel.pixels_bgra == null);
    try equal(@as(u16, 0x4000), frame.hdr_rgba16f.?[79 * 4]);
    try equal(@as(u16, 0x4400), frame.hdr_rgba16f.?[80 * 4 + 2]);
    s.cancel();
}

test "offset monitors project a shared border and fill desktop gaps identically in both formats" {
    var f = Fixture{};
    var cfg = Config{};
    var platform = f.platform();
    platform.layer_get = Fixture.layer;
    platform.layer_set_box = Fixture.place;
    var s = Session.init(alloc, &platform, &cfg);
    defer s.deinit();
    try expect(s.begin_region(mixed));
    try expect(f.top[0].right == 128 and f.top[1].left == 0 and !f.top[1].is_empty());
    try equal(f.top[0].top - 32, f.top[1].top);
    const v = s.view.?;
    const area = Rect{ .left = 124, .top = 28, .right = 132, .bottom = 36 };
    var dst: [64]u32 = undefined;
    try expect(v.read(area, &dst, .{ .rect = area }));
    try equal(0xfff00000, dst[0]);
    try equal(0xff000000, dst[4]);
    const linear = try v.linear(area, null);
    const data = linear.hdr_rgba16f.?;
    try equal(0, data[4 * 4 + 2]);
    try equal(0x3c00, data[4 * 4 + 3]);
    try equal(0x4400, data[36 * 4 + 2]);
    s.cancel();
    try expect(s.begin(.edit));
    pointer(&s, 1, .down, 80, 90);
    pointer(&s, 1, .move, -80, 10);
    try expect(s.view != null);
    s.interrupt_pointer();
    try expect(s.view == null and s.phase == .choosing);
    s.cancel();
}
test "badge follows a fixed-size crop across the seam without mapping pixels" {
    var f = Fixture{};
    var platform = f.platform();
    platform.layer_get = Fixture.layer;
    platform.layer_set_box = Fixture.place;
    var cfg = Config{ .hdr_output = false };
    var s = Session.init(alloc, &platform, &cfg);
    defer s.deinit();
    try expect(s.begin_region(mixed));
    const v = s.view.?;
    v.list.displays[1].hdr_rgba16f = null;
    v.list.displays[1].pixels_bgra = null;
    const xs = [_]i32{ 64, 65, 128, 127, 64 };
    const labels = [_][]const u8{ "SDR", "HDR+SDR", "HDR", "HDR+SDR", "SDR" };
    for (xs, labels) |x, label| {
        s.selection = .{ .left = x, .top = 48, .right = x + 64, .bottom = 96 };
        s.dirty_layers = true;
        s.flush_layers();
        try std.testing.expectEqualStrings(label, s.badge_range.label());
        try expect(v.background.len == 0 and v.native.len == 0);
    }
    v.list.displays[0].is_hdr = true;
    s.selection = .{ .left = 124, .top = 48, .right = 188, .bottom = 96 };
    try expect(s.source_range() == .hdr);
    v.list.displays[0].is_hdr = false;
    v.list.displays[1].is_hdr = false;
    try expect(s.source_range() == .sdr);
    s.cancel();
}

test "rotated crop ignores an HDR screen touched only by its bounding box" {
    var f = Fixture{};
    const platform = f.platform();
    var cfg = Config{};
    var s = Session.init(alloc, &platform, &cfg);
    defer s.deinit();
    try expect(s.begin_region(mixed));
    s.rotation = @import("capture/rotation.zig").from_angle(std.math.pi / 4.0, 0);
    s.selection = .{ .left = 106, .top = 10, .right = 126, .bottom = 30 };
    try expect(s.source_range() == .sdr);
    try expect(!s.has_hdr(&s.displays.displays[0]));
    const image = s.build_output_image().?;
    defer alloc.free(image.pixels);
    try equal(red, image.pixels[210]);
    try equal(@as(f32, 0), s.pin_white());
    s.selection = .{ .left = 112, .top = 16, .right = 132, .bottom = 36 };
    try expect(s.source_range() == .mixed);
    try expect(s.has_hdr(&s.displays.displays[0]));
    s.cancel();
}

test "rotated highlights affect only the selected rows across the seam" {
    var f = Fixture{};
    const platform = f.platform();
    var cfg = Config{};
    var s = Session.init(alloc, &platform, &cfg);
    defer s.deinit();
    try expect(s.begin_region(mixed));
    defer s.cancel();
    const white = [4]u16{ 0x4000, 0x4000, 0x4000, 0x3c00 };
    const bright = [4]u16{ 0x4400, 0x4400, 0x4400, 0x3c00 };
    @memset(&f.raw, white);
    @memset(&f.hdr, 0xffffffff);
    s.selection = .{ .left = 108, .top = 60, .right = 148, .bottom = 100 };
    for ([_]f32{ 0.7, -0.7, 2.4, -2.4 }) |angle| {
        s.rotation = @import("capture/rotation.zig").from_angle(angle, 0);
        try expect(s.source_range() == .mixed);
        f.raw[23 * 132 + 24] = bright; // In the bounding box, outside the crop.
        const img = s.build_output_image().?;
        defer alloc.free(img.pixels);
        try expect(std.mem.indexOfScalar(u32, img.pixels, red) != null);
        try equal(@as(f32, 0), s.pin_white());
        f.raw[48 * 132 + 3] = bright;
        const lit = s.build_output_image().?;
        defer alloc.free(lit.pixels);
        try expect(std.mem.indexOfScalar(u32, lit.pixels, 0xfff00000) != null);
        f.raw[48 * 132 + 3] = white;
    }
}

test "quarter turns ignore the unsampled row and column of an odd by even crop" {
    var f = Fixture{};
    const platform = f.platform();
    var cfg = Config{};
    var s = Session.init(alloc, &platform, &cfg);
    defer s.deinit();
    try expect(s.begin_region(mixed));
    defer s.cancel();

    const white = [4]u16{ 0x4000, 0x4000, 0x4000, 0x3c00 };
    const bright = [4]u16{ 0x4400, 0x4400, 0x4400, 0x3c00 };
    @memset(&f.hdr, 0xffffffff);
    for ([_]f32{ std.math.pi / 2.0, -std.math.pi / 2.0 }) |angle| {
        s.rotation = @import("capture/rotation.zig").from_angle(angle, 0);
        s.selection = .{ .left = 108, .top = 60, .right = 149, .bottom = 100 };
        // The first sampled row is 60 on the desktop, 28 on the HDR tile.
        @memset(&f.raw, white);
        f.raw[27 * 132 + 3] = bright;
        const img = s.build_output_image().?;
        defer alloc.free(img.pixels);
        try expect(std.mem.indexOfScalar(u32, img.pixels, red) != null);
        try equal(@as(f32, 0), s.pin_white());
        f.raw[28 * 132 + 3] = bright;
        const lit = s.build_output_image().?;
        defer alloc.free(lit.pixels);
        try expect(std.mem.indexOfScalar(u32, lit.pixels, 0xfff00000) != null);
        try equal(@as(f32, 2), s.pin_white());

        // Column 127 is on the SDR tile, but sampling starts at 128.
        s.selection = .{ .left = 127, .top = 60, .right = 168, .bottom = 100 };
        try expect(s.source_range() == .hdr);
    }
}

test "resizing across screens rebases undo and redo without moving the stroke" {
    var f = Fixture{};
    const platform = f.platform();
    var cfg = Config{};
    var s = Session.init(alloc, &platform, &cfg);
    defer s.deinit();
    try expect(s.begin_region(.{ .left = 12, .top = 8, .right = 112, .bottom = 108 }));
    s.active_tool = .line;
    pointer(&s, 1, .down, 32, 36);
    pointer(&s, 1, .move, 83, 36);
    pointer(&s, 1, .up, 83, 36);
    try expect(s.annotations.undo(alloc));
    s.active_tool = .none;
    pointer(&s, 1, .down, 12, 58);
    try expect(s.phase == .resizing_select);
    pointer(&s, 1, .move, -45, 58);
    pointer(&s, 1, .up, -45, 58);
    try expect(s.view != null and s.output_rect().left == -45);
    try expect(s.annotations.redo(alloc));
    const a = s.annotations.items.items[0];
    try equal(160, a.start.x);
    try equal(68, a.start.y);
    try equal(211, a.end.x);
    s.cancel();
}

test "all SDR and multiple HDR displays with different white levels" {
    var f = Fixture{};
    const platform = f.platform();
    var cfg = Config{};
    var s = Session.init(alloc, &platform, &cfg);
    defer s.deinit();
    try expect(s.begin_region(mixed));
    const v = s.view.?;
    const wide = v.list.displays[1];
    v.list.displays[1].is_hdr = false;
    v.list.displays[1].hdr_rgba16f = null;
    try expect(!s.has_hdr(&s.displays.displays[0]));
    try equal(@as(f32, 0), s.pin_white());
    const img = s.build_output_image().?;
    defer alloc.free(img.pixels);
    try equal(red, img.pixels[79]);
    try equal(blue, img.pixels[80]);
    try expect(v.native.len == 0);
    v.list.displays[1] = wide;
    v.list.displays[0].hdr_white = 3;
    v.list.displays[0].hdr_rgba16f = wide.hdr_rgba16f;
    v.list.displays[0].hdr_stride_pixels = wide.hdr_stride_pixels;
    try equal(@as(f32, 203.0 / 80.0), s.pin_white());
    try equal(0x4400, v.native[79 * 4 + 2]);
    try equal(0x4400, v.native[80 * 4 + 2]);
    s.cancel();
}
test "record and scroll require one output and recover after moving back to it" {
    var f = Fixture{};
    var platform = f.platform();
    platform.long_capture_start = Fixture.scroll;
    platform.record_start = Fixture.record;
    var cfg = Config{};
    var s = Session.init(alloc, &platform, &cfg);
    defer s.deinit();
    try expect(s.begin_region(mixed));
    s.finish_long_capture();
    s.finish_record(false);
    try expect(f.seen == 0 and s.is_active());
    s.selection = .{ .left = 138, .top = 52, .right = 218, .bottom = 112 };
    s.finish_long_capture();
    try expect(f.seen == 1 and f.index == 1 and f.box.left == 10 and f.box.top == 20 and !s.is_active());
    if (@import("features").record) {
        try expect(s.begin_region(mixed));
        s.selection = .{ .left = 22, .top = 19, .right = 110, .bottom = 96 };
        s.finish_record(false);
        try expect(f.seen == 2 and f.index == 0 and f.box.left == 22 and f.box.top == 19 and !s.is_active());
    }
}

test "one highlight curve across HDR and SDR tiles, restricted to the crop" {
    var f = Fixture{};
    const platform = f.platform();
    var cfg = Config{};
    var s = Session.init(alloc, &platform, &cfg);
    defer s.deinit();
    try expect(s.begin_region(mixed));
    const view = s.view.?;
    const area = Rect{ .left = 127, .top = 32, .right = 130, .bottom = 33 };
    const white = [4]u16{ 0x4000, 0x4000, 0x4000, 0x3c00 };
    f.sdr[32 * 132 + 127] = 0xffffffff;
    f.hdr[0] = 0xffffffff;
    f.raw[0] = white;
    f.raw[1] = .{ 0x4400, 0x4400, 0x4400, 0x3c00 };
    var dst: [3]u32 = undefined;
    for (0..2) |i| {
        if (i == 1) {
            const left = &view.list.displays[0];
            left.is_hdr = true;
            left.hdr_white = 2;
            left.hdr_stride_pixels = 132;
            left.hdr_rgba16f = @ptrCast(&f.raw);
            f.raw[32 * 132 + 127] = white;
        }
        try expect(view.read(area, &dst, .{ .rect = area }));
        try equal(dst[0], dst[1]);
        try expect(dst[1] < dst[2]);
        var smaller = area;
        smaller.right -= 1;
        try expect(view.read(smaller, dst[0..2], .{ .rect = smaller }));
        try equal(@as(u32, 0xffffffff), dst[0]);
        try equal(dst[0], dst[1]);
        try expect(view.read(area, &dst, null));
        try equal(@as(u32, 0xffffffff), dst[0]);
    }
    try expect(view.native.len == 0);
    s.cancel();
}

test "native SDR crops leave the desktop unmapped until a PNG needs HDR" {
    if (@import("builtin").os.tag != .macos) return;
    const Host = struct {
        fn begin(ctx: ?*anyopaque, list: *t.DisplayList) callconv(.c) bool {
            _ = Fixture.begin(ctx, list);
            list.displays[1].pixels_bgra = null;
            list.displays[1].hdr_rgba16f = null;
            return true;
        }

        fn read(_: ?*anyopaque, index: i32, rect: Rect, pixels: [*]u32) callconv(.c) bool {
            if (index != 1) return false;
            @memset(pixels[0..@intCast(rect.width() * rect.height())], 0xffe5e5e5);
            return true;
        }

        fn map(ctx: ?*anyopaque, _: i32, d: *t.Display) callconv(.c) bool {
            const f = Fixture.get(ctx);
            d.pixels_bgra = &f.hdr;
            d.hdr_rgba16f = @ptrCast(&f.raw);
            return true;
        }
    };
    var f = Fixture{};
    var cfg = Config{ .hdr_output = true };
    const platform = t.Platform{ .context = &f, .capture_begin = Host.begin, .capture_read = Host.read, .capture_map_cpu = Host.map };
    var s = Session.init(alloc, &platform, &cfg);
    defer s.deinit();
    try expect(s.begin_region(.{ .right = 80, .bottom = 80 }));
    const d = &s.displays.displays[1];
    for (0..2) |i| {
        if (i == 1) s.rotation = @import("capture/rotation.zig").from_angle(std.math.pi, 0);
        const serial = s.output_serial;
        const img = s.build_output_image().?;
        defer alloc.free(img.pixels);
        try expect(s.output_serial != serial);
        try equal(0xffe5e5e5, img.pixels[0]);
        try expect(d.pixels_bgra == null);
    }
    try expect(s.prepare_hdr(d));
    try expect(d.hdr_rgba16f == @as([*]const u16, @ptrCast(&f.raw)));
    s.cancel();
}

test "Alt Up opens history and Alt Down browses forward without changing plain arrows" {
    const direction = @import("core/action.zig").history_direction;
    const Host = struct {
        fn history(ctx: ?*anyopaque, cmd: i32, _: ?[*]const u32, _: i32, _: i32) callconv(.c) bool {
            const f = Fixture.get(ctx);
            if (cmd == 5) f.seen += 1;
            return cmd == 6 and f.png;
        }
    };
    var f = Fixture{};
    var platform = f.platform();
    platform.history = Host.history;
    var cfg = Config{};
    var s = Session.init(alloc, &platform, &cfg);
    defer s.deinit();
    for ([_]u32{ 33, 188, 38 }) |key| {
        const mods = if (key == 38) t.MOD_ALT else 0;
        try equal(-1, direction(key, mods));
        try expect(s.begin(.edit));
        f.png = false;
        s.on_key(&.{ .virtual_key = key, .modifiers = mods, .is_down = true });
        try expect(s.is_active());
        f.png = true;
        s.on_key(&.{ .virtual_key = key, .modifiers = mods, .is_down = true });
        try expect(!s.is_active());
    }
    try equal(3, f.seen);
    try equal(1, direction(40, t.MOD_ALT));
    try equal(1, direction(34, 0));
    try equal(1, direction(190, 0));
    try equal(0, direction(38, 0));
    try equal(0, direction(40, 0));
    try equal(0, direction(38, t.MOD_SHIFT | t.MOD_ALT));
    try equal(0, direction(40, t.MOD_CTRL | t.MOD_ALT));
}

test "history takes finished C pixels but borrows until pin auto-save completes" {
    const Host = struct {
        fn pin(_: ?*anyopaque, _: i32, _: Rect, _: [*]const u32, _: i32, _: i32, _: i32) callconv(.c) bool {
            return true;
        }
        fn save(ctx: ?*anyopaque, _: [*:0]const u8, _: t.ImageFormat, pixels: [*]const u32, _: i32, _: i32, _: i32) callconv(.c) bool {
            if (pixels[0] == red) Fixture.get(ctx).seen += 1;
            return true;
        }
        fn history(ctx: ?*anyopaque, cmd: i32, pixels: ?[*]const u32, _: i32, _: i32) callconv(.c) bool {
            const f = Fixture.get(ctx);
            f.index = cmd;
            const ptr = pixels orelse return false;
            if (ptr[0] != red) return false;
            if (cmd & t.history_owned != 0) std.c.free(@constCast(ptr));
            return true;
        }
    };
    var f = Fixture{};
    var platform = f.platform();
    platform.pin_create = Host.pin;
    platform.history = Host.history;
    platform.image_save_file = Host.save;
    var cfg = Config{ .also_save_on_copy = false };
    var s = Session.init(std.heap.c_allocator, &platform, &cfg);
    defer s.deinit();
    const area = Rect{ .left = -96, .right = -8, .top = 10, .bottom = 90 };
    try expect(s.begin_region(area));
    try expect(s.finish_quick_save() and f.index == t.history_owned and f.seen == 1);
    for ([_]bool{ false, true }) |save| {
        cfg.also_save_on_copy = save;
        try expect(s.begin_region(area));
        const key = s.pin_shortcut();
        s.on_key(&.{ .virtual_key = key.key, .modifiers = key.modifiers, .is_down = true });
        const flags = if (save) @as(i32, 0) else t.history_owned;
        try equal(@backingInt(t.HistoryCommand.add_pin) | flags, f.index);
        try expect(!s.is_active() and f.seen == (if (save) @as(usize, 2) else 1));
    }
}

const composition = @import("capture/merge.zig");

test "merge sorts spatially and keeps pixels and blank cells at native resolution" {
    const white = 0xffffffff;
    var sources = [_]composition.Source{
        .{ .x = 40, .y = 0, .width = 1, .height = 2, .pixels = &.{ 1, 2 } },
        .{ .x = -1, .y = 15, .width = 2, .height = 1, .pixels = &.{ 3, 4 } },
        .{ .x = 70, .y = 20, .width = 1, .height = 1, .pixels = &.{5} },
    };
    try expect(composition.arrange(sources[0..1], .grid) == null);
    const Case = struct { mode: composition.Layout, width: i32, pixels: []const u32 };
    for ([_]Case{
        .{ .mode = .horizontal, .width = 4, .pixels = &.{ 3, 4, 1, 5, white, white, 2, white } },
        .{ .mode = .vertical, .width = 2, .pixels = &.{ 1, white, 2, white, 3, 4, 5, white } },
        .{ .mode = .grid, .width = 4, .pixels = &.{ 1, white, 3, 4, 2, white, white, white, 5, white, white, white, white, white, white, white } },
    }) |case| {
        var ordered = sources;
        const plan = composition.arrange(&ordered, case.mode).?;
        try equal(case.width, plan.width);
        try equal(case.pixels.len, @as(usize, @intCast(plan.width * plan.height)));
        try equal(0, plan.white);
        for (ordered) |s| try expect(s.pixels == sources[s.index].pixels);
        var result: [16]u32 = undefined;
        try expect(composition.render(&ordered, plan, &result, null));
        try std.testing.expectEqualSlices(u32, case.pixels, result[0..case.pixels.len]);
    }
    sources[0].width = 65536;
    try expect(composition.arrange(&sources, .vertical) == null);
    sources[0].width = 8192;
    sources[0].height = 8192;
    try expect(composition.arrange(&sources, .horizontal) == null);
}

test "mixed pins retain native highlights, SDR color, white gaps and source order" {
    const color = @import("graphics/hdr.zig");
    const native = [_]u16{ 0x4500, 0x3c00, 0xb400, 0x3c00 };
    var sources = [_]composition.Source{
        .{ .x = 12, .y = 2, .width = 1, .height = 1, .pixels = &.{0xffff8000}, .linear = &native, .white = 2 },
        .{ .x = -4, .y = 3, .width = 1, .height = 2, .pixels = &.{ 0xff0080ff, 0xffff0000 } },
    };
    const plan = composition.arrange(&sources, .horizontal).?;
    try equal(2, plan.white);
    var result: [4]u32 = undefined;
    var raw: [16]u16 = undefined;
    try expect(!composition.render(&sources, plan, &result, null));
    try expect(composition.render(&sources, plan, &result, &raw));
    const lut = color.sdr_codes(2);
    try std.testing.expectEqualSlices(u32, &.{ 0xff0080ff, 0xffff8000, 0xffff0000, 0xffffffff }, &result);
    try std.testing.expectEqualSlices(u16, &.{ 0, lut[128], lut[255], 0x3c00 }, raw[0..4]);
    try std.testing.expectEqualSlices(u16, &native, raw[4..8]);
    try std.testing.expectEqualSlices(u16, &.{ lut[255], lut[255], lut[255], 0x3c00 }, raw[12..]);
    sources[0].linear = &native;
    sources[0].height = 1;
    sources[0].white = 1;
    const stacked = composition.arrange(&sources, .vertical).?;
    try equal(@as(f32, color.reference_white), stacked.white);
    try expect(composition.render(&sources, stacked, &result, &raw));
    try std.testing.expectEqualSlices(u16, &native, raw[0..4]);
    try std.testing.expectEqualSlices(u16, &native, raw[4..8]);
}

test "capture and pin waits for the selection and leaves cancellation alone" {
    const app = @import("core/app.zig");
    const Host = struct {
        fn pin(ctx: ?*anyopaque, index: i32, box: Rect, _: [*]const u32, _: i32, _: i32, _: i32) callconv(.c) bool {
            Fixture.record(ctx, index, box, false);
            return true;
        }
    };
    var f = Fixture{};
    var state = app.CoreState{ .platform = f.platform(), .cfg = .{}, .schema_builder = .{}, .prefs = undefined, .session = undefined };
    state.platform.pin_create = Host.pin;
    state.session = Session.init(alloc, &state.platform, &state.cfg);
    defer state.session.deinit();
    const slot = 13;
    app.hotkey(&state, slot);
    try expect(state.session.is_active() and f.seen == 0);
    state.session.cancel();
    try expect(!state.session.is_active() and f.seen == 0);
    app.hotkey(&state, slot);
    pointer(&state.session, 0, .down, 48, 42);
    try expect(f.seen == 0);
    pointer(&state.session, 1, .up, 79, 89);
    try expect(!state.session.is_active() and f.seen == 1);
    try expect(f.box.equals(mixed));
}

test "only a successfully created pin marks its screenshot as the source" {
    const Host = struct {
        fn pin(ctx: ?*anyopaque, _: i32, _: Rect, _: [*]const u32, _: i32, _: i32, _: i32) callconv(.c) bool {
            return Fixture.get(ctx).png;
        }
        fn history(ctx: ?*anyopaque, cmd: i32, pixels: ?[*]const u32, _: i32, _: i32) callconv(.c) bool {
            const f = Fixture.get(ctx);
            if (pixels == null) return false;
            f.seen += 1;
            f.index = cmd;
            return true;
        }
    };
    var f = Fixture{};
    var platform = f.platform();
    platform.pin_create = Host.pin;
    platform.history = Host.history;
    var cfg = Config{};
    var s = Session.init(alloc, &platform, &cfg);
    defer s.deinit();
    try expect(s.begin_region(mixed));
    const key = s.pin_shortcut();
    const event = t.KeyEvent{ .virtual_key = key.key, .modifiers = key.modifiers, .is_down = true };
    s.on_key(&event);
    try expect(s.is_active() and f.seen == 0);
    f.png = true;
    s.on_key(&event);
    try expect(!s.is_active() and f.seen == 1 and f.index == @backingInt(t.HistoryCommand.add_pin));
}

test "edited scrolls remember the marked full page without replacing the last desktop region" {
    const Host = struct {
        fn copy(_: ?*anyopaque, pixels: [*]const u32, w: i32, h: i32, _: i32) callconv(.c) bool {
            return w == 64 and h == 192 and pixels[0] == blue and pixels[96 * 64 + 32] == red;
        }
        fn save(ctx: ?*anyopaque, _: [*:0]const u8, _: t.ImageFormat, px: [*]const u32, w: i32, h: i32, stride: i32) callconv(.c) bool {
            return copy(ctx, px, w, h, stride);
        }
        fn dialog(ctx: ?*anyopaque, _: [*:0]const u8, px: [*]const u32, w: i32, h: i32, stride: i32) callconv(.c) bool {
            return Fixture.get(ctx).png and copy(ctx, px, w, h, stride);
        }
        fn pin(ctx: ?*anyopaque, _: i32, _: Rect, px: [*]const u32, w: i32, h: i32, stride: i32) callconv(.c) bool {
            return copy(ctx, px, w, h, stride);
        }
        fn history(ctx: ?*anyopaque, cmd: i32, px: ?[*]const u32, w: i32, h: i32) callconv(.c) bool {
            const f = Fixture.get(ctx);
            f.seen += 1;
            f.index = if (copy(ctx, px.?, w, h, w)) cmd else -1;
            return true;
        }
    };
    var f = Fixture{};
    var platform = f.platform();
    platform.clipboard_write_image = Host.copy;
    platform.image_save_dialog = Host.dialog;
    platform.image_save_file = Host.save;
    platform.pin_create = Host.pin;
    platform.history = Host.history;
    var cfg = Config{ .quick_save_selection = false, .also_save_on_copy = true };
    var s = Session.init(alloc, &platform, &cfg);
    defer s.deinit();
    s.last_region = mixed;
    const Output = enum { copy, dialog, quick, pin, replace, command };
    for ([_]Output{ .copy, .dialog, .quick, .pin, .replace, .command }) |output| {
        try expect(s.begin_pin_edit(.{ .left = 16, .top = 8, .right = 48, .bottom = 104 }));
        s.displays.pin_size = .{ .width = 64, .height = 192 };
        s.displays.pin_pixels = &f.hdr;
        if (output != .replace) {
            var stitch = try @import("capture/stitcher.zig").Stitcher.init(alloc, 64, 192);
            defer stitch.deinit();
            try expect(stitch.feed_frame(&f.hdr, 64));
            s.displays.pin_pixels = stitch.result_pixels().ptr;
            s.stitch_canvas = stitch.take_canvas();
        }
        try s.annotations.push(alloc, .{ .tool = .rect, .color_rgb = 0xff0000, .fill_style = .solid, .start = .{ .x = 24, .y = 24 }, .end = .{ .x = 40, .y = 80 } });
        f.seen = 0;
        switch (output) {
            .copy => s.trigger_toolbar_button(.action_ok),
            .dialog => {
                s.finish_save();
                try expect(s.is_active() and f.seen == 0);
                f.png = true;
                s.finish_save();
            },
            .quick => try expect(s.finish_quick_save()),
            .pin, .replace => s.trigger_toolbar_button(.action_pin),
            .command => {
                s.scroll_reply = .{ .sink = Fixture.sink, .ctx = &f, .display = 0, .region = mixed };
                s.trigger_toolbar_button(.action_ok);
            },
        }
        try expect(!s.is_active() and s.last_region.equals(mixed) and s.last_screen.is_empty());
        if (output == .replace) {
            try equal(0, f.seen);
        } else if (output == .command) {
            try expect(f.seen == 1 and f.box.width() == 64 and f.box.height() == 192 and s.scroll_reply == null);
        } else {
            const cmd: t.HistoryCommand = if (output == .pin) .add_pin else .add;
            try expect(f.seen == 1 and f.index == @backingInt(cmd));
        }
    }
}

test "a desktop crop inside one HDR panel borrows padded rows and releases the previous composite" {
    var f = Fixture{};
    var cfg = Config{};
    const platform = f.platform();
    var s = Session.init(alloc, &platform, &cfg);
    defer s.deinit();
    try expect(s.begin_region(mixed));
    const v = s.view.?;
    _ = try v.linear(s.selection, null);
    try expect(v.native.len != 0);
    const area = Rect{ .left = 135, .top = 37, .right = 185, .bottom = 81 };
    const frame = try v.linear(area, .{ .rect = area });
    try expect(v.native.len == 0 and v.native_area.is_empty());
    try equal(132, frame.hdr_stride_pixels);
    try equal(@as([*]const u16, @ptrCast(&f.raw[5 * 132 + 7])), frame.hdr_rgba16f.?);
    const hdr = @import("graphics/hdr.zig");
    const reference = try hdr.encode(alloc, &v.list.displays[1], @import("capture/desktop.zig").move(area, -128, -32), .{}, null);
    defer alloc.free(reference);
    const png = try hdr.encode(alloc, &frame, .{ .right = area.width(), .bottom = area.height() }, .{}, null);
    defer alloc.free(png);
    try std.testing.expectEqualSlices(u8, reference, png);
    _ = try v.linear(s.selection, null);
    try expect(v.native.len != 0);
    s.cancel();
}
