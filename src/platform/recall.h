/* Shared history, owned by the UI thread. Record final pixels only. */
#pragma once
#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>

/* Charge equal pixel counts equally. Only linear entries need the extra
 * four bytes per pixel, so SDR stays at 64 MiB and HDR tops out at 128 MiB. */
enum { RECALL_COUNT = 24, RECALL_LIMIT = 64 * 1024 * 1024 };
enum { REC_ADD, REC_EXIT, REC_CLEAR, REC_SETTINGS, REC_RESTORE, REC_LATEST, REC_HAS_IMAGE };
typedef struct {
    int32_t width, height;
    int32_t x, y, view_w, view_h;
    uint32_t text_units;
    float white; /* Zero for BGRA, otherwise the reference white of linear RGBA16F. */
} recall_info;
typedef struct {
    recall_info info;
    uint32_t *pixels;
    unsigned serial;
} recall_item;

static recall_item recent[RECALL_COUNT];
static unsigned recent_count, next_serial;
static size_t recent_cost;
static bool recall_loaded, recall_dirty, recall_ended;

static size_t recall_cost(recall_info a) {
    if (a.width <= 0 || a.height <= 0 || a.width > 131072 || a.height > 131072 ||
        a.x < -1000000 || a.x > 1000000 || a.y < -1000000 || a.y > 1000000 ||
        a.view_w < 0 || a.view_h < 0 || a.view_w > 524288 || a.view_h > 524288 ||
        (a.view_w == 0) != (a.view_h == 0) || a.text_units > 20000) return 0;
    if (a.white != 0 && (!(a.white >= 0.01f && a.white <= 125) || a.text_units)) return 0;
    uint64_t cost = (uint64_t)a.width * a.height * 4 + a.text_units * 2;
    return cost > RECALL_LIMIT ? 0 : (size_t)cost;
}

static size_t recall_size(recall_info info) {
    return recall_cost(info) * (info.white ? 2 : 1);
}

static void recall_drop(unsigned i) {
    recent_cost -= recall_cost(recent[i].info);
    free(recent[i].pixels);
    --recent_count;
    memmove(recent + i, recent + i + 1, (recent_count - i) * sizeof(*recent));
    recall_dirty = true;
}

static void recall_insert(recall_info info, uint32_t *pixels) {
    size_t cost = recall_cost(info);
    while (recent_count == RECALL_COUNT || recent_cost + cost > RECALL_LIMIT) recall_drop(0);
    recent[recent_count++] = (recall_item){ info, pixels, ++next_serial };
    recent_cost += cost;
    recall_dirty = true;
}

/* Separate streams share the byte budget. A serial stays valid across evictions. */
static int recall_find(bool pin, unsigned serial, int direction) {
    for (int i = direction < 0 ? (int)recent_count - 1 : 0;
         i >= 0 && i < (int)recent_count; i += direction) {
        if ((recent[i].info.view_w != 0) != pin) continue;
        if (!serial || (direction < 0 ? recent[i].serial < serial : recent[i].serial > serial)) return i;
    }
    return -1;
}

static unsigned recall_count(bool pins) {
    unsigned count = 0;
    for (unsigned i = 0; i < recent_count; ++i) count += (recent[i].info.view_w != 0) == pins;
    return count;
}

static unsigned recall_position(unsigned index) {
    unsigned pos = 0;
    for (unsigned i = index; i < recent_count; i++) pos += recent[i].info.view_w == 0;
    return pos;
}

#ifdef _WIN32
static WCHAR recall_path[MAX_PATH + 32], recall_tmp[MAX_PATH + 32];
static bool recall_paths(void) {
    const WCHAR *ini = win_config_name();
    if (!ini || !*ini || lstrlenW(ini) >= MAX_PATH) return false;
    lstrcatW(lstrcpyW(recall_path, ini), L".history");
    lstrcatW(lstrcpyW(recall_tmp, recall_path), L".tmp");
    return true;
}
static FILE *recall_open(bool write) { return write ? _wfopen(recall_tmp, L"wbx") : _wfopen(recall_path, L"rb"); }
static void recall_erase(void) { DeleteFileW(recall_path); }
static void recall_publish(bool ok) {
    if (!ok || !MoveFileExW(recall_tmp, recall_path, MOVEFILE_REPLACE_EXISTING)) DeleteFileW(recall_tmp);
}
#else
static char recall_path[4128], recall_tmp[4144];
static bool recall_paths(void) {
    if (!macos_config_path(NULL, recall_path, 4096)) return false;
    strcat(recall_path, ".history");
    snprintf(recall_tmp, sizeof(recall_tmp), "%s.tmp", recall_path);
    return true;
}
static FILE *recall_open(bool write) {
    if (!write) return fopen(recall_path, "rb");
    int fd = open(recall_tmp, O_WRONLY | O_CREAT | O_EXCL, 0600);
    if (fd < 0) return NULL;
    FILE *f = fdopen(fd, "wb");
    if (!f) { close(fd); unlink(recall_tmp); }
    return f;
}
static void recall_erase(void) { unlink(recall_path); }
static void recall_publish(bool ok) { if (!ok || rename(recall_tmp, recall_path)) unlink(recall_tmp); }
#endif

static void recall_load(void) {
    if (recall_loaded || recall_ended) return;
    recall_loaded = true;
    if (snip_core_history_mode() != 2 || !recall_paths()) return;
    FILE *f = recall_open(false);
    if (!f) return;
    uint32_t header[2];
    bool ok = fread(header, sizeof(header), 1, f) == 1 &&
              (header[0] == 0x31484c53 || header[0] == 0x32484c53) && header[1] <= RECALL_COUNT;
    size_t record = ok && header[0] == 0x31484c53 ? offsetof(recall_info, white) : sizeof(recall_info);
    for (unsigned i = 0; ok && i < header[1]; i++) {
        recall_info info = {0};
        if (fread(&info, record, 1, f) != 1) { ok = false; break; }
        size_t bytes = recall_size(info);
        if (!bytes || recent_cost + recall_cost(info) > RECALL_LIMIT) { ok = false; break; }
        uint32_t *pixels = malloc(bytes);
        if (!pixels || fread(pixels, bytes, 1, f) != 1) { free(pixels); ok = false; break; }
        recall_insert(info, pixels);
    }
    fclose(f);
    if (!ok) while (recent_count) recall_drop(recent_count - 1);
    recall_dirty = false;
}

static void recall_save(void) {
    if (!recall_dirty || snip_core_history_mode() != 2 || !recall_paths()) return;
    if (!recent_count) { recall_erase(); return; }
    FILE *f = recall_open(true);
    if (!f) return;
    uint32_t header[2] = {0x32484c53, recent_count};
    bool ok = fwrite(header, sizeof(header), 1, f) == 1;
    for (unsigned i = 0; ok && i < recent_count; i++) {
        recall_item *r = recent + i;
        ok = fwrite(&r->info, sizeof(r->info), 1, f) == 1 &&
             fwrite(r->pixels, recall_size(r->info), 1, f) == 1;
    }
    recall_publish(fclose(f) == 0 && ok);
}

static void *recall_alloc(recall_info info) {
    size_t size = recall_size(info);
    if (!size || recall_ended || !snip_core_history_mode()) return NULL;
    recall_load();
    // Consecutive full-screen captures often evict a buffer of exactly this size.
    uint32_t *copy;
    if (recent_count && (recent_count == RECALL_COUNT || recent_cost + recall_cost(info) > RECALL_LIMIT) &&
        recall_size(recent[0].info) == size) {
        copy = recent[0].pixels;
        recent[0].pixels = NULL;
        recall_drop(0);
    } else copy = malloc(size);
    return copy;
}

static bool recall_push(recall_info info, const void *pixels, const void *text) {
    if (!pixels || (info.text_units && !text)) return false;
    uint32_t *copy = recall_alloc(info);
    if (!copy) return false;
    size_t n = (size_t)info.width * info.height;
    memcpy(copy, pixels, n * (info.white ? 8 : 4));
    if (info.text_units) memcpy(copy + n, text, info.text_units * 2);
    recall_insert(info, copy);
    return true;
}

/* A direct HDR save has already mapped the linear frame for encoding.
 * Store it before capture_end, without a second SDR image or a PNG decode. */
static bool recall_frame(int w, int h) {
    snip_rect_t frame = {0};
    int index = snip_core_selection_frame(&frame);
    if (frame.right - frame.left != w || frame.bottom - frame.top != h) return false;
    recall_info info = {.width = w, .height = h, .white = snip_core_hdr_selection(index, frame)};
    if (!info.white) return false;
#ifndef _WIN32
    info.white = 1; /* The EDR renderer normalizes reference white. */
#endif
    uint16_t *linear = recall_alloc(info);
    if (!linear) return false;
    if (!snip_core_render_hdr_pin(index, frame, NULL, linear)) {
        free(linear);
        return false;
    }
    recall_insert(info, (uint32_t *)linear);
    return true;
}

static bool recall_command(int cmd, const uint32_t *pixels, int w, int h) {
    if (cmd == REC_ADD) return recall_push((recall_info){.width = w, .height = h}, pixels, NULL);
    if (cmd == REC_HAS_IMAGE) {
        recall_load();
        return recall_find(false, 0, -1) >= 0;
    }
    if (cmd == REC_EXIT) {
        recall_save();
        recall_ended = true;
    } else if (cmd == REC_SETTINGS && snip_core_history_mode() == 2) {
        recall_loaded = recall_dirty = true;
        return true;
    } else {
        if (recall_paths()) recall_erase();
        if (cmd == REC_SETTINGS && snip_core_history_mode() == 1) return true;
    }
    while (recent_count) recall_drop(recent_count - 1);
    recall_dirty = false;
    return true;
}
