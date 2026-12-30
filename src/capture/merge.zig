// Composed pins use full-resolution BGRA pixels, never window decorations.
const std = @import("std");
const Image = @import("image.zig").Image;

pub const Source = extern struct {
    pixels: [*]const u32,
    width: i32,
    height: i32,
    x: i32,
    y: i32,
};

pub const Layout = enum(u32) { horizontal = 1, vertical, grid };

fn before(layout: Layout, a: Source, b: Source) bool {
    return if (layout == .horizontal)
        (if (a.x == b.x) a.y < b.y else a.x < b.x)
    else
        (if (a.y == b.y) a.x < b.x else a.y < b.y);
}

pub fn merge(allocator: std.mem.Allocator, sources: []Source, layout: Layout) ?Image {
    if (sources.len < 2 or sources.len > 4096) return null;
    var max_w: usize = 0;
    var max_h: usize = 0;
    var sum_w: usize = 0;
    var sum_h: usize = 0;
    for (sources) |src| {
        if (src.width <= 0 or src.height <= 0) return null;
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
    // Limit the output before multiplying dimensions or allocating a second
    // native bitmap. Preserve the originals when a layout won't fit.
    if (width > 65535 or height > 65535 or width * height > 64 * 1024 * 1024) return null;
    const pixels = allocator.alloc(u32, width * height) catch return null;
    @memset(pixels, 0xffffffff);
    std.sort.insertion(Source, sources, layout, before);
    var offset: usize = 0;
    for (sources, 0..) |src, i| {
        const w: usize = @intCast(src.width);
        const h: usize = @intCast(src.height);
        const x = if (layout == .horizontal) offset else (i % cols) * max_w + (max_w - w) / 2;
        const y = if (layout == .vertical) offset else (if (layout == .grid) i / cols else 0) * max_h + (max_h - h) / 2;
        for (0..h) |row| {
            const start = (y + row) * width + x;
            @memcpy(pixels[start..][0..w], src.pixels[row * w ..][0..w]);
        }
        offset += if (layout == .horizontal) w else h;
    }
    return .{ .pixels = pixels, .width = @intCast(width), .height = @intCast(height) };
}
