// Global palette for indexed GIF sinks. Keep the dither anchored to the
// screen so the same pixel survives a change in tile origin.
const std = @import("std");
const Colors = [256]u32;
const Map = [32768 + 256]u8;

inline fn component(rgb: u32, comptime shift: u5) i32 {
    return @intCast((rgb >> shift) & 255);
}

inline fn nearest(colors: *const Colors, red: i32, green: i32, blue: i32) u8 {
    var best: i32 = std.math.maxInt(i32);
    var index: u8 = 0;
    for (colors, 0..) |rgb, i| {
        const dr = red - component(rgb, 16);
        const dg = green - component(rgb, 8);
        const db = blue - component(rgb, 0);
        const dist = dr * dr + dg * dg + db * db;
        if (dist < best) {
            best = dist;
            index = @intCast(i);
        }
    }
    return index;
}

// A host may supply up to 108 representative colors from the first frame.
pub export fn snip_gif_palette(colors: *Colors, samples: u32, map: *Map) callconv(.c) void {
    var count: usize = @min(108, samples);
    const levels: u32 = if (count <= 8) 6 else 5;
    const steps = levels - 1;
    for (0..levels) |r| {
        const red = (r * 255 + steps / 2) / steps;
        for (0..levels) |g| {
            const green = (g * 255 + steps / 2) / steps;
            for (0..levels) |b| {
                const blue = (b * 255 + steps / 2) / steps;
                colors[count] = @intCast(0xff000000 | red << 16 | green << 8 | blue);
                count += 1;
            }
        }
    }
    const space = colors.len - count;
    for (1..space + 1) |i| {
        colors[count] = @intCast(0xff000000 | ((i * 255 + (space + 1) / 2) / (space + 1)) * 0x10101);
        count += 1;
    }
    // Score all blue levels together. The cube guarantees a color
    // within half a step (rounded up) on each axis.
    const radius: i32 = @intCast(255 / (2 * steps) + 1);
    for (0..1024) |rg| {
        const v: i32 = @intCast(rg);
        const r = (v >> 5) * 8 + 4;
        const g = (v & 31) * 8 + 4;
        var best: [32]i32 = @splat(std.math.maxInt(i32));
        for (colors, 0..) |rgb, i| {
            const dr = r - component(rgb, 16);
            const dg = g - component(rgb, 8);
            const partial = dr * dr + dg * dg;
            if (partial > 3 * radius * radius) continue;
            const blue = component(rgb, 0);
            for (&best, 0..) |*score, b| {
                const db = @as(i32, @intCast(b)) * 8 + 4 - blue;
                // The low byte breaks ties in original palette order.
                score.* = @min(score.*, (partial + db * db) * 256 + @as(i32, @intCast(i)));
            }
        }
        for (best, 0..) |score, b| map[rg * 32 + b] = @intCast(score & 255);
    }
    for (0..256) |i| {
        const v: i32 = @intCast(i);
        map[32768 + i] = nearest(colors, v, v, v);
    }
}

inline fn lookup(map: *const Map, r: i32, g: i32, b: i32) u8 {
    if (r == g and g == b) return map[@intCast(32768 + r)];
    return map[@intCast(((r >> 3) << 10) | ((g >> 3) << 5) | (b >> 3))];
}

inline fn index_of(colors: *const Colors, map: *const Map, pixel: u32, x: usize, y: usize) u8 {
    const threshold = [_]u8{ 0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5 };
    const red = component(pixel, 16);
    const green = component(pixel, 8);
    const blue = component(pixel, 0);
    const first = lookup(map, red, green, blue);
    const one = colors[first];
    const dr = red - component(one, 16);
    const dg = green - component(one, 8);
    const db = blue - component(one, 0);
    if ((dr | dg | db) == 0) return first;
    const other = lookup(map, std.math.clamp(red + dr, 0, 255), std.math.clamp(green + dg, 0, 255), std.math.clamp(blue + db, 0, 255));
    // Equal entries have zero length and projection and select first.
    const two = colors[other];
    const vr = component(two, 16) - component(one, 16);
    const vg = component(two, 8) - component(one, 8);
    const vb = component(two, 0) - component(one, 0);
    const projection = dr * vr + dg * vg + db * vb;
    const length = vr * vr + vg * vg + vb * vb;
    const phase: i32 = threshold[(y & 3) * 4 + (x & 3)];
    return if (projection * 32 > (phase * 2 + 1) * length) other else first;
}

pub export fn snip_gif_tile(colors: *const Colors, map: *const Map, pixels: [*]const u32, stride: u32, left: u32, top: u32, width: u32, height: u32, dst: [*]u8) callconv(.c) void {
    for (0..height) |j| {
        const y = top + j;
        const row = pixels + y * stride + left;
        const out = dst + j * width;
        // The ordered pattern repeats every four columns. Reuse a complete
        // period for matching spans of window backgrounds and text panels.
        var i: usize = 0;
        while (i < width) {
            if (i >= 4 and i + 4 <= width) {
                const a: @Vector(4, u32) = row[i - 4 ..][0..4].*;
                const b: @Vector(4, u32) = row[i..][0..4].*;
                if (@reduce(.And, a == b)) {
                    out[i..][0..4].* = out[i - 4 ..][0..4].*;
                    i += 4;
                    continue;
                }
            }
            const end = @min(i + 4, width);
            while (i < end) : (i += 1) out[i] = index_of(colors, map, row[i], left + i, y);
        }
    }
}
