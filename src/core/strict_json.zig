const std = @import("std");

pub const Text = struct {
    bytes: []const u8,

    pub fn jsonParse(allocator: std.mem.Allocator, source: anytype, _: std.json.ParseOptions) !Text {
        return switch (try source.nextAlloc(allocator, .alloc_if_needed)) {
            inline .string, .allocated_string => |s| .{ .bytes = s },
            else => error.UnexpectedToken,
        };
    }
};

pub const Size = struct {
    bytes: u32,

    pub fn jsonParse(_: std.mem.Allocator, source: anytype, _: std.json.ParseOptions) !Size {
        return switch (try source.next()) {
            .number => |n| .{ .bytes = try std.fmt.parseInt(u32, n, 10) },
            else => error.UnexpectedToken,
        };
    }
};

// Providers return one text per requested row under a fixed path. Walk that
// path with the standard scanner, without building a second list of replies.
// Recursion is bounded by the supplied schema, never by the input depth.
pub const Step = union(enum) {
    field: []const u8,
    rows,
    single,
    pair, // [translated text, source language]
};

pub fn field(name: []const u8) Step {
    return .{ .field = name };
}

const Reader = struct {
    alloc: std.mem.Allocator,
    scanner: std.json.Scanner,

    // Plain strings borrow the input directly. Only escapes produce
    // partial tokens when scanning a complete response in memory.
    fn nextString(self: *Reader) !std.json.Token {
        var token = try self.scanner.next();
        if (token == .string or token == .object_end) return token;
        var text: std.ArrayList(u8) = .empty;
        while (true) : (token = try self.scanner.next()) {
            switch (token) {
                .string => |tail| {
                    try text.appendSlice(self.alloc, tail);
                    return .{ .allocated_string = try text.toOwnedSlice(self.alloc) };
                },
                .partial_string => |s| try text.appendSlice(self.alloc, s),
                inline .partial_string_escaped_1, .partial_string_escaped_2, .partial_string_escaped_3, .partial_string_escaped_4 => |bytes| try text.appendSlice(self.alloc, &bytes),
                else => return error.BadReply,
            }
        }
    }

    fn string(self: *Reader) ![]const u8 {
        return switch (try self.nextString()) {
            inline .string, .allocated_string => |s| s,
            else => error.BadReply,
        };
    }

    fn read(self: *Reader, path: []const Step, rows: [][]const u8) !void {
        if (path.len == 0) {
            std.debug.assert(rows.len == 1);
            rows[0] = try self.string();
            return;
        }
        switch (path[0]) {
            .field => |name| {
                if (try self.scanner.next() != .object_begin) return error.BadReply;
                var seen = false;
                while (true) {
                    const key = try self.nextString();
                    const match = switch (key) {
                        .object_end => break,
                        .string => |s| std.mem.eql(u8, s, name),
                        .allocated_string => |s| blk: {
                            defer self.alloc.free(s);
                            break :blk std.mem.eql(u8, s, name);
                        },
                        else => return error.BadReply,
                    };
                    if (!match) {
                        try self.scanner.skipValue();
                        continue;
                    }
                    if (seen) return error.BadReply;
                    seen = true;
                    try self.read(path[1..], rows);
                }
                if (!seen) return error.BadReply;
            },
            .rows, .single, .pair => {
                if (try self.scanner.next() != .array_begin) return error.BadReply;
                if (path[0] == .rows) {
                    for (0..rows.len) |i| try self.read(path[1..], rows[i..][0..1]);
                } else {
                    try self.read(path[1..], rows);
                    if (path[0] == .pair) _ = try self.string();
                }
                if (try self.scanner.next() != .array_end) return error.BadReply;
            },
        }
    }
};

// Strings may refer to the response or to the caller's temporary arena.
pub fn readRows(arena: std.mem.Allocator, body: []const u8, path: []const Step, rows: [][]const u8) !void {
    var reader = Reader{ .alloc = arena, .scanner = .initCompleteInput(arena, body) };
    defer reader.scanner.deinit();
    reader.read(path, rows) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.BadReply,
    };
    if ((reader.scanner.next() catch return error.BadReply) != .end_of_document) return error.BadReply;
}
