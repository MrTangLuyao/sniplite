/* Run on a Mac with a window server via scripts/macos/test_pins.sh. */
#undef main
#undef NDEBUG
#import "macos_config.m"
#import "macos_io.m"

static void press(SnipPinPanel *pin, unsigned short code) {
    NSEvent *event = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
        modifierFlags:code == kVK_Escape ? 0 : NSEventModifierFlagOption timestamp:0
        windowNumber:pin.windowNumber context:nil characters:@"" charactersIgnoringModifiers:@""
        isARepeat:NO keyCode:code];
    assert([pin handleKey:event]);
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
        active_config = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        macos_context_t mac = {0};
        snip_platform_t platform = {.context = &mac, .history = macos_history};
        assert(snip_core_init(&platform));
        static uint32_t pixels[320 * 160];
        for (int i = 0; i < 320 * 160; ++i) pixels[i] = 0xff326799;
        assert(macos_history(&mac, REC_ADD, pixels, 320, 160));
        assert(macos_history(&mac, REC_ADD, pixels, 240, 128));
        CGImageRef image = macos_create_cgimage_from_bgra(pixels, 320, 160, 320);
        assert(create_pin_from_cgimage(&mac, image, NSMakeRect(60, 60, 160, 80), 2, nil, nil));
        assert(macos_history(&mac, REC_ADD_PIN, pixels, 320, 160));
        SnipPinPanel *pin = latest_panel(&mac);
        [pin zoomTo:0.75 steps:0 around:pin.frame.origin];
        NSRect frame = pin.frame;
        CGFloat zoom = pin.zoomFactor;
        NSInteger number = pin.windowNumber;
        CALayer *layer = pin.contentView.layer;
        for (unsigned i = 0; i < 100; ++i) {
            @autoreleasepool {
                press(pin, i % 4 < 2 ? kVK_UpArrow : kVK_DownArrow);
                assert([(__bridge NSArray *)mac.pin_windows count] == 1);
                assert(latest_panel(&mac) == pin && pin.visible && pin.windowNumber == number);
                assert(pin.contentView.layer == layer && pin.zoomFactor == zoom);
                assert((pin.historySerial == (unsigned[]){2, 1, 2, 3}[i % 4]));
                assert(CGImageGetWidth(pin.pinImage) == (i % 2 ? 320 : 240));
                assert(recall_count(false) == 3 && !recall_count(true));
            }
        }
        press(pin, kVK_UpArrow);
        press(pin, kVK_Escape);
        assert(pin.windowNumber == number && pin.visible && !pin.historySerial);
        assert(pin.pinImage == image && NSEqualRects(pin.frame, frame));
        /* A second ordinary pin must not be replaced by a request to
         * reopen the history already shown in the first one. */
        press(pin, kVK_UpArrow);
        assert(create_pin_from_cgimage(&mac, image, NSMakeRect(280, 60, 160, 80), 2, nil, @"other"));
        SnipPinPanel *other = latest_panel(&mac);
        NSInteger otherNumber = other.windowNumber;
        for (int i = 0; i < 4; ++i) {
            assert(macos_history(&mac, REC_LATEST, NULL, 0, 0));
            assert(latest_panel(&mac) == pin && pin.windowNumber == number && pin.historySerial == 3);
            assert([(__bridge NSArray *)mac.pin_windows count] == 2);
            assert(other.windowNumber == otherNumber && other.visible && !other.historySerial);
            assert([other.originalText isEqualToString:@"other"] && other.pinImage == image);
        }
        press(pin, kVK_Escape);
        assert(pin.windowNumber == number && pin.pinImage == image);
        assert(macos_history(&mac, REC_CLEAR, NULL, 0, 0));
        assert(create_pin_from_cgimage(&mac, image, NSMakeRect(460, 60, 160, 80), 2, nil, @"older"));
        [latest_panel(&mac) closePin];
        [other closePin];
        press(pin, kVK_UpArrow);
        assert([pin.originalText isEqualToString:@"other"]);
        assert(macos_history(&mac, REC_RESTORE, NULL, 0, 0));
        SnipPinPanel *restored = latest_panel(&mac);
        assert(restored != pin && [restored.originalText isEqualToString:@"other"]);
        assert(pin.windowNumber == number && [(__bridge NSArray *)mac.pin_windows count] == 2);
        press(pin, kVK_DownArrow);
        assert([pin.zoomBadge.stringValue isEqualToString:@"2 / 2"]);
        press(pin, kVK_UpArrow);
        assert([pin.originalText isEqualToString:@"older"] && [pin.zoomBadge.stringValue isEqualToString:@"1 / 2"]);
        assert(recall_count(true) == 1 && [(__bridge NSArray *)mac.pin_windows count] == 2);
        press(pin, kVK_Escape);
        assert(pin.windowNumber == number && pin.pinImage == image && !pin.historySerial);
        assert(restored.visible && [restored.originalText isEqualToString:@"other"]);
        [restored closePin];
        assert(macos_history(&mac, REC_CLEAR, NULL, 0, 0));
        assert(macos_history(&mac, REC_ADD, pixels, 320, 160));
        assert(macos_history(&mac, REC_LATEST, NULL, 0, 0));
        SnipPinPanel *browser = latest_panel(&mac);
        assert(browser != pin && browser.historySerial);
        assert(macos_history(&mac, REC_LATEST, NULL, 0, 0));
        assert(latest_panel(&mac) == browser && [(__bridge NSArray *)mac.pin_windows count] == 2);
        press(browser, kVK_Escape);
        assert(latest_panel(&mac) == pin && !recall_count(true));
        CGImageRelease(image);
        [pin closePin];
        assert(!latest_panel(&mac) && recall_count(true) == 1);
        assert(macos_history(&mac, REC_CLEAR, NULL, 0, 0));
        uint16_t linear[64 * 64 * 4];
        for (int i = 0; i < 64 * 64; ++i)
            memcpy(linear + i * 4, (uint16_t[]){0x4200, 0x3c00, 0x3800, 0x3c00}, 8);
        assert(recall_push((recall_info){.width = 64, .height = 64, .white = 1}, linear, NULL));
        assert(macos_history(&mac, REC_LATEST, NULL, 0, 0));
        image = CGImageRetain(latest_panel(&mac).pinImage);
        [latest_panel(&mac) closePin];
        assert(create_pin_from_cgimage(&mac, image, NSMakeRect(60, 60, 32, 32), 2, nil, nil));
        CGImageRelease(image);
        assert(macos_history(&mac, REC_ADD_PIN, pixels, 64, 64));
        assert(recent_count == 2 && recent[1].info.white == 1);
        uint16_t copy[64 * 64 * 4];
        assert(recall_read(&recent[1], copy, NULL) && !memcmp(linear, copy, sizeof linear));
        [latest_panel(&mac) closePin];
        snip_core_shutdown();
        puts("Pin paging, repeated history requests, independent pins, restore and HDR passed.");
    }
}
