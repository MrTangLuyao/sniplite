//
// image.zig
//
// Render the committed selection. UI handles, toolbars and unfinished strokes
// are never part of the output. A Scene borrows its inputs for one call.
//

const std = @import("std");
const types = @import("../platform/platform.zig");
const draw = @import("../graphics/draw.zig");
const AnnotationList = @import("../editor/history.zig").AnnotationList;
const annotation = @import("../editor/annotation.zig");
const Rotation = @import("rotation.zig").Rotation;
const Rect = types.Rect;
const Point = types.Point;

pub const Image = struct {
    pixels: []u32,
    width: i32,
    height: i32,
    // Reuse the range check made by the SDR mapper when deciding whether
    // the native pin needs a second, floating-point image.
    hdr_candidate: bool = true,
};

pub const Scene = struct {
    allocator: std.mem.Allocator,
    platform: *const types.Platform,
    annotations: *const AnnotationList,
    selection: Rect,
    rotation: Rotation,

    // Render scaled pins once at source resolution. Never resample the
    // preview into the saved image or change the editor's undo snapshots.
    pub fn pin(self: Scene, pixels: [*]const u32, size: types.Size, display_scale: f32, marks: ?[]u32) ?Image {
        const w = size.width;
        const h = size.height;
        const sel = self.selection;
        const sx = @as(f32, @floatFromInt(w)) / @as(f32, @floatFromInt(sel.width()));
        const sy = @as(f32, @floatFromInt(h)) / @as(f32, @floatFromInt(sel.height()));
        const scale = display_scale * (if (w >= h) sx else sy);
        var scaled = AnnotationList{};
        defer scaled.deinit(self.allocator);
        scaled.items.ensureTotalCapacity(self.allocator, self.annotations.items.items.len) catch return null;
        for (self.annotations.items.items) |*a| {
            var copy = a.clone(self.allocator) catch return null;
            copy.translate(-sel.left, -sel.top);
            copy.start = scale_point(copy.start, sx, sy);
            copy.end = scale_point(copy.end, sx, sy);
            if (copy.number_at) |pt| copy.number_at = scale_point(pt, sx, sy);
            if (a.lens_at) |pt| copy.lens_at = scale_point(.{ .x = pt.x - sel.left, .y = pt.y - sel.top }, sx, sy);
            for (copy.stroke_points.items, 0..) |*v, i| v.* *= if (i % 2 == 0) sx else sy;
            copy.measure_text(self.platform, scale);
            scaled.items.appendAssumeCapacity(copy);
        }
        const count = @as(usize, @intCast(w)) * @as(usize, @intCast(h));
        const out = self.buffer(count, marks) orelse return null;
        if (marks != null) @memset(out, 0) else @memcpy(out, pixels[0..count]);
        var dst = draw.Surface{ .pixels = out.ptr, .stride = w, .clip = .{ .right = w, .bottom = h } };
        var bg = dst;
        bg.pixels = @constCast(pixels);
        if (marks != null) dst.background = &bg;
        scaled.render_all(null, &dst, &bg, scale, self.platform, dst.clip);
        return .{ .pixels = out, .width = w, .height = h };
    }

    fn scale_point(p: Point, sx: f32, sy: f32) Point {
        return .{
            .x = @intFromFloat(@round(@as(f32, @floatFromInt(p.x)) * sx)),
            .y = @intFromFloat(@round(@as(f32, @floatFromInt(p.y)) * sy)),
        };
    }

    fn buffer(self: Scene, count: usize, target: ?[]u32) ?[]u32 {
        if (target) |buf| return if (buf.len == count) buf else null;
        return self.allocator.alloc(u32, count) catch null;
    }

    // A plain screenshot only needs the selected rows. Leave the frozen
    // desktop untouched for a later snapshot, edit or color sample.
    pub fn read_region(self: Scene, index: i32, disp: *const types.Display, target: ?[]u32) ?Image {
        const read = self.platform.capture_read orelse return null;
        if (self.rotation.radians != 0) return null;
        // Native HDR crops tone map the selected background before drawing marks.
        if (@import("builtin").os.tag != .macos or !disp.is_hdr) {
            if (disp.pixels_bgra != null or self.annotations.items.items.len != 0) return null;
        }
        const area = self.selection.intersect(.{ .right = disp.pixel_width, .bottom = disp.pixel_height });
        if (area.is_empty()) return null;
        const pixels = self.buffer(pixel_count(area), target) orelse return null;
        if (!read(self.platform.context, index, area, pixels.ptr)) {
            if (target == null) self.allocator.free(pixels);
            return null;
        }
        return .{ .pixels = pixels, .width = area.width(), .height = area.height() };
    }

    // A caller-supplied target must match the output dimensions exactly.
    // With no target the caller owns the returned allocation.
    pub fn render(self: Scene, disp: *const types.Display, transparent: bool, target: ?[]u32) ?Image {
        const full = Rect{ .right = disp.pixel_width, .bottom = disp.pixel_height };
        const area = self.rotation.bounds(self.selection, full);
        if (area.is_empty() or self.selection.is_empty()) return null;
        const rotated = self.rotation.radians != 0;
        const output = if (rotated) self.selection else area;
        const count = pixel_count(output);
        const src = disp.pixels_bgra orelse return null;
        const stride: usize = @intCast(disp.stride_pixels);
        const start = @as(usize, @intCast(area.top)) * stride + @as(usize, @intCast(area.left));
        const w: usize = @intCast(area.width());
        const h: usize = @intCast(area.height());
        const background = src[start..][0 .. (h - 1) * stride + w];

        const pixels = self.buffer(count, target) orelse return null;
        var image = Image{ .pixels = pixels, .width = output.width(), .height = output.height() };
        const marked = self.annotations.items.items.len != 0;
        const tonemap = if (!transparent and disp.hdr_rgba16f != null and disp.hdr_white != 0 and
            disp.hdr_stride_pixels >= disp.pixel_width) self.platform.tonemap_crop else null;
        if (rotated and !marked and !transparent and tonemap == null) {
            // Sample the frozen desktop directly, even when its rows are padded.
            self.rotation.crop_rows(self.selection, area, background, stride, pixels);
            return image;
        }

        // Only rotated marks need a temporary unrotated canvas.
        const canvas = if (!rotated) pixels else self.allocator.alloc(u32, w * h) catch {
            if (target == null) self.allocator.free(pixels);
            return null;
        };
        defer if (rotated) self.allocator.free(canvas);
        // Use the source stride, not the editor's BGRA stride. Rotate only
        // after mapping the selected background and drawing the SDR marks.
        const mapped = if (tonemap) |map| blk: {
            const pitch: usize = @intCast(disp.hdr_stride_pixels);
            const offset = @as(usize, @intCast(area.top)) * pitch + @as(usize, @intCast(area.left));
            break :blk map(canvas.ptr, disp.hdr_rgba16f.? + offset * 4, @intCast(pitch * 8), area.width(), area.height(), disp.hdr_white);
        } else false;
        image.hdr_candidate = tonemap == null or mapped;
        if (transparent) {
            @memset(canvas, 0);
        } else if (!mapped) {
            if (w == stride) {
                @memcpy(canvas, background);
            } else {
                for (0..h) |y| @memcpy(canvas[y * w ..][0..w], background[y * stride ..][0..w]);
            }
        }

        if (marked) {
            const bg = draw.Surface{ .pixels = @constCast(src), .stride = disp.stride_pixels, .clip = full };
            const dst = draw.Surface{
                .pixels = canvas.ptr,
                .stride = area.width(),
                .origin_x = area.left,
                .origin_y = area.top,
                .clip = area,
                .background = if (transparent) &bg else null,
            };
            self.annotations.render_all(null, &dst, &bg, disp.scale_factor, self.platform, dst.clip);
        }
        if (rotated) self.rotation.crop(self.selection, area, canvas, pixels);
        return image;
    }
};

fn pixel_count(rect: Rect) usize {
    return @as(usize, @intCast(rect.width())) * @as(usize, @intCast(rect.height()));
}
