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

inline fn outside(code: u16, high: u16, negative: u16) bool {
    return (code > high and code < 0x7c00) or (code > negative and code < 0xfc00);
}

// Check only the crop. A bright window elsewhere must not dim an SDR screenshot.
// A small tolerance covers half rounding and desktop color conversion noise.
pub fn extended(disp: *const types.Display, box: types.Rect, include_wide: bool) bool {
    const pixels = disp.hdr_rgba16f orelse return false;
    if (disp.hdr_white <= 0 or box.is_empty() or disp.hdr_stride_pixels < disp.pixel_width or
        box.left < 0 or box.top < 0 or box.right > disp.pixel_width or box.bottom > disp.pixel_height) return false;
    const max_code: u16 = @bitCast(@as(f16, @floatCast(disp.hdr_white * 1.005)));
    const negative: u16 = if (include_wide) @bitCast(@as(f16, @floatCast(-0.002 * disp.hdr_white))) else 0xffff;
    const pitch: usize = @intCast(disp.hdr_stride_pixels);
    const width: usize = @intCast(box.width());
    const V = @Vector(8, u16);
    const limit = V{ max_code, max_code, max_code, 65535, max_code, max_code, max_code, 65535 };
    for (@intCast(box.top)..@intCast(box.bottom)) |y| {
        const row = pixels[(y * pitch + @as(usize, @intCast(box.left))) * 4 ..];
        var x: usize = 0;
        while (x + 2 <= width) : (x += 2) {
            const v: V = row[x * 4 ..][0..8].*;
            if (!@reduce(.Or, v > limit)) continue;
            inline for (.{ 0, 1, 2, 4, 5, 6 }) |c| {
                if (outside(v[c], max_code, negative)) return true;
            }
        }
        if (x < width) {
            const px = row[x * 4 ..];
            inline for (0..3) |c| {
                if (outside(px[c], max_code, negative)) return true;
            }
        }
    }
    return false;
}

// Roll off bright RGB together in linear light. Independent channel clipping
// turns saturated highlights white. Keep midtones and the desktop LUT intact.
pub fn map_sdr(disp: *const types.Display, box: types.Rect, dst: [*]u32, stride: usize, comptime fill: bool) void {
    const shoulder = extended(disp, box, false);
    if (!fill and !shoulder) return;
    const pixels = disp.hdr_rgba16f orelse return;
    const pitch: usize = @intCast(disp.hdr_stride_pixels);
    const white = disp.hdr_white;
    const knee = 0.75;
    const threshold: u16 = @bitCast(@as(f16, @floatCast(knee * white)));
    var codes: [4097]u8 = undefined;
    var start: usize = 0;
    for (0..255) |i| {
        const edge = linearize((@as(f32, @floatFromInt(i)) + 0.5) / 255.0);
        const end: usize = @intFromFloat(@ceil(edge * 4096.0));
        @memset(codes[start..end], @intCast(i));
        start = end;
    }
    @memset(codes[start..], 255);
    const U = @Vector(4, u32);
    const F = @Vector(4, f32);
    for (0..@intCast(box.height())) |y| {
        const row = pixels[((y + @as(usize, @intCast(box.top))) * pitch + @as(usize, @intCast(box.left))) * 4 ..];
        for (0..@intCast(box.width())) |x| {
            const px = row[x * 4 ..];
            if (!fill and @max(px[0], px[1], px[2]) <= threshold) continue;
            // Expand four lanes at once on baseline SSE2. Half subnormals are
            // below the first LUT step. Never use this shortcut for HDR output.
            const raw: @Vector(4, u16) = px[0..4].*;
            const finite = @select(u16, raw < @as(@Vector(4, u16), @splat(0x7c00)), raw, @as(@Vector(4, u16), @splat(0)));
            const bits = (@as(U, @intCast(finite)) << @splat(13)) + @as(U, @splat(0x38000000));
            const rgb: F = @bitCast(bits);
            const peak: f32 = @bitCast(@max(bits[0], bits[1], bits[2]));
            if (!fill and peak <= knee * white) continue;
            var gain: f32 = undefined;
            if (shoulder and peak > knee * white) {
                // y = 1 - (1-knee)^2 / (peak/white + 1 - 2*knee).
                const d = peak + (1.0 - 2.0 * knee) * white;
                gain = (d - (1.0 - knee) * (1.0 - knee) * white) / (d * peak);
            } else gain = 1.0 / (if (peak > white) peak else white);
            const linear = rgb * @as(F, @splat(gain * 4096.0)) + @as(F, @splat(0.5));
            const indices: @Vector(4, i32) = @intFromFloat(linear);
            var bgra: u32 = 0xff000000;
            inline for (0..3) |c| {
                const k: usize = @intCast(indices[c]);
                bgra |= @as(u32, codes[k]) << (16 - c * 8);
            }
            dst[y * stride + x] = bgra;
        }
    }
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
    const first = if (rotation.radians == 0) @as(usize, @intCast(rect.top)) * pitch + @as(usize, @intCast(rect.left)) else 0;

    const full = types.Rect{ .right = disp.pixel_width, .bottom = disp.pixel_height };
    const white = if (disp.hdr_white > 0) disp.hdr_white else reference_white;
    row[0] = 1; // PNG Sub, bytewise even for 16-bit samples.
    for (0..height) |y| {
        const src = if (rotation.radians == 0) pixels[(first + y * pitch) * 4 ..] else pixels;
        var previous: [6]u8 = @splat(0);
        for (0..width) |x| {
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
