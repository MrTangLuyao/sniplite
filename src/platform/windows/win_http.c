#include "win_http.h"
#include "../translation.h"
#include <stdlib.h>
#include <string.h>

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

/* Each translation has one worker reference and one UI reference.
 * Replacing or cancelling a request releases the Zig context immediately.
 * A worker finishing later can only signal the daemon, never the editor. */
typedef struct win_http_job {
    HWND daemon;
    HINTERNET session;
    snip_http_callback_t callback;
    void *user_data;
    LONG refs, done, cancelled;
    uint32_t mode;
    char url[SNIP_HTTP_URL_CAP], binding[SNIP_HTTP_BINDING_CAP];
    char key_hex[SNIP_HTTP_KEY_CAP], region[SNIP_HTTP_REGION_CAP];
    size_t len, response_len;
    uint8_t *response;
    uint32_t status;
    bool ok;
    uint8_t body[];
} win_http_job_t;

static void release_job(win_http_job_t *job) {
    if (InterlockedDecrement(&job->refs)) return;
    if (job->session) WinHttpCloseHandle(job->session);
    if (job->response) SecureZeroMemory(job->response, job->response_len);
    free(job->response);
    SecureZeroMemory(job, sizeof(*job) + job->len);
    free(job);
}

static bool cancelled(win_http_job_t *job) {
    return InterlockedCompareExchange(&job->cancelled, 0, 0) != 0;
}

/* Never pass a partial page or incomplete JSON to a provider parser. */
static bool read_response(win_http_job_t *job, HINTERNET req) {
    const DWORD limit = job->mode == SNIP_HTTP_BING_PAGE ? 2u << 20 : 1u << 20;
    DWORD cap = 0;
    ULONGLONG start = GetTickCount64();
    while (!cancelled(job) && GetTickCount64() - start < 60000) {
        if (job->response_len == cap) {
            if (cap == limit) {
                BYTE extra;
                DWORD got;
                return WinHttpReadData(req, &extra, 1, &got) && !got;
            }
            cap = cap ? cap * 2 : 16384;
            uint8_t *p = realloc(job->response, cap);
            if (!p) return false;
            job->response = p;
        }
        DWORD got;
        if (!WinHttpReadData(req, job->response + job->response_len, cap - (DWORD)job->response_len, &got)) return false;
        if (!got) return true;
        job->response_len += got;
    }
    return false;
}

static void CALLBACK http_worker(PTP_CALLBACK_INSTANCE instance, void *context) {
    (void)instance;
    win_http_job_t *job = context;
    HINTERNET conn = NULL, req = NULL;
    WCHAR url[SNIP_HTTP_URL_CAP], host[SNIP_HTTP_BINDING_CAP], path[SNIP_HTTP_URL_CAP];
    WCHAR key[512] = L"", headers[768] = L"";
    URL_COMPONENTS parts = {.dwStructSize = sizeof(parts), .lpszHostName = host, .dwHostNameLength = ARRAYSIZE(host),
                            .lpszUrlPath = path, .dwUrlPathLength = ARRAYSIZE(path)};
    if (cancelled(job) || !win_wide(job->url, url, ARRAYSIZE(url)) ||
        !WinHttpCrackUrl(url, 0, ICU_REJECT_USERPWD, &parts)) goto done;
    bool secure = parts.nScheme == INTERNET_SCHEME_HTTPS;
    bool local = !lstrcmpiW(host, L"localhost") || !lstrcmpW(host, L"127.0.0.1") ||
                 !lstrcmpW(host, L"[::1]") || !lstrcmpW(host, L"::1");
    bool chat = job->mode == SNIP_HTTP_CHAT;
    bool page = job->mode == SNIP_HTTP_BING_PAGE;
    bool form = job->mode == SNIP_HTTP_GOOGLE_WEB || job->mode == SNIP_HTTP_BING_WEB || job->mode == SNIP_HTTP_MEMORY;
    if (!secure && (!chat || !local || parts.nScheme != INTERNET_SCHEME_HTTP)) goto done;
    if (chat) {
        if (!local && !job->key_hex[0]) goto done;
        if (!parts.dwUrlPathLength || !lstrcmpW(path, L"/") || !lstrcmpW(path, L"/v1") || !lstrcmpW(path, L"/v1/"))
            lstrcpyW(path, L"/v1/chat/completions");
    }
    if (!page) lstrcpyW(headers, form ? L"Content-Type: application/x-www-form-urlencoded\r\n" :
                                        L"Content-Type: application/json\r\nAccept: application/json\r\n");
    if (job->key_hex[0]) {
        if (!win_ai_key_open(job->binding, job->key_hex, key, ARRAYSIZE(key))) goto done;
        const WCHAR *prefix;
        switch (job->mode) {
            case SNIP_HTTP_CHAT: prefix = L"Authorization: Bearer "; break;
            case SNIP_HTTP_GOOGLE: prefix = L"X-Goog-Api-Key: "; break;
            case SNIP_HTTP_AZURE: prefix = L"Ocp-Apim-Subscription-Key: "; break;
            case SNIP_HTTP_DEEPL: {
                prefix = L"Authorization: DeepL-Auth-Key ";
                size_t n = wcslen(key);
                if (n >= 3 && !wcscmp(key + n - 3, L":fx")) lstrcpyW(host, L"api-free.deepl.com");
                break;
            }
            default: goto done;
        }
        lstrcatW(headers, prefix);
        lstrcatW(headers, key);
        lstrcatW(headers, L"\r\n");
        if (job->region[0]) {
            WCHAR region[SNIP_HTTP_REGION_CAP];
            if (!win_wide(job->region, region, ARRAYSIZE(region))) goto done;
            lstrcatW(headers, L"Ocp-Apim-Subscription-Region: ");
            lstrcatW(headers, region);
            lstrcatW(headers, L"\r\n");
        }
        SecureZeroMemory(key, sizeof(key));
    }
    if (!job->session) {
        job->session = WinHttpOpen(L"sniplite", local ? WINHTTP_ACCESS_TYPE_NO_PROXY : WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY,
                                   WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0);
        if (!job->session || !WinHttpSetTimeouts(job->session, 5000, 7000, 10000, chat ? 45000 : 15000)) goto done;
    }
    conn = WinHttpConnect(job->session, host, parts.nPort, 0);
    if (!conn) goto done;
    req = WinHttpOpenRequest(conn, page ? L"GET" : L"POST", path, NULL, WINHTTP_NO_REFERER,
                             WINHTTP_DEFAULT_ACCEPT_TYPES, secure ? WINHTTP_FLAG_SECURE : 0);
    DWORD disabled = WINHTTP_DISABLE_REDIRECTS | WINHTTP_DISABLE_COOKIES | WINHTTP_DISABLE_AUTHENTICATION;
    DWORD bytes = sizeof(job->status);
    if (!req || !WinHttpSetOption(req, WINHTTP_OPTION_DISABLE_FEATURE, &disabled, sizeof(disabled))) goto done;
    if (page) {
        DWORD decode = WINHTTP_DECOMPRESSION_FLAG_ALL;
        WinHttpSetOption(req, WINHTTP_OPTION_DECOMPRESSION, &decode, sizeof(decode));
    }
    if (cancelled(job) || !WinHttpSendRequest(req, page ? NULL : headers, page ? 0 : (DWORD)-1,
                                             page ? NULL : job->body, (DWORD)job->len, (DWORD)job->len, 0) ||
        cancelled(job) || !WinHttpReceiveResponse(req, NULL) ||
        !WinHttpQueryHeaders(req, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
                             WINHTTP_HEADER_NAME_BY_INDEX, &job->status, &bytes, WINHTTP_NO_HEADER_INDEX)) goto done;
    job->ok = job->status == HTTP_STATUS_OK && read_response(job, req);
done:
    SecureZeroMemory(headers, sizeof(headers));
    SecureZeroMemory(key, sizeof(key));
    if (req) WinHttpCloseHandle(req);
    if (conn) WinHttpCloseHandle(conn);
    InterlockedExchange(&job->done, 1);
    if (!cancelled(job)) PostMessageW(job->daemon, WM_HTTP_READY, 0, 0);
    release_job(job);
}

void win_http_cancel(void *ctx) {
    win_context_t *win = ctx;
    if (!win) return;
    win_http_job_t *job = win->http_job;
    if (!job) return;
    win->http_job = NULL;
    InterlockedExchange(&job->cancelled, 1);
    job->callback((const uint8_t *)"", 0, 0, false, job->user_data);
    release_job(job);
}

bool win_http_post_async(void *ctx, const snip_http_request_t *request,
                         snip_http_callback_t callback, void *user_data) {
    win_context_t *win = ctx;
    if (!win || !callback || !snip_http_valid_service(request)) return false;
    win_http_job_t *job = calloc(1, sizeof(*job) + request->len);
    if (!job) return false;
    job->refs = 2;
    job->daemon = win->daemon_hwnd;
    job->callback = callback;
    job->user_data = user_data;
    job->mode = request->mode;
    strcpy(job->url, request->url);
    strcpy(job->binding, request->binding);
    strcpy(job->key_hex, request->key_hex);
    strcpy(job->region, request->region);
    if (request->len) memcpy(job->body, request->body, request->len);
    job->len = request->len;
    /* Transfer the connection pool only to a continuation of this request.
       No idle handle is kept between independent translations. */
    win_http_job_t *prior = win->http_delivery;
    if (prior && prior->ok && !strcmp(prior->binding, job->binding) &&
        (prior->mode == job->mode || (prior->mode == SNIP_HTTP_BING_PAGE && job->mode == SNIP_HTTP_BING_WEB))) {
        job->session = prior->session;
        prior->session = NULL;
    }
    if (!TrySubmitThreadpoolCallback(http_worker, job, NULL)) {
        job->refs = 1;
        release_job(job);
        return false;
    }
    win_http_cancel(win);
    win->http_job = job;
    return true;
}

/* The callback can start the next batch and reuse the current HTTP session. */
void win_http_complete(win_context_t *win) {
    win_http_job_t *job = win->http_job;
    if (!job || !InterlockedCompareExchange(&job->done, 0, 1)) return;
    win->http_job = NULL;
    win->http_delivery = job;
    job->callback(job->ok && job->response ? job->response : (const uint8_t *)"",
                  job->ok ? job->response_len : 0, job->status, job->ok, job->user_data);
    win->http_delivery = NULL;
    release_job(job);
}
