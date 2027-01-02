/*
 * macos_capture.m
 *
 * Multi-display screen capture via ScreenCaptureKit and async window snap.
 */

#import "macos_platform.h"
#import <ApplicationServices/ApplicationServices.h>
#import <CoreVideo/CoreVideo.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#include <assert.h>
#include <stdlib.h>
#include <string.h>
#if defined(__x86_64__)
#include <sys/sysctl.h>
#endif

/* A ScreenCaptureKit result can arrive on either queue. A run loop source
 * wakes the main thread without polling or blocking AppKit callbacks. */
static void wake_capture(void *ctx) { (void)ctx; }

static void capture_ready(volatile int32_t *done) {
    static CFRunLoopSourceRef wake;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        CFRunLoopSourceContext context = {.perform = wake_capture};
        wake = CFRunLoopSourceCreate(NULL, 0, &context);
        CFRunLoopAddSource(CFRunLoopGetMain(), wake, kCFRunLoopDefaultMode);
    });
    __atomic_store_n(done, 1, __ATOMIC_RELEASE);
    CFRunLoopSourceSignal(wake);
    CFRunLoopWakeUp(CFRunLoopGetMain());
}

static bool wait_for_flag(volatile int32_t *done, double deadline) {
    while (!__atomic_load_n(done, __ATOMIC_ACQUIRE)) {
        double left = deadline - CACurrentMediaTime();
        if (left <= 0) return false;
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, left, true);
    }
    return true;
}

/* Start all screens before waiting on any one. Each reader owns only its
 * image. A late completion releases that image even after a timeout. */
typedef CGImageRef (^ShotReader)(void);
typedef struct {
    CGDirectDisplayID display;
    CGFloat scale;
    int width, height;
    ShotReader read;
} PendingShot;

static ShotReader request_shot(const PendingShot *shot, SCDisplay *target, bool hdr) {
    /* Only capture values in the blocks. The caller's array is stack-owned. */
    int w = shot->width, h = shot->height;
    __block volatile int32_t done = 0;
    __block id result = nil;
    void (^receive)(CGImageRef, NSError *) = ^(CGImageRef image, NSError *error) {
        if (!error && image) result = (__bridge id)image;
        capture_ready(&done);
    };
    if (target) {
        SCContentFilter *filter = [[SCContentFilter alloc] initWithDisplay:target excludingWindows:@[]];
        SCStreamConfiguration *cfg = nil;
        if (@available(macOS 15.0, *)) {
            if (hdr) cfg = [SCStreamConfiguration streamConfigurationWithPreset:SCStreamConfigurationPresetCaptureHDRScreenshotCanonicalDisplay];
        }
        if (!cfg) {
            cfg = [[SCStreamConfiguration alloc] init];
            cfg.pixelFormat = kCVPixelFormatType_32BGRA;
            cfg.colorSpaceName = kCGColorSpaceSRGB;
        }
        cfg.width = w;
        cfg.height = h;
        cfg.showsCursor = NO;
        cfg.captureResolution = SCCaptureResolutionBest;
        cfg.scalesToFit = NO;
        [SCScreenshotManager captureImageWithFilter:filter configuration:cfg completionHandler:receive];
    } else if (hdr) {
        if (@available(macOS 26.0, *)) {
            SCScreenshotConfiguration *cfg = [SCScreenshotConfiguration new];
            cfg.dynamicRange = SCScreenshotDynamicRangeHDR;
            cfg.displayIntent = SCScreenshotDisplayIntentCanonical;
            cfg.showsCursor = NO;
            cfg.width = w;
            cfg.height = h;
            [SCScreenshotManager captureScreenshotWithRect:CGDisplayBounds(shot->display) configuration:cfg
                completionHandler:^(SCScreenshotOutput *output, NSError *error) {
                    receive(output.hdrImage ?: output.sdrImage, error);
                }];
        } else return nil;
    } else if (@available(macOS 15.2, *)) {
        [SCScreenshotManager captureImageInRect:CGDisplayBounds(shot->display) completionHandler:receive];
    } else {
        return nil;
    }

    double deadline = CACurrentMediaTime() + 1.5;
    return ^CGImageRef(void) {
        if (!wait_for_flag(&done, deadline) || !result) return NULL;
        CGImageRef image = (__bridge CGImageRef)result;
        if (CGImageGetWidth(image) != (size_t)w || CGImageGetHeight(image) != (size_t)h) return NULL;
        return CGImageRetain(image);
    };
}

static SCShareableContent *fetch_shareable_content(void) {
    __block volatile int32_t done = 0;
    __block SCShareableContent *content = nil;
    [SCShareableContent getShareableContentExcludingDesktopWindows:NO onScreenWindowsOnly:YES
        completionHandler:^(SCShareableContent *c, NSError *err) {
            if (!err) content = c;
            capture_ready(&done);
        }];
    return wait_for_flag(&done, CACurrentMediaTime() + 1.5) ? content : nil;
}

static SCDisplay *match_display(SCShareableContent *content, CGDirectDisplayID display) {
    for (SCDisplay *sc in content.displays)
        if (sc.displayID == display) return sc;
    return nil;
}

/* The canonical screenshot preset may supply extended Display P3 or PQ.
 * Let ColorSync preserve both highlights and negative components. The core
 * uses scRGB at 80 nits per unit, with SDR white at 203 nits. */
bool macos_has_hdr_pixels(CGImageRef image) {
    if (!image) return false;
    CGColorSpaceRef source = CGImageGetColorSpace(image);
    return source && CGImageGetBitsPerComponent(image) >= 10 &&
           (CGColorSpaceUsesExtendedRange(source) || CGColorSpaceUsesITUR_2100TF(source));
}

uint16_t *macos_copy_hdr_pixels(CGImageRef image) {
    if (!macos_has_hdr_pixels(image)) return NULL;
    size_t w = CGImageGetWidth(image), h = CGImageGetHeight(image);
    if (!w || !h || w > SIZE_MAX / h / 8) return NULL;
    __fp16 *pixels = malloc(w * h * 8);
    if (!pixels) return NULL;
    CGColorSpaceRef linear = CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearSRGB);
    CGBitmapInfo info = kCGBitmapByteOrder16Little | kCGImageAlphaPremultipliedLast | kCGBitmapFloatComponents;
    CGContextRef cg = CGBitmapContextCreate(pixels, w, h, 16, w * 8, linear, info);
    CGColorSpaceRelease(linear);
    if (!cg) {
        free(pixels);
        return NULL;
    }
    CGContextSetBlendMode(cg, kCGBlendModeCopy);
    CGContextDrawImage(cg, CGRectMake(0, 0, w, h), image);
    CGContextRelease(cg);
    for (size_t i = 0; i < w * h * 4; i += 4) {
        pixels[i] *= 203.0f / 80.0f;
        pixels[i + 1] *= 203.0f / 80.0f;
        pixels[i + 2] *= 203.0f / 80.0f;
    }
    return (uint16_t *)pixels;
}

/* Keep only one tiny live readback in flight. Until the matching tile arrives,
 * the original screenshot remains available for fast cursor movement. */
static SCContentFilter *picker_filter[SNIP_MAX_DISPLAYS];
static NSTimer *picker_timer;
static struct {
    int generation, display;
    bool pending;
    snip_rect_t rect;
    uint32_t bytes[25 * 19];
    CFTimeInterval next;
} picker;

static CGContextRef srgb_bitmap(uint32_t *pixels, int w, int h) {
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGBitmapInfo info = kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst;
    CGContextRef dc = CGBitmapContextCreate(pixels, w, h, 8, w * 4, cs, info);
    CGColorSpaceRelease(cs);
    if (dc) CGContextSetBlendMode(dc, kCGBlendModeCopy);
    return dc;
}

static bool draw_srgb(CGImageRef image, uint32_t *pixels, int w, int h) {
    if (!image) return false;
    CGContextRef dc = srgb_bitmap(pixels, w, h);
    if (!dc) return false;
    macos_draw_srgb(dc, CGRectMake(0, 0, w, h), image);
    CGContextRelease(dc);
    return true;
}

/* Keep the linear crop for the matching pin or history entry. Rebuild on
 * every read, even when only the annotations have changed. */
bool macos_capture_read(void *ctx, int32_t display, snip_rect_t rect, uint32_t *pixels) {
    macos_context_t *mac = ctx;
    if (mac->output_image) CGImageRelease(mac->output_image);
    mac->output_image = NULL;
    int w = rect.right - rect.left, h = rect.bottom - rect.top;
    if (!pixels || w <= 0 || h <= 0 || display >= mac->display_count) return false;
    bool native = display < 0 || macos_has_hdr_pixels(mac->slots[display].captured_image);
    CGImageRef crop;
    if (native) {
        crop = macos_native_crop(mac, display, rect, w, h);
    } else {
        macos_display_slot_t *slot = &mac->slots[display];
        if (!slot->captured_image || rect.left < 0 || rect.top < 0 ||
            rect.right > slot->pixel_width || rect.bottom > slot->pixel_height) return false;
        crop = CGImageCreateWithImageInRect(slot->captured_image, CGRectMake(rect.left, rect.top, w, h));
    }
    if (!crop) return false;
    CGContextRef dc = srgb_bitmap(pixels, w, h);
    if (!dc) { CGImageRelease(crop); return false; }
    macos_draw_sdr(dc, CGRectMake(0, 0, w, h), crop);
    CGContextRelease(dc);
    if (native) {
        mac->output_image = crop;
        mac->output_serial = snip_core_output_serial();
    } else CGImageRelease(crop);
    return true;
}

bool macos_picker_sample(void *ctx, int32_t display, snip_rect_t rect, uint32_t *pixels) {
    macos_context_t *mac = ctx;
    int w = rect.right - rect.left, h = rect.bottom - rect.top;
    if (display < 0 || display >= mac->display_count || w < 1 || h < 1 || w > 25 || h > 19) return false;
    macos_display_slot_t *slot = &mac->slots[display];
    if (rect.left < 0 || rect.top < 0 || rect.right > slot->pixel_width || rect.bottom > slot->pixel_height) return false;
    SCContentFilter *filter = picker_filter[display];
    bool match = picker.display == display && !memcmp(&picker.rect, &rect, sizeof(rect));
    if (@available(macOS 14.0, *)) {
        if (filter && !picker.pending && (!match || CACurrentMediaTime() >= picker.next)) {
            picker.pending = true;
            int generation = picker.generation;
            CGFloat scale = slot->scale_factor;
            SCStreamConfiguration *cfg = [[SCStreamConfiguration alloc] init];
            cfg.sourceRect = CGRectMake(rect.left / scale, rect.top / scale, w / scale, h / scale);
            cfg.width = w;
            cfg.height = h;
            cfg.pixelFormat = kCVPixelFormatType_32BGRA;
            cfg.colorSpaceName = kCGColorSpaceSRGB;
            cfg.showsCursor = NO;
            [SCScreenshotManager captureImageWithFilter:filter configuration:cfg
                completionHandler:^(CGImageRef image, NSError *error) {
                    id result = error ? nil : (__bridge id)image;
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (generation != picker.generation) return;
                        picker.pending = false;
                        picker.next = CACurrentMediaTime() + 0.04;
                        if (draw_srgb((__bridge CGImageRef)result, picker.bytes, w, h)) {
                            picker.rect = rect;
                            picker.display = display;
                        } else {
                            picker_filter[display] = nil;
                            CALayer *bg = (__bridge CALayer *)slot->layers[SNIP_LAYER_BACKGROUND];
                            bg.contents = (__bridge id)slot->captured_image;
                        }
                        snip_core_tick(CACurrentMediaTime() * 1000);
                    });
                }];
        }
    }
    if (filter && match) {
        memcpy(pixels, picker.bytes, (size_t)w * h * 4);
        return true;
    }
    /* Cache only immutable pixels. Nearby 25 x 19 samples can share one
     * ColorSync conversion, even at a clipped edge of the display. */
    if (!slot->captured_image) return false;
    snip_rect_t tile = mac->frozen.rect;
    enum { tile_width = 40, tile_height = 28 };
    if (mac->frozen.display != display || rect.left < tile.left || rect.top < tile.top ||
        rect.right > tile.right || rect.bottom > tile.bottom) {
        if (!mac->frozen.bitmap) {
            mac->frozen.bitmap = srgb_bitmap(NULL, tile_width, tile_height);
            if (!mac->frozen.bitmap) return false;
        }
        int tw = MIN(tile_width, slot->pixel_width);
        int th = MIN(tile_height, slot->pixel_height);
        int x = MAX(0, MIN(rect.left - (tw - w) / 2, slot->pixel_width - tw));
        int y = MAX(0, MIN(rect.top - (th - h) / 2, slot->pixel_height - th));
        CGImageRef img = CGImageCreateWithImageInRect(slot->captured_image, CGRectMake(x, y, tw, th));
        if (!img) return false;
        macos_draw_srgb(mac->frozen.bitmap, CGRectMake(0, tile_height - th, tw, th), img);
        CGImageRelease(img);
        mac->frozen.display = display;
        tile = (snip_rect_t){x, y, x + tw, y + th};
        mac->frozen.rect = tile;
    }
    const uint32_t *data = CGBitmapContextGetData(mac->frozen.bitmap);
    if (!data) return false;
    data += (rect.top - tile.top) * tile_width + rect.left - tile.left;
    for (int row = 0; row < h; row++)
        memcpy(pixels + row * w, data + row * tile_width, (size_t)w * 4);
    return true;
}

/* Frozen content only needs a wakeup to clear the copy confirmation. */
void macos_picker_copied(void) {
    [picker_timer invalidate];
    picker_timer = [NSTimer scheduledTimerWithTimeInterval:1 repeats:NO block:^(NSTimer *timer) {
        (void)timer;
        snip_core_tick(CACurrentMediaTime() * 1000);
    }];
}

/* Match the shared edge or aligned ends. With an offset on both ends,
 * keep the middle of the shared segment aligned in native pixels. */
static int attach_axis(int a, int b, int x, int y, int lo, int hi, int size) {
    if (x == b) return hi;
    if (y == a) return lo - size;
    if (x == a) return lo;
    if (y == b) return hi - size;
    double mid = (MAX(a, x) + MIN(b, y)) * 0.5;
    return lo + (int)llround((mid - a) * (hi - lo) / (b - a) - (mid - x) * size / (y - x));
}

/* The first NSScreen owns the desktop origin. Scaling each global origin
 * independently would place a 1x screen halfway inside its 2x neighbour.
 * Attach the longest shared edge first, without resampling either image. */
int macos_desktop_layout(NSArray<NSScreen *> *screens, snip_rect_t *pixels) {
    int n = MIN(screens.count, SNIP_MAX_DISPLAYS);
    snip_rect_t points[SNIP_MAX_DISPLAYS];
    CGFloat top = 0;
    for (int i = 0; i < n; ++i) {
        NSScreen *screen = screens[i];
        NSRect frame = screen.frame;
        if (NSWidth(frame) < 1 || NSHeight(frame) < 1) return 0;
        CGFloat scale = fmax(1, screen.backingScaleFactor);
        pixels[i] = (snip_rect_t){0, 0, llround(NSWidth(frame) * scale), llround(NSHeight(frame) * scale)};
        if (n == 1) return n;
        if (!i) top = NSMaxY(frame);
        points[i] = (snip_rect_t){llround(NSMinX(frame)), llround(top - NSMaxY(frame)),
                                  llround(NSMaxX(frame)), llround(top - NSMinY(frame))};
    }
    bool placed[SNIP_MAX_DISPLAYS] = {true};
    for (int step = 1; step < n; ++step) {
        int from = 0, next = 0, best = INT32_MIN;
        for (int i = 0; i < n; ++i) if (placed[i]) {
            snip_rect_t a = points[i];
            for (int j = 1; j < n; ++j) if (!placed[j]) {
                snip_rect_t b = points[j];
                int dx = MIN(a.right, b.right) - MAX(a.left, b.left);
                int dy = MIN(a.bottom, b.bottom) - MAX(a.top, b.top);
                int edge = !dx ? dy : !dy ? dx : MIN(dx, dy);
                if (edge > best) { best = edge; from = i; next = j; }
            }
        }
        snip_rect_t a = points[from], b = points[next], p = pixels[from];
        int w = pixels[next].right, h = pixels[next].bottom;
        int x = attach_axis(a.left, a.right, b.left, b.right, p.left, p.right, w);
        int y = attach_axis(a.top, a.bottom, b.top, b.bottom, p.top, p.bottom, h);
        pixels[next] = (snip_rect_t){x, y, x + w, y + h};
        placed[next] = true;
    }
    /* A mixed-scale grid can have incompatible edge lengths. Resolve
     * collisions in point order, then translate back to the primary. */
    bool moved;
    do {
        moved = false;
        for (int i = 0; i < n; ++i) for (int j = 0; j < n; ++j) {
            snip_rect_t a = pixels[i], *b = &pixels[j];
            if (i == j || b->left >= a.right || b->top >= a.bottom ||
                b->right <= a.left || b->bottom <= a.top) continue;
            if (points[i].right <= points[j].left) {
                b->right += a.right - b->left;
                b->left = a.right;
            } else if (points[i].bottom <= points[j].top) {
                b->bottom += a.bottom - b->top;
                b->top = a.bottom;
            } else continue;
            moved = true;
        }
    } while (moved);
    for (int i = n - 1; i >= 0; --i) {
        pixels[i].right -= pixels[0].left;
        pixels[i].bottom -= pixels[0].top;
        pixels[i].left -= pixels[0].left;
        pixels[i].top -= pixels[0].top;
    }
    return n;
}

/* Keep the same front-to-back order as the frozen desktop. Floating
 * panels, sheets and our own pins also obscure windows below them. */
typedef struct snap_window {
    CGRect frame;
    CGWindowID id;
    pid_t pid;
} SnapWindow;

/* The Dock can publish a transparent, display-sized input surface with
 * alpha 1. It sits above every app but is not the visible Dock strip. */
static bool dock_surface(NSDictionary *info, int level, CGRect frame) {
    if (level != kCGDockWindowLevel ||
        ![info[(__bridge NSString *)kCGWindowOwnerName] isEqualToString:@"Dock"]) return false;
    CGDirectDisplayID displays[SNIP_MAX_DISPLAYS];
    uint32_t count = 0;
    if (CGGetDisplaysWithRect(frame, SNIP_MAX_DISPLAYS, displays, &count) != kCGErrorSuccess) return false;
    for (uint32_t i = 0; i < count; i++) {
        if (CGRectContainsRect(frame, CGDisplayBounds(displays[i]))) return true;
    }
    return false;
}

static void cache_snap_windows(macos_context_t *mac, NSArray *windows) {
    free(mac->snap_windows);
    mac->snap_count = 0;
    mac->snap_windows = calloc(windows.count, sizeof(SnapWindow));
    if (!mac->snap_windows) return;
    for (NSDictionary *info in windows) {
        NSNumber *alpha = info[(__bridge NSString *)kCGWindowAlpha];
        int level = [info[(__bridge NSString *)kCGWindowLayer] intValue];
        if ((alpha && alpha.doubleValue <= 0) || level < 0) continue;
        NSDictionary *bounds = info[(__bridge NSString *)kCGWindowBounds];
        CGRect frame;
        if (!bounds || !CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)bounds, &frame) ||
            CGRectIsEmpty(frame) || dock_surface(info, level, frame)) continue;
        mac->snap_windows[mac->snap_count++] = (SnapWindow){
            frame, [info[(__bridge NSString *)kCGWindowNumber] unsignedIntValue],
            [info[(__bridge NSString *)kCGWindowOwnerPID] intValue]
        };
    }
}

/* Capture every active display and open overlays only for interactive sessions. */
bool macos_capture_begin(void *ctx, snip_display_list_t *out_displays) {
    assert(ctx != NULL);
    assert(out_displays != NULL);
    macos_context_t *mac = (macos_context_t *)ctx;

    if (mac->capture_pending || mac->display_count > 0) return false;
    bool direct = snip_core_direct_capture();
    double start = direct ? 0 : CACurrentMediaTime();
    if (!macos_has_screen_permission(mac)) {
        if (!direct) macos_settings_show_page(mac, 7);
        return false;
    }

    NSArray<NSScreen *> *screens = [NSScreen screens];
    if (screens.count == 0) {
        return false;
    }

    mac->capture_pending = true;
    int picker_mode = snip_core_picker_mode();
    snip_rect_t layout[SNIP_MAX_DISPLAYS];
    int n = macos_desktop_layout(screens, layout);
    bool skip[SNIP_MAX_DISPLAYS] = {0};
    if (direct) for (int i = 0; i < n; ++i) skip[i] = snip_core_capture_excludes(layout[i]);
    bool hdr = false, extended[SNIP_MAX_DISPLAYS] = {0};
    if (@available(macOS 15.0, *)) {
        /* Preserve live highlights for pins regardless of the export setting.
         * Keep the fast SDR path on ordinary desktops and for the picker. */
        bool output = snip_core_settings().hdr_output;
        bool supported = true;
#if defined(__x86_64__)
        /* A translated process still captures on Apple silicon. */
        static int translated;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            size_t size = sizeof(translated);
            if (sysctlbyname("sysctl.proc_translated", &translated, &size, NULL, 0)) translated = 0;
        });
        supported = translated == 1;
#endif
        for (int i = 0; supported && !picker_mode && i < n; i++) {
            if (skip[i]) continue;
            extended[i] = screens[i].maximumExtendedDynamicRangeColorComponentValue > 1 ||
                (output && screens[i].maximumPotentialExtendedDynamicRangeColorComponentValue > 1);
            hdr |= extended[i];
        }
    }
    bool filtered = true;
    if (@available(macOS 26.0, *)) filtered = false;
    else if (@available(macOS 15.2, *)) filtered = hdr;
    SCShareableContent *sc_content = filtered || picker_mode == 2 ? fetch_shareable_content() : nil;
    PendingShot shots[SNIP_MAX_DISPLAYS] = {0};
    for (int i = 0; i < n; i++) {
        if (skip[i]) continue;
        NSScreen *screen = screens[i];
        PendingShot *shot = &shots[i];
        shot->display = [screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
        shot->scale = fmax(screen.backingScaleFactor, 1.0);
        shot->width = layout[i].right - layout[i].left;
        shot->height = layout[i].bottom - layout[i].top;
        SCDisplay *target = filtered ? match_display(sc_content, shot->display) : nil;
        shot->read = request_shot(shot, target, extended[i] && (!filtered || target));
    }

    /* AppKit activation can dismiss popovers or reorder a floating window.
     * Take the list while the image requests are in flight, before activation. */
    NSArray *windows = nil;
    if (!direct && !picker_mode && mac->snap_queue)
        windows = CFBridgingRelease(CGWindowListCopyWindowInfo(
            kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));

    int32_t count = 0;
    bool missing = false;
    for (int i = 0; i < n; i++) {
        if (skip[i]) continue;
        PendingShot *shot = &shots[i];
        CGDirectDisplayID disp_id = shot->display;
        CGFloat scale = shot->scale;
        CGImageRef img = shot->read ? shot->read() : NULL;
        shot->read = nil;
        if (!img && (!filtered || extended[i])) {
            if (!sc_content) sc_content = fetch_shareable_content();
            SCDisplay *target = match_display(sc_content, disp_id);
            if (target && extended[i] && !filtered) {
                ShotReader retry = request_shot(shot, target, true);
                img = retry();
            }
            if (!img && target) {
                ShotReader retry = request_shot(shot, target, false);
                img = retry();
            }
            if (!img && extended[i]) {
                ShotReader retry = request_shot(shot, nil, false);
                if (retry) img = retry();
            }
        }
        if (!img) {
            if (snip_core_capture_requires(layout[i])) missing = true;
            continue;
        }

        macos_display_slot_t *slot = &mac->slots[count];
        *slot = (macos_display_slot_t){0};
        slot->screen = screens[i];
        slot->cg_display_id = disp_id;
        slot->origin = (snip_point_t){layout[i].left, layout[i].top};
        slot->captured_image = img;
        slot->pixel_width = shot->width;
        slot->pixel_height = shot->height;
        slot->scale_factor = (float)scale;

        snip_display_t *out = &out_displays->displays[count];
        memset(out, 0, sizeof(*out));
        out->display_id = (int32_t)disp_id;
        out->bounds = layout[i];
        out->scale_factor = slot->scale_factor;
        out->pixel_width = slot->pixel_width;
        out->pixel_height = slot->pixel_height;
        out->stride_pixels = slot->pixel_width;
        out->native_texture = (void *)img;
        if (picker_mode == 2) {
            for (SCDisplay *target in sc_content.displays) {
                if (target.displayID != disp_id) continue;
                for (SCRunningApplication *app in sc_content.applications) {
                    if (app.processID != getpid()) continue;
                    picker_filter[count] = [[SCContentFilter alloc] initWithDisplay:target
                        excludingApplications:@[app] exceptingWindows:@[]];
                    if (picker_filter[count]) out->native_texture = NULL;
                    break;
                }
            }
        }
        out->pixels_bgra = NULL;
        out->is_hdr = macos_has_hdr_pixels(img);
        out->retained_layers = true;

        count++;
    }

    mac->capture_pending = false;
    if (count == 0) {
        if (!direct) macos_settings_show_page(mac, 7);
        return false;
    }

    mac->display_count = count;
    if (missing) {
        macos_capture_end(mac);
        return false;
    }
    /* Waiting for the screenshot may have processed a display change. */
    for (int i = 0; i < count; i++) {
        macos_display_slot_t *slot = &mac->slots[i];
        NSScreen *current = macos_capture_screen(mac, i);
        if (!current || current.backingScaleFactor != slot->scale_factor ||
            llround(NSWidth(current.frame) * slot->scale_factor) != slot->pixel_width ||
            llround(NSHeight(current.frame) * slot->scale_factor) != slot->pixel_height) {
            macos_capture_end(mac);
            return false;
        }
        slot->screen = current;
    }
    out_displays->count = count;
    if (direct) return true;
    if (windows) dispatch_async(mac->snap_queue, ^{ cache_snap_windows(mac, windows); });
    if (picker_mode == 2) {
        picker.display = -1;
        picker_timer = [NSTimer scheduledTimerWithTimeInterval:0.10 repeats:YES block:^(NSTimer *timer) {
            (void)timer;
            snip_core_tick(CACurrentMediaTime() * 1000);
        }];
    }
    mac->first = (macos_timing_t){.start = start, .grab = CACurrentMediaTime()};
    if (macos_overlay_open(mac)) return true;
    macos_capture_end(mac);
    return false;
}

/* A failed display can leave a gap in NSScreen order. The core starts
 * pinning, scrolling or recording after it has closed the capture. */
NSScreen *macos_capture_screen(void *ctx, int32_t display) {
    macos_context_t *mac = ctx;
    if (!mac || display < 0 || display >= SNIP_MAX_DISPLAYS) return nil;
    CGDirectDisplayID target = mac->slots[display].cg_display_id;
    for (NSScreen *screen in NSScreen.screens) {
        if ([screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue] == target) return screen;
    }
    return nil;
}

/* The native crop needs no full-display linear copy. Only the HDR
 * encoder and the shared rotation sampler consume this buffer. */
const uint16_t *macos_hdr_pixels(macos_display_slot_t *slot) {
    if (!slot->hdr_pixels) slot->hdr_pixels = macos_copy_hdr_pixels(slot->captured_image);
    return slot->hdr_pixels;
}

/* Materialize a CPU-readable top-down BGRA buffer for the specified display. */
bool macos_capture_map_cpu(void *ctx, int32_t display_index, snip_display_t *display) {
    assert(ctx != NULL);
    assert(display != NULL);
    macos_context_t *mac = (macos_context_t *)ctx;

    if (display_index < 0 || display_index >= mac->display_count) {
        return false;
    }
    macos_display_slot_t *slot = &mac->slots[display_index];
    if (slot->cpu_pixels == NULL && slot->captured_image != NULL) {
        size_t pixel_count = (size_t)slot->pixel_width * (size_t)slot->pixel_height;
        uint32_t *buf = (uint32_t *)malloc(pixel_count * sizeof(uint32_t));
        if (buf == NULL) {
            return false;
        }
        if (!draw_srgb(slot->captured_image, buf, slot->pixel_width, slot->pixel_height)) {
            free(buf);
            return false;
        }
        slot->cpu_pixels = buf;
    }
    if (display->is_hdr && !display->hdr_rgba16f &&
        (snip_core_settings().hdr_output || snip_core_spanning() || snip_core_cutting())) {
        display->hdr_rgba16f = macos_hdr_pixels(slot);
        display->is_hdr = slot->hdr_pixels != NULL;
        display->hdr_stride_pixels = slot->hdr_pixels ? slot->pixel_width : 0;
        display->hdr_white = slot->hdr_pixels ? 203.0f / 80.0f : 0;
    }

    display->pixels_bgra = slot->cpu_pixels;
    display->stride_pixels = slot->pixel_width;
    return slot->cpu_pixels != NULL;
}

/* Close all overlay panels and release captured display images and CPU buffers. */
void macos_capture_end(void *ctx) {
    assert(ctx != NULL);
    macos_context_t *mac = (macos_context_t *)ctx;
    mac->first.start = 0;
    if (mac->output_image) CGImageRelease(mac->output_image);
    mac->output_image = NULL;
    mac->editor_toggle = (snip_hotkey_t){0};
    __atomic_add_fetch(&mac->snap_generation, 1, __ATOMIC_RELEASE);
    mac->snap_window = kCGNullWindowID;
    mac->snap_display = -1;
    /* This serial queue owns the snapshot. Discard it after older queries
     * and before any query for the next capture, without waiting for AX. */
    if (mac->snap_queue) dispatch_async(mac->snap_queue, ^{
        free(mac->snap_windows);
        mac->snap_windows = NULL;
        mac->snap_count = 0;
    });
    macos_overlay_close(mac);
    [picker_timer invalidate];
    picker_timer = nil;
    if (mac->frozen.bitmap) CGContextRelease(mac->frozen.bitmap);
    mac->frozen.bitmap = NULL;
    mac->frozen.rect = (snip_rect_t){0};
    picker.generation++;
    picker.pending = false;

    for (int32_t i = 0; i < mac->display_count; i++) {
        macos_display_slot_t *slot = &mac->slots[i];
        picker_filter[i] = nil;
        slot->screen = nil;
        free(slot->hdr_pixels);
        slot->hdr_pixels = NULL;
        if (slot->captured_image != NULL) {
            CGImageRelease(slot->captured_image);
            slot->captured_image = NULL;
        }
        if (slot->cpu_pixels != NULL) {
            free(slot->cpu_pixels);
            slot->cpu_pixels = NULL;
        }
    }
    mac->display_count = 0;
}

/* Convert a CoreGraphics global rect into display-local physical pixel coordinates. */
static snip_rect_t cg_rect_to_display_pixels(CGRect global_rect,
                                             CGRect screen_frame,
                                             CGFloat primary_height,
                                             float scale,
                                             int32_t max_w,
                                             int32_t max_h) {
    CGFloat screen_top_cg = primary_height - (screen_frame.origin.y + screen_frame.size.height);
    CGFloat local_x = global_rect.origin.x - screen_frame.origin.x;
    CGFloat local_y = global_rect.origin.y - screen_top_cg;

    snip_rect_t r;
    r.left = (int32_t)llround(local_x * scale);
    r.top = (int32_t)llround(local_y * scale);
    r.right = (int32_t)llround((local_x + global_rect.size.width) * scale);
    r.bottom = (int32_t)llround((local_y + global_rect.size.height) * scale);

    if (r.left < 0) r.left = 0;
    if (r.top < 0) r.top = 0;
    if (r.right > max_w) r.right = max_w;
    if (r.bottom > max_h) r.bottom = max_h;
    return r;
}

/* AX identifies a window by accessibility object, not CGWindowID.
 * Match its full Quartz frame before any display clipping. Two windows
 * of the same app at the same coordinates cannot safely be distinguished. */
static bool same_window_frame(CGRect a, CGRect b) {
    return fabs(CGRectGetMinX(a) - CGRectGetMinX(b)) <= 1 &&
           fabs(CGRectGetMinY(a) - CGRectGetMinY(b)) <= 1 &&
           fabs(CGRectGetMaxX(a) - CGRectGetMaxX(b)) <= 1 &&
           fabs(CGRectGetMaxY(a) - CGRectGetMaxY(b)) <= 1;
}

static SnapWindow snap_front(const SnapWindow *windows, size_t count, CGPoint point) {
    for (size_t i = 0; i < count; i++) {
        SnapWindow front = windows[i];
        if (!CGRectContainsPoint(front.frame, point)) continue;
        for (size_t j = i + 1; j < count; j++) {
            if (windows[j].pid == front.pid && windows[j].id != front.id &&
                same_window_frame(windows[j].frame, front.frame)) {
                front.pid = 0; // Window preview only.
                break;
            }
        }
        return front;
    }
    return (SnapWindow){0};
}

/* Fetch geometry, role and parent in one cross-process call per level.
 * Individual unsupported attributes may be CFNull or AX error values. */
static AXUIElementRef ax_read_parent(AXUIElementRef element, CFArrayRef keys, bool controls,
                                      CGRect *rect, bool *is_window) {
    *is_window = false;
    CFArrayRef values = NULL;
    *rect = CGRectZero;
    AXUIElementSetMessagingTimeout(element, 0.2f);
    if (AXUIElementCopyMultipleAttributeValues(element, keys, 0, &values) || !values) return NULL;
    AXUIElementRef next = NULL;
    if (CFArrayGetCount(values) == 4) {
        CFTypeRef pos = CFArrayGetValueAtIndex(values, 0);
        CFTypeRef size = CFArrayGetValueAtIndex(values, 1);
        CFTypeRef role = CFArrayGetValueAtIndex(values, 2);
        CFTypeRef parent = CFArrayGetValueAtIndex(values, 3);
        *is_window = CFEqual(role, kAXWindowRole);
        bool allowed = !controls || (CFGetTypeID(role) == CFStringGetTypeID() &&
            !CFEqual(role, kAXStaticTextRole) && !CFEqual(role, kAXImageRole) &&
            !CFEqual(role, kAXGroupRole) && !CFEqual(role, kAXApplicationRole));
        CGPoint pt;
        CGSize sz;
        if (allowed && CFGetTypeID(pos) == AXValueGetTypeID() && CFGetTypeID(size) == AXValueGetTypeID() &&
            AXValueGetValue((AXValueRef)pos, kAXValueTypeCGPoint, &pt) &&
            AXValueGetValue((AXValueRef)size, kAXValueTypeCGSize, &sz) && sz.width >= 8 && sz.height >= 8)
            *rect = CGRectMake(pt.x, pt.y, sz.width, sz.height);
        if (!*is_window && CFGetTypeID(parent) == AXUIElementGetTypeID() && !CFEqual(parent, element))
            next = (AXUIElementRef)CFRetain(parent);
    }
    CFRelease(values);
    return next;
}

static bool snap_current(macos_context_t *mac, int32_t generation) {
    return generation == __atomic_load_n(&mac->snap_generation, __ATOMIC_ACQUIRE);
}

/* The dispatch block owns its copy, including room for the window and display. */
enum { SnapDepth = 12 };
typedef struct {
    snip_rect_t rects[SnapDepth + 2];
    int32_t count;
} SnapRects;

static void push_unique_rect(SnapRects *list, snip_rect_t r) {
    if (r.right <= r.left || r.bottom <= r.top || list->count >= SnapDepth + 2) return;
    for (int32_t i = 0; i < list->count; i++) {
        if (!memcmp(&list->rects[i], &r, sizeof(r))) return;
    }
    list->rects[list->count++] = r;
}

/* A hit test is scoped to an app, which can own several overlapping
 * windows. Do not publish any child until its window has been verified. */
static void ax_snap_controls(macos_context_t *mac, int32_t gen, AXUIElementRef hit, SnapWindow front,
                             CGPoint point, bool controls, SnapRects *results, CGRect screen_frame,
                             CGFloat primary_h, float scale, int32_t max_w, int32_t max_h) {
    pid_t pid;
    if (AXUIElementGetPid(hit, &pid) || pid != front.pid) return;
    const void *attrs[] = {kAXPositionAttribute, kAXSizeAttribute, kAXRoleAttribute, kAXParentAttribute};
    CFArrayRef keys = CFArrayCreate(NULL, attrs, 4, NULL);
    if (!keys) return;
    SnapRects candidates = {0};
    AXUIElementRef cur = (AXUIElementRef)CFRetain(hit);
    for (int depth = 0; snap_current(mac, gen); depth++) {
        /* A deep web view may not reach its window in the bounded walk. */
        bool last = !cur || depth == SnapDepth;
        if (last) {
            if (cur) CFRelease(cur);
            cur = NULL;
            CFTypeRef owner = NULL;
            if (!candidates.count || AXUIElementCopyAttributeValue(hit, kAXWindowAttribute, &owner) || !owner) break;
            if (CFGetTypeID(owner) != AXUIElementGetTypeID()) {
                CFRelease(owner);
                break;
            }
            cur = (AXUIElementRef)owner;
        }
        CGRect rect;
        bool is_window;
        AXUIElementRef parent = ax_read_parent(cur, keys, controls, &rect, &is_window);
        if (is_window && !AXUIElementGetPid(cur, &pid) && pid == front.pid && same_window_frame(rect, front.frame))
            *results = candidates;
        CFRelease(cur);
        cur = parent;
        if (is_window || last) break;
        if (CGRectContainsPoint(rect, point)) {
            rect = CGRectIntersection(front.frame, rect);
            push_unique_rect(&candidates, cg_rect_to_display_pixels(rect, screen_frame, primary_h, scale, max_w, max_h));
        }
    }
    if (cur) CFRelease(cur);
    CFRelease(keys);
}

/* Query UI controls (via AXUIElement) and windows under cursor off the main thread. */
void macos_snap_query_async(void *ctx,
                            int32_t display_index,
                            snip_point_t point,
                            snip_snap_callback_t callback,
                            void *user_data) {
    assert(ctx != NULL);
    assert(callback != NULL);
    macos_context_t *mac = (macos_context_t *)ctx;
    if (display_index < 0 || display_index >= mac->display_count) {
        return;
    }

    macos_display_slot_t *slot = &mac->slots[display_index];
    CGRect screen_frame = slot->screen.frame;
    CGFloat primary_h = [NSScreen screens].firstObject.frame.size.height;
    float scale = slot->scale_factor;
    int32_t max_w = slot->pixel_width;
    int32_t max_h = slot->pixel_height;

    int32_t mode = snip_core_settings().detect_mode;
    int32_t gen = __atomic_add_fetch(&mac->snap_generation, 1, __ATOMIC_RELEASE);
    dispatch_async(mac->snap_queue, ^{
        if (!snap_current(mac, gen)) {
            return;
        }

        CGFloat screen_top_cg = primary_h - (screen_frame.origin.y + screen_frame.size.height);
        CGPoint cg_pt = CGPointMake(screen_frame.origin.x + (CGFloat)point.x / scale,
                                    screen_top_cg + (CGFloat)point.y / scale);

        SnapWindow front = snap_front(mac->snap_windows, mac->snap_count, cg_pt);
        if (!snap_current(mac, gen)) return;
        snip_rect_t window = cg_rect_to_display_pixels(front.frame, screen_frame, primary_h, scale, max_w, max_h);
        snip_rect_t display = {0, 0, max_w, max_h};
        bool refine = mode != 1 && front.id && front.pid > 0 && front.pid != getpid() && AXIsProcessTrusted();

        /* A slow app must not delay the first highlight in another window.
         * Within one window keep the precise highlight until AX catches up. */
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!snap_current(mac, gen)) return;
            if (refine && mac->snap_window == front.id && mac->snap_display == display_index) return;
            mac->snap_window = front.id;
            mac->snap_display = display_index;
            SnapRects preview = {0};
            push_unique_rect(&preview, window);
            push_unique_rect(&preview, display);
            callback(display_index, preview.rects, preview.count, user_data);
        });

        if (!refine) return;
        if (!mac->snap_ax_queue) mac->snap_ax_queue = dispatch_queue_create("sniplite.snap.ax", DISPATCH_QUEUE_SERIAL);
        dispatch_async(mac->snap_ax_queue, ^{
            if (!snap_current(mac, gen)) return;
            SnapRects results = {0};
            AXUIElementRef app = AXUIElementCreateApplication(front.pid);
            AXUIElementRef cur = NULL;
            if (app) {
                AXUIElementSetMessagingTimeout(app, 0.2f);
                AXUIElementCopyElementAtPosition(app, (float)cg_pt.x, (float)cg_pt.y, &cur);
                CFRelease(app);
            }
            if (cur) {
                ax_snap_controls(mac, gen, cur, front, cg_pt, mode == 0, &results, screen_frame,
                                 primary_h, scale, max_w, max_h);
                CFRelease(cur);
            }
            if (!snap_current(mac, gen)) return;
            push_unique_rect(&results, window);
            push_unique_rect(&results, display);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (snap_current(mac, gen)) callback(display_index, results.rects, results.count, user_data);
            });
        });
    });
}

static bool near_pixel_rect(snip_rect_t a, snip_rect_t b) {
    return abs(a.left - b.left) <= 4 && abs(a.top - b.top) <= 4 &&
           abs(a.right - b.right) <= 4 && abs(a.bottom - b.bottom) <= 4;
}

static int pixel_rect_mismatch(snip_rect_t a, snip_rect_t b) {
    int dl = abs(a.left - b.left), dt = abs(a.top - b.top);
    int dr = abs(a.right - b.right), db = abs(a.bottom - b.bottom);
    int m = dl > dt ? dl : dt;
    if (dr > m) m = dr;
    if (db > m) m = db;
    return m;
}

bool macos_capture_mask_window(void *ctx, int32_t display, snip_rect_t rect,
                               uint32_t *pixels, int32_t width, int32_t height) {
    macos_context_t *mac = ctx;
    if (!mac || !pixels || width <= 0 || height <= 0 || !mac->snap_windows) return false;
    if (display >= mac->display_count) return false;
    CGFloat primary_h = NSScreen.screens.firstObject.frame.size.height;
    bool matched = false;
    int best_delta = 5;
    float best_scale = 1;
    for (size_t i = 0; i < mac->snap_count; ++i) {
        SnapWindow window = mac->snap_windows[i];
        snip_rect_t local;
        float scale = 1;
        if (display >= 0) {
            macos_display_slot_t *slot = &mac->slots[display];
            scale = slot->scale_factor > 0 ? slot->scale_factor : 1;
            local = cg_rect_to_display_pixels(window.frame, slot->screen.frame, primary_h, scale,
                                              slot->pixel_width, slot->pixel_height);
        } else if (display == -1) {
            local = (snip_rect_t){
                (int32_t)llround(window.frame.origin.x),
                (int32_t)llround(window.frame.origin.y),
                (int32_t)llround(window.frame.origin.x + window.frame.size.width),
                (int32_t)llround(window.frame.origin.y + window.frame.size.height)
            };
        } else {
            return false;
        }
        if (!near_pixel_rect(local, rect)) continue;
        NSScreen *screen = display >= 0 ? mac->slots[display].screen : NSScreen.mainScreen;
        if (screen && CGRectEqualToRect(window.frame, CGRectMake(screen.frame.origin.x,
                primary_h - (screen.frame.origin.y + screen.frame.size.height),
                screen.frame.size.width, screen.frame.size.height)))
            continue;
        int delta = pixel_rect_mismatch(local, rect);
        if (best_delta >= 0 && delta >= best_delta) continue;
        best_delta = delta;
        best_scale = scale;
        matched = true;
    }
    if (!matched) return false;
    int radius = (int)llround(10.0 * best_scale);
    if (radius < 1) radius = 1;
    snip_core_mask_round_rect(pixels, width, height, radius);
    return true;
}

bool macos_capture_window_shape(void *ctx, int32_t display, snip_rect_t rect,
                                snip_rect_t *out_rect, int32_t *out_radius) {
    macos_context_t *mac = ctx;
    if (!mac || !out_rect || !out_radius || !mac->snap_windows) return false;
    if (display >= mac->display_count) return false;
    CGFloat primary_h = NSScreen.screens.firstObject.frame.size.height;
    bool matched = false;
    int best_delta = 5;
    float best_scale = 1;
    snip_rect_t best_local = {0};
    for (size_t i = 0; i < mac->snap_count; ++i) {
        SnapWindow window = mac->snap_windows[i];
        snip_rect_t local;
        float scale = 1;
        if (display >= 0) {
            macos_display_slot_t *slot = &mac->slots[display];
            scale = slot->scale_factor > 0 ? slot->scale_factor : 1;
            local = cg_rect_to_display_pixels(window.frame, slot->screen.frame, primary_h, scale,
                                              slot->pixel_width, slot->pixel_height);
        } else if (display == -1) {
            local = (snip_rect_t){
                (int32_t)llround(window.frame.origin.x),
                (int32_t)llround(window.frame.origin.y),
                (int32_t)llround(window.frame.origin.x + window.frame.size.width),
                (int32_t)llround(window.frame.origin.y + window.frame.size.height)
            };
        } else {
            return false;
        }
        if (!near_pixel_rect(local, rect)) continue;
        NSScreen *screen = display >= 0 ? mac->slots[display].screen : NSScreen.mainScreen;
        if (screen && CGRectEqualToRect(window.frame, CGRectMake(screen.frame.origin.x,
                primary_h - (screen.frame.origin.y + screen.frame.size.height),
                screen.frame.size.width, screen.frame.size.height)))
            continue;
        int delta = pixel_rect_mismatch(local, rect);
        if (matched && delta >= best_delta) continue;
        best_delta = delta;
        best_scale = scale;
        best_local = local;
        matched = true;
    }
    if (!matched) return false;
    int radius = (int)llround(10.0 * best_scale);
    if (radius < 1) radius = 1;
    *out_rect = best_local;
    *out_radius = radius;
    return true;
}
