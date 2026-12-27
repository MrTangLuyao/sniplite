#undef NDEBUG
#include <assert.h>
#include <stddef.h>
#include <stdio.h>
#include <stdatomic.h>
#ifdef _WIN32
#include <windows.h>
static const WCHAR *win_config_name(void) { return NULL; }
#else
#include <sys/stat.h>
#include <unistd.h>
static size_t macos_config_path(void *ctx, char *out, size_t cap) { return 0; }
#endif
#include "snip_core.h"
/* Stall only the writer, without relying on filesystem timing. */
static atomic_int gate;
static void wait_tick(void) {
#ifdef _WIN32
    Sleep(1);
#else
    usleep(1000);
#endif
}

static size_t test_write(const void *pixels, size_t size, size_t n, FILE *f) {
    if (atomic_load(&gate) < 0) return 0;
    if (atomic_load(&gate) == 1) {
        atomic_store(&gate, 2);
        for (int i = 0; i < 5000 && atomic_load(&gate) == 2; ++i) wait_tick();
        assert(atomic_load(&gate) != 2);
    }
    return fwrite(pixels, size, n, f);
}
#define fwrite test_write
#include "recall.h"
#undef fwrite

static unsigned mode = 2;
unsigned snip_core_history_mode(void) { return mode; }

static atomic_int released;
static void release_source(void *source) {
    free(source);
    atomic_fetch_add(&released, 1);
}
static bool render_source(void *source, void *dest) {
    memcpy(dest, source, 16);
    return true;
}

int main(void) {
    uint16_t hdr[] = {0x4000,0x3c00,0,0x3c00, 0,0,0,0x3c00}, linear[8];
    uint32_t bgra[] = {0xff123456,0xffabcdef}, image[2];
    uint16_t caption[] = {0x6587,0x5b57,0xd83c,0xdf40}, text[4];
    recall_info shot = {.width = 2, .height = 1, .white = 2};
    recall_info pin = {2, 1, -12, 34, 50, 25, 4, 0};
    recall_anchor anchor = {0};
    recall_rect old = {-900, 80, 480, 240}, work = {-1200, 0, 1200, 800};
    recall_view page = recall_layout(&anchor, old, work, -800, 100, 640, 320, 0.75);
    assert(!memcmp(&page.frame, &old, sizeof old) && page.zoom == 0.75);
    page = recall_layout(&anchor, old, work, -430, 310, 160, 100, 0.75);
    assert(page.frame.w == 120 && page.frame.h == 75);
    assert(page.frame.x <= -430 && page.frame.x + 120 > -430);
    assert(page.frame.y <= 310 && page.frame.y + 75 > 310);
    page = recall_layout(&anchor, page.frame, work, -430, 310, 640, 320, 0.75);
    assert(!memcmp(&page.frame, &old, sizeof old));
    page = recall_layout(&anchor, old, work, 200, 400, 400, 400, 0.75);
    assert(page.frame.x == old.x && page.frame.y == old.y && page.frame.h == 300);
    page = recall_layout(&anchor, old, work, -600, 180, 3200, 1600, 1);
    assert(page.zoom == 0.375 && page.frame.w == 1200 && page.frame.h == 600);
    page = recall_layout(&anchor, page.frame, work, -600, 180, 640, 320, 0.75);
    assert(!memcmp(&page.frame, &old, sizeof old));
    page.frame.x += 20;
    page = recall_layout(&anchor, page.frame, work, -600, 180, 640, 320, 0.75);
    assert(page.frame.x == old.x + 20);
    unsigned count;
    assert(recall_page(0, 0, -1) < 0 && recall_page(0, 0, 1) < 0);
    assert(recall_push(shot, hdr, NULL));
    recall_id source = recent[0].serial;
    assert(recall_page(0, source, -1) < 0 && recall_page(0, source, 1) < 0);
    assert(recall_badge(source, &count) == 1 && count == 1);
    assert(recall_push(pin, bgra, caption));
    assert(recall_page(0, source, -1) == 1 && recall_page(0, source, 1) == 1);
    assert(recall_page(recent[1].serial, 0, -1) < 0);
    assert(recall_page(0, 0, -1) == 0 && recall_page(0, 0, 1) == 0);
    assert(recall_push(shot, hdr, NULL));
    assert(recall_page(0, recent[2].serial, -1) == 0 && recall_page(0, source, 1) == 2);
    assert(recall_page(source, 0, 1) == 2 && recall_page(recent[2].serial, 0, -1) == 0);
    assert(recall_badge(source, &count) == 1 && count == 2);
    assert(recall_badge(recent[2].serial, &count) == 2 && count == 2);
    assert(recall_badge(recent[1].serial, &count) == 1 && count == 1);
    recall_drop(2);
    assert(recall_count(true) == 1 && recall_count(false) == 1);
    recall_sync(false);
    assert(recent[0].data->file && !recent[0].data->pixels && recent[1].data->file && !recent[1].data->pixels);
#ifndef _WIN32
    struct stat st;
    int fd = fileno(recent[0].data->file);
    assert(!fstat(fd, &st) && !st.st_nlink && !(st.st_mode & 077));
    assert(fcntl(fd, F_GETFD) & FD_CLOEXEC);
#endif
    for (unsigned i = 0; i < 3; i++) {
        mode = i == 1 ? 1 : 2;
        recall_command(REC_SETTINGS, NULL, 0, 0);
        recall_sync(false);
        assert(recent_count == 2 && (recent[0].data->file != NULL) == (mode == 2));
        assert(recall_read(&recent[0], linear, NULL) && !memcmp(hdr, linear, sizeof(hdr)));
        assert(recall_read(&recent[1], image, text) && !memcmp(image, bgra, sizeof(bgra)));
        assert(!memcmp(text, caption, sizeof(text)) && recent[1].info.x == -12);
        assert(recent[0].info.white == 2 && recent[1].info.view_w == 50);
    }
    for (unsigned i = 0; i < RECALL_COUNT; ++i) assert(recall_push(shot, hdr, NULL));
    assert(recent_count == RECALL_COUNT && !recall_count(true));
    assert(recall_find(false, 0, -1) == RECALL_COUNT - 1);
    assert(recall_find(false, recent[1].serial, -1) == 0);
    assert(recall_find(false, recent[1].serial, 1) == 2);
    assert(recall_badge(recent[0].serial, &count) == 3 && count == RECALL_COUNT + 2);
    assert(recall_badge(recent[RECALL_COUNT - 1].serial, &count) == RECALL_COUNT + 2 && count == RECALL_COUNT + 2);
    recall_trim(RECALL_DISK_LIMIT - sizeof(hdr), 0);
    assert(recent_count == 1);
    const recall_info large = {.width = 5120, .height = 4096};
    assert(recall_accept(large));
    mode = 1;
    assert(!recall_accept(large));
    mode = 0;
    recall_command(REC_SETTINGS, NULL, 0, 0);
    assert(!recent_count && !recall_push(shot, hdr, NULL));
    mode = 2;
    assert(recall_push(pin, bgra, caption));
    recall_command(REC_CLEAR, NULL, 0, 0);
    assert(!recent_count && recall_push(shot, hdr, NULL));
    recall_command(REC_EXIT, NULL, 0, 0);
    assert(!recent_count && !recall_push(shot, hdr, NULL));

    recall_command(REC_START, NULL, 0, 0);
    atomic_store(&gate, 1);
    void *native = malloc(sizeof hdr);
    memcpy(native, hdr, sizeof hdr);
    assert(recall_source(shot, native, release_source, render_source));
    for (int i = 0; i < 5000 && atomic_load(&gate) != 2; ++i) wait_tick();
    assert(atomic_load(&gate) == 2);
    assert(recall_read(&recent[0], linear, NULL) && !memcmp(linear, hdr, sizeof hdr));
    assert(recall_push(pin, bgra, caption));
    assert(recall_read(&recent[1], image, text) && !memcmp(text, caption, sizeof text));
    recall_drop(0);
    recall_drop(0);
    for (unsigned i = 0; i < 3; ++i) {
        uint32_t *owned = malloc(sizeof bgra);
        memcpy(owned, bgra, sizeof bgra);
        assert(recall_command(REC_ADD | REC_OWNED, owned, 2, 1));
        assert(recent[i].data->pixels == owned);
    }
    assert(recall_badge(recent[0].serial, &count) == 2 && count == 4);
    atomic_store(&gate, 0);
    recall_sync(false);
    assert(recent_count == 3 && recent[0].data->file && atomic_load(&released) == 1);
    assert(recall_read(&recent[0], image, NULL) && !memcmp(image, bgra, sizeof bgra));
    recall_command(REC_CLEAR, NULL, 0, 0);
    atomic_store(&gate, -1);
    assert(recall_push(shot, hdr, NULL));
    recall_sync(false);
    assert(!recent[0].data->file && recall_read(&recent[0], linear, NULL) && !memcmp(hdr, linear, sizeof hdr));
    assert(recall_badge(recent[0].serial, &count) == 5 && count == 5);
    atomic_store(&gate, 0);
    for (int i = 0; i < 100; ++i) {
        native = malloc(sizeof hdr);
        memcpy(native, hdr, sizeof hdr);
        assert(recall_source(shot, native, release_source, render_source));
        if (i % 30 == 29) recall_command(REC_CLEAR, NULL, 0, 0);
    }
    recall_command(REC_EXIT, NULL, 0, 0);
    assert(!writer.running && !writer.count && !recent_count && atomic_load(&released) == 101);

    /* A separate restore consumes the displayed pin, not the browser's
     * place. The source capture may have the same number as a closed pin. */
    for (mode = 1; mode <= 2; ++mode) {
        recall_command(REC_START, NULL, 0, 0);
        assert(recall_push(shot, hdr, NULL));
        source = recent[0].serial;
        assert(recall_push(pin, bgra, caption) && recall_push(pin, bgra, caption));
        assert(recall_page(0, source, -1) == 2);
        recall_id page_id = recent[2].serial;
        recall_drop(2);
        assert(recall_page(page_id, source, -1) == 1);
        assert(recall_page(page_id, source, 1) < 0);
        assert(recall_badge(page_id, &count) == 2 && count == 2);
        assert(recall_push(shot, hdr, NULL) && recall_push(pin, bgra, caption));
        assert(recall_page(page_id, source, 1) == 3);
        assert(recall_badge(page_id, &count) == 2 && count == 3);
        recall_drop(0);
        assert(recall_page(source, 0, 1) == 1);
        assert(recall_badge(source, &count) == 1 && count == 2);
        recall_command(REC_EXIT, NULL, 0, 0);
    }
    return 0;
}
