// Plan at native resolution before either host allocates its final bitmap.
const std = @import("std");
const hdr = @import("../graphics/hdr.zig");

pub const Source = extern struct {
    pixels: ?[*]const u32 = null,
    width: i32,
    height: i32,
    x: i32,
    y: i32,
    linear: ?[*]const u16 = null,
    white: f32 = 0,
    index: u32 = 0,
};

pub const Plan = extern struct { width: i32 = 0, height: i32 = 0, white: f32 = 0 };

pub const Layout = enum(u32) { horizontal = 1, vertical, grid };

fn before(layout: Layout, a: Source, b: Source) bool {
    return if (layout == .horizontal)
        (if (a.x == b.x) a.y < b.y else a.x < b.x)
    else
        (if (a.y == b.y) a.x < b.x else a.y < b.y);
}

pub fn arrange(sources: []Source, layout: Layout) ?Plan {
    if (sources.len < 2 or sources.len > 4096) return null;
    var max_w: usize = 0;
    var max_h: usize = 0;
    var sum_w: usize = 0;
    var sum_h: usize = 0;
    var white: f32 = 0;
    for (sources, 0..) |*src, i| {
        if (src.width <= 0 or src.height <= 0 or src.width > 65535 or src.height > 65535) return null;
        src.index = @intCast(i);
        if (src.linear != null) {
            if (!(src.white > 0) or !std.math.isFinite(src.white)) return null;
            if (white == 0) white = src.white else if (white != src.white) white = hdr.reference_white;
        }
        const w: usize = @intCast(src.width);
        const h: usize = @intCast(src.height);
        max_w = @max(max_w, w);
        max_h = @max(max_h, h);
        sum_w += w;
        sum_h += h;
    }
    var cols: usize = 1;
    if (layout == .grid) {
        while (cols * cols < sources.len) cols += 1;
    }
    const rows = if (layout == .grid) (sources.len + cols - 1) / cols else 1;
    const width = if (layout == .horizontal) sum_w else max_w * cols;
    const height = if (layout == .vertical) sum_h else max_h * rows;
    if (width > 65535 or height > 65535 or width * height > 64 * 1024 * 1024) return null;
    std.sort.insertion(Source, sources, layout, before);
    var offset: usize = 0;
    for (sources, 0..) |*src, i| {
        const w: usize = @intCast(src.width);
        const h: usize = @intCast(src.height);
        src.x = @intCast(if (layout == .horizontal) offset else (i % cols) * max_w + (max_w - w) / 2);
        src.y = @intCast(if (layout == .vertical) offset else (if (layout == .grid) i / cols else 0) * max_h + (max_h - h) / 2);
        offset += if (layout == .horizontal) w else h;
    }
    return .{ .width = @intCast(width), .height = @intCast(height), .white = white };
}

// Windows keeps the SDR preview alongside native scRGB for display and export.
pub fn render(sources: []const Source, plan: Plan, pixels: [*]u32, linear: ?[*]u16) bool {
    if (plan.width <= 0 or plan.height <= 0 or (plan.white > 0) != (linear != null)) return false;
    const stride: usize = @intCast(plan.width);
    const count = stride * @as(usize, @intCast(plan.height));
    var covered: usize = 0;
    for (sources) |src| {
        if (src.pixels == null or src.x < 0 or src.y < 0 or src.width <= 0 or src.height <= 0 or
            src.width > plan.width - src.x or src.height > plan.height - src.y) return false;
        covered += @as(usize, @intCast(src.width)) * @as(usize, @intCast(src.height));
    }
    var lut: [256]u16 = undefined;
    if (linear != null) lut = hdr.sdr_codes(plan.white);
    if (covered != count) {
        @memset(pixels[0..count], 0xffffffff);
        if (linear) |out| @memset(@as([*][4]u16, @ptrCast(out))[0..count], .{ lut[255], lut[255], lut[255], 0x3c00 });
    }
    for (sources) |src| {
        const w: usize = @intCast(src.width);
        const start = @as(usize, @intCast(src.y)) * stride + @as(usize, @intCast(src.x));
        for (0..@intCast(src.height)) |y| {
            const pos = start + y * stride;
            const row = src.pixels.?[y * w ..][0..w];
            @memcpy(pixels[pos..][0..w], row);
            if (linear) |out| {
                const dst = out[pos * 4 ..][0 .. w * 4];
                if (src.linear) |raw| {
                    @memcpy(dst, raw[y * w * 4 ..][0..dst.len]);
                } else hdr.expand_sdr(row, dst, &lut);
            }
        }
    }
    return true;
}
