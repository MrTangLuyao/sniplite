/* Shared history, owned by the UI thread. Record final pixels only. */
#pragma once
#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>

#include <fcntl.h>
#ifdef _WIN32
#include <io.h>
#else
#include <unistd.h>
#endif

/* Keep only metadata and an open temporary file per disk entry. Never
 * serialize an index or reopen files left by another process. */
enum { RECALL_COUNT = 24, RECALL_LIMIT = 64 * 1024 * 1024, RECALL_DISK_LIMIT = 1024 * 1024 * 1024 };
enum { REC_ADD, REC_EXIT, REC_CLEAR, REC_SETTINGS, REC_RESTORE, REC_LATEST, REC_HAS_IMAGE, REC_START, REC_ADD_PIN };
typedef struct {
    int32_t width, height;
    int32_t x, y, view_w, view_h;
    uint32_t text_units;
    float white; /* Zero for BGRA, otherwise the reference white of linear RGBA16F. */
} recall_info;
typedef struct {
    recall_info info;
    uint32_t *pixels;
    FILE *file;
    unsigned serial;
} recall_item;

static recall_item recent[RECALL_COUNT];
static unsigned recent_count, next_serial;
static bool recall_ended;

static size_t recall_bytes(recall_info a) {
    return (size_t)a.width * a.height * (a.white ? 8 : 4);
}

static size_t recall_size(recall_info a) {
    if (a.width <= 0 || a.height <= 0 || a.width > 131072 || a.height > 131072 ||
        a.x < -1000000 || a.x > 1000000 || a.y < -1000000 || a.y > 1000000 ||
        a.view_w < 0 || a.view_h < 0 || a.view_w > 524288 || a.view_h > 524288 ||
        (a.view_w == 0) != (a.view_h == 0) || a.text_units > 20000) return 0;
    if (a.white != 0 && (a.text_units || !(a.white >= 0.01f && a.white <= 125))) return 0;
    size_t bytes = recall_bytes(a) + a.text_units * 2;
    return bytes <= RECALL_DISK_LIMIT ? bytes : 0;
}

static void recall_drop(unsigned i) {
    if (recent[i].file) fclose(recent[i].file);
    free(recent[i].pixels);
    --recent_count;
    memmove(recent + i, recent + i + 1, (recent_count - i) * sizeof(*recent));
}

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

/* Skip the screenshot that created the pin on entry. Paging does not
 * consume a closed pin or create another history entry. */
static int recall_page(unsigned serial, unsigned source, int direction) {
    if (serial) {
        for (unsigned i = 0; i < recent_count; ++i)
            if (recent[i].serial == serial) return recall_find(recent[i].info.view_w != 0, serial, direction);
        return recall_find(false, serial, direction);
    }
    int i = recall_find(false, 0, direction);
    if (i >= 0 && recent[i].serial == source) i = recall_find(false, source, direction);
    return i >= 0 ? i : recall_find(true, 0, direction);
}

/* Use the current window's top left and zoom. Scale oversized pages down
 * temporarily and keep the pointer over a shrinking pin during hover. */
typedef struct { int x, y, w, h; } recall_rect;
typedef struct { snip_point_t origin, placed; } recall_anchor;
typedef struct { recall_rect frame; double zoom; } recall_view;

static recall_view recall_layout(recall_anchor *anchor, recall_rect old, recall_rect work, int mx, int my,
                                 double width, double height, double zoom) {
    if (width * zoom > work.w && work.w > 0) zoom = work.w / width;
    if (height * zoom > work.h && work.h > 0) zoom = work.h / height;
    int w = (int)(width * zoom + 0.5), h = (int)(height * zoom + 0.5);
    if (w < 4) w = 4;
    if (h < 4) h = 4;
    /* Automatic corrections for small pages must not accumulate. A manual
     * move establishes a new origin on the next page. */
    if (old.x != anchor->placed.x || old.y != anchor->placed.y)
        anchor->origin = (snip_point_t){old.x, old.y};
    int x = anchor->origin.x, y = anchor->origin.y;
    if (mx >= old.x && mx < old.x + old.w && my >= old.y && my < old.y + old.h) {
        if (mx < x) x = mx;
        else if (mx >= x + w) x = mx - w + 1;
        if (my < y) y = my;
        else if (my >= y + h) y = my - h + 1;
    }
    if ((w > old.w || x != old.x) && work.w > 0 && x + w > work.x + work.w) x = work.x + work.w - w;
    if ((h > old.h || y != old.y) && work.h > 0 && y + h > work.y + work.h) y = work.y + work.h - h;
    anchor->placed = (snip_point_t){x, y};
    return (recall_view){{x, y, w, h}, zoom};
}

static unsigned recall_position(unsigned index) {
    unsigned pos = 0;
    for (unsigned i = index; i < recent_count; i++) pos += (recent[i].info.view_w != 0) == (recent[index].info.view_w != 0);
    return pos;
}

static unsigned recall_badge(unsigned serial, unsigned *count) {
    for (unsigned i = 0; i < recent_count; ++i) {
        if (recent[i].serial != serial) continue;
        *count = recall_count(recent[i].info.view_w != 0);
        return recall_position(i);
    }
    *count = 0;
    return 0;
}

/* Delete the former persistent history even if the feature is disabled. */
static void recall_erase_legacy(void) {
#ifdef _WIN32
    WCHAR path[MAX_PATH + 32];
    const WCHAR *ini = win_config_name();
    if (!ini || !*ini || lstrlenW(ini) >= MAX_PATH) return;
    DeleteFileW(lstrcatW(lstrcpyW(path, ini), L".history"));
    DeleteFileW(lstrcatW(path, L".tmp"));
#else
    char path[4128];
    if (!macos_config_path(NULL, path, 4096)) return;
    unlink(strcat(path, ".history"));
    unlink(strcat(path, ".tmp"));
#endif
}

#ifdef _WIN32
/* One spare slot lets us finish writing before evicting the oldest item.
 * Exclusively opened handles also protect other running copies. */
static FILE *recall_temp(bool cleanup) {
    static unsigned slot;
    WCHAR path[MAX_PATH];
    DWORD n = GetTempPathW(MAX_PATH, path);
    if (!n || n > MAX_PATH - 32) return NULL;
    for (unsigned i = 0; i <= RECALL_COUNT; ++i) {
        wsprintfW(path + n, L"sniplite.recall.%u.tmp", slot);
        slot = (slot + 1) % (RECALL_COUNT + 1);
        if (cleanup) { DeleteFileW(path); continue; }
        HANDLE h = CreateFileW(path, GENERIC_READ | GENERIC_WRITE | DELETE, 0, NULL, CREATE_NEW,
                               FILE_FLAG_DELETE_ON_CLOSE | FILE_ATTRIBUTE_NOT_CONTENT_INDEXED, NULL);
        if (h == INVALID_HANDLE_VALUE) continue;
        int fd = _open_osfhandle((intptr_t)h, _O_RDWR | _O_BINARY | _O_NOINHERIT);
        if (fd < 0) { CloseHandle(h); return NULL; }
        FILE *f = _fdopen(fd, "w+b");
        if (!f) _close(fd);
        return f;
    }
    return NULL;
}
#else
static FILE *recall_temp(bool cleanup) {
    if (cleanup) return NULL;
    // Darwin unlinks the private file before tmpfile returns.
    FILE *f = tmpfile();
    if (f && fcntl(fileno(f), F_SETFD, FD_CLOEXEC) < 0) { fclose(f); return NULL; }
    return f;
}
#endif

/* Use buffered filesystem writes, without encoding the image or forcing a
 * physical flush. The caller can release the original pixels immediately. */
static FILE *recall_write(recall_info info, const void *pixels, const void *text) {
    FILE *f = recall_temp(false);
    if (!f) return NULL;
    if (fwrite(pixels, recall_bytes(info), 1, f) == 1 &&
        (!info.text_units || fwrite(text, info.text_units * 2, 1, f) == 1) && !fflush(f)) return f;
    fclose(f);
    return NULL;
}

/* Fill the final bitmap directly. Browsing, counting and deleting other
 * entries never reads their pixels. */
static bool recall_read(const recall_item *item, void *pixels, void *text) {
    size_t bytes = recall_bytes(item->info), n = item->info.text_units * 2;
    if (!pixels || (n && !text)) return false;
    FILE *f = item->file;
    if (f) return !fseek(f, 0, SEEK_SET) && fread(pixels, bytes, 1, f) == 1 && (!n || fread(text, n, 1, f) == 1);
    memcpy(pixels, item->pixels, bytes);
    if (n) memcpy(text, (const char *)item->pixels + bytes, n);
    return true;
}

/* Linear HDR pixels use twice as many bytes in the original RAM budget. */
static size_t recall_cost(recall_info info) {
    return recall_size(info) / (info.white ? 2 : 1);
}

static bool recall_accept(recall_info info) {
    unsigned mode = snip_core_history_mode();
    return !recall_ended && mode && recall_size(info) && (mode == 2 || recall_cost(info) <= RECALL_LIMIT);
}

/* Preserve the newest entries within each budget. Reuse an evicted
 * allocation for repeated same-size captures in memory mode. */
static void *recall_trim(bool disk, size_t used, size_t reuse) {
    size_t limit = disk ? RECALL_DISK_LIMIT : RECALL_LIMIT;
    void *buffer = NULL;
    for (unsigned i = recent_count; i-- > 0;) {
        recall_item *r = &recent[i];
        if ((r->file != NULL) != disk) continue;
        used += disk ? recall_size(r->info) : recall_cost(r->info);
        if (used <= limit && !(reuse && !i && recent_count == RECALL_COUNT)) continue;
        if (!buffer && reuse == recall_size(r->info)) {
            buffer = r->pixels;
            r->pixels = NULL;
        }
        recall_drop(i);
    }
    return buffer;
}

static void *recall_ram(recall_info info) {
    if (recall_cost(info) > RECALL_LIMIT) return NULL;
    size_t size = recall_size(info);
    void *buffer = recall_trim(false, recall_cost(info), size);
    return buffer ? buffer : malloc(size);
}

static void *recall_alloc(recall_info info) {
    if (!recall_accept(info)) return NULL;
    return snip_core_history_mode() == 2 ? malloc(recall_size(info)) : recall_ram(info);
}

/* A rendered HDR frame transfers ownership. Ordinary screenshots need no
 * second image allocation in disk mode. Fall back only within the RAM cap. */
static bool recall_store(recall_info info, const void *pixels, const void *text, void *owned) {
    FILE *file = snip_core_history_mode() == 2 ? recall_write(info, pixels, text) : NULL;
    if (file) {
        free(owned);
        owned = NULL;
        recall_trim(true, recall_size(info), 0);
    } else if (!owned) {
        owned = recall_ram(info);
        if (!owned) return false;
        memcpy(owned, pixels, recall_bytes(info));
        if (info.text_units) memcpy((char *)owned + recall_bytes(info), text, info.text_units * 2);
    } else {
        if (recall_cost(info) > RECALL_LIMIT) { free(owned); return false; }
        recall_trim(false, recall_cost(info), 0);
    }
    if (recent_count == RECALL_COUNT) recall_drop(0);
    recent[recent_count++] = (recall_item){ info, owned, file, ++next_serial };
    return true;
}

static bool recall_push(recall_info info, const void *pixels, const void *text) {
    if (!pixels || (info.text_units && !text) || !recall_accept(info)) return false;
    return recall_store(info, pixels, text, NULL);
}

static void recall_move(bool disk) {
    size_t left = RECALL_LIMIT;
    for (unsigned i = recent_count; i-- > 0;) {
        recall_item *r = &recent[i];
        size_t bytes = recall_bytes(r->info);
        if (disk) {
            if (r->file) continue;
            r->file = recall_write(r->info, r->pixels, (char *)r->pixels + bytes);
            if (r->file) { free(r->pixels); r->pixels = NULL; }
        } else {
            size_t cost = recall_cost(r->info);
            if (cost > left) { recall_drop(i); continue; }
            if (r->file) {
                r->pixels = malloc(recall_size(r->info));
                if (!r->pixels || !recall_read(r, r->pixels, (char *)r->pixels + bytes)) { recall_drop(i); continue; }
                fclose(r->file);
                r->file = NULL;
            }
            left -= cost;
        }
    }
    if (disk) recall_trim(true, 0, 0);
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
    return recall_store(info, linear, NULL, linear);
}

static bool recall_command(int cmd, const uint32_t *pixels, int w, int h) {
    if (cmd == REC_ADD || cmd == REC_ADD_PIN) return recall_push((recall_info){.width = w, .height = h}, pixels, NULL);
    if (cmd == REC_HAS_IMAGE) return recall_find(false, 0, -1) >= 0;
    if (cmd == REC_START || cmd == REC_SETTINGS) {
        recall_erase_legacy();
        if (cmd == REC_SETTINGS && snip_core_history_mode()) {
            recall_move(snip_core_history_mode() == 2);
            return true;
        }
    }
    while (recent_count) recall_drop(recent_count - 1);
    if (cmd == REC_START) {
        recall_temp(true);
        recall_ended = false;
    } else if (cmd == REC_EXIT) recall_ended = true;
    return true;
}
