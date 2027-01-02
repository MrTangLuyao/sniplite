// Window captures keep the host silhouette instead of the rectangular crop.
// Straight alpha is written here; each host premultiplies only when it draws.

const std = @import("std");

pub fn has_transparency(pixels: []const u32) bool {
    for (pixels) |pixel| if (pixel >> 24 != 255) return true;
    return false;
}

pub fn flatten_white(pixels: []u32) void {
    for (pixels) |*pixel| {
        const alpha = pixel.* >> 24;
        if (alpha == 255) continue;
        if (alpha == 0) {
            pixel.* = 0xffffffff;
            continue;
        }
        const inv = 255 - alpha;
        const b = ((pixel.* & 0xff) * alpha + 255 * inv + 127) / 255;
        const g = (((pixel.* >> 8) & 0xff) * alpha + 255 * inv + 127) / 255;
        const r = (((pixel.* >> 16) & 0xff) * alpha + 255 * inv + 127) / 255;
        pixel.* = 0xff000000 | (r << 16) | (g << 8) | b;
    }
}

fn premul(rgb: u32, alpha: u8) u32 {
    if (alpha == 0) return 0;
    if (alpha == 255) return 0xff000000 | (rgb & 0x00ffffff);
    const a: u32 = alpha;
    const r = (((rgb >> 16) & 0xff) * a + 127) / 255;
    const g = (((rgb >> 8) & 0xff) * a + 127) / 255;
    const b = ((rgb & 0xff) * a + 127) / 255;
    return (a << 24) | (r << 16) | (g << 8) | b;
}

// Paint a rounded selection: dim the square corners, stroke the arc, leave the interior clear.
pub fn paint_round_frame(pixels: []u32, width: i32, height: i32, radius: i32, stroke: i32, frame_rgb: u32, dim_alpha: u8) void {
    if (width <= 0 or height <= 0 or pixels.len < @as(usize, @intCast(width * height))) return;
    const rad = @min(@as(f32, @floatFromInt(@max(radius, 1))), @as(f32, @floatFromInt(@min(width, height))) * 0.5);
    const thick = @max(stroke, 1);
    var y: i32 = 0;
    while (y < height) : (y += 1) {
        var x: i32 = 0;
        while (x < width) : (x += 1) {
            const px = @as(f32, @floatFromInt(x)) + 0.5;
            const py = @as(f32, @floatFromInt(y)) + 0.5;
            const distance = sdf_round_rect(px, py, width, height, rad);
            const index = @as(usize, @intCast(y)) * @as(usize, @intCast(width)) + @as(usize, @intCast(x));
            if (distance >= 0.5) {
                pixels[index] = premul(0, dim_alpha);
                continue;
            }
            const edge = @abs(distance);
            if (edge <= @as(f32, @floatFromInt(thick)) * 0.5 + 0.5) {
                const cover: u8 = if (edge <= @as(f32, @floatFromInt(thick)) * 0.5 - 0.5)
                    255
                else
                    @intFromFloat(@round((@as(f32, @floatFromInt(thick)) * 0.5 + 0.5 - edge) * 255.0));
                pixels[index] = premul(frame_rgb, cover);
                continue;
            }
            if (distance > -0.5) {
                const outside = coverage(x, y, width, height, rad);
                pixels[index] = premul(0, @intCast((@as(u16, dim_alpha) * (255 - outside) + 127) / 255));
                continue;
            }
            pixels[index] = 0;
        }
    }
}

pub fn mask_round_rect(pixels: []u32, width: i32, height: i32, radius: i32) void {
    if (width <= 0 or height <= 0 or radius <= 0) return;
    const w: usize = @intCast(width);
    const h: usize = @intCast(height);
    if (pixels.len < w * h) return;
    const rad = @min(@as(f32, @floatFromInt(radius)), @as(f32, @floatFromInt(@min(width, height))) * 0.5);
    if (rad < 0.5) return;

    var y: i32 = 0;
    while (y < height) : (y += 1) {
        var x: i32 = 0;
        while (x < width) : (x += 1) {
            const cover = coverage(x, y, width, height, rad);
            const index = @as(usize, @intCast(y)) * w + @as(usize, @intCast(x));
            if (cover == 0) {
                pixels[index] = 0;
                continue;
            }
            var color = pixels[index] | 0xff000000;
            if (cover < 255) color = interior_color(pixels, width, height, rad, x, y) | 0xff000000;
            pixels[index] = (color & 0x00ffffff) | (@as(u32, cover) << 24);
        }
    }
}

pub export fn snip_core_mask_round_rect(pixels: [*]u32, width: i32, height: i32, radius: i32) callconv(.c) void {
    if (width <= 0 or height <= 0) return;
    const count = @as(usize, @intCast(width)) * @as(usize, @intCast(height));
    mask_round_rect(pixels[0..count], width, height, radius);
}

pub export fn snip_core_flatten_white(pixels: [*]u32, width: i32, height: i32) callconv(.c) void {
    if (width <= 0 or height <= 0) return;
    const count = @as(usize, @intCast(width)) * @as(usize, @intCast(height));
    flatten_white(pixels[0..count]);
}

pub export fn snip_core_has_transparency(pixels: [*]const u32, width: i32, height: i32, stride: i32) callconv(.c) bool {
    if (width <= 0 or height <= 0 or stride < width) return false;
    var zero = false;
    var full = false;
    var y: i32 = 0;
    while (y < height) : (y += 1) {
        const row = pixels[@as(usize, @intCast(y)) * @as(usize, @intCast(stride)) ..][0..@intCast(width)];
        for (row) |pixel| {
            const alpha = pixel >> 24;
            if (alpha == 0) zero = true else if (alpha == 255) full = true else return true;
        }
    }
    // A fully empty alpha channel is treated as undefined, not as a cut-out.
    return zero and full;
}

fn coverage(x: i32, y: i32, width: i32, height: i32, radius: f32) u8 {
    const px = @as(f32, @floatFromInt(x)) + 0.5;
    const py = @as(f32, @floatFromInt(y)) + 0.5;
    const distance = sdf_round_rect(px, py, width, height, radius);
    if (distance >= 0.5) return 0;
    if (distance <= -0.5) return 255;
    return @intFromFloat(@round((0.5 - distance) * 255.0));
}

fn sdf_round_rect(px: f32, py: f32, width: i32, height: i32, radius: f32) f32 {
    const cx = @as(f32, @floatFromInt(width)) * 0.5;
    const cy = @as(f32, @floatFromInt(height)) * 0.5;
    const hw = @max(cx - radius, 0.0);
    const hh = @max(cy - radius, 0.0);
    const dx = @max(@abs(px - cx) - hw, 0.0);
    const dy = @max(@abs(py - cy) - hh, 0.0);
    return @sqrt(dx * dx + dy * dy) - radius;
}

fn interior_color(pixels: []const u32, width: i32, height: i32, radius: f32, x: i32, y: i32) u32 {
    const cx = @divTrunc(width, 2);
    const cy = @divTrunc(height, 2);
    var sx = x;
    var sy = y;
    var step: i32 = 0;
    while (step < 8) : (step += 1) {
        if (sx < cx) sx += 1 else if (sx > cx) sx -= 1;
        if (sy < cy) sy += 1 else if (sy > cy) sy -= 1;
        if (coverage(sx, sy, width, height, radius) == 255) {
            return pixels[@as(usize, @intCast(sy)) * @as(usize, @intCast(width)) + @as(usize, @intCast(sx))];
        }
    }
    return pixels[@as(usize, @intCast(y)) * @as(usize, @intCast(width)) + @as(usize, @intCast(x))];
}

test "rounded window mask clears the corners and keeps the centre" {
    var pixels: [16 * 16]u32 = @splat(0xff336699);
    mask_round_rect(&pixels, 16, 16, 4);
    try std.testing.expectEqual(@as(u32, 0), pixels[0]);
    try std.testing.expectEqual(@as(u32, 0), pixels[15]);
    try std.testing.expectEqual(@as(u32, 0), pixels[15 * 16]);
    try std.testing.expectEqual(@as(u32, 0), pixels[15 * 16 + 15]);
    try std.testing.expectEqual(@as(u32, 0xff336699), pixels[8 * 16 + 8]);
    try std.testing.expect(has_transparency(&pixels));
}

test "rounded selection frame dims the square corners and leaves the centre clear" {
    var pixels: [16 * 16]u32 = @splat(0xffffffff);
    paint_round_frame(&pixels, 16, 16, 4, 1, 0x3aa0ff, 0x70);
    try std.testing.expectEqual(@as(u32, 0x70000000), pixels[0]);
    try std.testing.expectEqual(@as(u32, 0), pixels[8 * 16 + 8]);
    try std.testing.expect(pixels[4] != 0 and pixels[4] != 0x70000000);
}

test "undefined empty alpha is not treated as transparency" {
    const opaque_px = [_]u32{ 0x00112233, 0x00112233 };
    try std.testing.expect(!snip_core_has_transparency(&opaque_px, 2, 1, 2));
    const cut = [_]u32{ 0xff112233, 0x80112233 };
    try std.testing.expect(snip_core_has_transparency(&cut, 2, 1, 2));
}
