// Borrow native argv until return. Keep path and key indices so native
// file-system conversions never round-trip through a scratch string.
const std = @import("std");
const types = @import("../platform/platform.zig");
const Words = @import("words.zig");
const features = @import("features");
const ToolKind = @import("../editor/tools.zig").ToolKind;
const actions = @import("action.zig");

pub const Arg = if (@import("builtin").os.tag == .windows) u16 else u8;
const Verb = enum(u8) { start = 1, status, quit, settings, capture, pin, pick, ocr, copy_ocr, update, record, pins, edit, long, save_window, save_screen, select, draw, export_image };
const full = 1;
const region = 2;
const clip = 4;
const pin = 8;
const once = 16;
const wait = 32;
const force_gdi = 128;
const force_dxgi = 256;
const gif = 1024;
const selection = 2048;
const network = 4096;
const notify = 8192;
const controls = [_][]const u8{ "select", "start", "stop", "pause", "resume", "status" };
const pin_actions = [_][]const u8{ "copy", "save", "edit", if (features.ocr) "ocr" else "", "reset", "close", "restore", "last", "text", "thumbnail", "toggle", "horizontal", "vertical", "grid" };
// Match snip_core.h's public button IDs. Keep unsupported entries inaccessible.
const buttons = [_][]const u8{
    "rect", "ellipse", "line", "arrow",                         "pen",                                "marker",                              "mosaic", "text", "number", "spot", "lens", "",
    "undo", "redo",    "long", if (features.ocr) "ocr" else "", if (features.ocr) "ocr-copy" else "", if (features.record) "record" else "", "pin",    "save", "cancel", "copy",
};
pub const help =
    "usage: sniplite command [options] [--json] [--notify]\n" ++
    "  capture [--full | --rect x,y,w,h] [--out path] [--clip] [--pin] [--wait] [--once]\n" ++
    "  pin [image] | pins copy|save|edit|reset|close|restore|last|text|thumbnail|toggle|horizontal|vertical|grid" ++ (if (features.ocr) "|ocr" else "") ++ "\n" ++
    "  select x,y,w,h | draw tool x,y[,x2,y2] [--color RRGGBB] [--size n] [--text note] [--bend dx,dy] [--fill] | export file.png\n" ++
    "  edit rect|ellipse|line|arrow|pen|marker|mosaic|text|number|spot|lens|undo|redo|pin|copy|save|cancel|long" ++
    (if (features.ocr) "|ocr|ocr-copy" else "") ++ (if (features.record) "|record" else "") ++ "\n" ++
    (if (features.record) "  record start [--rect x,y,w,h] [--gif] [--out file] | select [--gif] | pause | resume | stop | status\n" else "") ++
    "  long | pick | save-window | save-screen" ++ (if (features.ocr) " | ocr [image | --rect x,y,w,h | --selection | --full] [--copy] [--allow-network]" else "") ++ "\n" ++
    "  start [--hotkey KEY] | status | quit | settings [page] | version" ++
    (if (features.update) " | update [--install]" else "") ++
    (if (features.mcp) " | mcp [config|tools]" else "") ++ "\n";

// Keep slot numbers aligned with Verb even when a component is omitted.
const verbs = [std.meta.fieldNames(Verb).len][]const u8{
    "start",                         "status",      "quit",                                "settings",                            "capture", "pin",  "pick",
    if (features.ocr) "ocr" else "", "",            if (features.update) "update" else "", if (features.record) "record" else "", "pins",    "edit", "long",
    "save-window",                   "save-screen", "select",                              "draw",                                "export",
};
const pages = [_][]const u8{ "general", "capture", "pin", if (features.record) "record" else "", "picker", if (features.ocr) "ocr" else "", "hotkeys", "permissions", if (features.update) "update" else "", "about", if (features.ocr) "ocr-install" else "" };
const keys = [_][]const u8{
    "--hotkey",                                    "--copy-hotkey",        "--quick-hotkey",                               "--pin-hotkey",
    "--toggle-hotkey",                             "--pick-hotkey",        if (features.record) "--record-hotkey" else "", if (features.ocr) "--ocr-hotkey" else "",
    if (features.ocr) "--ocr-copy-hotkey" else "", "--long-hotkey",        "--window-hotkey",                              "--size-hotkey",
    "--restore-hotkey",                            "--capture-pin-hotkey",
};

pub const Draw = extern struct {
    start: types.Point = .{},
    end: types.Point = .{},
    bend: types.Point = .{},
    color: u32 = 0xe53935,
    size: u32 = 0,
    tool: u32 = 0,
    fill: u32 = 0,
    text: [1024]u8 = @splat(0),
};

pub const Request = extern struct {
    verb: Verb = .start,
    page: u8 = 0,
    flags: u16 = 0,
    path: i32 = 0,
    rect: types.Rect = .{},
    keys: [actions.HOTKEY_COUNT]i32 = @splat(0),
    install: bool = false,
    draw: Draw = .{},
};

fn eq(arg: anytype, name: []const u8) bool {
    for (name, 0..) |c, i| {
        if (arg[i] > 127 or std.ascii.toLower(@intCast(arg[i])) != c) return false;
    }
    return arg[name.len] == 0;
}

fn index(arg: anytype, table: Words) ?u8 {
    for (0..table.len()) |i| {
        const word = table.at(i);
        if (word.len != 0 and eq(arg, word)) return @intCast(i);
    }
    return null;
}

fn numbers(comptime count: usize, text: anytype) ?[count]i32 {
    var v: [count]i32 = undefined;
    var i: usize = 0;
    for (&v, 0..) |*out, k| {
        while (text[i] == ' ' or (text[i] >= 9 and text[i] <= 13)) i += 1;
        const negative = text[i] == '-';
        if (negative or text[i] == '+') i += 1;
        const start = i;
        var n: i32 = 0;
        while (text[i] >= '0' and text[i] <= '9') : (i += 1) {
            n = n * 10 + @as(i32, text[i]) - '0';
            if (n > 1000000) return null;
        }
        if (i == start or text[i] != @as(u8, if (k + 1 == count) 0 else ',')) return null;
        out.* = if (negative) -n else n;
        i += 1;
    }
    return v;
}

fn rect(text: anytype) ?types.Rect {
    const v = numbers(4, text) orelse return null;
    if (v[2] < 1 or v[3] < 1 or v[0] + v[2] > 1000000 or v[1] + v[3] > 1000000) return null;
    return .{ .left = v[0], .top = v[1], .right = v[0] + v[2], .bottom = v[1] + v[3] };
}

// Both hosts retain their own IPC representation. Parse the product rules
// once before converting to either wire format.
pub fn parse(comptime windows: bool, args: anytype, req: *Request) bool {
    req.* = .{ .draw = undefined };
    @import("config.zig").init_defaults(&req.draw);
    if (args.len < 2) return false;
    const cmd = args[1];
    var i: usize = 2;
    if (index(cmd, Words.init(&verbs))) |v| {
        req.verb = @fromBackingInt(v + 1);
    } else if (eq(cmd, "exit")) {
        req.verb = .quit;
    } else if (eq(cmd, "--settings")) {
        req.verb = .settings;
    } else if (eq(cmd, "--once")) {
        req.verb = .capture;
        req.flags = once;
    } else if (cmd[0] == '-') {
        i = 1;
    } else return false;
    if (req.verb == .draw) {
        if (args.len < 4) return false;
        const d = &req.draw;
        d.tool = (index(args[2], Words.init(buttons[0..11])) orelse return false) + 1;
        if (d.tool == 8 or d.tool == 9) {
            const p = numbers(2, args[3]) orelse return false;
            d.start = .{ .x = p[0], .y = p[1] };
            d.end = d.start;
        } else {
            const p = numbers(4, args[3]) orelse return false;
            d.start = .{ .x = p[0], .y = p[1] };
            d.end = .{ .x = p[2], .y = p[3] };
        }
        i = 4;
    }
    var page = false;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (eq(a, "--json")) continue;
        if (eq(a, "--notify")) {
            req.flags |= notify;
            continue;
        }
        switch (req.verb) {
            .start => {
                if (windows and eq(a, "--gdi")) {
                    req.flags |= force_gdi;
                } else if (windows and eq(a, "--dxgi")) {
                    req.flags |= force_dxgi;
                } else {
                    const key = index(a, Words.init(keys[0..actions.HOTKEY_COUNT])) orelse return false;
                    i += 1;
                    if (i == args.len or args[i][0] == 0) return false;
                    req.keys[key] = @intCast(i);
                }
            },
            .settings => {
                if (page) return false;
                req.page = if (eq(a, "advanced")) 0 else index(a, Words.init(&pages)) orelse return false;
                if (windows and req.page == 7) return false;
                page = true;
            },
            .ocr, .copy_ocr => {
                if (!features.ocr) return false;
                if (eq(a, "--copy")) {
                    req.verb = .copy_ocr;
                } else if (eq(a, "--allow-network")) {
                    req.flags |= network;
                } else if (req.path == 0 and req.flags & (region | full | selection) == 0) {
                    if (eq(a, "--rect")) {
                        i += 1;
                        if (i == args.len) return false;
                        req.rect = rect(args[i]) orelse return false;
                        req.flags |= region;
                    } else if (eq(a, "--full")) {
                        req.flags |= full;
                    } else if (eq(a, "--selection")) {
                        req.flags |= selection;
                    } else if (a[0] != '-' and a[0] != 0) {
                        req.path = @intCast(i);
                    } else return false;
                } else return false;
            },
            .update => if (features.update and eq(a, "--install")) {
                req.install = true;
            } else return false,
            .select => {
                if (req.flags & region != 0) return false;
                req.rect = rect(a) orelse return false;
                req.flags |= region;
            },
            .export_image => {
                if (req.path != 0 or a[0] == 0 or a[0] == '-') return false;
                req.path = @intCast(i);
            },
            .draw => {
                const d = &req.draw;
                if (eq(a, "--fill") and (d.tool == 1 or d.tool == 2)) {
                    d.fill = 1;
                    continue;
                }
                i += 1;
                if (i >= args.len) return false;
                const value = args[i];
                if (eq(a, "--color")) {
                    var rgb: u32 = 0;
                    for (0..6) |j| {
                        if (value[j] > 127) return false;
                        const digit = std.fmt.charToDigit(@intCast(value[j]), 16) catch return false;
                        rgb = rgb * 16 + digit;
                    }
                    if (value[6] != 0) return false;
                    d.color = rgb;
                } else if (eq(a, "--size")) {
                    const size = (numbers(1, value) orelse return false)[0];
                    if (size < 1 or size > 128) return false;
                    d.size = @intCast(size);
                } else if (eq(a, "--text") and (d.tool == 8 or d.tool == 9)) {
                    if (req.path != 0 or value[0] == 0) return false;
                    req.path = @intCast(i);
                } else if (eq(a, "--bend") and @as(ToolKind, @fromBackingInt(@intCast(d.tool))).is_segment()) {
                    const b = numbers(2, value) orelse return false;
                    d.bend = .{ .x = b[0], .y = b[1] };
                } else return false;
            },
            .pins, .edit => {
                const names = if (req.verb == .pins) Words.init(&pin_actions) else Words.init(&buttons);
                if (features.ocr and req.page != 0 and eq(a, "--allow-network")) {
                    const name = names.at(req.page - 1);
                    if (req.flags & network != 0 or (!std.mem.eql(u8, name, "ocr") and !std.mem.eql(u8, name, "ocr-copy"))) return false;
                    req.flags |= network;
                    continue;
                }
                if (req.page != 0 or a[0] == 0) return false;
                req.page = (index(a, names) orelse return false) + 1;
            },
            .record => {
                if (!features.record) return false;
                if (req.page == 0) {
                    req.page = (index(a, Words.init(&controls)) orelse return false) + 1;
                } else if (req.page <= 2 and eq(a, "--gif")) {
                    req.flags |= gif;
                } else if (req.page == 2 and eq(a, "--rect")) {
                    i += 1;
                    if (i == args.len or req.flags & region != 0) return false;
                    req.rect = rect(args[i]) orelse return false;
                    req.flags |= region;
                } else if (req.page == 2 and eq(a, "--out")) {
                    i += 1;
                    if (i == args.len or req.path != 0 or args[i][0] == 0 or args[i][0] == '-') return false;
                    req.path = @intCast(i);
                } else return false;
            },
            .capture, .pin => {
                if (req.verb == .pin or eq(a, "--out")) {
                    if (req.verb == .capture) i += 1;
                    if (i == args.len or req.path != 0 or args[i][0] == 0 or
                        (args[i][0] == '-' and args[i][1] == '-')) return false;
                    req.path = @intCast(i);
                } else if (eq(a, "--clip")) {
                    req.flags |= clip;
                } else if (eq(a, "--pin")) {
                    req.flags |= pin;
                } else if (eq(a, "--wait")) {
                    req.flags |= wait;
                } else if (eq(a, "--once")) {
                    req.flags |= once;
                } else if (eq(a, "--full")) {
                    req.flags |= full;
                } else if (eq(a, "--rect")) {
                    i += 1;
                    if (i == args.len or req.flags & region != 0) return false;
                    req.rect = rect(args[i]) orelse return false;
                    req.flags |= region;
                } else return false;
            },
            else => return false,
        }
    }
    if (req.verb == .select and req.flags & region == 0) return false;
    if (req.verb == .export_image and req.path == 0) return false;
    if (req.verb == .draw and req.draw.tool == 8 and req.path == 0) return false;
    if (features.record and req.verb == .record and req.page == 0) req.page = 1;
    if ((req.verb == .edit or req.verb == .pins) and req.page == 0) return false;
    if (req.flags & (full | region) == full | region or req.flags & (force_gdi | force_dxgi) == force_gdi | force_dxgi) return false;
    if (req.verb == .capture and req.path == 0 and req.flags & pin == 0) req.flags |= clip;
    return true;
}
