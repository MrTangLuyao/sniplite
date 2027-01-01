// Common wire formats. Hosts provide HTTPS and in-memory PNG encoding.
// Only a selected engine can build a payload. Never send authentication
// material to the shared core or put it in request URLs.
const std = @import("std");
const text = []const u8;
const strict = @import("../core/strict_json.zig");
const languages = [_]text{ "", "en", "zh-Hans", "zh-Hant", "ja", "ko", "fr", "de", "es" };
const space = [_]text{ "auto", "eng", "chs", "cht", "jpn", "kor", "fre", "ger", "spa" };
pub const boundary = "SnipLiteForm_72D9";
const field = "--" ++ boundary ++ "\r\nContent-Disposition: form-data; name=\"";
const close = "\r\n--" ++ boundary ++ "--\r\n";
const encoder = std.base64.standard.Encoder;

fn payload(engine: u8, lang: u8, accurate: bool, png: text, out: []u8) !usize {
    if (png.len == 0 or png.len > 16 * 1024 * 1024 or lang >= languages.len) return 0;
    var buf: [512]u8 = undefined;
    const prefix: text = switch (engine) {
        4 => "{\"options\":{\"data.format\":\"text\"},\"base64\":\"",
        5 => try std.fmt.bufPrint(&buf, field ++ "language\"\r\n\r\n{s}\r\n" ++
            field ++ "OCREngine\"\r\n\r\n{s}\r\n" ++ field ++ "base64Image\"\r\n\r\ndata:image/png;base64,", .{
            space[lang], if (accurate) "3" else "2",
        }),
        6 => try std.fmt.bufPrint(&buf, "{{\"requests\":[{{\"features\":[{{\"type\":\"{s}TEXT_DETECTION\"}}],\"imageContext\":{{\"languageHints\":[{s}{s}{s}]}},\"image\":{{\"content\":\"", .{
            if (accurate) "DOCUMENT_" else "", if (lang == 0) "" else "\"", languages[lang], if (lang == 0) "" else "\"",
        }),
        else => return 0,
    };
    const suffix: text = switch (engine) {
        4 => "\"}",
        5 => close,
        else => "\"}}]}",
    };
    const n = prefix.len + encoder.calcSize(png.len);
    if (n + suffix.len > out.len) return 0;
    @memcpy(out[0..prefix.len], prefix);
    _ = encoder.encode(out[prefix.len..n], png);
    @memcpy(out[n..][0..suffix.len], suffix);
    return n + suffix.len;
}

fn reply(engine: u8, json: text, out: []u8, allocator: std.mem.Allocator) !usize {
    const result: text = switch (engine) {
        4 => blk: {
            const Umi = struct { code: strict.Size, data: strict.Text };
            const res = try std.json.parseFromSliceLeaky(Umi, allocator, json, .{ .ignore_unknown_fields = true });
            if (res.code.bytes != 100) return 0;
            break :blk res.data.bytes;
        },
        5 => blk: {
            const Space = struct { ParsedResults: [1]struct { ParsedText: strict.Text }, IsErroredOnProcessing: bool };
            const res = try std.json.parseFromSliceLeaky(Space, allocator, json, .{ .ignore_unknown_fields = true });
            if (res.IsErroredOnProcessing) return 0;
            break :blk res.ParsedResults[0].ParsedText.bytes;
        },
        6 => blk: {
            var rows: [1]text = undefined;
            try strict.readRows(allocator, json, &.{ strict.field("responses"), .rows, strict.field("fullTextAnnotation"), strict.field("text") }, &rows);
            break :blk rows[0];
        },
        else => return 0,
    };
    if (result.len > out.len or std.mem.indexOfScalar(u8, result, 0) != null) return 0;
    @memcpy(out[0..result.len], result);
    return result.len;
}

pub export fn snip_ocr_payload(engine: u8, lang: u8, accurate: bool, png: [*]const u8, size: usize, out: [*]u8, capacity: usize) callconv(.c) usize {
    return payload(engine, lang, accurate, png[0..size], out[0..capacity]) catch 0;
}

pub export fn snip_ocr_reply(engine: u8, json: [*]const u8, size: usize, out: [*]u8, capacity: usize) callconv(.c) usize {
    if (size == 0 or size > 4 * 1024 * 1024) return 0;
    var arena = std.heap.ArenaAllocator.init(std.heap.c_allocator);
    defer arena.deinit();
    return reply(engine, json[0..size], out[0..capacity], arena.allocator()) catch 0;
}

test "OCR services encode identical image data, reject failed and malformed replies" {
    var out: [512]u8 = undefined;
    for ([_]u8{ 4, 5, 6 }) |engine| {
        const len = try payload(engine, 4, true, "Test", &out);
        try std.testing.expect(std.mem.indexOf(u8, out[0..len], "VGVzdA==") != null);
        if (engine != 5) {
            const parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, out[0..len], .{});
            parsed.deinit();
        }
        try std.testing.expectEqual(0, try payload(engine, 0, false, "Test", out[0..3]));
        try std.testing.expectEqual(0, snip_ocr_reply(engine, "{}", 2, &out, out.len));
    }
    const replies = [_]text{
        "{\"code\":100,\"data\":\"ok\"}",
        "{\"ParsedResults\":[{\"ParsedText\":\"ok\"}],\"IsErroredOnProcessing\":false}",
        "{\"responses\":[{\"fullTextAnnotation\":{\"text\":\"ok\"}}]}",
    };
    for (replies, 4..) |response, id| {
        const len = snip_ocr_reply(@intCast(id), response.ptr, response.len, &out, out.len);
        try std.testing.expectEqualStrings("ok", out[0..len]);
    }
}
