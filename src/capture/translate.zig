//
// translate.zig
//
// Translate the text read from the selection and paint the answer over the
// picture. The platform supplies OCR lines with their places and an async
// HTTP POST. The session owns the result so the preview canvas and every
// output share the same overlay.
//

const std = @import("std");
const types = @import("../platform/platform.zig");
const draw = @import("../graphics/draw.zig");
const text_draw = @import("../graphics/text.zig");
const config = @import("../core/config.zig");
const i18n = @import("../core/i18n.zig");
const rotation_ui = @import("rotation.zig");
const Rotation = rotation_ui.Rotation;
const Rect = types.Rect;

fn f(v: i32) f32 {
    return @floatFromInt(v);
}

pub const Line = struct {
    rect: Rect,
    text: []const u8,
    color: u32 = 0xffffff,
};

pub const State = struct {
    allocator: std.mem.Allocator,
    lines: std.ArrayList(Line) = .empty,
    area: Rect = .{},
    source: types.Size = .{},
    rotation: Rotation = .{},
    tile: []u32 = &.{},
    undo_count: usize = 0,
    redo_count: usize = 0,

    pub fn init(allocator: std.mem.Allocator) State {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *State) void {
        if (!@import("features").ocr) return;
        self.clearLines();
        self.lines.deinit(self.allocator);
    }

    pub fn clearLines(self: *State) void {
        if (!@import("features").ocr) return;
        self.allocator.free(self.tile);
        self.tile = &.{};
        for (self.lines.items) |line| self.allocator.free(line.text);
        self.lines.clearRetainingCapacity();
    }

    pub fn hasLines(self: *const State) bool {
        return @import("features").ocr and self.lines.items.len != 0;
    }

    fn scaled(value: i32, target: i32, source: i32) i32 {
        return @intCast(@divTrunc(@as(i64, value) * target + @divTrunc(source, 2), source));
    }

    // OCR coordinates always refer to the original pixels. Project them
    // once per output, without rounding through the zoomed preview.
    fn project(self: *const State, r: Rect, target: Rect) Rect {
        return .{
            .left = target.left + scaled(r.left, target.width(), self.source.width),
            .top = target.top + scaled(r.top, target.height(), self.source.height),
            .right = target.left + scaled(r.right, target.width(), self.source.width),
            .bottom = target.top + scaled(r.bottom, target.height(), self.source.height),
        };
    }

    pub fn bounds(self: *const State) Rect {
        var r = Rect{};
        for (self.lines.items) |line| {
            const box = if (self.rotation.radians == 0) self.project(line.rect, self.area) else self.previewBounds(line.rect);
            r = r.unite(box);
        }
        return r;
    }

    // Keep the output text upright. Only the preview is projected back
    // onto the desktop, one line at a time, using a single scratch tile.
    pub fn prepareRotation(self: *State, bg: *const draw.Surface) !void {
        var count: usize = 0;
        for (self.lines.items) |*line| {
            line.color = background(bg, line.rect, self);
            count = @max(count, @as(usize, @intCast(line.rect.width())) * @as(usize, @intCast(line.rect.height())));
        }
        if (count > 4 * 1024 * 1024) return error.TooLarge;
        self.tile = try self.allocator.alloc(u32, count);
    }

    fn previewBounds(self: *const State, box: Rect) Rect {
        const x = self.area.left;
        const y = self.area.top;
        const a = self.rotation.map(self.area, .{ .x = x + box.left, .y = y + box.top }, false);
        const b = self.rotation.map(self.area, .{ .x = x + box.right, .y = y + box.top }, false);
        const c = self.rotation.map(self.area, .{ .x = x + box.left, .y = y + box.bottom }, false);
        const d = self.rotation.map(self.area, .{ .x = x + box.right, .y = y + box.bottom }, false);
        return Rect.from_corners(a, d).unite(Rect.from_corners(b, c)).inflate(1);
    }

    fn previewLine(self: *const State, surf: *const draw.Surface, platform: *const types.Platform, line: Line) void {
        const frame = self.previewBounds(line.rect).intersect(surf.clip);
        if (frame.is_empty()) return;
        const w = line.rect.width();
        const h = line.rect.height();
        const tile = self.tile[0..@intCast(w * h)];
        const local = Rect{ .right = w, .bottom = h };
        @memset(tile, 0);
        drawLine(&.{ .pixels = tile.ptr, .stride = w, .clip = local }, line.color, local, line.text, platform);
        const rot = self.rotation;
        // Exact quarter turns snap half-texel footprints upwards in crop_rows.
        const snap: f32 = if (rot.c == 0 and (self.source.width ^ self.source.height) & 1 != 0) 0.5 else 0;
        const cx = f(self.area.left + self.area.right - 1) * 0.5 + snap;
        const cy = f(self.area.top + self.area.bottom - 1) * 0.5 + snap;
        var y = frame.top;
        while (y < frame.bottom) : (y += 1) {
            const u = f(self.source.width - 1) * 0.5 + rot.s * (f(y) - cy) - f(line.rect.left);
            const v = f(self.source.height - 1) * 0.5 + rot.c * (f(y) - cy) - f(line.rect.top);
            var x = frame.left;
            var end = frame.right;
            // Clip the scan to the narrow band between the two long edges.
            if (@abs(rot.s) > 0.001) {
                const a = cx + (v + 1) / rot.s;
                const b = cx + (v - f(h)) / rot.s;
                x = @intFromFloat(std.math.clamp(@floor(@min(a, b)), f(x), f(end)));
                end = @intFromFloat(std.math.clamp(@ceil(@max(a, b)), f(x), f(end)));
            }
            while (x < end) : (x += 1) {
                const dx = f(x) - cx;
                const px = rotation_ui.sample_label(tile, w, h, u + rot.c * dx, v - rot.s * dx);
                if (px == 0) continue;
                const dst = surf.pixel_ptr(x, y);
                if (px >> 24 == 255) dst[0] = px else @import("../graphics/composite.zig").layer(dst, 1, &.{px}, 1, 1, 1, 0, 255);
            }
        }
    }

    pub fn render(self: *const State, surf: *const draw.Surface, bg: ?*const draw.Surface, platform: *const types.Platform) void {
        if (!self.hasLines()) return;
        if (self.rotation.radians == 0) return self.renderAt(surf, bg, platform, self.area);
        for (self.lines.items) |line| self.previewLine(surf, platform, line);
    }

    pub fn renderAt(self: *const State, surf: *const draw.Surface, bg: ?*const draw.Surface, platform: *const types.Platform, target: Rect) void {
        if (!@import("features").ocr) return;
        for (self.lines.items) |line| {
            const r = self.project(line.rect, target);
            var clipped = surf.*;
            clipped.clip = surf.clip.intersect(r);
            if (clipped.clip.is_empty()) continue;
            clipped.viewport = r;
            const color = if (self.rotation.radians == 0) background(bg orelse surf, r, null) else line.color;
            drawLine(&clipped, color, r, line.text, platform);
        }
    }
};

fn targetLanguage(lang: config.Language) []const u8 {
    return switch (lang) {
        .zh_cn => "Simplified Chinese",
        .zh_tw => "Traditional Chinese",
        .ja => "Japanese",
        .ko => "Korean",
        .fr => "French",
        .de => "German",
        .es => "Spanish",
        else => "English",
    };
}

pub fn chatBody(allocator: std.mem.Allocator, provider: config.TranslateProvider, model: []const u8, locale: i18n.Locale, lang: config.Language, lines: []const []const u8) ![]u8 {
    var user: std.ArrayList(u8) = .empty;
    defer user.deinit(allocator);
    for (lines, 1..) |line, i| try user.print(allocator, "{d}. {s}\n", .{ i, line });
    const tmpl = locale.tr(.translate_prompt_lines);
    const target = targetLanguage(lang);
    const at = std.mem.indexOf(u8, tmpl, "%s") orelse return error.BadInput;
    var buf: [1024]u8 = undefined;
    const prompt = try std.fmt.bufPrint(&buf, "{s}{s}{s}", .{ tmpl[0..at], target, tmpl[at + 2 ..] });
    const Message = struct { role: []const u8, content: []const u8 };
    return std.json.Stringify.valueAlloc(allocator, .{
        .model = model,
        .messages = [_]Message{ .{ .role = "system", .content = prompt }, .{ .role = "user", .content = user.items } },
        .temperature = 0,
        .stream = false,
        .thinking = if (provider == .deepseek) @as(?struct { type: []const u8 }, .{ .type = "disabled" }) else null,
    }, .{ .emit_null_optional_fields = false });
}

fn numbered(line: []const u8, count: usize) ?struct { index: usize, text: []const u8 } {
    var i: usize = 0;
    while (i < line.len and std.ascii.isDigit(line[i])) : (i += 1) {}
    if (i == 0 or i == line.len) return null;
    const k = std.fmt.parseInt(usize, line[0..i], 10) catch return null;
    if (k == 0 or k > count) return null;
    switch (line[i]) {
        // An unnumbered price or time can start with the expected line number.
        '.', ':', ',' => {
            if (i + 1 < line.len and std.ascii.isDigit(line[i + 1])) return null;
            i += 1;
        },
        ')', '\t' => i += 1,
        else => if (std.mem.startsWith(u8, line[i..], "：") or std.mem.startsWith(u8, line[i..], "、")) {
            if (i + 3 < line.len and std.ascii.isDigit(line[i + 3])) return null;
            i += 3;
        } else return null,
    }
    const text = std.mem.trim(u8, line[i..], " \t");
    if (text.len == 0) return null;
    return .{ .index = k - 1, .text = text };
}

// Unnumbered responses must contain exactly one line for every box.
// Parse only the documented content field. Never paint error messages.
pub fn applyAnswer(state: *State, rects: []const Rect, body: []const u8) !void {
    if (body.len == 0 or body.len > 2 * 1024 * 1024 or rects.len == 0) return error.BadReply;
    const allocator = state.allocator;
    const Text = @import("../core/strict_json.zig").Text;
    const Reply = struct { choices: []const struct { message: struct { content: Text }, finish_reason: ?Text = null } };
    const parsed = try std.json.parseFromSlice(Reply, allocator, body, .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    if (parsed.value.choices.len == 0) return error.BadReply;
    if (parsed.value.choices[0].finish_reason) |reason| {
        if (std.mem.eql(u8, reason.bytes, "length") or std.mem.eql(u8, reason.bytes, "content_filter")) return error.BadReply;
    }
    const answer = parsed.value.choices[0].message.content.bytes;
    if (std.mem.indexOfScalar(u8, answer, 0) != null) return error.BadReply;
    const out = try allocator.alloc(?[]const u8, rects.len);
    defer allocator.free(out);
    @memset(out, null);
    var found: usize = 0;
    var it = std.mem.tokenizeAny(u8, answer, "\r\n");
    while (it.next()) |raw| {
        const row = numbered(std.mem.trim(u8, raw, " \t"), rects.len) orelse continue;
        if (out[row.index] != null) return error.BadReply;
        out[row.index] = row.text;
        found += 1;
    }
    if (found == 0) {
        it.reset();
        while (it.next()) |raw| {
            const text = std.mem.trim(u8, raw, " \t");
            if (text.len == 0) continue;
            if (found == out.len) return error.BadReply;
            out[found] = text;
            found += 1;
        }
    }
    if (found != rects.len) return error.BadReply;

    try state.lines.ensureUnusedCapacity(allocator, found);
    errdefer state.clearLines();
    for (out, rects) |maybe, rect| {
        const text = maybe orelse return error.BadReply;
        if (text.len > 8192) return error.BadReply;
        state.lines.appendAssumeCapacity(.{ .rect = rect, .text = try allocator.dupe(u8, text) });
    }
}

fn sample(surf: *const draw.Surface, x: i32, y: i32) ?u32 {
    if (!surf.clip.contains(x, y)) return null;
    return surf.pixel_ptr(x, y)[0];
}

// Take each channel's median just outside the text box to limit the effect of stray ink.
fn background(src: *const draw.Surface, r: Rect, rotated: ?*const State) u32 {
    var acc: [3][16]i32 = undefined;
    var n: usize = 0;
    const w = r.width();
    const h = r.height();
    var i: i32 = 0;
    while (i < 4) : (i += 1) {
        const t: i32 = @intCast(@divTrunc(@as(i64, w) * (i * 2 + 1), 8));
        const v: i32 = @intCast(@divTrunc(@as(i64, h) * (i * 2 + 1), 8));
        const at = [4][2]i32{
            .{ r.left + t, r.top - 3 }, .{ r.left + t, r.bottom + 3 },
            .{ r.left - 3, r.top + v }, .{ r.right + 3, r.top + v },
        };
        for (at) |p| {
            if (n >= 16) break;
            const px = if (rotated) |state| blk: {
                if (p[0] < 0 or p[0] >= state.source.width or p[1] < 0 or p[1] >= state.source.height) continue;
                const pt = state.rotation.sample(state.area, src.clip, p[0], p[1]);
                break :blk src.pixel_ptr(src.clip.left + pt.x, src.clip.top + pt.y)[0];
            } else sample(src, p[0], p[1]) orelse continue;
            acc[0][n] = @intCast((px >> 16) & 255);
            acc[1][n] = @intCast((px >> 8) & 255);
            acc[2][n] = @intCast(px & 255);
            n += 1;
        }
    }
    if (n == 0) return 0xffffff;
    var out: [3]i32 = undefined;
    for (0..3) |k| {
        const s = acc[k][0..n];
        var a: usize = 1;
        while (a < n) : (a += 1) {
            const v = s[a];
            var j: usize = a;
            while (j > 0 and s[j - 1] > v) : (j -= 1) s[j] = s[j - 1];
            s[j] = v;
        }
        out[k] = if (n % 2 == 1) s[n / 2] else @divTrunc(s[n / 2 - 1] + s[n / 2], 2);
    }
    return (@as(u32, @intCast(out[0])) << 16) | (@as(u32, @intCast(out[1])) << 8) | @as(u32, @intCast(out[2]));
}

fn drawLine(surf: *const draw.Surface, color: u32, rect: Rect, label: []const u8, platform: *const types.Platform) void {
    if (label.len == 0 or platform.text_rasterize == null) return;
    var size: i32 = std.math.clamp(@divTrunc(rect.height() * 3, 4), 1, 400);
    const measure = platform.text_measure orelse return;
    const room = rect.width();
    var font = types.Font{ .pixel_size = @floatFromInt(size), .bold = false };
    var sz = measure(platform.context, &font, label.ptr, label.len);
    if (sz.width > room) {
        size = @intCast(@max(1, @divTrunc(@as(i64, size) * room, sz.width)));
        font.pixel_size = @floatFromInt(size);
        sz = measure(platform.context, &font, label.ptr, label.len);
    }
    if (sz.width <= 0 or sz.height <= 0 or sz.height > 4096) return;
    draw.fill_rect(surf, rect, color);
    const luma = ((color >> 16 & 255) * 299 + (color >> 8 & 255) * 587 + (color & 255) * 114) / 1000;
    const ink: u32 = if (luma < 128) 0xffffff else 0x181818;
    const x = rect.left;
    const y = rect.top + @divTrunc(rect.height() - sz.height, 2);
    text_draw.render_styled_text(surf, platform, x, y, &font, sz, label, ink, 255, false, .{});
}
