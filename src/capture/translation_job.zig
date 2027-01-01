// A single translation owns its OCR rows until all responses have arrived.
// The platform copies each outgoing request and handles sealed credentials.
const std = @import("std");
const types = @import("../platform/platform.zig");
const config = @import("../core/config.zig");
const i18n = @import("../core/i18n.zig");
const codec = @import("provider.zig");
const tr = @import("translate.zig");
const Allocator = std.mem.Allocator;
const Text = []const u8;
const Mode = codec.Mode;

// Anonymous form state belongs to one overlay. Never store the page, cookies
// or the submitted text here. A failed exchange invalidates it without retry.
pub const BingForm = struct {
    path: [224]u8 = undefined,
    path_len: usize = 0,
    fields: [1024]u8 = undefined,
    fields_len: usize = 0,
    created: f64 = 0,
    number: u32 = 0,

    pub fn valid(self: *const BingForm, now: f64) bool {
        return self.path_len != 0 and now >= self.created and now - self.created < 240000;
    }

    fn after(page: Text, marker: Text) !Text {
        const i = std.mem.indexOf(u8, page, marker) orelse return error.BadReply;
        return page[i + marker.len ..];
    }

    fn quoted(value: Text) !Text {
        const i = std.mem.indexOfScalar(u8, value, '"') orelse return error.BadReply;
        if (i == 0 or i > 512) return error.BadReply;
        return value[0..i];
    }

    fn id(page: Text, marker: Text) !Text {
        const value = try quoted(try after(page, marker));
        for (value) |c| if (!std.ascii.isAlphanumeric(c) and c != '-' and c != '_' and c != '.') return error.BadReply;
        return value;
    }

    fn load(self: *BingForm, page: Text, now: f64) !void {
        if (page.len > 2 * 1024 * 1024) return error.BadReply;
        const ig = try id(page, "IG:\"");
        const iid = try id(page, "data-iid=\"");
        const params = try after(page, "params_AbusePreventionHelper");
        const array = std.mem.trimStart(u8, params, " \n\r\t");
        if (!std.mem.startsWith(u8, array, "=")) return error.BadReply;
        const pair = std.mem.trimStart(u8, array[1..], " \n\r\t");
        if (pair.len == 0 or pair[0] != '[') return error.BadReply;
        const comma = std.mem.indexOfScalar(u8, pair, ',') orelse return error.BadReply;
        const key = std.mem.trim(u8, pair[1..comma], " \n\r\t");
        if (key.len == 0 or key.len > 20) return error.BadReply;
        for (key) |c| if (!std.ascii.isDigit(c)) return error.BadReply;
        const rest = std.mem.trimStart(u8, pair[comma + 1 ..], " \n\r\t");
        if (rest.len == 0 or rest[0] != '"') return error.BadReply;
        const token = try quoted(rest[1..]);
        const path = try std.fmt.bufPrint(&self.path, "https://www.bing.com/ttranslatev3?isVertical=1&IG={s}&IID={s}", .{ ig, iid });
        var w = std.Io.Writer.fixed(&self.fields);
        try w.print("&key={s}&token=", .{key});
        try std.Uri.Component.formatEscaped(.{ .raw = token }, &w);
        self.path_len = path.len;
        self.fields_len = w.end;
        self.created = now;
        self.number = 0;
    }
};

pub const Job = struct {
    arena: std.heap.ArenaAllocator,
    result: tr.State,
    provider: config.TranslateProvider,
    mode: Mode,
    lang: config.Language,
    locale: i18n.Locale,
    target: u8,
    binding: [:0]const u8,
    model: [:0]const u8,
    key: [:0]const u8,
    rows: []const Text = &.{},
    rects: []const types.Rect = &.{},
    batch: usize = 0,

    pub fn init(allocator: Allocator, cfg: *const config.Config, form: *const BingForm, now: f64) !Job {
        var arena = std.heap.ArenaAllocator.init(allocator);
        errdefer arena.deinit();
        const a = arena.allocator();
        const key = cfg.active_key();
        const mode: Mode = switch (cfg.translate_provider) {
            .google => if (key.len == 0) .google_web else .google,
            .bing => if (key.len != 0) .azure else if (form.valid(now)) .bing_web else .bing_page,
            .deepl => .deepl,
            .memory => .memory,
            .deepseek, .siliconflow, .custom => .chat,
        };
        const lang = i18n.language(cfg.translate_target);
        return .{
            .mode = mode,
            .lang = if (lang == .system) cfg.active_language() else lang,
            .locale = .{ .language = cfg.active_language() },
            .target = cfg.translate_target,
            .provider = cfg.translate_provider,
            .binding = try a.dupeSentinel(u8, cfg.active_url(), 0),
            .model = try a.dupeSentinel(u8, cfg.active_model(), 0),
            .key = try a.dupeSentinel(u8, key, 0),
            .result = .init(allocator),
            .arena = arena,
        };
    }

    pub fn current(self: *const Job, cfg: *const config.Config) bool {
        return cfg.translate_target == self.target and cfg.active_language() == self.locale.language and
            cfg.translate_provider == self.provider and std.mem.eql(u8, cfg.active_url(), self.binding) and
            std.mem.eql(u8, cfg.active_model(), self.model) and std.mem.eql(u8, cfg.active_key(), self.key);
    }

    pub fn deinit(self: *Job) void {
        self.arena.deinit();
        self.result.deinit();
    }

    pub fn collect(self: *Job, size: types.Size, boxes: []const types.OcrBox, blob: [*]const u8) !void {
        const a = self.arena.allocator();
        const rects = try a.alloc(types.Rect, @min(boxes.len, 2048));
        const rows = try a.alloc(Text, rects.len);
        var n: usize = 0;
        var bytes: usize = 0;
        for (boxes) |box| {
            if (box.len == 0) continue;
            const end = @as(usize, box.offset) + box.len;
            if (end > 16 * 1024 * 1024) return error.BadInput;
            const rect = types.Rect.intersect(.{ .left = box.left, .top = box.top, .right = box.right, .bottom = box.bottom }, .{ .right = size.width, .bottom = size.height });
            if (rect.is_empty()) continue;
            const raw = std.mem.trim(u8, blob[box.offset..end], " \t\r\n");
            if (raw.len == 0) continue;
            bytes += raw.len;
            if (bytes > 32768 or n == rects.len) return error.TooLong;
            if (!std.unicode.utf8ValidateSlice(raw) or std.mem.indexOfScalar(u8, raw, 0) != null) return error.BadInput;
            const row = try a.dupe(u8, raw);
            for (row) |*c| {
                if (c.* == '\n' or c.* == '\r') c.* = ' ';
            }
            rows[n] = row;
            rects[n] = rect;
            n += 1;
        }
        if (n == 0) return error.NoText;
        // Validate the entire selection before sharing any part with a service.
        const mode = if (self.mode == .bing_page) .bing_web else self.mode;
        var at: usize = 0;
        while (at < n) at += try codec.batchSize(mode, rows[at..n]);
        self.rows = rows[0..n];
        self.rects = rects[0..n];
    }

    // Only one batch in flight. A short-lived arena releases the encoded
    // body immediately after the host has taken its copy.
    pub fn request(self: *Job, a: Allocator, form: *BingForm) !types.HttpRequest {
        const rows = self.rows[self.result.lines.items.len..];
        const target = codec.language(self.mode, self.lang);
        const url: [:0]const u8 = switch (self.mode) {
            .google_web => try std.fmt.allocPrintSentinel(a, "https://translate.google.com/translate_a/t?client=at&sl=auto&tl={s}", .{target}, 0),
            .azure => try std.fmt.allocPrintSentinel(a, "{s}?api-version=3.0&to={s}", .{ self.binding, target }, 0),
            .bing_page => "https://www.bing.com/translator",
            .bing_web => blk: {
                form.number += 1;
                break :blk try std.fmt.allocPrintSentinel(a, "{s}.{d}", .{ form.path[0..form.path_len], form.number }, 0);
            },
            else => self.binding,
        };
        self.batch = switch (self.mode) {
            .bing_page => 0,
            else => try codec.batchSize(self.mode, rows),
        };
        const body: Text = switch (self.mode) {
            .bing_page => "",
            .chat => try tr.chatBody(a, self.provider, self.model, self.locale, self.lang, rows[0..self.batch]),
            else => blk: {
                const encoded = try codec.encode(a, self.mode, target, rows[0..self.batch]);
                if (self.mode != .bing_web) break :blk encoded;
                break :blk try std.mem.concat(a, u8, &.{ encoded, form.fields[0..form.fields_len] });
            },
        };
        return .{
            .mode = @backingInt(self.mode),
            .binding = self.binding,
            .url = url,
            .key_hex = self.key,
            .region = if (self.mode == .azure) self.model else "",
            .body = body.ptr,
            .len = body.len,
        };
    }

    // Return false when the form or a partial batch requires another request.
    pub fn accept(self: *Job, body: Text, form: *BingForm, now: f64) !bool {
        if (self.mode == .bing_page) {
            try form.load(body, now);
            self.mode = .bing_web;
            return false;
        }
        const a = self.result.allocator;
        const lines = &self.result.lines;
        const rects = self.rects[lines.items.len..][0..self.batch];
        if (self.mode == .chat) {
            try tr.applyAnswer(&self.result, rects, body);
            return lines.items.len == self.rects.len;
        }
        try lines.ensureUnusedCapacity(a, self.batch);
        const out = try a.alloc(Text, self.batch);
        defer a.free(out);
        try codec.decode(a, self.mode, body, out);
        for (out, rects) |text, rect| lines.appendAssumeCapacity(.{ .text = text, .rect = rect });
        return lines.items.len == self.rects.len;
    }
};
