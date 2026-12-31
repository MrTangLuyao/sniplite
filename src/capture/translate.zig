//
// translate.zig
//
// Translate the text read from the selection and paint the answer over the
// picture. The platform supplies OCR lines with their places and an async
// HTTP POST; the session owns the result so the preview canvas and every
// output share the same overlay.
//

const std = @import("std");
const types = @import("../platform/platform.zig");
const draw = @import("../graphics/draw.zig");
const text_draw = @import("../graphics/text.zig");
const config = @import("../core/config.zig");
const i18n = @import("../core/i18n.zig");
const Rect = types.Rect;
const Point = types.Point;

pub const Line = struct {
    rect: Rect,
    text: []u8,
};

pub const State = struct {
    allocator: std.mem.Allocator,
    lines: std.ArrayList(Line) = .empty,
    busy: bool = false,
    token: u64 = 0,
    session: u64 = 0,
    revision: u64 = 0,
    origin: Point = .{},
    area: Rect = .{},

    // Borrowed copies of the OCR answer while the request is in flight.
    boxes: []types.OcrBox = &.{},
    texts: []u8 = &.{},
    box_count: usize = 0,
    asked: usize = 0,
    body: []u8 = &.{},

    pub fn init(allocator: std.mem.Allocator) State {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *State) void {
        self.clearLines();
        self.lines.deinit(self.allocator);
        self.clearRequest();
    }

    pub fn clearLines(self: *State) void {
        for (self.lines.items) |line| self.allocator.free(line.text);
        self.lines.clearRetainingCapacity();
    }

    pub fn clearRequest(self: *State) void {
        if (self.boxes.len != 0) self.allocator.free(self.boxes);
        self.boxes = &.{};
        if (self.texts.len != 0) self.allocator.free(self.texts);
        self.texts = &.{};
        if (self.body.len != 0) self.allocator.free(self.body);
        self.body = &.{};
        self.box_count = 0;
        self.asked = 0;
    }

    pub fn hasLines(self: *const State) bool {
        return self.lines.items.len != 0;
    }

    // Bounding box of everything painted, in display coordinates.
    pub fn bounds(self: *const State) Rect {
        var r = Rect{};
        for (self.lines.items) |line| r = r.unite(line.rect.inflate(4));
        return r;
    }

    // Draw every translated line over the surface. The background is sampled
    // from the original picture around each line, so the text is covered with
    // the paper colour and the translation takes its place.
    pub fn render(self: *const State, surf: *const draw.Surface, bg: ?*const draw.Surface, platform: *const types.Platform) void {
        if (self.lines.items.len == 0) return;
        for (self.lines.items) |line| drawLine(surf, bg, line.rect, line.text, platform);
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

fn appendJson(out: *std.ArrayList(u8), allocator: std.mem.Allocator, text: []const u8) !void {
    const hex = "0123456789abcdef";
    try out.append(allocator, '"');
    for (text) |c| {
        switch (c) {
            '"' => try out.appendSlice(allocator, "\\\""),
            '\\' => try out.appendSlice(allocator, "\\\\"),
            '\n' => try out.appendSlice(allocator, "\\n"),
            '\r' => try out.appendSlice(allocator, "\\r"),
            '\t' => try out.appendSlice(allocator, "\\t"),
            0...8, 11, 12, 14...31 => try out.appendSlice(allocator, &.{ '\\', 'u', '0', '0', hex[c >> 4], hex[c & 15] }),
            else => try out.append(allocator, c),
        }
    }
    try out.append(allocator, '"');
}

pub const Request = struct {
    body: []u8,
    asked: usize,
};

const MAX_ASK_BYTES = 8000;

// Build an OpenAI-compatible chat body asking for one numbered translation
// per recognized line. Only lines with text are numbered, in order.
pub fn buildRequest(
    allocator: std.mem.Allocator,
    cfg: *const config.Config,
    locale: i18n.Locale,
    boxes: []const types.OcrBox,
    blob: []const u8,
) !Request {
    var user: std.ArrayList(u8) = .empty;
    defer user.deinit(allocator);
    var asked: usize = 0;
    var total: usize = 0;
    for (boxes) |box| {
        if (box.offset > blob.len or box.len > blob.len - box.offset) continue;
        const raw = std.mem.trim(u8, blob[box.offset .. box.offset + box.len], " \t\r\n");
        if (raw.len == 0) continue;
        if (total + raw.len > MAX_ASK_BYTES) break;
        total += raw.len;
        asked += 1;
        var num: [16]u8 = undefined;
        const prefix = std.fmt.bufPrint(&num, "{d}. ", .{asked}) catch unreachable;
        try user.appendSlice(allocator, prefix);
        try user.appendSlice(allocator, raw);
        try user.append(allocator, '\n');
    }
    if (asked == 0) return .{ .body = &.{}, .asked = 0 };
    const prompt_tmpl = locale.tr(.translate_prompt_lines);
    const target = targetLanguage(cfg.active_language());
    var prompt: std.ArrayList(u8) = .empty;
    defer prompt.deinit(allocator);
    if (std.mem.indexOf(u8, prompt_tmpl, "%s")) |at| {
        try prompt.appendSlice(allocator, prompt_tmpl[0..at]);
        try prompt.appendSlice(allocator, target);
        try prompt.appendSlice(allocator, prompt_tmpl[at + 2 ..]);
    } else {
        try prompt.appendSlice(allocator, prompt_tmpl);
    }
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.appendSlice(allocator, "{\"model\":");
    try appendJson(&out, allocator, cfg.ai_model_slice());
    try out.appendSlice(allocator, ",\"messages\":[{\"role\":\"system\",\"content\":");
    try appendJson(&out, allocator, prompt.items);
    try out.appendSlice(allocator, "},{\"role\":\"user\",\"content\":");
    try appendJson(&out, allocator, user.items);
    try out.appendSlice(allocator, "}],\"temperature\":0,\"stream\":false}");
    return .{ .body = try out.toOwnedSlice(allocator), .asked = asked };
}

fn hexDigit(c: u8) ?u21 {
    return switch (c) {
        '0'...'9' => c - '0',
        'a'...'f' => c - 'a' + 10,
        'A'...'F' => c - 'A' + 10,
        else => null,
    };
}

fn readHex4(body: []const u8, at: usize) ?u21 {
    if (at + 4 > body.len) return null;
    var v: u21 = 0;
    for (body[at .. at + 4]) |c| {
        const d = hexDigit(c) orelse return null;
        v = (v << 4) | d;
    }
    return v;
}

fn encodeUtf8(cp: u21, out: *[4]u8) usize {
    if (cp < 0x80) {
        out[0] = @intCast(cp);
        return 1;
    }
    if (cp < 0x800) {
        out[0] = @intCast(0xC0 | (cp >> 6));
        out[1] = @intCast(0x80 | (cp & 0x3F));
        return 2;
    }
    if (cp < 0x10000) {
        out[0] = @intCast(0xE0 | (cp >> 12));
        out[1] = @intCast(0x80 | ((cp >> 6) & 0x3F));
        out[2] = @intCast(0x80 | (cp & 0x3F));
        return 3;
    }
    out[0] = @intCast(0xF0 | (cp >> 18));
    out[1] = @intCast(0x80 | ((cp >> 12) & 0x3F));
    out[2] = @intCast(0x80 | ((cp >> 6) & 0x3F));
    out[3] = @intCast(0x80 | (cp & 0x3F));
    return 4;
}

// Decode the JSON string that starts just after its opening quote.
fn parseJsonString(allocator: std.mem.Allocator, body: []const u8, start: usize) ?[]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    var i = start;
    while (i < body.len) {
        const c = body[i];
        if (c == '"') return out.toOwnedSlice(allocator) catch null;
        if (c != '\\') {
            out.append(allocator, c) catch return null;
            i += 1;
            continue;
        }
        i += 1;
        if (i >= body.len) break;
        const esc = body[i];
        i += 1;
        switch (esc) {
            '"' => out.append(allocator, '"') catch return null,
            '\\' => out.append(allocator, '\\') catch return null,
            '/' => out.append(allocator, '/') catch return null,
            'b' => out.append(allocator, 8) catch return null,
            'f' => out.append(allocator, 12) catch return null,
            'n' => out.append(allocator, '\n') catch return null,
            'r' => out.append(allocator, '\r') catch return null,
            't' => out.append(allocator, '\t') catch return null,
            'u' => {
                var cp = readHex4(body, i) orelse return null;
                i += 4;
                if (cp >= 0xD800 and cp <= 0xDBFF and i + 6 <= body.len and body[i] == '\\' and body[i + 1] == 'u') {
                    if (readHex4(body, i + 2)) |low| {
                        if (low >= 0xDC00 and low <= 0xDFFF) {
                            cp = 0x10000 + ((cp - 0xD800) << 10) + (low - 0xDC00);
                            i += 6;
                        }
                    }
                }
                var buf: [4]u8 = undefined;
                const n = encodeUtf8(cp, &buf);
                out.appendSlice(allocator, buf[0..n]) catch return null;
            },
            else => out.append(allocator, esc) catch return null,
        }
    }
    out.deinit(allocator);
    return null;
}

fn findJsonString(allocator: std.mem.Allocator, body: []const u8, key: []const u8, from: usize) ?[]u8 {
    var search = from;
    while (std.mem.indexOfPos(u8, body, search, key)) |at| {
        var i = at + key.len;
        while (i < body.len and (body[i] == ' ' or body[i] == '\t' or body[i] == '\r' or body[i] == '\n')) i += 1;
        if (i >= body.len or body[i] != ':') {
            search = at + 1;
            continue;
        }
        i += 1;
        while (i < body.len and (body[i] == ' ' or body[i] == '\t' or body[i] == '\r' or body[i] == '\n')) i += 1;
        if (i >= body.len or body[i] != '"') {
            // Some services put "content": null beside the real text.
            search = at + 1;
            continue;
        }
        return parseJsonString(allocator, body, i + 1);
    }
    return null;
}

// choices[0].message.content from an OpenAI-compatible answer.
pub fn extractContent(allocator: std.mem.Allocator, body: []const u8) ?[]u8 {
    const message = std.mem.indexOf(u8, body, "\"message\"") orelse 0;
    return findJsonString(allocator, body, "\"content\"", message);
}

// error.message from a service error body, for the notice detail.
pub fn extractError(allocator: std.mem.Allocator, body: []const u8) ?[]u8 {
    const err = std.mem.indexOf(u8, body, "\"error\"") orelse return null;
    return findJsonString(allocator, body, "\"message\"", err);
}

// Match the numbered answer to the asked lines and append one overlay line
// per answered box, in display coordinates.
pub fn applyAnswer(
    allocator: std.mem.Allocator,
    state: *State,
    answer: []const u8,
) !void {
    const n = state.asked;
    if (n == 0) return;
    const out = try allocator.alloc(?[]u8, n);
    defer allocator.free(out);
    for (out) |*p| p.* = null;
    defer for (out) |p| if (p) |text| allocator.free(text);

    var found: usize = 0;
    var it = std.mem.splitScalar(u8, answer, '\n');
    while (it.next()) |raw| {
        const line = std.mem.trimEnd(u8, raw, "\r");
        var i: usize = 0;
        var k: usize = 0;
        while (i < line.len and line[i] >= '0' and line[i] <= '9') : (i += 1) k = k * 10 + (line[i] - '0');
        if (i == 0 or k < 1 or k > n) continue;
        while (i < line.len) {
            const c = line[i];
            if (c == '.' or c == ')' or c == ':' or c == ',' or c == ' ' or c == '\t') {
                i += 1;
                continue;
            }
            if (std.mem.startsWith(u8, line[i..], "：") or std.mem.startsWith(u8, line[i..], "、")) {
                i += 3;
                continue;
            }
            break;
        }
        const text = std.mem.trim(u8, line[i..], " \t");
        if (text.len == 0 or out[k - 1] != null) continue;
        out[k - 1] = try allocator.dupe(u8, text);
        found += 1;
    }
    if (found == 0) {
        // No numbers in front: accept the lines only when the count matches.
        var count: usize = 0;
        var count_it = std.mem.splitScalar(u8, answer, '\n');
        while (count_it.next()) |raw| {
            if (std.mem.trim(u8, raw, " \t\r").len != 0) count += 1;
        }
        if (count == n) {
            var idx: usize = 0;
            var fill_it = std.mem.splitScalar(u8, answer, '\n');
            while (fill_it.next()) |raw| {
                const text = std.mem.trim(u8, raw, " \t\r");
                if (text.len == 0 or idx >= n) continue;
                out[idx] = try allocator.dupe(u8, text);
                idx += 1;
            }
        }
    }

    var made: usize = 0;
    errdefer {
        // Remove only the lines appended by this call.
        const items = state.lines.items;
        for (items[items.len - made ..]) |line| allocator.free(line.text);
        state.lines.items.len -= made;
    }
    for (out, 0..) |maybe, i| {
        const translated = maybe orelse continue;
        if (i >= state.box_count) break;
        const box = state.boxes[i];
        const rect = Rect{
            .left = state.origin.x + box.left,
            .top = state.origin.y + box.top,
            .right = state.origin.x + box.right,
            .bottom = state.origin.y + box.bottom,
        };
        if (rect.is_empty()) continue;
        try state.lines.append(allocator, .{ .rect = rect, .text = try allocator.dupe(u8, translated) });
        made += 1;
    }
}

// ---- Overlay drawing -------------------------------------------------------

fn sample(surf: *const draw.Surface, x: i32, y: i32) ?u32 {
    if (!surf.clip.contains(x, y)) return null;
    return surf.pixel_ptr(x, y)[0];
}

fn background(src: *const draw.Surface, r: Rect) u32 {
    var acc: [3][16]i32 = undefined;
    var n: usize = 0;
    const w = r.width();
    const h = r.height();
    var i: i32 = 0;
    while (i < 4) : (i += 1) {
        const t = @divTrunc(w * (i * 2 + 1), 8);
        const v = @divTrunc(h * (i * 2 + 1), 8);
        const at = [4][2]i32{
            .{ r.left + t, r.top - 3 },    .{ r.left + t, r.bottom + 3 },
            .{ r.left - 3, r.top + v },    .{ r.right + 3, r.top + v },
        };
        for (at) |p| {
            if (n >= 16) break;
            const px = sample(src, p[0], p[1]) orelse continue;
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

fn drawLine(surf: *const draw.Surface, bg: ?*const draw.Surface, rect: Rect, label: []const u8, platform: *const types.Platform) void {
    if (label.len == 0) return;
    const source = bg orelse surf;
    const color = background(source, rect);
    draw.fill_rect(surf, rect.inflate(1), color);
    const luma = ((color >> 16 & 255) * 299 + (color >> 8 & 255) * 587 + (color & 255) * 114) / 1000;
    const ink: u32 = if (luma < 128) 0xffffff else 0x181818;
    var size: i32 = std.math.clamp(@divTrunc(rect.height() * 3, 4), 8, 400);
    const measure = platform.text_measure orelse return;
    const room = rect.width();
    var font = types.Font{ .pixel_size = @floatFromInt(size), .bold = false };
    var sz = measure(platform.context, &font, label.ptr, label.len);
    if (sz.width > room and sz.width > 0) {
        var want: i32 = @divTrunc(size * room, sz.width);
        want = std.math.clamp(want, @max(8, @divTrunc(size, 2)), size);
        if (want != size) {
            size = want;
            font.pixel_size = @floatFromInt(size);
            sz = measure(platform.context, &font, label.ptr, label.len);
        }
    }
    if (sz.width <= 0 or sz.height <= 0) return;
    const x = rect.left;
    const y = rect.top + @divTrunc(rect.height() - sz.height, 2);
    text_draw.render_styled_text(surf, platform, x, y, &font, sz, label, ink, 255, false, .{});
}
