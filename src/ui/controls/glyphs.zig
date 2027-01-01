//
// glyphs.zig
//
// Pixel-exact port of original sniplite's Preferences glyphs (24x24 geometric icons),
// 4x4 supersampled monochrome checkbox/radio marks, and clipped rounded-rect ink ripple.
//

const draw = @import("../../graphics/draw.zig");
const types = @import("../../platform/platform.zig");

const Rect = types.Rect;

pub const NavGlyph = enum(u8) {
    general = 0,
    capture = 1,
    pin = 2,
    record = 3,
    picker = 4,
    ocr = 5,
    hotkeys = 6,
    permissions = 7,
    update = 8,
    about = 9,
    translate = 10,
    help = 11,
};

// Sample the fixed glyph curves once on the 24-unit grid.
fn bezier(
    p0x: f32,
    p0y: f32,
    p1x: f32,
    p1y: f32,
    p2x: f32,
    p2y: f32,
    p3x: f32,
    p3y: f32,
) icons.IconOp {
    var pts: [22]f32 = undefined;
    for (0..11) |i| {
        const t = @as(f32, @floatFromInt(i)) / 10.0;
        const mt = 1.0 - t;
        const mt2 = mt * mt;
        const t2 = t * t;
        const x = mt2 * mt * p0x + 3.0 * mt2 * t * p1x + 3.0 * mt * t2 * p2x + t2 * t * p3x;
        const y = mt2 * mt * p0y + 3.0 * mt2 * t * p1y + 3.0 * mt * t2 * p2y + t2 * t * p3y;
        pts[i * 2] = x;
        pts[i * 2 + 1] = y;
    }
    const samples = pts;
    return .{ .pts = &samples };
}

// Helper drawing a rounded rectangle outline on the 24-unit glyph grid.
fn rounded(x0: f32, y0: f32, x1: f32, y1: f32, r: f32) icons.IconOp {
    const pts = [_]f32{
        x0 + r,        y0,
        x1 - r,        y0,
        x1 - r * 0.29, y0 + r * 0.29,
        x1,            y0 + r,
        x1,            y1 - r,
        x1 - r * 0.29, y1 - r * 0.29,
        x1 - r,        y1,
        x0 + r,        y1,
        x0 + r * 0.29, y1 - r * 0.29,
        x0,            y1 - r,
        x0,            y0 + r,
        x0 + r * 0.29, y0 + r * 0.29,
        x0 + r,        y0,
    };
    return .{ .pts = &pts };
}

// Draw original sniplite's exact 24x24 Preferences nav & help icon centered in box.
pub fn draw_nav_glyph(surf: *const draw.Surface, glyph: NavGlyph, box: Rect, color_rgb: u32) void {
    const w: f32 = @floatFromInt(box.width());
    const h: f32 = @floatFromInt(box.height());
    const side = @min(w, h);
    if (side < 8.0) return;

    const u = side / 24.0;
    const ox = @as(f32, @floatFromInt(box.left)) + (w - side) * 0.5;
    const oy = @as(f32, @floatFromInt(box.top)) + (h - side) * 0.5;
    // Exact 17 / 240 stroke ratio from preferences_style.inc ExtCreatePen(..., 17).
    if (glyph == .translate) return icons.draw_icon(surf, .trans, ox, oy, side, color_rgb, 255);
    const sw = @max(1.7 * u, 1.3);

    Glyphs.paint(surf, @backingInt(glyph), ox, oy, u, sw, color_rgb, 255);
}

const icons = @import("../icons.zig");
const Glyphs = icons.paths_for(NavGlyph, nav_program);

fn nav_program(glyph: NavGlyph) []const icons.IconOp {
    const features = @import("features");
    if (glyph == .permissions and @import("builtin").os.tag != .macos) return &.{};
    if ((glyph == .record and !features.record) or (glyph == .ocr and !features.ocr) or (glyph == .update and !features.update)) return &.{};
    return switch (glyph) {
        .general => &.{
            .{ .pts = &.{ 3, 5, 8, 5 } },
            .{ .pts = &.{ 12, 5, 21, 5 } },
            .{ .kind = .ellipse, .pts = &.{ 10, 5, 2, 2 } },
            .{ .pts = &.{ 3, 12, 14, 12 } },
            .{ .pts = &.{ 18, 12, 21, 12 } },
            .{ .kind = .ellipse, .pts = &.{ 16, 12, 2, 2 } },
            .{ .pts = &.{ 3, 19, 6, 19 } },
            .{ .pts = &.{ 10, 19, 21, 19 } },
            .{ .kind = .ellipse, .pts = &.{ 8, 19, 2, 2 } },
        },
        .capture => &.{
            .{ .pts = &.{ 3, 9, 3, 4, 8, 4 } },
            .{ .pts = &.{ 16, 4, 21, 4, 21, 9 } },
            .{ .pts = &.{ 21, 15, 21, 20, 16, 20 } },
            .{ .pts = &.{ 8, 20, 3, 20, 3, 15 } },
        },
        .pin => &.{
            .{ .pts = &.{ 7, 4, 17, 4, 16, 6, 16, 10, 19, 13, 19, 15, 5, 15, 5, 13, 8, 10, 8, 6, 7, 4 } },
            .{ .pts = &.{ 12, 15, 12, 21 } },
        },
        .record => &.{
            rounded(2.5, 6.0, 15.0, 18.2, 1.5),
            .{ .pts = &.{ 15, 10, 21, 7, 21, 17, 15, 14 } },
        },
        .picker => &.{
            .{ .pts = &.{ 4, 16, 13, 7, 17, 11, 8, 20, 3, 21, 4, 16 } },
            .{ .pts = &.{ 12, 5, 19, 12 } },
            .{ .pts = &.{ 14, 7, 17, 4, 19, 3, 21, 5, 20, 7, 17, 10 } },
        },
        .ocr => &.{
            .{ .pts = &.{ 3, 8, 3, 4, 7, 4 } },
            .{ .pts = &.{ 17, 4, 21, 4, 21, 8 } },
            .{ .pts = &.{ 3, 16, 3, 20, 7, 20 } },
            .{ .pts = &.{ 17, 20, 21, 20, 21, 16 } },
            .{ .pts = &.{ 8, 9, 16, 9 } },
            .{ .pts = &.{ 12, 9, 12, 16 } },
        },
        .hotkeys => &.{
            rounded(2.0, 5.5, 22.0, 18.7, 1.6),
            .{ .pts = &.{ 6, 10, 7, 10 } },
            .{ .pts = &.{ 10, 10, 11, 10 } },
            .{ .pts = &.{ 14, 10, 15, 10 } },
            .{ .pts = &.{ 18, 10, 19, 10 } },
            .{ .pts = &.{ 6, 14, 7, 14 } },
            .{ .pts = &.{ 10, 14, 17, 14 } },
        },
        .permissions => &.{
            .{ .pts = &.{ 12, 3, 20, 6, 20, 12.2, 17, 17.5, 12, 21, 7, 17.5, 4, 12.2, 4, 6, 12, 3 } },
            .{ .pts = &.{ 8.6, 12.2, 11.0, 14.6, 15.6, 9.8 } },
        },
        .update => &.{
            bezier(19.9, 10.0, 18.6, 5.4, 14.6, 3.1, 10.3, 4.2),
            bezier(10.3, 4.2, 6.2, 5.1, 3.6, 8.7, 3.9, 13.0),
            bezier(3.9, 13.0, 4.4, 17.9, 7.9, 20.7, 12.3, 20.7),
            bezier(12.3, 20.7, 14.9, 20.7, 17.0, 19.6, 18.5, 17.9),
            .{ .pts = &.{ 15, 10, 20, 10, 20, 5 } },
        },
        .about => &.{
            .{ .kind = .ellipse, .pts = &.{ 12.05, 12.05, 8.95, 8.95 } },
            .{ .pts = &.{ 12, 11, 12, 17 } },
            .{ .pts = &.{ 12, 7, 12, 7.8 } },
        },
        .translate => &.{},
        .help => &.{
            .{ .kind = .ellipse, .pts = &.{ 12.05, 12.05, 9.45, 9.45 } },
            bezier(8.6, 10.0, 8.8, 7.8, 10.3, 7.0, 12.2, 7.0),
            bezier(12.2, 7.0, 14.4, 7.0, 15.5, 8.2, 15.5, 9.8),
            bezier(15.5, 9.8, 15.5, 11.9, 12.1, 12.4, 12.1, 14.6),
            .{ .pts = &.{ 12.1, 17.0, 12.1, 17.3 } },
        },
    };
}
