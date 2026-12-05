/* WinHTTP, loaded on demand so the DLL is only brought in when something is fetched.
 * Everything here is blocking and runs on a worker thread or in a short-lived helper
 * process, never in the background program's message loop. */
#include "http.h"

#ifndef WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY
#define WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY 4
#endif

typedef HINTERNET(WINAPI *PFN_Open)(LPCWSTR, DWORD, LPCWSTR, LPCWSTR, DWORD);
typedef HINTERNET(WINAPI *PFN_Connect)(HINTERNET, LPCWSTR, INTERNET_PORT, DWORD);
typedef HINTERNET(WINAPI *PFN_OpenRequest)(HINTERNET, LPCWSTR, LPCWSTR, LPCWSTR, LPCWSTR, LPCWSTR *, DWORD);
typedef BOOL(WINAPI *PFN_SetOption)(HINTERNET, DWORD, LPVOID, DWORD);
typedef BOOL(WINAPI *PFN_SetTimeouts)(HINTERNET, int, int, int, int);
typedef BOOL(WINAPI *PFN_Send)(HINTERNET, LPCWSTR, DWORD, LPVOID, DWORD, DWORD, DWORD_PTR);
typedef BOOL(WINAPI *PFN_Receive)(HINTERNET, LPVOID);
typedef BOOL(WINAPI *PFN_QueryHeaders)(HINTERNET, DWORD, LPCWSTR, LPVOID, LPDWORD, LPDWORD);
typedef BOOL(WINAPI *PFN_ReadData)(HINTERNET, LPVOID, DWORD, LPDWORD);
typedef BOOL(WINAPI *PFN_Close)(HINTERNET);

static struct {
    PFN_Open open;
    PFN_Connect connect;
    PFN_OpenRequest request;
    PFN_SetOption set_option;
    PFN_SetTimeouts timeouts;
    PFN_Send send;
    PFN_Receive receive;
    PFN_QueryHeaders headers;
    PFN_ReadData read;
    PFN_Close close;
} WH;

static bool wh_load(void)
{
    if (WH.close)
        return true;
    /* from System32: by name alone the program's folder is searched first */
    HMODULE h = LoadLibraryExW(L"winhttp.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!h)
        return false;
#define GET(field, name) WH.field = (void *)GetProcAddress(h, name)
    GET(open, "WinHttpOpen");
    GET(connect, "WinHttpConnect");
    GET(request, "WinHttpOpenRequest");
    GET(set_option, "WinHttpSetOption");
    GET(timeouts, "WinHttpSetTimeouts");
    GET(send, "WinHttpSendRequest");
    GET(receive, "WinHttpReceiveResponse");
    GET(headers, "WinHttpQueryHeaders");
    GET(read, "WinHttpReadData");
#undef GET
    PFN_Close close = (PFN_Close)(void *)GetProcAddress(h, "WinHttpCloseHandle");
    if (!WH.open || !WH.connect || !WH.request || !WH.timeouts || !WH.send || !WH.receive || !WH.read || !close)
        return false;
    WH.close = close;
    return true;
}

bool http_request(Http *h, const WCHAR *method, const WCHAR *host, const WCHAR *path, const WCHAR *headers,
                  const void *body, DWORD bodylen, bool follow, bool secure, INTERNET_PORT port, DWORD *status,
                  const DWORD tv[4])
{
    memset(h, 0, sizeof *h);
    *status = 0;
    if (!wh_load())
        return false;
    const WCHAR *ua = L"sniplite/" SNIPLITE_VERSION;
    h->s = WH.open(ua, WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0);
    if (!h->s) /* before Windows 8.1 */
        h->s = WH.open(ua, WINHTTP_ACCESS_TYPE_DEFAULT_PROXY, WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0);
    if (!h->s)
        return false;
    const DWORD kDefault[4] = {8000, 8000, 15000, 15000};
    tv = tv ? tv : kDefault;
    WH.timeouts(h->s, (int)tv[0], (int)tv[1], (int)tv[2], (int)tv[3]);
    if (!port)
        port = secure ? INTERNET_DEFAULT_HTTPS_PORT : INTERNET_DEFAULT_HTTP_PORT;
    h->c = WH.connect(h->s, host, port, 0);
    if (h->c)
        h->r = WH.request(h->c, method, path, NULL, WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES,
                          secure ? WINHTTP_FLAG_SECURE : 0);
    if (!h->r)
        return false;
    if (!follow) {
        DWORD f = WINHTTP_DISABLE_REDIRECTS;
        WH.set_option(h->r, WINHTTP_OPTION_DISABLE_FEATURE, &f, sizeof f);
    }
    if (!WH.send(h->r, headers, headers ? (DWORD)-1 : 0, (LPVOID)body, bodylen, bodylen, 0) || !WH.receive(h->r, NULL))
        return false;
    DWORD sz = sizeof *status;
    return WH.headers(h->r, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER, WINHTTP_HEADER_NAME_BY_INDEX, status,
                      &sz, WINHTTP_NO_HEADER_INDEX) != 0;
}

void http_close(Http *h)
{
    if (h->r) WH.close(h->r);
    if (h->c) WH.close(h->c);
    if (h->s) WH.close(h->s);
    memset(h, 0, sizeof *h);
}

bool http_header(Http *h, DWORD info, void *out, DWORD *size)
{
    return WH.headers(h->r, info, WINHTTP_HEADER_NAME_BY_INDEX, out, size, WINHTTP_NO_HEADER_INDEX) != 0;
}

bool http_read(Http *h, void *buf, DWORD cap, DWORD *got)
{
    return WH.read(h->r, buf, cap, got) != 0;
}

bool http_fetch(const WCHAR *host, const WCHAR *path, const WCHAR *headers, DWORD *status,
                bool (*sink)(const void *data, DWORD n, void *ctx), void *ctx)
{
    *status = 0;
    enum { BUF = 64 * 1024 };
    BYTE *buf = mem_alloc(BUF);
    Http h;
    bool ok = buf && http_request(&h, L"GET", host, path, headers, NULL, 0, true, true, 0, status, NULL) &&
              (*status == 200 || *status == 206);
    for (DWORD got = 0; ok;) {
        ok = http_read(&h, buf, BUF, &got) != 0;
        if (!ok || !got)
            break; /* failed, or the end */
        if (!sink(buf, got, ctx)) {
            ok = false; /* the caller has enough, or gave up */
            break;
        }
    }
    if (buf)
        http_close(&h);
    mem_free(buf);
    return ok;
}
