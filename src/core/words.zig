// Short, immutable vocabularies. One byte per boundary replaces a pointer
// and a length per entry. Empty entries preserve IDs across editions.
const std = @import("std");
const Words = @This();
data: []const u8,

pub fn init(comptime entries: []const []const u8) Words {
    return comptime blk: {
        var offsets: [entries.len + 1]u8 = undefined;
        var bytes: []const u8 = "";
        for (entries, 0..) |word, i| {
            offsets[i] = @intCast(offsets.len + bytes.len);
            bytes = bytes ++ word;
        }
        offsets[entries.len] = @intCast(offsets.len + bytes.len);
        const table = offsets ++ bytes[0..bytes.len].*;
        break :blk .{ .data = &table };
    };
}

// Preserve the order of aliases so the first spelling remains canonical.
pub fn aliases(comptime T: type, comptime entries: []const struct { []const u8, T }) struct { names: Words, codes: []const T } {
    return comptime blk: {
        var names: [entries.len][]const u8 = undefined;
        var codes: [entries.len]T = undefined;
        for (entries, 0..) |entry, i| {
            names[i] = entry[0];
            codes[i] = entry[1];
        }
        const values = codes;
        break :blk .{ .names = init(&names), .codes = &values };
    };
}

pub fn len(self: Words) usize {
    return self.data[0] - 1;
}

pub fn at(self: Words, id: usize) []const u8 {
    return self.data[self.data[id]..self.data[id + 1]];
}

pub fn find(self: Words, value: []const u8) ?u8 {
    if (value.len == 0) return null;
    for (0..self.len()) |i| if (std.ascii.eqlIgnoreCase(self.at(i), value)) return @intCast(i);
    return null;
}
