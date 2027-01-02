/*
 * macos_image.m
 *
 * Synchronous ImageIO exports and retained CoreGraphics image storage.
 */

#import "macos_platform.h"
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

/* A screen frame can inherit headroom from another window. Preserve SDR
 * reference white even when drawing a small part of that frame. */
void macos_draw_srgb(CGContextRef dc, CGRect rect, CGImageRef image) {
    if (@available(macOS 15.0, *)) {
        if (CGImageGetContentHeadroom(image) > 1 &&
            CGContextDrawImageApplyingToneMapping(dc, rect, image, kCGToneMappingNone, NULL)) return;
    }
    CGContextDrawImage(dc, rect, image);
}

/* The desktop's headroom includes highlights outside the selection. */
float macos_content_headroom(CGImageRef image) {
    if (@available(macOS 26.0, *)) {
        float peak = CGImageCalculateContentHeadroom(image);
        return peak > 1.005f ? peak : 1;
    }
    if (@available(macOS 15.0, *)) {
        /* Older systems lack a content scan. Inspect the linear crop in
         * small strips to avoid a second full-size floating-point image. */
        size_t w = CGImageGetWidth(image), h = CGImageGetHeight(image);
        CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearSRGB);
        CGContextRef dc = CGBitmapContextCreate(NULL, w, 16, 16, w * 8, cs,
            kCGBitmapByteOrder16Little | kCGImageAlphaPremultipliedLast | kCGBitmapFloatComponents);
        CGColorSpaceRelease(cs);
        if (!dc) return fmaxf(1, CGImageGetContentHeadroom(image));
        CGContextSetBlendMode(dc, kCGBlendModeCopy);
        const __fp16 *p = CGBitmapContextGetData(dc);
        float peak = 1;
        for (size_t y = 0; y < h; y += 16) {
            CGContextDrawImage(dc, CGRectMake(0, 16.0 + y - h, w, h), image);
            for (size_t i = 0; i < w * MIN(16, h - y) * 4; i += 4)
                peak = fmaxf(peak, p[i] * 0.2126f + p[i+1] * 0.7152f + p[i+2] * 0.0722f);
        }
        CGContextRelease(dc);
        return peak > 1.005f ? peak : 1;
    }
    return 1;
}

/* Only SDR exports roll off highlights. Samples and live pins keep their
 * original reference white even on a desktop playing HDR content. */
void macos_draw_sdr(CGContextRef dc, CGRect rect, CGImageRef image) {
    if (@available(macOS 15.0, *)) {
        if (CGImageGetContentHeadroom(image) > 1) {
            float peak = macos_content_headroom(image);
            if (peak > 1) {
                CGImageRef tagged = CGImageCreateCopyWithContentHeadroom(peak, image);
                bool ok = CGContextDrawImageApplyingToneMapping(dc, rect, tagged ?: image,
                                                                kCGToneMappingReferenceWhiteBased, NULL);
                if (tagged) CGImageRelease(tagged);
                if (ok) return;
            }
        }
    }
    macos_draw_srgb(dc, rect, image);
}

/* PQ files can declare much more headroom than their actual pixels need.
 * Display native values once and release EDR when a pin becomes SDR. */
void macos_layer_image(CALayer *layer, CGImageRef image) {
    CGColorSpaceRef space = CGImageGetColorSpace(image);
    BOOL hdr = space && CGColorSpaceUsesITUR_2100TF(space);
    if (@available(macOS 15.0, *)) {
        hdr |= CGImageGetContentHeadroom(image) > 1;
        layer.toneMapMode = hdr ? CAToneMapModeNever : CAToneMapModeAutomatic;
    }
    if (@available(macOS 26.0, *))
        layer.preferredDynamicRange = hdr ? CADynamicRangeHigh : CADynamicRangeStandard;
    else
        layer.wantsExtendedDynamicRangeContent = hdr;
    layer.contents = (__bridge id)image;
}

/* owner is NULL for borrowed pixels. */
static void release_pixels(void *owner, const void *data, size_t size) {
    (void)data;
    (void)size;
    free(owner);
}

static CGImageRef packed_image(const uint32_t *px, int32_t w, int32_t h, uint32_t *owner) {
    size_t row_bytes = (size_t)w * 4;
    CGDataProviderRef provider = CGDataProviderCreateWithData(owner, px, row_bytes * h, release_pixels);
    if (!provider) {
        free(owner);
        return NULL;
    }
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGBitmapInfo info = kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst;
    CGImageRef img = CGImageCreate(w, h, 8, 32, row_bytes, cs, info, provider, NULL, false, kCGRenderingIntentDefault);
    CGColorSpaceRelease(cs);
    CGDataProviderRelease(provider);
    return img;
}

/* A transformed pin already owns a contiguous buffer. */
CGImageRef macos_take_bgra(uint32_t *pixels, int32_t w, int32_t h) {
    return packed_image(pixels, w, h, pixels);
}

/* Immediate drawing only. The caller keeps the storage until CGImageRelease. */
CGImageRef macos_borrow_bgra(const uint32_t *pixels, int32_t w, int32_t h) {
    return packed_image(pixels, w, h, NULL);
}

/* Layers and asynchronous work must retain their own pixels. */
CGImageRef macos_create_cgimage_from_bgra(const uint32_t *px, int32_t w, int32_t h, int32_t stride) {
    if (!px || w <= 0 || h <= 0 || stride < w) return NULL;
    size_t row_bytes = (size_t)w * 4;
    uint32_t *copy = malloc(row_bytes * h);
    if (!copy) return NULL;
    if (w == stride) {
        memcpy(copy, px, row_bytes * h);
    } else {
        for (int32_t y = 0; y < h; y++) {
            memcpy(copy + (size_t)y * w, px + (size_t)y * stride, row_bytes);
        }
    }
    if (snip_core_has_transparency(copy, w, h, w)) {
        for (int32_t i = 0; i < w * h; ++i) {
            uint32_t pixel = copy[i];
            unsigned alpha = pixel >> 24;
            if (alpha == 255) continue;
            if (!alpha) { copy[i] = 0; continue; }
            copy[i] = (alpha << 24) |
                      ((((pixel >> 16) & 255) * alpha / 255) << 16) |
                      ((((pixel >> 8) & 255) * alpha / 255) << 8) |
                      ((pixel & 255) * alpha / 255);
        }
    }
    return macos_take_bgra(copy, w, h);
}

/* Only borrow through ImageIO finalization. A padded crop may have no
 * trailing padding on its last row, so pack it before handing it to CG. */
static CGImageRef for_encoding(const uint32_t *px, int32_t w, int32_t h, int32_t stride) {
    if (stride != w || (px && snip_core_has_transparency(px, w, h, stride)))
        return macos_create_cgimage_from_bgra(px, w, h, stride);
    return px && w > 0 && h > 0 ? packed_image(px, w, h, NULL) : NULL;
}

/* ImageIO otherwise clips floating-point highlights to white. Keep the
 * original pin intact and convert only when copying or saving. */
static CGImageRef export_image(CGImageRef img, bool hdr) {
    size_t w = CGImageGetWidth(img), h = CGImageGetHeight(img);
    if (!hdr && CGImageGetBitsPerComponent(img) <= 8) return CGImageRetain(img);
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(hdr ? kCGColorSpaceITUR_2100_PQ : kCGColorSpaceSRGB);
    CGBitmapInfo info = hdr ? kCGBitmapByteOrder16Little | kCGImageAlphaPremultipliedLast :
                              kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst;
    CGContextRef dc = CGBitmapContextCreate(NULL, w, h, hdr ? 16 : 8, w * (hdr ? 8 : 4), cs, info);
    CGColorSpaceRelease(cs);
    if (!dc) return NULL;
    CGContextSetBlendMode(dc, kCGBlendModeCopy);
    CGRect bounds = CGRectMake(0, 0, w, h);
    if (hdr) CGContextDrawImage(dc, bounds, img);
    else macos_draw_sdr(dc, bounds, img);
    CGImageRef result = CGBitmapContextCreateImage(dc);
    CGContextRelease(dc);
    return result;
}

static bool encode(CGImageRef img, CGImageDestinationRef dest, snip_image_format_t format) {
    if (!dest) return false;
    unsigned quality = format == SNIP_FORMAT_JPEG ? snip_core_jpeg_quality() : 0;
    NSDictionary *options = quality ? @{(__bridge NSString *)kCGImageDestinationLossyCompressionQuality: @(quality / 100.0)} : nil;
    CGImageDestinationAddImage(dest, img, (__bridge CFDictionaryRef)options);
    bool ok = CGImageDestinationFinalize(dest);
    CFRelease(dest);
    return ok;
}

static bool copy_image(CGImageRef img, NSPasteboard *pb, bool hdr) {
    CGImageRef out = export_image(img, hdr);
    if (!out) return false;
    NSMutableData *png = [NSMutableData data];
    bool ok = encode(out, CGImageDestinationCreateWithData((__bridge CFMutableDataRef)png,
            (__bridge CFStringRef)UTTypePNG.identifier, 1, NULL), SNIP_FORMAT_PNG);
    CGImageRelease(out);
    if (!ok) return false;
    if (hdr) {
        CGImageRef sdr = export_image(img, false);
        if (!sdr) return false;
        ok = macos_write_hdr(pb, png, sdr);
        CGImageRelease(sdr);
        return ok;
    }
    [pb clearContents];
    return [pb setData:png forType:NSPasteboardTypePNG];
}

bool macos_copy_cgimage(CGImageRef img, NSPasteboard *pb) {
    return img && copy_image(img, pb, snip_core_settings().hdr_output && macos_has_hdr_pixels(img));
}

bool macos_clipboard_write_image(void *ctx, const uint32_t *px, int32_t w, int32_t h, int32_t stride) {
    (void)ctx;
    CGImageRef img = for_encoding(px, w, h, stride);
    bool ok = img && copy_image(img, NSPasteboard.generalPasteboard, false);
    if (img) CGImageRelease(img);
    if (!ok && snip_core_is_capturing()) macos_image_error(macos_label("Copy failed"));
    return ok;
}

static UTType *image_type(snip_image_format_t format) {
    return format == SNIP_FORMAT_JPEG ? UTTypeJPEG : format == SNIP_FORMAT_BMP ? UTTypeBMP : UTTypePNG;
}

/* Write directly to the exclusive temporary file. A failed short write
 * must reject the image even if ImageIO subsequently reports success. */
static size_t image_write(void *info, const void *bytes, size_t size) {
    int *fd = info;
    size_t sent = 0;
    while (sent < size) {
        ssize_t n = write(*fd, (const uint8_t *)bytes + sent, size - sent);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) { *fd = -1; break; }
        sent += n;
    }
    return sent;
}

bool macos_encode_fd(macos_context_t *mac, int fd, const uint32_t *px, int w, int h, snip_image_format_t format,
                     const uint8_t *png, size_t length) {
    if (png && format == SNIP_FORMAT_PNG) return length && image_write(&fd, png, length) == length;
    CGImageRef source = macos_selection_image(mac, w, h);
    bool hdr = format == SNIP_FORMAT_PNG && snip_core_settings().hdr_output && macos_has_hdr_pixels(source);
    CGImageRef img = source ? export_image(source, hdr) : for_encoding(px, w, h, w);
    if (source) CGImageRelease(source);
    if (!img) return false;
    const CGDataConsumerCallbacks callbacks = {image_write, NULL};
    CGDataConsumerRef sink = CGDataConsumerCreate(&fd, &callbacks);
    bool ok = sink && encode(img, CGImageDestinationCreateWithDataConsumer(sink,
        (__bridge CFStringRef)image_type(format).identifier, 1, NULL), format);
    if (sink) CGDataConsumerRelease(sink);
    CGImageRelease(img);
    return ok && fd >= 0;
}

bool macos_save_cgimage(CGImageRef img, NSURL *url, snip_image_format_t format) {
    if (!img || !url) return false;
    CGImageRef out = export_image(img, format == SNIP_FORMAT_PNG && snip_core_settings().hdr_output && macos_has_hdr_pixels(img));
    if (!out) return false;
    bool ok = encode(out, CGImageDestinationCreateWithURL((__bridge CFURLRef)url,
        (__bridge CFStringRef)image_type(format).identifier, 1, NULL), format);
    CGImageRelease(out);
    return ok;
}

bool macos_save_bgra(const uint32_t *px, int32_t w, int32_t h, int32_t stride, NSURL *url, snip_image_format_t format) {
    CGImageRef img = for_encoding(px, w, h, stride);
    if (!img) return false;
    bool ok = url && encode(img, CGImageDestinationCreateWithURL((__bridge CFURLRef)url,
        (__bridge CFStringRef)image_type(format).identifier, 1, NULL), format);
    CGImageRelease(img);
    return ok;
}
