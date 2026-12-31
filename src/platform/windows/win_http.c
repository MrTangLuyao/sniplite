#include "win_http.h"
#include <stdlib.h>
#include <string.h>
#include <wincrypt.h>

/* An empty buffer requests only the first Location header. Never follow
 * redirects for metadata, and never allow an asset to downgrade to HTTP. */
bool win_http_get(HINTERNET session, const wchar_t *host, const wchar_t *path,
                BYTE *buffer, DWORD limit, DWORD *length, char location[256], win_transfer_t progress) {
    bool ok = false;
    UINT msg = WM_DOWNLOAD_PROGRESS + progress.kind;
    if (progress.owner) PostMessageW(progress.owner, msg, 0, progress.expected);
    HINTERNET c = WinHttpConnect(session, host, INTERNET_DEFAULT_HTTPS_PORT, 0);
    if (!c) return false;
    HINTERNET r = WinHttpOpenRequest(c, L"GET", path, NULL, NULL, NULL, WINHTTP_FLAG_SECURE);
    if (r) {
        DWORD policy = location ? WINHTTP_OPTION_REDIRECT_POLICY_NEVER : WINHTTP_OPTION_REDIRECT_POLICY_DISALLOW_HTTPS_TO_HTTP;
        DWORD status = 0, n = sizeof(status);
        if (WinHttpSetOption(r, WINHTTP_OPTION_REDIRECT_POLICY, &policy, sizeof(policy)) &&
            WinHttpSendRequest(r, NULL, 0, NULL, 0, 0, 0) && WinHttpReceiveResponse(r, NULL) &&
            WinHttpQueryHeaders(r, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER, NULL, &status, &n, NULL)) {
            if (location && status >= 300 && status < 400) {
                wchar_t url[256];
                n = sizeof(url);
                ok = WinHttpQueryHeaders(r, WINHTTP_QUERY_LOCATION, NULL, url, &n, NULL) &&
                     win_utf8(url, location, 256) > 0;
            } else if (!location && status == 200) {
                /* The archive buffer is a ceiling. Only the asset metadata
                 * or the response can supply a progress denominator. */
                DWORD total = 0, got = 0, last = 0;
                if (progress.owner && !progress.expected) {
                    DWORD length_bytes = sizeof(DWORD), size = 0;
                    if (WinHttpQueryHeaders(r, WINHTTP_QUERY_CONTENT_LENGTH | WINHTTP_QUERY_FLAG_NUMBER,
                                            NULL, &size, &length_bytes, NULL)) progress.expected = size;
                }
                BYTE extra;
                while (WinHttpReadData(r, total == limit ? &extra : buffer + total,
                                       total == limit ? 1 : min(limit - total, 65536), &got)) {
                    if (!got) {
                        *length = total;
                        ok = total != 0;
                        if (progress.owner && ok)
                            PostMessageW(progress.owner, msg, total, progress.expected ? progress.expected : total);
                        break;
                    }
                    if (got > limit - total) break;
                    total += got;
                    if (progress.owner) {
                        DWORD now = GetTickCount();
                        if (now - last >= 150) {
                            last = now;
                            PostMessageW(progress.owner, msg, total, progress.expected);
                        }
                    }
                }
            }
        }
        WinHttpCloseHandle(r);
    }
    WinHttpCloseHandle(c);
    return ok;
}

bool win_ocr_model_download(HWND owner, unsigned model, BYTE *data, DWORD max, DWORD *size) {
    if (model != SNIP_OCR_SMALL && model != SNIP_OCR_KOREAN) return false;
    win_transfer_t progress = {owner, SNIP_DOWNLOAD_OCR, max};
    bool small = model == SNIP_OCR_SMALL;
    HINTERNET session = WinHttpOpen(L"sniplite", WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, NULL, NULL, 0);
    if (!session) return false;
    WinHttpSetTimeouts(session, 10000, 10000, 10000, 60000);
    const wchar_t *asset = small ?
        SNIP_REPO L"-ocr/releases/download/ocr-2/PP-OCRv6_rec_small.onnx" :
        SNIP_REPO L"-ocr/releases/download/ocr-2/korean_PP-OCRv5_rec_mobile.onnx";
    bool ok = win_http_get(session, L"github.com", asset, data, max, size, NULL, progress) ||
              win_http_get(session, L"www.modelscope.cn", small ?
                  L"/models/RapidAI/RapidOCR/resolve/v3.10.0/onnx/PP-OCRv6/rec/PP-OCRv6_rec_small.onnx" :
                  L"/models/RapidAI/RapidOCR/resolve/v3.10.0/onnx/PP-OCRv5/rec/korean_PP-OCRv5_rec_mobile.onnx", data, max, size, NULL, progress);
    WinHttpCloseHandle(session);
    return ok;
}

bool win_ocr_download(HWND owner, bool base, BYTE *data, DWORD max, DWORD *size) {
    win_transfer_t progress = {owner, base ? SNIP_DOWNLOAD_BASE : SNIP_DOWNLOAD_OCR, 0};
    HINTERNET session = WinHttpOpen(L"sniplite", WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, NULL, NULL, 0);
    if (!session) return false;
    WinHttpSetTimeouts(session, 10000, 10000, 10000, 30000);
    bool ok = win_http_get(session, L"github.com", SNIP_REPO L"-ocr/releases/download/ocr-2/sniplite_ocr.zip", data, max, size, NULL, progress) ||
              win_http_get(session, L"github.com", SNIP_REPO L"/releases/download/ocr-2/sniplite_ocr.zip", data, max, size, NULL, progress);
    WinHttpCloseHandle(session);
    return ok;
}

/* ---- Translation service requests ---------------------------------------- */

typedef struct win_http_job {
    HWND daemon;
    snip_http_callback_t callback;
    void *user_data;
    char *url;
    char *key_hex;
    uint8_t *body;
    size_t len;
    uint8_t *response;
    size_t response_len;
    uint32_t status;
    bool ok;
    LONG done;
} win_http_job_t;

static char *dup_text(const char *text) {
    size_t n = strlen(text);
    char *copy = (char *)malloc(n + 1);
    if (copy) memcpy(copy, text, n + 1);
    return copy;
}

static int hex_value(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

/* The key in sniplite.ini is a DPAPI blob sealed by the settings dialog,
 * bound to this Windows user with the same entropy the 1.x build used. */
static bool unseal_key(const char *hex, WCHAR *plain, int cap) {
    size_t n = strlen(hex);
    if (!n || (n & 1) || n / 2 > 1024) return false;
    BYTE blob[1024];
    for (size_t i = 0; i < n / 2; i++) {
        int hi = hex_value(hex[i * 2]), lo = hex_value(hex[i * 2 + 1]);
        if (hi < 0 || lo < 0) return false;
        blob[i] = (BYTE)(hi << 4 | lo);
    }
    DATA_BLOB in = {(DWORD)(n / 2), blob}, out = {0};
    static const char entropy[] = "sniplite.translate";
    DATA_BLOB ent = {sizeof(entropy) - 1, (BYTE *)(void *)entropy};
    if (!CryptUnprotectData(&in, NULL, &ent, NULL, NULL, CRYPTPROTECT_UI_FORBIDDEN, &out)) return false;
    int w = (int)(out.cbData / sizeof(WCHAR));
    bool ok = w > 0 && w < cap;
    if (ok) {
        memcpy(plain, out.pbData, (size_t)w * sizeof(WCHAR));
        plain[w] = 0;
    }
    SecureZeroMemory(out.pbData, out.cbData);
    LocalFree(out.pbData);
    return ok;
}

static bool prefix_ci(const WCHAR *s, const WCHAR *low) {
    for (; *low; s++, low++) {
        WCHAR c = *s;
        if (c >= L'A' && c <= L'Z') c += L'a' - L'A';
        if (c != *low) return false;
    }
    return true;
}

/* scheme://host[:port][/path]; a bare service root asks for the standard
 * OpenAI-compatible chat endpoint, as the 1.x dialog allowed. */
static bool split_url(const WCHAR *url, bool *secure, WCHAR *host, int hcap, INTERNET_PORT *port, WCHAR *path, int pcap) {
    const WCHAR *p = url;
    while (*p == L' ') p++;
    if (prefix_ci(p, L"https://")) {
        *secure = true;
        *port = INTERNET_DEFAULT_HTTPS_PORT;
        p += 8;
    } else if (prefix_ci(p, L"http://")) {
        *secure = false;
        *port = INTERNET_DEFAULT_HTTP_PORT;
        p += 7;
    } else {
        return false;
    }
    int n = 0;
    while (*p && *p != L'/' && *p != L'?' && *p != L'#') {
        if (*p == L':') {
            p++;
            int v = 0;
            while (*p >= L'0' && *p <= L'9' && v <= 65535) v = v * 10 + (*p++ - L'0');
            if (v <= 0 || v > 65535) return false;
            *port = (INTERNET_PORT)v;
            break;
        }
        if (*p == L' ' || n >= hcap - 1) return false;
        host[n++] = *p++;
    }
    host[n] = 0;
    if (!n) return false;
    if (!*p || (*p == L'/' && (p[1] == 0 || p[1] == L'?' || p[1] == L'#'))) lstrcpynW(path, L"/v1/chat/completions", pcap);
    else lstrcpynW(path, p, pcap);
    return true;
}

static void CALLBACK http_worker(PTP_CALLBACK_INSTANCE instance, void *context) {
    (void)instance;
    win_http_job_t *job = (win_http_job_t *)context;
    WCHAR url[1024], host[256], path[1024], key[512] = L"", headers[1024];
    INTERNET_PORT port = 0;
    bool secure = false;
    if (!win_wide(job->url, url, ARRAYSIZE(url))) goto done;
    if (!split_url(url, &secure, host, ARRAYSIZE(host), &port, path, ARRAYSIZE(path))) goto done;
    if (job->key_hex && job->key_hex[0]) {
        /* A sealed blob is the normal case; a plain key typed into the ini by
         * hand still works. Either way it stays on this machine. */
        if (!unseal_key(job->key_hex, key, ARRAYSIZE(key)) && !win_wide(job->key_hex, key, ARRAYSIZE(key))) goto done;
        for (const WCHAR *k = key; *k; k++)
            if (*k < L' ' || *k == 0x7F) goto done;
    }
    if (key[0])
        wsprintfW(headers, L"Content-Type: application/json\r\nAccept: application/json\r\nAuthorization: Bearer %s\r\n", key);
    else
        lstrcpyW(headers, L"Content-Type: application/json\r\nAccept: application/json\r\n");
    SecureZeroMemory(key, sizeof(key));
    HINTERNET session = WinHttpOpen(L"sniplite", WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, NULL, NULL, 0);
    if (!session) session = WinHttpOpen(L"sniplite", WINHTTP_ACCESS_TYPE_DEFAULT_PROXY, NULL, NULL, 0);
    if (!session) goto done;
    WinHttpSetTimeouts(session, 10000, 10000, 20000, 120000);
    HINTERNET conn = WinHttpConnect(session, host, port, 0);
    HINTERNET req = conn ? WinHttpOpenRequest(conn, L"POST", path, NULL, WINHTTP_NO_REFERER,
                                              WINHTTP_DEFAULT_ACCEPT_TYPES, secure ? WINHTTP_FLAG_SECURE : 0) : NULL;
    if (req &&
        WinHttpSendRequest(req, headers, (DWORD)-1, job->body, (DWORD)job->len, (DWORD)job->len, 0) &&
        WinHttpReceiveResponse(req, NULL)) {
        DWORD status = 0, sz = sizeof(status);
        if (WinHttpQueryHeaders(req, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER, WINHTTP_HEADER_NAME_BY_INDEX,
                                &status, &sz, WINHTTP_NO_HEADER_INDEX)) {
            job->status = status;
            size_t cap = 0, len = 0;
            uint8_t *buf = NULL;
            for (;;) {
                if (len == cap) {
                    if (cap >= (1u << 20)) break;
                    size_t next = cap ? cap * 2 : 16384;
                    if (next > (1u << 20)) next = 1u << 20;
                    uint8_t *grown = (uint8_t *)realloc(buf, next);
                    if (!grown) break;
                    buf = grown;
                    cap = next;
                }
                DWORD got = 0;
                if (!WinHttpReadData(req, buf + len, (DWORD)(cap - len), &got) || !got) break;
                len += got;
            }
            job->response = buf;
            job->response_len = len;
            job->ok = true;
        }
    }
    if (req) WinHttpCloseHandle(req);
    if (conn) WinHttpCloseHandle(conn);
    WinHttpCloseHandle(session);
done:
    InterlockedExchange(&job->done, 1);
    PostMessageW(job->daemon, WM_HTTP_READY, 0, 0);
}

bool win_http_post_async(void *ctx,
                         const char *url,
                         const char *key_hex,
                         const uint8_t *body,
                         size_t len,
                         snip_http_callback_t callback,
                         void *user_data) {
    win_context_t *win = (win_context_t *)ctx;
    if (!win || !url || !*url || !callback || win->http_job || len > 0x40000000u) return false;
    win_http_job_t *job = (win_http_job_t *)calloc(1, sizeof(*job));
    if (!job) return false;
    job->daemon = win->daemon_hwnd;
    job->callback = callback;
    job->user_data = user_data;
    job->url = dup_text(url);
    job->key_hex = dup_text(key_hex ? key_hex : "");
    job->body = (uint8_t *)malloc(len ? len : 1);
    if (!job->url || !job->key_hex || !job->body) {
        free(job->url);
        free(job->key_hex);
        free(job->body);
        free(job);
        return false;
    }
    if (len) memcpy(job->body, body, len);
    job->len = len;
    if (!TrySubmitThreadpoolCallback(http_worker, job, NULL)) {
        free(job->url);
        free(job->key_hex);
        free(job->body);
        free(job);
        return false;
    }
    win->http_job = job;
    return true;
}

void win_http_complete(win_context_t *win) {
    win_http_job_t *job = win->http_job;
    if (!job || !InterlockedCompareExchange(&job->done, 0, 1)) return;
    win->http_job = NULL;
    job->callback(job->response ? job->response : (const uint8_t *)"", job->response_len, job->status, job->ok, job->user_data);
    free(job->response);
    free(job->body);
    free(job->url);
    free(job->key_hex);
    free(job);
}
