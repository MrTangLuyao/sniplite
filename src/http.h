/* HTTP over WinHTTP, loaded on demand (update.c's checks and downloads, the OCR
 * module's, the LLM's translations). The system proxy settings are used. */
#pragma once
#include "common.h"
#include <winhttp.h>

/* one request, opened; read it with http_read, ask for its headers with http_header */
typedef struct {
    HINTERNET s, c, r;
} Http;

/* tv: resolve, connect, send, receive, in milliseconds; NULL: 8000, 8000, 15000, 15000.
 * body/bodylen: what a POST carries, both 0 for a GET. follow: redirects are walked.
 * secure: https; port 0: the scheme's default. False when the request could not be
 * sent or the answer not received; *status holds the code (0 when there was none). */
bool http_request(Http *h, const WCHAR *method, const WCHAR *host, const WCHAR *path, const WCHAR *headers,
                  const void *body, DWORD bodylen, bool follow, bool secure, INTERNET_PORT port, DWORD *status,
                  const DWORD tv[4]);
void http_close(Http *h);

/* info: WINHTTP_QUERY_...; with WINHTTP_QUERY_FLAG_NUMBER a DWORD, else a wide string. */
bool http_header(Http *h, DWORD info, void *out, DWORD *size);
bool http_read(Http *h, void *buf, DWORD cap, DWORD *got); /* false at the end or on error */

/* GET https://host/path, following redirects; the body goes to sink piece by piece
 * (false from it ends the transfer). headers: more request headers, each ending in
 * CR LF, or NULL. *status is set before the first piece: 200, or 206 for a range.
 * True when the whole body went through. Blocking. */
bool http_fetch(const WCHAR *host, const WCHAR *path, const WCHAR *headers, DWORD *status,
                bool (*sink)(const void *data, DWORD n, void *ctx), void *ctx);
