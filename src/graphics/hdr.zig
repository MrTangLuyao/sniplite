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
const Buffer = std.Io.Writer.Allocating;
const Rgb = @Vector(3, f32);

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

// A Windows screenshot already contains absolute scRGB, including any SDR
// windows. Only new marks need the captured monitor's SDR reference white.
// The macOS capture backend normalizes its reference white to 203 nits.
fn reference_white(disp: *const types.Display) f32 {
    return if (disp.hdr_white != 0) @as(f32, @floatFromInt(disp.hdr_white)) / 1000.0 else 203.0 / 80.0;
}

// The compact Windows build doesn't link __truncsfhf2. Round binary32 to
// binary16, ties to even. Near zero, adding 0.5 rounds at the half subnormal
// step (2^-24) and also handles rounding up to the first normal value.
pub fn half_bits(v: f32) u16 {
    const bits: u32 = @bitCast(v);
    const sign: u16 = @truncate((bits >> 16) & 0x8000);
    const mag = bits & 0x7fffffff;
    if (mag > 0x7f800000) return sign | 0x7e00;
    if (mag >= 0x477ff000) return sign | 0x7c00;
    if (mag < 0x38800000) {
        const shifted: u32 = @bitCast(@abs(v) + 0.5);
        return sign | @as(u16, @intCast(shifted - 0x3f000000));
    }
    const rounded = mag - 0x38000000 + 0xfff + ((mag >> 13) & 1);
    return sign | @as(u16, @intCast(rounded >> 13));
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
    return @as(Rgb, @splat(rgb[0])) * Rgb{ 0.627403896, 0.0690972894, 0.0163914389 } +
        @as(Rgb, @splat(rgb[1])) * Rgb{ 0.329283038, 0.919540395, 0.0880133079 } +
        @as(Rgb, @splat(rgb[2])) * Rgb{ 0.0433130657, 0.0113623156, 0.895595253 };
}

fn finish_chunk(out: *Buffer, offset: usize) !void {
    const bytes = out.written()[offset..];
    if (bytes.len - 8 > 0x7fffffff) return error.TooLarge;
    std.mem.writeInt(u32, bytes[0..4], @intCast(bytes.len - 8), .big);
    try out.writer.writeInt(u32, std.hash.Crc32.hash(bytes[4..]), .big);
}

inline fn sample_rgb(pixels: [*]const u16, src: [*]const u16, pitch: usize, rect: types.Rect, full: types.Rect, rotation: Rotation, overlay: ?[]const u32, white: f32, x: usize, y: usize) Rgb {
    var rgb: Rgb = undefined;
    if (rotation.radians == 0) {
        inline for (0..3) |c| rgb[c] = @floatCast(@as(f16, @bitCast(src[x * 4 + c])));
    } else {
        const p = rotation.sample(rect, full, @intCast(x), @intCast(y));
        const idx = p.indices(pitch);
        if (p.fx == 0 and p.fy == 0) {
            inline for (0..3) |c| rgb[c] = @floatCast(@as(f16, @bitCast(pixels[idx[0] * 4 + c])));
        } else inline for (0..3) |c| {
            var v: [4]f32 = undefined;
            inline for (0..4) |k| v[k] = @floatCast(@as(f16, @bitCast(pixels[idx[k] * 4 + c])));
            rgb[c] = p.interpolate(v);
        }
    }
    if (overlay) |layer| rgb = composite(rgb, layer[y * @as(usize, @intCast(rect.width())) + x], white);
    return rgb;
}

// Core Graphics uses display-linear RGB with SDR white at 1.
pub fn render_pin(dst: [*]u16, disp: *const types.Display, rect: types.Rect, rotation: Rotation, overlay: ?[]const u32) bool {
    return render(dst, disp, rect, rotation, overlay, 80.0 / 203.0);
}

// Windows scRGB uses absolute luminance, with 1.0 at 80 nits. Use a
// separate destination buffer. Desktop alpha is ignored by the swap chain.
pub fn render_scrgb(dst: [*]u16, disp: *const types.Display, rect: types.Rect, rotation: Rotation, overlay: ?[]const u32) bool {
    return render(dst, disp, rect, rotation, overlay, 1);
}

fn render(dst: [*]u16, disp: *const types.Display, rect: types.Rect, rotation: Rotation, overlay: ?[]const u32, comptime scale: f32) bool {
    const pixels = disp.hdr_rgba16f orelse return false;
    const full = types.Rect{ .right = disp.pixel_width, .bottom = disp.pixel_height };
    if (rect.is_empty() or !rect.intersect(full).equals(rect) or disp.hdr_stride_pixels < disp.pixel_width) return false;
    const width: usize = @intCast(rect.width());
    const height: usize = @intCast(rect.height());
    if (overlay) |layer| if (layer.len != width * height) return false;
    const pitch: usize = @intCast(disp.hdr_stride_pixels);
    const first = @as(usize, @intCast(rect.top)) * pitch + @as(usize, @intCast(rect.left));
    const white = reference_white(disp);
    for (0..height) |y| {
        const src = pixels[(first + y * pitch) * 4 ..];
        if (scale == 1 and rotation.radians == 0 and overlay == null) {
            @memcpy(dst[y * width * 4 ..][0 .. width * 4], src[0 .. width * 4]);
            continue;
        }
        for (0..width) |x| {
            const p = dst[(y * width + x) * 4 ..];
            if (scale == 1 and rotation.radians == 0 and overlay.?[y * width + x] >> 24 == 0) {
                p[0..4].* = src[x * 4 ..][0..4].*;
                continue;
            }
            const rgb = sample_rgb(pixels, src, pitch, rect, full, rotation, overlay, white, x, y);
            inline for (0..3) |c| {
                p[c] = if (scale == 1) half_bits(rgb[c]) else @bitCast(@as(f16, @floatCast(rgb[c] * scale)));
            }
            p[3] = @bitCast(@as(f16, 1));
        }
    }
    return true;
}

// A committed pin is already cropped, rotated and composited.
pub fn encode_scrgb(alloc: std.mem.Allocator, pixels: [*]const u16, width: i32, height: i32) ![]u8 {
    return encode(alloc, &.{
        .pixel_width = width,
        .pixel_height = height,
        .hdr_rgba16f = pixels,
        .hdr_stride_pixels = width,
    }, .{ .right = width, .bottom = height }, .{}, null);
}

pub fn encode(alloc: std.mem.Allocator, disp: *const types.Display, rect: types.Rect, rotation: Rotation, overlay: ?[]const u32) ![]u8 {
    const pixels = disp.hdr_rgba16f orelse return error.NoHdr;
    if (rect.left < 0 or rect.top < 0 or rect.right > disp.pixel_width or rect.bottom > disp.pixel_height or
        rect.is_empty() or disp.hdr_stride_pixels < disp.pixel_width) return error.InvalidCrop;
    const width: usize = @intCast(rect.width());
    const height: usize = @intCast(rect.height());
    if (overlay) |layer| if (layer.len != width * height) return error.InvalidLayer;

    var out: Buffer = .init(alloc);
    defer out.deinit();
    const w = &out.writer;
    try w.writeAll("\x89PNG\r\n\x1a\n");
    try w.writeAll("\x00\x00\x00\x00IHDR");
    try w.writeInt(u32, @intCast(width), .big);
    try w.writeInt(u32, @intCast(height), .big);
    try w.writeAll(&.{ 16, 2, 0, 0, 0 });
    try finish_chunk(&out, 8);
    const cicp = out.written().len;
    try w.writeAll("\x00\x00\x00\x00cICP\x09\x10\x00\x01");
    try finish_chunk(&out, cicp);
    const idat = out.written().len;
    try w.writeAll("\x00\x00\x00\x00IDAT");

    const table = try alloc.create(Pq);
    defer alloc.destroy(table);
    table.init();
    const row = try alloc.alloc(u8, width * 6 + 1);
    defer alloc.free(row);
    const compressor = try alloc.create(Deflate);
    defer alloc.destroy(compressor);
    try compressor.init(w);
    const pitch: usize = @intCast(disp.hdr_stride_pixels);
    const first = @as(usize, @intCast(rect.top)) * pitch + @as(usize, @intCast(rect.left));

    const full = types.Rect{ .right = disp.pixel_width, .bottom = disp.pixel_height };
    const white = reference_white(disp);
    row[0] = 1; // PNG Sub, bytewise even for 16-bit samples.
    for (0..height) |y| {
        const src = pixels[(first + y * pitch) * 4 ..];
        var previous: [6]u8 = @splat(0);
        var last_raw: u64 = 0;
        for (0..width) |x| {
            // Desktop rows often have long solid runs. Repeated samples
            // produce six zero Sub bytes without converting to PQ again.
            if (rotation.radians == 0 and overlay == null) {
                const raw: u64 = @bitCast(src[x * 4 ..][0..4].*);
                if (raw == last_raw) {
                    @memset(row[1 + x * 6 ..][0..6], 0);
                    continue;
                }
                last_raw = raw;
            }
            const rgb = sample_rgb(pixels, src, pitch, rect, full, rotation, overlay, white, x, y);
            const wide = convert(rgb);
            var sample: [6]u8 = undefined;
            inline for (0..3) |c| std.mem.writeInt(u16, sample[2 * c ..][0..2], table.encode(wide[c]), .big);
            inline for (0..6) |c| row[1 + x * 6 + c] = sample[c] -% previous[c];
            previous = sample;
        }
        try compressor.write(row);
    }
    try compressor.finish();
    try finish_chunk(&out, idat);
    try w.writeAll("\x00\x00\x00\x00IEND\xae\x42\x60\x82");
    return out.toOwnedSlice();
}

test "Windows scRGB pins keep highlights, negative channels and per-display SDR white" {
    const expect = std.testing.expect;
    // Two pixels per row plus one padding pixel.
    const pixels = [_]f16{
        -0.25, 1, 0.5, 1, 12.5, 12.5, 12.5, 1, 0, 0, 0, 0,
        0,     0, 0,   1, 2,    2,    2,    1, 0, 0, 0, 0,
    };
    const disp = types.Display{
        .pixel_width = 2,
        .pixel_height = 2,
        .hdr_rgba16f = @ptrCast(&pixels),
        .hdr_stride_pixels = 3,
        .hdr_white = 2000,
    };
    const box = types.Rect{ .right = 2, .bottom = 2 };
    var out: [16]u16 = undefined;
    try expect(render_scrgb(&out, &disp, box, .{}, null));
    const unmarked: [16]f16 = @bitCast(out);
    try std.testing.expectEqualSlices(f16, pixels[0..8], unmarked[0..8]);
    try std.testing.expectEqualSlices(f16, pixels[12..20], unmarked[8..16]);
    try expect(render_scrgb(&out, &disp, box, .{}, &.{ 0, 0, 0x80808080, 0xffff0000 }));
    const marked: [16]f16 = @bitCast(out);
    try std.testing.expectEqualSlices(f16, pixels[0..8], marked[0..8]);
    try expect(@abs(@as(f32, marked[8]) - 256.0 / 255.0) < 0.001);
    try std.testing.expectEqualSlices(f16, &.{ 2, 0, 0, 1 }, marked[12..16]);
    const turn = Rotation.from_angle(std.math.pi / 2.0, .{});
    try expect(render_scrgb(&out, &disp, box, turn, null));
    const rotated: [16]f16 = @bitCast(out);
    for ([_]usize{ 1, 4, 0, 3 }, 0..) |src, i| {
        try std.testing.expectEqualSlices(f16, pixels[src * 4 ..][0..4], rotated[i * 4 ..][0..4]);
    }
    try expect(!render_scrgb(&out, &disp, .{ .left = -1, .right = 1, .bottom = 1 }, .{}, null));
}

test "HDR PNG full-range BT.2100 PQ codes and Windows pin export" {
    const alloc = std.testing.allocator;
    const expect = std.testing.expect;
    // Black, 80 nits twice, a wide-gamut color, 1000 nits, a white mark
    // at 160 nits and the 10000-nit ceiling. Reference codes use BT.2100
    // table 4 and the BT.709 to BT.2020 linear-light conversion.
    const pixels = [_]f16{
        0,     0,   0,   1, 1,    1,    1,    1, 1, 1, 1, 1,
        -0.25, 1,   0.5, 1, 12.5, 12.5, 12.5, 1, 0, 0, 0, 1,
        125,   125, 125, 1,
    };
    const disp = types.Display{
        .pixel_width = 7,
        .pixel_height = 1,
        .hdr_rgba16f = @ptrCast(&pixels),
        .hdr_stride_pixels = 7,
        .hdr_white = 2000,
    };
    const area = types.Rect{ .right = 7, .bottom = 1 };
    const marks = [_]u32{ 0, 0, 0, 0, 0, 0xffffffff, 0 };
    const png = try encode(alloc, &disp, area, .{}, &marks);
    defer alloc.free(png);
    var pin: [pixels.len]u16 = undefined;
    try expect(render_scrgb(&pin, &disp, area, .{}, &marks));
    const saved = try encode_scrgb(alloc, &pin, 7, 1);
    defer alloc.free(saved);
    try std.testing.expectEqualSlices(u8, png, saved);
    try std.testing.expectEqualSlices(u8, &.{ 16, 2 }, png[24..26]);
    try std.testing.expectEqualStrings("cICP\x09\x10\x00\x01", png[37..45]);
    try std.testing.expectEqualStrings("IDAT", png[53..57]);
    const len = std.mem.readInt(u32, png[49..53], .big);
    var raw: [1 + 6 * 7]u8 = undefined;
    try expect(@import("inflate.zig").inflate(png[59 .. 57 + len - 4], &raw));
    try expect(raw[0] == 1);
    for (7..raw.len) |i| raw[i] +%= raw[i - 6]; // Reverse PNG Sub.
    const codes = [_]i32{ 0, 0, 0, 31841, 31841, 31841, 31841, 31841, 31841, 21985, 31218, 27854, 49271, 49271, 49271, 36435, 36435, 36435, 65535, 65535, 65535 };
    for (codes, 0..) |code, i| {
        const actual = std.mem.readInt(u16, raw[1 + 2 * i ..][0..2], .big);
        try expect(@abs(code - actual) <= 1);
    }
}

test "compact Windows binary16 conversion rounds normal and subnormal ties to even" {
    for (0..0x7c00) |i| {
        const bits: u16 = @intCast(i);
        const v: f32 = @floatCast(@as(f16, @bitCast(bits)));
        try std.testing.expectEqual(bits, half_bits(v));
        try std.testing.expectEqual(bits | 0x8000, half_bits(-v));
        if (bits == 0x7bff) break;
        const next: f32 = @floatCast(@as(f16, @bitCast(bits + 1)));
        try std.testing.expectEqual(bits + (bits & 1), half_bits((v + next) / 2));
    }
    try std.testing.expectEqual(@as(u16, 0x7c00), half_bits(65520));
}
