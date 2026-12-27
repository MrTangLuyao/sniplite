// WIC expands a full-range BT.2020 PQ PNG to straight RGBA16 UNORM.
// Undo ST 2084 and the primary conversion in linear light. In particular,
// a 1000 nit pixel becomes scRGB 12.5 irrespective of desktop brightness.
const std = @import("std");
const hdr = @import("hdr.zig");

fn eotf(code: f64) f32 {
    if (code <= 0) return 0;
    const p = @exp2(@log2(code) * (32.0 / 2523.0));
    const num = p - 3424.0 / 4096.0;
    if (num <= 0) return 0;
    const n = num / (2413.0 / 128.0 - p * (2392.0 / 128.0));
    return @floatCast(125.0 * @exp2(@log2(n) * (16384.0 / 2610.0)));
}

pub fn decode(rgba: []u16) void {
    // Interpolate on the PQ axis. Do not retain any LUT on the SDR path.
    var table: [4097]f32 = undefined;
    for (&table, 0..) |*v, i| v.* = eotf(@as(f64, @floatFromInt(i)) * (16.0 / 65535.0));
    var off: usize = 0;
    while (off < rgba.len) : (off += 4) {
        const px = rgba[off..][0..4];
        var rgb: [3]f32 = undefined;
        inline for (0..3) |c| {
            const i = px[c] >> 4;
            const t = @as(f32, @floatFromInt(px[c] & 15)) * (1.0 / 16.0);
            rgb[c] = table[i] + t * (table[i + 1] - table[i]);
        }
        const r, const g, const b = rgb;
        px.* = .{
            hdr.half_bits(1.660491 * r - 0.5876411 * g - 0.0728499 * b),
            hdr.half_bits(-0.1245505 * r + 1.1328999 * g - 0.0083494 * b),
            hdr.half_bits(-0.0181508 * r - 0.1005789 * g + 1.1187297 * b),
            0x3c00,
        };
    }
}

test "PQ input preserves absolute brightness and the signed wide gamut" {
    var samples = [_]u16{ 0, 0, 0, 65535, 49271, 49271, 49271, 65535, 65535, 0, 0, 65535 };
    decode(&samples);
    const linear: [12]f16 = @bitCast(samples);
    try std.testing.expectEqual(@as(f16, 0), linear[0]);
    for (linear[4..7]) |v| try std.testing.expect(@abs(v - 12.5) < 0.02);
    try std.testing.expect(linear[8] > 200 and linear[9] < 0 and linear[10] < 0 and linear[11] == 1);
}
