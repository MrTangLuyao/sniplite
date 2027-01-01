const types = @import("../platform/platform.zig");
const Image = @import("image.zig").Image;

// The buffer is an owned export. Compact in place, retaining the original
// allocation length for the caller to free. Map zoomed pins back to pixels.
pub fn removeBand(image: *Image, selection: types.Rect, band: types.Rect) bool {
    if (selection.is_empty() or band.is_empty() or !band.intersect(selection).equals(band)) return false;
    const horizontal = band.width() == selection.width();
    if (!horizontal and band.height() != selection.height()) return false;
    const extent: usize = @intCast(if (horizontal) selection.height() else selection.width());
    const start: usize = @intCast(if (horizontal) band.top - selection.top else band.left - selection.left);
    const end: usize = @intCast(if (horizontal) band.bottom - selection.top else band.right - selection.left);
    const w: usize = @intCast(image.width);
    const h: usize = @intCast(image.height);
    const size = if (horizontal) h else w;
    const first = start * size / extent;
    const last = (end * size + extent - 1) / extent;
    if (last <= first or last - first >= size) return false;
    const remaining = size - (last - first);
    if (horizontal) {
        @memmove(image.pixels[first * w ..][0 .. (h - last) * w], image.pixels[last * w .. h * w]);
        image.height = @intCast(remaining);
    } else {
        for (0..h) |y| {
            const row = image.pixels[y * w ..][0..w];
            const out = image.pixels[y * remaining ..][0..remaining];
            @memmove(out[0..first], row[0..first]);
            @memmove(out[first..], row[last..]);
        }
        image.width = @intCast(remaining);
    }
    return true;
}
