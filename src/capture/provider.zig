const std = @import("std");
const Language = @import("../core/config.zig").Language;
const strict = @import("../core/strict_json.zig");
const Text = strict.Text;
const Allocator = std.mem.Allocator;

// Matches SNIP_HTTP_* in snip_platform.h.
pub const Mode = enum(u32) {
    chat = 0,
    google_web = 1,
    google = 2,
    bing_page = 3,
    bing_web = 4,
    azure = 5,
    deepl = 6,
    memory = 7,
};

pub fn language(mode: Mode, lang: Language) []const u8 {
    const ms = mode == .azure or mode == .bing_web;
    const dl = mode == .deepl;
    return switch (lang) {
        .zh_cn => if (ms) "zh-Hans" else if (dl) "ZH-HANS" else "zh-CN",
        .zh_tw => if (ms) "zh-Hant" else if (dl) "ZH-HANT" else "zh-TW",
        .ja => if (dl) "JA" else "ja",
        .ko => if (dl) "KO" else "ko",
        .fr => if (dl) "FR" else "fr",
        .de => if (dl) "DE" else "de",
        .es => if (dl) "ES" else "es",
        .en, .system => if (dl) "EN" else "en",
    };
}

// Split only between OCR boxes. Leave room for worst-case JSON escaping
// and count the LF separators in providers with a single text field.
pub fn batchSize(mode: Mode, lines: []const []const u8) !usize {
    const limit: struct { rows: usize, bytes: usize } = switch (mode) {
        .chat => .{ .rows = 96, .bytes = 6000 },
        .google_web => .{ .rows = 64, .bytes = 5000 },
        .google => .{ .rows = 128, .bytes = 16000 },
        .bing_web => .{ .rows = 64, .bytes = 1000 },
        .azure => .{ .rows = 1000, .bytes = 32768 },
        .deepl => .{ .rows = 50, .bytes = 20000 },
        .memory => .{ .rows = 64, .bytes = 500 },
        else => return error.BadInput,
    };
    const n = @min(limit.rows, lines.len);
    var left = limit.bytes;
    for (lines[0..n], 0..) |line, i| {
        if (i > 0 and (mode == .bing_web or mode == .memory)) left -|= 1;
        if (line.len == 0) return error.BadInput;
        if (line.len > left) return if (i == 0) error.TooLong else i;
        left -= line.len;
    }
    return n;
}

pub fn encode(allocator: Allocator, mode: Mode, target: []const u8, lines: []const []const u8) ![]u8 {
    if (lines.len == 0 or target.len == 0 or target.len > 16 or !std.unicode.utf8ValidateSlice(target)) return error.BadInput;
    if (try batchSize(mode, lines) != lines.len) return error.TooLong;
    var bytes: usize = 0;
    for (lines) |line| {
        if (std.mem.indexOfAny(u8, line, "\x00\r\n") != null or !std.unicode.utf8ValidateSlice(line)) return error.BadInput;
        bytes += line.len;
    }
    const capacity = switch (mode) {
        .google_web, .bing_web, .memory => 64 + (bytes + lines.len) * 3,
        .google, .deepl => 64 + bytes + lines.len * 3,
        .azure => bytes + lines.len * 12 + 1,
        else => return error.BadInput,
    };
    var buf: std.Io.Writer.Allocating = try .initCapacity(allocator, capacity);
    defer buf.deinit();
    writeBody(&buf.writer, mode, target, lines) catch return error.OutOfMemory;
    return buf.toOwnedSlice();
}

fn writeBody(w: *std.Io.Writer, mode: Mode, target: []const u8, lines: []const []const u8) !void {
    switch (mode) {
        .google => try std.json.Stringify.value(.{ .q = lines, .target = target, .format = "text" }, .{}, w),
        .deepl => try std.json.Stringify.value(.{ .text = lines, .target_lang = target }, .{}, w),
        .azure => {
            var json: std.json.Stringify = .{ .writer = w };
            try json.beginArray();
            for (lines) |line| try json.write(.{ .Text = line });
            try json.endArray();
        },
        .google_web, .bing_web, .memory => {
            if (mode == .bing_web) {
                try w.writeAll("fromLang=auto-detect&to=");
                try formValue(w, target);
                try w.writeAll("&text=");
            } else try w.writeAll("q=");
            for (lines, 0..) |line, i| {
                if (i > 0) try w.writeAll(if (mode == .google_web) "&q=" else "%0A");
                try formValue(w, line);
            }
            if (mode == .memory) {
                try w.writeAll("&langpair=autodetect%7C");
                try formValue(w, target);
            }
        },
        else => unreachable,
    }
}

// Write percent escapes directly. Formatting each UTF-8 byte as a number
// dominates the cost of large CJK form requests.
fn formValue(w: *std.Io.Writer, text: []const u8) !void {
    const hex = "0123456789ABCDEF";
    const buf = try w.writableSliceGreedy(text.len * 3);
    var n: usize = 0;
    for (text) |c| switch (c) {
        'a'...'z', 'A'...'Z', '0'...'9', '-', '.', '_', '~' => {
            buf[n] = c;
            n += 1;
        },
        else => {
            buf[n..][0..3].* = .{ '%', hex[c >> 4], hex[c & 15] };
            n += 3;
        },
    };
    w.advance(n);
}

fn parse(comptime T: type, arena: Allocator, body: []const u8) !T {
    return std.json.parseFromSliceLeaky(T, arena, body, .{ .ignore_unknown_fields = true }) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => error.BadReply,
    };
}

fn splitLines(text: []const u8, rows: [][]const u8) !void {
    var it = std.mem.splitScalar(u8, text, '\n');
    for (rows) |*row| row.* = it.next() orelse return error.BadReply;
    if (it.next() != null) return error.BadReply;
}

// The caller owns each row separately. No borrowed JSON strings escape.
pub fn decode(allocator: Allocator, mode: Mode, body: []const u8, out: [][]const u8) !void {
    if (body.len == 0 or body.len > 2 * 1024 * 1024 or out.len == 0 or out.len > 1000) return error.BadReply;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const tmp = arena.allocator();
    const rows = try tmp.alloc([]const u8, out.len);
    const field = strict.field;
    switch (mode) {
        .google_web => try strict.readRows(tmp, body, &.{ .rows, .pair }, rows),
        .google => try strict.readRows(tmp, body, &.{ field("data"), field("translations"), .rows, field("translatedText") }, rows),
        .deepl => try strict.readRows(tmp, body, &.{ field("translations"), .rows, field("text") }, rows),
        .azure, .bing_web => {
            const path: []const strict.Step = &.{ .rows, field("translations"), .single, field("text") };
            if (mode == .bing_web) {
                var joined: [1][]const u8 = undefined;
                try strict.readRows(tmp, body, path, &joined);
                try splitLines(joined[0], rows);
            } else try strict.readRows(tmp, body, path, rows);
        },
        .memory => {
            // MyMemory puts error descriptions in translatedText too.
            const Reply = struct {
                responseStatus: strict.Size,
                quotaFinished: ?bool = null,
                responseDetails: ?Text = null,
                responseData: struct { translatedText: Text },
            };
            const reply = try parse(Reply, tmp, body);
            if (reply.responseStatus.bytes != 200 or (reply.quotaFinished orelse false)) return error.BadReply;
            if (reply.responseDetails) |details| if (details.bytes.len != 0) return error.BadReply;
            try splitLines(reply.responseData.translatedText.bytes, rows);
        },
        else => return error.BadReply,
    }

    var count: usize = 0;
    errdefer for (out[0..count]) |row| allocator.free(row);
    for (rows) |row| {
        const text = std.mem.trim(u8, row, " \t\r\n");
        if (text.len == 0 or text.len > 8192 or std.mem.indexOfAny(u8, text, "\x00\r\n") != null) return error.BadReply;
        out[count] = switch (mode) {
            .google, .google_web, .bing_web, .memory => try unescape(allocator, text),
            else => try allocator.dupe(u8, text),
        };
        count += 1;
    }
}

fn entity(name: []const u8) ?u21 {
    if (std.mem.eql(u8, name, "amp")) return '&';
    if (std.mem.eql(u8, name, "lt")) return '<';
    if (std.mem.eql(u8, name, "gt")) return '>';
    if (std.mem.eql(u8, name, "quot")) return '"';
    if (std.mem.eql(u8, name, "apos")) return '\'';
    if (std.mem.eql(u8, name, "nbsp")) return ' ';
    if (name.len < 2 or name[0] != '#') return null;
    const hex = name[1] == 'x' or name[1] == 'X';
    const digits = name[if (hex) @as(usize, 2) else 1..];
    for (digits) |c| if (!std.ascii.isHex(c)) return null;
    const value = std.fmt.parseInt(u21, digits, if (hex) 16 else 10) catch return null;
    return if (value >= 32) value else null;
}

// Decode once, keeping unknown names and invalid code points intact.
fn unescape(allocator: Allocator, text: []const u8) ![]u8 {
    const buf = try allocator.dupe(u8, text);
    errdefer allocator.free(buf);
    var i = std.mem.indexOfScalar(u8, text, '&') orelse return buf;
    var n = i;
    while (i < text.len) : (i += 1) {
        if (text[i] == '&') {
            const name = text[i + 1 .. @min(i + 12, text.len)];
            if (std.mem.indexOfScalar(u8, name, ';')) |len| {
                if (entity(name[0..len])) |cp| {
                    const width = std.unicode.utf8Encode(cp, buf[n..]) catch 0;
                    if (width != 0) {
                        i += len + 1;
                        n += width;
                        continue;
                    }
                }
            }
        }
        buf[n] = text[i];
        n += 1;
    }
    return allocator.realloc(buf, n);
}
