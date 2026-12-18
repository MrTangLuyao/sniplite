#import "../macos_ocr.m"
#include <stdio.h>

#define CHECK(value) do { if (!(value)) { fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #value); return 1; } } while (0)

int main(void) {
    @autoreleasepool {
        snip_rect_t rect = pixel_rect(CGRectMake(0.1, 0.2, 0.3, 0.4), 1000, 1000);
        CHECK(rect.left == 100 && (rect.top == 399 || rect.top == 400) && rect.right == 400 && rect.bottom == 800);
        NSArray *rows = @[
            @[@10, @10, @90, @30, @"Name"], @[@200, @10, @280, @30, @"Value"],
            @[@10, @50, @90, @70, @"Apple"], @[@200, @50, @280, @70, @"42"]
        ];
        CHECK([[[NSString alloc] initWithData:format_rows(rows, YES) encoding:NSUTF8StringEncoding]
            isEqualToString:@"Name\tValue\nApple\t42"]);
        CHECK(format_rows(@[], YES).length == 0);
        CHECK(!macos_ocr_request(NULL, 1, 1, 1, ^(NSData *text) { (void)text; }));
        CHECK(!macos_ocr_request((const uint32_t *)"", 1, 1, 0, ^(NSData *text) { (void)text; }));

        int w = 800, h = 180, stride = 808;
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef cg = CGBitmapContextCreate(NULL, w, h, 8, stride * 4, space,
            kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
        CGColorSpaceRelease(space);
        CHECK(cg);
        CGContextSetRGBFillColor(cg, 1, 1, 1, 1);
        CGContextFillRect(cg, CGRectMake(0, 0, w, h));
        NSGraphicsContext *graphics = [NSGraphicsContext graphicsContextWithCGContext:cg flipped:NO];
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = graphics;
        [@"SNIPLITE 12345" drawAtPoint:NSMakePoint(24, 70) withAttributes:
            @{NSFontAttributeName: [NSFont systemFontOfSize:48], NSForegroundColorAttributeName:NSColor.blackColor}];
        [@"轻量截图" drawAtPoint:NSMakePoint(24, 15) withAttributes:
            @{NSFontAttributeName: [NSFont systemFontOfSize:36], NSForegroundColorAttributeName:NSColor.blackColor}];
        [NSGraphicsContext restoreGraphicsState];
        __block BOOL done = NO;
        __block BOOL blankDone = NO;
        __block BOOL blankOK = NO;
        __block NSString *recognized;
        CHECK(macos_ocr_request(CGBitmapContextGetData(cg), w, h, stride, ^(NSData *text) {
            recognized = [[NSString alloc] initWithData:text encoding:NSUTF8StringEncoding];
            done = YES;
        }));
        CHECK(macos_ocr_active());
        CGContextSetRGBFillColor(cg, 1, 1, 1, 1);
        CGContextFillRect(cg, CGRectMake(0, 0, w, h));
        CHECK(macos_ocr_request(CGBitmapContextGetData(cg), w, h, stride, ^(NSData *text) {
            blankOK = text && text.length == 0;
            blankDone = YES;
        }));
        CHECK(!macos_ocr_request(CGBitmapContextGetData(cg), w, h, stride, ^(NSData *text) { (void)text; }));
        /* Releasing the source proves the async request owns its pixels. */
        CGContextRelease(cg);
        double deadline = CFAbsoluteTimeGetCurrent() + 60;
        while ((!done || !blankDone) && CFAbsoluteTimeGetCurrent() < deadline)
            CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, true);
        CHECK(done && blankDone && blankOK && !macos_ocr_active());
        CHECK([recognized containsString:@"SNIPLITE"] && [recognized containsString:@"12345"]);
        CHECK([recognized containsString:@"轻量截图"]);
        printf("Native OCR passed: %s; padded pixels, blank image and queue limit passed\n", recognized.UTF8String);
    }
    return 0;
}
