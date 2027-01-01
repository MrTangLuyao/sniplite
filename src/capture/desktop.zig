// One editor in physical desktop pixels. The native displays keep their own
// capture surfaces, color spaces and presentation layers for the whole session.
const std = @import("std");
const t = @import("../platform/platform.zig");
const hdr = @import("../graphics/hdr.zig");
const Rotation = @import("../graphics/transform.zig").Rotation;
const Rect = t.Rect;
const Point = t.Point;
const Display = t.Display;
const Allocator = std.mem.Allocator;

pub const SourceRange = enum {
    sdr,
    hdr,
    mixed,

    pub fn label(self: SourceRange) []const u8 {
        return switch (self) {
            .sdr => "SDR",
            .hdr => "HDR",
            .mixed => "HDR+SDR",
        };
    }
};

pub fn move(r: Rect, dx: i32, dy: i32) Rect {
    return .{ .left = r.left + dx, .top = r.top + dy, .right = r.right + dx, .bottom = r.bottom + dy };
}

pub fn bounds(list: *const t.DisplayList) Rect {
    var box = Rect{};
    for (list.displays[0..@intCast(list.count)]) |*d| box = box.unite(d.bounds);
    return box;
}

// The common case uses the original display without allocating a desktop.
pub fn containing(list: *const t.DisplayList, box: Rect) ?i32 {
    for (list.displays[0..@intCast(list.count)], 0..) |*d, i| {
        if (d.bounds.intersect(box).equals(box)) return @intCast(i);
    }
    return null;
}

pub fn valid(box: Rect) bool {
    const w = @as(i64, box.right) - box.left;
    const h = @as(i64, box.bottom) - box.top;
    return w > 0 and h > 0 and w <= 128 * 1024 * 1024 and h <= 128 * 1024 * 1024 and w * h <= 128 * 1024 * 1024;
}

pub fn copy_sdr(d: *const Display, r: Rect, dst: [*]u32, stride: usize, kind: hdr.Content) void {
    const pitch: usize = @intCast(d.stride_pixels);
    const first = @as(usize, @intCast(r.top)) * pitch + @as(usize, @intCast(r.left));
    const src = d.pixels_bgra.? + first;
    const w: usize = @intCast(r.width());
    const h: usize = @intCast(r.height());
    if (w == pitch and w == stride) {
        @memcpy(dst[0 .. w * h], src[0 .. w * h]);
    } else {
        for (0..h) |y| @memcpy(dst[y * stride ..][0..w], src[y * pitch ..][0..w]);
    }
    if (kind != .ordinary) hdr.map_tile(d, r, dst, stride, false, kind);
}

pub const View = struct {
    list: t.DisplayList,
    bounds: Rect,
    platform: *const t.Platform,
    allocator: Allocator,
    controls: i32,
    background: []u32 = &.{},
    native: []u16 = &.{},
    native_area: Rect = .{},
    white: f32 = 0,

    pub fn deinit(self: *View) void {
        self.allocator.free(self.background);
        self.allocator.free(self.native);
        self.allocator.destroy(self);
    }

    pub fn screen(self: *const View, index: i32) Rect {
        return move(self.list.displays[@intCast(index)].bounds, -self.bounds.left, -self.bounds.top);
    }

    pub fn point(self: *const View, index: i32, xy: Point) Point {
        const b = self.screen(index);
        return .{ .x = xy.x + b.left, .y = xy.y + b.top };
    }

    pub fn at(self: *const View, xy: Point) ?i32 {
        for (0..@intCast(self.list.count)) |i| {
            if (self.screen(@intCast(i)).contains(xy.x, xy.y)) return @intCast(i);
        }
        return null;
    }

    pub fn global(self: *const View, r: Rect) Rect {
        return move(r, self.bounds.left, self.bounds.top);
    }

    pub fn includes(self: *const View, area: Rect) bool {
        for (0..@intCast(self.list.count)) |i| {
            if (!area.intersect(self.screen(@intCast(i))).is_empty()) return true;
        }
        return false;
    }

    fn map(self: *View, index: i32, rect: Rect, comptime native: bool) ?*Display {
        const d = &self.list.displays[@intCast(index)];
        if (rect.right > d.pixel_width or rect.bottom > d.pixel_height) return null;
        // Native HDR exports can copy the frozen linear crop directly.
        // Converting an entire monitor to 8-bit here would discard the result.
        const need_bgra = !native or d.hdr_rgba16f == null;
        if ((need_bgra and d.pixels_bgra == null) or (d.is_hdr and d.hdr_rgba16f == null and self.platform.capture_map_cpu != null)) {
            const map_cpu = self.platform.capture_map_cpu orelse return null;
            if (!map_cpu(self.platform.context, index, d)) return null;
        }
        if (d.hdr_rgba16f != null and d.hdr_white == 0) d.hdr_white = hdr.reference_white;
        if ((!native or d.hdr_rgba16f == null) and (d.pixels_bgra == null or d.stride_pixels < d.pixel_width)) return null;
        if (d.hdr_rgba16f != null and d.hdr_stride_pixels < d.pixel_width) return null;
        return d;
    }

    // Skip clearing large contiguous crops when all of their pixels will
    // be overwritten. Require disjoint screens before counting coverage.
    fn covered(self: *const View, area: Rect) bool {
        var remaining = @as(i64, area.width()) * area.height();
        for (0..@intCast(self.list.count)) |i| {
            const part = self.screen(@intCast(i)).intersect(area);
            if (part.is_empty()) continue;
            for (0..i) |j| {
                if (!self.screen(@intCast(j)).intersect(part).is_empty()) return false;
            }
            remaining -= @as(i64, part.width()) * part.height();
        }
        return remaining == 0;
    }

    // Only the selected portions participate in the exposure calculation.
    // Empty parts of an L-shaped desktop are opaque black in both outputs.
    pub fn read(self: *View, area: Rect, dst: []u32, crop: ?hdr.Crop) bool {
        if (!valid(area)) return false;
        const w: usize = @intCast(area.width());
        if (dst.len != w * @as(usize, @intCast(area.height()))) return false;
        // Decide once for the entire selection. Only tiles with wide colors
        // need gamut compression if no tile contains highlights.
        var kinds: [t.MAX_DISPLAYS]hdr.Content = @splat(.ordinary);
        if (crop) |selection| {
            for (self.list.displays[0..@intCast(self.list.count)], 0..) |*panel, index| {
                if (!panel.is_hdr and panel.hdr_rgba16f == null) continue;
                const i: i32 = @intCast(index);
                const b = self.screen(i);
                const part = b.intersect(area);
                if (part.is_empty()) continue;
                const r = move(part, -b.left, -b.top);
                const d = self.map(i, r, false) orelse return false;
                kinds[index] = selection.inspect(d, r, b, false);
                if (kinds[index] == .highlights) {
                    @memset(&kinds, .highlights);
                    break;
                }
            }
        }
        if (!self.covered(area)) @memset(dst, 0xff000000);
        var any = false;
        for (0..@intCast(self.list.count)) |index| {
            const i: i32 = @intCast(index);
            const b = self.screen(i);
            const part = b.intersect(area);
            if (part.is_empty()) continue;
            const r = move(part, -b.left, -b.top);
            const d = self.map(i, r, false) orelse return false;
            const x: usize = @intCast(part.left - area.left);
            const y: usize = @intCast(part.top - area.top);
            copy_sdr(d, r, dst.ptr + y * w + x, w, kinds[index]);
            any = true;
        }
        return any;
    }

    // Only pixel-dependent tools (lens, mosaic etc.) need a random-access background.
    pub fn ensure_background(self: *View, display: *Display) bool {
        if (self.background.len != 0) return true;
        if (!valid(self.bounds)) return false;
        const area = Rect{ .right = self.bounds.width(), .bottom = self.bounds.height() };
        const count = @as(usize, @intCast(area.width())) * @as(usize, @intCast(area.height()));
        const pixels = self.allocator.alloc(u32, count) catch return false;
        if (!self.read(area, pixels, null)) {
            self.allocator.free(pixels);
            return false;
        }
        self.background = pixels;
        display.pixels_bgra = pixels.ptr;
        return true;
    }

    // The axis-aligned bounds of a rotated selection can reach a display
    // even if every selected pixel misses it. Test the two crop axes too.
    pub fn source_range(self: *const View, crop: Rect, rotation: Rotation) SourceRange {
        const area = rotation.bounds(crop, .{ .right = self.bounds.width(), .bottom = self.bounds.height() });
        var result: ?SourceRange = null;
        for (self.list.displays[0..@intCast(self.list.count)], 0..) |*d, i| {
            const b = self.screen(@intCast(i));
            if (area.intersect(b).is_empty()) continue;
            if (rotation.radians != 0 and !overlaps(crop, b, rotation)) continue;
            const part: SourceRange = if (d.is_hdr or d.hdr_rgba16f != null) .hdr else .sdr;
            if (result != null and result.? != part) return .mixed;
            result = part;
        }
        return result orelse .sdr;
    }

    fn overlaps(crop: Rect, b: Rect, rotation: Rotation) bool {
        const x: f32 = @floatFromInt(b.left + b.right - crop.left - crop.right);
        const y: f32 = @floatFromInt(b.top + b.bottom - crop.top - crop.bottom);
        const w: f32 = @floatFromInt(b.width());
        const h: f32 = @floatFromInt(b.height());
        const cw: f32 = @floatFromInt(crop.width());
        const ch: f32 = @floatFromInt(crop.height());
        return @abs(x * rotation.c + y * rotation.s) < cw + w * @abs(rotation.c) + h * @abs(rotation.s) and
            @abs(y * rotation.c - x * rotation.s) < ch + w * @abs(rotation.s) + h * @abs(rotation.c);
    }

    // HDR samples are already absolute scRGB. For SDR tiles use a common
    // reference white, matching the HDR monitor when all sources agree.
    pub fn linear(self: *View, area: Rect, pin: ?hdr.Crop) !Display {
        if (!valid(area)) return error.InvalidCrop;
        const w: usize = @intCast(area.width());
        const h: usize = @intCast(area.height());
        var single: ?struct { pixels: [*]const u16, stride: i32 } = null;
        var white: f32 = 0;
        if (!self.native_area.equals(area) or pin != null) {
            var extended = false;
            for (0..@intCast(self.list.count)) |index| {
                const i: i32 = @intCast(index);
                const b = self.screen(i);
                const part = b.intersect(area);
                if (part.is_empty()) continue;
                const r = move(part, -b.left, -b.top);
                const d = self.map(i, r, true) orelse return error.NoPixels;
                // A later overlapping display overwrites the earlier tile.
                single = null;
                const src = d.hdr_rgba16f orelse continue;
                if (part.equals(area)) {
                    const pitch: usize = @intCast(d.hdr_stride_pixels);
                    const first = @as(usize, @intCast(r.top)) * pitch + @as(usize, @intCast(r.left));
                    single = .{ .pixels = src + first * 4, .stride = d.hdr_stride_pixels };
                }
                if (white == 0) white = d.hdr_white else if (white != d.hdr_white) white = hdr.reference_white;
                if (pin != null and !extended) extended = pin.?.inspect(d, r, b, true) != .ordinary;
            }
            if (white <= 0 or (pin != null and !extended)) return error.NoHdr;
        }
        if (!self.native_area.equals(area)) {
            self.allocator.free(self.native);
            self.native = &.{};
            self.native_area = .{};
            // The frozen panel remains mapped for the session. Consumers
            // accept its original pitch, so a single tile needs no staging.
            if (single) |tile| return .{
                .pixel_width = area.width(),
                .pixel_height = area.height(),
                .is_hdr = true,
                .hdr_rgba16f = tile.pixels,
                .hdr_stride_pixels = tile.stride,
                .hdr_white = white,
            };
            const raw = try self.allocator.alloc(u16, w * h * 4);
            errdefer self.allocator.free(raw);
            const black = [4]u16{ 0, 0, 0, 0x3c00 };
            if (!self.covered(area)) @memset(@as([*][4]u16, @ptrCast(raw.ptr))[0 .. w * h], black);
            const lut = hdr.sdr_codes(white);
            for (self.list.displays[0..@intCast(self.list.count)], 0..) |*d, i| {
                const b = self.screen(@intCast(i));
                const part = b.intersect(area);
                if (part.is_empty()) continue;
                const left: usize = @intCast(part.left - b.left);
                const width: usize = @intCast(part.width());
                for (0..@intCast(part.height())) |y| {
                    const iy = @as(usize, @intCast(part.top - b.top)) + y;
                    const oy = @as(usize, @intCast(part.top - area.top)) + y;
                    const dx: usize = @intCast(part.left - area.left);
                    const row = raw[(oy * w + dx) * 4 ..][0 .. width * 4];
                    if (d.hdr_rgba16f) |src| {
                        const start = (iy * @as(usize, @intCast(d.hdr_stride_pixels)) + left) * 4;
                        @memcpy(row, src[start..][0..row.len]);
                    } else {
                        const start = iy * @as(usize, @intCast(d.stride_pixels)) + left;
                        hdr.expand_sdr(d.pixels_bgra.?[start..][0..width], row, &lut);
                    }
                }
            }
            self.native = raw;
            self.native_area = area;
            self.white = white;
        }
        return .{ .pixel_width = area.width(), .pixel_height = area.height(), .is_hdr = true, .hdr_rgba16f = self.native.ptr, .hdr_white = self.white, .hdr_stride_pixels = area.width() };
    }

    // Frequent updates (strokes and the magnifier) need only reach windows
    // touched by this patch. Hosts borrow the same contiguous backing store.
    pub fn patch(self: *const View, kind: t.LayerKind, frame: Rect, dirty: Rect, pixels: [*]const u32) void {
        const p = self.platform;
        for (0..@intCast(self.list.count)) |idx| {
            const i: i32 = @intCast(idx);
            const part = dirty.intersect(self.screen(i));
            if (part.is_empty()) continue;
            const target = p.layer_get.?(p.context, i, kind);
            p.layer_upload_dirty.?(p.context, target, move(part, -frame.left, -frame.top), pixels, frame.width(), frame.height(), frame.width());
        }
    }

    // Project a single layer tree into the native windows. The desktop itself
    // never moves. Bitmap layers retain their origin when a window clips them.
    pub fn layer(_: ?*anyopaque, _: i32, kind: t.LayerKind) callconv(.c) t.LayerHandle {
        return @intCast(@backingInt(kind));
    }

    pub fn box(ctx: ?*anyopaque, handle: t.LayerHandle, frame: Rect, opacity: u8, visible: bool) callconv(.c) void {
        const self: *View = @ptrCast(@alignCast(ctx.?));
        const p = self.platform;
        const kind: t.LayerKind = @fromBackingInt(@intCast(handle));
        for (0..@intCast(self.list.count)) |idx| {
            const i: i32 = @intCast(idx);
            const b = self.screen(i);
            const intersection = frame.intersect(b);
            const solid = handle >= @backingInt(t.LayerKind.dim_top) and handle < @backingInt(t.LayerKind.handles);
            const r = if (solid) intersection else frame;
            const show = visible and !intersection.is_empty();
            p.layer_set_box.?(p.context, p.layer_get.?(p.context, i, kind), if (show) move(r, -b.left, -b.top) else .{}, opacity, show);
        }
    }

    pub fn upload(ctx: ?*anyopaque, handle: t.LayerHandle, dirty: Rect, pixels: [*]const u32, w: i32, h: i32, stride: i32) callconv(.c) void {
        const self: *View = @ptrCast(@alignCast(ctx.?));
        const p = self.platform;
        const kind: t.LayerKind = @fromBackingInt(@intCast(handle));
        for (0..@intCast(self.list.count)) |idx| {
            const target = p.layer_get.?(p.context, @intCast(idx), kind);
            p.layer_upload_dirty.?(p.context, target, dirty, pixels, w, h, stride);
        }
    }
};
