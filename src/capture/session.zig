//
// session.zig
//
// Multi-display interactive capture overlay state machine matching original sniplite:
// smart snap, 8-handle resize, 12 annotation tools, Shift constraints, endpoint grab,
// historical restyling, eyedropper sampling, full undo/redo, and zero-upload layers.
//

const std = @import("std");
const features = @import("features");
const commands = @import("../core/action.zig");
const types = @import("../platform/platform.zig");
const draw = @import("../graphics/draw.zig");
const strips = @import("cut.zig");
const Damage = @import("../editor/damage.zig").Damage;
const AnnotationList = @import("../editor/history.zig").AnnotationList;
const annotation = @import("../editor/annotation.zig");
const shapes = @import("../editor/shapes.zig");
const TextCursor = @import("../editor/text.zig").Cursor;
const toolbar = @import("../ui/views/capture_bar.zig");
const ui_style = @import("../ui/theme.zig");
const events = @import("../core/events.zig");
const capture_image = @import("image.zig");
const hdr_png = @import("../graphics/hdr.zig");
const desktop = @import("desktop.zig");
const config = @import("../core/config.zig");
const i18n = @import("../core/i18n.zig");

const shape = @import("shape.zig");
const rotation_ui = @import("rotation.zig");
const Rotation = rotation_ui.Rotation;
const Point = types.Point;
const Rect = types.Rect;
const ToolKind = annotation.ToolKind;

const dim_kinds = [_]types.LayerKind{ .dim_top, .dim_bottom, .dim_left, .dim_right };
const frame_kinds = [_]types.LayerKind{ .frame_top, .frame_bottom, .frame_left, .frame_right };
const DIM_PREMUL_BGRA: u32 = 0x70000000;

// An entry point chooses one purpose before the host presents frame one.
// Committing a selection consumes it. Interrupting a drag keeps it.
pub const Intent = enum { edit, picker, copy, pin, record, gif, long, ocr_show, ocr_copy };

const Phase = enum {
    idle,
    choosing,
    dragging_select,
    editing,
    moving_select,
    rotating,
    resizing_select,
    drawing_anno,
    moving_anno,
    grabbing_endpoint,
};

const selection_ui = @import("selection.zig");
const ResizeHandle = selection_ui.ResizeHandle;
const magnifier = @import("magnifier.zig");

const recognition = @import("recognition.zig");
const translate = @import("translate.zig");
const translation_job = @import("translation_job.zig");
const output_types = @import("output.zig");
pub const CaptureSink = output_types.CaptureSink;
const CaptureReply = output_types.CaptureReply;
const Picker = @import("picker.zig").Picker;

// Complete state for an active multi-display screenshot session.
pub const OverlaySession = struct {
    allocator: std.mem.Allocator,
    platform: *const types.Platform,
    cfg: *config.Config,

    // Process-only bindings never enter the preferences document.
    temporary: config.TemporaryKeys = @splat(@splat(0)),

    stream: events.Stream = .{},
    phase: Phase = .idle,
    intent: Intent = .edit,
    picker: Picker = .{},
    // Only completed module installations are exposed to the editor.
    modules: struct { ocr: bool = false } = .{},
    ocr: recognition.Panel = .{},
    line_read: ?*ReadCtx = null,
    line_cache: ?recognition.Lines = null,
    translate: translate.State = .{ .allocator = undefined },
    trans_request: ?*TranslateCtx = null,
    bing_form: if (features.ocr) translation_job.BingForm else struct {} = .{},
    trans_stale: Rect = .{},
    sampling_color: bool = false,

    displays: types.DisplayList = .{},
    view: ?*desktop.View = null,
    active_display: i32 = 0,
    last_region: Rect = .{},
    last_screen: Rect = .{},

    snap_rects: [types.MAX_SNAP_RECTS]Rect = @splat(.{}),
    snap_count: usize = 0,
    snap_index: usize = 0,
    snap_manual: bool = false,
    snap_point: Point = .{},
    round_radius: i32 = 0,
    round_active: bool = false,
    pin_edit: bool = false,
    cut: ?struct { anchor: ?Point = null, band: Rect = .{} } = null,
    pin_offset: Point = .{},
    pin_before_drag: Point = .{},
    stitch_canvas: []u32 = &.{},
    suppress_first_frame: bool = false,
    requested_selection: ?Rect = null,
    capture_target: union(enum) { none, desktop, region: Rect } = .none,
    sink: ?CaptureSink = null,
    sink_ctx: ?*anyopaque = null,
    sink_wants_png: bool = true,
    // A scrolling screenshot outlives its overlay. Keep the original
    // selection and waiter separate from unrelated editor sessions.
    scroll_reply: ?CaptureReply = null,
    detached: recognition.Recognition = .{},
    size_editor: ?toolbar.SizeEditor = null,
    badge_rect: Rect = .{},
    magnifier_rect: Rect = .{},
    bar_position: ?Point = null,
    bar_grab: ?struct { offset: Point, before: ?Point, moved: bool = false } = null,
    rotation: Rotation = .{},
    rotation_before_drag: Rotation = .{},
    resize_fraction: [2]f32 = .{ 0, 0 },

    cursor: Point = .{},
    drag_anchor: Point = .{},
    selection: Rect = .{},
    selection_before_drag: Rect = .{},
    active_handle: ResizeHandle = .none,

    active_tool: ToolKind = .none,
    groups: toolbar.Groups = .{},
    custom_sizes: [13]i32 = @splat(0),
    stroke_color: u32 = 0,
    popup: toolbar.Popup = .{},
    sliding: bool = false,
    output_serial: u64 = 0,
    command_notices: ?bool = null,
    capture_notices: bool = true,
    revision: u64 = 1,
    handle_size: i32 = 0,
    handle_display: i32 = 0,
    handle_angle: f32 = 0,
    recent_brush: ?usize = null,
    brush_until_ms: f64 = 0,
    original_cursor: Point = .{},
    resize_anno: ResizeHandle = .none,
    canvas_area: Rect = .{},
    canvas_bounds: Rect = .{},
    canvas_tracks_selection: bool = false,
    damage: ?Damage = null,
    size_index: u8 = 1,
    color_index: u8 = 0,
    fill_style: annotation.FillStyle = .outline,
    line_style: annotation.LineStyle = .solid,
    marker_alpha: u8 = 230,
    random_mosaic: bool = false,
    mosaic_seed_counter: u32 = 1,
    text_style: u8 = annotation.TEXT_SHADOW,
    lens_zoom_milli: i32 = 3000,

    hover: toolbar.Hover = .{},
    key_focus: bool = false,
    tooltip_visible: bool = false,
    picked_anno: ?usize = null,
    typing_text: bool = false,
    ime_active: bool = false,
    text_cursor: TextCursor = .{},
    caption_style: u8 = annotation.TEXT_SHADOW,
    caption_frame: bool = true,
    caption_tail: bool = true,
    text_background: bool = true,
    alt_held: bool = false,
    alt_drag: bool = false,
    dragging_caption: bool = false,
    number_editor: ?struct { original: u32, replace: bool = true } = null,

    // Snapshots borrow the face name for the lifetime of this capture.
    families: std.ArrayList([:0]const u8) = .empty,
    family: ?[*:0]const u8 = null,
    retained_family: ?[:0]const u8 = null,
    grab_part: annotation.GrabPart = .body,
    edit_snapshot: ?annotation.Annotation = null,
    live_anno: ?annotation.Annotation = null,
    annotations: AnnotationList = .{},
    tb_layout: toolbar.ToolbarLayout = .{},

    canvas_buf: []u32 = &.{},
    drag_buf: []u32 = &.{},
    drag_image: ?struct { frame: Rect, start: Point } = null,
    toolbar_buf: []u32 = &.{},
    propbar_buf: []u32 = &.{},
    handles_buf: []u32 = &.{},
    round_buf: []u32 = &.{},
    tooltip_buf: []u32 = &.{},
    magnifier_buf: []u32 = &.{},
    badge_buf: []u32 = &.{},
    show_hex: bool = false,

    dirty_layers: bool = false,
    dirty_canvas: bool = false,
    dirty_toolbar: bool = false,
    hover_main: bool = false,
    hover_prop: bool = false,
    dirty_popup: bool = false,
    dirty_tooltip: bool = false,
    dirty_magnifier: bool = false,
    dirty_badge: bool = false,
    last_badge_w: i32 = -1,
    badge_width: i32 = 0,
    last_badge_h: i32 = -1,
    last_badge_angle: ?i32 = null,
    badge_range: desktop.SourceRange = .sdr,
    badge_scale: f32 = 0,
    last_arrow_size: i32 = 0,

    // Initialize an idle overlay controller bound to platform and config.
    pub fn init(allocator: std.mem.Allocator, platform: *const types.Platform, cfg: *config.Config) OverlaySession {
        return .{
            .allocator = allocator,
            .platform = platform,
            .cfg = cfg,
            .translate = translate.State.init(allocator),
        };
    }

    // After releasing the snapshots, keep only the selected name. A new
    // capture can enumerate a fresh list without invalidating that name.
    fn clear_families(self: *OverlaySession, keep_selection: bool) void {
        if (!keep_selection) self.family = null;
        if (self.retained_family) |name| {
            if (name.ptr != self.family) self.allocator.free(name);
        }
        for (self.families.items) |name| {
            if (name.ptr != self.family) self.allocator.free(name);
        }
        self.retained_family = if (self.family) |name| std.mem.span(name) else null;
        self.families.deinit(self.allocator);
        self.families = .empty;
    }

    // Free all retained scratch buffers and annotation history.
    pub fn deinit(self: *OverlaySession) void {
        self.set_hover(.{}, false);
        self.dismiss_ocr(true);
        self.cancel_translation();
        if (features.ocr) {
            if (self.line_read) |job| job.owner = null;
        }
        self.clear_lines();
        self.translate.deinit();
        self.clear_live_anno();
        self.clear_edit_snapshot();
        self.annotations.deinit(self.allocator);
        self.clear_families(false);
        self.release_surfaces();
    }

    // A host may present the last frame until the new one is uploaded.
    // Return the old storage for release after rendering, including on resize.
    noinline fn prepare_surface(self: *OverlaySession, buf: *[]u32, size: usize) ?[]u32 {
        if (buf.len >= size) return &.{};
        const old = buf.*;
        buf.* = self.allocator.alloc(u32, size) catch return null;
        return old;
    }

    // Scratch layers are copied on upload and fully redrawn on reuse.
    noinline fn prepare_scratch(self: *OverlaySession, buf: *[]u32, size: usize) bool {
        if (buf.len < size) {
            const old = self.prepare_surface(buf, size) orelse return false;
            self.allocator.free(old);
        }
        return true;
    }

    fn release_surfaces(self: *OverlaySession) void {
        self.leave_desktop();
        self.drag_image = null;
        @import("pages.zig").release(self.stitch_canvas);
        self.stitch_canvas = &.{};
        for ([_]*[]u32{ &self.canvas_buf, &self.drag_buf, &self.toolbar_buf, &self.propbar_buf, &self.handles_buf, &self.round_buf, &self.tooltip_buf, &self.magnifier_buf, &self.badge_buf }) |buffer| {
            self.allocator.free(buffer.*);
            buffer.* = &.{};
        }
    }

    // Return true when an interactive capture overlay is open.
    pub fn is_active(self: *const OverlaySession) bool {
        return self.phase != .idle;
    }

    // Native text composition and selection stay in the editing phase.
    // A delayed command must not commit or dismiss either interaction.
    pub fn settled(self: *const OverlaySession, session: u64) bool {
        return self.ready(session) and !self.is_editing_text() and !self.text_cursor.dragging;
    }

    fn ready(self: *const OverlaySession, session: u64) bool {
        return self.cut == null and self.phase == .editing and session == self.stream.session and self.number_editor == null and self.size_editor == null and self.bar_grab == null and !self.sliding and self.popup.count == 0 and !self.sampling_color;
    }

    fn emit(self: *OverlaySession, kind: events.Kind, detail: u32) void {
        self.emit_input(kind, detail, 0, 0);
    }

    fn emit_input(self: *OverlaySession, kind: events.Kind, detail: u32, modifiers: u32, wheel: f32) void {
        if (self.stream.mask & @backingInt(kind) == 0) return;
        self.stream.push(.{
            .kind = kind,
            .detail = detail,
            .display = self.active_display,
            .point = self.cursor,
            .selection = self.selection,
            .tool = @backingInt(self.active_tool),
            .angle = self.rotation.radians,
            .modifiers = modifiers,
            .wheel = wheel,
        });
    }

    pub fn has_ocr(self: *const OverlaySession) bool {
        return features.ocr and self.modules.ocr and self.cfg.ocr_enabled and self.platform.ocr_recognize_async != null;
    }

    // Translation needs local line recognition, independently of the OCR panel.
    pub fn has_translation(self: *const OverlaySession) bool {
        return features.ocr and self.modules.ocr and self.cfg.translate_enabled and
            self.platform.ocr_lines_async != null and self.platform.http_post_async != null;
    }

    pub fn set_ocr_installed(self: *OverlaySession, ready_now: bool) void {
        if (self.modules.ocr == ready_now) return;
        self.modules.ocr = ready_now;
        self.refresh_text_tools();
    }

    pub fn refresh_text_tools(self: *OverlaySession) void {
        if (!features.ocr or !self.is_active()) return;
        if (!self.has_ocr()) self.dismiss_ocr(true);
        if (!self.has_translation()) {
            self.cancel_translation();
            if (self.translate.hasLines()) self.remove_translation();
            self.bing_form = .{};
            if (!self.has_ocr()) self.clear_lines();
        }
        self.set_hover(.{}, false);
        self.key_focus = false;
        self.bar_grab = null;
        self.popup = .{};
        self.dirty_popup = true;
        self.dirty_toolbar = true;
        self.dirty_layers = true;
        self.flush_layers();
    }

    fn style_for(self: *const OverlaySession, tool: ToolKind) u8 {
        return if (tool == .number) self.caption_style else self.text_style;
    }

    // Build current PropBarState reflecting either a picked annotation or active tool defaults.
    fn current_prop_state(self: *const OverlaySession) toolbar.PropBarState {
        if (self.picked_anno) |idx| {
            if (idx < self.annotations.items.items.len) {
                const a = &self.annotations.items.items[idx];
                const movable = a.tool != .text or a.text_utf8.items.len != 0;
                return .{
                    .tool = a.tool,
                    .groups = self.groups,
                    .pin_edit = self.pin_edit,
                    .show_ocr = self.has_ocr(),
                    .show_translate = self.has_translation(),
                    .composed = self.annotations.base != null,
                    .cutting = self.cut_pending(),
                    .custom_size = a.custom_size,
                    .zoom = a.lens_zoom_milli,
                    .zoom_limit = if (a.tool == .lens) a.lens(self.selection).limit else 6000,
                    .can_front = movable and idx + 1 < self.annotations.items.items.len,
                    .can_back = movable and idx > 0,
                    .size_index = a.size_index,
                    .picked_color = a.color_rgb,
                    // A custom swatch may have changed since this layer was drawn.
                    .color_index = if (self.cfg.palette[self.color_index] == a.color_rgb) self.color_index else types.PALETTE_SIZE,
                    .fill_style = a.fill_style,
                    .line_style = a.line_style,
                    .uniform_arrow = a.uniform_arrow,
                    .random_mosaic = a.mosaic_seed != 0,
                    .marker_alpha = a.alpha,
                    .text_style = a.text_style,
                    .family = a.family,
                    .caption_frame = a.caption_frame,
                    .caption_tail = a.caption_tail,
                    .has_picked = true,
                    .sampling_color = self.sampling_color,
                };
            }
        }
        return .{
            .tool = self.active_tool,
            .cutting = self.cut_pending(),
            .composed = self.annotations.base != null,
            .groups = self.groups,
            .pin_edit = self.pin_edit,
            .show_ocr = self.has_ocr(),
            .show_translate = self.has_translation(),
            .custom_size = self.custom_sizes[@backingInt(self.active_tool)],
            .zoom = self.lens_zoom_milli,
            .size_index = self.size_index,
            .color_index = self.color_index,
            .fill_style = self.fill_style,
            .line_style = self.line_style,
            .uniform_arrow = self.cfg.uniform_arrow,
            .random_mosaic = self.random_mosaic,
            .marker_alpha = self.marker_alpha,
            .text_style = self.style_for(self.active_tool),
            .family = self.family,
            .caption_frame = if (self.active_tool == .number) self.caption_frame else self.text_background,
            .caption_tail = self.caption_tail,
            .has_picked = false,
            .sampling_color = self.sampling_color,
        };
    }

    // Translate desktop pixels to the display-local coordinates used by the editor.
    fn locate_pointer(self: *const OverlaySession, event: *types.PointerEvent) bool {
        for (self.displays.displays[0..@intCast(self.displays.count)], 0..) |d, i| {
            if (!d.bounds.contains(event.x, event.y)) continue;
            event.display_index = @intCast(i);
            event.x -= d.bounds.left;
            event.y -= d.bounds.top;
            return true;
        }
        return false;
    }

    // Preselect an editable rectangle without presenting a hover preview first.
    pub fn begin_region(self: *OverlaySession, box: Rect) bool {
        if (self.is_active() or self.requested_selection != null or box.is_empty()) return false;
        self.requested_selection = box;
        defer self.requested_selection = null;
        return self.begin(.edit);
    }

    // An interactive command may finish after the dispatch that opened it.
    // A later command has its own policy, independent of the current overlay.
    pub fn notices_enabled(self: *const OverlaySession) bool {
        return self.command_notices orelse (!self.is_active() or self.capture_notices);
    }

    // Start a new interactive capture session across all monitors.
    pub fn begin(self: *OverlaySession, intent: Intent) bool {
        if (self.phase != .idle) return false;
        if (!features.record and (intent == .record or intent == .gif)) return false;
        if ((intent == .ocr_show or intent == .ocr_copy) and !self.has_ocr()) return false;
        const cap_begin = self.platform.capture_begin orelse return false;

        // The native host can now choose a small live tile instead of a full capture.
        self.intent = intent;
        self.picker.click = .idle;
        self.picker.length = 0;
        self.picker.ready = false;
        self.displays = .{};
        if (!cap_begin(self.platform.context, &self.displays) or self.displays.count <= 0) {
            self.intent = .edit;
            return false;
        }

        self.phase = .choosing;
        self.capture_notices = self.command_notices orelse true;
        self.pin_edit = false;
        self.cut = null;
        self.pin_offset = .{};
        self.size_editor = null;
        self.badge_rect = .{};
        self.magnifier_rect = .{};
        self.bar_position = null;
        self.rotation = .{};
        self.resize_fraction = .{ 0, 0 };
        self.last_arrow_size = 0;
        self.last_badge_angle = null;
        self.snap_manual = false;
        self.round_radius = 0;
        self.round_active = false;
        self.groups = if (self.cfg.remember_tools) .{
            .shape = @fromBackingInt(@intCast(self.cfg.shape_tool)),
            .brush = @fromBackingInt(@intCast(self.cfg.brush_tool)),
            .stroke = self.cfg.stroke_choice,
        } else .{};
        self.line_style = @fromBackingInt(@intCast(self.groups.stroke % 3));
        if (self.groups.stroke >= 3) self.cfg.uniform_arrow = self.groups.stroke >= 6;
        self.popup = .{};
        self.sliding = false;
        self.bar_grab = null;
        self.recent_brush = null;
        self.handle_size = 0;
        self.canvas_area = .{};
        self.canvas_bounds = .{};
        self.canvas_tracks_selection = false;
        self.damage = null;
        self.custom_sizes = @splat(0);
        if (!self.cfg.remember_tools) self.caption_style = annotation.TEXT_SHADOW;
        self.text_style = if (self.cfg.remember_tools) self.cfg.text_style else annotation.TEXT_SHADOW;
        self.cursor = .{};
        self.alt_held = false;
        self.alt_drag = false;
        self.resize_anno = .none;
        self.sampling_color = false;
        self.show_hex = self.cfg.picker_hex_default;
        self.active_display = 0;
        self.selection = .{};
        self.snap_count = 0;
        self.snap_index = 0;
        self.active_tool = .none;
        self.picked_anno = null;
        self.typing_text = false;
        self.key_focus = false;
        self.hover = .{};
        self.tooltip_visible = false;
        self.clear_live_anno();
        self.clear_edit_snapshot();
        self.annotations.clear(self.allocator);
        self.clear_families(self.cfg.remember_tools);
        self.last_badge_w = -1;
        self.last_badge_h = -1;

        self.stream.session +%= 1;
        self.emit(.begin, 0);
        if (self.suppress_first_frame) return true;
        self.setup_initial_layers();
        self.dirty_layers = true;
        // Snap before presenting when the host has a desktop cursor. Otherwise
        // let the first real pointer event supply the magnifier's coordinates.
        self.dirty_magnifier = false;
        if (self.requested_selection) |box| {
            if (self.choose_region(box)) {
                self.accept_selection(true);
                self.flush_layers();
                return true;
            }
            self.cancel();
            return false;
        }
        if (self.displays.has_cursor) {
            const pt = self.displays.cursor;
            var event = types.PointerEvent{ .x = pt.x, .y = pt.y };
            if (self.locate_pointer(&event)) {
                self.active_display = event.display_index;
                self.on_pointer(&event);
                return true;
            }
        }
        self.flush_layers();
        return true;
    }

    // Present the pin and controls together, without a desktop capture or a dimmed first frame.
    pub fn begin_pin_edit(self: *OverlaySession, frame: Rect) bool {
        if (frame.is_empty() or self.is_active()) return false;
        self.suppress_first_frame = true;
        const opened = self.begin(.edit);
        self.suppress_first_frame = false;
        if (!opened) return false;
        const disp = &self.displays.displays[0];
        if (frame.left < 0 or frame.top < 0 or frame.right > disp.pixel_width or frame.bottom > disp.pixel_height) {
            self.cancel();
            return false;
        }
        self.pin_edit = true;
        self.phase = .editing;
        self.selection = frame;
        self.setup_initial_layers();
        self.dirty_magnifier = false;
        self.emit(.selection, 0);
        self.dirty_layers = true;
        self.dirty_toolbar = true;
        self.dirty_badge = true;
        self.flush_layers();
        return true;
    }

    // Losing a monitor is different from a genuine gap in the desktop.
    // Interactive and display-ID captures select a usable screen separately.
    pub fn requires_display(self: *const OverlaySession, bounds: Rect) bool {
        return switch (self.capture_target) {
            .none => false,
            .desktop => true,
            .region => |area| !area.intersect(bounds).is_empty(),
        };
    }

    // Direct saves and automation select the same physical pixels without
    // presenting an editor or reading unrelated monitors.
    fn begin_capture(self: *OverlaySession, full: bool, requested: ?*const Rect) bool {
        if (self.is_active() or (full and requested != null)) return false;
        self.capture_target = if (requested) |r| .{ .region = r.* } else if (full) .desktop else .none;
        self.suppress_first_frame = self.capture_target != .none;
        const opened = self.begin(.edit);
        self.capture_target = .none;
        self.suppress_first_frame = false;
        if (!opened) return false;
        if (full or requested != null) {
            const box = if (requested) |r| r.* else desktop.bounds(&self.displays);
            if (!self.choose_region(box)) {
                self.cancel();
                return false;
            }
            self.emit(.selection, 0);
        }
        return true;
    }

    pub fn quick_save_area(self: *OverlaySession, area: Rect) bool {
        if (!self.begin_capture(false, &area)) return false;
        const session = self.stream.session;
        const saved = self.finish_quick_save();
        if (self.is_active() and self.stream.session == session) self.close_capture(.failure);
        return saved;
    }

    pub fn capture_to(self: *OverlaySession, full: bool, requested: ?*const Rect, sink: CaptureSink, ctx: ?*anyopaque, want_png: bool) bool {
        if (!self.begin_capture(full, requested)) return false;
        self.sink_wants_png = want_png;
        self.sink = sink;
        self.sink_ctx = ctx;
        if (full or requested != null) {
            const session = self.stream.session;
            self.finish_copy(.direct);
            if (self.is_active() and self.stream.session == session) self.close_capture(.failure);
        }
        return true;
    }

    // Resolve a desktop rectangle once for CLI, hotkeys and preselected edits.
    fn choose_region(self: *OverlaySession, box: Rect) bool {
        if (!desktop.valid(box) or !box.intersect(desktop.bounds(&self.displays)).equals(box)) return false;
        if (desktop.containing(&self.displays, box)) |i| {
            self.active_display = i;
        } else {
            if (!self.enter_desktop()) return false;
        }
        const d = &self.displays.displays[@intCast(self.active_display)];
        const r = desktop.move(box, -d.bounds.left, -d.bounds.top);
        if (r.right > d.pixel_width or r.bottom > d.pixel_height) return false;
        if (self.view) |view| {
            if (!view.includes(r)) return false;
            for (0..@intCast(view.list.count)) |i| {
                if (!view.screen(@intCast(i)).intersect(r).is_empty()) {
                    view.controls = @intCast(i);
                    break;
                }
            }
        }
        self.selection = r;
        return true;
    }

    // Promotion changes coordinates only. Leave the frozen surfaces on their
    // own adapters until a crop or a tool actually needs their pixels.
    fn enter_desktop(self: *OverlaySession) bool {
        if (self.view != null) return true;
        if (self.displays.count < 2 or self.pin_edit) return false;
        const all = desktop.bounds(&self.displays);
        if (!desktop.valid(all)) return false;
        const view = self.allocator.create(desktop.View) catch return false;
        view.* = .{ .list = self.displays, .bounds = all, .platform = self.platform, .allocator = self.allocator, .controls = self.active_display };
        self.view = view;
        const anchor = self.active_display;
        const d = &self.displays.displays[@intCast(anchor)];
        d.* = .{ .display_id = -1, .bounds = all, .scale_factor = d.scale_factor, .pixel_width = all.width(), .pixel_height = all.height(), .stride_pixels = all.width() };
        if (self.phase != .choosing and self.phase != .dragging_select) {
            const b = view.screen(anchor);
            self.selection = desktop.move(self.selection, b.left, b.top);
            self.selection_before_drag = desktop.move(self.selection_before_drag, b.left, b.top);
            self.annotations.rebase(b.left, b.top);
            if (self.bar_position) |pos| self.bar_position = view.point(anchor, pos);
            self.canvas_bounds = .{};
            self.canvas_area = .{};
            self.dirty_canvas = true;
            self.dirty_toolbar = true;
        }
        d.retained_layers = true;
        for (view.list.displays[0..@intCast(view.list.count)]) |panel| d.retained_layers = d.retained_layers and panel.retained_layers;
        self.drag_anchor = view.point(anchor, self.drag_anchor);
        self.cursor = view.point(anchor, self.cursor);
        self.snap_count = 0;
        self.snap_manual = false;
        self.handle_size = 0;
        self.dirty_layers = true;
        self.dirty_magnifier = true;
        self.dirty_badge = true;
        return true;
    }

    fn leave_desktop(self: *OverlaySession) void {
        const view = self.view orelse return;
        self.displays = view.list;
        self.view = null;
        self.active_display = view.at(self.cursor) orelse self.active_display;
        const screen = view.screen(self.active_display);
        self.cursor.x -= screen.left;
        self.cursor.y -= screen.top;
        view.deinit();
        if (self.is_active()) {
            self.setup_initial_layers();
            self.dirty_magnifier = true;
        }
    }

    pub fn output_index(self: *const OverlaySession) i32 {
        return if (self.view != null) -1 else self.active_display;
    }

    pub fn output_rect(self: *const OverlaySession) Rect {
        return if (self.view) |view| view.global(self.selection) else self.selection;
    }

    // Cancel and close the active capture overlay, releasing capture memory.
    pub fn cancel(self: *OverlaySession) void {
        self.close_capture(.cancel);
    }

    fn close_capture(self: *OverlaySession, action: commands.CaptureAction) void {
        if (self.phase == .idle) return;
        self.set_hover(.{}, false);
        self.dismiss_ocr(true);
        self.cancel_translation();
        self.clear_lines();
        self.translate.clearLines();
        self.trans_stale = .{};
        self.bing_form = .{};
        self.emit(.end, 0);
        self.phase = .idle;
        self.cut = null;
        self.intent = .edit;
        self.sampling_color = false;
        self.bar_grab = null;
        self.picked_anno = null;
        self.recent_brush = null;
        self.typing_text = false;
        self.ime_active = false;
        self.number_editor = null;
        self.clear_live_anno();
        self.clear_edit_snapshot();
        self.annotations.clear(self.allocator);
        self.clear_families(self.cfg.remember_tools);
        if (self.platform.capture_end) |end_fn| {
            end_fn(self.platform.context);
        }
        const was_scroll_editor = self.stitch_canvas.len != 0;
        const display = self.output_index();
        const region = self.output_rect();
        self.release_surfaces();
        if (was_scroll_editor) self.finish_scroll(action);
        if (self.sink) |notify| {
            const ctx = self.sink_ctx;
            self.sink = null;
            self.sink_ctx = null;
            _ = notify(ctx, display, region, null, null, 0, action, false);
        }
    }

    // Bind captured GPU background textures and solid dim/frame colors once per display.
    fn setup_initial_layers(self: *OverlaySession) void {
        const layer_get = self.platform.layer_get orelse return;
        const bind_tex = self.platform.layer_bind_texture;
        const set_solid = self.platform.layer_set_solid;
        const set_box = self.platform.layer_set_box;
        const frame_bgra = 0xFF000000 | ui_style.UiPalette.from_theme(self.cfg.is_dark()).frame_blue;

        var d_idx: i32 = 0;
        while (d_idx < self.displays.count) : (d_idx += 1) {
            const disp = &self.displays.displays[@intCast(d_idx)];
            const local_full = Rect{ .left = 0, .top = 0, .right = disp.pixel_width, .bottom = disp.pixel_height };

            const bg = layer_get(self.platform.context, d_idx, .background);
            if (bind_tex) |fn_bind| {
                if (disp.native_texture != null) {
                    fn_bind(self.platform.context, bg, disp.native_texture, disp.pixel_width, disp.pixel_height);
                }
            }
            if (set_box) |fn_box| fn_box(self.platform.context, bg, local_full, 255, true);

            const hidden_kinds = [_]types.LayerKind{ .canvas, .handles, .toolbar, .propbar, .magnifier, .size_badge, .tooltip, .direction, .popup };
            for (dim_kinds ++ frame_kinds ++ hidden_kinds, 0..) |k, i| {
                const h = layer_get(self.platform.context, d_idx, k);
                if (i < dim_kinds.len + frame_kinds.len) {
                    if (set_solid) |solid| solid(self.platform.context, h, if (i < dim_kinds.len) DIM_PREMUL_BGRA else frame_bgra);
                }
                if (set_box) |box| box(self.platform.context, h, if (k == .dim_top) local_full else .{}, 255, k == .dim_top and self.intent != .picker and !self.pin_edit);
            }
        }
    }

    fn selectable(r: Rect) bool {
        return r.width() >= 4 and r.height() >= 4;
    }

    // A click can overtake a pending move. Never expand a stale preview to
    // an unseen parent window or the whole display.
    fn snap_at(self: *const OverlaySession, p: Point) Rect {
        if (self.snap_count == 0) return .{};
        // A window behind a different foreground window can still contain
        // the press point. Only accept a recent preview at the click position.
        if (self.platform.snap_query_async != null and !self.snap_manual and
            (@abs(self.snap_point.x - p.x) > 3 or @abs(self.snap_point.y - p.y) > 3)) return .{};
        const chosen = self.snap_rects[self.snap_index];
        return if (chosen.contains(p.x, p.y)) chosen else .{};
    }

    // Receive asynchronous window/element snap rectangles from platform backend.
    pub fn on_snap_result(self: *OverlaySession, display_index: i32, rects: [*]const Rect, count: i32) void {
        if (self.phase != .choosing or self.size_editor != null or self.intent == .picker or display_index != self.active_display) return;
        const limit: usize = @intCast(@min(@max(count, 0), types.MAX_SNAP_RECTS));
        var n: usize = 0;
        for (rects[0..limit]) |r| {
            if (!selectable(r)) continue;
            // Overlapping siblings aren't parents. The wheel only expands the box.
            if (n > 0 and !r.intersect(self.snap_rects[n - 1]).equals(self.snap_rects[n - 1])) continue;
            self.snap_rects[n] = r;
            n += 1;
        }
        self.snap_point = self.cursor;
        self.snap_count = n;
        self.snap_index = 0;
        if (self.snap_manual) {
            self.snap_manual = false;
            for (self.snap_rects[0..n], 0..) |r, i| {
                if (r.equals(self.selection)) {
                    self.snap_index = i;
                    self.snap_manual = true;
                    break;
                }
            }
        }
        // Keep the latest hit chain for clicks and the wheel. A move inside
        // the same target only updates the magnifier and its collision bounds.
        const next: Rect = if (n > 0) self.snap_rects[self.snap_index] else .{};
        if (self.selection.equals(next)) return;
        self.selection = next;
        self.dirty_layers = true;
        self.dirty_badge = true;
        self.flush_layers();
    }

    // A rounded window keeps its own silhouette as the selection frame.
    fn refresh_window_shape(self: *OverlaySession, snap: bool) void {
        self.round_radius = 0;
        if (self.pin_edit or self.rotation.radians != 0 or self.selection.is_empty()) return;
        const query = self.platform.capture_window_shape orelse return;
        const rect = self.output_rect();
        var box = rect;
        var radius: i32 = 0;
        const ok = query(self.platform.context, self.output_index(), rect, &box, &radius);
        if (!ok or radius <= 0) return;
        if (snap) {
            const local = if (self.view) |view| desktop.move(box, -view.bounds.left, -view.bounds.top) else box;
            if (selectable(local)) self.selection = local;
        }
        self.round_radius = radius;
    }

    fn clear_pressed(self: *OverlaySession) void {
        if (self.bar_grab == null) return;
        self.bar_grab = null;
        self.set_hover(.{}, false);
    }

    // Losing capture is not a click. Finish edits at the last valid
    // canvas point without confirming a selection or a toolbar action.
    pub fn interrupt_pointer(self: *OverlaySession) void {
        if (self.phase == .idle) return;
        self.text_cursor.dragging = false;
        self.picker.click = .idle;
        self.popup.grab = null;
        if (self.cut) |*cut| cut.anchor = null;
        self.clear_pressed();
        if (self.sliding) self.end_slider();
        self.finish_drag(false);
        self.flush_layers();
    }

    // Handle normalized pointer events from any per-display overlay window.
    pub fn on_pointer(self: *OverlaySession, input: *const types.PointerEvent) void {
        var normalized = input.*;
        const event = &normalized;
        if (self.phase == .idle) return;
        if (event.display_index < 0 or event.display_index >= self.displays.count) return;

        // A drag can arrive in either the press window or the target window.
        const dragging = self.phase == .dragging_select or self.phase == .resizing_select or self.phase == .moving_select;
        if (self.view == null and self.displays.count > 1 and dragging and
            (event.kind == .move or event.kind == .up) and self.intent != .record and self.intent != .gif and self.intent != .long)
        {
            const from = self.displays.displays[@intCast(event.display_index)].bounds;
            const x = event.x +| from.left;
            const y = event.y +| from.top;
            const origin = self.displays.displays[@intCast(self.active_display)].bounds;
            const moving = self.phase == .moving_select;
            const crop = if (moving) desktop.move(self.selection_before_drag, x - self.drag_anchor.x, y - self.drag_anchor.y) else Rect{};
            if (!origin.contains(x, y) or (moving and !origin.intersect(crop).equals(crop))) {
                for (self.displays.displays[0..@intCast(self.displays.count)], 0..) |*other, i| {
                    if (i == self.active_display) continue;
                    if (other.bounds.contains(x, y) or (moving and !other.bounds.intersect(crop).is_empty())) {
                        if (!self.enter_desktop()) return;
                        break;
                    }
                }
            }
        }
        if (self.view) |view| {
            const p = view.point(event.display_index, .{ .x = event.x, .y = event.y });
            normalized.x = p.x;
            normalized.y = p.y;
            normalized.display_index = self.active_display;
            if (dragging) view.controls = view.at(p) orelse view.controls;
        }
        if (self.intent == .picker and self.picker.click == .held and (event.kind == .move or event.kind == .up)) {
            const d = &self.displays.displays[@intCast(event.display_index)];
            if (event.x < 0 or event.y < 0 or event.x >= d.pixel_width or event.y >= d.pixel_height) {
                normalized.x +|= d.bounds.left;
                normalized.y +|= d.bounds.top;
                if (!self.locate_pointer(&normalized)) {
                    if (event.kind == .up) self.picker.click = .idle;
                    return;
                }
            }
        }

        self.alt_held = event.modifiers & types.MOD_ALT != 0;
        // A double-click must not cancel the translation started by its first click.
        if (features.ocr and event.kind == .double_click and event.button == .left and self.phase == .editing and
            (self.trans_request != null or self.translate.hasLines()) and self.tb_layout.hit_button(event.x, event.y) == .action_trans) return;
        // A reused window can receive a double-click as the first press
        // of a new capture. Selection and controls still need that press.
        if (event.kind == .double_click and self.intent != .picker and (self.phase == .choosing or self.alt_held or self.continuing_brush() or event.modifiers & types.MOD_CTRL != 0 or
            self.over_bar(.{ .x = event.x, .y = event.y }) or self.popup.count != 0 or self.size_editor != null))
        {
            normalized.kind = .down;
        }

        // A new drag cannot release an earlier toolbar press.
        if (self.bar_grab != null and event.kind == .down and event.button == .left) {
            self.clear_pressed();
            if (event.display_index != self.active_display) self.flush_layers();
        }

        if (event.kind == .down) self.resize_fraction = .{ 0, 0 };
        if (self.phase == .choosing and self.size_editor == null and event.display_index != self.active_display) {
            self.setup_initial_layers();
            self.selection = .{};
            self.last_badge_w = -1;
            self.last_badge_h = -1;
            self.dirty_layers = true;
            self.active_display = event.display_index;
            self.picker.ready = false;
            self.snap_count = 0;
            self.snap_manual = false;
            self.snap_index = 0;
        }
        if (event.display_index != self.active_display) {
            if (event.kind == .down) self.text_cursor.dragging = false;
            if (event.kind == .up and event.button == .left) return self.interrupt_pointer();
            if (event.kind == .move and (self.hover.item != .none or self.popup.hover != null)) {
                if (self.popup.hover != null) {
                    self.popup.hover = null;
                    self.dirty_popup = true;
                }
                self.set_hover(.{}, false);
                self.flush_layers();
            }
            return;
        }

        self.original_cursor = self.cursor;
        self.cursor = .{ .x = event.x, .y = event.y };
        defer if (event.kind == .move and self.phase != .idle) self.emit_input(.motion, 0, event.modifiers, 0);
        if (self.stream.mask != 0 and event.kind != .move) {
            const detail = @as(u32, @intCast(@backingInt(event.kind))) | (@as(u32, @intCast(@backingInt(event.button))) << 8);
            self.emit_input(.pointer, detail, event.modifiers, event.wheel_delta_y);
        }
        if (self.intent == .picker) {
            // Sample on release. A double click from a reused window may
            // start a new session, so suppress only a completed pair here.
            if (event.button == .left) {
                switch (event.kind) {
                    .down => self.picker.click = .held,
                    .double_click => self.picker.click = if (self.picker.click == .released) .idle else .held,
                    .up => if (self.picker.click == .held) {
                        self.picker.click = .released;
                        self.copy_cursor_color();
                    },
                    else => {},
                }
            } else if (event.kind == .down) {
                if (event.button == .right) return self.cancel();
                if (event.button == .middle) self.copy_cursor_color();
            }
            self.dirty_magnifier = true;
            self.flush_layers();
            return;
        }
        if (self.number_editor != null) {
            if (event.kind == .wheel) return;
            if (event.kind == .down) {
                self.end_number(event.button != .right);
                if (event.button == .right) return self.flush_layers();
            }
        }
        if (self.bar_grab) |*grab| {
            if (event.kind == .down and event.button == .right) {
                self.bar_position = grab.before;
                self.clear_pressed();
            } else if (event.kind == .move or (event.kind == .up and event.button == .left)) {
                // A press anywhere on either bar can become a drag. Only a
                // release on the original control can invoke its action.
                if (!grab.moved and @abs(event.x - self.drag_anchor.x) < 4 and @abs(event.y - self.drag_anchor.y) < 4) {
                    if (event.kind == .move) return;
                    const hit = self.hover;
                    self.clear_pressed();
                    if (hit.rect.contains(event.x, event.y)) self.activate_bar_item(hit);
                    if (self.phase != .idle) self.flush_layers();
                    return;
                }
                if (!grab.moved) self.set_hover(.{}, false);
                grab.moved = true;
                self.bar_position = .{ .x = event.x - grab.offset.x, .y = event.y - grab.offset.y };
                if (event.kind == .up) self.bar_grab = null;
            } else return;
            self.dirty_layers = true;
            self.flush_layers();
            return;
        }
        if (self.size_editor) |*panel| {
            if (event.kind == .down) {
                if (event.button != .left or !panel.rect.contains(event.x, event.y)) {
                    self.close_size_editor(false);
                } else {
                    for (0..6) |i| {
                        if (!panel.item(i).contains(event.x, event.y)) continue;
                        if (i < 4) panel.select(i) else self.close_size_editor(i == 5);
                        break;
                    }
                }
                self.dirty_popup = true;
                self.flush_layers();
            }
            return;
        }
        if (self.popup.count > 0) {
            const prev = self.popup.hover;
            const first = self.popup.first;
            const grab = self.popup.grab;
            if (self.popup.pointer(event)) {
                if (prev == self.popup.hover and first == self.popup.first and grab == self.popup.grab) return;
            } else {
                if (event.kind == .up) return;
                if (event.button == .left) {
                    if (self.popup.hit(event.x, event.y)) |i| self.choose_popup(i);
                }
                self.popup = .{};
            }
            self.update_popup_hover(false);
            self.flush_layers();
            return;
        }
        if (self.sliding) {
            if (event.kind == .move or event.kind == .up) self.move_slider(event.x);
            if (event.kind == .up or (event.kind == .down and event.button == .right)) self.end_slider();
            self.flush_layers();
            return;
        }
        if (self.text_cursor.dragging) {
            self.text_cursor.dragging = event.kind == .move;
            if ((event.kind == .move or event.kind == .up) and self.is_editing_text()) {
                self.place_text_cursor(true);
                self.flush_layers();
                return;
            }
        }

        if (self.cut != null and self.cut_pointer(event)) {
            self.flush_layers();
            return;
        }
        switch (event.kind) {
            .move => self.handle_pointer_move(event),
            .down => self.handle_pointer_down(event),
            .up => self.handle_pointer_up(event),
            .double_click => self.handle_double_click(),
            .wheel => self.handle_wheel(event),
        }

        if (self.phase != .idle) self.flush_layers();
    }

    fn select_display(self: *OverlaySession) void {
        if (self.annotations.base != null or self.pin_edit or (self.phase != .choosing and self.phase != .editing)) return;
        const disp = &self.displays.displays[@intCast(self.active_display)];
        self.rotation = .{};
        self.selection = .{ .right = disp.pixel_width, .bottom = disp.pixel_height };
        self.accept_selection(false);
    }

    // A command is independent of the user's editor bindings. Keep the
    // selection available for retry if the clipboard is temporarily busy.
    pub fn quick_capture(self: *OverlaySession) void {
        if (!self.begin(.copy) or self.phase != .choosing) return;
        self.select_display();
        if (self.phase == .editing) self.flush_layers();
    }

    // A click, a typed region and a keyboard command all lock the same preview.
    fn accept_selection(self: *OverlaySession, explicit_command: bool) void {
        self.phase = .editing;
        self.emit(.selection, 0);
        self.dirty_layers = true;
        self.dirty_toolbar = true;
        self.dirty_badge = true;
        const intent = self.intent;
        self.intent = .edit;
        if (!explicit_command) self.run_selection(intent);
    }

    fn run_selection(self: *OverlaySession, intent: Intent) void {
        switch (intent) {
            .edit, .picker => {},
            .copy => self.finish_copy(.interactive),
            .pin => self.finish_pin(),
            .gif, .record => self.finish_record(intent == .gif or self.cfg.rec_format == .gif),
            .long => self.finish_long_capture(),
            .ocr_show, .ocr_copy => self.finish_ocr(intent == .ocr_copy),
        }
    }

    fn accept_preview(self: *OverlaySession, explicit_command: bool) bool {
        if (self.phase == .editing) return true;
        if (self.phase != .choosing) return false;
        const r = self.snap_at(self.cursor);
        if (r.is_empty()) return false;
        self.selection = r;
        self.accept_selection(explicit_command);
        return self.phase == .editing;
    }

    pub fn begin_sized(self: *OverlaySession) void {
        if (!self.begin(.edit)) return;
        self.open_size_editor();
        self.flush_layers();
    }

    pub fn recall(self: *OverlaySession, cmd: types.HistoryCommand) bool {
        if (cmd == .clear or (cmd == .settings and !self.cfg.keep_history)) self.last_region = .{};
        const history = self.platform.history orelse return false;
        return history(self.platform.context, @backingInt(cmd), null, 0, 0);
    }

    fn remember_capture(self: *OverlaySession, image: ?*capture_image.Image, cmd: types.HistoryCommand, last_use: bool) void {
        if (self.sink != null) return;
        if (self.pin_edit) {
            // A stitched page is a new capture, but its scaled preview is not a desktop region.
            if (self.stitch_canvas.len == 0 or self.scroll_reply != null) return;
        } else if (self.is_active() and !self.selection.is_empty()) {
            self.last_region = self.selection;
            self.last_screen = self.displays.displays[@intCast(self.active_display)].bounds;
        }
        if (!self.cfg.keep_history) return;
        const history = self.platform.history orelse return;
        const ctx = self.platform.context;
        // A direct HDR save has no clipboard bitmap. Give the host a chance
        // to store the frozen linear frame before making a compatibility copy.
        var fallback: capture_image.Image = undefined;
        const img = image orelse blk: {
            const size = self.badge_size();
            if (history(ctx, @backingInt(cmd), null, size.width, size.height)) return;
            fallback = self.build_output_image() orelse return;
            break :blk &fallback;
        };
        defer if (image == null) self.allocator.free(img.pixels);
        // An automatic save can still need these pixels after the overlay closes.
        const give = last_use and self.allocator.vtable == std.heap.c_allocator.vtable;
        const op = @backingInt(cmd) | (if (give) types.history_owned else 0);
        if (history(ctx, op, img.pixels.ptr, img.width, img.height) and give) img.pixels = &.{};
    }

    fn restore_region(self: *OverlaySession) void {
        if (self.view != null) return;
        if (!desktop.bounds(&self.displays).equals(self.last_screen) and
            desktop.containing(&self.displays, self.last_screen) == null) return;
        if (!self.choose_region(desktop.move(self.last_region, self.last_screen.left, self.last_screen.top))) return;
        self.accept_selection(true);
        self.flush_layers();
    }

    fn open_size_editor(self: *OverlaySession) void {
        const d = &self.displays.displays[@intCast(self.active_display)];
        const full = Rect{ .right = d.pixel_width, .bottom = d.pixel_height };
        const rect = if (self.phase == .choosing) self.snap_at(self.cursor) else self.selection;
        self.size_editor = toolbar.SizeEditor.open(if (rect.is_empty()) full else rect, full, d.scale_factor);
        self.dirty_popup = true;
    }

    fn close_size_editor(self: *OverlaySession, apply: bool) void {
        const panel = self.size_editor.?;
        self.size_editor = null;
        self.dirty_popup = true;
        if (apply) {
            const d = &self.displays.displays[@intCast(self.active_display)];
            self.selection = panel.value(.{ .right = d.pixel_width, .bottom = d.pixel_height });
            self.rotation = .{};
            self.dirty_canvas = true;
            self.accept_selection(false);
        } else if (self.phase == .choosing) {
            self.handle_pointer_move(&.{ .kind = .move, .display_index = self.active_display, .x = self.cursor.x, .y = self.cursor.y });
        }
    }

    // Repaint only the row whose highlight changed. Nothing is scheduled while
    // the pointer stays inside one control, even for a high-rate mouse.
    fn set_hover(self: *OverlaySession, next: toolbar.Hover, immediate: bool) void {
        self.key_focus = false;
        if (self.hover.rect.equals(next.rect) and std.meta.eql(self.hover.item, next.item)) return;
        self.hover_main = self.hover_main or self.hover.button() != next.button();
        self.hover_prop = self.hover_prop or self.hover.property() or next.property();
        self.hover = next;
        const enabled = next.item != .none and self.bar_grab == null;
        const show_now = enabled and (immediate or self.platform.tooltip_timer == null);
        self.dirty_tooltip = self.dirty_tooltip or self.tooltip_visible or show_now;
        self.tooltip_visible = show_now;
        if (self.platform.tooltip_timer) |timer| timer(self.platform.context, if (enabled and !show_now) 450 else 0);
    }

    fn update_popup_hover(self: *OverlaySession, immediate: bool) void {
        self.dirty_popup = true;
        // Opacity and command rows already show their labels.
        if (!self.popup.opacity and self.popup.commands[0] == .none and self.popup.families.len == 0) {
            if (self.popup.hover) |i| return self.set_hover(.{ .rect = self.popup.item(i), .item = .{ .variant = @intCast(i) } }, immediate);
        }
        self.set_hover(.{}, false);
    }

    pub fn show_tooltip(self: *OverlaySession) void {
        if (self.phase != .editing or self.hover.item == .none or self.bar_grab != null or self.tooltip_visible) return;
        self.tooltip_visible = true;
        self.dirty_tooltip = true;
        self.flush_layers();
    }

    fn cut_pending(self: *const OverlaySession) bool {
        return if (self.cut) |cut| !cut.band.is_empty() else false;
    }

    fn actions(self: *const OverlaySession) toolbar.Actions {
        return .{
            .undo = self.annotations.can_undo(),
            .redo = self.annotations.can_redo(),
            .capture_region = self.capture_region() != null,
            .cutting = self.cut != null,
            .pending = self.cut_pending(),
            .can_translate = self.rotation.radians == 0 or (!self.pin_edit and self.annotations.base == null),
            .can_cut = self.rotation.radians == 0 and self.intent == .edit,
            .platform = self.platform,
        };
    }

    pub fn accepts(self: *const OverlaySession, id: toolbar.ToolbarButtonId) bool {
        if (!toolbar.Actions.visible(id, self.pin_edit, self.has_ocr(), self.has_translation())) return false;
        if (self.cut != null) return self.actions().enabled(id);
        // Grouped tools and hosts without layers may have no button rectangle.
        return toolbar.button_to_tool(id) != null or self.actions().enabled(id);
    }

    // Keep Tab order in sync with the real rows, including layer controls
    // before the width presets and the sampler after the last color.
    fn step_focus(self: *OverlaySession, backwards: bool) void {
        const bar = &self.tb_layout;
        const state = self.current_prop_state();
        const available = self.actions();
        var rects = bar.button_rects ++ bar.size_rects ++ [_]Rect{bar.slider} ++ bar.action_rects ++ bar.color_rects;
        std.sort.insertion(Rect, rects[bar.button_rects.len..], {}, struct {
            fn left(_: void, a: Rect, b: Rect) bool {
                return a.left < b.left;
            }
        }.left);
        var i: usize = if (backwards) 0 else rects.len - 1;
        if (self.key_focus) {
            for (rects, 0..) |rect, index| {
                if (rect.equals(self.hover.rect)) {
                    i = index;
                    break;
                }
            }
        }
        for (0..rects.len) |_| {
            i = (i + if (backwards) rects.len - 1 else 1) % rects.len;
            const r = rects[i];
            if (r.is_empty()) continue;
            const h = bar.hover_at(r.left, r.top);
            switch (h.item) {
                .none => continue,
                .button => |id| if (!available.enabled(id)) continue,
                .action => |id| if (state.disabled(id)) continue,
                .slider => if (!state.slider_enabled()) continue,
                else => {},
            }
            self.set_hover(h, true);
            self.key_focus = true;
            break;
        }
    }

    fn focus_key(self: *OverlaySession, event: *const types.KeyEvent) bool {
        const down = event.key == .down;
        const activate = event.key == .enter or event.virtual_key == 32;
        if (self.hover.item == .slider) {
            const state = self.current_prop_state();
            const limits = state.size_range();
            if (event.virtual_key == 36 or event.virtual_key == 35) {
                self.adjust_size(state, limits[@intFromBool(event.virtual_key == 35)]);
            } else if (event.key == .left or event.key == .right) {
                self.step_size(if (event.key == .left) -1 else 1);
            } else return activate;
            return true;
        }
        if (!activate and !down) return false;
        switch (self.hover.item) {
            .button => |id| {
                if (!down) {
                    self.trigger_toolbar_button(id);
                    return true;
                }
                const tool = toolbar.button_to_tool(id) orelse return false;
                const target = toolbar.PropBarState{ .tool = tool };
                if (target.variant_count() == 0) return false;
                const current = self.current_prop_state().tool;
                for (0..target.variant_count()) |i| {
                    if (target.variant_tool(@intCast(i)) == current) break;
                } else {
                    self.select_tool(tool);
                    self.flush_layers();
                }
                self.trigger_prop_action(.variants);
            },
            .action => |id| {
                if (down and id != .variants and id != .opacity and id != .select_font) return false;
                self.trigger_prop_action(id);
            },
            .size => |i| if (activate) self.apply_size_preset(i) else return false,
            .color => |i| if (activate) self.apply_color_swatch(i) else return false,
            else => return false,
        }
        if (self.popup.count != 0) self.set_hover(.{}, false);
        return true;
    }

    pub fn hotkey(self: *const OverlaySession, slot: usize) []const u8 {
        return self.cfg.effective_key(&self.temporary, slot);
    }

    pub fn pin_shortcut(self: *const OverlaySession) config.Hotkey {
        return config.Hotkey.parse(self.hotkey(@backingInt(config.HotkeySlot.pin))) orelse .{};
    }

    // The host releases its global keys while the overlay has focus. The
    // pin key still acts on a preview or a color, as in the original picker.
    noinline fn matches(self: *const OverlaySession, event: *const types.KeyEvent, slot: config.HotkeySlot) bool {
        if (event.virtual_key == 0) return false;
        const key = config.Hotkey.parse(self.hotkey(@backingInt(slot))) orelse return false;
        return key.key == event.virtual_key and key.modifiers == event.modifiers;
    }

    // Handle normalized keyboard events while capturing or editing.
    pub fn on_key(self: *OverlaySession, event: *const types.KeyEvent) void {
        if (self.phase == .idle) return;
        self.alt_held = event.modifiers & types.MOD_ALT != 0;
        if (event.is_down) {
            self.emit_input(.key, @intCast(@backingInt(event.key)), event.modifiers, 0);
        } else if (self.phase != .rotating) return;

        if (self.cut) |cut| {
            if (event.key == .escape) {
                self.stop_cut();
                return self.flush_layers();
            }
            if (cut.anchor != null) return;
            const action = self.cfg.editor_binding(event);
            if (action == .undo or action == .redo) {
                self.trigger_toolbar_button(if (action == .undo) .action_undo else .action_redo);
                return self.flush_layers();
            }
            if (!cut.band.is_empty()) {
                if (event.key == .enter) self.apply_cut();
                return self.flush_layers();
            }
            if (event.key == .enter or action == .copy or action == .save or action == .quick_save or self.matches(event, .pin)) {
                self.stop_cut();
            } else return;
        }
        if (self.phase == .rotating) {
            if (event.is_down and event.key == .escape) {
                self.rotation = self.rotation_before_drag;
                self.phase = .editing;
                self.dirty_layers = true;
                self.dirty_badge = true;
            } else if (event.virtual_key == 0x10 or event.virtual_key == 0x12) {
                self.update_rotation(event.modifiers);
            } else return;
            return self.flush_layers();
        }
        // Only the standalone picker remembers its format and stays open.
        if (self.size_editor == null and (self.intent == .picker or self.phase == .choosing or self.phase == .dragging_select)) {
            if (event.virtual_key == 0x10 or event.key == .tab) {
                self.show_hex = !self.show_hex;
                if (self.intent == .picker) self.cfg.picker_hex_default = self.show_hex;
                self.dirty_magnifier = true;
                return self.flush_layers();
            }
            var key = event.*;
            // Shift can stay held for C, but Shift+F8 and F8 are distinct.
            if (key.modifiers == types.MOD_SHIFT and key.virtual_key <= 'Z') key.modifiers = 0;
            if ((self.intent == .picker and (key.key == .enter or self.matches(event, .pin))) or self.cfg.editor_binding(&key) == .color) {
                self.copy_cursor_color();
                if (self.intent == .picker) {
                    self.dirty_magnifier = true;
                    self.flush_layers();
                }
                return;
            }
            if (self.intent == .picker) {
                if (event.key == .escape) self.cancel();
                return;
            }
        }
        const ctrl_or_cmd = (event.modifiers & (types.MOD_CTRL | types.MOD_SUPER)) != 0;
        const shift = (event.modifiers & types.MOD_SHIFT) != 0;
        if (self.number_editor) |*editor| {
            const a = &self.annotations.items.items[self.picked_anno.?];
            switch (event.key) {
                .enter, .escape => self.end_number(event.key == .enter),
                .a => if (ctrl_or_cmd) {
                    editor.replace = true;
                },
                .backspace, .delete => {
                    a.number_value = if (editor.replace or event.key == .delete) 0 else a.number_value / 10;
                    editor.replace = false;
                },
                else => {
                    if (event.modifiers != 0) return;
                    const digit = toolbar.decimal_digit(event.virtual_key) orelse return;
                    const n = if (editor.replace) 0 else a.number_value;
                    if (n > (std.math.maxInt(u32) - digit) / 10) return;
                    a.number_value = n * 10 + digit;
                    editor.replace = false;
                },
            }
            self.place_caption(a);
            self.dirty_canvas = true;
            return self.flush_layers();
        }

        if (self.bar_grab) |grab| {
            if (event.key != .escape) return;
            const dragging = grab.moved or self.hover.item == .none;
            self.clear_pressed();
            if (dragging) {
                self.bar_position = grab.before;
                self.dirty_layers = true;
                return self.flush_layers();
            }
        }
        if (self.size_editor) |*panel| {
            switch (event.key) {
                .enter, .escape => self.close_size_editor(event.key == .enter),
                else => panel.input(event.key, event.virtual_key, shift),
            }
            self.dirty_popup = true;
            self.flush_layers();
            return;
        }
        if (self.popup.count != 0) {
            switch (event.key) {
                .escape => self.popup = .{},
                .up, .down => self.step_popup(event.key == .down),
                .enter => {
                    self.choose_popup(self.popup.hover orelse self.popup.selected);
                    self.popup = .{};
                },
                else => return,
            }
            self.update_popup_hover(true);
            self.flush_layers();
            return;
        }
        if (self.sliding) {
            if (event.key == .escape) self.end_slider();
            self.flush_layers();
            return;
        }
        if (self.sampling_color) {
            if (event.key == .escape) {
                self.sampling_color = false;
                self.dirty_toolbar = true;
                self.flush_layers();
            }
            return;
        }
        // Return still belongs to the selected text after moving it.
        // A bare number keeps the ordinary capture shortcuts.
        if (event.key == .enter and self.phase == .editing) {
            if (self.picked_anno) |idx| {
                const a = &self.annotations.items.items[idx];
                if (a.has_text() and (ctrl_or_cmd or !self.empty_caption())) {
                    if (ctrl_or_cmd) {
                        self.discard_draft();
                        self.typing_text = false;
                        self.picked_anno = null;
                        self.dirty_canvas = true;
                        self.dirty_toolbar = true;
                        self.dirty_layers = true;
                        return self.flush_layers();
                    }
                    if (!self.typing_text) {
                        self.begin_typing(idx);
                        self.text_cursor.move(a.text_utf8.items.len, false);
                    }
                    return self.on_text_input("\n");
                }
            }
        }
        var binding = self.cfg.editor_binding(event);
        if (binding == .none and self.phase == .choosing and self.intent == .edit and self.sink == null) {
            if (event.modifiers == 0 and event.virtual_key == 'R' and !self.last_region.is_empty()) return self.restore_region();
            if (commands.history_direction(event.virtual_key, event.modifiers) < 0 and self.recall(.available)) {
                self.cancel();
                _ = self.recall(.latest);
                return;
            }
        }
        const typing = self.is_editing_text() and !(self.empty_caption() and
            ((ctrl_or_cmd and binding != .none) or event.key == .enter or event.key == .delete or self.matches(event, .pin)));
        if (ctrl_or_cmd and (binding == .undo or binding == .redo) and self.is_editing_text()) {
            const idx = self.picked_anno.?;
            if (self.annotations.text_history(self.allocator, idx, binding == .redo, self.text_cursor.offset)) |offset| {
                self.text_cursor = .{ .offset = offset, .anchor = offset };
                self.match_swatch(self.annotations.items.items[idx].color_rgb);
                self.dirty_canvas = true;
                self.dirty_toolbar = true;
                self.dirty_layers = true;
                return self.flush_layers();
            }
            if (typing) return;
        }
        if (typing and event.key != .escape and event.key != .enter) {
            const a = &self.annotations.items.items[self.picked_anno.?];
            const scale = self.displays.displays[@intCast(self.active_display)].scale_factor;
            const before = self.text_cursor;
            switch (self.text_cursor.key(a, event, self.platform, scale)) {
                .none => return,
                .move => self.dirty_canvas = true,
                .delete => if (!self.replace_text("")) {
                    self.text_cursor = before;
                    return;
                },
            }
            self.flush_layers();
            return;
        }

        if (!typing and self.phase == .editing and self.bar_grab == null and !ctrl_or_cmd and event.modifiers & types.MOD_ALT == 0) {
            if (event.virtual_key == 0x5d or (shift and event.virtual_key == 0x79)) {
                self.popup = self.tb_layout.more(self.control_bounds(), self.selection, self.current_prop_state(), self.actions(), self.cfg, self.platform);
                self.update_popup_hover(false);
                return self.flush_layers();
            }
            if (event.key == .tab and event.virtual_key != 0x10) {
                self.step_focus(shift);
                self.flush_layers();
                return;
            }
            if (self.key_focus and self.focus_key(event)) {
                self.flush_layers();
                return;
            }
        }

        if (binding == .none and !typing and self.bar_grab == null) {
            if (self.matches(event, .pin)) {
                binding = .pin;
            } else if (self.pin_edit and self.stitch_canvas.len == 0 and self.matches(event, .toggle_pins)) return self.toggle_pins();
        }
        if (binding != .none) {
            self.set_hover(.{}, false);
            switch (binding) {
                .all => self.select_display(),
                .size => if (self.annotations.base == null and !self.pin_edit and (self.phase == .choosing or self.phase == .editing)) self.open_size_editor(),
                .none, .color => {},
                else => {
                    if ((binding == .undo or binding == .redo) and self.phase != .editing) return;
                    if ((binding == .ocr or binding == .ocr_copy) and !self.has_ocr()) return;
                    if (binding == .trans and !self.has_translation()) return;
                    if ((binding == .record or binding == .gif) and !self.platform.can_record()) return;
                    if (!self.accept_preview(true)) return;
                    if (binding == .copy) {
                        self.run_selection(.copy);
                    } else if (binding == .quick_save) {
                        _ = self.finish_quick_save();
                    } else if (binding == .gif) {
                        self.run_selection(.gif);
                    } else {
                        for (toolbar.button_keys, 0..) |action, i| {
                            if (action != binding) continue;
                            const id: toolbar.ToolbarButtonId = @fromBackingInt(@intCast(i));
                            // Repeating a tool shortcut keeps it selected.
                            if (toolbar.button_to_tool(id)) |tool| {
                                if (self.active_tool != tool) self.select_tool(tool);
                            } else self.trigger_toolbar_button(id);
                            break;
                        }
                    }
                },
            }
            self.flush_layers();
            return;
        }

        if (event.key == .escape or event.key == .enter) self.set_hover(.{}, false);
        switch (event.key) {
            .escape => self.unwind_or_cancel(false),
            .enter => {
                const auto = self.phase == .choosing and self.intent != .edit and self.intent != .picker;
                if (self.accept_preview(false) and !auto and !self.selection.is_empty()) self.confirm_image();
            },
            .a, .s, .d, .w, .left, .right, .up, .down => {
                const key = event.key;
                if ((key == .a or key == .s or key == .d or key == .w) and (ctrl_or_cmd or event.modifiers & types.MOD_ALT != 0)) return;
                const step: i32 = if (shift and !ctrl_or_cmd) 10 else 1;
                const dx: i32 = if (key == .left or key == .a) -step else if (key == .right or key == .d) step else 0;
                const dy: i32 = if (key == .up or key == .w) -step else if (key == .down or key == .s) step else 0;
                if (self.key_focus) self.set_hover(.{}, false);
                self.nudge_active(dx, dy, ctrl_or_cmd, shift);
            },
            .backspace, .delete => {
                if (self.phase == .editing) {
                    if (self.picked_anno) |idx| {
                        self.annotations.remove_at(self.allocator, idx) catch return;
                        self.picked_anno = null;
                        self.typing_text = false;
                        self.dirty_canvas = true;
                        self.dirty_toolbar = true;
                        self.dirty_layers = true;
                    }
                }
            },
            else => {},
        }

        if (self.phase != .idle) self.flush_layers();
    }

    fn measure_text(self: *const OverlaySession, anno: *annotation.Annotation) void {
        const scale = self.displays.displays[@intCast(self.active_display)].scale_factor;
        anno.measure_text(self.platform, scale);
        self.place_caption(anno);
    }

    fn place_caption(self: *const OverlaySession, a: *annotation.Annotation) void {
        if (a.tool == .number) a.place_caption(self.selection, self.rotation, &self.displays.displays[@intCast(self.active_display)]);
    }

    fn replace_text(self: *OverlaySession, text: []const u8) bool {
        const idx = self.picked_anno.?;
        const was_empty = self.annotations.items.items[idx].text_utf8.items.len == 0;
        const refresh = was_empty or self.annotations.can_redo() or !self.annotations.can_undo();
        if (!self.text_cursor.replace(&self.annotations, idx, self.allocator, text)) return false;
        if (refresh or self.annotations.items.items[idx].text_utf8.items.len == 0) self.dirty_toolbar = true;
        self.measure_text(&self.annotations.items.items[idx]);
        self.dirty_canvas = true;
        return true;
    }

    // Each paste is a separate edit, including single-character pastes.
    pub fn paste_text(self: *OverlaySession, bytes: []const u8) void {
        self.text_cursor.group = .none;
        self.on_text_input(bytes);
        self.text_cursor.group = .none;
    }

    // IME commits and paste replace the current selection at codepoint boundaries.
    pub fn on_text_input(self: *OverlaySession, text_utf8: []const u8) void {
        if (text_utf8.len == 0 or !self.is_editing_text() or self.sliding or self.size_editor != null or
            self.bar_grab != null or self.popup.count != 0 or self.sampling_color or !std.unicode.utf8ValidateSlice(text_utf8)) return;
        if (!self.replace_text(text_utf8)) return;
        self.emit(.text, 0);
        self.flush_layers();
    }

    pub fn toggle_pins(self: *OverlaySession) void {
        const toggle = self.platform.pin_toggle_all orelse return;
        if (self.is_active() and self.pin_edit and self.stitch_canvas.len == 0) {
            if (!self.ready(self.stream.session)) return;
            // Hiding all pins isn't an explicit request to discard an edit.
            if ((self.annotations.can_undo() or self.annotations.can_redo()) and
                !self.confirm_leave(.close, true)) return;
            self.cancel();
        }
        toggle(self.platform.context);
    }

    fn confirm_leave(self: *OverlaySession, source: types.ExitSource, editing: bool) bool {
        const confirm = self.platform.confirm_exit orelse return false;
        const session = self.stream.session;
        return confirm(self.platform.context, source, editing) and self.stream.session == session;
    }

    pub fn can_leave(self: *OverlaySession, source: types.ExitSource, editing: bool) bool {
        const ask = self.cfg.exit_ask;
        if (ask == .both or (source == .esc and ask == .esc_only) or (source == .right and ask == .right_only))
            return self.platform.confirm_exit == null or self.confirm_leave(source, editing);
        return true;
    }

    fn leave(self: *OverlaySession, source: types.ExitSource) void {
        if (self.can_leave(source, self.pin_edit)) self.cancel();
    }

    // An unfinished gesture has its own cancel action. A selected object
    // or a latched drawing tool must never swallow an ordinary exit.
    fn unwind_or_cancel(self: *OverlaySession, right: bool) void {
        // The confirmation dialog can consume the physical button release.
        self.clear_pressed();
        self.text_cursor.dragging = false;
        if (features.ocr and !right and self.ocr.open and (!self.ocr.live or self.ocr.visible or self.ocr.busy) and self.phase == .editing) {
            self.dismiss_ocr(true);
            return;
        }
        if (self.sampling_color) {
            self.sampling_color = false;
            self.dirty_toolbar = true;
            return;
        }
        if (!right and self.is_editing_text()) {
            self.select_tool(.none);
            return;
        }
        switch (self.phase) {
            .drawing_anno => self.clear_live_anno(),
            .grabbing_endpoint, .moving_anno => {
                if (self.picked_anno) |idx| {
                    if (idx < self.annotations.items.items.len) {
                        if (self.edit_snapshot) |old| {
                            const a = &self.annotations.items.items[idx];
                            a.deinit(self.allocator);
                            a.* = old;
                            self.edit_snapshot = null;
                        }
                    }
                }
                self.clear_edit_snapshot();
            },
            .moving_select, .resizing_select => {
                if (self.pin_edit) self.move_pin(self.pin_before_drag);
                self.selection = self.selection_before_drag;
            },
            .dragging_select => {
                self.leave_desktop();
                self.phase = .choosing;
                self.selection = self.snap_at(self.cursor);
                self.dirty_magnifier = true;
                self.dirty_layers = true;
                self.dirty_badge = true;
                return;
            },
            else => return self.leave(if (right) .right else .esc),
        }
        self.phase = .editing;
        self.dirty_canvas = true;
        self.dirty_layers = true;
        self.dirty_badge = true;
        self.dirty_toolbar = true;
    }

    // Dragging selects a text object without starting an input session.
    fn is_editing_text(self: *const OverlaySession) bool {
        if (self.phase != .editing or !self.typing_text) return false;
        const idx = self.picked_anno orelse return false;
        return idx < self.annotations.items.items.len and self.annotations.items.items[idx].has_text();
    }

    fn empty_caption(self: *const OverlaySession) bool {
        const idx = self.picked_anno orelse return false;
        const a = &self.annotations.items.items[idx];
        return a.tool == .number and a.text_utf8.items.len == 0;
    }

    // Constrain end point relative to start when Shift is held (square or 45-degree angle).
    fn constrain_end_point(tool: ToolKind, start: Point, cur: Point, shift: bool) Point {
        if (!shift) return cur;
        const dx = cur.x - start.x;
        const dy = cur.y - start.y;
        switch (tool) {
            .rect, .ellipse, .star, .lens => {
                const side: i32 = @intCast(@max(@abs(dx), @abs(dy)));
                return .{
                    .x = start.x + (if (dx >= 0) side else -side),
                    .y = start.y + (if (dy >= 0) side else -side),
                };
            },
            .line, .arrow => {
                const dxf: f32 = @floatFromInt(dx);
                const dyf: f32 = @floatFromInt(dy);
                const len = @sqrt(dxf * dxf + dyf * dyf);
                const angle = std.math.atan2(dyf, dxf);
                const step = std.math.pi / 4.0;
                const snapped = @round(angle / step) * step;
                return .{
                    .x = start.x + @as(i32, @intFromFloat(@round(@cos(snapped) * len))),
                    .y = start.y + @as(i32, @intFromFloat(@round(@sin(snapped) * len))),
                };
            },
            else => return cur,
        }
    }

    fn changed_annotation(self: *OverlaySession, before: Damage, a: *const annotation.Annotation, scale: f32) void {
        if (!self.dirty_canvas) {
            const after = Damage.of(a, scale, self.phase == .drawing_anno, self.canvas_area);
            self.damage = before.combine(after);
        } else self.damage = null;
        self.dirty_canvas = true;
    }

    // Recompute from the original drag, including when only Shift or Alt
    // changes. Within two pixels of the pivot the direction is unstable.
    fn update_rotation(self: *OverlaySession, modifiers: u32) void {
        const dx = 2 * @as(i64, self.cursor.x) - self.selection.left - self.selection.right;
        const dy = 2 * @as(i64, self.cursor.y) - self.selection.top - self.selection.bottom;
        if (dx * dx + dy * dy < 16) return;
        const delta = Rotation.angle(self.selection, self.cursor) - Rotation.angle(self.selection, self.drag_anchor);
        const next = rotation_ui.from_angle(self.rotation_before_drag.radians + delta, modifiers);
        if (self.rotation.radians == next.radians) return;
        self.rotation = next;
        self.dirty_layers = true;
        self.dirty_badge = true;
    }

    // Keep image pixels, annotations and undo history in editor-local coordinates.
    fn move_pin(self: *OverlaySession, offset: Point) void {
        const move = self.platform.pin_move_editor orelse return;
        if (offset.x == self.pin_offset.x and offset.y == self.pin_offset.y) return;
        if (move(self.platform.context, offset.x, offset.y)) {
            self.cursor.x += self.pin_offset.x - offset.x;
            self.cursor.y += self.pin_offset.y - offset.y;
            self.pin_offset = offset;
        }
    }

    noinline fn pin_axis(target: i32, extent: i32, start: i32, end: i32, controls: i32) i32 {
        const limit = @max(0, extent - controls);
        return std.math.clamp(target, -@min(start, limit), @min(extent - end, limit));
    }

    noinline fn control_bounds(self: *const OverlaySession) Rect {
        if (self.view) |view| return view.screen(view.controls);
        const d = &self.displays.displays[@intCast(self.active_display)];
        const p = self.pin_offset;
        return .{
            .left = @max(0, -p.x),
            .top = @max(0, -p.y),
            .right = d.pixel_width - @max(0, p.x),
            .bottom = d.pixel_height - @max(0, p.y),
        };
    }

    fn handle_pointer_move(self: *OverlaySession, event: *const types.PointerEvent) void {
        const disp = &self.displays.displays[@intCast(self.active_display)];
        const shift = (event.modifiers & types.MOD_SHIFT) != 0;

        switch (self.phase) {
            .choosing => {
                self.dirty_magnifier = true;
                // Keep the wheel's choice on this control, not its siblings.
                if (self.snap_manual and self.snap_count > 0 and !self.snap_rects[0].contains(self.cursor.x, self.cursor.y))
                    self.snap_manual = false;
                if (self.platform.snap_query_async) |query_fn| {
                    query_fn(self.platform.context, self.active_display, self.cursor, snap_trampoline, self);
                }
            },
            .dragging_select => {
                self.selection = Rect.from_corners(self.drag_anchor, self.cursor).intersect(.{
                    .left = 0,
                    .top = 0,
                    .right = disp.pixel_width,
                    .bottom = disp.pixel_height,
                });
                self.dirty_layers = true;
                self.dirty_magnifier = true;
                self.dirty_badge = true;
            },
            .rotating => self.update_rotation(event.modifiers),
            .moving_select => {
                const dx = self.cursor.x - self.drag_anchor.x;
                const dy = self.cursor.y - self.drag_anchor.y;
                if (self.pin_edit) {
                    const box = self.selection;
                    // Leave room for controls on the visible part of the window.
                    const bar = self.tb_layout.bar_rect;
                    return self.move_pin(.{
                        .x = pin_axis(self.pin_offset.x + dx, disp.pixel_width, box.left, box.right, bar.width()),
                        .y = pin_axis(self.pin_offset.y + dy, disp.pixel_height, box.top, box.bottom, bar.height() * 4),
                    });
                }
                const w = self.selection_before_drag.width();
                const h = self.selection_before_drag.height();
                const nx = @max(0, @min(self.selection_before_drag.left + dx, disp.pixel_width - w));
                const ny = @max(0, @min(self.selection_before_drag.top + dy, disp.pixel_height - h));
                self.selection = .{ .left = nx, .top = ny, .right = nx + w, .bottom = ny + h };
                self.dirty_layers = true;
            },
            .resizing_select => {
                const delta = self.rotation.inverse(.{ .x = self.cursor.x - self.drag_anchor.x, .y = self.cursor.y - self.drag_anchor.y });
                var r = selection_ui.resize_box(self.selection_before_drag, self.active_handle, delta.x, delta.y);
                if (self.rotation.radians != 0) {
                    const base = self.selection_before_drag;
                    const center = Point{ .x = @divTrunc(r.left + r.right, 2), .y = @divTrunc(r.top + r.bottom, 2) };
                    const rotated = self.rotation.map(base, center, false);
                    r.left += rotated.x - center.x;
                    r.right += rotated.x - center.x;
                    r.top += rotated.y - center.y;
                    r.bottom += rotated.y - center.y;
                }
                self.selection = r.intersect(.{ .left = 0, .top = 0, .right = disp.pixel_width, .bottom = disp.pixel_height });
                self.dirty_layers = true;
                self.dirty_magnifier = true;
                self.dirty_badge = true;
            },
            .drawing_anno => {
                if (self.live_anno) |*anno| {
                    const before = Damage.of(anno, disp.scale_factor, true, self.canvas_area);
                    if (anno.tool == .pen or anno.tool == .marker) {
                        anno.append_point(self.allocator, self.cursor);
                    } else {
                        anno.end = constrain_end_point(anno.tool, anno.start, self.cursor, shift);
                    }
                    self.changed_annotation(before, anno, disp.scale_factor);
                }
            },
            .moving_anno => {
                if (self.picked_anno) |idx| {
                    if (idx < self.annotations.items.items.len) {
                        const a = &self.annotations.items.items[idx];
                        const before = Damage.of(a, disp.scale_factor, false, self.canvas_area);
                        const dx = self.cursor.x - self.drag_anchor.x;
                        const dy = self.cursor.y - self.drag_anchor.y;
                        if (self.resize_anno != .none and a.tool == .text) {
                            if (!self.scale_text(a, dx, dy)) return;
                        } else if (self.resize_anno != .none) {
                            const old = self.edit_snapshot orelse return;
                            const r = selection_ui.resize_box(Rect.from_corners(old.start, old.end), self.resize_anno, dx, dy);
                            a.start = .{ .x = r.left, .y = r.top };
                            a.end = .{ .x = r.right - 1, .y = r.bottom - 1 };
                        } else if (a.tool == .lens) {
                            const old = &(self.edit_snapshot orelse return);
                            a.drag_lens(old, self.selection, self.drag_anchor, self.cursor);
                        } else {
                            if (self.dragging_caption) {
                                a.move_caption(dx, dy);
                                a.caption_moved = true;
                            } else self.move_annotation(a, dx, dy);
                            self.drag_anchor = self.cursor;
                        }
                        self.changed_annotation(before, a, disp.scale_factor);
                    }
                }
            },
            .grabbing_endpoint => {
                if (self.picked_anno) |idx| {
                    if (idx < self.annotations.items.items.len) {
                        const a = &self.annotations.items.items[idx];
                        const before = Damage.of(a, disp.scale_factor, false, self.canvas_area);
                        if (self.grab_part == .bend) {
                            const old = self.edit_snapshot orelse return;
                            const bend = Point{ .x = old.bend.x + self.cursor.x - self.drag_anchor.x, .y = old.bend.y + self.cursor.y - self.drag_anchor.y };
                            const dx: f32 = @floatFromInt(a.end.x - a.start.x);
                            const dy: f32 = @floatFromInt(a.end.y - a.start.y);
                            const cross = dx * @as(f32, @floatFromInt(bend.y)) - dy * @as(f32, @floatFromInt(bend.x));
                            a.bend = if (shift or @abs(cross) <= 3 * disp.scale_factor * @sqrt(dx * dx + dy * dy)) .{} else bend;
                        } else if (self.grab_part == .start_point) {
                            a.start = constrain_end_point(a.tool, a.end, self.cursor, shift);
                        } else {
                            a.end = constrain_end_point(a.tool, a.start, self.cursor, shift);
                        }
                        self.changed_annotation(before, a, disp.scale_factor);
                    }
                }
            },
            .editing => {
                if (self.sampling_color) {
                    self.dirty_magnifier = true;
                    return;
                }
                if (!self.hover.rect.contains(event.x, event.y))
                    self.set_hover(self.tb_layout.hover_at(event.x, event.y), false);
            },
            .idle => {},
        }
    }

    const Target = union(enum) {
        blank,
        badge,
        typing: usize,
        move,
        resize: ResizeHandle,
        rotate,
        draw,
        continue_brush,
        box: ResizeHandle,
        endpoint: annotation.GrabPart,
        item: usize,
    };

    fn over_bar(self: *const OverlaySession, p: Point) bool {
        return self.tb_layout.prop_rect.contains(p.x, p.y) or self.tb_layout.bar_rect.contains(p.x, p.y);
    }

    fn annotation_target(self: *const OverlaySession, p: Point, text_only: bool) ?Target {
        if (self.annotations.items.items.len == 0) return null;
        const disp = &self.displays.displays[@intCast(self.active_display)];
        const area = self.rotation.bounds(self.selection, .{ .right = disp.pixel_width, .bottom = disp.pixel_height });
        const i = self.annotations.pick(p.x, p.y, disp.scale_factor, area, text_only) orelse return null;
        if (self.active_tool == .text) {
            const a = &self.annotations.items.items[i];
            if (a.tool == .text and (self.alt_held or
                (self.typing_text and i == self.picked_anno and a.text_interior(p, disp.scale_factor))))
                return .{ .typing = i };
        }
        return .{ .item = i };
    }

    fn remember_brush(self: *OverlaySession, idx: usize) void {
        self.recent_brush = idx;
        if (self.platform.now_ms) |now| self.brush_until_ms = now(self.platform.context) + 1000;
    }

    fn continuing_brush(self: *const OverlaySession) bool {
        if (self.recent_brush == null or (self.active_tool != .pen and self.active_tool != .marker)) return false;
        const now = self.platform.now_ms orelse return false;
        return now(self.platform.context) < self.brush_until_ms;
    }

    // Hover and press must agree, including when two handles overlap.
    fn canvas_target(self: *const OverlaySession, p: Point) Target {
        const disp = &self.displays.displays[@intCast(self.active_display)];
        const scale = disp.scale_factor;
        const radius = @as(u32, @intFromFloat(@round(7 * scale))) / 2 + @as(u32, @intFromFloat(@round(3 * scale)));
        const local = self.rotation.map(self.selection, p, true);
        const inside = self.selection.contains(local.x, local.y);
        // Resolve the gesture at press time. Alt can start a fresh stroke even
        // on a selected endpoint. With text it only places the caret.
        if (inside and self.alt_held) {
            if (self.active_tool != .none and self.active_tool != .text) return .draw;
            if (self.annotation_target(p, self.active_tool == .text)) |hit| return hit;
        }
        if (self.picked_anno) |idx| {
            if (idx < self.annotations.items.items.len) {
                const picked = &self.annotations.items.items[idx];
                if (picked.handle_box(scale)) |box| {
                    const text = picked.tool == .text;
                    const h = selection_ui.hit_handle(box, p.x, p.y, if (text) radius else picked.grab_radius(radius), text);
                    if (h != .none) {
                        if (!self.alt_held or !inside) return .{ .box = h };
                        if (self.active_tool == .text) return if (text) .{ .typing = idx } else .draw;
                        return .{ .item = idx };
                    }
                }
                const part = picked.hit_endpoint(p.x, p.y, radius);
                if (part != .body) {
                    if (!self.alt_held or !inside) return .{ .endpoint = part };
                    return if (self.active_tool == .text) .draw else .{ .item = idx };
                }
            }
        }

        if (self.alt_held and inside and self.active_tool == .text) return .draw;
        if (self.annotations.base != null) {
            if (!inside) return .blank;
            if (!self.continuing_brush()) {
                if (self.annotation_target(p, self.active_tool == .text)) |hit| return hit;
            }
            return if (self.active_tool != .none) .draw else .blank;
        }
        if (self.alt_held and inside) return if (self.pin_edit and (self.stitch_canvas.len != 0 or self.platform.pin_move_editor == null)) .blank else .move;
        if (!self.pin_edit) {
            const h = selection_ui.hit_handle(self.selection, local.x, local.y, radius, false);
            if (h != .none) return .{ .resize = h };
            if (self.active_tool == .none) {
                const edge: u32 = @intFromFloat(@round(4 * scale));
                if (local.y >= self.selection.top and local.y < self.selection.bottom) {
                    if (@abs(local.x - self.selection.left) <= edge) return .{ .resize = .left };
                    if (@abs(local.x - self.selection.right) <= edge) return .{ .resize = .right };
                }
                if (local.x >= self.selection.left and local.x < self.selection.right) {
                    if (@abs(local.y - self.selection.top) <= edge) return .{ .resize = .top };
                    if (@abs(local.y - self.selection.bottom) <= edge) return .{ .resize = .bottom };
                }
            }
            if (!inside) {
                const label = self.rotation.map(self.badge_rect, p, true);
                if (self.badge_rect.contains(label.x, label.y)) return .badge;
            }
            if (self.cfg.rotate_selection and !inside) {
                const dx: f32 = @floatFromInt(@min(@abs(local.x - self.selection.left), @abs(local.x - self.selection.right)));
                const dy: f32 = @floatFromInt(@min(@abs(local.y - self.selection.top), @abs(local.y - self.selection.bottom)));
                if (self.active_tool == .none or dx * dx + dy * dy <= 484 * scale * scale) return .rotate;
            }
        }

        if (!inside) return .blank;
        if (self.continuing_brush()) return .continue_brush;
        if (self.annotation_target(p, self.active_tool == .text)) |hit| return hit;
        if (self.active_tool != .none) return .draw;
        if (self.pin_edit and (self.stitch_canvas.len != 0 or self.platform.pin_move_editor == null)) return .blank;
        return .move;
    }

    pub fn cursor_at(self: *const OverlaySession, display: i32, p: Point) types.Cursor {
        if (self.phase == .idle or display < 0 or display >= self.displays.count) return .arrow;
        if (self.intent == .picker) return .picker;
        if (self.phase == .choosing) return .cross;
        if (display != self.active_display) return .arrow;
        if (self.cut != null and !self.over_bar(p)) return .cross;
        if (self.sampling_color) return .picker;
        if (self.size_editor) |editor| {
            for (0..4) |i| {
                if (editor.item(i).contains(p.x, p.y)) return .text;
            }
            return .arrow;
        }
        if (self.bar_grab != null) return if (self.hover.item == .none) .move else .arrow;
        if (self.sliding or self.popup.count > 0) return .arrow;
        switch (self.phase) {
            .moving_select => return .move,
            .grabbing_endpoint => return .arrow,
            .moving_anno => return if (self.resize_anno == .none) .move else selection_ui.resize_cursor(self.resize_anno, 0),
            .resizing_select => return selection_ui.resize_cursor(self.active_handle, self.rotation.radians),
            .rotating => return .rotate,
            .drawing_anno => return if (self.active_tool == .marker) .marker else .cross,
            .editing => {},
            else => return .cross,
        }
        if (self.text_cursor.dragging) return .text;
        if (self.over_bar(p)) return if (self.alt_held or self.tb_layout.background(p.x, p.y)) .move else .arrow;
        return switch (self.canvas_target(p)) {
            .move, .item => .move,
            .endpoint => .arrow,
            .box => |h| selection_ui.resize_cursor(h, 0),
            .resize => |h| selection_ui.resize_cursor(h, self.rotation.radians),
            .rotate => .rotate,
            .badge => .arrow,
            .typing => .text,
            .blank => switch (self.active_tool) {
                .none, .marker, .text => .arrow,
                else => .cross,
            },
            .draw, .continue_brush => switch (self.active_tool) {
                .text => .text,
                .marker => .marker,
                else => .cross,
            },
        };
    }

    pub fn marker_width(self: *const OverlaySession) i32 {
        const scale = self.displays.displays[@intCast(self.active_display)].scale_factor;
        const marker = annotation.Annotation{ .tool = .marker, .color_rgb = 0, .size_index = self.size_index, .custom_size = self.custom_sizes[@backingInt(ToolKind.marker)] };
        const stroke = if (self.live_anno) |*a| a else &marker;
        return @max(1, @as(i32, @intFromFloat(@round(stroke.effective_stroke_px(scale)))));
    }

    // A native color dialog can close or replace the active editing session.
    fn choose_ink(self: *OverlaySession, initial: u32) ?u32 {
        const choose = self.platform.choose_color orelse return null;
        const picked = self.picked_anno;
        const session = self.stream.session;
        var color = initial;
        if (!choose(self.platform.context, &color) or self.phase != .editing or
            picked != self.picked_anno or session != self.stream.session) return null;
        return color;
    }

    fn activate_bar_item(self: *OverlaySession, hit: toolbar.Hover) void {
        switch (hit.item) {
            .button => |button| if (self.accepts(button)) self.trigger_toolbar_button(button),
            .size => |size| self.apply_size_preset(size),
            .action => |action| self.trigger_prop_action(action),
            .color => |color| self.apply_color_swatch(color),
            else => {},
        }
    }

    // Handle pointer button press.
    fn handle_pointer_down(self: *OverlaySession, event: *const types.PointerEvent) void {
        self.set_hover(.{}, false);
        if (event.button == .right) {
            if (self.phase == .rotating) {
                self.rotation = self.rotation_before_drag;
                self.phase = .editing;
                self.dirty_layers = true;
                return;
            }
            if (self.phase == .editing and !self.sampling_color) {
                if (self.tb_layout.hit_prop_action(event.x, event.y) == .text_outline) {
                    const initial = if (self.picked_anno) |i| self.annotations.items.items[i].stroke_color_rgb else self.cfg.text_outline_color;
                    const color = self.choose_ink(initial) orelse return;
                    if (self.picked_anno) |idx| {
                        const old = &self.annotations.items.items[idx];
                        if (old.stroke_color_rgb != color or old.text_style & annotation.TEXT_OUTLINE == 0) {
                            const a = self.edit_layer(idx) orelse return;
                            a.stroke_color_rgb = color;
                            a.text_style |= annotation.TEXT_OUTLINE;
                        }
                    }
                    self.cfg.text_outline_color = color;
                    self.text_style = self.current_prop_state().text_style | annotation.TEXT_OUTLINE;
                    if (self.cfg.remember_tools) self.cfg.text_style = self.text_style;
                    self.dirty_toolbar = true;
                    return;
                }
                if (self.tb_layout.hit_color(event.x, event.y)) |slot| {
                    self.cfg.palette[slot] = self.choose_ink(self.cfg.palette[slot]) orelse return;
                    self.apply_color_swatch(slot);
                    return;
                }
            }
            self.unwind_or_cancel(true);
            return;
        }
        if (event.button == .middle) {
            if (!self.sampling_color and (!self.is_editing_text() or self.empty_caption()) and self.accept_preview(true) and !self.selection.is_empty()) {
                self.finish_pin();
            }
            return;
        }
        if (event.button != .left) return;

        switch (self.phase) {
            .choosing => {
                self.drag_anchor = self.cursor;
                self.phase = .dragging_select;
            },
            .editing => {
                if (self.sampling_color) {
                    self.sample_color_into_swatch();
                    return;
                }
                self.alt_drag = self.alt_held;
                if (self.over_bar(self.cursor)) {
                    const hit = if (self.alt_drag) toolbar.Hover{} else self.tb_layout.hover_at(event.x, event.y);
                    if (hit.item == .slider) {
                        if (!self.current_prop_state().slider_enabled()) return;
                        if (self.picked_anno) |idx| if (!self.capture_edit_snapshot(idx)) return;
                        self.sliding = true;
                        self.move_slider(event.x);
                        return;
                    }
                    const bar = self.tb_layout.bar_rect;
                    self.drag_anchor = self.cursor;
                    self.bar_grab = .{ .offset = .{ .x = event.x - bar.left, .y = event.y - bar.top }, .before = self.bar_position };
                    if (hit.item != .button or self.actions().enabled(hit.button())) self.set_hover(hit, false);
                    return;
                }

                self.resize_anno = .none;
                self.dragging_caption = false;
                self.discard_draft();
                // Ctrl can grab any annotation without switching tools.
                const hit = if (!self.alt_drag and event.modifiers & types.MOD_CTRL != 0) blk: {
                    if (!self.contains_cursor()) return;
                    break :blk self.annotation_target(self.cursor, false) orelse return;
                } else self.canvas_target(self.cursor);
                // Decide on press. Finishing an arrowhead may take longer than the grace period.
                if (hit != .continue_brush or !self.cfg.smart_shapes) self.recent_brush = null;
                switch (hit) {
                    .badge => return self.open_size_editor(),
                    .typing => |idx| {
                        if (!self.typing_text or self.picked_anno != idx)
                            self.begin_typing(idx)
                        else
                            self.place_text_cursor(event.modifiers & types.MOD_SHIFT != 0);
                        self.text_cursor.dragging = true;
                        return;
                    },
                    .rotate => {
                        self.rotation_before_drag = self.rotation;
                        self.phase = .rotating;
                        self.drag_anchor = self.cursor;
                        self.dirty_layers = true;
                        return;
                    },
                    .box, .endpoint => {
                        if (!self.capture_edit_snapshot(self.picked_anno orelse return)) return;
                        if (hit == .box) {
                            self.resize_anno = hit.box;
                            self.drag_anchor = self.cursor;
                            self.phase = .moving_anno;
                        } else {
                            self.drag_anchor = self.cursor;
                            self.grab_part = hit.endpoint;
                            self.phase = .grabbing_endpoint;
                        }
                        return;
                    },
                    .item => |idx| {
                        if (self.picked_anno != idx or self.active_tool != .text) self.typing_text = false;
                        self.picked_anno = idx;
                        const picked = &self.annotations.items.items[idx];
                        self.dragging_caption = picked.tool == .number and picked.caption_box(self.displays.displays[@intCast(self.active_display)].scale_factor).contains(self.cursor.x, self.cursor.y);
                        self.groups.remember(picked.tool, picked.line_style, picked.uniform_arrow);
                        self.match_swatch(picked.color_rgb);
                        self.drag_anchor = self.cursor;
                        if (self.capture_edit_snapshot(idx)) self.phase = .moving_anno;
                        self.dirty_canvas = true;
                        self.dirty_toolbar = true;
                        self.dirty_layers = true;
                        return;
                    },
                    .draw, .continue_brush => {
                        self.dirty_layers = true;
                        self.dirty_toolbar = true;
                        self.picked_anno = null;
                        self.start_live_annotation();
                        return;
                    },
                    .blank, .move, .resize => {},
                }
                if (self.picked_anno != null) {
                    self.picked_anno = null;
                    self.dirty_canvas = true;
                    self.dirty_toolbar = true;
                    self.dirty_layers = true;
                }
                if (hit == .blank) return;
                self.drag_anchor = self.cursor;
                self.selection_before_drag = self.selection;
                if (hit == .resize) {
                    self.active_handle = hit.resize;
                    self.phase = .resizing_select;
                    self.dirty_layers = true;
                    self.dirty_magnifier = true;
                    self.dirty_badge = true;
                } else {
                    if (self.pin_edit) self.pin_before_drag = self.pin_offset;
                    self.phase = .moving_select;
                }
            },
            else => {},
        }
    }

    // Handle pointer button release.
    fn handle_pointer_up(self: *OverlaySession, event: *const types.PointerEvent) void {
        if (event.button != .left) return;

        // The final move may have been coalesced by the native message queue.
        if (self.phase != .editing and self.phase != .choosing and (event.x != self.original_cursor.x or event.y != self.original_cursor.y)) self.handle_pointer_move(event);
        self.finish_drag(true);
    }

    fn merge_arrow_head(self: *OverlaySession, stroke: *const annotation.Annotation) bool {
        const idx = self.recent_brush orelse return false;
        const items = self.annotations.items.items;
        if (idx + 1 != items.len or items[idx].tool != .line) return false;
        const line = &items[idx];
        const scale = self.displays.displays[@intCast(self.active_display)].scale_factor;
        if (!shapes.matchesHead(line, stroke, scale)) return false;
        const before = line.clone(self.allocator) catch return false;
        line.tool = .arrow;
        self.annotations.record_edit(self.allocator, idx, before) catch return false;
        self.remember_brush(idx);
        return true;
    }

    fn finish_drag(self: *OverlaySession, released: bool) void {
        switch (self.phase) {
            .dragging_select => {
                const moved = @abs(self.cursor.x - self.drag_anchor.x) > 3 or @abs(self.cursor.y - self.drag_anchor.y) > 3;
                if (released and !moved) self.selection = self.snap_at(self.drag_anchor);
                if (!released or !selectable(self.selection)) {
                    self.leave_desktop();
                    self.phase = .choosing;
                    self.selection = .{};
                    self.snap_count = 0;
                    self.snap_manual = false;
                    if (released) {
                        if (self.platform.snap_query_async) |query| query(self.platform.context, self.active_display, self.cursor, snap_trampoline, self);
                    } else self.dirty_badge = true;
                    self.dirty_layers = true;
                } else {
                    // A drag can visit another display and finish back on the first.
                    if (self.view) |v| {
                        if (desktop.containing(&v.list, self.output_rect())) |i| {
                            const b = v.screen(i);
                            self.selection = desktop.move(self.selection, -b.left, -b.top);
                            self.leave_desktop();
                            self.active_display = i;
                        }
                    }
                    // Live extraction is strictly local and starts only on
                    // mouse-up, never on hover or automated capture.
                    if (features.ocr and self.cfg.ocr_live and self.intent == .edit and
                        self.sink == null and self.has_ocr() and self.can_read_lines() and self.platform.ocr_panel != null)
                    {
                        self.ocr.open = true;
                        self.ocr.live = true;
                    }
                    self.accept_selection(false);
                }
            },
            .moving_select, .resizing_select, .rotating => {
                // Opposite handles can coincide for a frame while crossing.
                // Never leave the editor without a usable selection on release.
                if (self.phase == .resizing_select and !selectable(self.selection)) self.selection = self.selection_before_drag;
                self.phase = .editing;
                self.emit(.selection, 0);
                self.dirty_layers = true;
                self.dirty_badge = true;
            },
            .drawing_anno => {
                self.phase = .editing;
                self.damage = null;
                self.dirty_layers = true;
                self.dirty_canvas = true;
                self.dirty_toolbar = true;
                if (self.live_anno) |anno| {
                    // Ignore a click before it creates a handle or clears redo.
                    // A single brush point is still a valid mark.
                    const brush = anno.tool == .pen or anno.tool == .marker;
                    if (!brush) {
                        const dx = @abs(anno.end.x - anno.start.x);
                        const dy = @abs(anno.end.y - anno.start.y);
                        const segment = anno.tool.is_segment();
                        if (if (segment) dx + dy < 3 else @min(dx, dy) < 2) return self.clear_live_anno();
                    }
                    const recognize_shape = released and anno.tool == .pen and self.cfg.smart_shapes;
                    if (recognize_shape and self.merge_arrow_head(&anno)) return self.clear_live_anno();
                    self.annotations.push(self.allocator, anno) catch return self.clear_live_anno();
                    self.live_anno = null;
                    const idx = self.annotations.items.items.len - 1;
                    if (recognize_shape) {
                        const scale = self.displays.displays[@intCast(self.active_display)].scale_factor;
                        shapes.recognize(&self.annotations.items.items[idx], self.allocator, scale);
                    }
                    if (brush) self.remember_brush(idx) else self.picked_anno = idx;
                }
            },
            .moving_anno, .grabbing_endpoint => {
                self.phase = .editing;
                self.dirty_toolbar = true;
                const before = self.edit_snapshot orelse return;
                const idx = self.picked_anno orelse return self.clear_edit_snapshot();
                if (idx >= self.annotations.items.items.len) return self.clear_edit_snapshot();
                const a = &self.annotations.items.items[idx];
                if (self.typing_text) self.dirty_canvas = true;
                if (std.meta.eql(before.bend, a.bend) and before.custom_size == a.custom_size and std.meta.eql(before.start, a.start) and std.meta.eql(before.end, a.end) and
                    std.meta.eql(before.lens_at, a.lens_at) and std.meta.eql(before.number_at, a.number_at))
                {
                    self.clear_edit_snapshot();
                    a.caption_moved = before.caption_moved;
                    if (released and !self.alt_drag and self.resize_anno == .none and a.has_text() and (self.active_tool == a.tool or self.dragging_caption)) self.begin_typing(idx);
                } else self.commit_edit_snapshot();
            },
            else => {},
        }
    }

    fn contains_cursor(self: *const OverlaySession) bool {
        const p = self.rotation.map(self.selection, self.cursor, true);
        return self.selection.contains(p.x, p.y);
    }

    fn move_annotation(self: *const OverlaySession, a: *annotation.Annotation, dx: i32, dy: i32) void {
        a.translate(dx, dy);
        self.place_caption(a);
    }

    fn end_number(self: *OverlaySession, accept: bool) void {
        const edit = self.number_editor orelse return;
        self.number_editor = null;
        const idx = self.picked_anno orelse return;
        const a = &self.annotations.items.items[idx];
        const value = a.number_value;
        a.number_value = edit.original;
        self.place_caption(a);
        self.dirty_canvas = true;
        if (!accept or value == edit.original or !self.capture_edit_snapshot(idx)) return;
        a.number_value = value;
        self.place_caption(a);
        self.commit_edit_snapshot();
        self.dirty_toolbar = true;
    }

    fn handle_double_click(self: *OverlaySession) void {
        if (self.phase != .editing or self.over_bar(self.cursor) or !self.contains_cursor()) return;
        switch (self.canvas_target(self.cursor)) {
            .item => |idx| {
                const a = &self.annotations.items.items[idx];
                const scale = self.displays.displays[@intCast(self.active_display)].scale_factor;
                if (a.tool == .number and a.number_box(scale).inflate(2).contains(self.cursor.x, self.cursor.y)) {
                    self.picked_anno = idx;
                    self.typing_text = false;
                    self.match_swatch(a.color_rgb);
                    self.number_editor = .{ .original = a.number_value };
                    self.dirty_canvas = true;
                    self.dirty_toolbar = true;
                } else if (a.has_text()) self.begin_typing(idx);
            },
            .blank, .draw, .move => if (self.cfg.auto_copy_on_double_click and (!self.is_editing_text() or self.empty_caption())) self.confirm_image(),
            else => {},
        }
    }

    // Step through nested snapped UI elements or fine-tune annotation size / lens zoom on scroll.
    fn handle_wheel(self: *OverlaySession, event: *const types.PointerEvent) void {
        if (self.phase == .choosing and self.snap_count > 1) {
            self.snap_manual = true;
            if (event.wheel_delta_y > 0.0) {
                self.snap_index = @min(self.snap_index + 1, self.snap_count - 1);
            } else if (event.wheel_delta_y < 0.0 and self.snap_index > 0) {
                self.snap_index -= 1;
            }
            self.selection = self.snap_rects[self.snap_index];
            self.dirty_layers = true;
            self.dirty_badge = true;
        } else if (self.phase == .editing) {
            const step: i32 = if (event.wheel_delta_y > 0.0) 1 else if (event.wheel_delta_y < 0.0) -1 else 0;
            if (step == 0) return;

            self.step_size(step);
        }
    }

    // Project onto the original diagonal, never the last measured glyphs.
    // Hinting rounds each line independently, so anchor after measuring.
    fn scale_text(self: *OverlaySession, a: *annotation.Annotation, dx: i32, dy: i32) bool {
        const old = &(self.edit_snapshot orelse return false);
        const left = self.resize_anno == .top_left or self.resize_anno == .bottom_left;
        const top = self.resize_anno == .top_left or self.resize_anno == .top_right;
        const w: f32 = @floatFromInt(old.end.x - old.start.x);
        const h: f32 = @floatFromInt(old.end.y - old.start.y);
        const x: f32 = @floatFromInt(if (left) -dx else dx);
        const y: f32 = @floatFromInt(if (top) -dy else dy);
        const size = old.effective_stroke_px(1);
        const range = self.current_prop_state().size_range();
        const next = @round(size * (1 + (x * w + y * h) / (w * w + h * h)));
        const custom = if (next == size) old.custom_size else std.math.clamp(@as(i32, @intFromFloat(next)), range[0], range[1]);
        if (a.custom_size == custom) return false;
        a.custom_size = custom;
        a.start = old.start;
        self.measure_text(a);
        if (left or top) a.translate(if (left) old.end.x - a.end.x else 0, if (top) old.end.y - a.end.y else 0);
        self.dirty_toolbar = true;
        return true;
    }

    fn step_size(self: *OverlaySession, step: i32) void {
        const state = self.current_prop_state();
        if (state.tool == .none or state.tool == .spot) return;
        self.adjust_size(state, state.size_value() + step * (if (state.tool == .lens) @as(i32, 100) else 1));
    }

    fn adjust_size(self: *OverlaySession, state: toolbar.PropBarState, value: i32) void {
        const limits = state.size_range();
        const size = std.math.clamp(value, limits[0], limits[1]);
        if (size == state.size_value()) return;
        if (self.picked_anno) |idx| if (!self.capture_edit_snapshot(idx)) return;
        self.set_size(state.tool, size);
        if (self.tooltip_visible and self.hover.item == .slider) self.dirty_tooltip = true;
        self.commit_edit_snapshot();
    }

    fn set_size(self: *OverlaySession, tool: ToolKind, size: i32) void {
        if (tool == .lens) self.lens_zoom_milli = size else self.custom_sizes[@backingInt(tool)] = size;
        if (self.picked_anno) |i| {
            const a = &self.annotations.items.items[i];
            if (a.tool == .lens) a.lens_zoom_milli = size else a.custom_size = size;
            self.measure_text(a);
            self.dirty_canvas = true;
        }
        self.dirty_toolbar = true;
    }

    fn move_slider(self: *OverlaySession, x: i32) void {
        const state = self.current_prop_state();
        const range = state.size_range();
        const track = toolbar.slider_track(self.tb_layout.slider, state.tool == .lens);
        const distance = @max(1, track[1] - track[0]);
        const offset = std.math.clamp(x - track[0], 0, distance);
        self.set_size(state.tool, range[0] + @as(i32, @intCast(@divTrunc(@as(i64, offset) * (range[1] - range[0]) + @divTrunc(distance, 2), distance))));
    }

    fn end_slider(self: *OverlaySession) void {
        self.sliding = false;
        self.commit_edit_snapshot();
        self.dirty_toolbar = true;
    }

    fn step_popup(self: *OverlaySession, next: bool) void {
        const p = &self.popup;
        const i = p.hover orelse p.selected;
        p.hover = if (next) (i + 1) % p.count else if (i == 0) p.count - 1 else i - 1;
        p.reveal(p.hover.?);
    }

    fn discard_draft(self: *OverlaySession) void {
        if (!self.annotations.discard_empty(self.allocator, self.picked_anno)) return;
        self.picked_anno = null;
        self.typing_text = false;
        self.dirty_canvas = true;
        self.dirty_toolbar = true;
    }

    // Keep the active icon, selected annotation and persistent defaults in sync.
    fn select_tool(self: *OverlaySession, tool: ToolKind) void {
        self.recent_brush = null;
        self.discard_draft();
        if (tool != .none) self.remember(tool);
        if (self.picked_anno != null) self.dirty_canvas = true;
        self.active_tool = tool;
        self.emit(.tool, @backingInt(tool));
        self.picked_anno = null;
        self.typing_text = false;
        self.dirty_toolbar = true;
        self.dirty_layers = true;
    }

    fn remember(self: *OverlaySession, tool: ToolKind) void {
        self.groups.remember(tool, self.line_style, self.cfg.uniform_arrow);
        if (self.cfg.remember_tools) {
            self.cfg.shape_tool = @backingInt(self.groups.shape);
            self.cfg.brush_tool = @backingInt(self.groups.brush);
            self.cfg.stroke_choice = self.groups.stroke;
        }
    }

    fn choose_popup(self: *OverlaySession, row: u16) void {
        if (self.popup.families.len != 0) {
            const family = if (row == 0) null else self.popup.families[row].ptr;
            if (self.picked_anno) |idx| {
                // A missing face also highlights row zero until the user explicitly resets it.
                if (row != self.popup.selected or (row == 0 and self.annotations.items.items[idx].family != null)) {
                    const a = self.edit_layer(idx) orelse return;
                    a.family = family;
                    self.measure_text(a);
                }
            }
            self.family = family;
            self.dirty_toolbar = true;
            return;
        }
        const index: u8 = @intCast(row);
        const command = self.popup.commands[index];
        if (command != .none) {
            self.popup = .{};
            self.trigger_toolbar_button(command);
            return;
        }
        const state = self.current_prop_state();
        const opacity = self.popup.opacity;
        const tool = if (opacity) state.tool else state.variant_tool(index);
        if (opacity) self.marker_alpha = @intCast(@divTrunc((@as(u16, index) + 1) * 255 + 5, 10));
        if (tool.is_segment()) {
            self.line_style = @fromBackingInt(@intCast(index % 3));
            if (tool == .arrow) self.cfg.uniform_arrow = index >= 6;
        }
        const target = self.picked_anno orelse self.recent_brush;
        if (target) |idx| {
            if (idx < self.annotations.items.items.len) {
                const a = &self.annotations.items.items[idx];
                if ((self.picked_anno != null or ((a.tool == .pen or a.tool == .marker) and (tool == .pen or tool == .marker))) and
                    (a.tool != tool or (opacity and a.alpha != self.marker_alpha) or (state.variant() != index and state.variant_count() == 9)))
                {
                    _ = self.edit_layer(idx) orelse return;
                    a.tool = tool;
                    a.line_style = self.line_style;
                    a.uniform_arrow = self.cfg.uniform_arrow;
                    a.alpha = if (tool == .marker) self.marker_alpha else 255;
                }
            }
        }
        self.active_tool = tool;
        self.emit(.tool, @backingInt(tool));
        self.remember(tool);
        self.dirty_toolbar = true;
        self.dirty_layers = true;
    }

    // Save one undo step before an immediate property or position change.
    // Renumbering and gestures commit afterwards, once the result is known.
    fn edit_layer(self: *OverlaySession, idx: usize) ?*annotation.Annotation {
        if (idx >= self.annotations.items.items.len) return null;
        const a = &self.annotations.items.items[idx];
        const before = a.clone(self.allocator) catch return null;
        if (self.annotations.can_redo() or !self.annotations.can_undo()) self.dirty_toolbar = true;
        self.annotations.record_edit(self.allocator, idx, before) catch return null;
        self.dirty_canvas = true;
        return a;
    }

    // Apply size preset to picked annotation (with undo) or default tool state.
    fn apply_size_preset(self: *OverlaySession, sz: u8) void {
        const state = self.current_prop_state();
        self.custom_sizes[@backingInt(state.tool)] = 0;
        self.size_index = sz;
        self.dirty_toolbar = true;
        if (self.picked_anno) |idx| {
            if (state.size_index == sz and state.custom_size == 0) return;
            const a = self.edit_layer(idx) orelse return;
            a.size_index = sz;
            a.custom_size = 0;
            self.measure_text(a);
        }
    }

    fn match_swatch(self: *OverlaySession, color: u32) void {
        if (self.cfg.palette[self.color_index] == color) return;
        for (self.cfg.palette, 0..) |rgb, i| {
            if (rgb == color) {
                self.color_index = @intCast(i);
                return;
            }
        }
    }

    // Apply palette swatch color to picked annotation (with undo) or default tool state.
    fn apply_color_swatch(self: *OverlaySession, col_idx: u8) void {
        self.color_index = col_idx;
        self.dirty_toolbar = true;
        if (self.picked_anno) |idx| {
            const rgb = self.cfg.palette[col_idx];
            if (self.annotations.items.items[idx].color_rgb == rgb) return;
            const a = self.edit_layer(idx) orelse return;
            a.color_rgb = rgb;
        }
    }

    // Row zero is the localized system default. Look up remembered names
    // with the same ordering used when the host supplies the list.
    fn family_slot(self: *const OverlaySession, str: []const u8) struct { index: usize, found: bool } {
        const names = self.families.items;
        var at: usize = @min(1, names.len);
        var end = names.len;
        while (at < end) {
            const mid = (at + end) / 2;
            switch (std.ascii.orderIgnoreCase(str, names[mid])) {
                .lt => end = mid,
                .eq => return .{ .index = mid, .found = true },
                .gt => at = mid + 1,
            }
        }
        return .{ .index = at, .found = false };
    }

    // Keep names stable across edits and undo. Captures that never open
    // the font list pay no enumeration or allocation cost.
    fn add_family(ctx: ?*anyopaque, name: [*:0]const u8) callconv(.c) void {
        const self: *OverlaySession = @ptrCast(@alignCast(ctx.?));
        const str = std.mem.span(name);
        if (str.len == 0 or self.families.items.len == std.math.maxInt(u16)) return;
        const slot = self.family_slot(str);
        if (slot.found) return;
        const copy = self.allocator.dupeSentinel(u8, str, 0) catch return;
        self.families.insert(self.allocator, slot.index, copy) catch self.allocator.free(copy);
    }

    fn font_popup(self: *OverlaySession) void {
        const list = self.platform.list_fonts orelse return;
        if (self.families.items.len == 0) {
            add_family(self, @import("../core/i18n.zig").native(self.cfg.active_language(), "System default"));
            if (self.families.items.len == 0) return;
            list(add_family, self);
        }
        const current = self.current_prop_state().family;
        const names = self.families.items;
        var menu = toolbar.Popup{ .families = names, .count = @intCast(names.len) };
        if (current) |family| {
            const slot = self.family_slot(std.mem.span(family));
            if (slot.found) menu.selected = @intCast(slot.index);
        }
        const bar = &self.tb_layout;
        self.popup = bar.place_popup(self.control_bounds(), self.selection, bar.action_rect(.select_font).left, bar.button * 10, menu);
        self.dirty_popup = true;
    }

    // The wide selector edits the current object and also sets the next tool.
    fn trigger_prop_action(self: *OverlaySession, act: toolbar.PropActionId) void {
        const state = self.current_prop_state();
        if (state.disabled(act)) return;
        self.emit(.property, @backingInt(act));
        self.dirty_toolbar = true;
        switch (act) {
            .select_font => return self.font_popup(),
            .smart_shapes => {
                self.cfg.smart_shapes = !self.cfg.smart_shapes;
                self.recent_brush = null;
                return;
            },
            .caption_tail => self.caption_tail = !state.caption_tail,
            .caption_frame => {
                if (state.tool == .number) self.caption_frame = !state.caption_frame else self.text_background = !state.caption_frame;
            },
            .variants, .opacity => {
                self.popup = self.tb_layout.popup(self.control_bounds(), self.selection, state, act == .opacity);
                self.dirty_popup = true;
                return;
            },
            .bring_front, .send_back => {
                if (self.picked_anno) |idx| {
                    self.picked_anno = self.annotations.reorder(self.allocator, idx, act == .bring_front) catch return;
                    self.dirty_canvas = true;
                }
                return;
            },
            .color_sampler => {
                self.sampling_color = !self.sampling_color;
                self.dirty_layers = true;
                self.dirty_magnifier = true;
                return;
            },
            .text_bold, .text_italic, .text_shadow, .text_outline => {
                const flag: u8 = switch (act) {
                    .text_bold => annotation.TEXT_BOLD,
                    .text_italic => annotation.TEXT_ITALIC,
                    .text_outline => annotation.TEXT_OUTLINE,
                    else => annotation.TEXT_SHADOW,
                };
                if (state.tool == .number) {
                    self.caption_style = state.text_style ^ flag;
                } else {
                    self.text_style = state.text_style ^ flag;
                    if (self.cfg.remember_tools) self.cfg.text_style = self.text_style;
                }
            },
            .outline, .solid, .bordered => {
                const bordered = state.fill_style == .bordered;
                const picked = if (self.picked_anno) |i| &self.annotations.items.items[i] else null;
                if (act == .bordered) {
                    const initial = if (picked) |a|
                        (if (bordered) a.stroke_color_rgb else a.color_rgb)
                    else if (bordered) self.stroke_color else self.cfg.palette[self.color_index];
                    self.stroke_color = if (self.platform.choose_color == null) initial else self.choose_ink(initial) orelse return;
                }
                self.fill_style = switch (act) {
                    .outline => .outline,
                    .solid => .solid,
                    else => .bordered,
                };
                if (self.picked_anno) |idx| {
                    if (self.fill_style == state.fill_style and (!bordered or self.stroke_color == self.annotations.items.items[idx].stroke_color_rgb)) return;
                }
            },
            .random_mosaic => self.random_mosaic = !state.random_mosaic,
            .none => return,
        }
        if (self.picked_anno) |idx| {
            const a = self.edit_layer(idx) orelse return;
            switch (act) {
                .caption_frame => a.caption_frame = !state.caption_frame,
                .caption_tail => a.caption_tail = self.caption_tail,
                .outline, .solid, .bordered => {
                    a.fill_style = self.fill_style;
                    if (self.fill_style == .bordered) a.stroke_color_rgb = self.stroke_color;
                },
                .text_bold, .text_italic, .text_shadow, .text_outline => {
                    a.text_style = self.style_for(state.tool);
                    self.measure_text(a);
                },
                .random_mosaic => {
                    self.mosaic_seed_counter +%= 1;
                    a.mosaic_seed = if (self.random_mosaic) @max(self.mosaic_seed_counter, 1) else 0;
                },
                else => unreachable,
            }
        }
    }

    // Sample pixel color from frozen screenshot directly into active palette slot.
    fn sample_color_into_swatch(self: *OverlaySession) void {
        const px = self.cursor_color() orelse return;
        self.sampling_color = false;
        self.cfg.palette[self.color_index] = px & 0x00ffffff;
        self.apply_color_swatch(self.color_index);
        self.dirty_layers = true;
    }

    fn place_text_cursor(self: *OverlaySession, extend: bool) void {
        const a = &self.annotations.items.items[self.picked_anno.?];
        const scale = self.displays.displays[@intCast(self.active_display)].scale_factor;
        self.text_cursor.move(TextCursor.hit(a, self.platform, scale, self.cursor.x, self.cursor.y), extend);
        self.dirty_canvas = true;
    }

    // Measure at the active insertion point, including after restyling.
    pub fn text_caret(self: *const OverlaySession, display: i32) ?Rect {
        if (display != self.active_display or self.phase != .editing or self.size_editor != null or
            self.bar_grab != null or self.popup.count != 0 or self.sampling_color or !self.is_editing_text()) return null;
        return self.caret_rect(self.picked_anno.?);
    }

    fn caret_rect(self: *const OverlaySession, idx: usize) Rect {
        const a = &self.annotations.items.items[idx];
        const scale = self.displays.displays[@intCast(self.active_display)].scale_factor;
        const x = a.text_x(self.platform, scale, self.text_cursor.offset);
        const y = a.line_y(scale, self.text_cursor.offset);
        return .{ .left = x, .top = y, .right = x + 2, .bottom = y + a.row_height(scale) };
    }

    fn begin_typing(self: *OverlaySession, idx: usize) void {
        self.picked_anno = idx;
        self.typing_text = true;
        self.active_tool = self.annotations.items.items[idx].tool;
        self.match_swatch(self.annotations.items.items[idx].color_rgb);
        self.text_cursor = .{};
        self.place_text_cursor(false);
        self.dirty_toolbar = true;
        self.dirty_layers = true;
    }

    // Begin drawing a new annotation of the active tool type.
    fn start_live_annotation(self: *OverlaySession) void {
        self.clear_live_anno();
        var seed: u32 = 0;
        if (self.active_tool == .mosaic and self.random_mosaic) {
            self.mosaic_seed_counter +%= 1;
            if (self.mosaic_seed_counter == 0) self.mosaic_seed_counter = 1;
            seed = self.mosaic_seed_counter;
        }

        var anno = annotation.Annotation{
            .tool = self.active_tool,
            .color_rgb = self.cfg.palette[self.color_index],
            .stroke_color_rgb = if (self.active_tool == .text) self.cfg.text_outline_color else self.stroke_color,
            .custom_size = self.custom_sizes[@backingInt(self.active_tool)],
            .size_index = self.size_index,
            .alpha = if (self.active_tool == .marker) self.marker_alpha else 255,
            .fill_style = self.fill_style,
            .line_style = self.line_style,
            .uniform_arrow = self.cfg.uniform_arrow,
            .text_style = self.style_for(self.active_tool),
            .caption_frame = if (self.active_tool == .number) self.caption_frame else self.text_background,
            .caption_tail = self.caption_tail,
            .family = self.family,
            .lens_zoom_milli = self.lens_zoom_milli,
            .mosaic_seed = seed,
            .start = self.cursor,
            .end = self.cursor,
        };

        if (self.active_tool == .number) {
            anno.number_at = self.cursor;
            anno.number_value = self.annotations.next_number;
            self.measure_text(&anno);
            self.annotations.push(self.allocator, anno) catch return;
            self.begin_typing(self.annotations.items.items.len - 1);
            self.dirty_canvas = true;
            return;
        }

        if (self.active_tool == .text) {
            // Anchor the line at the center of the I-beam.
            const scale = self.displays.displays[@intCast(self.active_display)].scale_factor;
            const half: i32 = @intFromFloat(@round(anno.effective_stroke_px(scale) * 0.625));
            anno.start.y -= half;
            anno.end = anno.start;
            self.measure_text(&anno);
            self.annotations.begin_text(self.allocator, anno) catch return;
            self.begin_typing(self.annotations.items.items.len - 1);
            return;
        }

        if (self.active_tool == .pen or self.active_tool == .marker) {
            anno.append_point(self.allocator, self.cursor);
        }

        self.live_anno = anno;
        self.phase = .drawing_anno;
        self.dirty_canvas = true;
    }

    fn stop_cut(self: *OverlaySession) void {
        self.cut = null;
        self.dirty_toolbar = true;
        self.dirty_canvas = true;
        self.damage = null;
    }

    // Drag along the axis being shortened. Preview outside the undo stack.
    fn cut_pointer(self: *OverlaySession, event: *const types.PointerEvent) bool {
        const cut = &self.cut.?;
        if (event.button == .right and event.kind == .down) {
            self.stop_cut();
            return true;
        }
        const sel = self.selection;
        if (cut.anchor == null) {
            if (self.over_bar(self.cursor)) return false;
            self.set_hover(.{}, false);
            if ((event.kind != .down and event.kind != .double_click) or event.button != .left or
                !sel.contains(event.x, event.y)) return true;
            cut.anchor = self.cursor;
        }
        const a = cut.anchor.?;
        const x = std.math.clamp(event.x, sel.left, sel.right);
        const y = std.math.clamp(event.y, sel.top, sel.bottom);
        var band = sel;
        if (@abs(y - a.y) >= @abs(x - a.x)) {
            band.top = @min(y, a.y);
            band.bottom = @max(y, a.y);
        } else {
            band.left = @min(x, a.x);
            band.right = @max(x, a.x);
        }
        if (event.kind == .up) cut.anchor = null;
        const pending = self.cut_pending();
        const previous = cut.band;
        cut.band = if (band.equals(sel) or band.is_empty()) .{} else band;
        if (previous.equals(cut.band)) return true;
        self.dirty_canvas = true;
        if (pending != self.cut_pending()) self.dirty_toolbar = true;
        // Redraw both strip outlines but skip their unchanged interior.
        self.damage = if (self.canvas_bounds.is_empty()) null else .{ .outer = previous.unite(cut.band), .inner = previous.intersect(cut.band).inflate(-1) };
        return true;
    }

    fn apply_cut(self: *OverlaySession) void {
        const cut = self.cut orelse return;
        if (cut.anchor != null or cut.band.is_empty()) return;
        self.commit_strip(cut.band) catch return;
        self.sync_cut_frame();
    }

    // Flatten a split mark together with any layers it covers. Spotlights
    // share one mask and lenses sample the whole scene, so splitting those
    // compositions requires one render of the original stack.
    fn strip_layers(self: *OverlaySession, band: Rect, scale: f32, bake: []bool) void {
        const items = self.annotations.items.items;
        var covered = Rect{};
        var composite = false;
        var i = items.len;
        while (i > 0) {
            i -= 1;
            const item = &items[i];
            var bounds = item.bounds(scale);
            if (item.tool == .lens) bounds = bounds.unite(item.lens(self.selection).display);
            const inside = bounds.intersect(self.selection);
            const affected = !inside.intersect(band).is_empty() or !inside.intersect(covered).is_empty();
            if (item.tool == .spot or item.tool == .lens) composite = true;
            bake[i] = affected and (item.tool == .spot or item.tool == .lens or !inside.intersect(band).equals(inside));
            if (bake[i]) covered = covered.unite(inside);
        }
        if (composite and !covered.is_empty()) @memset(bake, true);
    }

    // Borrow crossing marks for rasterization and clone the remaining marks so they stay editable.
    fn commit_strip(self: *OverlaySession, band: Rect) !void {
        const alloc = self.allocator;
        const operation = strips.Band.init(self.badge_size(), self.selection, band) orelse return error.InvalidStrip;
        var frame = self.selection;
        if (operation.rows) frame.bottom -= band.height() else frame.right -= band.width();
        const disp = &self.displays.displays[@intCast(self.active_display)];
        const scale = disp.scale_factor;
        var kept: std.ArrayList(annotation.Annotation) = .empty;
        errdefer {
            for (kept.items) |*item| item.deinit(alloc);
            kept.deinit(alloc);
        }
        var flattened: std.ArrayList(annotation.Annotation) = .empty;
        defer flattened.deinit(alloc);
        const bake = try alloc.alloc(bool, self.annotations.items.items.len);
        defer alloc.free(bake);
        self.strip_layers(band, scale, bake);
        for (self.annotations.items.items, bake) |*item, flatten| {
            if (flatten) {
                try flattened.append(alloc, item.*);
                continue;
            }
            const inside = item.bounds(scale).intersect(self.selection);
            if (inside.is_empty() or band.intersect(inside).equals(inside)) continue;
            try kept.ensureUnusedCapacity(alloc, 1);
            var copy = try item.clone(alloc);
            const dx = if (!operation.rows and inside.left >= band.right) -band.width() else 0;
            const dy = if (operation.rows and inside.top >= band.bottom) -band.height() else 0;
            AnnotationList.rebase_item(&copy, dx, dy);
            kept.appendAssumeCapacity(copy);
        }
        var raster: ?strips.Raster = null;
        errdefer if (raster) |r| r.deinit(alloc);
        if (self.annotations.base == null or flattened.items.len != 0) {
            const original = self.annotations.items;
            self.annotations.items = flattened;
            defer self.annotations.items = original;
            raster = try self.cut_raster(disp, operation, frame);
        }
        try self.annotations.commit_cut(alloc, self.selection, frame, raster, operation, kept);
    }

    fn cut_raster(self: *OverlaySession, disp: *types.Display, op: strips.Band, frame: Rect) !strips.Raster {
        const alloc = self.allocator;
        if (self.annotations.base == null) {
            if (self.pin_edit and self.displays.pin_hdr == null) {
                if (self.platform.pin_hdr_pixels) |fetch| self.displays.pin_hdr = fetch(self.platform.context);
            } else if (!self.pin_edit and self.view == null and disp.is_hdr and disp.hdr_rgba16f == null) {
                if (self.platform.capture_map_cpu) |map| _ = map(self.platform.context, self.active_display, disp);
            }
        }
        const img = self.build_output_image() orelse return error.NoPixels;
        var raster = strips.Raster{ .pixels = img.pixels, .size = op.before };
        errdefer raster.deinit(alloc);
        if (img.width != op.before.width or img.height != op.before.height) return error.InvalidCrop;
        if (self.prepare_hdr(disp)) {
            var hdr = try self.hdr_frame(disp);
            defer if (hdr.marks) |marks| alloc.free(marks);
            if (hdr.rect.width() != img.width or hdr.rect.height() != img.height) return error.InvalidCrop;
            raster.linear = try alloc.alloc([4]u16, img.pixels.len);
            if (hdr.source.hdr_white <= 0) hdr.source.hdr_white = hdr_png.reference_white;
            raster.white = hdr.source.hdr_white;
            if (!hdr_png.render_pin(@ptrCast(raster.linear.ptr), &hdr.source, hdr.rect, .{}, hdr.marks)) return error.InvalidCrop;
            if (self.annotations.base == null) if (self.view) |view| {
                raster.panels = try alloc.alloc(strips.Panel, @intCast(view.list.count));
                for (raster.panels, 0..) |*panel, i| {
                    const d = &view.list.displays[i];
                    const part = self.selection.intersect(view.screen(@intCast(i)));
                    panel.* = .{ .rect = desktop.move(part, -self.selection.left, -self.selection.top), .hdr = d.is_hdr or d.hdr_rgba16f != null };
                }
            };
        }
        raster.remove(op, null);
        // Subsequent cuts only sample the rendered planes to capture changes.
        if (self.annotations.base != null) return raster;
        const count: usize = @intCast(raster.size.width * raster.size.height);
        raster.pixels = alloc.realloc(raster.pixels, count) catch raster.pixels;
        if (raster.linear.len != 0) raster.linear = alloc.realloc(raster.linear, count) catch raster.linear;
        if (raster.size.width != frame.width() or raster.size.height != frame.height()) {
            raster.scaled = try alloc.alloc(u32, @intCast(frame.width() * frame.height()));
            raster.preview(frame);
        }
        return raster;
    }

    fn sync_cut_frame(self: *OverlaySession) void {
        if (self.cut != null) self.cut = .{};
        self.selection = self.annotations.frame;
        self.rotation = .{};
        self.damage = null;
        self.dirty_badge = true;
        self.dirty_layers = true;
        self.dirty_canvas = true;
        self.dirty_toolbar = true;
        self.dismiss_ocr(true);
    }

    // Execute an action triggered by clicking a toolbar button.
    pub fn trigger_toolbar_button(self: *OverlaySession, btn: toolbar.ToolbarButtonId) void {
        if (self.phase != .editing or self.sliding or self.number_editor != null) return;
        self.set_hover(.{}, false);
        self.recent_brush = null;
        if (self.cut) |cut| {
            if (btn == .action_cut or btn == .action_close) return self.stop_cut();
            if (cut.anchor != null) return;
            if (!cut.band.is_empty()) {
                if (btn == .action_ok) return self.apply_cut();
                if (btn != .action_undo and btn != .action_redo) return;
            }
            if (btn != .action_undo and btn != .action_redo) self.stop_cut();
        }
        if (toolbar.button_to_tool(btn)) |tool| {
            return self.select_tool(if (self.active_tool == tool) .none else tool);
        }
        switch (btn) {
            .action_undo, .action_redo => {
                if (btn == .action_undo and !self.annotations.can_undo()) return;
                if (btn == .action_redo and !self.annotations.can_redo()) return;
                self.discard_draft();
                const had_base = self.annotations.base != null;
                const changed = if (btn == .action_undo) self.annotations.undo(self.allocator) else self.annotations.redo(self.allocator);
                if (changed) {
                    if (had_base != (self.annotations.base != null) or
                        (self.annotations.base != null and !self.selection.equals(self.annotations.frame)))
                        self.sync_cut_frame();
                    if (self.cut != null) self.cut = .{};
                    self.dirty_badge = true;
                    self.picked_anno = null;
                    self.typing_text = false;
                    self.dirty_canvas = true;
                    self.dirty_toolbar = true;
                    self.dirty_layers = true;
                }
            },
            .action_cut => if (self.actions().enabled(btn)) {
                self.cancel_translation();
                if (self.translate.hasLines()) self.remove_translation();
                self.select_tool(.none);
                self.dismiss_ocr(true);
                self.cut = .{};
            },
            .action_pin => self.finish_pin(),
            .action_save => self.finish_save(),
            .action_ocr => self.run_selection(.ocr_show),
            .action_ocr_copy => self.run_selection(.ocr_copy),
            .action_trans => self.start_translate(),
            .action_rec => self.run_selection(.record),
            .action_long => self.run_selection(.long),
            .action_close => self.leave(.close),
            .action_ok => self.confirm_image(),
            else => {},
        }
    }

    // Ctrl grows the near edge. Ctrl+Shift pulls the opposite edge inward.
    fn nudge_active(self: *OverlaySession, dx: i32, dy: i32, ctrl: bool, shift: bool) void {
        if (self.phase == .choosing or self.phase == .dragging_select) {
            if (self.platform.nudge_cursor) |move| move(self.platform.context, self.active_display, dx, dy);
            return;
        }
        if (self.phase != .editing) return;
        if (self.picked_anno) |idx| {
            const a = self.edit_layer(idx) orelse return;
            self.move_annotation(a, dx, dy);
            return;
        }
        if (self.pin_edit or self.annotations.base != null) return;
        const disp = &self.displays.displays[@intCast(self.active_display)];
        var r = self.selection;
        if (ctrl) {
            if ((dx < 0) != shift) r.left += dx else r.right += dx;
            if ((dy < 0) != shift) r.top += dy else r.bottom += dy;
            if (r.is_empty()) return;
            if (self.rotation.radians == 0) {
                r = r.intersect(.{ .right = disp.pixel_width, .bottom = disp.pixel_height });
            } else {
                if (r.width() > disp.pixel_width or r.height() > disp.pixel_height) return;
                // Each step moves the center half a pixel in the local axes.
                // Carry the subpixel part through repeats to avoid drift.
                const rot = self.rotation;
                const x: f32 = @floatFromInt(dx);
                const y: f32 = @floatFromInt(dy);
                self.resize_fraction[0] += ((rot.c - 1) * x - rot.s * y) * 0.5;
                self.resize_fraction[1] += (rot.s * x + (rot.c - 1) * y) * 0.5;
                const sx = @floor(self.resize_fraction[0] + 0.5);
                const sy = @floor(self.resize_fraction[1] + 0.5);
                self.resize_fraction[0] -= sx;
                self.resize_fraction[1] -= sy;
                r.left += @intFromFloat(sx);
                r.right += @intFromFloat(sx);
                r.top += @intFromFloat(sy);
                r.bottom += @intFromFloat(sy);
            }
        }
        const w = r.width();
        const h = r.height();
        const nx = std.math.clamp(r.left + if (ctrl) 0 else dx, 0, disp.pixel_width - w);
        const ny = std.math.clamp(r.top + if (ctrl) 0 else dy, 0, disp.pixel_height - h);
        const next = Rect{ .left = nx, .top = ny, .right = nx + w, .bottom = ny + h };
        if (next.equals(self.selection) or next.is_empty()) return;
        self.selection = next;
        self.emit(.selection, 0);
        self.dirty_badge = true;
        self.dirty_layers = true;
    }

    // Ensure CPU-readable background pixels are available on the active display.
    fn ensure_cpu_pixels(self: *OverlaySession) ?*types.Display {
        const disp = &self.displays.displays[@intCast(self.active_display)];
        if (self.view) |view| return if (view.ensure_background(disp)) disp else null;
        if (disp.pixels_bgra == null) {
            if (self.platform.capture_map_cpu) |map_fn| {
                _ = map_fn(self.platform.context, self.active_display, disp);
            }
        }
        if (disp.pixel_width <= 0 or disp.pixel_height <= 0 or disp.stride_pixels < disp.pixel_width) return null;
        return if (disp.pixels_bgra != null) disp else null;
    }

    fn scene(self: *const OverlaySession) capture_image.Scene {
        return .{
            .allocator = self.allocator,
            .platform = self.platform,
            .annotations = &self.annotations,
            .view = self.view,
            .selection = self.selection,
            .rotation = self.rotation,
            .translation = &self.translate,
        };
    }

    pub fn build_output_image(self: *OverlaySession) ?capture_image.Image {
        if (self.annotations.base) |base| {
            self.output_serial +%= 1;
            const scale = self.displays.displays[@intCast(self.active_display)].scale_factor;
            return self.scene().pin(base.pixels.ptr, base.size, scale, null);
        }
        if (self.pin_edit) {
            if (self.displays.pin_pixels) |pixels| {
                return self.scene().pin(pixels, self.displays.pin_size, self.displays.displays[0].scale_factor, null);
            }
        }
        return self.compose(false, null);
    }

    pub fn pin_marks(self: *OverlaySession, marks: []u32) bool {
        if (self.annotations.base) |base| {
            const scale = self.displays.displays[@intCast(self.active_display)].scale_factor;
            return self.scene().pin(base.pixels.ptr, base.size, scale, marks) != null;
        }
        if (self.displays.pin_pixels) |pixels| {
            return self.scene().pin(pixels, self.displays.pin_size, self.displays.displays[0].scale_factor, marks) != null;
        }
        return self.compose(true, marks) != null;
    }

    // A zoomed pin or a long page is only scaled for display.
    fn badge_size(self: *const OverlaySession) types.Size {
        if (self.annotations.base) |base| return base.size;
        if (self.pin_edit and self.displays.pin_pixels != null) return self.displays.pin_size;
        return .{ .width = self.selection.width(), .height = self.selection.height() };
    }

    // Native crops only belong to the current output, never to a later
    // snapshot whose allocator may have recycled the same address.
    pub fn compose(self: *OverlaySession, transparent: bool, target: ?[]u32) ?capture_image.Image {
        if (!transparent) self.output_serial +%= 1;
        // Snapshot clients request display pixels, including a scaled pin.
        // Once a band is gone they must never fall back to the desktop.
        if (self.annotations.base) |base| {
            const scale = self.displays.displays[@intCast(self.active_display)].scale_factor;
            const size = types.Size{ .width = self.selection.width(), .height = self.selection.height() };
            const src = if (base.scaled.len != 0) base.scaled.ptr else base.pixels.ptr;
            const n: usize = @intCast(size.width * size.height);
            if (target) |dst| if (dst.len != n) return null;
            if (transparent) {
                const marks = target orelse self.allocator.alloc(u32, n) catch return null;
                return self.scene().pin(src, size, scale, marks) orelse {
                    if (target == null) self.allocator.free(marks);
                    return null;
                };
            }
            const img = self.scene().pin(src, size, scale, null) orelse return null;
            const dst = target orelse return img;
            defer self.allocator.free(img.pixels);
            @memcpy(dst, img.pixels);
            return .{ .width = img.width, .height = img.height, .pixels = dst };
        }
        const image = self.scene();
        if (!transparent and self.view != null and @import("builtin").os.tag == .macos and self.source_range() != .sdr) {
            const disp = &self.displays.displays[@intCast(self.active_display)];
            if (image.read_region(-1, disp, target)) |result| return self.masked_output(result, transparent);
        }
        if (self.view != null or transparent) {
            const source = if (self.annotations.needs_background(null) or self.translate.hasLines()) self.ensure_cpu_pixels() orelse return null else &self.displays.displays[@intCast(self.active_display)];
            const rendered = image.render(source, transparent, target) orelse return null;
            return self.masked_output(rendered, transparent);
        }
        if (!transparent and !self.pin_edit) {
            const disp = &self.displays.displays[@intCast(self.active_display)];
            if (@import("builtin").os.tag == .macos or !disp.is_hdr or disp.hdr_rgba16f != null) {
                if (image.read_region(self.active_display, disp, target)) |result| return self.masked_output(result, transparent);
            }
        }
        const rendered = image.render(self.ensure_cpu_pixels() orelse return null, transparent, target) orelse return null;
        return self.masked_output(rendered, transparent);
    }

    fn masked_output(self: *OverlaySession, img: capture_image.Image, transparent: bool) capture_image.Image {
        var out = img;
        if (!transparent) self.mask_window_capture(&out);
        return out;
    }

    fn mask_window_capture(self: *OverlaySession, img: *capture_image.Image) void {
        if (self.pin_edit or self.annotations.base != null or self.rotation.radians != 0) return;
        if (img.width != self.selection.width() or img.height != self.selection.height()) return;
        const mask = self.platform.capture_mask_window orelse return;
        _ = mask(self.platform.context, self.output_index(), self.output_rect(), img.pixels.ptr, img.width, img.height);
    }

    const Destination = enum(i32) { automatic, dialog, clipboard };

    fn confirm_image(self: *OverlaySession) void {
        if (self.annotations.base == null and self.pin_edit and self.stitch_canvas.len == 0) self.finish_pin() else self.finish_copy(.interactive);
    }

    fn finish_copy(self: *OverlaySession, mode: enum { direct, interactive }) void {
        const scrolling = self.stitch_canvas.len != 0 and self.scroll_reply != null;
        if (!scrolling and self.sink == null) {
            _ = self.output(.clipboard);
            return;
        }
        const session = self.stream.session;
        const img = self.build_output_image() orelse return;
        defer self.allocator.free(img.pixels);
        if (scrolling) {
            if (!self.send_scroll(img.pixels, img.width, img.height)) return;
        } else {
            const idx = self.active_display;
            const disp = &self.displays.displays[@intCast(idx)];
            const png = if (self.sink_wants_png and self.cfg.hdr_output and self.prepare_hdr(disp)) self.encode_hdr(disp) catch return else null;
            defer if (png) |data| self.allocator.free(data);
            const notify = self.sink.?;
            self.sink = null;
            const accepted = notify(self.sink_ctx, self.output_index(), self.output_rect(), img.pixels.ptr, if (png) |data| data.ptr else null, if (png) |data| data.len else 0, .copy, false);
            if (!self.is_active() or session != self.stream.session) return;
            // A direct request has no editor in which the caller could retry.
            if (!accepted and mode == .interactive) {
                self.sink = notify;
                return;
            }
            self.sink_ctx = null;
        }
        if (self.is_active() and session == self.stream.session) self.end_output(.clipboard);
    }

    pub fn finish_quick_save(self: *OverlaySession) bool {
        return self.output(.automatic);
    }

    pub fn finish_save(self: *OverlaySession) void {
        _ = self.output(if (self.cfg.quick_save_selection) .automatic else .dialog);
    }

    fn source_bounds(self: *const OverlaySession, disp: *const types.Display) Rect {
        return self.rotation.bounds(self.selection, .{ .right = disp.pixel_width, .bottom = disp.pixel_height });
    }

    // A native crop can finish without mapping the desktop. Map it only
    // when an output actually needs a linear source for the PNG encoder.
    pub fn prepare_hdr(self: *OverlaySession, disp: *const types.Display) bool {
        if (self.annotations.base) |base| return base.source_range() != .sdr;
        if (!self.pin_edit and self.view == null and disp.is_hdr and disp.hdr_rgba16f == null)
            _ = self.ensure_cpu_pixels() orelse return false;
        return self.has_hdr(disp);
    }

    pub fn has_hdr(self: *const OverlaySession, disp: *const types.Display) bool {
        if (self.annotations.base) |base| return base.source_range() != .sdr;
        if (self.view) |view| return view.source_range(self.selection, self.rotation) != .sdr;
        return disp.hdr_rgba16f != null or self.displays.pin_hdr != null;
    }

    // The badge describes captured surfaces, independent of the save format.
    // Never map a texture or scan the selected pixels during a drag.
    pub fn source_range(self: *const OverlaySession) desktop.SourceRange {
        if (self.annotations.base) |base| return base.source_range();
        if (self.view) |view| return view.source_range(self.selection, self.rotation);
        const d = &self.displays.displays[@intCast(self.active_display)];
        return if (d.is_hdr or d.hdr_rgba16f != null or self.displays.pin_hdr != null) .hdr else .sdr;
    }

    pub fn matches_pin_frame(self: *const OverlaySession, display: i32, frame: Rect) bool {
        if (!self.is_active()) return false;
        if (self.annotations.base != null) return display == -1 and frame.equals(.{});
        return display == self.output_index() and frame.equals(self.output_rect()) and !frame.is_empty();
    }

    pub fn pin_white(self: *OverlaySession) f32 {
        if (self.annotations.base) |base| {
            if (base.source_range() == .sdr) return 0;
            const frame = base.display();
            const box = Rect{ .right = base.size.width, .bottom = base.size.height };
            const region = hdr_png.Crop{ .rect = box };
            return if (region.inspect(&frame, box, .{}, true) != .ordinary) base.white else 0;
        }
        const d = &self.displays.displays[@intCast(self.active_display)];
        const area = self.source_bounds(d);
        const crop = hdr_png.Crop{ .rect = self.selection, .rotation = self.rotation };
        if (self.view) |view| {
            if (view.source_range(self.selection, self.rotation) == .sdr) return 0;
            const linear = view.linear(area, crop) catch return 0;
            return linear.hdr_white;
        }
        return if (crop.inspect(d, area, .{}, true) != .ordinary) d.hdr_white else 0;
    }

    const HdrFrame = struct {
        source: types.Display,
        rect: Rect,
        marks: ?[]u32 = null,
    };

    // A pin can be zoomed or partially off screen. Its original pixels and
    // annotations use the same unscaled coordinates for display and export.
    pub fn hdr_frame(self: *OverlaySession, disp: *const types.Display) !HdrFrame {
        var frame = HdrFrame{ .source = disp.*, .rect = self.selection };
        if (self.annotations.base) |base| {
            if (base.source_range() == .sdr) return error.NoHdr;
            frame.source = base.display();
            frame.rect = .{ .right = base.size.width, .bottom = base.size.height };
        } else if (self.view) |view| {
            const area = self.source_bounds(disp);
            frame.source = try view.linear(area, null);
            frame.rect = desktop.move(self.selection, -area.left, -area.top);
        } else if (self.pin_edit) {
            const size = self.displays.pin_size;
            frame.source.hdr_rgba16f = self.displays.pin_hdr orelse return error.NoHdr;
            frame.source.pixel_width = size.width;
            frame.source.pixel_height = size.height;
            frame.source.hdr_stride_pixels = size.width;
            frame.rect = .{ .right = size.width, .bottom = size.height };
        }
        if (self.annotations.items.items.len != 0 or self.translate.hasLines()) {
            const count = @as(usize, @intCast(frame.rect.width())) * @as(usize, @intCast(frame.rect.height()));
            const marks = try self.allocator.alloc(u32, count);
            errdefer self.allocator.free(marks);
            if (!self.pin_marks(marks)) return error.NoLayer;
            frame.marks = marks;
        }
        return frame;
    }

    pub fn encode_hdr(self: *OverlaySession, disp: *const types.Display) ![]u8 {
        const frame = try self.hdr_frame(disp);
        defer if (frame.marks) |marks| self.allocator.free(marks);
        return hdr_png.encode(self.allocator, &frame.source, frame.rect, self.rotation, frame.marks);
    }

    fn end_output(self: *OverlaySession, dest: Destination) void {
        const id: toolbar.ToolbarButtonId = if (dest == .clipboard) .action_ok else .action_save;
        self.emit(.output, @backingInt(id));
        self.close_capture(if (dest == .clipboard) .copy else .save);
    }

    // A native dialog can dispatch messages, including the end of this
    // capture. Only finish the session that produced the image.
    fn output(self: *OverlaySession, dest: Destination) bool {
        const session = self.stream.session;
        const panel = if (dest == .dialog) self.platform.save_panel else null;
        if (panel) |show| show(self.platform.context, true);
        const ok = self.write_output(dest);
        if (self.is_active() and session == self.stream.session) {
            if (ok) self.end_output(dest) else if (panel) |show| show(self.platform.context, false);
        }
        return ok;
    }

    // Freeze both representations before releasing the platform's frame. Keep
    // the 8-bit path for SDR-only clipboard readers, even in HDR mode.
    fn write_output(self: *OverlaySession, dest: Destination) bool {
        const ctx = self.platform.context;
        const session = self.stream.session;
        const also_save = self.cfg.also_save_on_copy;
        const format = self.cfg.default_format;
        const hdr = if ((!self.pin_edit or self.displays.pin_hdr != null or self.annotations.base != null) and self.cfg.hdr_output) self.platform.hdr_output else null;
        const disp = &self.displays.displays[@intCast(self.active_display)];
        if (hdr != null and self.prepare_hdr(disp)) {
            const send = hdr.?;
            const png = self.encode_hdr(disp) catch {
                _ = send(ctx, null, 0, 4, null, 0, 0);
                return false;
            };
            defer self.allocator.free(png);
            var sdr = if (dest == .clipboard) self.build_output_image() orelse return false else null;
            defer if (sdr) |img| self.allocator.free(img.pixels);
            const size = self.badge_size();
            const w = size.width;
            const h = size.height;
            if (!send(ctx, png.ptr, png.len, @backingInt(dest), if (sdr) |img| img.pixels.ptr else null, w, h)) return false;
            if (!self.is_active() or self.stream.session != session) return true;
            self.remember_capture(if (sdr) |*img| img else null, .add, true);
            if (dest != .clipboard or !also_save) return true;
            self.end_output(dest);
            _ = send(ctx, png.ptr, png.len, @backingInt(Destination.automatic), null, w, h);
            return true;
        }
        var img = self.build_output_image() orelse return false;
        defer self.allocator.free(img.pixels);
        switch (dest) {
            .clipboard => {
                const copy = self.platform.clipboard_write_image orelse return false;
                if (!copy(ctx, img.pixels.ptr, img.width, img.height, img.width)) return false;
                self.remember_capture(&img, .add, !also_save);
                if (!also_save) return true;
                self.end_output(dest);
            },
            .dialog => {
                const save = self.platform.image_save_dialog orelse return false;
                const ok = save(ctx, "", img.pixels.ptr, img.width, img.height, img.width);
                if (ok and self.is_active() and self.stream.session == session) self.remember_capture(&img, .add, true);
                return ok;
            },
            .automatic => {},
        }
        const save = self.platform.image_save_file orelse return dest == .clipboard;
        const ok = save(ctx, "", format, img.pixels.ptr, img.width, img.height, img.width);
        if (ok and dest == .automatic) self.remember_capture(&img, .add, true);
        return ok or dest == .clipboard;
    }

    // Keep the original image and history until the pin accepts the result.
    fn finish_pin(self: *OverlaySession) void {
        const create = self.platform.pin_create orelse return;
        const session = self.stream.session;
        const disp_idx = self.active_display;
        const replace = self.annotations.base == null and self.pin_edit and self.stitch_canvas.len == 0;
        const save = !replace and self.cfg.also_save_on_copy;
        const hdr = if (save and self.cfg.hdr_output) self.platform.hdr_output else null;
        const disp = &self.displays.displays[@intCast(disp_idx)];
        var img = self.build_output_image() orelse return;
        defer self.allocator.free(img.pixels);
        const png = if (hdr != null and self.prepare_hdr(disp)) self.encode_hdr(disp) catch {
            _ = hdr.?(self.platform.context, null, 0, 4, null, 0, 0);
            return;
        } else null;
        defer if (png) |bytes| self.allocator.free(bytes);
        const ctx = self.platform.context;
        const composed = self.annotations.base != null;
        if (!create(ctx, if (composed) -1 else self.output_index(), if (composed) .{} else self.output_rect(), img.pixels.ptr, img.width, img.height, img.width)) return;
        if (!self.is_active() or session != self.stream.session) return;
        self.remember_capture(&img, .add_pin, !save or png != null);
        self.emit(.output, @backingInt(toolbar.ToolbarButtonId.action_pin));
        self.close_capture(.pin);
        if (!save) return;
        if (png) |bytes| {
            _ = hdr.?(ctx, bytes.ptr, bytes.len, 0, null, img.width, img.height);
        } else {
            if (self.platform.image_save_file) |write| {
                _ = write(ctx, "", self.cfg.default_format, img.pixels.ptr, img.width, img.height, img.width);
            }
        }
    }

    // Recording and scrolling both use the visible, axis-aligned desktop region.
    fn usable_region(area: Rect) bool {
        return area.width() >= 16 and area.height() >= 16;
    }

    const ScreenRegion = struct { index: i32, box: Rect };

    fn capture_region(self: *const OverlaySession) ?ScreenRegion {
        if (self.pin_edit or self.annotations.base != null) return null;
        const disp = &self.displays.displays[@intCast(self.active_display)];
        const sel = self.source_bounds(disp);
        if (!usable_region(sel)) return null;
        if (self.view) |v| {
            const i = desktop.containing(&v.list, v.global(sel)) orelse return null;
            const b = v.screen(i);
            return .{ .index = i, .box = desktop.move(sel, -b.left, -b.top) };
        }
        return .{ .index = self.active_display, .box = sel };
    }

    pub fn finish_record(self: *OverlaySession, as_gif: bool) void {
        if (!self.platform.can_record()) return;
        const sel = self.capture_region() orelse return;
        self.emit(.output, @backingInt(toolbar.ToolbarButtonId.action_rec));
        const previous = self.command_notices;
        self.command_notices = self.notices_enabled();
        defer self.command_notices = previous;
        self.cancel();
        self.platform.record_start.?(self.platform.context, sel.index, sel.box, as_gif);
    }

    // Enter honors the original command's destinations. A toolbar save
    // or pin explicitly overrides those destinations.
    pub fn send_scroll(self: *OverlaySession, pixels: []const u32, width: i32, height: i32) bool {
        const reply = self.scroll_reply orelse return false;
        self.scroll_reply = null;
        if (reply.copy(pixels, width, height)) return true;
        self.scroll_reply = reply;
        return false;
    }

    pub fn finish_scroll(self: *OverlaySession, action: commands.CaptureAction) void {
        const reply = self.scroll_reply orelse return;
        self.scroll_reply = null;
        _ = reply.sink(reply.ctx, reply.display, reply.region, null, null, 0, action, true);
    }

    // Do not report cancellation just because the scrolling toolbar has
    // taken over. A rejected start or a cancelled stitch completes it once.
    pub fn finish_long_capture(self: *OverlaySession) void {
        if (self.scroll_reply != null) return;
        const start = self.platform.long_capture_start orelse return;
        const region = self.capture_region() orelse return;
        const index = region.index;
        const sel = region.box;
        self.emit(.output, @backingInt(toolbar.ToolbarButtonId.action_long));
        if (self.sink) |notify| {
            self.scroll_reply = .{ .sink = notify, .ctx = self.sink_ctx, .display = index, .region = sel };
            self.sink = null;
            self.sink_ctx = null;
        }
        self.cancel();
        if (!start(self.platform.context, index, sel)) self.finish_scroll(.cancel);
    }

    const ReadCtx = struct {
        owner: ?*OverlaySession,
        allocator: std.mem.Allocator,
        stamp: recognition.Stamp,
        size: types.Size,
    };

    fn can_read_lines(self: *const OverlaySession) bool {
        return features.ocr and self.cfg.ocr_engine <= 3 and self.platform.ocr_lines_async != null;
    }

    fn read_stamp(self: *const OverlaySession) recognition.Stamp {
        return .{
            .session = self.stream.session,
            .revision = self.revision,
            .engine = self.cfg.ocr_engine,
            .language = self.cfg.ocr_language,
            .accurate = self.cfg.ocr_accurate,
            .preserve_table = self.cfg.ocr_preserve_table,
        };
    }

    fn clear_lines(self: *OverlaySession) void {
        if (!features.ocr) return;
        if (self.line_cache) |cache| cache.deinit(self.allocator);
        self.line_cache = null;
    }

    fn cached_lines(self: *OverlaySession) ?*recognition.Lines {
        if (self.line_cache) |*cache| {
            if (!self.dirty_canvas and !self.dirty_badge and std.meta.eql(cache.stamp, self.read_stamp())) return cache;
        }
        return null;
    }

    const ReadImage = struct {
        pixels: [*]const u32,
        size: types.Size,
        stride: i32,
        owned: []u32 = &.{},
    };

    // Both hosts copy rows into their worker before returning. For simple
    // SDR crops borrow the frozen pixels, even if the display rows are padded.
    fn read_image(self: *OverlaySession) ?ReadImage {
        if (!self.translate.hasLines() and self.rotation.radians == 0 and self.annotations.items.items.len == 0) {
            if (self.annotations.base) |base| return .{ .pixels = base.pixels.ptr, .size = base.size, .stride = base.size.width };
            if (self.pin_edit) {
                if (self.displays.pin_pixels) |px| return .{ .pixels = px, .size = self.displays.pin_size, .stride = self.displays.pin_size.width };
            } else if (self.view == null) {
                const d = &self.displays.displays[@intCast(self.active_display)];
                const r = self.selection;
                if (d.pixels_bgra != null and !d.is_hdr and d.hdr_rgba16f == null and d.stride_pixels >= d.pixel_width and
                    r.left >= 0 and r.top >= 0 and r.right <= d.pixel_width and r.bottom <= d.pixel_height and !r.is_empty())
                {
                    const offset = @as(usize, @intCast(r.top)) * @as(usize, @intCast(d.stride_pixels)) + @as(usize, @intCast(r.left));
                    return .{ .pixels = d.pixels_bgra.? + offset, .size = .{ .width = r.width(), .height = r.height() }, .stride = d.stride_pixels };
                }
            }
        }
        const img = self.build_output_image() orelse return null;
        return .{ .pixels = img.pixels.ptr, .size = .{ .width = img.width, .height = img.height }, .stride = img.width, .owned = img.pixels };
    }

    // One local read can feed the live panel, copy and a translation.
    // Coalesce rapid changes. A stale completion starts only the latest read.
    fn read_lines(self: *OverlaySession) void {
        if (self.line_read != null) return;
        if (self.cached_lines()) |cache| return self.deliver_lines(cache.size, cache.boxes, cache.blob.ptr, true);
        self.clear_lines();
        const img = self.read_image() orelse return self.deliver_lines(.{}, &.{}, "", false);
        defer self.allocator.free(img.owned);
        const job = self.allocator.create(ReadCtx) catch return self.deliver_lines(.{}, &.{}, "", false);
        job.* = .{ .owner = self, .allocator = self.allocator, .stamp = self.read_stamp(), .size = img.size };
        self.line_read = job;
        if (!self.platform.ocr_lines_async.?(self.platform.context, img.pixels, img.size.width, img.size.height, img.stride, lines_done, job))
            lines_done(null, 0, null, false, job);
    }

    fn lines_done(boxes: ?[*]const types.OcrBox, count: usize, blob: ?[*]const u8, ok: bool, ctx: ?*anyopaque) callconv(.c) void {
        const job: *ReadCtx = @ptrCast(@alignCast(ctx orelse return));
        defer job.allocator.destroy(job);
        const self = job.owner orelse return;
        self.line_read = null;
        if (!std.meta.eql(self.read_stamp(), job.stamp) or self.phase != .editing or self.dirty_canvas or self.dirty_badge) {
            self.ocr.busy = false;
            self.ocr.revision = 0;
            if (self.trans_request) |req| {
                if (req.job.rects.len == 0) {
                    if (req.current() != null) return self.read_lines();
                    req.release();
                }
            }
            if (!self.dirty_canvas and !self.dirty_badge) self.follow_ocr();
            return;
        }
        const valid = ok and count <= 65536 and (count == 0 or (boxes != null and blob != null));
        self.deliver_lines(job.size, if (valid and count != 0) boxes.?[0..count] else &.{}, blob orelse "", valid);
    }

    fn deliver_lines(self: *OverlaySession, size: types.Size, boxes: []const types.OcrBox, blob: [*]const u8, ok: bool) void {
        if (self.trans_request) |req| {
            if (req.job.rects.len == 0) {
                req.size = size;
                translate_lines(req, boxes, blob, ok);
            }
        }
        if (!self.ocr.busy) return;
        if (!self.ocr.open or !ok or boxes.len == 0) return panel_result("", 0, ok, self);
        if (self.line_cache == null) {
            self.line_cache = recognition.Lines.init(self.allocator, self.read_stamp(), size, boxes, blob) catch
                return panel_result("", 0, false, self);
        }
        const text = self.line_cache.?.formatted(self.allocator) catch return panel_result("", 0, false, self);
        panel_result(text.ptr, text.len, true, self);
    }

    // The platform copies inputs before returning and completes on the UI
    // thread. A late callback owns only its detached request, never a session.
    const TranslateCtx = struct {
        owner: ?*OverlaySession,
        allocator: std.mem.Allocator,
        stamp: recognition.Stamp,
        display: i32,
        rotation: Rotation,
        area: Rect,
        size: types.Size = .{},
        job: translation_job.Job,

        fn send(req: *TranslateCtx, s: *OverlaySession) bool {
            const post = s.platform.http_post_async orelse return false;
            var scratch = std.heap.ArenaAllocator.init(req.allocator);
            defer scratch.deinit();
            const request = req.job.request(scratch.allocator(), &s.bing_form) catch return false;
            return post(s.platform.context, &request, translate_http, req);
        }

        // Discard replies for an outdated selection before sending another batch or painting its text.
        fn current(req: *TranslateCtx) ?*OverlaySession {
            const s = req.owner orelse return null;
            if (s.trans_request != req or !s.has_translation() or s.phase != .editing or s.cut != null or
                !std.meta.eql(s.read_stamp(), req.stamp) or s.dirty_canvas or s.dirty_badge or
                s.active_display != req.display or s.rotation.radians != req.rotation.radians or !s.selection.equals(req.area) or
                !req.job.current(s.cfg))
                return null;
            return s;
        }

        fn release(req: *TranslateCtx) void {
            if (req.owner) |s| {
                if (s.trans_request == req) s.trans_request = null;
            }
            req.job.deinit();
            req.allocator.destroy(req);
        }
    };

    fn cancel_translation(self: *OverlaySession) void {
        if (!features.ocr) return;
        const req = self.trans_request orelse return;
        req.owner = null;
        self.trans_request = null;
        // OCR belongs to the shared reader. Only HTTP owns this request.
        if (req.job.rects.len == 0) return req.release();
        if (self.platform.cancel_http) |stop_http| stop_http(self.platform.context);
    }

    fn remove_translation(self: *OverlaySession) void {
        self.trans_stale = self.trans_stale.unite(self.translate.bounds());
        self.translate.clearLines();
        self.damage = null;
        self.dirty_canvas = true;
    }

    fn translation_time(self: *const OverlaySession) f64 {
        return if (self.platform.now_ms) |now| now(self.platform.context) else 0;
    }

    fn start_translate(self: *OverlaySession) void {
        if (!features.ocr or !self.has_translation() or self.phase != .editing) return;
        if (self.trans_request != null) return self.cancel_translation();
        if (self.translate.hasLines()) {
            self.remove_translation();
            return self.flush_layers();
        }
        if (self.cut != null or self.selection.is_empty() or !self.actions().enabled(.action_trans)) return;
        const locale = i18n.Locale{ .language = self.cfg.active_language() };
        if (!self.can_read_lines()) return self.showNotice(locale.tr(.translate_need_offline), 2600);
        if (!self.cfg.ai_configured()) return self.showNotice(locale.tr(.translate_no_service), 2600);
        if (self.is_editing_text()) self.select_tool(.none);
        if (self.dirty_canvas or self.dirty_badge) self.flush_layers();
        const req = self.allocator.create(TranslateCtx) catch return self.showNotice(locale.tr(.translate_failed), 2200);
        req.* = .{
            .owner = self,
            .allocator = self.allocator,
            .stamp = self.read_stamp(),
            .display = self.active_display,
            .rotation = self.rotation,
            .area = self.selection,
            .job = translation_job.Job.init(self.allocator, self.cfg, &self.bing_form, self.translation_time()) catch {
                self.allocator.destroy(req);
                return self.showNotice(locale.tr(.translate_failed), 2200);
            },
        };
        self.trans_request = req;
        self.showNotice(locale.tr(.translate_working), 1500);
        self.dismiss_ocr(true);
        self.read_lines();
    }

    fn showNotice(self: *const OverlaySession, message: []const u8, ms: u32) void {
        if (self.platform.notice) |show| show(self.platform.context, message.ptr, message.len, ms);
    }

    fn local_ocr_error(self: *const OverlaySession) void {
        const label: [*:0]const u8 = if (self.cfg.ocr_engine == 3)
            "Check the OCR language pack"
        else if (@import("builtin").os.tag == .macos)
            "Text recognition failed."
        else
            "OCR failed. Check the OCR files.";
        self.showNotice(std.mem.span(i18n.native(self.cfg.active_language(), label)), 2400);
    }

    fn translate_lines(req: *TranslateCtx, boxes: []const types.OcrBox, blob: [*]const u8, ok: bool) void {
        var forwarded = false;
        defer if (!forwarded) req.release();
        const self = req.current() orelse return;
        const locale = i18n.Locale{ .language = self.cfg.active_language() };
        if (!ok) return self.local_ocr_error();
        if (boxes.len == 0) return self.showNotice(locale.tr(.translate_no_text), 2200);
        req.job.collect(req.size, boxes, blob) catch |err| {
            const label: i18n.StringId = switch (err) {
                error.NoText => .translate_no_text,
                error.TooLong => .translate_too_long,
                else => .translate_failed,
            };
            return self.showNotice(locale.tr(label), 2200);
        };
        if (self.line_cache == null and boxes.len <= 2048) {
            self.line_cache = recognition.Lines.retain(self.allocator, req.stamp, req.size, boxes, blob, 32768) catch null;
        }
        forwarded = req.send(self);
        if (!forwarded) self.showNotice(locale.tr(.translate_failed), 2200);
    }

    fn translate_http(body: ?[*]const u8, len: usize, status: u32, ok: bool, ctx: ?*anyopaque) callconv(.c) void {
        const req: *TranslateCtx = @ptrCast(@alignCast(ctx orelse return));
        var forwarded = false;
        defer if (!forwarded) req.release();
        const self = req.current() orelse return;
        const locale = req.job.locale;
        const failed = locale.tr(.translate_failed);
        if (!ok or status != 200 or len == 0 or body == null) {
            if (req.job.mode == .bing_web) self.bing_form = .{};
            if (status == 429) return self.showNotice(locale.tr(.translate_limited), 3000);
            // Service errors can include a copy of the submitted text or key.
            var buf: [256]u8 = undefined;
            const text = if (status == 0 or status == 200) failed else std.fmt.bufPrint(&buf, "{s} (HTTP {d})", .{ failed, status }) catch failed;
            return self.showNotice(text, 3000);
        }
        const complete = req.job.accept(body.?[0..len], &self.bing_form, self.translation_time()) catch {
            if (req.job.mode == .bing_web) self.bing_form = .{};
            return self.showNotice(failed, 2200);
        };
        if (!complete) {
            forwarded = req.send(self);
            if (!forwarded) self.showNotice(failed, 2200);
            return;
        }
        self.trans_request = null;
        req.owner = null;
        // Publish all rows together and let the completed job release the previous overlay.
        std.mem.swap(translate.State, &self.translate, &req.job.result);
        self.translate.source = req.size;
        self.translate.area = req.area;
        self.translate.rotation = req.rotation;
        if (req.rotation.radians != 0) {
            const disp = self.ensure_cpu_pixels() orelse {
                self.translate.clearLines();
                return self.showNotice(failed, 2200);
            };
            self.translate.prepareRotation(&.{
                .pixels = @constCast(disp.pixels_bgra.?),
                .stride = disp.stride_pixels,
                .clip = .{ .right = disp.pixel_width, .bottom = disp.pixel_height },
            }) catch {
                self.translate.clearLines();
                return self.showNotice(failed, 2200);
            };
        }
        self.translate.undo_count = self.annotations.undo_ops.items.len;
        self.translate.redo_count = self.annotations.redo_ops.items.len;
        self.dirty_canvas = true;
        self.damage = null;
        self.flush_layers();
    }

    // Run local OCR on the selected region and either show panel or copy directly.
    fn finish_ocr(self: *OverlaySession, copy_only: bool) void {
        if (!self.has_ocr()) return;
        self.emit(.output, @backingInt(if (copy_only) toolbar.ToolbarButtonId.action_ocr_copy else toolbar.ToolbarButtonId.action_ocr));
        if (!copy_only and self.platform.ocr_panel != null) {
            if (self.ocr.open) {
                if (!self.ocr.live or self.ocr.visible) return self.dismiss_ocr(true);
                // An empty live result has no panel to dismiss. One click
                // explicitly requests the ordinary panel, including errors.
                self.ocr.live = false;
                if (!self.ocr.busy) self.ocr.revision = 0;
            }
            self.ocr.open = true;
            self.dirty_toolbar = true;
            return;
        }
        if (copy_only) {
            if (self.cached_lines()) |cache| {
                if (self.platform.clipboard_write_text) |write| {
                    const text = cache.formatted(self.allocator) catch "";
                    if (text.len != 0 and write(self.platform.context, text.ptr, text.len))
                        return self.close_capture(.text);
                }
            }
        }
        if (self.ocr.busy or self.line_read != null) {
            self.ocr.copy_pending = true;
            self.ocr.open = true;
            // A pending panel owns its original revision. Only a standalone
            // line read (translation) needs to attach a panel for quick copy.
            if (!self.ocr.busy) {
                self.ocr.busy = true;
                self.ocr.session = self.line_read.?.stamp.session;
                self.ocr.revision = self.line_read.?.stamp.revision;
            }
            return;
        }
        const img = self.build_output_image() orelse return;
        defer self.allocator.free(img.pixels);
        if (self.recognize_output(img.pixels.ptr, img.width, img.height, copy_only, self.stitch_canvas.len != 0)) self.cancel();
    }

    pub fn ocr_copied(self: *OverlaySession) void {
        if (self.ocr.open) self.close_capture(.text);
    }

    // The result belongs to the operation that queued it. A user can start
    // a new capture while the recognition worker is still running.
    pub fn recognize_output(self: *OverlaySession, px: [*]const u32, width: i32, height: i32, copy: bool, scrolling: bool) bool {
        const reply: ?CaptureReply = if (scrolling) self.scroll_reply else if (self.sink) |sink|
            .{ .sink = sink, .ctx = self.sink_ctx, .display = self.output_index(), .region = self.output_rect() }
        else
            null;
        if (!self.detached.submit(self.platform, reply, px, width, height, copy, scrolling)) return false;
        if (scrolling) self.scroll_reply = null else {
            self.sink = null;
            self.sink_ctx = null;
        }
        return true;
    }

    pub fn dismiss_ocr(self: *OverlaySession, notify: bool) void {
        if (features.ocr) self.ocr.dismiss(self.platform, notify);
    }

    // One outstanding request per session. Coalesce changes while a worker runs
    // and re-read only after the user finishes dragging or editing.
    fn follow_ocr(self: *OverlaySession) void {
        if (!features.ocr) return;
        if (self.ocr.live and (!self.cfg.ocr_live or !self.can_read_lines() or self.active_tool != .none))
            return self.dismiss_ocr(true);
        if (!self.ocr.open) return;
        const panel = self.platform.ocr_panel orelse return;
        if (self.ocr.visible and !self.ocr.current(self.stream.session, self.revision)) {
            self.ocr.visible = false;
            panel(self.platform.context, -1, .{}, null, 0);
        }
        if (self.ocr.busy or self.phase != .editing or self.sliding or self.is_editing_text() or self.selection.is_empty()) return;
        if (self.ocr.copy_pending) {
            self.ocr.copy_pending = false;
            return self.finish_ocr(true);
        }
        if (self.ocr.current(self.stream.session, self.revision)) return;
        if (self.line_read != null and !self.can_read_lines()) return;
        const recognize = self.platform.ocr_recognize_async orelse return;
        self.ocr.session = self.stream.session;
        self.ocr.revision = self.revision;
        if (self.can_read_lines()) {
            self.ocr.busy = true;
            return self.read_lines();
        }
        const img = self.build_output_image() orelse return self.dismiss_ocr(true);
        defer self.allocator.free(img.pixels);
        self.ocr.busy = true;
        if (!recognize(self.platform.context, img.pixels.ptr, img.width, img.height, img.width, panel_result, self)) {
            panel_result("", 0, false, self);
        }
    }

    fn panel_result(text: [*]const u8, len: usize, ok: bool, ctx: ?*anyopaque) callconv(.c) void {
        const self: *OverlaySession = @ptrCast(@alignCast(ctx orelse return));
        const stable = self.phase == .editing and !self.sliding and !self.is_editing_text();
        const action = self.ocr.completed(stable, self.stream.session, self.revision);
        switch (action) {
            .ignore => return,
            .refresh => return self.follow_ocr(),
            .copy => {
                if (ok and len != 0) {
                    if (self.platform.clipboard_write_text) |copy| {
                        if (copy(self.platform.context, text, len)) return self.close_capture(.text);
                    }
                }
            },
            .show => if (self.ocr.live and (!ok or len == 0)) return,
        }
        // Passive reads stay quiet. An explicit request must distinguish a
        // failed engine from a successful read of a blank image.
        if (!ok and self.can_read_lines()) {
            self.dismiss_ocr(true);
            return self.local_ocr_error();
        }
        const display = self.displays.displays[@intCast(self.active_display)];
        const bounds = self.rotation.bounds(self.selection, .{ .right = display.pixel_width, .bottom = display.pixel_height });
        const panel = self.platform.ocr_panel orelse return;
        self.ocr.visible = true;
        if (self.view) |v| {
            const b = v.screen(v.controls);
            panel(self.platform.context, v.controls, desktop.move(bounds.intersect(b), -b.left, -b.top), text, if (ok) len else 0);
        } else panel(self.platform.context, self.active_display, bounds, text, if (ok) len else 0);
    }

    fn display_cursor(self: *const OverlaySession) Point {
        const d = &self.displays.displays[@intCast(self.active_display)];
        return .{
            .x = std.math.clamp(self.cursor.x, 0, d.pixel_width - 1),
            .y = std.math.clamp(self.cursor.y, 0, d.pixel_height - 1),
        };
    }

    // A clipped tile has the same edge behavior as a frozen display. Retain
    // full display coordinates for placement and use local ones for sampling.
    fn picker_source(self: *OverlaySession, point: *Point) ?types.Display {
        const d = &self.displays.displays[@intCast(self.active_display)];
        point.* = self.display_cursor();
        if (self.annotations.base) |base| {
            const sel = self.selection;
            if (sel.contains(point.x, point.y)) {
                point.x -= sel.left;
                point.y -= sel.top;
                return .{
                    .pixel_width = sel.width(),
                    .pixel_height = sel.height(),
                    .stride_pixels = sel.width(),
                    .pixels_bgra = if (base.scaled.len > 0) base.scaled.ptr else base.pixels.ptr,
                };
            }
        }
        if (self.view) |view| {
            const i = view.at(point.*) orelse return null;
            const b = view.screen(i);
            point.x -= b.left;
            point.y -= b.top;
            const panel = &view.list.displays[@intCast(i)];
            if (self.picker.sample(self.platform, i, panel, false, point)) |tile| return tile;
            if (panel.pixels_bgra == null) {
                const map = self.platform.capture_map_cpu orelse return null;
                if (!map(self.platform.context, i, panel)) return null;
            }
            return panel.*;
        }
        if (self.picker.sample(self.platform, self.active_display, d, self.intent == .picker and self.cfg.picker_live, point)) |tile| return tile;
        return (self.ensure_cpu_pixels() orelse return null).*;
    }

    // Stationary cursors still sample animated content. Avoid re-rasterizing
    // the readout unless a pixel changed or the copy confirmation expired.
    pub fn refresh_picker(self: *OverlaySession) void {
        if (self.intent != .picker or self.phase == .idle) return;
        if (self.picker.length != 0 and self.picker.feedback(self.platform).len == 0) self.dirty_magnifier = true;
        if (!self.cfg.picker_live or self.platform.picker_sample == null) return;
        const previous = self.picker.tile;
        var pt: Point = undefined;
        const d = self.picker_source(&pt) orelse return;
        if (d.pixels_bgra.? != self.picker.tile[0..].ptr) return;
        const count: usize = @intCast(d.pixel_width * d.pixel_height);
        if (!std.mem.eql(u32, self.picker.tile[0..count], previous[0..count])) self.dirty_magnifier = true;
        self.picker.ready = self.dirty_magnifier;
    }

    // Swatches and clipboard reads share the magnifier's clipped source.
    fn cursor_color(self: *OverlaySession) ?u32 {
        var pt: Point = undefined;
        const disp = self.picker_source(&pt) orelse return null;
        const offset = @as(usize, @intCast(pt.y)) * @as(usize, @intCast(disp.stride_pixels)) + @as(usize, @intCast(pt.x));
        return disp.pixels_bgra.?[offset];
    }

    fn copy_cursor_color(self: *OverlaySession) void {
        const px = self.cursor_color() orelse return;
        var buf: [32]u8 = undefined;
        const text = magnifier.color_label(&buf, px, self.show_hex);

        if (self.platform.clipboard_write_text) |copy_txt| {
            if (copy_txt(self.platform.context, text.ptr, text.len)) {
                if (self.intent != .picker) return self.close_capture(.text);
                self.picker.confirm(self.platform, text);
            }
        }
    }

    // A stationary direction cue must not cover a note. Check its two
    // parts separately so moving the note away leaves the gap usable.
    fn covers_text(self: *const OverlaySession, frame: Rect, scale: f32) bool {
        if (frame.intersect(self.canvas_bounds).is_empty()) return false;
        for (self.annotations.items.items) |*a| {
            if (!a.has_text()) continue;
            if (a.tool == .number and !frame.intersect(a.number_box(scale)).is_empty()) return true;
            if (!frame.intersect(a.caption_box(scale)).is_empty()) return true;
        }
        return false;
    }

    // The native compositor and a multi-display view share one frame API.
    // Canvas patches retain their own dirty rectangles and strides.
    const Layers = struct {
        ctx: ?*anyopaque,
        display: i32,
        resolve: @TypeOf(&desktop.View.layer),
        set: @TypeOf(&desktop.View.box),
        upload: ?@TypeOf(&desktop.View.upload),

        fn get(l: *const Layers, kind: types.LayerKind) types.LayerHandle {
            return l.resolve(l.ctx, l.display, kind);
        }

        fn place(l: *const Layers, layer: types.LayerHandle, frame: Rect, visible: bool) void {
            l.set(l.ctx, layer, frame, 255, visible);
        }

        fn show(l: *const Layers, kind: types.LayerKind, frame: Rect, visible: bool) void {
            l.place(l.get(kind), frame, visible);
        }

        fn image(l: *const Layers, layer: types.LayerHandle, pixels: [*]const u32, w: i32, h: i32) void {
            if (l.upload) |send| send(l.ctx, layer, .{ .right = w, .bottom = h }, pixels, w, h, w);
        }
    };

    fn tilt_badge(self: *OverlaySession, full: Rect, scale: f32, badge: types.LayerHandle, direction: types.LayerHandle, layers: *const Layers) void {
        const sel = self.selection;
        const rot = self.rotation;
        const moving = self.phase == .rotating;
        const arrow = rotation_ui.Compass.layout(rot, sel, scale, moving);
        const side = arrow.frame.width();
        const degrees: i32 = @intFromFloat(@round(rot.radians * (1800.0 / std.math.pi)));
        if (degrees != self.last_badge_angle or sel.width() != self.last_badge_w or sel.height() != self.last_badge_h)
            self.badge_width = toolbar.badge_width(self.platform, sel.width(), sel.height(), self.badge_range.label(), degrees, scale);
        const w = self.badge_width;
        const h: i32 = @intFromFloat(@round(22 * scale));
        const wf: f32 = @floatFromInt(w);
        const hf: f32 = @floatFromInt(h);
        const rw: i32 = @intFromFloat(@ceil(@abs(rot.c) * wf + @abs(rot.s) * hf));
        const rh: i32 = @intFromFloat(@ceil(@abs(rot.s) * wf + @abs(rot.c) * hf));
        const gap: i32 = @intFromFloat(@round(4 * scale));
        const pos = rot.map(sel, .{ .x = sel.left + @divTrunc(w, 2), .y = sel.top - gap - @divTrunc(h, 2) }, false);
        const x = std.math.clamp(pos.x - @divTrunc(rw, 2), 0, @max(0, full.right - rw));
        const y = std.math.clamp(pos.y - @divTrunc(rh, 2), 0, @max(0, full.bottom - rh));
        if (degrees != self.last_badge_angle or sel.width() != self.last_badge_w or sel.height() != self.last_badge_h or side != @abs(self.last_arrow_size) or moving != (self.last_arrow_size < 0)) {
            const label_len: usize = @intCast(w * h);
            const needed: usize = @intCast(@max(w * h + rw * rh, side * side));
            if (!self.prepare_scratch(&self.badge_buf, needed)) return;
            toolbar.render_size_badge(self.badge_buf, w, h, sel.width(), sel.height(), self.badge_range.label(), degrees, scale, self.platform);
            const dest = self.badge_buf[label_len..];
            rotation_ui.rotate_label(rot, self.badge_buf[0..label_len], w, h, dest, rw, rh);
            layers.image(badge, dest.ptr, rw, rh);
            arrow.paint(rot, self.badge_buf);
            layers.image(direction, self.badge_buf.ptr, side, side);
            self.last_badge_w = sel.width();
            self.last_badge_h = sel.height();
            self.last_badge_angle = degrees;
            self.last_arrow_size = if (moving) -side else side;
        }
        const bx = x + @divTrunc(rw - w, 2);
        const by = y + @divTrunc(rh - h, 2);
        self.badge_rect = .{ .left = bx, .top = by, .right = bx + w, .bottom = by + h };
        layers.place(badge, .{ .left = x, .top = y, .right = x + rw, .bottom = y + rh }, true);
        layers.place(direction, arrow.frame, @min(sel.width(), sel.height()) >= 10 and (moving or !self.covers_text(arrow.frame, scale)));
    }

    // Only a foreground mark with no dependency on the pixels below can
    // move independently. Keep the original ordering for every other edit.
    fn moving_image(self: *OverlaySession, scale: f32, layers: *const Layers, layer: types.LayerHandle) bool {
        const idx = self.picked_anno orelse return false;
        if (self.phase != .moving_anno or self.resize_anno != .none or self.annotations.base != null or self.pin_edit or
            self.rotation.radians != 0 or self.typing_text or idx + 1 != self.annotations.items.items.len) return false;
        const a = &self.annotations.items.items[idx];
        switch (a.tool) {
            .line, .arrow, .pen, .rect, .ellipse, .star => {},
            .text => if (a.line_height == 0) return false,
            else => return false,
        }
        if (self.drag_image) |drag| {
            if (self.damage != null) {
                const r = desktop.move(drag.frame, a.start.x - drag.start.x, a.start.y - drag.start.y);
                layers.place(layer, r, true);
                self.dirty_canvas = false;
                return true;
            }
        }
        const r = a.bounds(scale).inflate(@intFromFloat(@ceil(8 * scale)));
        if (r.is_empty() or @as(i64, r.width()) * r.height() > 16 * 1024 * 1024) return false;
        const count: usize = @intCast(r.width() * r.height());
        const old = self.prepare_surface(&self.drag_buf, count) orelse return false;
        defer self.allocator.free(old);
        @memset(self.drag_buf[0..count], 0);
        var surface = draw.Surface{ .pixels = self.drag_buf.ptr, .stride = r.width(), .origin_x = r.left, .origin_y = r.top, .clip = r, .viewport = r };
        a.render(&surface, null, scale, self.platform);
        a.render_pick_handles(&surface, scale);
        layers.image(layer, self.drag_buf.ptr, r.width(), r.height());
        layers.place(layer, r, true);
        self.drag_image = .{ .frame = r, .start = a.start };
        self.damage = null;
        return true;
    }

    // The dim overlay and the border both cover the ring outside the crop.
    // Top and bottom own the corners. Sides only span the selection height.
    fn edges(outer: Rect, inner: Rect) [4]Rect {
        return .{
            .{ .left = outer.left, .top = outer.top, .right = outer.right, .bottom = inner.top },
            .{ .left = outer.left, .top = inner.bottom, .right = outer.right, .bottom = outer.bottom },
            .{ .left = outer.left, .top = inner.top, .right = inner.left, .bottom = inner.bottom },
            .{ .left = inner.right, .top = inner.top, .right = outer.right, .bottom = inner.bottom },
        };
    }

    // Update dirty layers while retaining unchanged surfaces between frames.
    pub fn flush_layers(self: *OverlaySession) void {
        if (self.phase == .idle) return;
        if (self.drag_image != null and self.phase != .moving_anno) self.dirty_canvas = true;
        const old_selection = self.selection;
        const old_radius = self.round_radius;
        const snap_shape = self.phase == .choosing or self.phase == .editing;
        self.refresh_window_shape(snap_shape);
        if (!self.selection.equals(old_selection) or self.round_radius != old_radius) {
            self.dirty_layers = true;
            self.dirty_badge = true;
        }
        if (!self.dirty_layers and !self.dirty_canvas and !self.dirty_toolbar and !self.hover_main and !self.hover_prop and !self.dirty_popup and !self.dirty_tooltip and !self.dirty_magnifier and !self.dirty_badge) {
            return;
        }

        if (self.platform.ime_set_caret) |ime| {
            if (self.text_caret(self.active_display)) |caret| {
                if (!self.ime_active or self.dirty_canvas) {
                    self.ime_active = true;
                    if (self.view) |view| {
                        const i = view.at(.{ .x = caret.left, .y = caret.top }) orelse view.controls;
                        const b = view.screen(i);
                        ime(self.platform.context, i, desktop.move(caret, -b.left, -b.top));
                    } else ime(self.platform.context, self.active_display, caret);
                }
            } else if (self.ime_active) {
                self.ime_active = false;
                ime(self.platform.context, self.active_display, .{});
            }
        }
        const disp_idx = self.active_display;
        const disp = &self.displays.displays[@intCast(disp_idx)];
        const full = Rect{ .left = 0, .top = 0, .right = disp.pixel_width, .bottom = disp.pixel_height };
        const s = disp.scale_factor;
        const rotated = self.rotation.radians != 0;
        const sel = self.rotation.bounds(self.selection, full);
        const has_sel = !sel.is_empty();

        // Moving the crop invalidates snapshots, but ordinary marks stay in
        // display coordinates. Only the four dim layers need to follow it.
        const crop_changed = !sel.equals(self.canvas_area);
        // Never submit text from a superseded selection, or paint a delayed
        // reply over a new annotation such as a privacy mask.
        if (features.ocr) {
            if (self.trans_request) |req| {
                if (crop_changed or self.rotation.radians != req.rotation.radians or self.dirty_canvas or self.cut != null)
                    self.cancel_translation();
            }
        }
        if (self.translate.hasLines() and
            (crop_changed or self.rotation.radians != self.translate.rotation.radians or !self.translate.area.equals(self.selection) or
                self.live_anno != null or self.phase != .editing or self.is_editing_text() or self.number_editor != null or
                self.annotations.undo_ops.items.len != self.translate.undo_count or
                self.annotations.redo_ops.items.len != self.translate.redo_count))
            self.remove_translation();
        if (crop_changed) {
            if (self.canvas_tracks_selection or self.pin_edit or !has_sel or self.canvas_area.is_empty()) self.dirty_canvas = true;
            if (usable_region(sel) != usable_region(self.canvas_area)) self.dirty_toolbar = true;
            if (!self.dirty_canvas) self.canvas_area = sel;
        }
        const updated = self.dirty_canvas or crop_changed;
        if (updated or self.dirty_badge) self.revision +%= 1;
        defer self.damage = null;
        if (self.platform.layer_get == null or self.platform.layer_set_box == null) {
            self.canvas_area = sel;
            return self.finish_frame(updated);
        }
        const layers = Layers{
            .ctx = if (self.view) |view| view else self.platform.context,
            .display = disp_idx,
            .resolve = if (self.view != null) &desktop.View.layer else self.platform.layer_get.?,
            .set = if (self.view != null) &desktop.View.box else self.platform.layer_set_box.?,
            .upload = if (self.view != null and self.platform.layer_upload_dirty != null) &desktop.View.upload else self.platform.layer_upload_dirty,
        };
        const pal = ui_style.UiPalette.from_theme(self.cfg.is_dark());
        // Pointer motion alone does not change the property bar.
        const layout = self.dirty_layers or self.dirty_toolbar;
        const pstate = if (layout or self.hover_prop or self.dirty_popup or self.dirty_tooltip) self.current_prop_state() else null;

        // 1. Update 4 zero-upload dim rectangles, 4 frame borders, toolbar, propbar, and 8 handles.
        if (layout) {
            // The pin background still has the original extent. Once a cut
            // supplies the canvas, hide it until the first cut is undone.
            if (self.pin_edit) layers.show(.background, full, self.annotations.base == null);
            const framed = has_sel and !rotated;
            const dims = if (framed and !self.pin_edit) edges(full, sel) else [4]Rect{ full, .{}, .{}, .{} };
            for (dim_kinds, dims) |kind, r| {
                const show = !r.is_empty() and !self.pin_edit and (framed or self.intent != .picker);
                layers.show(kind, r, show);
            }

            const bw: i32 = @max(@as(i32, @intFromFloat(@round(1.5 * s))), 1);
            var painted_round = false;
            if (framed and self.round_radius > 0 and layers.upload != null) {
                const rw = sel.width();
                const rh = sel.height();
                const needed: usize = @intCast(rw * rh);
                if (self.prepare_scratch(&self.round_buf, needed)) {
                    shape.paint_round_frame(self.round_buf[0..needed], rw, rh, self.round_radius, bw, pal.frame_blue, 0x70);
                    const top = layers.get(.frame_top);
                    layers.image(top, self.round_buf.ptr, rw, rh);
                    layers.place(top, sel, true);
                    layers.show(.frame_bottom, .{}, false);
                    layers.show(.frame_left, .{}, false);
                    layers.show(.frame_right, .{}, false);
                    self.round_active = true;
                    painted_round = true;
                }
            }
            if (!painted_round) {
                if (self.round_active) {
                    if (self.platform.layer_set_solid) |solid| {
                        const frame_bgra = 0xFF000000 | pal.frame_blue;
                        for (frame_kinds) |kind| solid(self.platform.context, layers.get(kind), frame_bgra);
                    }
                    self.round_active = false;
                }
                for (frame_kinds, edges(sel.inflate(bw), sel)) |kind, r| {
                    layers.show(kind, r, framed);
                }
            }

            // Sampling must also expose the pixels underneath both bars.
            const show_tb = !self.sampling_color and (self.phase == .editing or self.phase == .rotating or self.phase == .drawing_anno or self.phase == .moving_anno or self.phase == .grabbing_endpoint);
            const has_props = self.active_tool != .none or self.picked_anno != null;
            // Grabbing the crop can deselect a mark while the bar is hidden.
            // Never paint the new tool into the previous tool's layout.
            if (self.phase == .choosing or self.phase == .dragging_select) {
                self.tb_layout = .{};
            } else if (show_tb or self.dirty_toolbar) {
                self.tb_layout = toolbar.ToolbarLayout.compute(sel, self.control_bounds(), s, has_props, pstate.?, self.bar_position);
            }

            layers.show(.toolbar, self.tb_layout.bar_rect, show_tb);
            layers.show(.propbar, self.tb_layout.prop_rect, show_tb and has_props and !self.tb_layout.prop_rect.is_empty());

            // All eight handles share one tiny tile. Moving or resizing the
            // selection only changes their layer positions.
            const edge = @max(3, @as(i32, @intFromFloat(@round(7 * s))) | 1);
            const tilt = self.rotation.c != 0 and self.rotation.s != 0;
            const angle = if (tilt) self.rotation.radians else 0;
            const side = if (tilt) @as(i32, @intFromFloat(@ceil(1.414214 * @as(f32, @floatFromInt(edge))))) | 1 else edge;
            const half = @divTrunc(side, 2);
            const redraw = show_tb and (self.handle_size != edge or self.handle_display != disp_idx or self.handle_angle != angle);
            if (redraw) {
                const len: usize = @intCast(side * side);
                const src_len: usize = @intCast(edge * edge);
                const needed = if (tilt) len + src_len else len;
                if (!self.prepare_scratch(&self.handles_buf, needed)) return;
                const src = if (tilt) self.handles_buf[len..][0..src_len] else self.handles_buf[0..src_len];
                const frame = Rect{ .right = edge, .bottom = edge };
                @memset(src, 0xff000000 | pal.frame_blue);
                draw.draw_frame(&.{ .pixels = src.ptr, .stride = edge, .clip = frame }, frame, 1, 0xffffff, 255);
                if (tilt) rotation_ui.rotate_label(self.rotation, src, edge, edge, self.handles_buf[0..len], side, side);
                self.handle_size = edge;
                self.handle_display = disp_idx;
                self.handle_angle = angle;
            }
            for (annotation.box_handles(self.selection), 0..) |coord, i| {
                var handle = coord;
                if (self.round_radius > 0 and self.rotation.radians == 0) {
                    const corner_x = handle.x == self.selection.left or handle.x == self.selection.right;
                    const corner_y = handle.y == self.selection.top or handle.y == self.selection.bottom;
                    if (corner_x and corner_y) {
                        const inset = @max(1, self.round_radius - @as(i32, @intFromFloat(@round(@as(f32, @floatFromInt(self.round_radius)) * 0.70710677))));
                        if (handle.x == self.selection.left) handle.x += inset else handle.x -= inset;
                        if (handle.y == self.selection.top) handle.y += inset else handle.y -= inset;
                    }
                }
                const pt = self.rotation.map(self.selection, handle, false);
                const h = layers.get(@fromBackingInt(@intCast(@backingInt(types.LayerKind.handles) + i)));
                if (redraw) {
                    layers.image(h, self.handles_buf.ptr, side, side);
                }
                layers.place(h, .{ .left = pt.x - half, .top = pt.y - half, .right = pt.x - half + side, .bottom = pt.y - half + side }, show_tb and has_sel and !self.pin_edit and self.annotations.base == null);
            }
        }

        // The drag bitmap is retained by the compositor. The list used
        // for output and undo always contains the complete current drawing.
        var still = self.annotations;
        if (self.dirty_canvas and disp.retained_layers and layers.upload != null and (self.phase == .moving_anno or self.drag_image != null)) {
            const layer = layers.get(.drag);
            if (self.moving_image(s, &layers, layer)) {
                still.items.items.len -= 1;
            } else if (self.drag_image != null) {
                self.drag_image = null;
                self.damage = null;
                layers.place(layer, .{}, false);
            }
        }
        // 2. Empty selections never allocate an annotation backing store.
        const live_ptr: ?*const annotation.Annotation = if (self.live_anno) |*l| l else null;
        const limit = if (self.pin_edit or self.annotations.base != null) sel else full;
        var area = Rect{};
        if (self.dirty_canvas and has_sel) {
            const preview = still.preview_bounds(live_ptr, sel, limit, s);
            area = if (self.annotations.base != null) sel else preview.bounds;
            if (self.cut) |cut| area = area.unite(cut.band);
            self.canvas_tracks_selection = preview.tracks_selection;
        }
        // Translation covers part of the picture even without annotations, and
        // removing it must repaint the place it used to occupy.
        if (self.dirty_canvas and has_sel) {
            if (self.translate.hasLines()) area = area.unite(self.translate.bounds().intersect(limit));
            if (features.ocr and !self.trans_stale.is_empty()) {
                area = area.unite(self.trans_stale.intersect(limit));
                self.trans_stale = .{};
            }
        }
        // Reuse the canvas while an object shrinks or grows. Repacking a
        // large stroke at every grid boundary introduces periodic stalls.
        if (self.damage != null and sel.equals(self.canvas_area) and !area.is_empty()) {
            if (self.canvas_bounds.intersect(area).equals(area)) {
                area = self.canvas_bounds;
            } else {
                area = area.unite(self.canvas_bounds).inflate(64).intersect(limit);
            }
        }
        if (self.dirty_canvas and area.is_empty()) {
            layers.show(.canvas, .{}, false);
            self.canvas_area = sel;
            self.canvas_bounds = .{};
            self.dirty_canvas = false;
        }
        if (self.dirty_canvas and has_sel) {
            if (layers.upload) |fn_up| {
                const cw = area.width();
                const ch = area.height();
                const needed: usize = @intCast(cw * ch);
                if (self.canvas_buf.len < needed) {
                    self.canvas_buf = self.allocator.realloc(self.canvas_buf, needed) catch return;
                }
                if (self.canvas_buf.len >= needed) {
                    var surf = draw.Surface{
                        .pixels = self.canvas_buf.ptr,
                        .stride = cw,
                        .origin_x = area.left,
                        .origin_y = area.top,
                        .clip = area,
                        .viewport = area,
                    };
                    var bg_surf_val: draw.Surface = undefined;
                    var bg_ptr: ?*const draw.Surface = null;
                    const source = if (still.base == null and (disp.pixels_bgra != null or self.translate.hasLines() or still.needs_background(live_ptr)))
                        self.ensure_cpu_pixels()
                    else
                        null;
                    if (still.base) |base| {
                        bg_surf_val = .{
                            .pixels = if (base.scaled.len > 0) base.scaled.ptr else base.pixels.ptr,
                            .stride = sel.width(),
                            .clip = sel,
                            .origin_x = sel.left,
                            .origin_y = sel.top,
                        };
                        bg_ptr = &bg_surf_val;
                        surf.viewport = sel;
                    } else if (source) |cpu_d| {
                        bg_surf_val = .{
                            .pixels = @constCast(cpu_d.pixels_bgra.?),
                            .stride = cpu_d.stride_pixels,
                            .clip = full,
                        };
                        bg_ptr = &bg_surf_val;
                        surf.background = bg_ptr;
                    }
                    const layer = layers.get(.canvas);
                    const reuse = area.equals(self.canvas_bounds) and sel.equals(self.canvas_area);
                    const repaint = if (reuse) self.damage orelse Damage{ .outer = area } else Damage{ .outer = area };
                    var patches: Damage.Patches = undefined;
                    const changed = repaint.patches(area, sel, &still, &patches);
                    for (changed) |clip| {
                        if (clip.is_empty()) continue;
                        surf.clip = clip;
                        if (still.base != null) {
                            const width: usize = @intCast(clip.width());
                            var y = clip.top;
                            while (y < clip.bottom) : (y += 1) {
                                @memcpy(surf.pixel_ptr(clip.left, y)[0..width], bg_ptr.?.pixel_ptr(clip.left, y)[0..width]);
                            }
                        }
                        still.render_all(live_ptr, &surf, bg_ptr, s, self.platform, sel);
                        self.translate.render(&surf, bg_ptr, self.platform);
                        if (self.cut) |cut| {
                            if (!cut.band.is_empty()) {
                                draw.fill_rect_alpha(&surf, cut.band, 0xe83445, 92);
                                draw.draw_frame(&surf, cut.band, 1, 0xe83445, 255);
                            }
                        }
                        if (self.picked_anno) |p_idx| {
                            if (p_idx < still.items.items.len) {
                                const picked = &still.items.items[p_idx];
                                if (self.number_editor != null) {
                                    const frame = picked.number_box(s).inflate(@intFromFloat(@ceil(3 * s)));
                                    draw.draw_frame(&surf, frame, @max(1, @as(i32, @intFromFloat(@round(2 * s)))), ui_style.selection_rgb, 255);
                                } else picked.render_pick_handles(&surf, s);
                                // Editing feedback belongs only on the preview canvas.
                                if (self.is_editing_text()) {
                                    const caret = self.caret_rect(p_idx);
                                    if (self.text_cursor.anchor != self.text_cursor.offset) {
                                        var at = @min(self.text_cursor.anchor, self.text_cursor.offset);
                                        const last = @max(self.text_cursor.anchor, self.text_cursor.offset);
                                        const height = picked.row_height(s);
                                        var top = picked.line_y(s, at);
                                        while (at < last) : (top += height) {
                                            const end = @min(last, picked.line_end(at));
                                            const mark: i32 = if (end < last) @max(2, @divTrunc(height, 4)) else 0;
                                            draw.fill_rect_alpha(&surf, .{
                                                .left = picked.text_x(self.platform, s, at),
                                                .right = picked.text_x(self.platform, s, end) + mark,
                                                .top = top,
                                                .bottom = top + height,
                                            }, ui_style.selection_rgb, 96);
                                            at = end + 1;
                                        }
                                    } else if (self.platform.ime_set_caret != null) {
                                        // AppKit draws its own caret with the composition layer.
                                        draw.fill_rect(&surf, caret, ui_style.selection_rgb);
                                    }
                                }
                            }
                        }
                    }
                    // Finish the entire surface before a retained tile is
                    // copied. Several narrow patches can share one tile.
                    for (changed) |clip| {
                        if (clip.is_empty()) continue;
                        if (self.view) |v| {
                            v.patch(.canvas, area, clip, self.canvas_buf.ptr);
                        } else fn_up(layers.ctx, layer, desktop.move(clip, -area.left, -area.top), self.canvas_buf.ptr, cw, ch, cw);
                    }
                    self.canvas_bounds = area;
                    self.canvas_area = sel;
                    layers.place(layer, area, true);
                }
            }
        }

        // 3. Upload toolbar & property bar only when UI state changes.
        if ((self.dirty_toolbar or self.hover_main or self.hover_prop) and self.phase != .choosing) {
            if (layers.upload != null) {
                const bw = self.tb_layout.bar_rect.width();
                const bh = self.tb_layout.bar_rect.height();
                if ((self.dirty_toolbar or self.hover_main) and bw > 0 and bh > 0) {
                    const needed: usize = @intCast(bw * bh);
                    if (self.prepare_surface(&self.toolbar_buf, needed)) |old| {
                        defer self.allocator.free(old);
                        toolbar.render_toolbar(
                            self.toolbar_buf,
                            &self.tb_layout,
                            self.active_tool,
                            self.hover.button(),
                            if (self.bar_grab != null) self.hover.button() else .none,
                            self.actions(),
                            pal,
                        );
                        layers.image(layers.get(.toolbar), self.toolbar_buf.ptr, bw, bh);
                    }
                }

                const pw = self.tb_layout.prop_rect.width();
                const ph = self.tb_layout.prop_rect.height();
                if ((self.dirty_toolbar or self.hover_prop) and pw > 0 and ph > 0) {
                    const needed: usize = @intCast(pw * ph);
                    if (self.prepare_surface(&self.propbar_buf, needed)) |old| {
                        defer self.allocator.free(old);
                        toolbar.render_propbar(self.propbar_buf, &self.tb_layout, pstate.?, self.cfg, pal, self.platform, self.hover.rect);
                        layers.image(layers.get(.propbar), self.propbar_buf.ptr, pw, ph);
                    }
                }
            }
        }

        // 4. Retain the menu while its description appears on a separate layer.
        // The host copies each upload, so both use one scratch buffer.
        if (self.dirty_popup) {
            const layer = layers.get(.popup);
            const r = if (self.size_editor) |editor| editor.rect else self.popup.rect;
            if (!r.is_empty()) {
                const needed: usize = @intCast(r.width() * r.height());
                if (!self.prepare_scratch(&self.tooltip_buf, needed)) return;
                if (self.size_editor) |editor| editor.render(self.tooltip_buf, pal, s, self.platform) else toolbar.render_popup(self.tooltip_buf, self.popup, pstate.?, pal, self.platform, self.cfg);
                layers.image(layer, self.tooltip_buf.ptr, r.width(), r.height());
            }
            layers.place(layer, r, !r.is_empty());
        }
        if (self.dirty_tooltip) {
            const layer = layers.get(.tooltip);
            var r = Rect{};
            if (self.tooltip_visible and self.phase == .editing) {
                var buf: [96]u8 = undefined;
                const label = self.hover.label(self.cfg, pstate.?, &buf);
                const font = types.Font{ .pixel_size = 12.0 * s };
                const sz = if (self.platform.text_measure) |measure| measure(self.platform.context, &font, label.ptr, label.len) else types.Size{};
                const w = sz.width + @as(i32, @intFromFloat(@round(14.0 * s)));
                const h = sz.height + @as(i32, @intFromFloat(@round(8.0 * s)));
                if (sz.width > 0 and sz.height > 0) r = self.tb_layout.tooltip_rect(self.hover.rect, self.popup.rect, self.control_bounds(), w, h, @intFromFloat(@round(6.0 * s)));
                if (!r.is_empty()) {
                    const needed: usize = @intCast(w * h);
                    if (!self.prepare_scratch(&self.tooltip_buf, needed)) return;
                    toolbar.render_tooltip(self.tooltip_buf, w, h, label, &font, sz, pal, self.platform);
                    layers.image(layer, self.tooltip_buf.ptr, w, h);
                }
            }
            layers.place(layer, r, !r.is_empty());
        }

        // 5. Magnifier.
        const show_mag = self.size_editor == null and (self.phase == .choosing or self.phase == .dragging_select or
            self.phase == .resizing_select or self.sampling_color);
        const mag_layer = layers.get(.magnifier);
        if (show_mag and self.dirty_magnifier) {
            const bounds = if (self.view) |v| v.screen(v.at(self.cursor) orelse v.controls) else full;
            const preview = magnifier.place(self.cursor, bounds, s, self.intent == .picker, self.sampling_color);
            const mw = preview.width();
            const mh = preview.height();
            if (layers.upload != null) {
                var point: Point = undefined;
                if (self.picker_source(&point)) |cpu_d| {
                    const needed: usize = @intCast(mw * mh);
                    if (self.prepare_surface(&self.magnifier_buf, needed)) |old| {
                        defer self.allocator.free(old);
                        magnifier.render_magnifier(
                            self.magnifier_buf,
                            mw,
                            mh,
                            &cpu_d,
                            point,
                            self.display_cursor(),
                            s,
                            self.show_hex,
                            if (self.intent == .picker) .{ .copied = self.picker.feedback(self.platform), .lang = @intCast(@backingInt(self.cfg.active_language())) } else null,
                            self.platform,
                        );
                        if (self.view) |v| {
                            v.patch(.magnifier, preview, preview, self.magnifier_buf.ptr);
                        } else layers.image(mag_layer, self.magnifier_buf.ptr, mw, mh);
                    }
                }
            }
            self.magnifier_rect = preview;
            layers.place(mag_layer, self.magnifier_rect, true);
        } else if (!show_mag) {
            self.magnifier_rect = .{};
            layers.place(mag_layer, .{}, false);
        }

        // Small retained layers follow the selection's local axes.
        const badge_layer = layers.get(.size_badge);
        const arrow_layer = layers.get(.direction);
        if (has_sel) {
            const range = self.source_range();
            if (range != self.badge_range or s != self.badge_scale) {
                self.badge_range = range;
                self.badge_scale = s;
                self.last_badge_w = -1;
                self.dirty_badge = true;
            }
        }
        if (self.size_editor != null) {
            // The inline fields already show the size. Avoid a sliver of
            // the badge behind the editor near the top of the display.
            layers.place(badge_layer, .{}, false);
            layers.place(arrow_layer, .{}, false);
        } else if (has_sel and (rotated or self.phase == .rotating)) {
            if (layers.upload != null) self.tilt_badge(full, s, badge_layer, arrow_layer, &layers);
        } else if (has_sel) {
            if (self.last_arrow_size != 0) {
                layers.place(arrow_layer, .{}, false);
                self.last_arrow_size = 0;
                self.last_badge_angle = null;
                self.last_badge_w = -1;
                self.dirty_badge = true;
            }
            const size = self.badge_size();
            const changed = size.width != self.last_badge_w or size.height != self.last_badge_h;
            if (changed) self.badge_width = toolbar.badge_width(self.platform, size.width, size.height, self.badge_range.label(), null, s);
            const bw = self.badge_width;
            const bh: i32 = @intFromFloat(@round(22.0 * s));
            const gap: i32 = @intFromFloat(@round(4.0 * s));
            var bx = @max(gap, @min(sel.left, full.right - bw - gap));
            var by = if (sel.top - bh - gap >= 0) sel.top - bh - gap else sel.top + gap;

            // If toolbar or propbar flipped above selection and collides with badge, move badge clear of them.
            const badge_cand = Rect{ .left = bx, .top = by, .right = bx + bw, .bottom = by + bh };
            const hits_bar = !self.tb_layout.bar_rect.is_empty() and !badge_cand.intersect(self.tb_layout.bar_rect).is_empty();
            const hits_prop = !self.tb_layout.prop_rect.is_empty() and !badge_cand.intersect(self.tb_layout.prop_rect).is_empty();
            // A late snap can change the badge without a new pointer event.
            const mag = self.magnifier_rect;
            if (show_mag and !badge_cand.intersect(mag).is_empty()) {
                if (mag.right + gap + bw <= full.right) {
                    bx = mag.right + gap;
                } else if (mag.left >= bw + gap) {
                    bx = mag.left - bw - gap;
                } else if (mag.top >= bh + gap) {
                    by = mag.top - bh - gap;
                } else if (mag.bottom + gap + bh <= full.bottom) {
                    by = mag.bottom + gap;
                }
            } else if (hits_bar or hits_prop) {
                var top_bar = self.tb_layout.bar_rect.top;
                if (!self.tb_layout.prop_rect.is_empty()) {
                    top_bar = @min(top_bar, self.tb_layout.prop_rect.top);
                }
                if (top_bar - bh - gap >= 0) {
                    by = top_bar - bh - gap;
                } else if (sel.left - bw - gap >= 0) {
                    bx = sel.left - bw - gap;
                    by = @max(gap, @min(sel.top, full.bottom - bh - gap));
                }
            }

            if (changed) {
                if (layers.upload != null) {
                    const needed: usize = @intCast(bw * bh);
                    if (self.prepare_scratch(&self.badge_buf, needed)) {
                        toolbar.render_size_badge(self.badge_buf, bw, bh, size.width, size.height, self.badge_range.label(), null, s, self.platform);
                        layers.image(badge_layer, self.badge_buf.ptr, bw, bh);
                        self.last_badge_w = size.width;
                        self.last_badge_h = size.height;
                    }
                }
            }
            self.badge_rect = .{ .left = bx, .top = by, .right = bx + bw, .bottom = by + bh };
            layers.place(badge_layer, self.badge_rect, true);
        } else {
            self.badge_rect = .{};
            layers.place(badge_layer, .{}, false);
            layers.place(arrow_layer, .{}, false);
            self.last_arrow_size = 0;
        }

        if (self.platform.layer_commit) |commit_fn| commit_fn(self.platform.context);
        self.finish_frame(updated);
    }

    fn finish_frame(self: *OverlaySession, updated: bool) void {
        if (updated and self.phase == .editing) self.emit(.edit, @intCast(self.annotations.items.items.len));
        self.dirty_layers = false;
        self.dirty_canvas = false;
        self.dirty_toolbar = false;
        self.hover_main = false;
        self.hover_prop = false;
        self.dirty_popup = false;
        self.dirty_tooltip = false;
        self.dirty_magnifier = false;
        self.dirty_badge = false;
        if (features.ocr and self.ocr.open) self.follow_ocr();
    }

    // Snapshot annotation before a drag/endpoint edit so the whole drag is 1 undo op.
    fn capture_edit_snapshot(self: *OverlaySession, idx: usize) bool {
        self.clear_edit_snapshot();
        if (idx >= self.annotations.items.items.len) return false;
        self.edit_snapshot = self.annotations.items.items[idx].clone(self.allocator) catch return false;
        return true;
    }

    // Commit saved drag snapshot into undo history.
    fn commit_edit_snapshot(self: *OverlaySession) void {
        if (self.edit_snapshot) |snap| {
            self.edit_snapshot = null;
            if (self.picked_anno) |idx| {
                self.annotations.record_edit(self.allocator, idx, snap) catch {
                    // The list restored the original annotation. Repaint over the drag preview.
                    self.dirty_canvas = true;
                };
            } else {
                var owned = snap;
                owned.deinit(self.allocator);
            }
        }
    }

    fn clear_edit_snapshot(self: *OverlaySession) void {
        if (self.edit_snapshot) |*s| {
            s.deinit(self.allocator);
            self.edit_snapshot = null;
        }
    }

    fn clear_live_anno(self: *OverlaySession) void {
        if (self.live_anno) |*anno| {
            anno.deinit(self.allocator);
            self.live_anno = null;
        }
    }
};

fn snap_trampoline(display_index: i32, rects: [*]const Rect, rect_count: i32, user_data: ?*anyopaque) callconv(.c) void {
    const ptr = user_data orelse return;
    const session: *OverlaySession = @ptrCast(@alignCast(ptr));
    session.on_snap_result(display_index, rects, rect_count);
}
