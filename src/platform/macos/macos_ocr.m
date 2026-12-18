/*
 * macos_ocr.m
 *
 * Vision runs on demand on a serial queue. No bundled models, downloads,
 * subprocesses or temporary screenshot files.
 */

#import "macos_platform.h"
#import <Vision/Vision.h>
#include <dlfcn.h>
#include <stdlib.h>
#include <string.h>

static unsigned pending_ocr;

static dispatch_queue_t worker_queue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("sniplite.ocr", dispatch_queue_attr_make_with_qos_class(
            DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
    });
    return queue;
}

bool macos_ocr_active(void) {
    return pending_ocr != 0;
}

int macos_ocr_refresh(void) {
    snip_core_ocr_state(4); /* Built in; no install/remove controls. */
    return 4;
}

/* Vision uses normalized bottom-left coordinates; the core uses top-left pixels. */
static snip_rect_t pixel_rect(CGRect box, int w, int h) {
    return (snip_rect_t){
        MAX(0, MIN(w, (int)floor(CGRectGetMinX(box) * w))),
        MAX(0, MIN(h, (int)floor((1 - CGRectGetMaxY(box)) * h))),
        MAX(0, MIN(w, (int)ceil(CGRectGetMaxX(box) * w))),
        MAX(0, MIN(h, (int)ceil((1 - CGRectGetMinY(box)) * h)))
    };
}

static void add_row(NSMutableArray *rows, CGRect box, NSString *text, int w, int h) {
    if (!text.length || rows.count >= 4096) return;
    snip_rect_t r = pixel_rect(box, w, h);
    if (r.left >= r.right || r.top >= r.bottom) return;
    [rows addObject:@[@(r.left), @(r.top), @(r.right), @(r.bottom), text]];
}

/* A single Vision observation may span several table cells. Keep word boxes
 * so the shared formatter can recover gutters instead of flattening columns. */
static void add_observation(NSMutableArray *rows, VNRecognizedTextObservation *observation,
                            int w, int h, BOOL table) {
    VNRecognizedText *candidate = [observation topCandidates:1].firstObject;
    NSString *text = candidate.string;
    if (!text.length) return;
    if (!table) {
        add_row(rows, observation.boundingBox, text, w, h);
        return;
    }
    NSCharacterSet *spaces = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    NSMutableArray *words = [NSMutableArray array];
    for (NSUInteger offset = 0; offset < text.length;) {
        NSRange rest = NSMakeRange(offset, text.length - offset);
        NSRange gap = [text rangeOfCharacterFromSet:spaces options:0 range:rest];
        NSUInteger end = gap.location == NSNotFound ? text.length : gap.location;
        if (end > offset) {
            NSRange range = NSMakeRange(offset, end - offset);
            VNRectangleObservation *word = [candidate boundingBoxForRange:range error:NULL];
            if (!word) {
                add_row(rows, observation.boundingBox, text, w, h);
                return;
            }
            add_row(words, word.boundingBox, [text substringWithRange:range], w, h);
        }
        offset = end + 1;
    }
    if (words.count && rows.count + words.count <= 1024) [rows addObjectsFromArray:words];
    else add_row(rows, observation.boundingBox, text, w, h);
}

static NSData *format_rows(NSArray *rows, BOOL table) {
    size_t count = rows.count;
    if (!count) return NSData.data;
    if (count > 4096) return nil;
    size_t bytes = count * (sizeof(snip_rect_t) + sizeof(char *) + sizeof(size_t));
    snip_rect_t *rects = malloc(bytes);
    if (!rects) return nil;
    const char **texts = (const char **)(rects + count);
    size_t *lens = (size_t *)(texts + count);
    size_t cap = 1;
    for (size_t i = 0; i < count; i++) {
        NSArray *row = rows[i];
        rects[i] = (snip_rect_t){[row[0] intValue], [row[1] intValue], [row[2] intValue], [row[3] intValue]};
        texts[i] = [row[4] UTF8String];
        lens[i] = [row[4] lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
        cap += lens[i] + 65;
    }
    if (cap > 16 * 1024 * 1024) {
        free(rects);
        return nil;
    }
    char *text = malloc(cap);
    NSData *result = nil;
    if (text) {
        size_t length = table && count <= 1024 ?
            snip_core_format_ocr_table(rects, texts, lens, count, text, cap) : 0;
        if (!length) {
            for (size_t i = 0; i < count; i++) {
                if (i) text[length++] = '\n';
                memcpy(text + length, texts[i], lens[i]);
                length += lens[i];
            }
        }
        result = [NSData dataWithBytesNoCopy:text length:length freeWhenDone:YES];
    }
    free(rects);
    return result;
}

static NSData *recognize(CGImageRef image, int w, int h, BOOL table) {
    static void *vision;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        vision = dlopen("/System/Library/Frameworks/Vision.framework/Vision", RTLD_LAZY | RTLD_LOCAL);
    });
    if (!vision) return nil;
    VNRecognizeTextRequest *request = [NSClassFromString(@"VNRecognizeTextRequest") new];
    if (!request) return nil;
    request.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
    request.usesLanguageCorrection = NO;
    request.automaticallyDetectsLanguage = YES;
    /* Favor the user's languages, but only those this OS's Vision supports. */
    NSArray<NSString *> *supported = [request supportedRecognitionLanguagesAndReturnError:NULL];
    NSMutableArray<NSString *> *languages = [NSMutableArray array];
    for (NSString *preferred in NSLocale.preferredLanguages) {
        NSArray *matches = [NSBundle preferredLocalizationsFromArray:supported forPreferences:@[preferred]];
        for (NSString *match in matches)
            if (![languages containsObject:match]) [languages addObject:match];
    }
    if (languages.count) request.recognitionLanguages = languages;
    VNImageRequestHandler *handler = [[NSClassFromString(@"VNImageRequestHandler") alloc] initWithCGImage:image options:@{}];
    if (![handler performRequests:@[request] error:NULL]) return nil;
    NSMutableArray *rows = [NSMutableArray array];
    for (VNRecognizedTextObservation *observation in request.results)
        add_observation(rows, observation, w, h, table);
    return format_rows(rows, table);
}

bool macos_ocr_request(const uint32_t *px, int w, int h, int stride, void (^complete)(NSData *)) {
    if (!complete || !px || w <= 0 || h <= 0 || stride < w ||
        (size_t)w * h > (1u << 26) || pending_ocr >= 2) return false;
    /* Own the pixels before returning; the capture may close immediately. */
    CGImageRef image = macos_create_cgimage_from_bgra(px, w, h, stride);
    if (!image) return false;
    BOOL table = snip_core_settings().ocr_table;
    ++pending_ocr;
    dispatch_async(worker_queue(), ^{
        @autoreleasepool {
            NSData *text = recognize(image, w, h, table);
            CGImageRelease(image);
            dispatch_async(dispatch_get_main_queue(), ^{
                --pending_ocr;
                complete(text);
            });
        }
    });
    return true;
}
