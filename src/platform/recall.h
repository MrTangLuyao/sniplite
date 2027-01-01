/* Only the UI thread changes history order or numbering. */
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
#include <pthread.h>
#include <dispatch/dispatch.h>
#endif

/* Keep only metadata and an open temporary file per disk entry. Never
 * serialize an index or reopen files left by another process. */
enum { RECALL_COUNT = 24, RECALL_LIMIT = 64 * 1024 * 1024, RECALL_DISK_LIMIT = 1024 * 1024 * 1024 };
enum { REC_ADD, REC_EXIT, REC_CLEAR, REC_SETTINGS, REC_RESTORE, REC_LATEST, REC_HAS_IMAGE, REC_START, REC_ADD_PIN };
enum { REC_OWNED = 256 };
typedef struct {
    int32_t width, height;
    int32_t x, y, view_w, view_h;
    uint32_t text_units;
    float white; /* Zero for BGRA, otherwise the reference white of linear RGBA16F. */
} recall_info;
typedef struct {
    void *pixels;
    FILE *file;
    size_t size;
    void (*release)(void *);
    bool (*render)(void *, void *);
} recall_data;

/* Keep the group and its session number together. A window can still
 * display a page after another window restores it or the cache evicts it. */
typedef uint64_t recall_id;
static const recall_id RECALL_CLOSED = UINT64_C(1) << 32;

typedef struct {
    recall_info info;
    recall_data *data;
    recall_id serial;
} recall_item;

static recall_item recent[RECALL_COUNT];
static unsigned recent_count;
/* Capture and closed-pin pages have independent, session-long numbers. */
static unsigned recall_total[2];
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

static int recall_find(bool pin, recall_id serial, int direction) {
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
static int recall_page(recall_id serial, recall_id source, int direction) {
    if (serial) return recall_find((serial & RECALL_CLOSED) != 0, serial, direction);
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

static unsigned recall_badge(recall_id serial, unsigned *count) {
    *count = serial ? recall_total[(serial & RECALL_CLOSED) != 0] : 0;
    return (unsigned)serial;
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

/* A single pool callback drains the queue. The worker never sees the UI
 * array, a pin, or a display buffer. An evicted job can finish safely even
 * when the vacated history slot has already been reused. */
static struct {
    recall_data *pending[RECALL_COUNT], *active;
    unsigned count;
    bool running;
} writer;

static void recall_drain(void *unused);
#ifdef _WIN32
static SRWLOCK recall_lock = SRWLOCK_INIT;
static CONDITION_VARIABLE recall_idle = CONDITION_VARIABLE_INIT;
static void lock_history(void) { AcquireSRWLockExclusive(&recall_lock); }
static void unlock_history(void) { ReleaseSRWLockExclusive(&recall_lock); }
static void wait_history(void) { SleepConditionVariableSRW(&recall_idle, &recall_lock, INFINITE, 0); }
static void wake_history(void) { WakeAllConditionVariable(&recall_idle); }
static void CALLBACK recall_work(PTP_CALLBACK_INSTANCE instance, void *ctx) {
    (void)instance;
    recall_drain(ctx);
}
static bool recall_schedule(void) { return TrySubmitThreadpoolCallback(recall_work, NULL, NULL); }
#else
static pthread_mutex_t recall_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t recall_idle = PTHREAD_COND_INITIALIZER;
static void lock_history(void) { pthread_mutex_lock(&recall_lock); }
static void unlock_history(void) { pthread_mutex_unlock(&recall_lock); }
static void wait_history(void) { pthread_cond_wait(&recall_idle, &recall_lock); }
static void wake_history(void) { pthread_cond_broadcast(&recall_idle); }
static bool recall_schedule(void) {
    dispatch_async_f(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), NULL, recall_drain);
    return true;
}
#endif

/* No file operation or deallocation runs with the queue locked. */
static FILE *recall_write(const recall_data *data) {
    FILE *f = recall_temp(false);
    if (!f) return NULL;
    void *pixels = data->render ? malloc(data->size) : data->pixels;
    bool ok = pixels && (!data->render || data->render(data->pixels, pixels)) &&
              fwrite(pixels, data->size, 1, f) == 1 && !fflush(f);
    if (data->render) free(pixels);
    if (ok) return f;
    fclose(f);
    return NULL;
}

static void recall_dequeue(unsigned i) {
    --writer.count;
    memmove(writer.pending + i, writer.pending + i + 1, (writer.count - i) * sizeof(*writer.pending));
}

static void recall_drain(void *unused) {
    (void)unused;
    lock_history();
    while (writer.count) {
        recall_data *data = writer.active = writer.pending[0];
        recall_dequeue(0);
        unlock_history();

        FILE *file = recall_write(data);
        lock_history();
        bool discarded = !writer.active;
        writer.active = NULL;
        void *pixels = data->pixels;
        void (*release)(void *) = discarded || file ? data->release : NULL;
        if (!discarded && file)
            *data = (recall_data){.file = file, .size = data->size, .release = free};
        unlock_history();
        if (release) release(pixels);
        if (discarded) {
            if (file) fclose(file);
            free(data);
        }
        lock_history();
    }
    writer.running = false;
    wake_history();
    unlock_history();
}

static void recall_enqueue(recall_data *data) {
    lock_history();
    if (!writer.running) writer.running = recall_schedule();
    if (writer.running) writer.pending[writer.count++] = data;
    unlock_history();
}

/* A storage change or shutdown cancels queued writes. At most one write
 * needs to finish. Taking a screenshot and paging never call this. */
static void recall_sync(bool cancel) {
    lock_history();
    if (cancel) writer.count = 0;
    while (writer.running) wait_history();
    unlock_history();
}

static void recall_drop(unsigned i) {
    recall_data *data = recent[i].data;
    --recent_count;
    memmove(recent + i, recent + i + 1, (recent_count - i) * sizeof(*recent));
    lock_history();
    if (writer.active == data) {
        writer.active = NULL;
        unlock_history();
        return;
    }
    for (unsigned j = 0; j < writer.count; ++j) {
        if (writer.pending[j] == data) {
            recall_dequeue(j);
            break;
        }
    }
    unlock_history();
    if (data->file) fclose(data->file);
    if (data->pixels) data->release(data->pixels);
    free(data);
}

/* Pending and failed writes remain readable from RAM. Once published,
 * the file belongs exclusively to the UI thread until the entry is dropped. */
static bool recall_read(const recall_item *item, void *pixels, void *text) {
    size_t bytes = recall_bytes(item->info), n = item->info.text_units * 2;
    if (!pixels || (n && !text)) return false;
    lock_history();
    FILE *f = item->data->file;
    if (item->data->render) {
        bool ok = item->data->render(item->data->pixels, pixels);
        unlock_history();
        return ok;
    }
    if (!f) {
        memcpy(pixels, item->data->pixels, bytes);
        if (n) memcpy(text, (const char *)item->data->pixels + bytes, n);
    }
    unlock_history();
    return !f || (!fseek(f, 0, SEEK_SET) && fread(pixels, bytes, 1, f) == 1 && (!n || fread(text, n, 1, f) == 1));
}

/* Linear HDR pixels use twice as many bytes in the original RAM budget. */
static size_t recall_cost(recall_info info) {
    return recall_size(info) / (info.white ? 2 : 1);
}

static bool recall_accept(recall_info info) {
    unsigned mode = snip_core_history_mode();
    return !recall_ended && mode && recall_size(info) && (mode == 2 || recall_cost(info) <= RECALL_LIMIT);
}

/* Charge pending entries against both limits. Under sustained disk pressure
 * evict old RAM pages instead of blocking capture on the writer. */
static void recall_trim(size_t bytes, size_t ram) {
    for (unsigned i = recent_count; i-- > 0;) {
        recall_data *data = recent[i].data;
        lock_history();
        bool resident = !data->file;
        unlock_history();
        size_t cost = resident ? recall_cost(recent[i].info) : 0;
        size_t size = recall_size(recent[i].info);
        if (bytes + size > RECALL_DISK_LIMIT || (resident && ram + cost > RECALL_LIMIT)) {
            recall_drop(i);
        } else {
            bytes += size;
            ram += cost;
        }
    }
}

static void *recall_alloc(recall_info info) {
    return recall_accept(info) ? malloc(recall_size(info)) : NULL;
}

/* Take ownership only on success. A finished output can move straight from
 * the renderer to history without a second allocation or full-frame copy. */
static bool recall_source(recall_info info, void *pixels, void (*release)(void *), bool (*render)(void *, void *)) {
    if (!pixels || !recall_accept(info) || (render && info.text_units)) return false;
    recall_data *data = malloc(sizeof(*data));
    if (!data) return false;
    *data = (recall_data){pixels, NULL, recall_size(info), release, render};
    recall_trim(data->size, recall_cost(info));
    if (recent_count == RECALL_COUNT) recall_drop(0);
    bool pin = info.view_w != 0;
    recall_id serial = (pin ? RECALL_CLOSED : 0) | ++recall_total[pin];
    recent[recent_count++] = (recall_item){info, data, serial};
    if (snip_core_history_mode() == 2) recall_enqueue(data);
    return true;
}

static bool recall_take(recall_info info, void *pixels) {
    return recall_source(info, pixels, free, NULL);
}

static bool recall_commit(recall_info info, void *pixels) {
    if (recall_take(info, pixels)) return true;
    free(pixels);
    return false;
}

static bool recall_push(recall_info info, const void *pixels, const void *text) {
    if (!pixels || (info.text_units && !text)) return false;
    void *owned = recall_alloc(info);
    if (!owned) return false;
    size_t bytes = recall_bytes(info);
    memcpy(owned, pixels, bytes);
    if (info.text_units) memcpy((char *)owned + bytes, text, info.text_units * 2);
    return recall_commit(info, owned);
}

static void recall_move(bool disk) {
    recall_sync(true);
    size_t left = RECALL_LIMIT;
    for (unsigned i = recent_count; i-- > 0;) {
        recall_item *r = &recent[i];
        recall_data *data = r->data;
        if (disk) {
            if (!data->file) recall_enqueue(data);
            continue;
        }
        size_t cost = recall_cost(r->info);
        if (cost > left) { recall_drop(i); continue; }
        if (data->file) {
            data->pixels = malloc(data->size);
            if (!data->pixels || !recall_read(r, data->pixels, (char *)data->pixels + recall_bytes(r->info))) {
                recall_drop(i);
                continue;
            }
            fclose(data->file);
            data->file = NULL;
        }
        left -= cost;
    }
}

/* A direct HDR save has already mapped the linear frame for encoding.
 * Store it before capture_end, without a second SDR image or a PNG decode. */
static bool recall_frame(int w, int h) {
    snip_rect_t frame = {0};
    int index = -1;
    if (!snip_core_cut_result(w, h)) {
        index = snip_core_selection_frame(&frame);
        if (frame.right - frame.left != w || frame.bottom - frame.top != h) return false;
    }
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
    return recall_commit(info, linear);
}

static bool recall_command(int cmd, const uint32_t *pixels, int w, int h) {
    if ((cmd & ~REC_OWNED) == REC_ADD || (cmd & ~REC_OWNED) == REC_ADD_PIN) {
        recall_info info = {.width = w, .height = h};
        return cmd & REC_OWNED ? recall_take(info, (void *)pixels) : recall_push(info, pixels, NULL);
    }
    if (cmd == REC_HAS_IMAGE) return recall_find(false, 0, -1) >= 0;
    if (cmd == REC_START || cmd == REC_SETTINGS) {
        recall_erase_legacy();
        if (cmd == REC_SETTINGS && snip_core_history_mode()) {
            recall_move(snip_core_history_mode() == 2);
            return true;
        }
    }
    recall_sync(true);
    while (recent_count) recall_drop(recent_count - 1);
    if (cmd == REC_START) {
        recall_total[0] = recall_total[1] = 0;
        recall_temp(true);
        recall_ended = false;
    } else if (cmd == REC_EXIT) recall_ended = true;
    return true;
}
