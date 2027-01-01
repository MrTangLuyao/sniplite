// Stdio is process-local. Each session has one owner and one request in flight.
// Native adapters reuse the CLI's validated request and reply path.
const std = @import("std");
const Text = []const u8;
const Value = std.json.Value;
const A = std.mem.Allocator;
fn eq(a: Text, b: Text) bool {
    return std.mem.eql(u8, a, b);
}

const version = @import("../version.zig").number;
const Result = extern struct {
    image: ?[*]u8 = null,
    size: usize = 0,
    json: [65536]u8 = @splat(0),
};
extern fn snip_mcp_exchange(argc: c_int, argv: [*]const [*:0]const u8, caller: [*:0]const u8, snapshot: bool, result: *Result) bool;
extern fn snip_mcp_write(data: [*]const u8, n: usize) bool;
extern fn free(?*anyopaque) void;

fn emit(text: Text) !void {
    if (!snip_mcp_write(text.ptr, text.len)) return error.PipeClosed;
}
fn quoted(alloc: A, text: Text) !Text {
    return std.json.Stringify.valueAlloc(alloc, text, .{});
}
fn get(obj: Value, key: Text) Value {
    if (obj != .object) return .null;
    return obj.object.get(key) orelse .null;
}
fn str(obj: Value, key: Text) Text {
    const v = get(obj, key);
    return if (v == .string) v.string else "";
}
fn fail(code: Text, desc: Text) !void {
    try emit(",\"error\":{\"code\":");
    try emit(code);
    try emit(",\"message\":\"");
    try emit(desc);
    try emit("\"}}\n");
}
fn result(body: Text) !void {
    try emit(",\"result\":");
    try emit(body);
    try emit("}\n");
}

var caller: [160:0]u8 = @splat(0);
var initialized = false;
var ready = false;

fn initialize(alloc: A, params: Value) !void {
    const requested = str(params, "protocolVersion");
    const protocol = for ([_]Text{ "2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05" }) |v| {
        if (eq(requested, v)) break v;
    } else "2025-11-25";
    const name = str(get(params, "clientInfo"), "name");
    var len = @min(name.len, 76);
    while (len > 0 and len < name.len and name[len] & 0xc0 == 0x80) len -= 1;
    for (name[0..len], 0..) |c, i| caller[i] = if (c < ' ' or c == 127) ' ' else c;
    caller[len] = 0;
    initialized = true;
    ready = false;
    return result(try std.json.Stringify.valueAlloc(alloc, .{
        .protocolVersion = protocol,
        .capabilities = .{ .tools = .{ .listChanged = false } },
        .serverInfo = .{ .name = "sniplite", .version = version },
    }, .{}));
}

// Store the same single line sent over stdio, keeping tools.json readable.
const tools = blk: {
    @setEvalBranchQuota(100000);
    var rows = std.mem.tokenizeScalar(u8, @embedFile("tools.json"), '\n');
    var line: Text = "";
    while (rows.next()) |row| line = line ++ std.mem.trim(u8, row, " \t\r");
    break :blk line;
};

const Key = enum {
    rect,
    out,
    interactive,
    clip,
    pin,
    action,
    gif,
    tool,
    points,
    color,
    size,
    text,
    bend,
    fill,
    image,
    allow_network,
    page,
    full,
    selection,
    copy,

    fn flag(key: Key) [:0]const u8 {
        return switch (key) {
            .allow_network => "--allow-network",
            inline else => |k| "--" ++ @tagName(k),
        };
    }
};

const Command = struct {
    argv: [16][*:0]const u8 = undefined,
    argc: usize = 0,
    snapshot: bool = false,

    fn append(self: *Command, word: [:0]const u8) void {
        self.argv[self.argc] = word;
        self.argc += 1;
    }

    fn parse(self: *Command, a: A, params: Value) !void {
        const name = str(params, "name");
        const Tool = enum { status, capture, pin, pins, edit, record, ocr, long, pick, settings, save_window, save_screen, select, draw, export_image };
        if (!std.mem.startsWith(u8, name, "sniplite_")) return error.Unknown;
        const t = if (eq(name, "sniplite_export")) Tool.export_image else std.meta.stringToEnum(Tool, name[9..]) orelse return error.Unknown;
        if (t == .export_image and !eq(name, "sniplite_export")) return error.Unknown;
        const args = get(params, "arguments");
        if (args != .object and args != .null) return error.Invalid;
        const keys: []const Key = switch (t) {
            .capture => &.{ .rect, .out, .interactive, .clip, .pin },
            .record => &.{ .action, .rect, .gif, .out },
            .select => &.{.rect},
            .draw => &.{ .tool, .points, .color, .size, .text, .bend, .fill },
            .export_image => &.{.out},
            .pin => &.{.image},
            .pins, .edit => &.{ .action, .allow_network },
            .settings => &.{.page},
            .ocr => &.{ .image, .rect, .full, .selection, .copy, .allow_network },
            else => &.{},
        };
        if (args == .object) {
            for (args.object.keys()) |key| {
                for (keys) |k| {
                    if (eq(@tagName(k), key)) break;
                } else return error.Invalid;
            }
        }
        if ((t == .record or t == .pins or t == .edit) and str(args, "action").len == 0) return error.Invalid;
        if (t == .draw and (str(args, "tool").len == 0 or str(args, "points").len == 0)) return error.Invalid;
        if (t == .select and str(args, "rect").len == 0) return error.Invalid;
        self.append("sniplite");
        self.append(switch (t) {
            .export_image => "export",
            .save_window => "save-window",
            .save_screen => "save-screen",
            else => @tagName(t),
        });
        var interactive = false;
        for (keys) |key| {
            if (args != .object) break;
            const value = args.object.get(@tagName(key)) orelse continue;
            switch (key) {
                .allow_network, .selection, .full, .fill, .gif, .interactive, .clip, .pin, .copy => {
                    if (value != .bool) return error.Invalid;
                    if (!value.bool) continue;
                    if (key == .interactive) interactive = true else self.append(key.flag());
                    continue;
                },
                else => {},
            }
            if (value != .string) return error.Invalid;
            const text = value.string;
            if (key != .text and (std.mem.startsWith(u8, text, "--") or std.ascii.eqlIgnoreCase(text, "-h") or eq(text, "/?"))) return error.Invalid;
            if (text.len == 0 or text.len > 1023 or text[0] == '-' and key != .rect and key != .bend and key != .text or std.mem.indexOfScalar(u8, text, 0) != null) return error.Invalid;
            if ((t == .draw and key != .tool and key != .points) or
                (key == .out and t != .export_image) or (key == .rect and t != .select))
                self.append(key.flag());
            self.append(try a.dupeSentinel(u8, text, 0));
        }
        if (t == .export_image and str(args, "out").len == 0) {
            self.snapshot = true;
            self.append("preview.png");
        }
        if (t == .capture) {
            const rect = str(args, "rect").len > 0;
            if (interactive and rect) return error.Invalid;
            if (!interactive and !rect) self.append("--full");
            self.snapshot = !interactive and str(args, "out").len == 0;
        }
    }
};

fn call(alloc: A, params: Value) !void {
    var cmd: Command = .{};
    cmd.parse(alloc, params) catch return fail("-32602", "Unknown tool or invalid arguments");
    var out: Result = .{};
    const ok = snip_mcp_exchange(@intCast(cmd.argc), &cmd.argv, &caller, cmd.snapshot, &out);
    defer if (out.image) |img| free(img);
    const json = std.mem.trim(u8, std.mem.sliceTo(&out.json, 0), " \n\t\r");
    const text = if (json.len > 0) json else if (ok) "{\"ok\":true}" else "Command failed or unavailable";
    const escaped = try quoted(alloc, text);
    try emit(",\"result\":{\"content\":[{\"type\":\"text\",\"text\":");
    try emit(escaped);
    try emit("}");
    if (ok and out.size != 0) {
        try emit(",{\"type\":\"image\",\"mimeType\":\"image/png\",\"data\":\"");
        const b64 = std.base64.standard.Encoder;
        var block: [16384]u8 = undefined;
        var pixels = out.image.?[0..out.size];
        while (pixels.len > 0) {
            const n = @min(pixels.len, 12288);
            try emit(b64.encode(&block, pixels[0..n]));
            pixels = pixels[n..];
        }
        try emit("\"}");
    }
    try emit(if (ok) "],\"isError\":false}}\n" else "],\"isError\":true}}\n");
}

fn config(a: A, exe: Text) !Text {
    return std.json.Stringify.valueAlloc(a, .{ .mcpServers = .{ .sniplite = .{
        .command = exe,
        .args = [_]Text{"mcp"},
    } } }, .{});
}

pub export fn snip_mcp_config(exe: [*:0]const u8, buf: [*]u8, cap: usize) callconv(.c) usize {
    const alloc = std.heap.c_allocator;
    const data = config(alloc, std.mem.span(exe)) catch return 0;
    defer alloc.free(data);
    if (data.len > cap) return 0;
    @memcpy(buf[0..data.len], data);
    return data.len;
}

fn process(a: A, line: Text, mode: c_int) !void {
    if (mode == 1) {
        try emit(try config(a, line));
        return emit("\n");
    }
    if (mode == 2) {
        try emit(tools);
        return emit("\n");
    }
    const prefix = "{\"jsonrpc\":\"2.0\",\"id\":";
    const req = std.json.parseFromSliceLeaky(Value, a, line, .{ .parse_numbers = false }) catch {
        try emit(prefix ++ "null");
        return fail("-32700", "Parse error");
    };
    const method = str(req, "method");
    const id = get(req, "id");
    if (!eq(str(req, "jsonrpc"), "2.0") or method.len == 0 or
        (id != .string and id != .null and (id != .number_string or std.mem.indexOfAny(u8, id.number_string, ".Ee") != null)))
    {
        try emit(prefix ++ "null");
        return fail("-32600", "Invalid request");
    }
    if (id == .null) {
        if (initialized and eq(method, "notifications/initialized")) ready = true;
        return;
    }
    try emit(prefix);
    try emit(if (id == .number_string) id.number_string else try quoted(a, id.string));
    const params = get(req, "params");
    if (eq(method, "initialize")) return initialize(a, params);
    if (eq(method, "ping")) return result("{}");
    if (!ready) return fail("-32002", "Not initialized");
    if (eq(method, "tools/list")) {
        try emit(",\"result\":");
        try emit(tools);
        return emit("}\n");
    }
    if (eq(method, "tools/call")) return call(a, params);
    return fail("-32601", "Method not found");
}

pub export fn snip_mcp_line(line: [*]const u8, n: usize, mode: c_int) callconv(.c) bool {
    var arena = std.heap.ArenaAllocator.init(std.heap.c_allocator);
    defer arena.deinit();
    process(arena.allocator(), line[0..n], mode) catch return false;
    return true;
}
