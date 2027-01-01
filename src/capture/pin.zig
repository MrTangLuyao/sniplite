//
// pin.zig
//
// Pixel-exact image transforms and wheel zoom shared by floating pin windows.
//

const std = @import("std");
const rotate_quarter = @import("../graphics/transform.zig").rotate_quarter;

pub const Transform = enum(u32) {
    clockwise = 1,
    counterclockwise,
    horizontal,
    vertical,
};

// Turns swap dimensions without resampling the image.
pub fn transform(dst: [*]u32, src: [*]const u32, width: usize, height: usize, op: Transform) void {
    switch (op) {
        .vertical => {
            for (0..height) |y| {
                const from = src + (height - 1 - y) * width;
                @memcpy(dst[y * width ..][0..width], from[0..width]);
            }
        },
        .horizontal => {
            for (0..height) |y| {
                const row = src + y * width;
                const output = dst + y * width;
                var x: usize = 0;
                while (x + 4 <= width) : (x += 4) {
                    const key: @Vector(4, u32) = row[width - 4 - x ..][0..4].*;
                    output[x..][0..4].* = @shuffle(u32, key, key, [4]i32{ 3, 2, 1, 0 });
                }
                for (x..width) |i| output[i] = row[width - 1 - i];
            }
        },
        .clockwise, .counterclockwise => rotate_quarter(dst, src, width, height, width, op == .clockwise),
    }
}

// With zero steps, clamp a drag or pinch without snapping it to 1:1.
pub fn zoom(current: f32, steps: i32, longest: i32, initial_fit: f32) f32 {
    var z = current;
    if (steps != 0) {
        const factor: f32 = if (steps > 0) 1.1 else 1.0 / 1.1;
        for (0..@abs(std.math.clamp(steps, -40, 40))) |_| z *= factor;
        if ((current < 1 and z > 1) or (current > 1 and z < 1) or @abs(z - 1) < 0.02) z = 1;
    }
    const minimum = @min(0.05, initial_fit);
    const limit = @min(16.0, 16000.0 / @as(f32, @floatFromInt(@max(1, longest))));
    return @min(limit, @max(minimum, z));
}
