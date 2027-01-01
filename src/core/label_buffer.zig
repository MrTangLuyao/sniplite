const std = @import("std");

const Padded = struct { value: u32, width: u8 };
pub fn padded(value: u32, width: u8) Padded {
    return .{ .value = value, .width = width };
}

const Buffer = @This();
buf: []u8,
len: usize = 0,

pub fn add(self: *Buffer, text: []const u8) !void {
    if (text.len > self.buf.len - self.len) return error.NoSpaceLeft;
    @memcpy(self.buf[self.len..][0..text.len], text);
    self.len += text.len;
}

// Write pairs of digits backwards so padded labels need no intermediate allocation.
pub fn decimal(self: *Buffer, value: i64, width: u8) !void {
    var bytes: [20]u8 = undefined;
    var start: usize = bytes.len;
    var n = @abs(value);
    while (n >= 100) : (n /= 100) {
        start -= 2;
        bytes[start..][0..2].* = std.fmt.digits2(@intCast(n % 100));
    }
    if (n >= 10) {
        start -= 2;
        bytes[start..][0..2].* = std.fmt.digits2(@intCast(n));
    } else {
        start -= 1;
        bytes[start] = '0' + @as(u8, @intCast(n));
    }
    if (value < 0) {
        start -= 1;
        bytes[start] = '-';
    }
    if (width > bytes.len) return error.NoSpaceLeft;
    while (bytes.len - start < width) {
        start -= 1;
        bytes[start] = '0';
    }
    try self.add(bytes[start..]);
}

pub fn join(buf: []u8, parts: anytype) ![]u8 {
    var out: Buffer = .{ .buf = buf };
    inline for (parts) |part| {
        if (@TypeOf(part) == Padded) {
            try out.decimal(part.value, part.width);
        } else switch (@typeInfo(@TypeOf(part))) {
            .int, .comptime_int => try out.decimal(@intCast(part), 0),
            .array => try out.add(&part),
            else => try out.add(part),
        }
    }
    return buf[0..out.len];
}
