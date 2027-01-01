// An attached panel follows the latest revision. Detached requests retain
// their own destination even if another capture replaces the selection.
const std = @import("std");
const types = @import("../platform/platform.zig");
const table = @import("ocr_table.zig");
const commands = @import("../core/action.zig");
const CaptureReply = @import("output.zig").CaptureReply;

pub const Recognition = struct {
    job: ?struct {
        platform: *const types.Platform,
        reply: ?CaptureReply,
        scrolling: bool,
        copy: bool,
    } = null,

    pub fn submit(self: *Recognition, platform: *const types.Platform, dest: ?CaptureReply, px: [*]const u32, width: i32, height: i32, copy: bool, scrolling: bool) bool {
        const run = platform.ocr_recognize_async orelse return false;
        if (self.job != null) return false;
        var reply = dest;
        if (reply) |*r| {
            r.region.right = r.region.left + width;
            r.region.bottom = r.region.top + height;
        }
        self.job = .{ .platform = platform, .reply = reply, .scrolling = scrolling, .copy = copy };
        if (run(platform.context, px, width, height, width, recognition_done, self)) return true;
        self.job = null;
        return false;
    }

    fn recognition_done(text: [*]const u8, len: usize, ok: bool, ctx: ?*anyopaque) callconv(.c) void {
        const self: *Recognition = @ptrCast(@alignCast(ctx orelse return));
        const job = self.job orelse return;
        self.job = null;
        const p = job.platform;
        var action: commands.CaptureAction = .failure;
        if (ok and len > 0) {
            if (!job.copy and p.ocr_show_result != null) {
                p.ocr_show_result.?(p.context, text, len);
                action = .view;
            } else if (p.clipboard_write_text) |write| {
                if (write(p.context, text, len)) action = .text;
            }
        }
        if (job.reply) |r| _ = r.sink(r.ctx, r.display, r.region, null, null, 0, action, job.scrolling);
    }
};

pub const Panel = struct {
    open: bool = false,
    live: bool = false,
    visible: bool = false,
    busy: bool = false,
    copy_pending: bool = false,
    session: u64 = 0,
    revision: u64 = 0,

    pub fn dismiss(self: *Panel, platform: *const types.Platform, notify: bool) void {
        if (!self.open) return;
        // An outstanding read still owns its callback after the panel closes.
        self.open = false;
        self.live = false;
        self.visible = false;
        self.copy_pending = false;
        self.revision = 0;
        if (notify) {
            if (platform.ocr_panel) |panel| panel(platform.context, -1, .{}, null, 0);
        }
    }

    pub fn current(self: Panel, session: u64, revision: u64) bool {
        return self.session == session and self.revision == revision;
    }

    pub fn completed(self: *Panel, stable: bool, session: u64, revision: u64) enum { ignore, refresh, copy, show } {
        self.busy = false;
        if (!self.open) return .ignore;
        if (!stable) {
            self.revision = 0;
            return .ignore;
        }
        if (!self.current(session, revision)) return .refresh;
        if (!self.copy_pending) return .show;
        self.copy_pending = false;
        return .copy;
    }
};

// A result belongs to a single revision and recognizer configuration. A
// changed translation service or target can reuse these local coordinates.
pub const Stamp = struct {
    session: u64,
    revision: u64,
    engine: u8,
    language: u8,
    accurate: bool,
    preserve_table: bool,
};

// Native boxes and text are borrowed only until the callback returns.
// Keep the most recent panel result, never the input image.
pub const Lines = struct {
    stamp: Stamp,
    size: types.Size,
    boxes: []types.OcrBox,
    blob: []u8,
    text: []u8 = &.{},
    total: usize,

    // Retrying translation only needs the original rows. Defer table layout
    // until the user actually opens the text panel or requests a copy.
    pub fn retain(a: std.mem.Allocator, stamp: Stamp, size: types.Size, boxes: []const types.OcrBox, blob: [*]const u8, limit: usize) !Lines {
        if (boxes.len > 65536) return error.TooLarge;
        var end: usize = 0;
        var total: usize = 0;
        for (boxes) |b| {
            end = @max(end, @as(usize, b.offset) + b.len);
            total += b.len;
            if (end > limit or total > limit) return error.TooLarge;
        }
        const copy = try a.dupe(types.OcrBox, boxes);
        errdefer a.free(copy);
        const raw = try a.dupe(u8, blob[0..end]);
        errdefer a.free(raw);
        return .{
            .stamp = stamp,
            .size = size,
            .boxes = copy,
            .blob = raw,
            .total = total,
        };
    }

    pub fn init(a: std.mem.Allocator, stamp: Stamp, size: types.Size, boxes: []const types.OcrBox, blob: [*]const u8) !Lines {
        var lines = try retain(a, stamp, size, boxes, blob, 16 << 20);
        errdefer lines.deinit(a);
        _ = try lines.formatted(a);
        return lines;
    }

    pub fn formatted(self: *Lines, a: std.mem.Allocator) ![]const u8 {
        if (self.text.len == 0) self.text = try format(a, self.boxes, self.blob, self.total, self.stamp.preserve_table);
        return self.text;
    }

    pub fn deinit(self: Lines, a: std.mem.Allocator) void {
        a.free(self.boxes);
        a.free(self.blob);
        a.free(self.text);
    }

    fn format(a: std.mem.Allocator, boxes: []const types.OcrBox, raw: []const u8, total: usize, preserve: bool) ![]u8 {
        const windows = @import("builtin").os.tag == .windows;
        if (preserve and boxes.len > 1 and boxes.len <= 1024) {
            const entries = try a.alloc(table.OcrLine, boxes.len);
            defer a.free(entries);
            for (entries, boxes) |*e, b| e.* = .{
                .rect = .{ .left = b.left, .top = b.top, .right = b.right, .bottom = b.bottom },
                .text = raw[b.offset..][0..b.len],
            };
            const result = try table.format_ocr_output(a, entries);
            if (!windows or std.mem.indexOfScalar(u8, result, '\n') == null) return result;
            defer a.free(result);
            return std.mem.replaceOwned(u8, a, result, "\n", "\r\n");
        }
        const sep = if (windows) "\r\n" else "\n";
        const text = try a.alloc(u8, total + (boxes.len -| 1) * sep.len);
        var pos: usize = 0;
        for (boxes, 0..) |b, i| {
            if (i != 0) {
                @memcpy(text[pos..][0..sep.len], sep);
                pos += sep.len;
            }
            @memcpy(text[pos..][0..b.len], raw[b.offset..][0..b.len]);
            pos += b.len;
        }
        return text;
    }
};
