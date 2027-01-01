//
// transform.zig
//
// A selection is a rectangle in output coordinates. The desktop and all
// annotations stay fixed. Only the final crop samples the original image.
//

const std = @import("std");
const types = @import("../platform/platform.zig");
const Rect = types.Rect;
const Point = types.Point;
const tau = std.math.tau;
const quarter = std.math.pi / 2.0;

fn f(x: i32) f32 {
    return @floatFromInt(x);
}

fn rounded(x: f32) i32 {
    return @intFromFloat(@round(x));
}

pub const Rotation = struct {
    radians: f32 = 0,
    c: f32 = 1,
    s: f32 = 0,

    pub const Snap = struct { diagonal: bool = false, precise: bool = false };

    pub fn from_angle(raw: f32, snap: Snap) Rotation {
        var a = @mod(raw + std.math.pi, tau) - std.math.pi;
        const q = @round(a / quarter);
        if (snap.diagonal) a = @round(a / (quarter / 2.0)) * (quarter / 2.0);
        if (@abs(a - q * quarter) <= (if (!snap.precise) @as(f32, std.math.pi / 36.0) else 0.000001)) {
            if (q == 0) return .{};
            if (@abs(q) == 2) return .{ .radians = std.math.pi, .c = -1, .s = 0 };
            return .{ .radians = q * quarter, .c = 0, .s = q };
        }
        return .{ .radians = a, .c = @cos(a), .s = @sin(a) };
    }

    pub fn angle(rect: Rect, pt: Point) f32 {
        return std.math.atan2(f(2 * pt.y - rect.top - rect.bottom), f(2 * pt.x - rect.left - rect.right));
    }

    pub fn inverse(self: Rotation, delta: Point) Point {
        return .{ .x = rounded(self.c * f(delta.x) + self.s * f(delta.y)), .y = rounded(-self.s * f(delta.x) + self.c * f(delta.y)) };
    }

    pub fn map(self: Rotation, rect: Rect, pt: Point, invert: bool) Point {
        if (self.radians == 0) return pt;
        const cx = f(rect.left + rect.right) * 0.5;
        const cy = f(rect.top + rect.bottom) * 0.5;
        const x = f(pt.x) - cx;
        const y = f(pt.y) - cy;
        const s = if (invert) -self.s else self.s;
        return .{ .x = rounded(cx + x * self.c - y * s), .y = rounded(cy + x * s + y * self.c) };
    }

    pub fn corners(self: Rotation, rect: Rect) [4]Point {
        return .{
            self.map(rect, .{ .x = rect.left, .y = rect.top }, false),
            self.map(rect, .{ .x = rect.right, .y = rect.top }, false),
            self.map(rect, .{ .x = rect.right, .y = rect.bottom }, false),
            self.map(rect, .{ .x = rect.left, .y = rect.bottom }, false),
        };
    }

    pub fn bounds(self: Rotation, rect: Rect, full: Rect) Rect {
        if (self.radians == 0) return rect.intersect(full);
        // A quarter turn can put pixel centers exactly between texels.
        // Match sample_at's rounding without including an unused row or column.
        if (self.c == 0) {
            const x = @divFloor(rect.left + rect.right - rect.height() + 1, 2);
            const y = @divFloor(rect.top + rect.bottom - rect.width() + 1, 2);
            const r = Rect{ .left = x, .top = y, .right = x + rect.height(), .bottom = y + rect.width() };
            return r.intersect(full);
        }
        const dx = @abs(self.c) * f(rect.width()) + @abs(self.s) * f(rect.height());
        const dy = @abs(self.s) * f(rect.width()) + @abs(self.c) * f(rect.height());
        const cx = f(rect.left + rect.right);
        const cy = f(rect.top + rect.bottom);
        const r = Rect{
            .left = @intFromFloat(@floor((cx - dx) * 0.5)),
            .top = @intFromFloat(@floor((cy - dy) * 0.5)),
            .right = @intFromFloat(@ceil((cx + dx) * 0.5)),
            .bottom = @intFromFloat(@ceil((cy + dy) * 0.5)),
        };
        return r.intersect(full);
    }

    // Sample centers, snapping quarter turns to exact integer texels.
    pub fn sample(self: Rotation, rect: Rect, area: Rect, x: i32, y: i32) Sample {
        const dx = f(2 * x + 1 - rect.width()) * 0.5;
        const dy = f(2 * y + 1 - rect.height()) * 0.5;
        return self.sample_at(rect, area, dx, dy);
    }

    inline fn sample_at(self: Rotation, rect: Rect, area: Rect, dx: f32, dy: f32) Sample {
        const sx = f(rect.left + rect.right - 1) * 0.5 + self.c * dx - self.s * dy;
        const sy = f(rect.top + rect.bottom - 1) * 0.5 + self.s * dx + self.c * dy;
        if (self.s == 0 or self.c == 0) {
            // Quarter turns hit integral or half-integral coordinates exactly.
            const x0: i32 = @intFromFloat(sx + std.math.copysign(@as(f32, 0.5), sx));
            const y0: i32 = @intFromFloat(sy + std.math.copysign(@as(f32, 0.5), sy));
            return .{ .x = std.math.clamp(x0, area.left, area.right - 1) - area.left, .y = std.math.clamp(y0, area.top, area.bottom - 1) - area.top, .fx = 0, .fy = 0 };
        }
        const u = std.math.clamp(sx, f(area.left), f(area.right - 1));
        const v = std.math.clamp(sy, f(area.top), f(area.bottom - 1));
        const l: i32 = @intFromFloat(u);
        const t: i32 = @intFromFloat(v);
        return .{ .x = l - area.left, .y = t - area.top, .fx = u - f(l), .fy = v - f(t) };
    }

    pub fn crop(self: Rotation, rect: Rect, area: Rect, input: []const u32, output: []u32) void {
        self.crop_rows(rect, area, input, @intCast(area.width()), output);
    }

    pub fn crop_rows(self: Rotation, rect: Rect, area: Rect, input: []const u32, stride: usize, output: []u32) void {
        const w: usize = @intCast(rect.width());
        if (w == 0 or output.len == 0) return;
        // Only transpose a complete footprint. At negative half coordinates
        // sample_at rounds away from zero, which can duplicate edge pixels.
        if (self.c == 0 and area.left >= 0 and area.top >= 0 and
            area.width() == rect.height() and area.height() == rect.width() and
            output.len == w * @as(usize, @intCast(rect.height())) and area.equals(self.bounds(rect, area)))
        {
            const width: usize = @intCast(area.width());
            std.debug.assert(stride >= width and input.len >= (w - 1) * stride + width);
            rotate_quarter(output.ptr, input.ptr, width, w, stride, self.s < 0);
            return;
        }
        const V = @Vector(4, f32);
        var pos: usize = 0;
        var y: i32 = 0;
        while (pos < output.len) : (y += 1) {
            const row = output[pos..][0..@min(w, output.len - pos)];
            const dy = f(2 * y + 1 - rect.height()) * 0.5;
            var dx = f(1 - rect.width()) * 0.5;
            for (row) |*dst| {
                const p = self.sample_at(rect, area, dx, dy);
                dx += 1;
                const a = p.indices(stride);
                if (p.fx == 0 and p.fy == 0) {
                    dst.* = input[a[0]];
                    continue;
                }
                // Bilinear interpolation applies the same weights to BGRA.
                var v: [4]V = undefined;
                inline for (0..4) |k| v[k] = @floatFromInt(@as(@Vector(4, u8), @bitCast(input[a[k]])));
                const top = v[0] + (v[1] - v[0]) * @as(V, @splat(p.fx));
                const bottom = v[2] + (v[3] - v[2]) * @as(V, @splat(p.fx));
                const rgba = top + (bottom - top) * @as(V, @splat(p.fy));
                // An exact half-step before rounding avoids four roundf calls
                // on SSE2-only targets, including values immediately below 0.5.
                const twice: @Vector(4, i32) = @intFromFloat(rgba + rgba);
                const bytes = (twice + @as(@Vector(4, i32), @splat(1))) >> @splat(1);
                dst.* = @bitCast(@as(@Vector(4, u8), @intCast(bytes)));
            }
            pos += row.len;
        }
    }
};

pub const Sample = struct {
    x: i32,
    y: i32,
    fx: f32,
    fy: f32,

    pub fn indices(p: Sample, stride: usize) [4]usize {
        const tl = @as(usize, @intCast(p.y)) * stride + @as(usize, @intCast(p.x));
        const tr = tl + @as(usize, @intFromBool(p.fx > 0));
        const dy = if (p.fy > 0) stride else 0;
        return .{ tl, tr, tl + dy, tr + dy };
    }

    pub fn interpolate(p: Sample, v: [4]f32) f32 {
        const t = v[0] + (v[1] - v[0]) * p.fx;
        const b = v[2] + (v[3] - v[2]) * p.fx;
        return t + (b - t) * p.fy;
    }
};

const Row = @Vector(4, u32);

fn load(src: [*]const u32) Row {
    return src[0..4].*;
}

fn store(dst: [*]u32, row: Row) void {
    dst[0..4].* = row;
}

// Transpose 4x4 blocks in registers. Tile the larger surface to keep both
// read and write streams local, then handle any final rows and columns.
pub fn rotate_quarter(dst: [*]u32, src: [*]const u32, w: usize, h: usize, stride: usize, clockwise: bool) void {
    var top: usize = 0;
    while (top < h) : (top += 32) {
        var left: usize = 0;
        while (left < w) : (left += 32) {
            const bottom = @min(top + 32, h);
            const right = @min(left + 32, w);
            var y = top;
            while (y + 4 <= bottom) : (y += 4) {
                var x = left;
                while (x + 4 <= right) : (x += 4) {
                    const a = load(src + y * stride + x);
                    const b = load(src + (y + 1) * stride + x);
                    const c = load(src + (y + 2) * stride + x);
                    const d = load(src + (y + 3) * stride + x);
                    const ab = @shuffle(u32, a, b, [4]i32{ 0, -1, 1, -2 });
                    const cd = @shuffle(u32, c, d, [4]i32{ 0, -1, 1, -2 });
                    const ef = @shuffle(u32, a, b, [4]i32{ 2, -3, 3, -4 });
                    const gh = @shuffle(u32, c, d, [4]i32{ 2, -3, 3, -4 });
                    if (clockwise) {
                        const out = dst + x * h + (h - 4 - y);
                        store(out, @shuffle(u32, ab, cd, [4]i32{ -2, -1, 1, 0 }));
                        store(out + h, @shuffle(u32, ab, cd, [4]i32{ -4, -3, 3, 2 }));
                        store(out + h * 2, @shuffle(u32, ef, gh, [4]i32{ -2, -1, 1, 0 }));
                        store(out + h * 3, @shuffle(u32, ef, gh, [4]i32{ -4, -3, 3, 2 }));
                    } else {
                        const out = dst + (w - 4 - x) * h + y;
                        store(out + h * 3, @shuffle(u32, ab, cd, [4]i32{ 0, 1, -1, -2 }));
                        store(out + h * 2, @shuffle(u32, ab, cd, [4]i32{ 2, 3, -3, -4 }));
                        store(out + h, @shuffle(u32, ef, gh, [4]i32{ 0, 1, -1, -2 }));
                        store(out, @shuffle(u32, ef, gh, [4]i32{ 2, 3, -3, -4 }));
                    }
                }
                for (x..right) |xx| {
                    for (y..y + 4) |yy| {
                        const i = if (clockwise) xx * h + (h - 1 - yy) else (w - 1 - xx) * h + yy;
                        dst[i] = src[yy * stride + xx];
                    }
                }
            }
            for (y..bottom) |yy| {
                for (left..right) |xx| {
                    const i = if (clockwise) xx * h + (h - 1 - yy) else (w - 1 - xx) * h + yy;
                    dst[i] = src[yy * stride + xx];
                }
            }
        }
    }
}
