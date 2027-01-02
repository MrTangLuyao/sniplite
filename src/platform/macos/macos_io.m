/*
 * macos_io.m
 *
 * Clipboard, ImageIO codec, interactive Pin panels, OCR results,
 * and the unified AppKit Preferences window (including Permissions).
 */

#import "macos_platform.h"
#import <Carbon/Carbon.h>
#import <CoreMedia/CoreMedia.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <ImageIO/ImageIO.h>
#import <ApplicationServices/ApplicationServices.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <assert.h>
#include <fcntl.h>
#include <errno.h>
#include <mach/mach_time.h>
#include <stdio.h>
#include <unistd.h>

void macos_refresh_appearance(void);
void macos_apply_preferences(void);
#include <stdlib.h>
#include <string.h>
#include "../recall.h"
#include "../notice.h"

@class SnipPinPanel;
static NSPoint notice_anchor(void);
static SnipPinPanel *editingPin;
static CGImageRef finish_bitmap(CGContextRef dc, CGImageRef source);
static NSColor *notice_gray(int value);
static void notice_at(NSPoint at, NSString *message, NSString *detail, notice_style style);

/* Only report a text copy requested by the OCR callback. */
static unsigned text_copies, copy_attempts;

static bool copy_string(NSPasteboard *pb, NSString *text) {
    if (!text.length) return false;
    [pb clearContents];
    return [pb setString:text forType:NSPasteboardTypeString];
}

static bool copy_text(NSPasteboard *pb, const char *text_utf8, size_t len) {
    if (text_utf8 == NULL || len == 0) return false;
    copy_attempts++;
    NSString *str = [[NSString alloc] initWithBytes:text_utf8 length:len encoding:NSUTF8StringEncoding];
    if (!copy_string(pb, str)) return false;
    text_copies++;
    if (snip_core_picker_mode() == 1) macos_picker_copied();
    return true;
}

bool macos_clipboard_write_text(void *ctx, const char *text_utf8, size_t len) {
    (void)ctx;
    return copy_text(NSPasteboard.generalPasteboard, text_utf8, len);
}

/* Capture the source application's name before the overlay takes focus. */
static NSString *g_app_prefix;
void macos_remember_app(void) {
    g_app_prefix = @"";
    snip_settings_t prefs = snip_core_settings();
    if (!prefs.app_prefix) return;
    NSRunningApplication *app = NSWorkspace.sharedWorkspace.frontmostApplication;
    NSString *name = app.localizedName;
    if (prefs.app_title && macos_has_accessibility_permission() && app) {
        AXUIElementRef target = AXUIElementCreateApplication(app.processIdentifier);
        CFTypeRef window = NULL, title = NULL;
        if (target) AXUIElementSetMessagingTimeout(target, 0.1f);
        if (target && AXUIElementCopyAttributeValue(target, kAXFocusedWindowAttribute, &window) == kAXErrorSuccess) {
            AXUIElementSetMessagingTimeout((AXUIElementRef)window, 0.1f);
            if (AXUIElementCopyAttributeValue((AXUIElementRef)window, kAXTitleAttribute, &title) == kAXErrorSuccess) {
                if (CFGetTypeID(title) == CFStringGetTypeID()) name = (__bridge NSString *)title;
                CFRelease(title);
            }
            CFRelease(window);
        }
        if (target) CFRelease(target);
    }
    if (name.length) {
        NSCharacterSet *invalid = [NSCharacterSet characterSetWithCharactersInString:@"/:\n\r"];
        NSString *safe = [[name componentsSeparatedByCharactersInSet:invalid] componentsJoinedByString:@"_"];
        if ([safe lengthOfBytesUsingEncoding:NSUTF8StringEncoding] <= 192) g_app_prefix = [safe stringByAppendingString:@"_"];
    }
}

NSString *macos_capture_stem(void) {
    NSDateComponents *c = [[NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian]
        components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay | NSCalendarUnitHour |
                   NSCalendarUnitMinute | NSCalendarUnitSecond fromDate:NSDate.date];
    uint16_t date[] = { (uint16_t)c.year, (uint16_t)c.month, (uint16_t)c.day,
                        (uint16_t)c.hour, (uint16_t)c.minute, (uint16_t)c.second };
    char stem[64];
    if (!snip_core_file_stem(date, stem, sizeof(stem))) return @"sniplite";
    return [NSString stringWithFormat:@"%@%s", g_app_prefix ?: @"", stem];
}

/* Reserve a name for an automatic save, or publish an already encoded
 * command-line image. In both cases collisions advance the same suffix. */
NSURL *macos_auto_image(NSString *dir, NSString *ext, const char *staged) {
    if (!dir) dir = [NSString stringWithUTF8String:snip_core_output_dir(false)];
    NSString *stem = macos_capture_stem();
    char suffix[5];
    for (unsigned i = 0; dir.length && snip_core_file_suffix(i, suffix); ++i) {
        NSString *name = i ? [stem stringByAppendingFormat:@"%s", suffix] : stem;
        NSString *path = [dir stringByAppendingPathComponent:[name stringByAppendingPathExtension:ext]];
        int result = staged ? renamex_np(staged, path.fileSystemRepresentation, RENAME_EXCL) :
                              open(path.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL, 0600);
        if (result >= 0) {
            if (!staged) close(result);
            return [NSURL fileURLWithPath:path];
        }
        if (errno != EEXIST) break;
    }
    return nil;
}

static void export_message(NSString *message, bool info) {
    notice_at(notice_anchor(), message, nil, info ? (notice_style){false, 3000} : notice_save(false));
}

/* Save BGRA image to disk using Apple ImageIO (PNG/JPEG/BMP). */
bool macos_image_save_file(void *ctx,
                           const char *path_utf8,
                           snip_image_format_t format,
                           const uint32_t *px,
                           int32_t w,
                           int32_t h,
                           int32_t stride) {
    if (path_utf8 == NULL) return false;
    if (editingPin && snip_core_settings().hdr_output) format = SNIP_FORMAT_PNG;
    NSURL *url = nil;
    if (*path_utf8) {
        url = [NSURL fileURLWithPath:[NSString stringWithUTF8String:path_utf8]];
    } else {
        NSString *ext = format == SNIP_FORMAT_JPEG ? @"jpg" : (format == SNIP_FORMAT_BMP ? @"bmp" : @"png");
        url = macos_auto_image(nil, ext, NULL);
    }
    CGImageRef image = editingPin ? macos_selection_image(ctx, w, h) : NULL;
    bool ok = image ? macos_save_cgimage(image, url, format) : macos_save_bgra(px, w, h, stride, url, format);
    if (image) CGImageRelease(image);
    if (!ok) {
        if (!*path_utf8 && url) [NSFileManager.defaultManager removeItemAtURL:url error:nil];
        export_message(macos_label("Cannot save the image. Check the destination folder."), false);
    } else if (!*path_utf8 && snip_core_notices_enabled()) macos_command_notice(url.path, nil);
    return ok;
}

/* HDR has no format choice. For SDR, honor an explicit extension in the panel. */
static NSURL *choose_image_url(const char *default_name_utf8, snip_image_format_t *format) {
    NSSavePanel *panel = [NSSavePanel savePanel];
    bool jpeg = format && snip_core_settings().save_jpeg;
    panel.allowedContentTypes = !format ? @[ UTTypePNG ] :
        jpeg ? @[ UTTypeJPEG, UTTypePNG, UTTypeBMP ] : @[ UTTypePNG, UTTypeJPEG, UTTypeBMP ];
    const char *dir = snip_core_last_dir();
    if (*dir != '/' || ![NSFileManager.defaultManager fileExistsAtPath:[NSString stringWithUTF8String:dir]])
        dir = snip_core_output_dir(false);
    if (*dir) panel.directoryURL = [NSURL fileURLWithPath:[NSString stringWithUTF8String:dir]];
    NSString *stem = default_name_utf8 && *default_name_utf8 ?
        [NSString stringWithUTF8String:default_name_utf8] : macos_capture_stem();
    panel.nameFieldStringValue = [stem stringByAppendingPathExtension:jpeg ? @"jpg" : @"png"];
    if (macos_run_dialog(panel) != NSModalResponseOK) return nil;
    NSString *ext = panel.URL.pathExtension.lowercaseString;
    if (!format) return [ext isEqualToString:@"png"] ? panel.URL : nil;
    if ([ext isEqualToString:@"jpg"] || [ext isEqualToString:@"jpeg"]) *format = SNIP_FORMAT_JPEG;
    else if ([ext isEqualToString:@"bmp"]) *format = SNIP_FORMAT_BMP;
    else if ([ext isEqualToString:@"png"]) *format = SNIP_FORMAT_PNG;
    else return nil;
    return panel.URL;
}

/* Show native NSSavePanel and write the captured image to the chosen URL. */
bool macos_image_save_dialog(void *ctx,
                             const char *default_name_utf8,
                             const uint32_t *px,
                             int32_t w,
                             int32_t h,
                             int32_t stride) {
    snip_image_format_t fmt = SNIP_FORMAT_PNG;
    NSURL *url = choose_image_url(default_name_utf8, editingPin && snip_core_settings().hdr_output ? NULL : &fmt);
    if (!url) return false;
    if (!macos_image_save_file(ctx, url.path.UTF8String, fmt, px, w, h, stride)) return false;
    macos_cli_saved(url.path);
    snip_core_set_last_dir(url.URLByDeletingLastPathComponent.path.UTF8String);
    return true;
}

/* Keep the original PNG metadata and provide a conventional SDR TIFF for
 * paste targets that do not support HDR. Both belong to one pasteboard item. */
bool macos_copy_hdr(const uint8_t *png, size_t length, const uint32_t *bgra, int32_t w, int32_t h) {
    CGImageRef img = macos_create_cgimage_from_bgra(bgra, w, h, w);
    if (!img) return false;
    bool ok = macos_write_hdr(NSPasteboard.generalPasteboard, [NSData dataWithBytes:png length:length], img);
    CGImageRelease(img);
    return ok;
}

bool macos_write_hdr(NSPasteboard *pb, NSData *png, CGImageRef img) {
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:img];
    NSData *tiff = rep.TIFFRepresentation;
    NSPasteboardItem *item = [[NSPasteboardItem alloc] init];
    if (!tiff || ![item setData:png forType:NSPasteboardTypePNG] ||
        ![item setData:tiff forType:NSPasteboardTypeTIFF]) return false;
    [pb clearContents];
    return [pb writeObjects:@[item]];
}

bool macos_hdr_output(void *ctx, const uint8_t *png, size_t length, int32_t mode,
                      const uint32_t *bgra, int32_t width, int32_t height) {
    (void)ctx;
    NSString *message;
    if (mode == 4) {
        message = macos_label("Could not encode the HDR image.");
    } else if (!png || !length) {
        return false;
    } else if (mode == 2) {
        if (macos_copy_hdr(png, length, bgra, width, height)) return true;
        message = macos_label("Could not copy the HDR image.");
    } else if (mode == 0 || mode == 1) {
        NSURL *url = mode ? choose_image_url("", NULL) : macos_auto_image(nil, @"png", NULL);
        if (mode && !url) return false;
        NSData *data = [NSData dataWithBytesNoCopy:(void *)png length:length freeWhenDone:NO];
        if ([url.pathExtension.lowercaseString isEqualToString:@"png"] &&
            [data writeToURL:url options:NSDataWritingAtomic error:NULL]) {
            if (mode) {
                macos_cli_saved(url.path);
                snip_core_set_last_dir(url.URLByDeletingLastPathComponent.path.UTF8String);
            }
            else if (snip_core_notices_enabled()) macos_command_notice(url.path, nil);
            return true;
        }
        if (!mode && url) [NSFileManager.defaultManager removeItemAtURL:url error:NULL];
        message = macos_label("Could not save the HDR image.");
    } else {
        return false;
    }
    if (mode == 2) macos_image_error(message);
    else export_message(message, mode == 3);
    return mode == 3;
}

/* Native pin gestures use screen coordinates. A resize never changes the
 * source image used by copy, save, OCR or the editor. */
@interface SnipPinPanel : NSPanel {
    CGImageRef _homeImage;
    NSString *_homeText;
    NSSize _homeSize;
    NSRect _homeFrame, _homeExpanded;
    CGFloat _homeZoom, _homeExpandedZoom, _pageZoom;
    float _homeFit;
    recall_anchor _pageAnchor;
    NSRect _zoomFrame;
    NSPoint _zoomAnchor, _zoomRatio;
}
@property (nonatomic, assign) NSSize baseSize;
@property (nonatomic, copy) NSString *originalText;
@property (nonatomic) NSRect expandedFrame;
@property (nonatomic) CGFloat expandedZoom;
@property (nonatomic) recall_id historySerial, sourceSerial;
@property (nonatomic, assign) CGFloat zoomFactor;
@property (nonatomic, assign) float initialFit;
@property (nonatomic, assign) CGImageRef pinImage;
@property (nonatomic) BOOL mergeSelected;
@property (nonatomic, strong) NSTextField *zoomBadge;
@property (nonatomic, strong) NSTimer *badgeTimer;
@property (nonatomic, assign) macos_context_t *macContext;
@property (nonatomic, assign) NSPoint cornerAnchor;
@property (nonatomic, assign) NSPoint cornerStart;
@property (nonatomic, assign) NSSize cornerVector;
@property (nonatomic, assign) CGFloat initialZoom;
@property (nonatomic, assign) CGFloat zoomDelta;
@property (nonatomic, assign) CGFloat opacityDelta;
- (void)closePin;
- (void)browseHistory:(int)direction;
- (void)replaceImage:(CGImageRef)image;
@end

static CGContextRef pin_bitmap(CGImageRef source, int w, int h);
static CGContextRef pin_context(CGColorSpaceRef space, BOOL wide, int w, int h);
static NSScreen *pin_screen(void);
static bool create_pin_from_cgimage(macos_context_t *mac, CGImageRef img, NSRect pt_frame, CGFloat scale, NSScreen *fit_screen, NSString *sourceText);
static CGImageRef finish_bitmap(CGContextRef dc, CGImageRef source);
static const uint32_t *stitchPixels;
static uint16_t *editingHDR;
static snip_size_t stitchSize;
static NSScreen *editingScreen;
static snip_rect_t editingFrame;
static NSPoint editingOffset;
static id pinMotion, outsideMotion;

/* Layer-hosted panels can intercept clicks even where their alpha is zero.
 * Limit input to the image and visible controls, keeping drags captured. */
static void pin_hit_test(macos_display_slot_t *slot, NSPoint pt) {
    NSPanel *panel = (__bridge NSPanel *)slot->overlay_panel;
    int x = (int)floor(pt.x * slot->scale_factor), y = (int)floor(pt.y * slot->scale_factor);
    BOOL hit = x >= editingFrame.left && x < editingFrame.right && y >= editingFrame.top && y < editingFrame.bottom;
    // After cutting, only the shortened canvas covers the underlying app.
    CALayer *background = (__bridge CALayer *)slot->layers[SNIP_LAYER_BACKGROUND];
    if (hit && background.hidden) {
        CALayer *canvas = (__bridge CALayer *)slot->layers[SNIP_LAYER_CANVAS];
        hit = !canvas.hidden && CGRectContainsPoint(canvas.frame, pt);
    }
    for (int i = SNIP_LAYER_TOOLBAR; !hit && i < SNIP_LAYER_COUNT; ++i) {
        CALayer *layer = (__bridge CALayer *)slot->layers[i];
        hit = !layer.hidden && CGRectContainsPoint(layer.frame, pt);
    }
    if (panel.ignoresMouseEvents == hit) panel.ignoresMouseEvents = !hit;
}

static void track_pin(macos_display_slot_t *slot) {
    void (^update)(NSEvent *) = ^(NSEvent *event) {
        (void)event;
        NSPanel *panel = (__bridge NSPanel *)slot->overlay_panel;
        if (!editingScreen || !panel || macos_dialog_active() || NSEvent.pressedMouseButtons) return;
        pin_hit_test(slot, [panel.contentView convertPoint:panel.mouseLocationOutsideOfEventStream fromView:nil]);
    };
    outsideMotion = [NSEvent addGlobalMonitorForEventsMatchingMask:NSEventMaskMouseMoved handler:update];
    if (!outsideMotion) return;
    pinMotion = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskMouseMoved | NSEventMaskLeftMouseUp
        handler:^NSEvent *(NSEvent *event) {
            update(event);
            return event;
        }];
    update(nil);
}

/* History owns one representation per entry. Draw directly into its
 * storage so closing a large pin needs no second floating-point copy. */
static CGContextRef history_bitmap(void *pixels, int w, int h) {
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearSRGB);
    CGContextRef dc = CGBitmapContextCreate(pixels, w, h, 16, (size_t)w * 8, cs,
        kCGBitmapByteOrder16Little | kCGImageAlphaPremultipliedLast | kCGBitmapFloatComponents);
    CGColorSpaceRelease(cs);
    return dc;
}

/* Only the immutable crop crosses threads. No window, backing layer or
 * capture session is needed when the writer converts it to linear pixels. */
static bool render_history_hdr(void *source, void *pixels) {
    CGImageRef image = source;
    int w = (int)CGImageGetWidth(image), h = (int)CGImageGetHeight(image);
    CGContextRef dc = history_bitmap(pixels, w, h);
    if (!dc) return false;
    CGContextSetBlendMode(dc, kCGBlendModeCopy);
    macos_draw_srgb(dc, CGRectMake(0, 0, w, h), image);
    CGContextRelease(dc);
    return true;
}

static void release_history_image(void *source) { CGImageRelease(source); }

static bool remember_hdr(recall_info info, CGImageRef image) {
    if (!macos_has_hdr_pixels(image) || info.text_units ||
        CGImageGetWidth(image) != (size_t)info.width || CGImageGetHeight(image) != (size_t)info.height) return false;
    if (@available(macOS 15.0, *)) {
        if (CGImageGetContentHeadroom(image) <= 1) return false;
    }
    info.white = 1;
    if (recall_source(info, CGImageRetain(image), release_history_image, render_history_hdr)) return true;
    CGImageRelease(image);
    return false;
}

static CGImageRef history_image(const recall_item *item, void *text) {
    int w = item->info.width, h = item->info.height;
    if (!item->info.white) {
        uint32_t *pixels = malloc(recall_bytes(item->info));
        if (!recall_read(item, pixels, text)) { free(pixels); return NULL; }
        return macos_take_bgra(pixels, w, h);
    }
    CGContextRef dc = history_bitmap(NULL, w, h);
    if (!dc) return NULL;
    if (!recall_read(item, CGBitmapContextGetData(dc), NULL)) { CGContextRelease(dc); return NULL; }
    return finish_bitmap(dc, NULL);
}

/* Materialize BGRA only for commands that operate on the original pixels. */
static uint32_t *pin_pixels(CGImageRef image, int w, int h, snip_rect_t box) {
    if (w <= 0 || h <= 0 || (size_t)w > SIZE_MAX / sizeof(uint32_t) / (size_t)h) return NULL;
    uint32_t *pixels = calloc((size_t)w * h, sizeof(*pixels));
    if (!pixels) return NULL;
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef dc = CGBitmapContextCreate(pixels, w, h, 8, (size_t)w * 4, cs,
                                            kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
    CGColorSpaceRelease(cs);
    if (!dc) {
        free(pixels);
        return NULL;
    }
    macos_draw_srgb(dc, CGRectMake(box.left, h - box.bottom, box.right - box.left, box.bottom - box.top), image);
    CGContextRelease(dc);
    return pixels;
}

#if SNIP_HAS_OCR
bool macos_read_image(NSString *path, snip_capture_sink_t sink, void *ctx) {
    NSImage *source = [[NSImage alloc] initWithContentsOfFile:path];
    CGImageRef image = [source CGImageForProposedRect:NULL context:nil hints:nil];
    if (!image) return false;
    size_t w = CGImageGetWidth(image), h = CGImageGetHeight(image);
    if (!h || !w || w > 128u * 1024 * 1024 / h) return false;
    snip_rect_t box = {0,0,(int)w,(int)h};
    uint32_t *px = pin_pixels(image,(int)w,(int)h,box);
    bool ok = px && sink(ctx,-1,box,px,NULL,0,SNIP_CAPTURE_COPY,false);
    free(px);
    return ok;
}
#endif

/* An editor display is built locally, without capturing the desktop. */
bool macos_pin_capture_begin(void *ctx, snip_display_list_t *list) {
    if (macos_long_active() && !stitchPixels) return false;
    if (!editingPin && !stitchPixels) {
        /* ScreenCaptureKit can service main-queue completions while waiting. */
        macos_pause_notices(YES);
        bool ok = macos_capture_begin(ctx, list);
        macos_pause_notices(NO);
        return ok;
    }
    macos_context_t *mac = ctx;
    NSScreen *screen = editingScreen;
    if (!screen || mac->display_count || mac->capture_pending) return false;
    NSArray<NSScreen *> *screens = NSScreen.screens;
    NSUInteger index = [screens indexOfObject:screen];
    snip_rect_t layout[SNIP_MAX_DISPLAYS];
    if (index >= (NSUInteger)macos_desktop_layout(screens, layout)) return false;
    CGFloat scale = screen.backingScaleFactor;
    int w = layout[index].right - layout[index].left, h = layout[index].bottom - layout[index].top;
    snip_rect_t box = editingFrame;
    if (box.right > w || box.bottom > h) return false;
    CGImageRef source = stitchPixels ? macos_borrow_bgra(stitchPixels, stitchSize.width, stitchSize.height) : editingPin.pinImage;
    if (!source) return false;
    int iw = (int)CGImageGetWidth(source), ih = (int)CGImageGetHeight(source);
    uint32_t *pixels = pin_pixels(source, w, h, box);
    if (stitchPixels) CGImageRelease(source);
    if (!pixels) return false;
    /* The display borrows the same bytes as the image provider. Only
     * the provider releases them when the editor and layers are done. */
    CGImageRef image = macos_take_bgra(pixels, w, h);
    if (!image) return false;
    macos_display_slot_t *slot = &mac->slots[0];
    *slot = (macos_display_slot_t){0};
    if (stitchPixels) {
        list->pin_pixels = stitchPixels;
        list->pin_size = stitchSize;
    } else if (iw != box.right - box.left || ih != box.bottom - box.top) {
        slot->cpu_pixels = pin_pixels(editingPin.pinImage, iw, ih, (snip_rect_t){0, 0, iw, ih});
        if (!slot->cpu_pixels) {
            CGImageRelease(image);
            return false;
        }
        list->pin_pixels = slot->cpu_pixels;
    }
    if (!stitchPixels) list->pin_size = (snip_size_t){iw, ih};
    slot->screen = screen;
    slot->cg_display_id = [screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
    slot->captured_image = image;
    slot->pixel_width = w;
    slot->pixel_height = h;
    slot->scale_factor = (float)scale;
    slot->origin = (snip_point_t){layout[index].left, layout[index].top};
    list->displays[0] = (snip_display_t){
        .display_id = (int32_t)slot->cg_display_id, .bounds = layout[index],
        .pixel_width = w, .pixel_height = h, .scale_factor = (float)scale,
        .stride_pixels = w, .native_texture = (void *)image, .pixels_bgra = pixels,
        .is_hdr = !stitchPixels && macos_has_hdr_pixels(source)
    };
    list->count = mac->display_count = 1;
    if (macos_overlay_open(mac)) {
        if (editingPin) {
            mac->editor_toggle = snip_core_hotkey(SNIP_HOTKEY_TOGGLE);
            CALayer *bg = (__bridge CALayer *)slot->layers[SNIP_LAYER_BACKGROUND];
            CALayer *pin = [CALayer layer];
            pin.frame = CGRectMake(box.left / scale, box.top / scale,
                                   (box.right - box.left) / scale, (box.bottom - box.top) / scale);
            macos_layer_image(pin, source);
            [bg addSublayer:pin];
            list->displays[0].native_texture = NULL;
        }
        return true;
    }
    macos_capture_end(mac);
    return false;
}

/* Keep a grip visible after turning a partly offscreen pin. A second
 * display can already contain the grip, even at a negative origin. */
static NSRect reachable_pin(NSRect frame) {
    CGFloat x = NSMinX(frame), y = NSMinY(frame);
    CGFloat w = fmin(24, NSWidth(frame)), h = fmin(24, NSHeight(frame));
    CGFloat best = CGFLOAT_MAX;
    for (NSScreen *screen in NSScreen.screens) {
        NSRect r = screen.visibleFrame;
        CGFloat nx = fmax(NSMinX(r) + w - NSWidth(frame), fmin(x, NSMaxX(r) - w));
        CGFloat ny = fmax(NSMinY(r) + h - NSHeight(frame), fmin(y, NSMaxY(r) - h));
        CGFloat d = (x - nx) * (x - nx) + (y - ny) * (y - ny);
        if (d < best) {
            frame.origin = NSMakePoint(nx, ny);
            best = d;
            if (!d) break;
        }
    }
    return frame;
}

/* Move the transparent editor, leaving its local pixel coordinates intact.
 * The shared drag offset is absolute and AppKit's Y axis points up. */
bool macos_pin_move_editor(void *ctx, int32_t dx, int32_t dy) {
    macos_context_t *mac = ctx;
    if (!editingPin || !editingScreen || mac->display_count != 1) return false;
    macos_display_slot_t *slot = &mac->slots[0];
    NSPanel *panel = (__bridge NSPanel *)slot->overlay_panel;
    if (!panel || slot->scale_factor <= 0) return false;
    CGFloat scale = slot->scale_factor;
    editingOffset = NSMakePoint(dx / scale, -(CGFloat)dy / scale);
    NSPoint origin = editingScreen.frame.origin;
    [panel setFrameOrigin:NSMakePoint(origin.x + editingOffset.x, origin.y + editingOffset.y)];
    return true;
}

/* The display buffer contains only the SDR preview. Keep the full-size
 * linear pin separate and materialize it only if a cut needs it. */
const uint16_t *macos_pin_hdr_pixels(void *ctx) {
    if (!editingPin || ctx != editingPin.macContext || stitchPixels) return NULL;
    if (!editingHDR) editingHDR = macos_copy_hdr_pixels(editingPin.pinImage);
    return editingHDR;
}

void macos_pin_edit_end(void) {
    free(editingHDR);
    editingHDR = NULL;
    SnipPinPanel *panel = editingPin;
    if (pinMotion) [NSEvent removeMonitor:pinMotion];
    if (outsideMotion) [NSEvent removeMonitor:outsideMotion];
    pinMotion = outsideMotion = nil;
    editingPin = nil;
    stitchPixels = NULL;
    editingScreen = nil;
    if (panel && (editingOffset.x || editingOffset.y))
        [panel setFrameOrigin:reachable_pin(NSOffsetRect(panel.frame, editingOffset.x, editingOffset.y)).origin];
    editingOffset = NSZeroPoint;
    if (panel && !panel.macContext->pins_hidden) [panel makeKeyAndOrderFront:nil];
}

static CGImageRef read_recent(const recall_item *item, NSString **source) {
    uint32_t units = item->info.text_units;
    NSMutableData *text = units ? [NSMutableData dataWithLength:units * 2] : nil;
    CGImageRef image = history_image(item, text.mutableBytes);
    if (image && units) *source = [[NSString alloc] initWithCharacters:text.bytes length:units];
    return image;
}

/* A nonactivating pin can be under the pointer while another app has focus.
 * Only reserve Option+arrows for the topmost pin, without a global event tap. */
static bool pin_keys_enabled;
static EventHotKeyRef pin_keys[2];
static unsigned pin_key_token;

static SnipPinPanel *hovered_pin(void) {
    NSInteger n = [NSWindow windowNumberAtPoint:NSEvent.mouseLocation belowWindowWithWindowNumber:0];
    NSWindow *window = n > 0 ? [NSApp windowWithWindowNumber:n] : nil;
    if (![window isKindOfClass:SnipPinPanel.class] || !window.visible || window == editingPin) return nil;
    return (SnipPinPanel *)window;
}

static void sync_pin_keys(void) {
    bool active = pin_keys_enabled && snip_core_history_mode() && !snip_core_prefs_recording_key() && hovered_pin();
    if (active && !pin_keys[0] && !pin_keys[1]) pin_key_token += 2;
    for (int i = 0; i < 2; ++i) {
        if (!active && pin_keys[i]) {
            UnregisterEventHotKey(pin_keys[i]);
            pin_keys[i] = NULL;
        } else if (active && !pin_keys[i]) {
            EventHotKeyID id = { 'SNPH', pin_key_token + i };
            if (RegisterEventHotKey(i ? kVK_DownArrow : kVK_UpArrow, optionKey, id,
                                    GetApplicationEventTarget(), 0, &pin_keys[i]) != noErr) pin_keys[i] = NULL;
        }
    }
}

void macos_pin_keys(bool enabled) {
    pin_keys_enabled = enabled;
    sync_pin_keys();
}

void macos_pin_page(unsigned token) {
    unsigned i = token - pin_key_token;
    if (i >= 2 || !pin_keys[i] || snip_core_is_capturing() || macos_dialog_active() || macos_long_active()) return;
    SnipPinPanel *pin = hovered_pin();
    if (pin) [pin browseHistory:i ? 1 : -1];
    else sync_pin_keys();
}

@interface SnipPinView : NSView
@end
@implementation SnipPinView
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        NSTrackingAreaOptions options = NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect;
        [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect options:options owner:self userInfo:nil]];
    }
    return self;
}
- (void)mouseEntered:(NSEvent *)event { (void)event; sync_pin_keys(); }
- (void)mouseExited:(NSEvent *)event { (void)event; sync_pin_keys(); }
- (void)resetCursorRects {
    CGFloat w = NSWidth(self.bounds), h = NSHeight(self.bounds);
    CGFloat gx = MIN(8, w / 3), gy = MIN(8, h / 3);
    CGFloat scale = self.window.backingScaleFactor;
    NSCursor *nw = macos_cursor(SNIP_CURSOR_RESIZE_NWSE, scale, 0);
    NSCursor *ne = macos_cursor(SNIP_CURSOR_RESIZE_NESW, scale, 0);
    [self addCursorRect:NSMakeRect(0, 0, gx, gy) cursor:ne];
    [self addCursorRect:NSMakeRect(w - gx, 0, gx, gy) cursor:nw];
    [self addCursorRect:NSMakeRect(0, h - gy, gx, gy) cursor:nw];
    [self addCursorRect:NSMakeRect(w - gx, h - gy, gx, gy) cursor:ne];
    [self addCursorRect:NSMakeRect(gx, 0, w - 2 * gx, h) cursor:NSCursor.openHandCursor];
    [self addCursorRect:NSMakeRect(0, gy, gx, h - 2 * gy) cursor:NSCursor.openHandCursor];
    [self addCursorRect:NSMakeRect(w - gx, gy, gx, h - 2 * gy) cursor:NSCursor.openHandCursor];
}
- (BOOL)acceptsFirstMouse:(NSEvent *)event { (void)event; return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (void)mouseDown:(NSEvent *)event { [self.window mouseDown:event]; }
- (void)mouseDragged:(NSEvent *)event { [self.window mouseDragged:event]; }
- (void)mouseUp:(NSEvent *)event { [self.window mouseUp:event]; }
- (void)rightMouseDown:(NSEvent *)event { [self.window rightMouseDown:event]; }
- (void)scrollWheel:(NSEvent *)event { [self.window scrollWheel:event]; }
- (void)magnifyWithEvent:(NSEvent *)event { [self.window magnifyWithEvent:event]; }
@end

@implementation SnipPinPanel

- (void)dealloc {
    if (_pinImage) CGImageRelease(_pinImage);
    if (_homeImage) CGImageRelease(_homeImage);
}

- (BOOL)canBecomeKeyWindow { return YES; }

- (void)showBadge:(NSString *)text {
    if (!snip_core_notices_enabled()) return;
    if (!self.zoomBadge) {
        NSTextField *lbl = [NSTextField labelWithString:@""];
        lbl.font = [NSFont monospacedDigitSystemFontOfSize:2 * NOTICE_BADGE_PAD weight:NSFontWeightRegular];
        lbl.textColor = notice_gray(NOTICE_FG);
        lbl.drawsBackground = YES;
        lbl.backgroundColor = notice_gray(NOTICE_BG);
        lbl.alignment = NSTextAlignmentCenter;
        [self.contentView addSubview:lbl];
        self.zoomBadge = lbl;
    }
    self.zoomBadge.stringValue = text;
    NSSize size = self.zoomBadge.intrinsicContentSize;
    CGFloat h = size.height + NOTICE_BADGE_PAD;
    self.zoomBadge.frame = NSMakeRect(0, NSHeight(self.contentView.bounds) - h, size.width + 2 * NOTICE_BADGE_PAD, h);
    self.zoomBadge.hidden = NO;
    [self.badgeTimer invalidate];
    __weak SnipPinPanel *panel = self;
    self.badgeTimer = [NSTimer scheduledTimerWithTimeInterval:NOTICE_BADGE_MS / 1000.0 repeats:NO block:^(NSTimer *t) {
        (void)t;
        panel.zoomBadge.hidden = YES;
    }];
}

- (void)zoomTo:(CGFloat)z steps:(int)steps around:(NSPoint)anchor {
    NSRect old = self.frame;
    CGFloat scale = self.backingScaleFactor;
    int longest = (int)ceil(scale * fmax(self.baseSize.width, self.baseSize.height));
    if (steps) longest = MAX(longest, (int)MAX(CGImageGetWidth(self.pinImage), CGImageGetHeight(self.pinImage)));
    self.expandedZoom = 0;
    self.zoomFactor = snip_core_pin_zoom((float)z, steps, longest, self.initialFit);
    _pageZoom = self.zoomFactor;
    CGFloat w = fmax(8.0, round(self.baseSize.width * scale * self.zoomFactor)) / scale;
    CGFloat h = fmax(8.0, round(self.baseSize.height * scale * self.zoomFactor)) / scale;
    /* A reset or corner drag can pivot around a point outside every screen.
     * Keep the original opposite corner even after a temporary correction. */
    NSSize v = self.cornerVector;
    BOOL corner = v.width && NSEqualPoints(anchor, self.cornerAnchor);
    /* A rounded window origin loses a fraction of a pixel on every step.
     * Keep the same image coordinate until the pointer or window moves. */
    if (!NSEqualPoints(anchor, _zoomAnchor) || !NSEqualRects(old, _zoomFrame)) {
        _zoomAnchor = anchor;
        _zoomRatio = NSMakePoint((anchor.x - NSMinX(old)) / old.size.width,
                                 (anchor.y - NSMinY(old)) / old.size.height);
    }
    CGFloat x = anchor.x - (corner ? (v.width < 0 ? w : 0) : _zoomRatio.x * w);
    CGFloat y = anchor.y - (corner ? (v.height < 0 ? h : 0) : _zoomRatio.y * h);
    NSRect target = NSMakeRect(round(x * scale) / scale, round(y * scale) / scale, w, h);
    _zoomFrame = corner ? NSMakeRect(0, 0, 0, 0) : target;
    [self setFrame:(corner || z == 1 ? reachable_pin(target) : target) display:YES];
    [self showBadge:[NSString stringWithFormat:@"%d%%", (int)llround(self.zoomFactor * 100)]];
}

- (void)magnifyWithEvent:(NSEvent *)event {
    if (event.magnification != 0)
        [self zoomTo:self.zoomFactor * (1 + event.magnification) steps:0 around:[self convertPointToScreen:event.locationInWindow]];
}

- (void)scrollWheel:(NSEvent *)event {
    BOOL opacity = (event.modifierFlags & (NSEventModifierFlagOption | NSEventModifierFlagControl)) != 0;
    CGFloat delta = event.scrollingDeltaY;
    if (event.hasPreciseScrollingDeltas) delta /= 12.0;
    delta += opacity ? self.opacityDelta : self.zoomDelta;
    int steps = (int)delta;
    if (opacity) self.opacityDelta = delta - steps;
    else self.zoomDelta = delta - steps;
    if (!steps) return;
    if (opacity) {
        self.alphaValue = fmin(1.0, fmax(0.1, self.alphaValue + steps * 0.1));
        [self showBadge:[NSString stringWithFormat:@"%d%%", (int)llround(self.alphaValue * 100)]];
    } else {
        [self zoomTo:self.zoomFactor steps:steps
              around:[self convertPointToScreen:event.locationInWindow]];
    }
}

- (void)toggleThumbnail {
    NSRect frame = self.frame;
    if (self.expandedZoom) {
        frame = self.expandedFrame;
        self.zoomFactor = self.expandedZoom;
        self.expandedZoom = 0;
    } else {
        CGFloat edge = MAX(NSWidth(frame), NSHeight(frame));
        if (edge < 16) return;
        CGFloat ratio = MIN(0.5, 144 / edge);
        self.expandedFrame = frame;
        self.expandedZoom = self.zoomFactor;
        self.zoomFactor *= ratio;
        CGFloat w = MAX(8, round(NSWidth(frame) * ratio)), h = MAX(8, round(NSHeight(frame) * ratio));
        frame = NSMakeRect(round(NSMidX(frame) - w / 2), round(NSMidY(frame) - h / 2), w, h);
    }
    _zoomFrame = NSZeroRect;
    _pageZoom = self.zoomFactor;
    [self setFrame:reachable_pin(frame) display:YES];
}

- (void)mouseDown:(NSEvent *)event {
    if (event.clickCount == 2) {
        if (event.modifierFlags & NSEventModifierFlagShift) [self toggleThumbnail];
        else [self closePin];
        return;
    }
    [self makeKeyWindow];
    NSPoint pt = event.locationInWindow;
    NSRect frame = self.frame;
    CGFloat gx = MIN(8, frame.size.width / 3), gy = MIN(8, frame.size.height / 3);
    int dx = pt.x < gx ? -1 : pt.x >= frame.size.width - gx ? 1 : 0;
    int dy = pt.y < gy ? -1 : pt.y >= frame.size.height - gy ? 1 : 0;
    self.cornerVector = NSZeroSize;
    if (!dx || !dy) {
        [self performWindowDragWithEvent:event];
        return;
    }
    self.cornerStart = [self convertPointToScreen:pt];
    self.cornerAnchor = NSMakePoint(dx > 0 ? NSMinX(frame) : NSMaxX(frame), dy > 0 ? NSMinY(frame) : NSMaxY(frame));
    self.initialZoom = self.zoomFactor;
    self.cornerVector = NSMakeSize(self.baseSize.width * dx, self.baseSize.height * dy);
}

- (void)mouseDragged:(NSEvent *)event {
    CGFloat w = self.cornerVector.width, h = self.cornerVector.height;
    if (!w || !h) return;
    NSPoint pt = [self convertPointToScreen:event.locationInWindow];
    CGFloat z = self.initialZoom + ((pt.x - self.cornerStart.x) * w + (pt.y - self.cornerStart.y) * h) / (w * w + h * h);
    [self zoomTo:z steps:0 around:self.cornerAnchor];
}

- (void)mouseUp:(NSEvent *)event {
    (void)event;
    self.cornerVector = NSZeroSize;
}

- (void)replaceImage:(CGImageRef)image {
    self.expandedZoom = 0;
    if (_homeImage) CGImageRelease(_homeImage);
    _homeImage = NULL;
    _homeText = nil;
    _pageZoom = 0;
    _pageAnchor = (recall_anchor){0};
    self.historySerial = self.sourceSerial = 0;
    BOOL turn = CGImageGetWidth(image) != CGImageGetWidth(self.pinImage);
    CGImageRef previous = self.pinImage;
    self.pinImage = CGImageRetain(image);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (turn) {
        NSRect old = self.frame;
        self.baseSize = NSMakeSize(self.baseSize.height, self.baseSize.width);
        NSRect turned = NSMakeRect(NSMidX(old) - NSHeight(old) / 2, NSMidY(old) - NSWidth(old) / 2,
                                   NSHeight(old), NSWidth(old));
        [self setFrame:reachable_pin(turned) display:NO];
    }
    macos_layer_image(self.contentView.layer, image);
    [CATransaction commit];
    CGImageRelease(previous);
}

- (void)onTransform:(NSMenuItem *)item {
    int w = (int)CGImageGetWidth(self.pinImage), h = (int)CGImageGetHeight(self.pinImage);
    BOOL turn = item.tag == SNIP_PIN_CW || item.tag == SNIP_PIN_CCW;
    CGContextRef dc = pin_bitmap(self.pinImage, turn ? h : w, turn ? w : h);
    if (!dc) return;
    CGAffineTransform t;
    switch (item.tag) {
        case SNIP_PIN_CW: t = CGAffineTransformMake(0, -1, 1, 0, 0, w); break;
        case SNIP_PIN_CCW: t = CGAffineTransformMake(0, 1, -1, 0, h, 0); break;
        case SNIP_PIN_FLIP_X: t = CGAffineTransformMake(-1, 0, 0, 1, w, 0); break;
        case SNIP_PIN_FLIP_Y: t = CGAffineTransformMake(1, 0, 0, -1, 0, h); break;
        default: CGContextRelease(dc); return;
    }
    CGContextConcatCTM(dc, t);
    CGContextSetInterpolationQuality(dc, kCGInterpolationNone);
    CGContextDrawImage(dc, CGRectMake(0, 0, w, h), self.pinImage);
    CGImageRef image = finish_bitmap(dc, self.pinImage);
    if (image) {
        [self replaceImage:image];
        CGImageRelease(image);
    }
}

- (BOOL)beginPinEdit {
    if (editingPin || snip_core_is_capturing() || macos_long_active()) return NO;
    NSScreen *screen = self.screen ?: [NSScreen mainScreen];
    CGFloat scale = screen.backingScaleFactor;
    NSRect bounds = screen.frame, pin = self.frame;
    snip_rect_t view = {
        (int)llround((NSMinX(pin) - NSMinX(bounds)) * scale),
        (int)llround((NSMaxY(bounds) - NSMaxY(pin)) * scale),
        (int)llround((NSMaxX(pin) - NSMinX(bounds)) * scale),
        (int)llround((NSMaxY(bounds) - NSMinY(pin)) * scale)
    };
    editingFrame = snip_core_pin_frame(view, (int)llround(NSWidth(bounds) * scale), (int)llround(NSHeight(bounds) * scale));
    editingPin = self;
    editingScreen = screen;
    if (snip_core_pin_edit(editingFrame)) {
        [self orderOut:nil];
        track_pin(&self.macContext->slots[0]);
        return YES;
    }
    macos_pin_edit_end();
    return NO;
}

- (void)onMenuEdit:(id)sender {
    (void)sender;
    [self beginPinEdit];
}

- (BOOL)validateMenuItem:(NSMenuItem *)item {
    return item.action != @selector(onMenuEdit:) || (!snip_core_is_capturing() && !macos_long_active());
}

#if SNIP_HAS_OCR
- (BOOL)recognizePin {
    int w = (int)CGImageGetWidth(self.pinImage), h = (int)CGImageGetHeight(self.pinImage);
    uint32_t *src = pin_pixels(self.pinImage, w, h, (snip_rect_t){0, 0, w, h});
    if (!src) return NO;
    BOOL ok = snip_core_pin_ocr(src, w, h);
    free(src);
    return ok;
}

- (void)onMenuOCR:(id)sender {
    (void)sender;
    if (![self recognizePin]) NSBeep();
}
#endif

- (void)onMenuTopAll:(id)sender {
    (void)sender;
    snip_core_pin_default(!snip_core_settings().pin_top);
    macos_apply_preferences();
    NSWindow *prefs = (__bridge NSWindow *)self.macContext->prefs_window;
    if (prefs.visible) macos_settings_show(self.macContext);
}

- (NSArray<SnipPinPanel *> *)mergeCandidates {
    NSMutableArray *all = [NSMutableArray array], *selected = [NSMutableArray array];
    for (SnipPinPanel *pin in (__bridge NSArray *)self.macContext->pin_windows) {
        if (!pin.visible) continue;
        [all addObject:pin];
        if (pin.mergeSelected) [selected addObject:pin];
    }
    return selected.count ? selected : all;
}

- (void)clearMerge:(id)sender {
    for (SnipPinPanel *pin in (__bridge NSArray *)self.macContext->pin_windows) pin.mergeSelected = NO;
}

- (void)toggleMerge:(id)sender {
    self.mergeSelected = !self.mergeSelected;
}

- (BOOL)mergePins:(unsigned)layout {
    if (snip_core_is_capturing() || macos_long_active()) return NO;
    NSArray<SnipPinPanel *> *pins = [self mergeCandidates];
    if (pins.count < 2 || pins.count > 4096) return NO;
    snip_merge_source_t *sources = calloc(pins.count, sizeof(*sources));
    if (!sources) return NO;
    CGImageRef first = pins.firstObject.pinImage;
    CGColorSpaceRef space = CGImageGetColorSpace(first);
    BOOL wide = NO, mixed = NO;
    size_t covered = 0;
    for (NSUInteger i = 0; i < pins.count; ++i) {
        SnipPinPanel *pin = pins[i];
        CGImageRef image = pin.pinImage;
        int w = (int)CGImageGetWidth(image), h = (int)CGImageGetHeight(image);
        covered += (size_t)w * h;
        CGColorSpaceRef other = CGImageGetColorSpace(image);
        if (macos_has_hdr_pixels(image)) wide = YES;
        if (!space || !other || !CFEqual(space, other)) mixed = YES;
        sources[i] = (snip_merge_source_t){.width = w, .height = h, .x = (int)NSMinX(pin.frame), .y = (int)-NSMaxY(pin.frame)};
    }
    snip_merge_plan_t plan = snip_core_merge_layout(sources, pins.count, layout);
    if (!plan.width) { free(sources); return NO; }
    /* Keep mixed SDR profiles in SDR. Only actual HDR sources need linear half floats. */
    CGColorSpaceRef p3 = mixed && !wide ? CGColorSpaceCreateWithName(kCGColorSpaceDisplayP3) : NULL;
    CGContextRef dc = pin_context(p3 ?: space, wide, plan.width, plan.height);
    if (p3) CGColorSpaceRelease(p3);
    if (!dc) { free(sources); return NO; }
    CGContextSetInterpolationQuality(dc, kCGInterpolationNone);
    if (covered != (size_t)plan.width * plan.height) {
        CGContextSetRGBFillColor(dc, 1, 1, 1, 1);
        CGContextFillRect(dc, CGRectMake(0, 0, plan.width, plan.height));
    }
    for (NSUInteger i = 0; i < pins.count; ++i) {
        snip_merge_source_t s = sources[i];
        CGRect dst = CGRectMake(s.x, plan.height - s.y - s.height, s.width, s.height);
        macos_draw_srgb(dc, dst, pins[s.index].pinImage);
    }
    free(sources);
    CGImageRef merged = finish_bitmap(dc, wide ? NULL : first);
    if (!merged) return NO;
    NSScreen *screen = pin_screen();
    CGFloat scale = MAX(screen.backingScaleFactor, 1);
    BOOL ok = screen && create_pin_from_cgimage(self.macContext, merged,
        NSMakeRect(0, 0, plan.width / scale, plan.height / scale), scale, screen, nil);
    CGImageRelease(merged);
    if (ok) [self clearMerge:nil];
    return ok;
}

- (void)onMerge:(NSMenuItem *)sender {
    if (![self mergePins:(unsigned)sender.tag]) macos_notice(macos_label("Unable to merge pins"));
}

- (void)rightMouseDown:(NSEvent *)event {
    NSMenu *menu = [[NSMenu alloc] init];
    char copyKey[32], saveKey[32];
    snip_core_pin_label(1, copyKey);
    snip_core_pin_label(2, saveKey);
    NSString *copyTitle = macos_label("Copy");
    NSString *saveTitle = macos_label("Save as...");
    if (*copyKey) copyTitle = [copyTitle stringByAppendingFormat:@"   %s", copyKey];
    if (*saveKey) saveTitle = [saveTitle stringByAppendingFormat:@"   %s", saveKey];
    [menu addItemWithTitle:copyTitle action:@selector(onMenuCopy:) keyEquivalent:@""];
    if (self.originalText) [menu addItemWithTitle:macos_label("Copy original text") action:@selector(onMenuCopyText:) keyEquivalent:@""];
    [menu addItemWithTitle:saveTitle action:@selector(onMenuSave:) keyEquivalent:@""];
    [menu addItemWithTitle:macos_label("Edit") action:@selector(onMenuEdit:) keyEquivalent:@" "];
    NSMenu *merge = [[NSMenu alloc] init];
    merge.autoenablesItems = NO;
    NSArray<SnipPinPanel *> *sources = [self mergeCandidates];
    BOOL selected = sources.firstObject.mergeSelected;
    NSMenuItem *include = [merge addItemWithTitle:macos_label("Include in merge") action:@selector(toggleMerge:) keyEquivalent:@""];
    include.state = self.mergeSelected ? NSControlStateValueOn : NSControlStateValueOff;
    if (selected) [merge addItemWithTitle:macos_label("Clear merge selection") action:@selector(clearMerge:) keyEquivalent:@""];
    [merge addItem:[NSMenuItem separatorItem]];
    NSString *scope = selected ? macos_label("Merge selected pins") : macos_label("Merge all visible pins");
    [merge addItemWithTitle:scope action:NULL keyEquivalent:@""].enabled = NO;
    NSArray *layouts = @[macos_label("Horizontal row"), macos_label("Vertical column"), macos_label("Grid layout")];
    for (NSUInteger i = 0; i < layouts.count; ++i) {
        NSMenuItem *item = [merge addItemWithTitle:layouts[i] action:@selector(onMerge:) keyEquivalent:@""];
        item.tag = SNIP_MERGE_HORIZONTAL + i;
        item.enabled = sources.count >= 2 && !snip_core_is_capturing() && !macos_long_active();
    }
    for (NSMenuItem *item in merge.itemArray) if (item.action) item.target = self;
    [menu addItemWithTitle:macos_label("Merge pins") action:NULL keyEquivalent:@""].submenu = merge;
#if SNIP_HAS_OCR
    if (snip_core_settings().ocr_enabled)
        [menu addItemWithTitle:macos_label("Recognize and copy") action:@selector(onMenuOCR:) keyEquivalent:@""];
#endif
    [menu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *transform = [menu addItemWithTitle:macos_label("Rotate and flip") action:NULL keyEquivalent:@""];
    NSMenu *transforms = [[NSMenu alloc] init];
    NSArray<NSString *> *labels = @[
        macos_label("Rotate right 90°"),
        macos_label("Rotate left 90°"),
        macos_label("Flip horizontally"),
        macos_label("Flip vertically")
    ];
    for (NSInteger i = 0; i < 4; ++i) {
        NSMenuItem *item = [transforms addItemWithTitle:labels[i] action:@selector(onTransform:) keyEquivalent:@""];
        item.tag = SNIP_PIN_CW + i;
        item.target = self;
    }
    transform.submenu = transforms;
    [menu addItemWithTitle:macos_label("Original size") action:@selector(onMenuReset:) keyEquivalent:@""];
    [menu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *all = [menu addItemWithTitle:macos_label("Keep pins on top by default") action:@selector(onMenuTopAll:) keyEquivalent:@""];
    all.state = snip_core_settings().pin_top ? NSControlStateValueOn : NSControlStateValueOff;
    NSMenuItem *top_item = [menu addItemWithTitle:macos_label("Keep this pin on top") action:@selector(onMenuTopmost:) keyEquivalent:@""];
    top_item.state = (self.level == NSFloatingWindowLevel) ? NSControlStateValueOn : NSControlStateValueOff;
    NSMenuItem *border_item = [menu addItemWithTitle:macos_label("Show border") action:@selector(onMenuBorder:) keyEquivalent:@""];
    border_item.state = self.contentView.layer.borderWidth > 0 ? NSControlStateValueOn : NSControlStateValueOff;
    NSMenuItem *shadow = [menu addItemWithTitle:macos_label("Show shadow") action:@selector(onMenuShadow:) keyEquivalent:@""];
    shadow.state = self.hasShadow ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:[NSMenuItem separatorItem]];
    [menu addItemWithTitle:macos_label("Preferences…") action:@selector(onMenuSettings:) keyEquivalent:@""];
    [menu addItemWithTitle:macos_label("Close (Esc)") action:@selector(onMenuClose:) keyEquivalent:@""];
    [menu addItemWithTitle:macos_label("Close All Pins") action:@selector(onMenuCloseAll:) keyEquivalent:@""];
    for (NSMenuItem *mi in menu.itemArray) {
        if (mi.action) mi.target = self;
        if (mi.action == @selector(onMenuEdit:)) mi.keyEquivalentModifierMask = 0;
    }
    [NSMenu popUpContextMenu:menu withEvent:event forView:self.contentView];
}

- (void)onMenuSettings:(id)sender {
    (void)sender;
    snip_core_on_action(SNIP_ACTION_OPEN_SETTINGS);
}

- (BOOL)copyPinText {
    BOOL ok = self.originalText && copy_string(NSPasteboard.generalPasteboard, self.originalText);
    [self showBadge:macos_label(ok ? "Copied" : "Copy failed")];
    return ok;
}

- (void)onMenuCopyText:(id)sender {
    (void)sender;
    [self copyPinText];
}

- (BOOL)copyPinImage {
    BOOL ok = macos_copy_cgimage(self.pinImage, NSPasteboard.generalPasteboard);
    [self showBadge:macos_label(ok ? "Copied" : "Copy failed")];
    return ok;
}

- (void)onMenuCopy:(id)sender {
    (void)sender;
    [self copyPinImage];
}

- (BOOL)savePinImage {
    snip_image_format_t format = SNIP_FORMAT_PNG;
    NSURL *url = choose_image_url("", snip_core_settings().hdr_output ? NULL : &format);
    if (!url) return NO;
    BOOL ok = macos_save_cgimage(self.pinImage, url, format);
    [self showBadge:macos_label(ok ? "Saved" : "Save failed")];
    return ok;
}

- (void)onMenuSave:(id)sender {
    (void)sender;
    [self savePinImage];
}

- (void)onMenuReset:(id)sender {
    (void)sender;
    _zoomFrame.size.width = 0;
    [self zoomTo:1 steps:0 around:NSMakePoint(NSMinX(self.frame), NSMaxY(self.frame))];
}

- (void)onMenuTopmost:(id)sender {
    (void)sender;
    self.level = (self.level == NSFloatingWindowLevel) ? NSNormalWindowLevel : NSFloatingWindowLevel;
}

- (void)onMenuBorder:(id)sender {
    (void)sender;
    CALayer *layer = self.contentView.layer;
    layer.borderWidth = layer.borderWidth > 0 ? 0 : 1.0;
}

- (void)onMenuShadow:(id)sender {
    (void)sender;
    self.hasShadow = !self.hasShadow;
}

- (void)onMenuClose:(id)sender {
    (void)sender;
    [self closePin];
}

- (void)onMenuCloseAll:(id)sender {
    (void)sender;
    macos_pin_close_all(self.macContext);
}

- (void)closePin {
    if (editingPin == self) snip_core_cancel_capture();
    if ((_homeImage || !self.historySerial) && snip_core_history_mode() && !recall_ended) {
        NSRect b = _homeImage ? _homeFrame : self.frame;
        CGImageRef image = _homeImage ?: self.pinImage;
        NSString *caption = _homeImage ? _homeText : self.originalText;
        int w = (int)CGImageGetWidth(image), h = (int)CGImageGetHeight(image);
        recall_info info = {w,h,(int)round(NSMinX(b)),(int)round(NSMinY(b)),(int)round(NSWidth(b)),(int)round(NSHeight(b)),(uint32_t)caption.length,0};
        if (!remember_hdr(info, image) && recall_accept(info)) {
            uint32_t *px = pin_pixels(image, w, h, (snip_rect_t){0,0,w,h});
            if (info.text_units) {
                NSData *text = [caption dataUsingEncoding:NSUTF16LittleEndianStringEncoding];
                recall_push(info, px, text.bytes);
                free(px);
            } else recall_commit(info, px);
        }
    }
    [self.badgeTimer invalidate];
    NSMutableArray *pins = (__bridge NSMutableArray *)self.macContext->pin_windows;
    [self close];
    [pins removeObject:self];
    sync_pin_keys();
    self.macContext->pins_hidden = pins.count != 0;
    for (SnipPinPanel *pin in pins) {
        if (pin == editingPin || pin.visible) {
            self.macContext->pins_hidden = NO;
            break;
        }
    }
}

/* Transfer ownership of the decoded page to the existing content layer.
 * Keep the ordinary pin's original reference for Escape, never a second panel. */
- (void)displayPage:(CGImageRef)image text:(NSString *)text frame:(NSRect)frame serial:(recall_id)serial {
    CGImageRef old = self.pinImage;
    if (!self.historySerial && serial) {
        _homeImage = old;
        _homeText = self.originalText;
        _homeFrame = self.frame;
        _homeSize = self.baseSize;
        _homeZoom = self.zoomFactor;
        _homeFit = self.initialFit;
        _homeExpanded = self.expandedFrame;
        _homeExpandedZoom = self.expandedZoom;
    } else CGImageRelease(old);
    self.pinImage = image;
    self.originalText = text;
    self.historySerial = serial;
    _zoomFrame = NSZeroRect;
    self.zoomDelta = 0;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    macos_layer_image(self.contentView.layer, image);
    if (!NSEqualRects(frame, self.frame)) [self setFrame:frame display:NO];
    [CATransaction commit];
}

- (void)returnToPin {
    [self displayPage:_homeImage text:_homeText frame:_homeFrame serial:0];
    _homeImage = NULL;
    _homeText = nil;
    self.baseSize = _homeSize;
    self.zoomFactor = _homeZoom;
    self.initialFit = _homeFit;
    self.expandedFrame = _homeExpanded;
    self.expandedZoom = _homeExpandedZoom;
    _pageZoom = 0;
    _pageAnchor = (recall_anchor){0};
    [self.badgeTimer invalidate];
    self.zoomBadge.hidden = YES;
}

- (void)browseHistory:(int)direction {
    if (!snip_core_history_mode() || self == editingPin || NSEvent.pressedMouseButtons) return;
    [self showHistoryIndex:recall_page(self.historySerial, self.sourceSerial, direction)];
}

- (BOOL)showHistoryIndex:(int)i {
    if (i >= 0 && self.historySerial != recent[i].serial) {
        recall_item item = recent[i];
        NSString *text = nil;
        CGImageRef image;
        if (_homeImage && item.serial == self.sourceSerial) {
            image = CGImageRetain(_homeImage);
            text = _homeText;
        } else image = read_recent(&item, &text);
        if (!image) return NO;
        NSRect old = self.frame, work = (self.screen ?: NSScreen.mainScreen).visibleFrame;
        NSPoint mouse = NSEvent.mouseLocation;
        CGFloat scale = self.backingScaleFactor;
        NSSize size = NSMakeSize(item.info.width / scale, item.info.height / scale);
        if (!_pageZoom) _pageZoom = self.zoomFactor;
        recall_view view = recall_layout(&_pageAnchor,
            (recall_rect){NSMinX(old), -NSMaxY(old), NSWidth(old), NSHeight(old)},
            (recall_rect){NSMinX(work), -NSMaxY(work), NSWidth(work), NSHeight(work)},
            floor(mouse.x), floor(-mouse.y), size.width, size.height, _pageZoom);
        recall_rect r = view.frame;
        [self displayPage:image text:text frame:NSMakeRect(r.x, -r.y - r.h, r.w, r.h) serial:item.serial];
        self.baseSize = size;
        self.zoomFactor = view.zoom;
        self.initialFit = fmin(1, fmin(NSWidth(work) / size.width, NSHeight(work) / size.height));
        self.expandedZoom = 0;
        if (!self.keyWindow) [self makeKeyWindow];
    }
    unsigned count, pos = recall_badge(self.historySerial ?: self.sourceSerial, &count);
    [self showBadge:[NSString stringWithFormat:@"%u / %u", pos, count]];
    return YES;
}

- (BOOL)handleKey:(NSEvent *)event {
    uint32_t mods = SNIP_MOD_NONE;
    if (event.modifierFlags & NSEventModifierFlagShift) mods |= SNIP_MOD_SHIFT;
    if (event.modifierFlags & NSEventModifierFlagControl) mods |= SNIP_MOD_CTRL;
    if (event.modifierFlags & NSEventModifierFlagOption) mods |= SNIP_MOD_ALT;
    if (event.modifierFlags & NSEventModifierFlagCommand) mods |= SNIP_MOD_SUPER;
    uint32_t key = macos_pref_key(event.keyCode);
    uint32_t action = snip_core_pin_key(key, mods);
    int dir = snip_core_history_direction(key, mods);
    if (event.keyCode == kVK_Escape) {
        if (!event.isARepeat) {
            if (_homeImage) [self returnToPin];
            else [self closePin];
        }
    } else if (!mods && event.keyCode == kVK_Space && !event.isARepeat) [self onMenuEdit:nil];
    else if (dir) {
        [hovered_pin() ?: self browseHistory:dir];
    }
    else if (!mods && event.keyCode >= kVK_LeftArrow && event.keyCode <= kVK_UpArrow) {
        CGFloat step = 1.0 / self.backingScaleFactor;
        int dx = (event.keyCode == kVK_RightArrow) - (event.keyCode == kVK_LeftArrow);
        int dy = (event.keyCode == kVK_UpArrow) - (event.keyCode == kVK_DownArrow);
        [self setFrameOrigin:reachable_pin(NSOffsetRect(self.frame, dx * step, dy * step)).origin];
    } else if (action == 1) [self onMenuCopy:nil];
    else if (action == 2) [self onMenuSave:nil];
    else if (mods == SNIP_MOD_SUPER && event.keyCode == kVK_ANSI_W) [self closePin];
    else return NO;
    return YES;
}

- (BOOL)performKeyEquivalent:(NSEvent *)event {
    return [self handleKey:event] || [super performKeyEquivalent:event];
}

- (void)keyDown:(NSEvent *)event {
    if (![self handleKey:event]) [super keyDown:event];
}

@end

bool macos_pin_hotkey(snip_hotkey_t key) {
    if (![NSApp.keyWindow isKindOfClass:SnipPinPanel.class]) return false;
    SnipPinPanel *pin = (SnipPinPanel *)NSApp.keyWindow;
    switch (snip_core_pin_key(key.key, key.modifiers)) {
        case 1: [pin onMenuCopy:nil]; return true;
        case 2: [pin onMenuSave:nil]; return true;
        default: return false;
    }
}

/* Create and display a floating Pin panel from a CGImage at screen point frame. */
static bool create_pin_from_cgimage(macos_context_t *mac, CGImageRef img, NSRect pt_frame, CGFloat scale, NSScreen *fit_screen, NSString *sourceText) {
    if (img == NULL) return false;
    NSSize original = pt_frame.size;
    CGFloat zoom = 1.0;
    if (fit_screen && original.width > 0 && original.height > 0) {
        NSPoint mouse = NSEvent.mouseLocation;
        NSRect work = fit_screen.visibleFrame;
        zoom = fmin(1, 0.9 * fmin(work.size.width / original.width, work.size.height / original.height));
        CGFloat w = fmax(8, round(original.width * zoom * scale)) / scale;
        CGFloat h = fmax(8, round(original.height * zoom * scale)) / scale;
        pt_frame = NSMakeRect(fmax(NSMinX(work), fmin(NSMaxX(work) - w, mouse.x - w * 0.5)),
                              fmax(NSMinY(work), fmin(NSMaxY(work) - h, mouse.y - h * 0.5)), w, h);
    }
    /* AppKit expands fractional origins to integral window bounds. */
    pt_frame.origin.x = round(pt_frame.origin.x);
    pt_frame.origin.y = round(pt_frame.origin.y);
    SnipPinPanel *panel = [[SnipPinPanel alloc]
        initWithContentRect:pt_frame
                  styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                    backing:NSBackingStoreBuffered
                      defer:NO];
    snip_settings_t prefs = snip_core_settings();
    /* The default panel transition leaves the old window above the next
     * page in WindowServer hit tests after close or orderOut. */
    panel.animationBehavior = NSWindowAnimationBehaviorNone;
    panel.originalText = sourceText;
    panel.level = prefs.pin_top ? NSFloatingWindowLevel : NSNormalWindowLevel;
    panel.releasedWhenClosed = NO;
    panel.hidesOnDeactivate = NO;
    panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;
    panel.hasShadow = prefs.pin_shadow;
    panel.baseSize = original;
    panel.zoomFactor = zoom;
    panel.initialFit = (float)zoom;
    panel.pinImage = CGImageRetain(img);
    panel.macContext = mac;

    NSView *content = [[SnipPinView alloc] initWithFrame:NSMakeRect(0, 0, pt_frame.size.width, pt_frame.size.height)];
    content.wantsLayer = YES;
    macos_layer_image(content.layer, img);
    content.layer.contentsScale = scale;
    content.layer.borderWidth = prefs.pin_border ? 1.0 : 0;
    content.layer.borderColor = [NSColor colorWithRed:0.10 green:0.55 blue:1.0 alpha:0.65].CGColor;
    panel.contentView = content;

    if (mac->pin_windows == NULL) {
        mac->pin_windows = (__bridge_retained void *)[NSMutableArray array];
    }
    NSMutableArray *pins = (__bridge NSMutableArray *)mac->pin_windows;
    [pins addObject:panel];
    mac->pins_hidden = NO;
    [panel makeKeyAndOrderFront:nil];
    sync_pin_keys();
    return true;
}

/* Create a floating always-on-top pin window showing the captured BGRA image. */
static SnipPinPanel *latest_panel(macos_context_t *mac) {
    return [(__bridge NSArray *)mac->pin_windows lastObject];
}

static NSScreen *pin_screen(void) {
    NSPoint mouse = NSEvent.mouseLocation;
    for (NSScreen *s in NSScreen.screens) if (NSPointInRect(mouse, s.frame)) return s;
    return NSScreen.mainScreen;
}

static bool open_recent(macos_context_t *mac, unsigned index, bool restore) {
    if (!restore) {
        NSMutableArray<SnipPinPanel *> *pins = (__bridge NSMutableArray *)mac->pin_windows;
        for (NSUInteger i = pins.count; i-- > 0;) {
            SnipPinPanel *pin = pins[i];
            if (!pin.historySerial || !pin.visible || pin == editingPin) continue;
            if (![pin showHistoryIndex:(int)index]) return false;
            if (pin != pins.lastObject) {
                [pins removeObjectAtIndex:i];
                [pins addObject:pin];
            }
            [pin makeKeyAndOrderFront:nil];
            return true;
        }
    }
    recall_item item = recent[index];
    recall_info r = item.info;
    NSScreen *screen = pin_screen();
    if (!screen) return false;
    CGFloat scale = screen.backingScaleFactor;
    NSString *source = nil;
    CGImageRef img = read_recent(&item, &source);
    if (!img) return false;
    NSRect frame = NSMakeRect(r.x, r.y, r.width / scale, r.height / scale);
    bool ok = create_pin_from_cgimage(mac, img, frame, scale, restore ? nil : screen, source);
    CGImageRelease(img);
    if (!ok) return false;
    SnipPinPanel *panel = latest_panel(mac);
    if (restore) {
        panel.zoomFactor = panel.initialFit = (float)(r.view_w / NSWidth(frame));
        [panel setFrame:reachable_pin(NSMakeRect(r.x,r.y,r.view_w,r.view_h)) display:YES];
        if (index < recent_count && recent[index].serial == item.serial) recall_drop(index);
    } else {
        panel.historySerial = item.serial;
        unsigned count, pos = recall_badge(item.serial, &count);
        [panel showBadge:[NSString stringWithFormat:@"%u / %u", pos, count]];
    }
    return true;
}

unsigned macos_history_count(bool pins) {
    if (!snip_core_history_mode()) return 0;
    return recall_count(pins);
}

static CGImageRef current_crop(macos_context_t *mac, int w, int h) {
    CGImageRef img = mac->output_image;
    if (!img || mac->output_serial != snip_core_output_serial() ||
        CGImageGetWidth(img) != (size_t)w || CGImageGetHeight(img) != (size_t)h) return NULL;
    return img;
}

bool macos_history(void *ctx, int cmd, const uint32_t *pixels, int w, int h) {
    int op = cmd & ~REC_OWNED;
    if (op == REC_ADD || op == REC_ADD_PIN) {
        if (!pixels) return recall_frame(w, h);
        SnipPinPanel *pin = op == REC_ADD_PIN ? latest_panel(ctx) : nil;
        bool hdr;
        if (!pin && snip_core_cut_result(w, h)) {
            hdr = recall_frame(w, h);
        } else {
            CGImageRef source = pin ? pin.pinImage : current_crop(ctx, w, h);
            if (pin && (CGImageGetWidth(source) != (size_t)w || CGImageGetHeight(source) != (size_t)h)) return false;
            hdr = remember_hdr((recall_info){.width = w, .height = h}, source);
        }
        if (hdr && (cmd & REC_OWNED)) free((void *)pixels);
        bool ok = hdr || recall_command(cmd, pixels, w, h);
        if (ok && pin) pin.sourceSerial = recent[recent_count - 1].serial;
        return ok;
    }
    if (cmd != REC_RESTORE && cmd != REC_LATEST) return recall_command(cmd, pixels, w, h);
    int i = recall_find(cmd == REC_RESTORE, 0, -1);
    return i >= 0 && open_recent(ctx, (unsigned)i, cmd == REC_RESTORE);
}

bool macos_pin_action(macos_context_t *mac, int cmd) {
    if (cmd == 7 || cmd == 8) return macos_history(mac, cmd == 7 ? REC_RESTORE : REC_LATEST, NULL, 0, 0);
    SnipPinPanel *pin = latest_panel(mac);
    if (!pin || pin == editingPin) return false;
    switch (cmd) {
        case 1: return [pin copyPinImage];
        case 2: return [pin savePinImage];
        case 3:
            if (snip_core_is_capturing() || macos_long_active()) return false;
            return [pin beginPinEdit];
#if SNIP_HAS_OCR
        case 4:
            if (!snip_core_settings().ocr_enabled) return false;
            return [pin recognizePin];
#endif
        case 5: [pin onMenuReset:nil]; break;
        case 6: [pin closePin]; break;
        case 9: if (!pin.originalText) return false; return [pin copyPinText];
        case 10: [pin toggleThumbnail]; break;
        case 12: case 13: case 14: return [pin mergePins:cmd - 11];
        default: return false;
    }
    return true;
}

bool macos_pin_create(void *ctx,
                      int32_t display_index,
                      snip_rect_t frame,
                      const uint32_t *px,
                      int32_t w,
                      int32_t h,
                      int32_t stride) {
    return macos_pin_image(ctx, display_index, frame, px, w, h, stride,
                           display_index < 0 || h > frame.bottom - frame.top);
}

static CGContextRef pin_bitmap(CGImageRef source, int w, int h) {
    BOOL wide = !source || CGImageGetBitsPerComponent(source) > 8;
    CGColorSpaceRef space = source ? CGImageGetColorSpace(source) : NULL;
    return pin_context(space, wide, w, h);
}

static CGContextRef pin_context(CGColorSpaceRef space, BOOL wide, int w, int h) {
    CGColorSpaceRef cs = wide ? CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearSRGB) :
        space && CGColorSpaceGetModel(space) == kCGColorSpaceModelRGB ? CGColorSpaceRetain(space) :
        CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGBitmapInfo info = wide ? kCGBitmapByteOrder16Little | kCGImageAlphaPremultipliedLast | kCGBitmapFloatComponents :
                               kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst;
    CGContextRef dc = CGBitmapContextCreate(NULL, w, h, wide ? 16 : 8, (size_t)w * (wide ? 8 : 4), cs, info);
    CGColorSpaceRelease(cs);
    if (dc) CGContextSetBlendMode(dc, kCGBlendModeCopy);
    return dc;
}

static CGImageRef finish_bitmap(CGContextRef dc, CGImageRef source) {
    CGImageRef img = CGBitmapContextCreateImage(dc);
    CGContextRelease(dc);
    if (@available(macOS 15.0, *)) {
        if (img && (!source || CGImageGetContentHeadroom(source) > 1)) {
            CGImageRef tagged = CGImageCreateCopyWithContentHeadroom(macos_content_headroom(img), img);
            if (tagged) {
                CGImageRelease(img);
                img = tagged;
            }
        }
    }
    return img;
}

static bool macos_draw_marks(CGContextRef dc, int index, snip_rect_t frame, int w, int h) {
    uint32_t *marks = malloc((size_t)w * h * 4);
    if (!marks || !snip_core_pin_marks(index, frame, marks, w, h)) {
        free(marks);
        return false;
    }
    CGImageRef overlay = macos_take_bgra(marks, w, h);
    if (!overlay) return false;
    CGContextSetBlendMode(dc, kCGBlendModeNormal);
    CGContextDrawImage(dc, CGRectMake(0, 0, w, h), overlay);
    CGImageRelease(overlay);
    return true;
}

/* A subimage retains its whole display. Keep only the selected rows in
 * the pin and keep the display profile for wide-gamut SDR captures. */
CGImageRef macos_native_crop(macos_context_t *mac, int index, snip_rect_t frame, int w, int h) {
    if (index < 0) {
        // A cut has no display frame. Its source is the editor's reduced linear image.
        if (frame.right == frame.left ? !snip_core_cut_result(w, h) : !snip_core_spanning()) return NULL;
        if (snip_core_hdr_selection(index, frame) <= 0) return NULL;
        CGContextRef dc = pin_bitmap(NULL, w, h);
        if (!dc) return NULL;
        if (!snip_core_render_hdr_pin(index, frame, NULL, CGBitmapContextGetData(dc))) {
            CGContextRelease(dc);
            return NULL;
        }
        return finish_bitmap(dc, NULL);
    }
    if (index >= mac->display_count) return NULL;
    macos_display_slot_t *slot = &mac->slots[index];
    CGImageRef source = editingPin ? editingPin.pinImage : slot->captured_image;
    snip_point_t corners[4];
    BOOL rotated = !editingPin && snip_core_rotation(index, corners);
    if (!source || (!rotated && (frame.left < 0 || frame.top < 0 ||
        frame.right > slot->pixel_width || frame.bottom > slot->pixel_height))) return NULL;
    if (!editingPin && (w != frame.right - frame.left || h != frame.bottom - frame.top)) return NULL;
    BOOL plain = snip_core_plain_selection(index, frame);
    if (plain && (editingPin || (w == slot->pixel_width && h == slot->pixel_height))) return CGImageRetain(source);
    /* The shared BGRA image already has the right values for ordinary sRGB. */
    CGColorSpaceRef space = CGImageGetColorSpace(source);
    CFStringRef name = space ? CGColorSpaceGetName(space) : NULL;
    if (CGImageGetBitsPerComponent(source) == 8 && name && CFEqual(name, kCGColorSpaceSRGB) &&
        !(editingPin && snip_core_settings().hdr_output)) return NULL;
    CGContextRef dc = pin_bitmap(source, w, h);
    if (!dc) return NULL;
    CGRect bounds = CGRectMake(0, 0, w, h);
    if (rotated) {
        const uint16_t *pixels = macos_hdr_pixels(slot);
        if (!pixels || !snip_core_render_hdr_pin(index, frame, pixels, CGBitmapContextGetData(dc))) {
            CGContextRelease(dc);
            return NULL;
        }
    } else {
        CGImageRef crop = editingPin ? CGImageRetain(source) :
            CGImageCreateWithImageInRect(source, CGRectMake(frame.left, frame.top, w, h));
        if (!crop) { CGContextRelease(dc); return NULL; }
        CGContextDrawImage(dc, bounds, crop);
        CGImageRelease(crop);
        if (!plain && !macos_draw_marks(dc, index, frame, w, h)) {
            CGContextRelease(dc);
            return NULL;
        }
    }
    return finish_bitmap(dc, source);
}

CGImageRef macos_selection_image(macos_context_t *mac, int w, int h) {
    snip_rect_t frame;
    int index = snip_core_selection_frame(&frame);
    if (!mac || index < 0 || !editingPin) return NULL;
    return macos_native_crop(mac, index, frame, w, h);
}

bool macos_pin_image(macos_context_t *mac, int display_index, snip_rect_t frame, const uint32_t *px,
                     int w, int h, int stride, bool fit) {
    assert(mac != NULL);
    // Interactive command captures still supply the screen region for reporting.
    // Use the composed pixels for their pins too, never re-read the desktop.
    BOOL composed = snip_core_cut_result(w, h);
    if (composed) {
        display_index = -1;
        frame = (snip_rect_t){0};
        fit = true;
    }
    CGImageRef img = NULL;
    if (px && snip_core_has_transparency(px, w, h, stride))
        img = macos_create_cgimage_from_bgra(px, w, h, stride);
    if (!img) img = composed ? NULL : CGImageRetain(current_crop(mac, w, h));
    if (!img && (composed || !fit || editingPin)) img = macos_native_crop(mac, display_index, frame, w, h);
    if (!img) img = macos_create_cgimage_from_bgra(px, w, h, stride);
    if (!img) return false;

    if (display_index == 0 && editingPin) {
        BOOL same = CGImageGetWidth(editingPin.pinImage) == (size_t)w && CGImageGetHeight(editingPin.pinImage) == (size_t)h;
        if (same) [editingPin replaceImage:img];
        CGImageRelease(img);
        return same;
    }
    NSScreen *screen = display_index < 0 ? NSScreen.mainScreen : macos_capture_screen(mac, display_index);
    if (!screen) {
        CGImageRelease(img);
        return false;
    }
    CGFloat scale = screen.backingScaleFactor > 0.0 ? screen.backingScaleFactor : 1.0;
    CGFloat pt_w = (CGFloat)w / scale;
    CGFloat pt_h = (CGFloat)h / scale;
    CGFloat pt_x = screen.frame.origin.x + (CGFloat)frame.left / scale;
    CGFloat pt_y = screen.frame.origin.y + screen.frame.size.height - (CGFloat)frame.bottom / scale;

    bool ok = create_pin_from_cgimage(mac, img, NSMakeRect(pt_x, pt_y, pt_w, pt_h), scale, fit ? screen : nil, nil);
    CGImageRelease(img);
    return ok;
}

/* Lay out once at the work-area width. Only the displayed pin is scaled
 * to the screen. Copy, edit and save retain every line at native scale. */
static CGImageRef pin_text_card(NSString *text, CGFloat width, CGFloat scale) {
    if (!text.length) return NULL;
    if (text.length > 20000) {
        macos_notice(macos_label("Text too long to pin"));
        return NULL;
    }
    if (![text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) return NULL;
    NSDictionary *attrs = @{
        NSFontAttributeName: [NSFont systemFontOfSize:14],
        NSForegroundColorAttributeName: [NSColor colorWithWhite:0.12 alpha:1]
    };
    __attribute__((objc_precise_lifetime)) NSTextStorage *storage = [[NSTextStorage alloc] initWithString:text attributes:attrs];
    NSLayoutManager *layout = [NSLayoutManager new];
    NSTextContainer *box = [[NSTextContainer alloc] initWithContainerSize:NSMakeSize(MAX(240 / scale, width * 0.6), CGFLOAT_MAX)];
    box.lineFragmentPadding = 0;
    [layout addTextContainer:box];
    [storage addLayoutManager:layout];
    NSRange range = [layout glyphRangeForTextContainer:box];
    NSRect used = [layout usedRectForTextContainer:box];
    CGFloat w = ceil((NSWidth(used) + 20) * scale);
    CGFloat h = ceil((NSHeight(used) + 20) * scale);
    if (NSMaxRange(range) != layout.numberOfGlyphs || w > 16000 || h > 16000 || w * h > 32 * 1024 * 1024) {
        macos_notice(macos_label("Text too long to pin"));
        return NULL;
    }
    NSImage *card = [NSImage imageWithSize:NSMakeSize(w / scale, h / scale) flipped:YES drawingHandler:^BOOL(NSRect dst) {
        [NSColor.whiteColor setFill];
        NSRectFill(dst);
        [layout drawGlyphsForGlyphRange:range atPoint:NSMakePoint(10 - NSMinX(used), 10 - NSMinY(used))];
        return YES;
    }];
    NSAffineTransform *ctm = [NSAffineTransform transform];
    [ctm scaleBy:scale];
    return CGImageRetain([card CGImageForProposedRect:NULL context:nil hints:@{NSImageHintCTM: ctm}]);
}

/* Pin clipboard image or clipboard text card centered on the mouse cursor (F3). */
NSSize macos_pin_source(macos_context_t *mac, NSPasteboard *pb, NSURL *file) {
    NSScreen *screen = pin_screen();
    CGFloat scale = screen.backingScaleFactor > 0 ? screen.backingScaleFactor : 1;

    /* Finder supplies file URLs, sometimes alongside a thumbnail. */
    if (!file) file = [pb readObjectsForClasses:@[NSURL.class] options:@{
        NSPasteboardURLReadingFileURLsOnlyKey: @YES,
        NSPasteboardURLReadingContentsConformToTypesKey: @[UTTypeImage.identifier]
    }].firstObject;
    /* Prefer the original PNG over the compatibility TIFF on the same item. */
    NSData *png = file ? nil : [pb dataForType:NSPasteboardTypePNG];
    NSImage *ni = file ? [[NSImage alloc] initWithContentsOfURL:file] : png ? [[NSImage alloc] initWithData:png] : nil;
    if (!ni && pb) ni = [[NSImage alloc] initWithPasteboard:pb];
    CGImageRef cg = CGImageRetain([ni CGImageForProposedRect:NULL context:nil hints:nil]);
    /* Decode PQ once before display. Feeding it to the layer directly
     * introduces another transfer step on every trip through the desktop. */
    if (@available(macOS 15.0, *)) {
        if (cg && CGImageGetBitsPerComponent(cg) > 8 && CGImageGetContentHeadroom(cg) > 1 &&
            CGColorSpaceUsesITUR_2100TF(CGImageGetColorSpace(cg))) {
            int w = (int)CGImageGetWidth(cg), h = (int)CGImageGetHeight(cg);
            CGContextRef dc = pin_bitmap(cg, w, h);
            if (dc) {
                CGContextDrawImage(dc, CGRectMake(0, 0, w, h), cg);
                CGImageRef linear = finish_bitmap(dc, cg);
                if (linear) {
                    CGImageRelease(cg);
                    cg = linear;
                }
            }
        }
    }
    NSString *original = nil;
    if (!cg && pb && snip_core_settings().pin_text) {
        original = [pb stringForType:NSPasteboardTypeString];
        cg = pin_text_card(original, NSWidth(screen.visibleFrame), scale);
    }
    if (!cg) return NSZeroSize;
    NSSize size = NSMakeSize(CGImageGetWidth(cg), CGImageGetHeight(cg));
    bool ok = screen && create_pin_from_cgimage(mac, cg, NSMakeRect(0, 0, size.width / scale, size.height / scale), scale, screen, original);
    CGImageRelease(cg);
    return ok ? size : NSZeroSize;
}

static void pin_pasteboard(macos_context_t *mac, NSPasteboard *pb) {
    macos_pin_source(mac, pb, nil);
}

void macos_pin_clipboard(macos_context_t *mac) {
    pin_pasteboard(mac, NSPasteboard.generalPasteboard);
}

void macos_pin_close_all(macos_context_t *mac) {
    NSArray<SnipPinPanel *> *pins = (__bridge NSArray<SnipPinPanel *> *)mac->pin_windows;
    for (SnipPinPanel *p in [pins copy]) [p closePin];
}

/* Hide or restore all floating pin panels. */
void macos_pin_toggle_all(void *ctx) {
    assert(ctx != NULL);
    macos_context_t *mac = (macos_context_t *)ctx;
    NSMutableArray<NSPanel *> *pins = (__bridge NSMutableArray<NSPanel *> *)mac->pin_windows;
    mac->pins_hidden = pins.count && !mac->pins_hidden;
    for (NSPanel *p in pins) {
        if (mac->pins_hidden) [p orderOut:nil];
        else [p orderFrontRegardless];
    }
    sync_pin_keys();
}

/* Keep delayed notices tied to their own request. */
static NSPanel *g_notice;
static unsigned notice_id, notices_paused;

/* The core uses top-down desktop pixels, including mixed-scale displays.
 * Resolve the selection before an asynchronous job closes its overlay. */
static NSPoint notice_anchor(void) {
    snip_point_t pt;
    if (snip_core_selection_center(&pt)) {
        NSArray<NSScreen *> *screens = NSScreen.screens;
        snip_rect_t layout[SNIP_MAX_DISPLAYS];
        int count = macos_desktop_layout(screens, layout);
        for (int i = 0; i < count; i++) {
            snip_rect_t r = layout[i];
            if (pt.x < r.left || pt.x >= r.right || pt.y < r.top || pt.y >= r.bottom) continue;
            CGFloat scale = screens[i].backingScaleFactor;
            return NSMakePoint(NSMinX(screens[i].frame) + (pt.x - r.left) / scale,
                               NSMaxY(screens[i].frame) - (pt.y - r.top) / scale);
        }
    }
    return NSEvent.mouseLocation;
}

static NSColor *notice_gray(int value) {
    CGFloat v = value / 255.0;
    return [NSColor colorWithSRGBRed:v green:v blue:v alpha:1];
}

static void fade_notice(BOOL entering, void (^done)(void)) {
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion
            ? 0 : (entering ? NOTICE_IN : NOTICE_OUT) / 1000.0;
        context.timingFunction = entering
            ? [CAMediaTimingFunction functionWithControlPoints:1.f/3 :2.f/3 :2.f/3 :1]
            : [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
        [[g_notice animator] setAlphaValue:entering ? NOTICE_ALPHA / 255.0 : 0];
    } completionHandler:done];
}

static NSTextField *notice_line(NSString *text, BOOL detail, BOOL path) {
    NSTextField *label = [NSTextField labelWithString:text];
    label.font = [NSFont systemFontOfSize:detail ? NOTICE_DETAIL : NOTICE_TITLE];
    label.textColor = notice_gray(detail ? NOTICE_MUTED : NOTICE_FG);
    label.alignment = NSTextAlignmentCenter;
    label.usesSingleLineMode = YES;
    label.lineBreakMode = path ? NSLineBreakByTruncatingMiddle : NSLineBreakByTruncatingTail;
    [label sizeToFit];
    return label;
}

static void close_notice(void) {
    [g_notice close];
    g_notice = nil;
}

static void render_notice(NSPoint at, NSString *text, NSString *detail, BOOL corner) {
    close_notice();
    if (!text.length) return;
    NSScreen *screen = NSScreen.mainScreen;
    for (NSScreen *candidate in NSScreen.screens)
        if (NSMouseInRect(at, candidate.frame, NO)) { screen = candidate; break; }
    NSRect work = screen.visibleFrame;
    if (NSIsEmptyRect(work)) return;
    NSTextField *title = notice_line(text, NO, NO);
    NSTextField *body = nil;
    BOOL path = corner && detail.isAbsolutePath;
    if (detail.length) {
        if (!path && detail.length >= NOTICE_UNITS) {
            NSRange end = [detail rangeOfComposedCharacterSequenceAtIndex:NOTICE_UNITS - 1];
            detail = [detail substringToIndex:end.location];
        }
        detail = [[detail componentsSeparatedByCharactersInSet:NSCharacterSet.controlCharacterSet] componentsJoinedByString:@" "];
        if (detail.length) body = notice_line(detail, YES, path);
    }
    snip_size_t a = {ceil(NSWidth(title.frame)), ceil(NSHeight(title.frame))};
    snip_size_t b = {ceil(NSWidth(body.frame)), ceil(NSHeight(body.frame))};
    notice_box box = notice_layout((snip_rect_t){0, 0, NSWidth(work), NSHeight(work)},
        (snip_point_t){at.x - NSMinX(work), NSMaxY(work) - at.y}, 96, a, b, corner);
    NSRect frame = NSMakeRect(NSMinX(work) + box.x, NSMaxY(work) - box.y - box.h, box.w, box.h);
    g_notice = [[NSPanel alloc] initWithContentRect:frame
        styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
    g_notice.level = macos_dialog_active() ? NSNormalWindowLevel : NSStatusWindowLevel + 1;
    g_notice.animationBehavior = NSWindowAnimationBehaviorNone;
    g_notice.ignoresMouseEvents = YES;
    g_notice.hidesOnDeactivate = NO;
    g_notice.hasShadow = NO;
    g_notice.opaque = NO;
    g_notice.backgroundColor = NSColor.clearColor;
    NSView *view = g_notice.contentView;
    view.wantsLayer = YES;
    view.layer.backgroundColor = notice_gray(NOTICE_BG).CGColor;
    view.layer.cornerRadius = box.pad / 2;
    int inset = box.pad / 2, width = MAX(1, box.w - 2 * inset);
    title.frame = NSMakeRect(inset, box.h - inset - a.height, width, a.height);
    [view addSubview:title];
    if (body) {
        /* Middle truncation alone can remove the start of the filename. */
        if (path && b.width > width) {
            NSString *name = detail.lastPathComponent;
            NSString *folder = detail.stringByDeletingLastPathComponent.lastPathComponent;
            body.stringValue = [NSString stringWithFormat:@"…/%@/%@", folder, name];
            if (body.intrinsicContentSize.width > width)
                body.stringValue = [@"…/" stringByAppendingString:name];
        }
        body.frame = NSMakeRect(inset, box.h - box.body_top - b.height, width, b.height);
        [view addSubview:body];
    }
    g_notice.alphaValue = 0;
    [g_notice orderFrontRegardless];
    fade_notice(YES, nil);
}

static void timed_notice(NSPoint at, NSString *message, NSString *detail, notice_style style) {
    unsigned token = ++notice_id;
    render_notice(at, message, detail, style.corner);
    if (!g_notice || !style.ms) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, style.ms * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (token == notice_id && g_notice) fade_notice(NO, ^{
            if (token == notice_id) close_notice();
        });
    });
}

static void notice_at(NSPoint at, NSString *message, NSString *detail, notice_style style) {
    if (!notices_paused) timed_notice(at, message, detail, style);
}

void macos_command_notice(NSString *path, NSString *text) {
    notice_at(notice_anchor(), macos_label(path ? "Saved" : "Copied"), path ?: text,
              path ? notice_save(true) : notice_copy(true));
}

void macos_image_error(NSString *message) {
    notice_at(notice_anchor(), message, nil, (notice_style){false, NOTICE_IMAGE_ERROR_MS});
}

void macos_notice(NSString *message) {
    notice_at(notice_anchor(), message, nil, (notice_style){false, 2000});
}

#if SNIP_HAS_RECORD
void macos_record_notice(NSScreen *screen, NSString *message, NSString *path, BOOL warning) {
    NSRect frame = screen.frame;
    notice_at(NSMakePoint(NSMidX(frame), NSMidY(frame)), message, path, notice_record(warning));
}
#endif

#if SNIP_HAS_MCP
void macos_mcp_notice(NSString *caller) {
    // Keep client activity visible even while recording.
    timed_notice(notice_anchor(), macos_label("MCP request"), caller, notice_mcp());
}
#endif

/* A recording can outlive several nested captures. Clear a visible toast
 * and invalidate pending recognition notices before asking for pixels. */
void macos_pause_notices(BOOL pause) {
    if (pause) {
        notices_paused++;
        notice_id++;
        if (g_notice) {
            [g_notice orderOut:nil];
            close_notice();
            [CATransaction flush];
        }
    } else {
        assert(notices_paused > 0);
        notices_paused--;
    }
}

#if SNIP_HAS_OCR
static unsigned panel_notice;

void macos_translation_notice(void *ctx, const char *text, size_t len, uint32_t duration_ms) {
    if (!ctx || !snip_core_notices_enabled()) return;
    NSString *message = [[NSString alloc] initWithBytes:text length:len encoding:NSUTF8StringEncoding];
    notice_at(notice_anchor(), message, nil, (notice_style){true, duration_ms});
}

/* Copy the frame before returning to the overlay. Always deliver a callback
 * for an accepted request, even when its selection has since moved. */
bool macos_ocr_recognize_async(void *ctx,
                               const uint32_t *px,
                               int32_t w,
                               int32_t h,
                               int32_t stride,
                               snip_ocr_callback_t callback,
                               void *user_data) {
    if (!callback) return false;
    BOOL follows = snip_core_ocr_pending();
    BOOL notify = ctx && snip_core_notices_enabled();
    NSPoint at = notify ? notice_anchor() : NSZeroPoint;
    unsigned job = notify ? ++notice_id : 0;
    if (notify) {
        if (follows) panel_notice = job;
        close_notice();
    }
    unsigned engine = snip_core_ocr_options().engine;
    bool queued = macos_ocr_request(px, w, h, stride, ^(NSData *text) {
        unsigned copies = text_copies, attempts = copy_attempts;
        callback(text.length ? text.bytes : "", text.length, text.length != 0, user_data);
        if (!notify || job != notice_id) return;
        NSString *message = nil;
        if (!text) message = macos_label(engine == SNIP_OCR_UMI ? "Check the Umi-OCR service" :
                                           engine >= SNIP_OCR_SPACE ? "Check the OCR service and API key" :
                                           "Text recognition failed.");
        else if (!follows && !text.length) message = macos_label("No text recognized");
        else if (attempts != copy_attempts) {
            BOOL ok = copies != text_copies;
            NSString *preview = ok ? [[NSString alloc] initWithData:text encoding:NSUTF8StringEncoding] : nil;
            notice_at(at, macos_label(ok ? "Copied" : "Copy failed"), preview, notice_copy(ok));
            return;
        }
        notice_at(at, message, nil, (notice_style){false, 2200});
    });
    if (notify && queued) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 180 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            if (job == notice_id && !notices_paused) render_notice(at, macos_label("Recognizing text…"), nil, NO);
        });
    } else if (notify) macos_notice(macos_label("Text recognition failed."));
    return queued;
}

/* A selection panel and a standalone scroll result have independent lifetimes. */
@interface SnipOcrPanel : NSPanel {
    NSInteger _mode;
}
@property (nonatomic) BOOL followsSelection;
@property (nonatomic) NSPoint copyAnchor;
@property (nonatomic, strong) NSTextView *textView;
@property (nonatomic, copy) NSString *otherText;
@end

static SnipOcrPanel *g_ocr_panel, *g_ocr_result;

/* OCR can finish while a dialog is up. Always adjust the current windows. */
void macos_ocr_set_dialog(BOOL presenting) {
    NSWindowLevel level = presenting ? NSNormalWindowLevel : NSStatusWindowLevel + 1;
    g_ocr_panel.level = level;
    g_notice.level = level;
}

@implementation SnipOcrPanel
- (void)close {
    if (self.followsSelection) {
        self.followsSelection = NO;
        snip_core_ocr_dismiss();
    }
    [super close];
    if (self == g_ocr_panel) g_ocr_panel = nil;
    else if (self == g_ocr_result) g_ocr_result = nil;
}

- (BOOL)canBecomeKeyWindow { return YES; }

- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if (self.textView.hasMarkedText) return [super performKeyEquivalent:event];
    NSEventModifierFlags mods = event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagOption |
                                                       NSEventModifierFlagShift | NSEventModifierFlagControl);
    if (event.keyCode == kVK_Escape || (mods == NSEventModifierFlagCommand && event.keyCode == kVK_ANSI_W)) {
        [self close];
        return YES;
    }
    if (mods == NSEventModifierFlagCommand) {
        switch (event.keyCode) {
            case kVK_Return:
            case kVK_ANSI_KeypadEnter: [self onCopyAll:nil]; return YES;
            case kVK_ANSI_A: [self.textView selectAll:nil]; return YES;
            case kVK_ANSI_C: [self.textView copy:nil]; return YES;
            case kVK_ANSI_X: [self.textView cut:nil]; return YES;
            case kVK_ANSI_V: [self.textView pasteAsPlainText:nil]; return YES;
            case kVK_ANSI_Z: [self.textView.undoManager undo]; return YES;
        }
    }
    if (mods == (NSEventModifierFlagCommand | NSEventModifierFlagShift) && event.keyCode == kVK_ANSI_Z) {
        [self.textView.undoManager redo];
        return YES;
    }
    return [super performKeyEquivalent:event];
}

- (void)keyDown:(NSEvent *)event {
    if (event.keyCode == kVK_Escape) [self close];
    else [super keyDown:event];
}

/* Keep any edits when switching back to a representation. */
- (void)onMode:(NSSegmentedControl *)sender {
    if (_mode == sender.selectedSegment) return;
    _mode = sender.selectedSegment;
    NSString *old = [self.textView.string copy];
    self.textView.string = self.otherText;
    self.otherText = old;
    [self.textView.undoManager removeAllActions];
    [self.textView scrollRangeToVisible:NSMakeRange(0, 0)];
}

- (void)onCopyAll:(id)sender {
    (void)sender;
    NSString *s = self.textView.string;
    if (!self.textView.editable || !s.length) return;
    NSPoint at = self.copyAnchor;
    BOOL ok = copy_string(NSPasteboard.generalPasteboard, s);
    if (ok) {
        if (self.followsSelection) snip_core_ocr_copied();
        else [self close];
    }
    notice_at(at, macos_label(ok ? "Copied" : "Copy failed"), ok ? s : nil, notice_copy(ok));
}
@end

/* Keep the selection as first responder until the user clicks the panel. */
void macos_ocr_panel(void *ctx, int32_t display, snip_rect_t region, const char *text_utf8, size_t text_len) {
    if (!text_utf8) {
        /* Closing a selection must not cancel a new quick-copy request. */
        if (panel_notice && panel_notice == notice_id) macos_notice(nil);
        panel_notice = 0;
        g_ocr_panel.followsSelection = NO;
        [g_ocr_panel close];
        return;
    }
    macos_context_t *mac = ctx;
    if (display >= 0 && (!mac || display >= mac->display_count)) return;
    NSString *str = text_len ? [[NSString alloc] initWithBytes:text_utf8 length:text_len encoding:NSUTF8StringEncoding] :
        macos_label("No text recognized");
    if (str == nil) return;

    BOOL tabular = text_len && memchr(text_utf8, '\t', text_len);
    size_t capacity = text_len * 5 + 128;
    char *md_buf = tabular ? malloc(capacity) : NULL;
    NSString *md_str = str;
    if (md_buf != NULL) {
        size_t md_len = snip_core_ocr_to_markdown(text_utf8, text_len, md_buf, capacity);
        if (md_len > 0) {
            NSString *conv = [[NSString alloc] initWithBytes:md_buf length:md_len encoding:NSUTF8StringEncoding];
            if (conv != nil) md_str = conv;
        }
        free(md_buf);
    }

    if (display < 0) [g_ocr_result close];
    else {
        g_ocr_panel.followsSelection = NO;
        [g_ocr_panel close];
    }

    SnipOcrPanel *panel = [[SnipOcrPanel alloc]
        initWithContentRect:NSMakeRect(0, 0, 520, 340)
                  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
                    backing:NSBackingStoreBuffered
                      defer:NO];
    panel.title = macos_label("Text Recognition");
    panel.releasedWhenClosed = NO;
    panel.followsSelection = display >= 0;
    if (display < 0) panel.copyAnchor = notice_anchor();
    panel.level = NSFloatingWindowLevel;
    panel.contentMinSize = NSMakeSize(356, 150);
    panel.hidesOnDeactivate = NO;
    BOOL is_dark = snip_core_is_dark_theme();
    panel.appearance = [NSAppearance appearanceNamed:(is_dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua)];

    NSView *root = panel.contentView;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(14, 52, 492, 274)];
    scroll.hasVerticalScroller = YES;
    scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    scroll.borderType = NSBezelBorder;

    NSTextView *tv = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 490, 272)];
    tv.editable = text_len > 0;
    tv.allowsUndo = YES;
    tv.textContainerInset = NSMakeSize(6, 8);
    tv.verticallyResizable = YES;
    tv.maxSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
    tv.textContainer.containerSize = NSMakeSize(NSWidth(tv.bounds), CGFLOAT_MAX);
    tv.textContainer.widthTracksTextView = YES;
    tv.selectable = YES;
    tv.richText = NO;
    tv.font = [NSFont systemFontOfSize:13];
    /* AppKit default tabs are narrower than many recognized cells. Measure
     * each column in the displayed font, keeping the original TSV intact. */
    if (tabular) {
        CGFloat storage[64] = {0}, *widths = storage;
        NSDictionary *attrs = @{NSFontAttributeName: tv.font};
        [str enumerateLinesUsingBlock:^(NSString *line, BOOL *stop) {
            (void)stop;
            NSArray<NSString *> *cells = [line componentsSeparatedByString:@"\t"];
            for (NSUInteger i = 0; i + 1 < cells.count && i < 64; ++i)
                widths[i] = MAX(widths[i], ceil([cells[i] sizeWithAttributes:attrs].width) + 16);
        }];
        NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
        style.tabStops = @[];
        CGFloat x = 0;
        for (int i = 0; i < 64 && widths[i]; ++i) {
            x += widths[i];
            [style addTabStop:[[NSTextTab alloc] initWithTextAlignment:NSTextAlignmentLeft location:x options:@{}]];
        }
        tv.defaultParagraphStyle = style;
    }
    tv.string = str;
    tv.autoresizingMask = NSViewWidthSizable;
    scroll.documentView = tv;
    [root addSubview:scroll];
    panel.textView = tv;

    if (tabular && md_str != str) {
        panel.otherText = md_str;
        NSSegmentedControl *modes = [NSSegmentedControl segmentedControlWithLabels:@[macos_label("Table"), @"Markdown"]
            trackingMode:NSSegmentSwitchTrackingSelectOne target:panel action:@selector(onMode:)];
        modes.selectedSegment = 0;
        modes.frame = NSMakeRect(14, 12, 194, 30);
        [root addSubview:modes];
    }

    NSButton *copy_btn = [NSButton buttonWithTitle:macos_label("Copy") target:panel action:@selector(onCopyAll:)];
    copy_btn.bezelStyle = NSBezelStyleRounded;
    copy_btn.frame = NSMakeRect(396, 12, 110, 30);
    copy_btn.autoresizingMask = NSViewMinXMargin;
    [root addSubview:copy_btn];

    copy_btn.enabled = text_len > 0;
    if (display < 0) {
        g_ocr_result = panel;
        [panel center];
        [panel makeKeyAndOrderFront:nil];
        [NSApp activateIgnoringOtherApps:YES];
        return;
    }

    g_ocr_panel = panel;
    macos_display_slot_t *slot = &mac->slots[display];
    NSRect frame = slot->screen.frame, work = slot->screen.visibleFrame;
    CGFloat scale = MAX(slot->scale_factor, 1);
    NSRect box = NSMakeRect(NSMinX(frame) + region.left / scale, NSMaxY(frame) - region.bottom / scale,
                            (region.right - region.left) / scale, (region.bottom - region.top) / scale);
    panel.copyAnchor = NSMakePoint(NSMidX(box), NSMidY(box));
    CGFloat room = MAX(NSMinX(box) - NSMinX(work), NSMaxX(work) - NSMaxX(box)) - 12;
    if (room >= panel.contentMinSize.width && room < NSWidth(panel.frame))
        [panel setContentSize:NSMakeSize(room, NSHeight(root.bounds))];
    NSRect bounds = panel.frame;
    CGFloat x = NSMaxX(box) + 12, y = NSMaxY(box) - NSHeight(bounds);
    if (x + NSWidth(bounds) > NSMaxX(work)) {
        x = NSMinX(box) - NSWidth(bounds) - 12;
        if (x < NSMinX(work)) {
            x = NSMinX(box);
            y = NSMinY(box) - NSHeight(bounds) - 96;
            if (y < NSMinY(work)) y = NSMaxY(box) + 48;
        }
    }
    x = MAX(NSMinX(work), MIN(x, NSMaxX(work) - NSWidth(bounds)));
    y = MAX(NSMinY(work), MIN(y, NSMaxY(work) - NSHeight(bounds)));
    [panel setFrameOrigin:NSMakePoint(x, y)];
    panel.level = macos_dialog_active() ? NSNormalWindowLevel : NSStatusWindowLevel + 1;
    [panel orderFront:nil];
}

void macos_ocr_show_result(void *ctx, const char *text, size_t len) {
    macos_ocr_panel(ctx, -1, (snip_rect_t){0}, text, len);
}
#endif

/* Feed only changed ScreenCaptureKit frames. The optional auto scroll timer
 * drives wheel events, never screen reads. */
@interface SnipLongCaptureView : SnipFloatingBar <SCStreamOutput, SCStreamDelegate> {
    SCStream *_stream;
    dispatch_queue_t _samples;
    NSPanel *_guide, *_preview, *_panel;
    NSScreen *_screen;
    NSRect _area, _screenFrame;
    snip_rect_t _region;
    snip_long_bar_t _bar;
    int32_t _display, _w, _h, _tw, _th;
    CGFloat _scale;
    uint32_t *_scratch;
    BOOL _busy, _started, _submitPending;
    uint8_t _untimedLeft;
    uint64_t _dialogOpened, _dialogClosed, _lastDisplay;
    CVPixelBufferRef _lateFrame;
    EventHotKeyRef _keys[3];
    NSTimer *_wheel;
    NSInteger _windowID;
    CGRect _windowFrame;
    pid_t _pid;
    int _lastPosition, _misses;
}
@property (nonatomic, assign) macos_context_t *macContext;
- (void)begin:(NSScreen *)screen display:(int32_t)display region:(snip_rect_t)region;
- (void)command:(int)action;
- (void)acceptFrame:(CVPixelBufferRef)frame;
- (void)receiveSample:(CMSampleBufferRef)sample;
- (void)streamFailed:(NSError *)error;
@end

static SnipLongCaptureView *g_long;
static UInt32 long_key_base;
enum { LONG_ESCAPE = SNIP_LONG_AUTO + 1, LONG_QUEUE_DEPTH = 3 };

static NSPanel *long_panel(NSRect rect) {
    NSPanel *panel = [[NSPanel alloc] initWithContentRect:rect
        styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
    panel.level = NSFloatingWindowLevel;
    panel.releasedWhenClosed = NO;
    panel.hidesOnDeactivate = NO;
    panel.collectionBehavior = NSWindowCollectionBehaviorFullScreenAuxiliary;
    panel.ignoresMouseEvents = YES;
    panel.opaque = NO;
    panel.hasShadow = NO;
    panel.backgroundColor = NSColor.clearColor;
    panel.contentView.wantsLayer = YES;
    return panel;
}

@implementation SnipLongCaptureView

- (BOOL)ownsHotkeys {
    if (snip_core_prefs_recording_key()) return NO;
    pid_t active = NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
    return active == getpid() || (active > 0 && active == _pid);
}

- (void)hotkeys:(BOOL)enable {
    if (enable) {
        enable = [self ownsHotkeys];
        if (!enable && _wheel) [self stopAuto];
    }
    snip_hotkey_t save = enable ? snip_core_save_shortcut() : (snip_hotkey_t){0};
    if (save.modifiers & SNIP_MOD_CTRL)
        save.modifiers = (save.modifiers & ~SNIP_MOD_CTRL) | SNIP_MOD_SUPER;
    const int codes[] = {kVK_Escape, kVK_Return, macos_hotkey_code(save.key)};
    /* A queued Carbon event can outlive the window that registered it. */
    long_key_base += 3;
    for (int i = 0; i < 3; i++) {
        if (_keys[i]) UnregisterEventHotKey(_keys[i]);
        _keys[i] = NULL;
        EventHotKeyID key = {'SNLN', long_key_base + i};
        if (i == 2) macos_reserve_long_save(codes[i] < 0 ? (snip_hotkey_t){0} : save, key.id);
        if (!enable || codes[i] < 0) continue;
        UInt32 mods = i == 2 ? macos_hotkey_modifiers(save.modifiers) : 0;
        if (RegisterEventHotKey(codes[i], mods, key, GetApplicationEventTarget(), 0, &_keys[i]) != noErr) {
            _keys[i] = NULL;
            if (i == 2) macos_reserve_long_save((snip_hotkey_t){0}, 0);
        }
    }
}

- (void)hotkey:(UInt32)token {
    const int actions[] = {LONG_ESCAPE, SNIP_LONG_COPY, SNIP_LONG_SAVE};
    UInt32 slot = token - long_key_base;
    /* The workspace switch notification can arrive after the key. */
    if (slot < 3 && _keys[slot] && !macos_dialog_active() && [self ownsHotkeys]) [self command:actions[slot]];
}

- (void)stopAuto {
    [_wheel invalidate];
    _wheel = nil;
    if (_bar.automatic == 2) _bar.automatic = 1;
    self.needsDisplay = YES;
}

/* Do not take Return, Escape or Save away from an unrelated application. */
- (void)appChanged:(NSNotification *)note {
    (void)note;
    if (!_started || _busy || _submitPending || self != g_long || macos_dialog_active()) return;
    [self hotkeys:YES];
}

- (void)stopStream {
    SCStream *stream = _stream;
    _stream = nil;
    [stream removeStreamOutput:self type:SCStreamOutputTypeScreen error:NULL];
    [stream stopCaptureWithCompletionHandler:nil];
}

- (NSPoint)scrollPoint {
    return NSMakePoint(NSMidX(_area), NSMinY(_area) + NSHeight(_area) / 3);
}

/* The display stream excludes our panels. Ignore them when identifying
 * the underlying window, but never send wheel events through a panel. */
- (NSInteger)sourceWindow {
    NSPoint p = [self scrollPoint];
    NSInteger n = [NSWindow windowNumberAtPoint:p belowWindowWithWindowNumber:0];
    while (n > 0 && [NSApp windowWithWindowNumber:n]) {
        NSInteger next = [NSWindow windowNumberAtPoint:p belowWindowWithWindowNumber:n];
        if (next == n) return 0;
        n = next;
    }
    return n;
}

/* Query only the original window, in WindowServer points on both reads. */
static pid_t long_window_owner(NSInteger number, CGRect *frame) {
    if (number <= 0) return 0;
    NSArray *list = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow, (CGWindowID)number));
    NSDictionary *info = list.firstObject;
    NSDictionary *bounds = info[(__bridge NSString *)kCGWindowBounds];
    if (!bounds || [info[(__bridge NSString *)kCGWindowLayer] intValue] != 0 ||
        !CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)bounds, frame)) return 0;
    return [info[(__bridge NSString *)kCGWindowOwnerPID] intValue];
}

/* The source identity and frame are immutable once the stream starts. */
- (BOOL)sameSource {
    if (!_pid) return YES;
    CGRect frame;
    return long_window_owner(_windowID, &frame) == _pid && CGRectEqualToRect(frame, _windowFrame);
}

- (BOOL)sourceVisible {
    if (!_pid || [self sourceWindow] == _windowID) return YES;
    /* A temporary obstruction can clear. Keep the last complete rows
     * available to export even if the interrupted paint never finishes. */
    if (!_started) [self streamFailed:nil];
    else {
        if (_wheel) [self stopAuto];
        if (_bar.partial) {
            snip_core_stitch_detach();
            _bar.partial = false;
            self.needsDisplay = YES;
        }
    }
    return NO;
}

/* Never move the pointer or scroll a different window after a task switch. */
- (void)scrollStep:(NSTimer *)timer {
    if (timer != _wheel || !_stream) return;
    if (![self sameSource]) return [self streamFailed:nil];
    if (![self sourceVisible] || _bar.partial) return;
    NSPoint p = [self scrollPoint];
    pid_t active = NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
    _misses = _lastPosition == _bar.position ? _misses + 1 : 0;
    _lastPosition = _bar.position;
    if (_misses >= 2 || _bar.lost || _bar.full || (active != _pid && active != getpid()) ||
        [NSWindow windowNumberAtPoint:p belowWindowWithWindowNumber:0] != _windowID ||
        !macos_has_accessibility_permission()) {
        [self stopAuto];
        if (_misses >= 2 && _bar.rows == _h) _bar.automatic = 3;
        _bar.hover = 0;
        return;
    }
    int step = MIN(240, NSHeight(_area) / 3);
    CGEventRef event = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 1, -step);
    if (!event) return [self stopAuto];
    CGEventSetLocation(event, CGPointMake(p.x, NSMaxY(NSScreen.screens.firstObject.frame) - p.y));
    CGEventSetFlags(event, 0);
    CGEventPost(kCGSessionEventTap, event);
    CFRelease(event);
}

static BOOL edit_stitch(macos_context_t *mac, int32_t display) {
    NSScreen *screen = macos_capture_screen(mac, display) ?: NSScreen.mainScreen;
    if (!screen) return NO;
    int width = (int)llround(NSWidth(screen.frame) * screen.backingScaleFactor);
    int height = (int)llround(NSHeight(screen.frame) * screen.backingScaleFactor);
    stitchPixels = snip_core_stitch_source(width, height, &editingFrame, &stitchSize);
    if (!stitchPixels) return NO;
    editingScreen = screen;
    if (!snip_core_stitch_finish(SNIP_LONG_EDIT - 1, display, editingFrame)) {
        macos_pin_edit_end();
        return NO;
    }
    track_pin(&mac->slots[0]);
    return YES;
}

- (void)beginDialog {
    /* Keep the gap between two dialogs even when no sample arrived in it. */
    _lastDisplay = MAX(_lastDisplay, _dialogClosed);
    _dialogOpened = mach_absolute_time();
    _dialogClosed = 0;
}

- (void)resumeCapture {
    _busy = NO;
    if (_dialogOpened && !_dialogClosed) {
        _dialogClosed = mach_absolute_time();
        _untimedLeft = LONG_QUEUE_DEPTH;
        CVPixelBufferRef frame = _lateFrame;
        _lateFrame = NULL;
        if (frame) {
            if (!_stream || [self sourceVisible]) [self acceptFrame:frame];
            CVPixelBufferRelease(frame);
        }
    }
    if (self == g_long) [self hotkeys:YES];
}

- (void)closeFrom:(snip_exit_source_t)source {
    if (_busy || _submitPending || g_long != self) return;
    _busy = YES;
    [self stopAuto];
    [self hotkeys:NO];
    [self beginDialog];
    BOOL leave = snip_core_stitch_can_leave(source);
    _busy = NO;
    if (leave) [self command:SNIP_LONG_CANCEL];
    else [self resumeCapture];
}

- (void)command:(int)action {
    if (!action || _busy || g_long != self || (_submitPending && action != SNIP_LONG_CANCEL)) return;
    if (action == LONG_ESCAPE) return [self closeFrom:SNIP_EXIT_ESC];
    if (action == SNIP_LONG_AUTO) {
        if (_wheel) return [self stopAuto];
        if (!_bar.automatic || _bar.lost || _bar.full) return;
        _bar.automatic = 2;
        _lastPosition = -1;
        _misses = 0;
        _wheel = [NSTimer scheduledTimerWithTimeInterval:0.65 target:self
            selector:@selector(scrollStep:) userInfo:nil repeats:YES];
        self.needsDisplay = YES;
        return;
    }
    [self stopAuto];
    [self hotkeys:NO];
    /* Drain the samples already submitted, without waiting for a new frame. */
    if (action != SNIP_LONG_CANCEL && _stream) {
        _submitPending = YES;
        dispatch_async(_samples, ^{
            dispatch_async(dispatch_get_main_queue(), ^{
                if (g_long == self && self->_submitPending) [self finishLong:action];
            });
        });
    } else [self finishLong:action];
}

- (void)finishLong:(int)action {
    _submitPending = NO;
    _busy = YES;
    if (action != SNIP_LONG_CANCEL) {
        if (_bar.partial && [self sourceVisible]) return [self resumeCapture];
        if (action == SNIP_LONG_SAVE) [self beginDialog];
        [_panel orderOut:nil];
        BOOL done = action == SNIP_LONG_EDIT ? edit_stitch(_macContext, _display) :
            snip_core_stitch_finish(action - 1, _display, _region);
        if (!done) {
            [_panel orderFrontRegardless];
            [self resumeCapture];
            return;
        }
    }
    /* Disconnecting a display during a save must not drop a pending retry. */
    if (_lateFrame) CVPixelBufferRelease(_lateFrame);
    _lateFrame = NULL;
    [self stopStream];
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    [_guide close];
    [_preview close];
    [_panel close];
    _panel.contentView = nil;
    _panel = nil;
    free(_scratch);
    _scratch = NULL;
    snip_core_stitch_cancel();
    g_long = nil;
#if SNIP_HAS_RECORD
    if (macos_pause_shortcut) macos_pause_shortcut(true);
#endif
}

- (NSCursor *)barCursorAt:(NSPoint)p {
    int hit = p.x < 0 ? 0 : snip_core_stitch_bar(&_bar, (int)floor(p.x * _scale), (int)floor(p.y * _scale), NULL);
    if (hit != _bar.hover) {
        _bar.hover = hit;
        self.needsDisplay = YES;
    }
    return hit ? NSCursor.pointingHandCursor : NSCursor.arrowCursor;
}

- (void)mouseDown:(NSEvent *)event {
    _bar.down = 0;
    if ([self beginBarDrag:event background:NO]) return;
    [self mouseMoved:event];
    _bar.down = _bar.hover;
    self.needsDisplay = YES;
}

- (void)mouseUp:(NSEvent *)event {
    if ([self endBarDrag:event]) return;
    [self mouseMoved:event];
    int action = _bar.down;
    _bar.down = 0;
    self.needsDisplay = YES;
    if (!action || _bar.hover != action) return;
    if (action == SNIP_LONG_CANCEL) [self closeFrom:SNIP_EXIT_CLOSE];
    else [self command:action];
}

- (void)drawRect:(NSRect)dirty {
    (void)dirty;
    if (_busy || !_scratch) return;
    snip_core_stitch_bar(&_bar, -1, -1, _scratch);
    CGImageRef img = macos_create_cgimage_from_bgra(_scratch, _bar.width, _bar.height, _bar.width);
    if (!img) return;
    CGContextRef dc = NSGraphicsContext.currentContext.CGContext;
    CGContextSaveGState(dc);
    CGContextTranslateCTM(dc, 0, NSHeight(self.bounds));
    CGContextScaleCTM(dc, 1, -1);
    CGContextDrawImage(dc, self.bounds, img);
    CGContextRestoreGState(dc);
    CGImageRelease(img);
}

- (void)refreshPreview {
    if (!_preview || !snip_core_stitch_preview(_scratch, _tw, _th)) return;
    CGImageRef img = macos_create_cgimage_from_bgra(_scratch, _tw, _th, _tw);
    if (!img) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _preview.contentView.layer.contents = (__bridge id)img;
    [CATransaction commit];
    CGImageRelease(img);
}

- (BOOL)present {
    NSRect work = _screen.visibleFrame;
    _bar.scale = (float)fmin(_scale, NSWidth(work) * _scale / 462.0);
    snip_core_stitch_bar(&_bar, -1, -1, NULL);
    CGFloat w = _bar.width / _scale, h = _bar.height / _scale;
    CGFloat x = fmax(NSMinX(work), fmin(NSMaxX(_area) - w, NSMaxX(work) - w));
    CGFloat y = NSMinY(_area) - h - 8;
    if (y < NSMinY(work)) y = NSMaxY(_area) + 8;
    if (y + h > NSMaxY(work)) y = NSMinY(work) + 8;

    _guide = long_panel(NSInsetRect(_area, -2, -2));
    _guide.contentView.layer.borderWidth = 2;
    _guide.contentView.layer.borderColor = [NSColor colorWithRed:0.10 green:0.55 blue:1 alpha:1].CGColor;
    _panel = long_panel(NSMakeRect(x, y, w, h));
    _panel.ignoresMouseEvents = NO;
    _panel.acceptsMouseMovedEvents = YES;
    _panel.level = NSFloatingWindowLevel + 1;
    _panel.contentView = self;

    CGFloat room = fmax(NSMaxX(work) - NSMaxX(_area), NSMinX(_area) - NSMinX(work));
    CGFloat tw = fmin(132, room - 16);
    CGFloat tx = NSMaxX(_area) + tw + 8 <= NSMaxX(work) ? NSMaxX(_area) + 8 : NSMinX(_area) - tw - 8;
    NSRect strip = NSMakeRect(tx, NSMinY(_area), tw, NSHeight(_area));
    if (tw >= 48 && NSHeight(strip) >= 48 && !NSIntersectsRect(strip, _panel.frame)) {
        _tw = (int32_t)llround(tw * _scale);
        _th = _h;
        _preview = long_panel(strip);
    }
    _scratch = malloc(MAX((size_t)_bar.width * _bar.height, (size_t)_tw * _th) * 4);
    if (!_scratch) return NO;
    [_guide orderFrontRegardless];
    [_preview orderFrontRegardless];
    [_panel orderFrontRegardless];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(appChanged:)
        name:NSWorkspaceDidActivateApplicationNotification object:nil];
    [self hotkeys:YES];
    if (_bar.automatic && snip_core_settings().auto_scroll &&
        NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier == _pid)
        [self command:SNIP_LONG_AUTO];
    return YES;
}

- (void)stream:(SCStream *)stream didOutputSampleBuffer:(CMSampleBufferRef)sample ofType:(SCStreamOutputType)type {
    if (type != SCStreamOutputTypeScreen || !CMSampleBufferDataIsReady(sample)) return;
    CFArrayRef info = CMSampleBufferGetSampleAttachmentsArray(sample, false);
    if (info && CFArrayGetCount(info)) {
        NSDictionary *item = (__bridge NSDictionary *)CFArrayGetValueAtIndex(info, 0);
        NSInteger status = [item[SCStreamFrameInfoStatus] integerValue];
        if (status != SCFrameStatusComplete && status != SCFrameStatusStarted) return;
    }
    /* WindowServer queries stay off the UI thread. Only the main queue
     * owns AppKit state and the stitcher. The stream bounds frames in flight. */
    BOOL valid = [self sameSource];
    CFRetain(sample);
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self == g_long && stream == self->_stream && !self->_bar.full) {
            if (valid) [self receiveSample:sample];
            else [self streamFailed:nil];
        }
        CFRelease(sample);
    });
}

- (void)receiveSample:(CMSampleBufferRef)sample {
    if (_busy && (!_dialogOpened || _dialogClosed)) return;
    CVPixelBufferRef frame = CMSampleBufferGetImageBuffer(sample);
    if (!frame || CVPixelBufferGetWidth(frame) != (size_t)_w || CVPixelBufferGetHeight(frame) != (size_t)_h ||
        CVPixelBufferGetPixelFormatType(frame) != kCVPixelFormatType_32BGRA) return;
    /* A modal run loop can deliver an older frame while the output owns
     * the canvas. Ignore panel frames even if delivered after cancellation. */
    if (_dialogOpened) {
        CFArrayRef info = CMSampleBufferGetSampleAttachmentsArray(sample, false);
        NSDictionary *item = info && CFArrayGetCount(info) ? (__bridge NSDictionary *)CFArrayGetValueAtIndex(info, 0) : nil;
        uint64_t shown = [item[SCStreamFrameInfoDisplayTime] unsignedLongLongValue];
        if (!shown) {
            CMTime pts = CMSampleBufferGetPresentationTimeStamp(sample);
            if (CMTIME_IS_NUMERIC(pts) && pts.value > 0) shown = CMClockConvertHostTimeToSystemUnits(pts);
        }
        if (!shown) {
            /* With neither clock, discard a full queue after dismissal. */
            if (_busy) return;
            if (_untimedLeft) { --_untimedLeft; return; }
            shown = mach_absolute_time();
        }
        if (shown <= _lastDisplay) return;
        if (_busy) {
            if (shown < _dialogOpened) {
                _lastDisplay = shown;
                if (_lateFrame) CVPixelBufferRelease(_lateFrame);
                _lateFrame = CVPixelBufferRetain(frame);
            }
            return;
        }
        if (shown >= _dialogOpened && shown <= _dialogClosed) return;
        _lastDisplay = shown;
    }
    if ([self sourceVisible]) [self acceptFrame:frame];
}

- (void)acceptFrame:(CVPixelBufferRef)frame {
    if (CVPixelBufferLockBaseAddress(frame, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) return;
    const uint32_t *px = CVPixelBufferGetBaseAddress(frame);
    int32_t stride = (int32_t)(CVPixelBufferGetBytesPerRow(frame) / 4);
    bool ok = _started ? snip_core_stitch_feed(px, stride) > 0 : snip_core_stitch_begin(_w, _h, px, stride);
    CVPixelBufferUnlockBaseAddress(frame, kCVPixelBufferLock_ReadOnly);
    if (!ok || (!_started && ![self present])) {
        [self command:SNIP_LONG_CANCEL];
        return;
    }
    /* A queued frame can finish a row after disconnect, but no more
     * frames can follow it if the display vanished during a dialog. */
    if (!_stream) snip_core_stitch_detach();
    snip_long_bar_t old = _bar;
    snip_core_stitch_bar(&_bar, -1, -1, NULL);
    if (_wheel && (_bar.lost || _bar.full || (_started && _lastPosition < 0 && old.rows != _bar.rows))) [self stopAuto];
    if (_bar.full) [self stopStream];
    if (!_started || _bar.position != old.position || _bar.rows != old.rows || _bar.paint_revision != old.paint_revision) [self refreshPreview];
    if (!_started || _bar.rows != old.rows || _bar.lost != old.lost || _bar.full != old.full || _bar.partial != old.partial) self.needsDisplay = YES;
    _started = YES;
}

- (void)streamFailed:(NSError *)error {
    if (self != g_long) return;
    [self stopAuto];
    [self stopStream];
    _bar.automatic = 0;
    _bar.hover = 0;
    /* A disconnected display must not destroy an already stitched capture. */
    snip_core_stitch_detach();
    _bar.partial = false;
    self.needsDisplay = YES;
    [_guide orderOut:nil];
    [_preview orderOut:nil];
    [_panel center];
    if (_busy || _submitPending) return;
    _busy = YES;
    [self hotkeys:NO];
    notice_at(notice_anchor(), macos_label("Scrolling capture stopped"),
        _started ? macos_label("You can still copy or save the captured image.") : error.localizedDescription, (notice_style){false, 4000});
    if (self != g_long) return;
    _busy = NO;
    if (_started) [self hotkeys:YES];
    else [self command:SNIP_LONG_CANCEL];
}

- (void)displayChanged {
    if (_screen && macos_media_screen_changed(_screen, _screenFrame, _scale)) {
        _screen = nil;
        _display = -1;
        [self streamFailed:nil];
    }
}

- (void)stream:(SCStream *)stream didStopWithError:(NSError *)error {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_stream == stream) [self streamFailed:error];
    });
}

- (void)startStream:(SCShareableContent *)content error:(NSError *)error {
    if (self != g_long || !_screen) return;
    CGDirectDisplayID sid = [_screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
    SCDisplay *target = nil;
    for (SCDisplay *display in content.displays) if (display.displayID == sid) target = display;
    if (!target) {
        [self streamFailed:error];
        return;
    }
    if (_pid > 0 && _pid != getpid() && macos_has_accessibility_permission()) _bar.automatic = 1;
    NSMutableArray *exclude = [NSMutableArray array];
    for (SCRunningApplication *app in content.applications) if (app.processID == getpid()) [exclude addObject:app];
    SCContentFilter *filter = [[SCContentFilter alloc] initWithDisplay:target excludingApplications:exclude exceptingWindows:@[]];
    SCStreamConfiguration *cfg = [[SCStreamConfiguration alloc] init];
    cfg.width = _w;
    cfg.height = _h;
    cfg.sourceRect = CGRectMake(_region.left / _scale, _region.top / _scale, _w / _scale, _h / _scale);
    cfg.pixelFormat = kCVPixelFormatType_32BGRA;
    cfg.colorSpaceName = kCGColorSpaceSRGB;
    cfg.showsCursor = NO;
    cfg.minimumFrameInterval = CMTimeMake(1, 30);
    cfg.queueDepth = LONG_QUEUE_DEPTH;
    _stream = [[SCStream alloc] initWithFilter:filter configuration:cfg delegate:self];
    _samples = dispatch_queue_create("sniplite.scroll", DISPATCH_QUEUE_SERIAL);
    if (![_stream addStreamOutput:self type:SCStreamOutputTypeScreen sampleHandlerQueue:_samples error:&error]) {
        [self streamFailed:error];
        return;
    }
    [_stream startCaptureWithCompletionHandler:^(NSError *error) {
        if (error) dispatch_async(dispatch_get_main_queue(), ^{ if (self->_stream) [self streamFailed:error]; });
    }];
}

- (void)begin:(NSScreen *)screen display:(int32_t)display region:(snip_rect_t)region {
    _screen = screen;
    _screenFrame = screen.frame;
    _display = display;
    _region = region;
    _w = region.right - region.left;
    _h = region.bottom - region.top;
    _scale = fmax(1, screen.backingScaleFactor);
    _area = NSMakeRect(NSMinX(screen.frame) + region.left / _scale, NSMaxY(screen.frame) - region.bottom / _scale,
                       _w / _scale, _h / _scale);
    _windowID = [self sourceWindow];
    _pid = long_window_owner(_windowID, &_windowFrame);
    [SCShareableContent getShareableContentExcludingDesktopWindows:NO onScreenWindowsOnly:YES
        completionHandler:^(SCShareableContent *content, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{ [self startStream:content error:error]; });
        }];
}
@end

bool macos_long_active(void) {
    return g_long != nil;
}

void macos_refresh_long_keys(void) {
    [g_long appChanged:nil];
}

void macos_long_hotkey(uint32_t token) {
    [g_long hotkey:token];
}

void macos_long_cancel(void) {
    [g_long command:SNIP_LONG_CANCEL];
}

void macos_media_display_changed(void) {
#if SNIP_HAS_RECORD
    macos_record_display_changed();
#endif
    [g_long displayChanged];
}

bool macos_long_capture_start(void *ctx, int32_t display_index, snip_rect_t region) {
    NSScreen *screen = macos_capture_screen(ctx, display_index);
    if (g_long || !screen || region.right - region.left < 16 || region.bottom - region.top < 16) return false;
    g_long = [[SnipLongCaptureView alloc] initWithFrame:NSZeroRect];
#if SNIP_HAS_RECORD
    if (macos_pause_shortcut) macos_pause_shortcut(false);
#endif
    g_long.macContext = ctx;
    [g_long begin:screen display:display_index region:region];
    return g_long != nil;
}

/* Return monotonic wall time in milliseconds for smooth 320ms ripple animation. */
static double prefs_now_ms(void) {
    return CACurrentMediaTime() * 1000.0;
}

/* Native AppKit host view rendering the shared Zig Preferences canvas + 320ms ink ripple. */
@interface SnipPrefsCanvasView : NSView <NSWindowDelegate, NSTextFieldDelegate>
@property (nonatomic, strong) NSTextField *field;
#if SNIP_HAS_OCR
@property (nonatomic, strong) NSArray<NSTextField *> *translationFields;
@property (nonatomic, assign) uint32_t translationProvider;
#endif
@property (nonatomic, assign) macos_context_t *macContext;
@property (nonatomic, strong) NSTimer *rippleTimer;
@property (nonatomic, strong) NSView *permissionPane;
@property (nonatomic, assign) uint32_t language;
@property (nonatomic, strong) CALayer *pulseLayer;
@property (nonatomic, assign) uint32_t *pixelBuf;
@property (nonatomic, assign) int32_t bufW;
@property (nonatomic, assign) int32_t bufH;
- (void)renderFrame;
- (void)renderFrame:(BOOL)pulse;
@end

@implementation SnipPrefsCanvasView

- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }

- (void)resetField {
    self.field.stringValue = [NSString stringWithUTF8String:snip_core_prefs_field_text()];
}

- (void)fieldNotice:(NSString *)message duration:(unsigned)ms {
    NSRect r = [self.window convertRectToScreen:[self.field convertRect:self.field.bounds toView:nil]];
    NSPoint at = NSMakePoint(NSMaxX(r), NSMaxY(r) + NSHeight(r) * 2);
    notice_at(self.field ? at : NSEvent.mouseLocation, message, nil, (notice_style){false, ms});
}

- (void)setDirectory:(NSString *)path recording:(BOOL)recording {
    const char *utf8 = path.UTF8String;
    BOOL directory = NO;
    BOOL valid = utf8 && strlen(utf8) == [path lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    if (path.length) valid = valid && [path hasPrefix:@"/"] &&
        [NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&directory] && directory;
    else if (recording) valid = NO;
    if (!valid) {
        [self fieldNotice:macos_label("Enter the full path of an existing folder.") duration:1800];
        return;
    }
    BOOL saved = snip_core_set_output_dir(recording, utf8);
    if (saved) [self resetField];
    [self fieldNotice:macos_label(saved ? "Saved" : "Save failed") duration:saved ? 1200 : 1800];
}

- (void)applyField {
    if (!self.field || self.field.tag != snip_core_prefs_field()) return;
    NSString *text = self.field.stringValue;
#if SNIP_HAS_OCR
    if (self.field.tag == SNIP_FIELD_SPACE || self.field.tag == SNIP_FIELD_VISION) {
        BOOL ok = macos_ocr_key_store((unsigned)self.field.tag, text);
        self.field.stringValue = @"";
        [self fieldNotice:macos_label(ok ? "Saved" : "Save failed") duration:1600];
        return;
    }
#endif
    if (self.field.tag != SNIP_FIELD_APPS) {
        text = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (text.length >= 2 && (([text hasPrefix:@"\""] && [text hasSuffix:@"\""]) ||
                                 ([text hasPrefix:@"'"] && [text hasSuffix:@"'"])))
            text = [text substringWithRange:NSMakeRange(1, text.length - 2)];
        [self setDirectory:text recording:self.field.tag == SNIP_FIELD_RECORD];
        return;
    }
    if (!snip_core_set_block_apps(text.UTF8String)) {
        NSBeep();
        return;
    }
    [self resetField];
    macos_apply_preferences();
}

#if SNIP_HAS_OCR
- (void)resetTranslationField:(NSTextField *)field {
    field.stringValue = field.tag == SNIP_FIELD_AI_KEY ? @"" : macos_translation_field((unsigned)field.tag);
}

- (void)applyTranslation:(BOOL)clear {
    if (!snip_core_ai_visible() || self.translationFields.count != 3 ||
        self.translationProvider != snip_core_ai_provider()) return;
    NSArray<NSTextField *> *fields = self.translationFields;
    BOOL ok = macos_translation_save(fields[0].stringValue, fields[1].stringValue, fields[2].stringValue, clear);
    if (ok) {
        for (NSTextField *field in fields)
            if (!clear || field.tag == SNIP_FIELD_AI_KEY) [self resetTranslationField:field];
        [self.window.undoManager removeAllActions];
    }
    snip_core_ai_feedback(ok);
    [self renderFrame];
}

- (BOOL)tabTranslation:(NSInteger)current backwards:(BOOL)backwards {
    if (self.translationFields.count != 3) return NO;
    for (int i = 0; i < 3; ++i) {
        current = (current + (backwards ? 2 : 1)) % 3;
        NSTextField *next = self.translationFields[current];
        if (!next.hidden) {
            [next selectText:nil];
            return YES;
        }
    }
    return NO;
}

- (void)controlTextDidChange:(NSNotification *)note {
    if ([self.translationFields containsObject:note.object] && snip_core_ai_edited()) [self renderFrame];
}
#endif

- (void)controlTextDidBeginEditing:(NSNotification *)note {
    (void)note;
    BOOL recording = snip_core_prefs_recording_key();
    snip_core_prefs_blur();
    if (recording) macos_apply_preferences();
    [self renderFrame];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)command {
    if (textView.hasMarkedText) return NO;
#if SNIP_HAS_OCR
    if (control.tag >= SNIP_FIELD_AI_URL && control.tag <= SNIP_FIELD_AI_KEY) {
        if (command == @selector(insertTab:) || command == @selector(insertBacktab:))
            return [self tabTranslation:control.tag - SNIP_FIELD_AI_URL backwards:command == @selector(insertBacktab:)];
        if (command != @selector(cancelOperation:) && command != @selector(insertNewline:)) return NO;
        if (![self.window makeFirstResponder:self]) return NO;
        if (command == @selector(cancelOperation:)) [self resetTranslationField:(NSTextField *)control];
        else [self applyTranslation:NO];
        return YES;
    }
#else
    (void)control;
#endif
    if (command != @selector(cancelOperation:) && command != @selector(insertNewline:)) return NO;
    if (![self.window makeFirstResponder:self]) return NO;
    if (command == @selector(cancelOperation:)) [self resetField];
    else if (![self.field isKindOfClass:NSSecureTextField.class]) [self applyField];
    return YES;
}

- (void)dealloc {
    [self.rippleTimer invalidate];
    if (self.pixelBuf != NULL) {
        free(self.pixelBuf);
        self.pixelBuf = NULL;
    }
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *area in self.trackingAreas) {
        [self removeTrackingArea:area];
    }
    NSTrackingAreaOptions opts = NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect;
    NSTrackingArea *area = [[NSTrackingArea alloc] initWithRect:self.bounds options:opts owner:self userInfo:nil];
    [self addTrackingArea:area];
}

- (void)renderFrame {
    [self renderFrame:NO];
}

- (void)renderFrame:(BOOL)pulse {
    CGFloat scale = self.window.backingScaleFactor > 0.0 ? self.window.backingScaleFactor : 2.0;
    int32_t pw = (int32_t)llround(self.bounds.size.width * scale);
    int32_t ph = (int32_t)llround(self.bounds.size.height * scale);
    if (pw <= 0 || ph <= 0) return;

    if (pw != self.bufW || ph != self.bufH || self.pixelBuf == NULL) {
        pulse = NO;
        free(self.pixelBuf);
        self.pixelBuf = (uint32_t *)malloc((size_t)pw * (size_t)ph * sizeof(uint32_t));
        self.bufW = pw;
        self.bufH = ph;
    }
    if (self.pixelBuf == NULL) return;

    BOOL is_dark = snip_core_is_dark_theme();
    uint32_t language = snip_core_language();
    BOOL relabel = self.language != language;
    if (relabel) {
        self.window.title = macos_label("sniplite Preferences");
        self.language = language;
    }
    NSAppearanceName name = is_dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua;
    if (![self.window.appearance.name isEqualToString:name]) self.window.appearance = [NSAppearance appearanceNamed:name];

    snip_rect_t dirty = {0, 0, pw, ph};
    bool animating = snip_core_prefs_render(self.pixelBuf, pw, ph, (float)scale, prefs_now_ms(), pulse ? &dirty : NULL);
    /* Reuse the patch layer for the active control or download meter.
     * Commit the settled control before moving the patch to a new row. */
    if (pulse && !animating && self.rippleTimer) dirty = (snip_rect_t){0, 0, pw, ph};
    int w = dirty.right - dirty.left, h = dirty.bottom - dirty.top;
    if (w > 0 && h > 0) {
        const uint32_t *pixels = self.pixelBuf + dirty.top * pw + dirty.left;
        CGImageRef img = macos_create_cgimage_from_bgra(pixels, w, h, pw);
        if (img) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            if (w == pw && h == ph) {
                self.pulseLayer.contents = nil;
                self.layer.contentsScale = scale;
                self.layer.contents = (__bridge id)img;
            } else {
                if (!self.pulseLayer) {
                    self.pulseLayer = [CALayer layer];
                    [self.layer addSublayer:self.pulseLayer];
                }
                self.pulseLayer.frame = CGRectMake(dirty.left / scale, dirty.top / scale, w / scale, h / scale);
                self.pulseLayer.contentsScale = scale;
                self.pulseLayer.contents = (__bridge id)img;
            }
            [CATransaction commit];
            CGImageRelease(img);
        }
    }

    [self positionField:scale];

    snip_rect_t slot = snip_core_prefs_permission_rect();
    if (slot.right > slot.left && slot.bottom > slot.top) {
        NSRect frame = NSMakeRect(slot.left / scale, slot.top / scale,
                                  (slot.right - slot.left) / scale, (slot.bottom - slot.top) / scale);
        if (relabel || !self.permissionPane || !NSEqualRects(frame, self.permissionPane.frame)) {
            [self.permissionPane removeFromSuperview];
            self.permissionPane = macos_permission_view(frame);
            [self addSubview:self.permissionPane];
        }
    } else if (self.permissionPane) {
        [self.permissionPane removeFromSuperview];
        self.permissionPane = nil;
    }

    /* Run 60fps timer ONLY during active 320ms ripple animation (0% idle CPU). */
    if (animating) {
        if (self.rippleTimer == nil) {
            self.rippleTimer = [NSTimer scheduledTimerWithTimeInterval:(1.0 / 60.0)
                                                                target:self
                                                              selector:@selector(onRippleTick:)
                                                              userInfo:nil
                                                               repeats:YES];
            [[NSRunLoop mainRunLoop] addTimer:self.rippleTimer forMode:NSRunLoopCommonModes];
        }
    } else if (self.rippleTimer != nil) {
        [self.rippleTimer invalidate];
        self.rippleTimer = nil;
    }
}

- (NSTextField *)inlineEdit:(BOOL)password {
    NSTextField *field = password ? [NSSecureTextField new] : [NSTextField new];
    field.bordered = NO;
    field.drawsBackground = NO;
    field.usesSingleLineMode = YES;
    field.lineBreakMode = NSLineBreakByClipping;
    field.delegate = self;
    [self addSubview:field];
    return field;
}

/* Keep drafts when a popup, a different page or the scroll offset hides a control. */
- (void)positionEdit:(NSTextField *)field rect:(snip_rect_t)r scale:(CGFloat)scale {
    BOOL hidden = r.right - r.left <= 12 * scale;
    if (hidden && field.currentEditor) [self.window makeFirstResponder:self];
    field.hidden = hidden;
    if (!hidden)
        field.frame = NSMakeRect(r.left / scale + 6, (r.top + r.bottom) / (2 * scale) - 9,
                                 (r.right - r.left) / scale - 12, 18);
}

#if SNIP_HAS_OCR
- (void)positionTranslation:(CGFloat)scale {
    BOOL visible = snip_core_ai_visible();
    if (!visible && !self.translationFields) return;
    uint32_t provider = snip_core_ai_provider();
    if (!self.translationFields || self.translationProvider != provider) {
        if (!self.translationFields) {
            self.translationFields = @[[self inlineEdit:NO], [self inlineEdit:NO], [self inlineEdit:YES]];
            NSInteger tag = SNIP_FIELD_AI_URL;
            for (NSTextField *field in self.translationFields) field.tag = tag++;
        } else {
            // AppKit reuses the preferences window's field editor across providers.
            for (NSTextField *field in self.translationFields)
                if (field.currentEditor) [field abortEditing];
            [self.window.undoManager removeAllActions];
        }
        self.translationProvider = provider;
        for (NSTextField *field in self.translationFields) [self resetTranslationField:field];
    }
    for (NSTextField *field in self.translationFields) {
        snip_rect_t r = visible ? snip_core_ai_field_rect((unsigned)field.tag) : (snip_rect_t){0};
        [self positionEdit:field rect:r scale:scale];
    }
}
#endif

- (void)positionField:(CGFloat)scale {
#if SNIP_HAS_OCR
    [self positionTranslation:scale];
#endif
    uint32_t setting = snip_core_prefs_field();
    if (!setting) {
        [self.field removeFromSuperview];
        self.field = nil;
        return;
    }
    BOOL password = SNIP_HAS_OCR && (setting == SNIP_FIELD_SPACE || setting == SNIP_FIELD_VISION);
    if (self.field && self.field.tag != setting && (password || [self.field isKindOfClass:NSSecureTextField.class])) {
        if (self.field.currentEditor) [self.window makeFirstResponder:self];
        self.field.stringValue = @"";
        [self.field removeFromSuperview];
        self.field = nil;
    }
    if (!self.field) self.field = [self inlineEdit:password];
    if (self.field.tag != setting) {
        if (self.field.currentEditor) [self.window makeFirstResponder:self];
        self.field.tag = setting;
        [self resetField];
    }
    [self positionEdit:self.field rect:snip_core_prefs_field_rect() scale:scale];
}

- (void)onRippleTick:(NSTimer *)t {
    (void)t;
    [self renderFrame:YES];
}

- (void)handleHostAction:(uint32_t)act {
    char cfg_path[1024];
    switch (act) {
        case 1:
            [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:@"https://github.com/MrTangLuyao/sniplite"]];
            break;
        case 2:
            if (macos_config_path(self.macContext, cfg_path, sizeof(cfg_path)) > 0) {
                NSString *dir = [[NSString stringWithUTF8String:cfg_path] stringByDeletingLastPathComponent];
                [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
                [[NSWorkspace sharedWorkspace] openURL:[NSURL fileURLWithPath:dir]];
            }
            break;
        case 3:
            if (macos_config_path(self.macContext, cfg_path, sizeof(cfg_path)) > 0) {
                [[NSWorkspace sharedWorkspace] openURL:[NSURL fileURLWithPath:[NSString stringWithUTF8String:cfg_path]]];
            }
            break;
        case 9:
        case 10:
        case 11: {
            NSOpenPanel *chooser = [NSOpenPanel openPanel];
            chooser.canChooseFiles = NO;
            chooser.canChooseDirectories = YES;
            chooser.allowsMultipleSelection = NO;
            if (act == 11) {
                if (macos_config_path(self.macContext, cfg_path, sizeof(cfg_path)) > 0)
                    chooser.directoryURL = [NSURL fileURLWithPath:[NSString stringWithUTF8String:cfg_path]].URLByDeletingLastPathComponent;
            } else {
                const char *dir = snip_core_output_dir(act == 10);
                if (*dir) chooser.directoryURL = [NSURL fileURLWithPath:[NSString stringWithUTF8String:dir]];
            }
            if (macos_run_dialog(chooser) == NSModalResponseOK && chooser.URL != nil) {
                if (act == 11) {
                    if (!macos_use_config_directory(chooser.URL.path)) {
                        NSAlert *alert = [NSAlert new];
                        alert.messageText = macos_label("Could not change the configuration folder. The original file was kept.");
                        [alert beginSheetModalForWindow:self.window completionHandler:nil];
                    } else macos_apply_preferences();
                } else [self setDirectory:chooser.URL.path recording:act == SNIP_FIELD_RECORD];
                [self renderFrame];
            }
            break;
        }
#if SNIP_HAS_UPDATE
        case 8:
        case 12:
            macos_update_start(self.macContext, act == 12);
            break;
#endif
        case 13:
            [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:@"https://github.com/MrTangLuyao/sniplite/releases/latest"]];
            break;
#if SNIP_HAS_OCR
        case 40:
        case 41:
            [self applyTranslation:act == 41];
            break;
        case 32:
            if (self.field && self.field.tag == snip_core_prefs_field()) {
                BOOL ok = macos_ocr_key_store((unsigned)self.field.tag, nil);
                self.field.stringValue = @"";
                [self fieldNotice:macos_label(ok ? "Saved" : "Save failed") duration:1600];
            }
            break;
#endif
#if SNIP_HAS_MCP
        case 28: {
            BOOL ok = macos_mcp_copy_config();
            notice_at(notice_anchor(), macos_label(ok ? "Copied" : "Copy failed"), nil, notice_copy(ok));
            break;
        }
#endif
        case 16:
            [self applyField];
            break;
        case 17:
            [self resetField];
            break;
        case 14:
        case 15:
            macos_ocr_change(act == 14);
            break;
        default:
            break;
    }
}

- (void)routeMouse:(NSEvent *)event kind:(snip_pointer_kind_t)kind wheel:(float)wheel {
    CGFloat scale = self.window.backingScaleFactor > 0.0 ? self.window.backingScaleFactor : 2.0;
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    int32_t px = (int32_t)llround(pt.x * scale);
    int32_t py = (int32_t)llround(pt.y * scale);
    if (kind == SNIP_POINTER_MOVE) {
        if (snip_core_prefs_hover(px, py)) [self renderFrame];
        [macos_cursor(snip_core_prefs_cursor(px, py), scale, 0) set];
        return;
    }
    uint32_t act = snip_core_prefs_mouse(kind, px, py, wheel, prefs_now_ms());
    if (kind == SNIP_POINTER_DOWN) macos_apply_preferences();
    [self renderFrame];
    if (act != 0) {
        [self handleHostAction:act];
    }
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    [NSCursor.arrowCursor set];
    if (snip_core_prefs_hover(-1, -1)) [self renderFrame];
}

- (void)mouseMoved:(NSEvent *)event {
    [self routeMouse:event kind:SNIP_POINTER_MOVE wheel:0.0f];
}

- (void)mouseDown:(NSEvent *)event {
    [self.window makeFirstResponder:self];
    [self routeMouse:event kind:SNIP_POINTER_DOWN wheel:0.0f];
}

- (void)mouseUp:(NSEvent *)event {
    /* The shared controls commit on press. Release only ends a scrollbar drag. */
    snip_core_prefs_mouse(SNIP_POINTER_UP, 0, 0, 0, prefs_now_ms());
    [self routeMouse:event kind:SNIP_POINTER_MOVE wheel:0.0f];
}

- (void)scrollWheel:(NSEvent *)event {
    CGFloat delta = event.scrollingDeltaY;
    if (event.hasPreciseScrollingDeltas) delta /= 24.0;
    [self routeMouse:event kind:SNIP_POINTER_WHEEL wheel:(float)delta];
}

- (BOOL)performKeyEquivalent:(NSEvent *)event {
    NSTextField *active = self.field;
#if SNIP_HAS_OCR
    for (NSTextField *field in self.translationFields) if (field.currentEditor) active = field;
#endif
    NSTextView *editor = (NSTextView *)active.currentEditor;
    if (editor.hasMarkedText) return [super performKeyEquivalent:event];
    if (editor && (event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask) == NSEventModifierFlagCommand) {
        if ((event.keyCode == kVK_ANSI_C || event.keyCode == kVK_ANSI_X) &&
            [active isKindOfClass:NSSecureTextField.class]) return YES;
        switch (event.keyCode) {
            case kVK_ANSI_A: [editor selectAll:nil]; return YES;
            case kVK_ANSI_C: [editor copy:nil]; return YES;
            case kVK_ANSI_X: [editor cut:nil]; return YES;
            case kVK_ANSI_V: [editor pasteAsPlainText:nil]; return YES;
        }
    }
    if (snip_core_prefs_recording_key() && (event.modifierFlags & NSEventModifierFlagCommand)) {
        [self keyDown:event];
        return YES;
    }
    if ((event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask) == NSEventModifierFlagCommand) {
        if ([event.charactersIgnoringModifiers isEqualToString:@"w"]) {
            [self.window performClose:nil];
            return YES;
        }
        if ([event.charactersIgnoringModifiers isEqualToString:@"q"]) {
            [NSApp terminate:nil];
            return YES;
        }
    }
    return [super performKeyEquivalent:event];
}

- (void)keyDown:(NSEvent *)event {
    uint32_t mods = SNIP_MOD_NONE;
    if (event.modifierFlags & NSEventModifierFlagShift) mods |= SNIP_MOD_SHIFT;
    if (event.modifierFlags & NSEventModifierFlagControl) mods |= SNIP_MOD_CTRL;
    if (event.modifierFlags & NSEventModifierFlagOption) mods |= SNIP_MOD_ALT;
    if (event.modifierFlags & NSEventModifierFlagCommand) mods |= SNIP_MOD_SUPER;
#if SNIP_HAS_OCR
    if (event.keyCode == kVK_Tab && snip_core_ai_visible()) {
        BOOL back = (mods & SNIP_MOD_SHIFT) != 0;
        if ([self tabTranslation:(back ? 0 : 2) backwards:back]) return;
    }
#endif
    uint32_t key = macos_pref_key(event.keyCode);
    /* Holding Esc after clearing a binding must not close Preferences. */
    if (key == 27 && event.isARepeat) return;
    if (snip_core_prefs_key(key, mods)) {
        macos_apply_preferences();
        [self renderFrame];
        return;
    }
    if (key == 27) [self.window performClose:nil];
    else [super keyDown:event];
}

- (void)mouseDragged:(NSEvent *)event {
    [self routeMouse:event kind:SNIP_POINTER_MOVE wheel:0.0f];
}

- (void)windowDidResignKey:(NSNotification *)notification {
    (void)notification;
    snip_core_prefs_blur();
    macos_apply_preferences();
    if (self.window.visible && self.pixelBuf) [self renderFrame];
}

- (void)windowDidChangeBackingProperties:(NSNotification *)notification {
    (void)notification;
    if (self.window.visible) [self renderFrame];
}

- (void)windowDidResize:(NSNotification *)notification {
    (void)notification;
    if (self.window.visible) [self renderFrame];
}

- (void)windowWillClose:(NSNotification *)notification {
    (void)notification;
    [self.rippleTimer invalidate];
    self.rippleTimer = nil;
    [self.permissionPane removeFromSuperview];
    self.permissionPane = nil;
#if SNIP_HAS_OCR
    for (NSTextField *field in self.translationFields) {
        if (field.currentEditor) [field abortEditing];
        field.stringValue = @"";
        [field removeFromSuperview];
    }
    self.translationFields = nil;
#endif
    [self.field removeFromSuperview];
    self.field = nil;
    snip_core_prefs_blur();
    macos_apply_preferences();
    free(self.pixelBuf);
    self.pixelBuf = NULL;
    self.pulseLayer.contents = nil;
    self.layer.contents = nil;
}

@end

static NSWindow *g_prefs_win = nil;
static SnipPrefsCanvasView *g_prefs_view = nil;

void macos_prefs_function_key(uint32_t key, uint32_t modifiers) {
    if (g_prefs_win.keyWindow && snip_core_prefs_recording_key() && snip_core_prefs_key(key, modifiers)) {
        macos_apply_preferences();
        [g_prefs_view renderFrame];
    }
}

#if SNIP_HAS_OCR || SNIP_HAS_UPDATE
/* Sample the existing file task only while it runs. A retry replaces the
 * old clock, and updating the meter never rescans the OCR directory. */
void macos_download(NSURLSessionDownloadTask *task, unsigned kind, uint32_t size) {
    dispatch_async(dispatch_get_main_queue(), ^{
        static NSTimer *clocks[2];
        unsigned slot = kind == SNIP_DOWNLOAD_UPDATE;
        [clocks[slot] invalidate];
        NSTimer *timer = [NSTimer timerWithTimeInterval:0.15 repeats:YES block:^(NSTimer *tick) {
            int64_t received = task.countOfBytesReceived;
            int64_t total = size ? size : task.countOfBytesExpectedToReceive;
            uint32_t bytes = received > 0 ? MIN(received, UINT32_MAX) : 0;
            uint32_t expected = total > 0 && total <= UINT32_MAX ? (uint32_t)total : 0;
            if (snip_core_download_progress(kind, bytes, expected) && g_prefs_win.visible && !g_prefs_win.miniaturized)
                [g_prefs_view renderFrame:g_prefs_view.rippleTimer == nil];
            if (task.state == NSURLSessionTaskStateCompleted) {
                [tick invalidate];
                clocks[slot] = nil;
            }
        }];
        clocks[slot] = timer;
        timer.tolerance = 0.03;
        [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
        [task resume];
        [timer fire];
    });
}
#endif

void macos_preferences_refresh(void) {
    bool had_ocr = snip_core_settings().ocr_enabled;
    macos_ocr_refresh();
    if (had_ocr != snip_core_settings().ocr_enabled) macos_apply_preferences();
    if (g_prefs_win.visible) [g_prefs_view renderFrame];
}

/* Create or focus the single unified custom-drawn Preferences window. */
static void present_unified_preferences(macos_context_t *mac, int32_t focus_page) {
    if (macos_dialog_active() || mac->display_count) return;
    macos_ocr_refresh();
    macos_refresh_appearance();
    if (focus_page >= 0) {
        snip_core_prefs_set_page((uint32_t)focus_page);
    }

    if (g_prefs_win != nil && g_prefs_view != nil) {
        [g_prefs_view renderFrame];
        [g_prefs_win makeKeyAndOrderFront:nil];
        [NSApp activate];
        return;
    }

    NSWindow *win = [[NSWindow alloc]
        initWithContentRect:NSMakeRect(0, 0, 714, 575)
                  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                    backing:NSBackingStoreBuffered
                      defer:NO];
    win.collectionBehavior = NSWindowCollectionBehaviorMoveToActiveSpace | NSWindowCollectionBehaviorFullScreenAuxiliary;
    win.releasedWhenClosed = NO;

    SnipPrefsCanvasView *view = [[SnipPrefsCanvasView alloc] initWithFrame:NSMakeRect(0, 0, 714, 575)];
    view.macContext = mac;
    view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    CALayer *root = [CALayer layer];
    root.geometryFlipped = YES;
    root.actions = @{ @"contents": [NSNull null] };
    view.layer = root;
    view.wantsLayer = YES;
    win.contentView = view;
    win.delegate = view;
    win.acceptsMouseMovedEvents = YES;

    g_prefs_win = win;
    g_prefs_view = view;
    mac->prefs_window = (__bridge_retained void *)win;

    [view renderFrame];
    [win center];
    [win makeKeyAndOrderFront:nil];
    [NSApp activate];
}

/* Open the single unified Preferences window via the platform vtable. */
void macos_settings_show(void *ctx) {
    assert(ctx != NULL);
    present_unified_preferences((macos_context_t *)ctx, -1);
}

/* Open the single unified Preferences window focused on a specific page (e.g. page 7 Permissions). */
void macos_settings_show_page(macos_context_t *mac, uint32_t page_index) {
    present_unified_preferences(mac, (int32_t)page_index);
}
