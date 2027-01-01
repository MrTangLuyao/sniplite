//
// image.zig
//
// Render the committed selection. UI handles, toolbars and unfinished strokes
// are never part of the output. A Scene borrows its inputs for one call.
//

const std = @import("std");
const types = @import("../platform/platform.zig");
const desktop = @import("desktop.zig");
const draw = @import("../graphics/draw.zig");
const AnnotationList = @import("../editor/history.zig").AnnotationList;
const annotation = @import("../editor/annotation.zig");
const Rotation = @import("rotation.zig").Rotation;
const translate = @import("translate.zig");
const Rect = types.Rect;
const Point = types.Point;

pub const Image = struct { pixels: []u32, width: i32, height: i32 };

pub const Scene = struct {
    allocator: std.mem.Allocator,
    platform: *const types.Platform,
    annotations: *const AnnotationList,
    selection: Rect,
    rotation: Rotation,
    view: ?*desktop.View = null,
    translation: ?*const translate.State = null,

    fn hasTranslation(self: Scene) bool {
        return if (self.translation) |t| t.hasLines() and self.rotation.radians == t.rotation.radians and self.selection.equals(t.area) else false;
    }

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
            copy.bend = scale_point(copy.bend, sx, sy);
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
        if (self.hasTranslation()) self.translation.?.renderAt(&dst, &bg, self.platform, dst.clip);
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
        if (self.hasTranslation()) return null;
        // The Mac host can also render rotations and marks in display-linear
        // RGB, then map the final crop once for the compatibility image.
        const native = @import("builtin").os.tag == .macos and (disp.is_hdr or self.view != null);
        if (!native and (self.rotation.radians != 0 or disp.pixels_bgra != null or self.annotations.items.items.len != 0)) return null;
        const area = if (self.view) |v| v.global(self.selection) else self.selection;
        if (!desktop.valid(area)) return null;
        const pixels = self.buffer(pixel_count(area), target) orelse return null;
        if (!read(self.platform.context, index, area, pixels.ptr)) {
            if (target == null) self.allocator.free(pixels);
            return null;
        }
        if (!native and disp.hdr_rgba16f != null and disp.hdr_white > 0)
            @import("../graphics/hdr.zig").map_sdr(disp, area, pixels.ptr, @intCast(area.width()), false);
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
        if (!transparent and disp.pixels_bgra == null and self.view == null) return null;
        if (!desktop.valid(area) or !desktop.valid(output)) return null;
        const w: usize = @intCast(area.width());
        const h: usize = @intCast(area.height());

        const pixels = self.buffer(count, target) orelse return null;
        const image = Image{ .pixels = pixels, .width = output.width(), .height = output.height() };
        const marked = self.annotations.items.items.len != 0;
        const has_trans = self.hasTranslation();
        if (rotated and !marked and !transparent and self.view == null and disp.hdr_rgba16f == null) {
            // Sample the frozen desktop directly, even when its rows are padded.
            const stride: usize = @intCast(disp.stride_pixels);
            const start = @as(usize, @intCast(area.top)) * stride + @as(usize, @intCast(area.left));
            const background = disp.pixels_bgra.?[start..][0 .. (h - 1) * stride + w];
            self.rotation.crop_rows(self.selection, area, background, stride, pixels);
            if (has_trans) self.render_translation(image);
            return image;
        }

        // Only rotated marks need a temporary unrotated canvas.
        const canvas = if (!rotated) pixels else self.allocator.alloc(u32, w * h) catch {
            if (target == null) self.allocator.free(pixels);
            return null;
        };
        defer if (rotated) self.allocator.free(canvas);
        const crop = @import("../graphics/hdr.zig").Crop{ .rect = self.selection, .rotation = self.rotation };
        if (transparent) {
            @memset(canvas, 0);
        } else if (self.view) |view| {
            if (!view.read(area, canvas, crop)) {
                if (target == null) self.allocator.free(pixels);
                return null;
            }
        } else {
            desktop.copy_sdr(disp, area, canvas.ptr, w, crop.inspect(disp, area, .{}, false));
        }

        if (marked or (has_trans and !rotated)) {
            const bg: ?draw.Surface = if (disp.pixels_bgra) |src| .{ .pixels = @constCast(src), .stride = disp.stride_pixels, .clip = full } else null;
            const source = if (bg) |*image_bg| image_bg else null;
            const dst = draw.Surface{
                .pixels = canvas.ptr,
                .stride = area.width(),
                .origin_x = area.left,
                .origin_y = area.top,
                .clip = area,
                .background = if (transparent) source else null,
            };
            if (marked) self.annotations.render_all(null, &dst, source, disp.scale_factor, self.platform, dst.clip);
            if (has_trans and !rotated) self.translation.?.render(&dst, source, self.platform);
        }
        if (rotated) {
            self.rotation.crop(self.selection, area, canvas, pixels);
            if (has_trans) self.render_translation(image);
        }
        return image;
    }

    fn render_translation(self: Scene, image: Image) void {
        const bounds = Rect{ .right = image.width, .bottom = image.height };
        self.translation.?.renderAt(&.{ .pixels = image.pixels.ptr, .stride = image.width, .clip = bounds }, null, self.platform, bounds);
    }
};

fn pixel_count(rect: Rect) usize {
    return @as(usize, @intCast(rect.width())) * @as(usize, @intCast(rect.height()));
}
