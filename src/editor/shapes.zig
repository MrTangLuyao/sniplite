// Single-stroke recognition. Keep the raw pen data until a candidate passes.
const std = @import("std");
const Annotation = @import("annotation.zig").Annotation;
const Point = @import("../platform/platform.zig").Point;

const Vec = struct {
    x: f32,
    y: f32,

    fn sub(a: Vec, b: Vec) Vec {
        return .{ .x = a.x - b.x, .y = a.y - b.y };
    }
    fn dot(a: Vec, b: Vec) f32 {
        return a.x * b.x + a.y * b.y;
    }
    fn cross(a: Vec, b: Vec) f32 {
        return a.x * b.y - a.y * b.x;
    }
    fn len(a: Vec) f32 {
        return @sqrt(a.dot(a));
    }
    fn pixel(a: Vec) Point {
        return .{ .x = @intFromFloat(@round(a.x)), .y = @intFromFloat(@round(a.y)) };
    }
};

const Path = struct {
    xy: []const f32,
    reverse: bool = false,

    fn at(self: Path, i: usize) Vec {
        const j = if (self.reverse) self.xy.len - 2 - 2 * i else 2 * i;
        return .{ .x = self.xy[j], .y = self.xy[j + 1] };
    }

    // Sample by distance, so a pause at a corner doesn't bias the fit.
    fn sample(self: Path, length: f32) [65]Vec {
        var out: [65]Vec = undefined;
        out[0] = self.at(0);
        var j: usize = 1;
        var walked: f32 = 0;
        for (1..self.xy.len / 2) |i| {
            const a = self.at(i - 1);
            const d = self.at(i).sub(a);
            const step = d.len();
            if (step == 0) continue;
            while (j < 64) : (j += 1) {
                const offset = length * @as(f32, @floatFromInt(j)) / 64 - walked;
                if (offset > step) break;
                out[j] = .{ .x = a.x + d.x * offset / step, .y = a.y + d.y * offset / step };
            }
            walked += step;
        }
        @memset(out[j..], self.at(self.xy.len / 2 - 1));
        return out;
    }
};

// Measure the shaft separately from the head. A hand drawn head can
// retrace the tip, cross the shaft, or close along the base of the wings.
fn arrow(path: Path, length: f32, min_size: f32) ?Point {
    const tail = path.at(0);
    const n = path.xy.len / 2;
    var head = tail;
    var size: f32 = 0;
    for (1..n) |i| {
        const r = path.at(i).sub(tail).len();
        if (r > size) {
            size = r;
            head = path.at(i);
        }
    }
    if (size < min_size or length < size * 1.13 or length > size * 3.1) return null;
    const axis = head.sub(tail);
    var shaft: f32 = 0;
    var tip: usize = 1;
    while (tip < n) : (tip += 1) {
        const p = path.at(tip);
        shaft += p.sub(path.at(tip - 1)).len();
        if (p.sub(head).len() < size * 0.10) break;
        if (@abs(axis.cross(p.sub(tail))) > size * size * 0.09) return null;
    }
    if (tip + 2 >= n or shaft > size * 1.28) return null;

    // Compare the two outermost wings instead of rejecting individual
    // samples near the centerline (especially on a rounded return stroke).
    var wings: [2]Vec = @splat(.{ .x = 0, .y = 0 });
    var changes: usize = 0;
    var previous: ?usize = null;
    for (tip..n) |i| {
        const d = head.sub(path.at(i));
        const p = Vec{ .x = axis.dot(d) / size / size, .y = axis.cross(d) / size / size };
        if (p.len() > 0.62) return null;
        if (p.len() < 0.06 or p.x < 0.035 or @abs(p.y) < 0.035) continue;
        const side = @intFromBool(p.y > 0);
        if (previous != null and previous != side) changes += 1;
        previous = side;
        if (@abs(p.y) > @abs(wings[side].y)) wings[side] = p;
    }
    if (changes != 1) return null;
    for (wings) |wing| {
        if (wing.x < 0.24 * wing.len() or @abs(wing.y) < 0.17 * wing.len()) return null;
    }
    const a = wings[0].len();
    const b = wings[1].len();
    if (@min(a, b) < 0.06 or @min(a, b) < 0.32 * @max(a, b)) return null;
    return head.pixel();
}

// Match a second pen stroke in the shaft's coordinate system. Keep
// the original line endpoints even if the head misses the tip slightly.
pub fn matchesHead(line: *const Annotation, stroke: *const Annotation, scale: f32) bool {
    const path = Path{ .xy = stroke.stroke_points.items };
    const n = path.xy.len / 2;
    if (n < 3) return false;
    const tip = Vec{ .x = @floatFromInt(line.end.x), .y = @floatFromInt(line.end.y) };
    const axis = Vec{ .x = @floatFromInt(line.end.x - line.start.x), .y = @floatFromInt(line.end.y - line.start.y) };
    const size = axis.len();
    if (size < 24 * scale) return false;
    const reach = @max(20 * scale, size * 0.65);
    var apex = path.at(0);
    var length: f32 = 0;
    for (0..n) |i| {
        const p = path.at(i);
        if (p.sub(tip).len() > reach) return false;
        if (p.sub(apex).dot(axis) > 0) apex = p;
        if (i > 0) length += p.sub(path.at(i - 1)).len();
    }
    if (apex.sub(tip).len() > std.math.clamp(size * 0.12, 7 * scale, 24 * scale)) return false;

    var wings: [2]Vec = @splat(apex);
    for (0..n) |i| {
        const p = path.at(i);
        const across = axis.cross(p.sub(apex));
        const side = @intFromBool(across > 0);
        if (@abs(across) > @abs(axis.cross(wings[side].sub(apex)))) wings[side] = p;
    }
    for (wings) |wing| {
        const d = apex.sub(wing);
        if (d.dot(axis) / size < @max(4 * scale, 0.33 * d.len()) or
            @abs(d.cross(axis)) / size < @max(3 * scale, 0.20 * d.len())) return false;
    }
    const a = apex.sub(wings[0]).len();
    const b = apex.sub(wings[1]).len();
    const short = @min(a, b);
    if (short < 0.32 * @max(a, b) or length > 2.45 * (a + b) or
        apex.sub(tip).len() > @max(5 * scale, short * 0.72)) return false;

    // Require the ink to follow both arms. A closed head may also trace
    // the base. This keeps nearby circles, crosses and scribbles separate.
    const closed = path.at(0).sub(path.at(n - 1)).len() <= short * 0.55;
    const samples = path.sample(length);
    var total: f32 = 0;
    for (samples) |p| {
        var err = @min(edgeDistance(p, apex, wings[0]), edgeDistance(p, apex, wings[1]));
        if (closed) err = @min(err, edgeDistance(p, wings[0], wings[1]));
        if (err > @max(3 * scale, short * 0.38)) return false;
        total += err;
    }
    return total <= samples.len * @max(1.5 * scale, short * 0.15);
}

fn edgeDistance(p: Vec, a: Vec, b: Vec) f32 {
    const edge = b.sub(a);
    const delta = p.sub(a);
    const t = std.math.clamp(delta.dot(edge) / edge.dot(edge), 0, 1);
    return delta.sub(.{ .x = edge.x * t, .y = edge.y * t }).len();
}

// Use the longest sampled chord as a base, then fit the opposite corner.
// Check the whole outline, not just the extrema, to reject loops and zigzags.
fn triangle(path: Path, samples: *const [65]Vec, length: f32, gap: f32, scale: f32) ?[3]Vec {
    var a = samples[0];
    var b = a;
    var longest: f32 = 0;
    for (samples, 0..) |p, i| {
        for (samples[i + 1 ..]) |q| {
            const v = p.sub(q);
            if (v.dot(v) > longest) {
                longest = v.dot(v);
                a = p;
                b = q;
            }
        }
    }
    const base = @sqrt(longest);
    if (base < 24 * scale or gap > base * 0.23) return null;
    // Refine each corner against the original samples, including sharp
    // turns between two equally spaced samples.
    var vertices = [3]Vec{ a, b, a };
    for ([_]usize{ 2, 0, 1 }) |k| {
        const start = vertices[(k + 1) % 3];
        const edge = vertices[(k + 2) % 3].sub(start);
        var best: f32 = 0;
        for (0..path.xy.len / 2) |i| {
            const p = path.at(i);
            const dist = @abs(edge.cross(p.sub(start)));
            if (dist > best) {
                best = dist;
                vertices[k] = p;
            }
        }
    }
    const x, const y, const z = vertices;
    const twice_area = @abs(y.sub(x).cross(z.sub(x)));
    const height = twice_area / base;
    if (height < @max(12 * scale, base * 0.16) or gap > height * 0.5) return null;
    const perimeter = x.sub(y).len() + y.sub(z).len() + z.sub(x).len();
    if (length + gap > perimeter * 1.28) return null;
    var signed: f32 = 0;
    var prev = samples[64];
    var error_sum: f32 = 0;
    for (samples) |p| {
        signed += prev.sub(x).cross(p.sub(x));
        prev = p;
        const err = @min(edgeDistance(p, x, y), edgeDistance(p, y, z), edgeDistance(p, z, x));
        if (err > height * 0.19) return null;
        error_sum += err;
    }
    if (error_sum > 65 * height * 0.068 or @abs(@abs(signed) - twice_area) > twice_area * 0.27) return null;
    return vertices;
}

fn classify(item: *Annotation, scale: f32) bool {
    const path = Path{ .xy = item.stroke_points.items };
    const n = path.xy.len / 2;
    if (n < 2) return false;
    const first = path.at(0);
    const last = path.at(n - 1);
    const chord = last.sub(first);
    const span = chord.len();
    var length: f32 = 0;
    for (1..n) |i| length += path.at(i).sub(path.at(i - 1)).len();
    const minimum = 24 * scale;
    if (length < minimum) return false;
    if (span >= minimum and length <= span * 1.14) {
        const tolerance = @max(2 * scale, span * 0.035);
        for (1..n - 1) |i| {
            if (@abs(chord.cross(path.at(i).sub(first))) > tolerance * span) return false;
        }
        item.tool = .line;
        item.start = first.pixel();
        item.end = last.pixel();
        return true;
    }
    if (n < 4) return false;
    const w: f32 = @floatFromInt(item.end.x - item.start.x);
    const h: f32 = @floatFromInt(item.end.y - item.start.y);
    const minor = @min(w, h);
    const major = @max(w, h);
    if (span <= major * 0.33 and major >= minimum and minor >= 12 * scale) {
        const outline = path.sample(length);
        if (triangle(path, &outline, length, span, scale)) |vertices| {
            // A closed four-point polyline keeps the pen's style and moves
            // as one annotation. The input already holds at least four points.
            item.stroke_points.clearRetainingCapacity();
            for (0..4) |i| {
                const v = vertices[i % 3];
                item.stroke_points.appendAssumeCapacity(v.x);
                item.stroke_points.appendAssumeCapacity(v.y);
            }
            return true;
        }
    }
    if (span > minor * 0.30) {
        for ([_]bool{ false, true }) |reverse| {
            const candidate = Path{ .xy = path.xy, .reverse = reverse };
            if (arrow(candidate, length, minimum)) |tip| {
                item.tool = .arrow;
                item.start = candidate.at(0).pixel();
                item.end = tip;
                return true;
            }
        }
        return false;
    }
    if (minor < 14 * scale or major < minimum or length > (w + h) * 2.45) return false;

    // Map the bounding box to [-1,1]^2. An ellipse has unit Euclidean
    // radius; a rectangle has unit max-norm. Signed area rejects retracing.
    const origin = Vec{ .x = @floatFromInt(item.start.x), .y = @floatFromInt(item.start.y) };
    const samples = path.sample(length);
    var area: f32 = 0;
    var ellipse_error: f32 = 0;
    var rect_error: f32 = 0;
    var corners: u4 = 0;
    var prev = Vec{ .x = 0, .y = 0 };
    var initial = prev;
    for (samples, 0..) |sample, i| {
        const d = sample.sub(origin);
        const p = Vec{ .x = 2 * d.x / w - 1, .y = 2 * d.y / h - 1 };
        if (i == 0) initial = p;
        area += prev.cross(p) * 0.5;
        prev = p;
        const radius = p.len();
        if (radius < 0.72) return false;
        ellipse_error += @abs(radius - 1);
        rect_error += 1 - @max(@abs(p.x), @abs(p.y));
        if (@min(@abs(p.x), @abs(p.y)) > 0.78) {
            const index: u2 = (if (p.x > 0) @as(u2, 2) else 0) + @as(u2, @intFromBool(p.y > 0));
            corners |= @as(u4, 1) << index;
        }
    }
    area = @abs(area + prev.cross(initial) * 0.5);
    if (corners == 15 and area > 3.38 and area < 4.35 and rect_error < 65 * 0.09 and rect_error < ellipse_error) {
        item.tool = .rect;
        return true;
    }
    if (area < 2.65 or area > 3.55 or ellipse_error > 65 * 0.095 or ellipse_error >= rect_error) return false;
    item.tool = .ellipse;
    if (minor >= 0.87 * major) {
        // Inscribe a circle without extending beyond the captured region.
        const side = @min(item.end.x - item.start.x, item.end.y - item.start.y);
        item.start.x += @divTrunc(item.end.x - item.start.x - side, 2);
        item.start.y += @divTrunc(item.end.y - item.start.y - side, 2);
        item.end = .{ .x = item.start.x + side, .y = item.start.y + side };
    }
    return true;
}

pub fn recognize(item: *Annotation, allocator: std.mem.Allocator, scale: f32) void {
    if (!classify(item, scale) or item.tool == .pen) return;
    item.stroke_points.deinit(allocator);
    item.stroke_points = .empty;
    item.fill_style = .outline;
    item.line_style = .solid;
}
