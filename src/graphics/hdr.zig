//
// hdr.zig
//
// Export linear scRGB as RGB16 PNG with full-range BT.2020 / ST 2084.
// Only the HDR export path allocates a transfer table and a deflate window.
//

const std = @import("std");
const Rotation = @import("transform.zig").Rotation;
const types = @import("../platform/platform.zig");
const Deflate = @import("deflate.zig");
const Buffer = std.ArrayList(u8);
const Rgb = @Vector(3, f32);
pub const reference_white = 203.0 / 80.0;

// Use the top eight mantissa bits and interpolate the remaining fraction.
// A linear table undersamples the dark end of the PQ curve.
const Pq = struct {
    const low = 127 - 34;
    const high = 127 + 7;
    values: [(high - low) * 256 + 1]f32,

    fn init(self: *Pq) void {
        for (&self.values, 0..) |*value, i| {
            const bits: u32 = @intCast((low * 256 + i) << 15);
            const linear: f32 = @bitCast(bits);
            const l = @exp2(@log2(@as(f64, linear) / 125.0) * (2610.0 / 16384.0));
            const e = (3424.0 / 4096.0 + 2413.0 / 128.0 * l) / (1.0 + 2392.0 / 128.0 * l);
            value.* = @floatCast(65535.0 * @exp2(@log2(e) * (2523.0 / 32.0)));
        }
    }

    inline fn encode(self: *const Pq, linear: f32) u16 {
        if (!(linear >= 0x1p-34)) return 0;
        if (linear >= 125.0) return 65535;
        const bits: u32 = @bitCast(linear);
        const idx = (bits >> 15) - low * 256;
        const t = @as(f32, @floatFromInt(bits & 32767)) / 32768.0;
        const a = self.values[idx];
        return @intFromFloat(a + t * (self.values[idx + 1] - a) + 0.5);
    }
};

fn linearize(v: f32) f32 {
    if (v <= 0.04045) return v / 12.92;
    return @exp2(@log2((v + 0.055) / 1.055) * 2.4);
}

pub fn sdr_codes(white: f32) [256]u16 {
    var table: [256]u16 = undefined;
    for (&table, 0..) |*code, i| {
        const value = linearize(@as(f32, @floatFromInt(i)) / 255.0);
        code.* = @bitCast(@as(f16, @floatCast(value * white)));
    }
    return table;
}

pub fn expand_sdr(row: []const u32, dst: []u16, lut: *const [256]u16) void {
    for (row, 0..) |px, x| {
        inline for (0..3) |c| dst[4 * x + c] = lut[(px >> (16 - c * 8)) & 255];
        dst[4 * x + 3] = 0x3c00;
    }
}

pub const Content = enum { ordinary, wide, highlights };

inline fn classify(code: u16, high: u16, negative: u16) Content {
    if (code > high and code < 0x7c00) return .highlights;
    if (code > negative and code < 0xfc00) return .wide;
    return .ordinary;
}

fn valid_region(disp: *const types.Display, box: types.Rect) bool {
    return disp.hdr_rgba16f != null and disp.hdr_white > 0 and std.math.isFinite(disp.hdr_white) and
        !box.is_empty() and disp.hdr_stride_pixels >= disp.pixel_width and box.left >= 0 and box.top >= 0 and
        box.right <= disp.pixel_width and box.bottom <= disp.pixel_height;
}

// Only inspect the crop. Gamut compression alone must not turn on the
// highlight curve. A pin can stop at either kind of extended pixel.
fn content(disp: *const types.Display, box: types.Rect, stop_on_wide: bool) Content {
    const pixels = disp.hdr_rgba16f.?;
    const high: u16 = @bitCast(@as(f16, @floatCast(disp.hdr_white * 1.005)));
    const negative: u16 = @bitCast(@as(f16, @floatCast(-0.002 * disp.hdr_white)));
    const pitch: usize = @intCast(disp.hdr_stride_pixels);
    const width: usize = @intCast(box.width());
    const V = @Vector(8, u16);
    const limit = V{ high, high, high, 65535, high, high, high, 65535 };
    var found: Content = .ordinary;
    for (@intCast(box.top)..@intCast(box.bottom)) |y| {
        const row = pixels[(y * pitch + @as(usize, @intCast(box.left))) * 4 ..];
        var x: usize = 0;
        while (x < width) : (x += 2) {
            const p = row[x * 4 ..];
            const v: V = if (x + 1 < width) p[0..8].* else .{ p[0], p[1], p[2], 0, 0, 0, 0, 0 };
            if (!@reduce(.Or, v > limit)) continue;
            inline for (.{ 0, 1, 2, 4, 5, 6 }) |c| {
                switch (classify(v[c], high, negative)) {
                    .highlights => return .highlights,
                    .wide => found = .wide,
                    .ordinary => {},
                }
            }
            if (stop_on_wide and found == .wide) return .wide;
        }
    }
    return found;
}

// A rotated crop's bounding box also contains four unselected corners.
// Clip the scan to the selected pixel centers, preserving the SIMD row loop.
pub const Crop = struct {
    rect: types.Rect,
    rotation: Rotation = .{},

    pub fn inspect(self: Crop, disp: *const types.Display, box: types.Rect, tile: types.Rect, for_pin: bool) Content {
        if (!valid_region(disp, box)) return .ordinary;
        const c: f64 = self.rotation.c;
        const s: f64 = self.rotation.s;
        if (c == 0 or s == 0) return content(disp, box, for_pin);

        const half_w = @as(f64, @floatFromInt(self.rect.width())) * 0.5;
        const half_h = @as(f64, @floatFromInt(self.rect.height())) * 0.5;
        const cx = @as(f64, @floatFromInt(self.rect.left - tile.left)) + half_w - 0.5;
        const cy = @as(f64, @floatFromInt(self.rect.top - tile.top)) + half_h - 0.5;
        const dx = half_w / @abs(c);
        const dy = half_h / @abs(s);
        var found: Content = .ordinary;
        var row = box;
        while (row.top < box.bottom) : (row.top += 1) {
            // Intersect both pairs of parallel edges with this source row.
            const y = @as(f64, @floatFromInt(row.top)) - cy;
            const a = cx - y * (s / c);
            const b = cx + y * (c / s);
            const left = @max(@as(f64, @floatFromInt(box.left)), @ceil(@max(a - dx, b - dy)));
            const right = @min(@as(f64, @floatFromInt(box.right)), @floor(@min(a + dx, b + dy)) + 1);
            if (left >= right) continue;
            row.left = @intFromFloat(left);
            row.right = @intFromFloat(right);
            row.bottom = row.top + 1;
            const kind = content(disp, row, for_pin);
            if (kind == .highlights or (for_pin and kind == .wide)) return kind;
            if (kind == .wide) found = kind;
        }
        return found;
    }
};

pub fn range(disp: *const types.Display, box: types.Rect) Content {
    return if (valid_region(disp, box)) content(disp, box, false) else .ordinary;
}

pub fn extended(disp: *const types.Display, box: types.Rect, include_wide: bool) bool {
    if (!valid_region(disp, box)) return false;
    const kind = content(disp, box, include_wide);
    return kind == .highlights or (include_wide and kind == .wide);
}

// Move out-of-gamut colors toward neutral at constant linear luminance.
// This affects only the SDR rendition. Native HDR retains signed samples.
fn compress_gamut(px: [*]const u16) Rgb {
    var rgb: Rgb = undefined;
    inline for (0..3) |c| {
        rgb[c] = if ((px[c] & 0x7fff) < 0x7c00) @floatCast(@as(f16, @bitCast(px[c]))) else 0;
    }
    const low = @reduce(.Min, rgb);
    if (low >= 0) return rgb;
    const luma = @reduce(.Add, rgb * Rgb{ 0.2126, 0.7152, 0.0722 });
    if (luma <= 0) return @splat(0);
    return (rgb - @as(Rgb, @splat(low))) * @as(Rgb, @splat(luma / (luma - low)));
}

const Mapping = struct {
    src: ?[*]const u16,
    pitch: usize,
    dst: [*]u32,
    stride: usize,
    width: usize,
    height: usize,
    white: f32,
    shoulder: bool,
    fill: bool,
    codes: [4097]u8 = undefined,
    next: std.atomic.Value(usize) = .init(0),

    fn rows(self: *const Mapping, start: usize, end: usize) void {
        const knee = 0.75;
        const white = self.white;
        const threshold: u16 = if (self.shoulder) @bitCast(@as(f16, @floatCast(knee * white))) else 0x7fff;
        const U = @Vector(4, u32);
        const F = @Vector(4, f32);
        for (start..end) |y| {
            const row = if (self.src) |src| src[y * self.pitch * 4 ..] else null;
            const dst = self.dst[y * self.stride ..];
            for (0..self.width) |x| {
                // Mixed SDR tiles already have BGRA pixels. Expand just
                // the bright samples, without a full linear desktop copy.
                var sample: [4]u16 = undefined;
                const px = if (row) |p| p[x * 4 ..] else blk: {
                    const code = dst[x];
                    if (code & 0xff <= 224 and (code >> 8) & 0xff <= 224 and (code >> 16) & 0xff <= 224) continue;
                    const lut = comptime table: {
                        @setEvalBranchQuota(5000);
                        break :table sdr_codes(1);
                    };
                    inline for (0..3) |c| sample[c] = lut[(code >> (16 - 8 * c)) & 255];
                    sample[3] = 0x3c00;
                    break :blk sample[0..].ptr;
                };
                const max_code = @max(px[0], px[1], px[2]);
                if (!self.fill and max_code <= threshold) continue;
                var rgb: F = undefined;
                var peak: f32 = undefined;
                if (max_code >= 0x7c00) {
                    const mapped = compress_gamut(px);
                    peak = @reduce(.Max, mapped);
                    rgb = .{ mapped[0], mapped[1], mapped[2], 0 };
                } else {
                    // Half subnormals lie below the first SDR table step.
                    const raw: @Vector(4, u16) = px[0..4].*;
                    const bits = (@as(U, @intCast(raw)) << @splat(13)) + @as(U, @splat(0x38000000));
                    rgb = @bitCast(bits);
                    rgb[3] = 0;
                    peak = @bitCast(@max(bits[0], bits[1], bits[2]));
                }
                var gain: f32 = undefined;
                if (self.shoulder and peak > knee * white) {
                    // Keep the same fixed curve regardless of the crop's peak.
                    const d = peak + (1.0 - 2.0 * knee) * white;
                    gain = (d - (1.0 - knee) * (1.0 - knee) * white) / (d * peak);
                } else gain = 1.0 / @max(peak, white);
                const linear = rgb * @as(F, @splat(gain * 4096.0)) + @as(F, @splat(0.5));
                const indices: @Vector(4, i32) = @intFromFloat(linear);
                var bgra: u32 = 0xff000000;
                inline for (0..3) |c| {
                    const k: usize = @intCast(indices[c]);
                    bgra |= @as(u32, self.codes[k]) << (16 - c * 8);
                }
                dst[x] = bgra;
            }
        }
    }

    fn drain(self: *Mapping) void {
        while (true) {
            const y = self.next.fetchAdd(16, .monotonic);
            if (y >= self.height) return;
            self.rows(y, @min(y + 16, self.height));
        }
    }

    fn run(self: *Mapping) void {
        // Borrow system workers for large exports only. All reads complete
        // before the platform can unmap the original frame.
        const helpers = @min(self.width * self.height / (512 * 1024), self.height / 16, 7);
        if (helpers != 0) switch (@import("builtin").os.tag) {
            .windows => {
                const n = @min(helpers, windows.GetActiveProcessorCount(0xffff) -| 1);
                if (n != 0) {
                    if (windows.CreateThreadpoolWork(windows.worker, self, null)) |work| {
                        defer windows.CloseThreadpoolWork(work);
                        for (0..n) |_| windows.SubmitThreadpoolWork(work);
                        self.drain();
                        windows.WaitForThreadpoolWorkCallbacks(work, 1);
                        return;
                    }
                }
            },
            .macos => return apple.dispatch_apply_f(helpers + 1, null, self, apple.worker),
            else => {},
        };
        self.rows(0, self.height);
    }

    const windows = struct {
        extern "kernel32" fn GetActiveProcessorCount(group: u16) callconv(.winapi) u32;
        extern "kernel32" fn CreateThreadpoolWork(callback: *const @TypeOf(worker), ctx: *Mapping, env: ?*anyopaque) callconv(.winapi) ?*anyopaque;
        extern "kernel32" fn SubmitThreadpoolWork(work: *anyopaque) callconv(.winapi) void;
        extern "kernel32" fn WaitForThreadpoolWorkCallbacks(work: *anyopaque, cancel: i32) callconv(.winapi) void;
        extern "kernel32" fn CloseThreadpoolWork(work: *anyopaque) callconv(.winapi) void;

        fn worker(_: *anyopaque, ctx: *Mapping, _: *anyopaque) callconv(.winapi) void {
            ctx.drain();
        }
    };

    const apple = struct {
        extern "c" fn dispatch_apply_f(n: usize, queue: ?*anyopaque, ctx: *Mapping, callback: *const @TypeOf(worker)) void;

        fn worker(ctx: *Mapping, _: usize) callconv(.c) void {
            ctx.drain();
        }
    };
};

pub fn map_sdr(disp: *const types.Display, box: types.Rect, dst: [*]u32, stride: usize, comptime fill: bool) void {
    map_tile(disp, box, dst, stride, fill, range(disp, box));
}

// A desktop crop uses one highlight curve, including both sides of a seam.
pub fn map_tile(disp: *const types.Display, box: types.Rect, dst: [*]u32, stride: usize, comptime fill: bool, kind: Content) void {
    if ((!fill and kind == .ordinary) or box.is_empty() or stride < box.width()) return;
    const linear = disp.hdr_rgba16f != null;
    if (linear and !valid_region(disp, box)) return;
    if (!linear and (fill or kind != .highlights)) return;
    const pitch: usize = if (linear) @intCast(disp.hdr_stride_pixels) else 0;
    var job = Mapping{
        .src = if (disp.hdr_rgba16f) |src| src + (@as(usize, @intCast(box.top)) * pitch + @as(usize, @intCast(box.left))) * 4 else null,
        .pitch = pitch,
        .dst = dst,
        .stride = stride,
        .width = @intCast(box.width()),
        .height = @intCast(box.height()),
        .white = if (linear) disp.hdr_white else 1,
        .shoulder = kind == .highlights,
        .fill = fill,
    };
    var start: usize = 0;
    for (0..255) |i| {
        const edge = linearize((@as(f32, @floatFromInt(i)) + 0.5) / 255.0);
        const end: usize = @intFromFloat(@ceil(edge * 4096.0));
        @memset(job.codes[start..end], @intCast(i));
        start = end;
    }
    @memset(job.codes[start..], 255);
    job.run();
}

// Source is premultiplied sRGB. Composite in linear light at SDR reference white.
fn composite(bg: Rgb, px: u32, white: f32) Rgb {
    const alpha = px >> 24;
    if (alpha == 0) return bg;
    const a: f32 = @floatFromInt(alpha);
    var rgb: Rgb = undefined;
    inline for (0..3) |c| {
        const channel: f32 = @floatFromInt((px >> (16 - c * 8)) & 255);
        rgb[c] = linearize(@min(1, channel / a));
    }
    const fg = rgb * @as(Rgb, @splat(white * (a / 255.0)));
    if (alpha == 255) return fg;
    return bg * @as(Rgb, @splat(1.0 - a / 255.0)) + fg;
}

inline fn convert(rgb: Rgb) Rgb {
    // Preserve negative channels until after the primary conversion.
    return @as(Rgb, @splat(rgb[0])) * Rgb{ 0.6274039, 0.0690973, 0.0163914 } +
        @as(Rgb, @splat(rgb[1])) * Rgb{ 0.3292830, 0.9195404, 0.0880133 } +
        @as(Rgb, @splat(rgb[2])) * Rgb{ 0.0433131, 0.0113623, 0.8955953 };
}

fn finish_chunk(alloc: std.mem.Allocator, out: *Buffer, offset: usize) !void {
    const bytes = out.items[offset..];
    if (bytes.len - 8 > 0x7fffffff) return error.TooLarge;
    std.mem.writeInt(u32, bytes[0..4], @intCast(bytes.len - 8), .big);
    const crc = std.hash.Crc32.hash(bytes[4..]);
    std.mem.writeInt(u32, try out.addManyAsArray(alloc, 4), crc, .big);
}

inline fn sample_rgb(pixels: [*]const u16, src: [*]const u16, pitch: usize, rect: types.Rect, full: types.Rect, rotation: Rotation, overlay: ?[]const u32, white: f32, x: usize, y: usize) Rgb {
    var rgb: Rgb = undefined;
    if (rotation.radians == 0) {
        inline for (0..3) |c| rgb[c] = @floatCast(@as(f16, @bitCast(src[x * 4 + c])));
    } else {
        const p = rotation.sample(rect, full, @intCast(x), @intCast(y));
        const idx = p.indices(pitch);
        inline for (0..3) |c| {
            var v: [4]f32 = undefined;
            inline for (0..4) |k| v[k] = @floatCast(@as(f16, @bitCast(pixels[idx[k] * 4 + c])));
            rgb[c] = p.interpolate(v);
        }
    }
    if (overlay) |layer| rgb = composite(rgb, layer[y * @as(usize, @intCast(rect.width())) + x], white);
    return rgb;
}

// A rotated crop only needs its sampled footprint. Its output rectangle
// can be wider than that footprint, especially after a quarter turn.
fn valid_source(disp: *const types.Display, rect: types.Rect, rotation: Rotation) bool {
    const full = types.Rect{ .right = disp.pixel_width, .bottom = disp.pixel_height };
    if (rect.is_empty() or disp.hdr_stride_pixels < disp.pixel_width) return false;
    if (rotation.radians == 0) return rect.intersect(full).equals(rect);
    return !rotation.bounds(rect, full).is_empty();
}

// Render edited HDR pins in display-linear RGB without a PNG round trip.
pub fn render_pin(dst: [*]u16, disp: *const types.Display, rect: types.Rect, rotation: Rotation, overlay: ?[]const u32) bool {
    const pixels = disp.hdr_rgba16f orelse return false;
    const full = types.Rect{ .right = disp.pixel_width, .bottom = disp.pixel_height };
    if (!valid_source(disp, rect, rotation)) return false;
    const width: usize = @intCast(rect.width());
    const height: usize = @intCast(rect.height());
    if (overlay) |layer| if (layer.len != width * height) return false;
    const pitch: usize = @intCast(disp.hdr_stride_pixels);
    const first = if (rotation.radians == 0) @as(usize, @intCast(rect.top)) * pitch + @as(usize, @intCast(rect.left)) else 0;
    // Windows consumes absolute scRGB. Apple EDR uses 1.0 for reference white.
    const native = disp.hdr_white > 0;
    const white = if (native) disp.hdr_white else reference_white;
    const scale: f32 = if (native) 1 else 1.0 / reference_white;
    for (0..height) |y| {
        const src = if (rotation.radians == 0) pixels[(first + y * pitch) * 4 ..] else pixels;
        if (native and rotation.radians == 0) {
            @memcpy(dst[y * width * 4 ..][0 .. width * 4], src[0 .. width * 4]);
            const marks = overlay orelse continue;
            for (marks[y * width ..][0..width], 0..) |px, x| {
                if (px >> 24 == 0) continue;
                const p = dst[(y * width + x) * 4 ..];
                var bg: Rgb = undefined;
                inline for (0..3) |c| bg[c] = @floatCast(@as(f16, @bitCast(p[c])));
                const rgb = composite(bg, px, white);
                inline for (0..3) |c| p[c] = @bitCast(@as(f16, @floatCast(rgb[c])));
                p[3] = @bitCast(@as(f16, 1));
            }
            continue;
        }
        for (0..width) |x| {
            const rgb = sample_rgb(pixels, src, pitch, rect, full, rotation, overlay, white, x, y);
            const p = dst[(y * width + x) * 4 ..];
            inline for (0..3) |c| p[c] = @bitCast(@as(f16, @floatCast(rgb[c] * scale)));
            p[3] = @bitCast(@as(f16, 1));
        }
    }
    return true;
}

pub fn encode(alloc: std.mem.Allocator, disp: *const types.Display, rect: types.Rect, rotation: Rotation, overlay: ?[]const u32) ![]u8 {
    const pixels = disp.hdr_rgba16f orelse return error.NoHdr;
    if (!valid_source(disp, rect, rotation)) return error.InvalidCrop;
    const width: usize = @intCast(rect.width());
    const height: usize = @intCast(rect.height());
    if (overlay) |layer| if (layer.len != width * height) return error.InvalidLayer;

    var out: Buffer = try .initCapacity(alloc, 64);
    defer out.deinit(alloc);
    try out.appendSlice(alloc, "\x89PNG\r\n\x1a\n");
    try out.appendSlice(alloc, "\x00\x00\x00\x00IHDR");
    std.mem.writeInt(u32, try out.addManyAsArray(alloc, 4), @intCast(width), .big);
    std.mem.writeInt(u32, try out.addManyAsArray(alloc, 4), @intCast(height), .big);
    try out.appendSlice(alloc, &.{ 16, 2, 0, 0, 0 });
    try finish_chunk(alloc, &out, 8);
    const cicp = out.items.len;
    try out.appendSlice(alloc, "\x00\x00\x00\x00cICP\x09\x10\x00\x01");
    try finish_chunk(alloc, &out, cicp);
    const idat = out.items.len;
    try out.appendSlice(alloc, "\x00\x00\x00\x00IDAT");

    const table = try alloc.create(Pq);
    defer alloc.destroy(table);
    table.init();
    const row = try alloc.alloc(u8, width * 6 + 1);
    defer alloc.free(row);
    const compressor = try alloc.create(Deflate);
    defer alloc.destroy(compressor);
    try compressor.init(alloc, &out);
    const pitch: usize = @intCast(disp.hdr_stride_pixels);
    const first = if (rotation.radians == 0) @as(usize, @intCast(rect.top)) * pitch + @as(usize, @intCast(rect.left)) else 0;

    const full = types.Rect{ .right = disp.pixel_width, .bottom = disp.pixel_height };
    const white = if (disp.hdr_white > 0) disp.hdr_white else reference_white;
    row[0] = 1; // PNG Sub, bytewise even for 16-bit samples.
    for (0..height) |y| {
        const src = if (rotation.radians == 0) pixels[(first + y * pitch) * 4 ..] else pixels;
        var previous: [6]u8 = @splat(0);
        var x: usize = 0;
        while (x < width) {
            const rgb = sample_rgb(pixels, src, pitch, rect, full, rotation, overlay, white, x, y);
            const wide = convert(rgb);
            var sample: [6]u8 = undefined;
            inline for (0..3) |c| std.mem.writeInt(u16, sample[2 * c ..][0..2], table.encode(wide[c]), .big);
            inline for (0..6) |c| row[1 + x * 6 + c] = sample[c] -% previous[c];
            previous = sample;
            x += 1;
            // Identical source texels produce zero Sub bytes. Skip PQ and
            // color conversion for flat UI runs without crossing rows.
            if (rotation.radians == 0 and overlay == null) {
                const texels: [*]align(2) const u64 = @ptrCast(src);
                const start = x;
                while (x < width and texels[x] == texels[start - 1]) x += 1;
                if (x != start) @memset(row[1 + start * 6 .. 1 + x * 6], 0);
            }
        }
        try compressor.write(row);
    }
    try compressor.finish();
    try finish_chunk(alloc, &out, idat);
    try out.appendSlice(alloc, "\x00\x00\x00\x00IEND\xae\x42\x60\x82");
    return out.toOwnedSlice(alloc);
}

// WIC supplies unmodified RGB16 codes. Expand backwards into the same allocation.
pub fn decode_pq(pixels: [*]u16, count: usize) void {
    var table: [4097]f32 = undefined;
    table[0] = 0;
    for (1..table.len) |i| {
        const code = @as(f64, @floatFromInt(i)) * 16.0 / 65535.0;
        const p = @exp2(@log2(code) * (32.0 / 2523.0));
        const l = (p - 3424.0 / 4096.0) / (2413.0 / 128.0 - 2392.0 / 128.0 * p);
        table[i] = @floatCast(125.0 * @exp2(@log2(l) * (16384.0 / 2610.0)));
    }
    var n = count;
    while (n != 0) {
        n -= 1;
        var wide: Rgb = undefined;
        inline for (0..3) |c| {
            const code = pixels[3 * n + c];
            const k = code >> 4;
            const f: f32 = @as(f32, @floatFromInt(code & 15)) / 16.0;
            wide[c] = table[k] + f * (table[k + 1] - table[k]);
        }
        const rgb = @as(Rgb, @splat(wide[0])) * Rgb{ 1.6604910, -0.1245505, -0.0181508 } +
            @as(Rgb, @splat(wide[1])) * Rgb{ -0.5876411, 1.1328999, -0.1005789 } +
            @as(Rgb, @splat(wide[2])) * Rgb{ -0.0728499, -0.0083494, 1.1187297 };
        inline for (0..3) |c| pixels[n * 4 + c] = @bitCast(@as(f16, @floatCast(rgb[c])));
        pixels[n * 4 + 3] = @bitCast(@as(f16, 1));
    }
}
