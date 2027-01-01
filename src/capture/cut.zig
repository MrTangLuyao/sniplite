const std = @import("std");
const types = @import("../platform/platform.zig");
const desktop = @import("desktop.zig");
const Allocator = std.mem.Allocator;
const Rect = types.Rect;
const Size = types.Size;
const Linear = [4]u16;

pub const Band = struct {
    rows: bool,
    first: usize,
    last: usize,
    before: Size,

    // Convert preview edges to source pixels once. Round outwards so no
    // pixel in the user's selection survives a cut on a scaled pin.
    pub fn init(size: Size, selection: Rect, band: Rect) ?Band {
        if (selection.is_empty() or band.is_empty() or !band.intersect(selection).equals(band)) return null;
        const rows = band.width() == selection.width();
        if (!rows and band.height() != selection.height()) return null;
        const extent: usize = @intCast(if (rows) selection.height() else selection.width());
        const start: usize = @intCast(if (rows) band.top - selection.top else band.left - selection.left);
        const end: usize = @intCast(if (rows) band.bottom - selection.top else band.right - selection.left);
        const axis: usize = @intCast(if (rows) size.height else size.width);
        const first = start * axis / extent;
        const last = (end * axis + extent - 1) / extent;
        if (last <= first or last - first >= axis) return null;
        return .{ .rows = rows, .first = first, .last = last, .before = size };
    }

    pub fn after(self: Band) Size {
        var size = self.before;
        const delta: i32 = @intCast(self.last - self.first);
        if (self.rows) size.height -= delta else size.width -= delta;
        return size;
    }

    pub fn count(self: Band) usize {
        return (self.last - self.first) * @as(usize, @intCast(if (self.rows) self.before.width else self.before.height));
    }

    // Horizontal strips are a single contiguous run. Vertical strips move
    // each row toward the front on cut, and toward the back on undo.
    fn move(self: Band, comptime T: type, data: []T, saved: ?[]T, restore: bool) void {
        const bytes = std.mem.sliceAsBytes;
        self.move_bytes(bytes(data), if (saved) |s| bytes(s) else null, restore, @sizeOf(T));
    }

    fn move_bytes(self: Band, data: []u8, saved: ?[]u8, restore: bool, stride: usize) void {
        const w: usize = @intCast(self.before.width);
        const h: usize = @intCast(self.before.height);
        // Treat a horizontal cut as one row of scanlines. For columns,
        // each surviving suffix is contiguous with the next row's prefix.
        // Only the first prefix stays put, even when restoring in reverse.
        const lines = if (self.rows) 1 else h;
        const unit = if (self.rows) w * stride else stride;
        const row_bytes = unit * (if (self.rows) h else w);
        const first = self.first * unit;
        const last = self.last * unit;
        const gap = last - first;
        const width = row_bytes - gap;
        for (0..lines) |i| {
            const y = if (restore) lines - i - 1 else i;
            const length = if (y + 1 == lines) width - first else width;
            const at = y * row_bytes + first;
            const strip = data[at..][0..gap];
            const original = data[at + gap ..][0..length];
            const compact = data[y * width + first ..][0..length];
            if (restore) {
                @memmove(original, compact);
                @memcpy(strip, saved.?[y * gap ..][0..gap]);
            } else {
                if (saved) |dest| @memcpy(dest[y * gap ..][0..gap], strip);
                @memmove(compact, original);
            }
        }
    }

    // Collapse points inside the strip to its leading edge and shift later points by the strip width.
    fn project(self: Band, value: i32) i32 {
        const start: i32 = @intCast(self.first);
        const end: i32 = @intCast(self.last);
        return value - (std.math.clamp(value, start, end) - start);
    }
};

pub const Panel = struct { rect: Rect, hdr: bool };

pub const Raster = struct {
    pixels: []u32,
    size: Size,
    scaled: []u32 = &.{},
    linear: []Linear = &.{},
    white: f32 = 0,
    panels: []Panel = &.{},

    pub fn deinit(self: Raster, allocator: Allocator) void {
        allocator.free(self.pixels);
        allocator.free(self.scaled);
        allocator.free(self.linear);
        allocator.free(self.panels);
    }

    pub fn source_range(self: Raster) desktop.SourceRange {
        if (self.linear.len == 0) return .sdr;
        if (self.panels.len == 0) return .hdr;
        var hdr = false;
        var sdr = false;
        for (self.panels) |p| {
            if (p.rect.is_empty()) continue;
            if (p.hdr) hdr = true else sdr = true;
        }
        return if (!hdr) .sdr else if (sdr) .mixed else .hdr;
    }

    pub fn display(self: Raster) types.Display {
        return .{
            .pixel_width = self.size.width,
            .pixel_height = self.size.height,
            .pixels_bgra = self.pixels.ptr,
            .stride_pixels = self.size.width,
            .is_hdr = self.linear.len != 0,
            .hdr_white = self.white,
            .hdr_rgba16f = if (self.linear.len == 0) null else @ptrCast(self.linear.ptr),
            .hdr_stride_pixels = self.size.width,
        };
    }

    pub fn preview(self: Raster, frame: Rect) void {
        if (self.scaled.len == 0) return;
        const w: usize = @intCast(frame.width());
        const h: usize = @intCast(frame.height());
        const iw: usize = @intCast(self.size.width);
        const ih: usize = @intCast(self.size.height);
        for (0..h) |y| {
            const row = self.pixels[y * ih / h * iw ..];
            for (0..w) |x| self.scaled[y * w + x] = row[x * iw / w];
        }
    }

    pub fn remove(self: *Raster, band: Band, delta: ?*Delta) void {
        band.move(u32, self.pixels, if (delta) |d| d.pixels else null, false);
        if (self.linear.len != 0) band.move(Linear, self.linear, if (delta) |d| d.linear else null, false);
        if (delta) |d| @memcpy(d.panels, self.panels);
        for (self.panels) |*panel| {
            const r = &panel.rect;
            if (band.rows) {
                r.top = band.project(r.top);
                r.bottom = band.project(r.bottom);
            } else {
                r.left = band.project(r.left);
                r.right = band.project(r.right);
            }
        }
        self.size = band.after();
    }
};

// Crossing strokes change a small part of the retained pixels. Swap only
// differing blocks, with no re-render or allocation during undo and redo.
fn Changes(comptime T: type) type {
    return struct {
        const Block = struct { start: usize, data: [16]T };
        blocks: std.ArrayList(Block) = .empty,

        fn capture(self: *@This(), a: Allocator, previous: []const T, rendered: []const T) !void {
            const V = @Vector(16, if (T == u32) u32 else u64);
            var i: usize = 0;
            while (i + 16 <= rendered.len) : (i += 16) {
                const old: V = @bitCast(previous[i..][0..16].*);
                const new: V = @bitCast(rendered[i..][0..16].*);
                if (@reduce(.Or, old != new)) {
                    const block = try self.blocks.addOne(a);
                    block.* = .{ .start = i, .data = @bitCast(new) };
                }
            }
            if (i < rendered.len and !std.mem.eql(T, previous[i..rendered.len], rendered[i..])) {
                const block = try self.blocks.addOne(a);
                block.start = i;
                @memcpy(block.data[0 .. rendered.len - i], rendered[i..]);
            }
        }

        fn toggle(self: @This(), pixels: []T) void {
            for (self.blocks.items) |*block| {
                const dst = pixels[block.start..][0..@min(16, pixels.len - block.start)];
                for (dst, 0..) |*v, i| std.mem.swap(T, v, &block.data[i]);
            }
        }

        fn bytes(self: @This()) usize {
            return self.blocks.capacity * @sizeOf(Block);
        }
    };
}

// Subsequent cuts share a single backing store. Only the removed rows or
// columns and the old panel boundaries travel on the history stacks.
pub const Delta = struct {
    band: Band,
    pixels: []u32,
    linear: []Linear,
    panels: []Panel,
    paint: Changes(u32) = .{},
    light: Changes(Linear) = .{},

    pub fn init(a: Allocator, raster: Raster, band: Band) !Delta {
        const pixels = try a.alloc(u32, band.count());
        errdefer a.free(pixels);
        const linear = try a.alloc(Linear, if (raster.linear.len == 0) 0 else band.count());
        errdefer a.free(linear);
        return .{ .band = band, .pixels = pixels, .linear = linear, .panels = try a.alloc(Panel, raster.panels.len) };
    }

    pub fn paint_bytes(self: Delta) usize {
        return self.paint.bytes() + self.light.bytes();
    }

    pub fn capture(self: *Delta, a: Allocator, current: Raster, rendered: Raster) !void {
        const n: usize = @intCast(current.size.width * current.size.height);
        try self.paint.capture(a, current.pixels, rendered.pixels[0..n]);
        if (rendered.linear.len != 0)
            try self.light.capture(a, current.linear, rendered.linear[0..n]);
    }

    pub fn toggle(self: Delta, raster: *Raster) void {
        const n: usize = @intCast(raster.size.width * raster.size.height);
        self.paint.toggle(raster.pixels[0..n]);
        if (self.light.blocks.items.len != 0) self.light.toggle(raster.linear[0..n]);
    }

    pub fn deinit(self: Delta, a: Allocator) void {
        var paint = self.paint.blocks;
        var light = self.light.blocks;
        paint.deinit(a);
        light.deinit(a);
        a.free(self.pixels);
        a.free(self.linear);
        a.free(self.panels);
    }

    pub fn restore(self: Delta, raster: *Raster) void {
        self.band.move(u32, raster.pixels, self.pixels, true);
        if (self.linear.len != 0) self.band.move(Linear, raster.linear, self.linear, true);
        @memcpy(raster.panels, self.panels);
        raster.size = self.band.before;
    }
};
