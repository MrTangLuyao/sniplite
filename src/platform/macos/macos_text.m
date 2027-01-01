/*
 * macos_text.m
 *
 * Native CoreText measurement and 8-bit alpha glyph rasterization.
 */

#import "macos_platform.h"
#import <CoreText/CoreText.h>
#include <string.h>

/* Build a CoreText font matching the shared snip_font_t descriptor. */
static CTFontRef create_ct_font(const snip_font_t *font) {
    CTFontRef base = NULL;
    if (font->family && *font->family) {
        NSString *name = [NSString stringWithUTF8String:font->family];
        if (name) base = (__bridge_retained CTFontRef)[NSFontManager.sharedFontManager
            fontWithFamily:name traits:0 weight:5 size:font->pixel_size];
    }
    if (!base) {
        CTFontUIFontType type = font->bold ? kCTFontUIFontEmphasizedSystem : kCTFontUIFontSystem;
        base = font->monospace ?
            CTFontCreateWithName(CFSTR("Menlo"), (CGFloat)font->pixel_size, NULL) :
            CTFontCreateUIFontForLanguage(type, (CGFloat)font->pixel_size, NULL);
        if (!font->monospace && !font->italic) return base;
    }
    if (!font->bold && !font->italic) return base;
    CTFontSymbolicTraits traits = (font->italic ? kCTFontItalicTrait : 0) |
                                  (font->bold ? kCTFontBoldTrait : 0);
    CTFontRef styled = CTFontCreateCopyWithSymbolicTraits(base, 0, NULL, traits, traits);
    if (!styled && font->bold && font->italic)
        styled = CTFontCreateCopyWithSymbolicTraits(base, 0, NULL, kCTFontBoldTrait, kCTFontBoldTrait);
    if (!styled) return base;
    CFRelease(base);
    return styled;
}

/* A Latin italic face can still fall back to upright CJK glyphs. Check
 * each resolved run so native italic glyphs never receive a second slant. */
static const CGAffineTransform oblique = { 1, 0, 0.20, 1, 0, 0 };

static bool upright(CTRunRef run) {
    CTFontRef face = CFDictionaryGetValue(CTRunGetAttributes(run), kCTFontAttributeName);
    return !face || !(CTFontGetSymbolicTraits(face) & kCTFontItalicTrait);
}

static CFArrayRef runs_to_slant(CTLineRef line, bool italic) {
    if (!italic) return NULL;
    CFArrayRef runs = CTLineGetGlyphRuns(line);
    const CFIndex n = CFArrayGetCount(runs);
    for (CFIndex i = 0; i < n; ++i)
        if (upright(CFArrayGetValueAtIndex(runs, i))) return runs;
    return NULL;
}

/* Include overhanging strokes (notably italic capitals and lowercase j)
 * without losing the advance of trailing spaces. */
static CGFloat text_origin(CTLineRef line, CFArrayRef slant, double *width) {
    CGRect ink = CTLineGetBoundsWithOptions(line, kCTLineBoundsUseGlyphPathBounds);
    if (CGRectIsEmpty(ink)) return 1;
    if (slant) ink = CGRectUnion(ink, CGRectApplyAffineTransform(ink, oblique));
    CGFloat shift = ceil(fmax(0, -CGRectGetMinX(ink)));
    if (width) *width = fmax(*width, CGRectGetMaxX(ink)) + shift;
    return 1 + shift;
}

/* Measure UTF-8 string bounding box using CoreText. */
snip_size_t macos_text_measure(void *ctx, const snip_font_t *font, const char *text_utf8, size_t len) {
    (void)ctx;
    snip_size_t out = { 0, 0 };
    if (font == NULL || text_utf8 == NULL || len == 0) {
        return out;
    }

    NSString *str = [[NSString alloc] initWithBytes:text_utf8 length:len encoding:NSUTF8StringEncoding];
    if (str == nil) {
        return out;
    }

    CTFontRef ct_font = create_ct_font(font);
    NSDictionary *attrs = @{ (__bridge NSString *)kCTFontAttributeName: (__bridge id)ct_font };
    NSAttributedString *attr_str = [[NSAttributedString alloc] initWithString:str attributes:attrs];
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)attr_str);

    CGFloat ascent = 0, descent = 0, leading = 0;
    double width = CTLineGetTypographicBounds(line, &ascent, &descent, &leading);
    text_origin(line, runs_to_slant(line, font->italic), &width);
    out.width = (int32_t)ceil(width) + 2;
    out.height = (int32_t)ceil(ascent + descent + leading) + 2;

    CFRelease(line);
    CFRelease(ct_font);
    return out;
}

/* Rasterize UTF-8 text into an 8-bit grayscale alpha buffer for SIMD blitting. */
void macos_text_rasterize(void *ctx,
                          const snip_font_t *font,
                          const char *text_utf8,
                          size_t len,
                          uint8_t *alpha_buf,
                          int32_t width,
                          int32_t height,
                          int32_t stride_bytes) {
    (void)ctx;
    if (font == NULL || text_utf8 == NULL || len == 0 || alpha_buf == NULL || width <= 0 || height <= 0) {
        return;
    }

    NSString *str = [[NSString alloc] initWithBytes:text_utf8 length:len encoding:NSUTF8StringEncoding];
    if (str == nil) {
        return;
    }

    CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
    CGContextRef cg = CGBitmapContextCreate(alpha_buf,
                                            (size_t)width,
                                            (size_t)height,
                                            8,
                                            (size_t)stride_bytes,
                                            gray,
                                            (CGBitmapInfo)kCGImageAlphaNone);
    CGColorSpaceRelease(gray);
    if (cg == NULL) {
        return;
    }

    CGContextSetAllowsAntialiasing(cg, true);
    CGContextSetShouldAntialias(cg, true);
    /* This is a coverage mask, not a display. Font smoothing would add
     * contrast to the strokes before the shared compositor blends them. */
    CGContextSetAllowsFontSmoothing(cg, false);
    CGContextSetShouldSmoothFonts(cg, false);

    CTFontRef ct_font = create_ct_font(font);
    CGColorRef white = CGColorCreateGenericGray(1.0, 1.0);
    NSDictionary *attrs = @{
        (__bridge NSString *)kCTFontAttributeName: (__bridge id)ct_font,
        (__bridge NSString *)kCTForegroundColorAttributeName: (__bridge id)white
    };
    NSAttributedString *attr_str = [[NSAttributedString alloc] initWithString:str attributes:attrs];
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)attr_str);

    CGFloat ascent = 0, descent = 0, leading = 0;
    CTLineGetTypographicBounds(line, &ascent, &descent, &leading);
    CFArrayRef runs = runs_to_slant(line, font->italic);
    const CGFloat x = text_origin(line, runs, NULL), y = ceil(descent) + 1;
    if (!runs) {
        CGContextSetTextPosition(cg, x, y);
        CTLineDraw(line, cg);
    } else {
        CGContextTranslateCTM(cg, x, y);
        const CFIndex n = CFArrayGetCount(runs);
        for (CFIndex i = 0; i < n; ++i) {
            CTRunRef run = CFArrayGetValueAtIndex(runs, i);
            CGContextSaveGState(cg);
            CGContextSetTextMatrix(cg, CGAffineTransformIdentity);
            if (upright(run)) CGContextConcatCTM(cg, oblique);
            CTRunDraw(run, cg, CFRangeMake(0, 0));
            CGContextRestoreGState(cg);
        }
    }

    CFRelease(line);
    CGColorRelease(white);
    CFRelease(ct_font);
    CGContextRelease(cg);
}
