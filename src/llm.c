/* Translation through a large language model: an OpenAI-compatible chat completions
 * API (POST {"model", "messages"} -> choices[0].message.content).
 *
 * Only helper processes ask for it: the translation button on the text panel (the
 * capture's OCR helper) and the test on the preferences' LLM page. A request can
 * take seconds, and none of it belongs in the background process. */
#include "llm.h"
#include "http.h"
#include "lang.h"

/* The URL as WinHTTP wants it: https://host:port/path. False when there is no host. */
static bool url_split(const WCHAR *url, WCHAR *host, int hostcap, WCHAR *path, int pathcap, INTERNET_PORT *port,
                      bool *secure)
{
    const WCHAR *p = url;
    *secure = true;
    *port = 0;
    if (!wcsncmp(p, L"https://", 8))
        p += 8;
    else if (!wcsncmp(p, L"http://", 7)) {
        *secure = false;
        p += 7;
    }
    int n = 0;
    while (p[n] && p[n] != L':' && p[n] != L'/')
        n++;
    if (!n || n >= hostcap)
        return false;
    lstrcpynW(host, p, n + 1);
    p += n;
    if (*p == L':') {
        p++;
        if (*p < L'0' || *p > L'9')
            return false;
        long v = 0;
        while (*p >= L'0' && *p <= L'9') {
            v = v * 10 + (*p++ - L'0');
            if (v > 65535)
                return false;
        }
        *port = (INTERNET_PORT)v;
    }
    if (*p && *p != L'/') /* a host followed by neither a port nor a path */
        return false;
    lstrcpynW(path, *p ? p : L"/", pathcap);
    return host[0] && path[0];
}

/* The value of the first `"key": "string"` in a JSON text, unescaped into out.
 * False when the key is not there. What the models answer is plain JSON: the first
 * key that stands before a string is the one wanted ("content", "message"). */
static bool json_take(const WCHAR *json, const WCHAR *key, Str *out)
{
    int klen = (int)wcslen(key);
    for (const WCHAR *p = json; *p; p++) {
        if (*p != L'"' || wcsncmp(p + 1, key, (size_t)klen) || p[klen + 1] != L'"')
            continue;
        p += klen + 2;
        while (*p == L' ' || *p == L'\t' || *p == L'\r' || *p == L'\n')
            p++;
        if (*p++ != L':')
            continue;
        while (*p == L' ' || *p == L'\t' || *p == L'\r' || *p == L'\n')
            p++;
        if (*p != L'"')
            continue;
        p++;
        while (*p && *p != L'"') {
            WCHAR c = *p++;
            if (c == L'\\' && *p) {
                c = *p++;
                if (c == L'n')
                    c = L'\n';
                else if (c == L'r')
                    c = L'\r';
                else if (c == L't')
                    c = L'\t';
                else if (c == L'b')
                    c = L'\b';
                else if (c == L'f')
                    c = L'\f';
                else if (c == L'u') { /* \uXXXX: one UTF-16 unit; a surrogate pair arrives as two */
                    unsigned v = 0;
                    int i = 0;
                    for (; i < 4 && ((p[i] >= L'0' && p[i] <= L'9') || (p[i] >= L'a' && p[i] <= L'f') ||
                                     (p[i] >= L'A' && p[i] <= L'F'));
                         i++)
                        v = v * 16 + (p[i] <= L'9' ? p[i] - L'0' : (p[i] | 0x20) - L'a' + 10);
                    if (i == 4) {
                        p += 4;
                        c = (WCHAR)v;
                    } else {
                        c = L'u';
                    }
                }
            }
            str_addn(out, &c, 1);
        }
        return true;
    }
    return false;
}

/* A growing block of bytes: the answer arrives UTF-8, decoded once it is whole. */
typedef struct {
    char *p;
    int n, cap;
} Raw;

static bool raw_add(Raw *r, const char *data, int n)
{
    if (r->n + n + 1 > r->cap) {
        int cap = MAXI(16 * 1024, r->cap * 2);
        while (cap < r->n + n + 1)
            cap *= 2;
        char *p = mem_grow(r->p, (size_t)cap);
        if (!p)
            return false;
        r->p = p;
        r->cap = cap;
    }
    memcpy(r->p + r->n, data, (size_t)n);
    r->n += n;
    r->p[r->n] = 0;
    return true;
}

/* POST `body` to the URL of cfg. True when the request was made and the answer read,
 * whatever its status; the answer as UTF-16 goes to out. *status holds the code, 0
 * when the request could not be sent at all. */
static bool api_post(const LlmCfg *cfg, const WCHAR *body, Str *out, DWORD *status)
{
    WCHAR host[256], path[1024];
    INTERNET_PORT port;
    bool secure;
    *status = 0;
    if (!url_split(cfg->url, host, COUNTOF(host), path, COUNTOF(path), &port, &secure))
        return false;
    int n = WideCharToMultiByte(CP_UTF8, 0, body, -1, NULL, 0, NULL, NULL);
    if (!body[0] || n <= 1)
        return false;
    char *u8 = mem_alloc((size_t)n);
    if (!u8)
        return false;
    WideCharToMultiByte(CP_UTF8, 0, body, -1, u8, n, NULL, NULL);

    Str hdr = {0};
    str_add(&hdr, L"Content-Type: application/json\r\nAccept: application/json\r\n");
    if (cfg->key[0])
        str_addf(&hdr, L"Authorization: Bearer %s\r\n", cfg->key);

    /* a model can take its time: far longer than the update check's 15 seconds */
    static const DWORD tv[4] = {10000, 10000, 30000, 120000};
    Http h;
    bool ok = http_request(&h, L"POST", host, path, hdr.n ? hdr.p : NULL, u8, (DWORD)(n - 1), true, secure, port, status, tv);
    if (ok) {
        Raw raw = {0};
        enum { BUF = 16 * 1024 };
        char *buf = mem_alloc(BUF);
        ok = buf != NULL;
        for (DWORD got = 0; ok;) {
            if (!http_read(&h, buf, BUF, &got))
                break;
            if (!got)
                break;
            ok = raw_add(&raw, buf, (int)got);
        }
        mem_free(buf);
        if (ok && raw.n) {
            int w = MultiByteToWideChar(CP_UTF8, 0, raw.p, raw.n, NULL, 0);
            WCHAR *text = w > 0 ? mem_alloc(((size_t)w + 1) * sizeof(WCHAR)) : NULL;
            if (text && MultiByteToWideChar(CP_UTF8, 0, raw.p, raw.n, text, w) > 0)
                str_addn(out, text, w);
            else
                ok = false;
            mem_free(text);
        }
        mem_free(raw.p);
    }
    http_close(&h);
    str_free(&hdr);
    mem_free(u8);
    return ok;
}

/* What the model is asked to translate into: one of the languages the program speaks,
 * named by its own name ("Deutsch", "日本語"), which the model understands best. */
static void prompt_target(const LlmCfg *cfg, WCHAR *out, int cap)
{
    int t = cfg->target;
    if (t < 0 || t >= LG_COUNT)
        t = lang_choice();
    if (t < 0 || t >= LG_COUNT)
        t = lang_system();
    lstrcpynW(out, lang_name(t), cap);
}

bool llm_translate(const LlmCfg *cfg, const WCHAR *text, Str *out, WCHAR *err, int errcap)
{
    err[0] = 0;
    out->n = 0;
    if (!cfg->url[0]) {
        lstrcpynW(err, T(LLM_BAD_URL), errcap);
        return false;
    }
    if (!cfg->key[0]) {
        lstrcpynW(err, T(LLM_NO_KEY), errcap);
        return false;
    }
    if (!text[0]) {
        lstrcpynW(err, T(OCR_NONE), errcap);
        return false;
    }
    WCHAR host[256], path[1024];
    INTERNET_PORT port;
    bool secure;
    if (!url_split(cfg->url, host, COUNTOF(host), path, COUNTOF(path), &port, &secure)) {
        lstrcpynW(err, T(LLM_BAD_URL), errcap);
        return false;
    }
    WCHAR target[48];
    prompt_target(cfg, target, COUNTOF(target));
    Str sys = {0}; /* which language, and that nothing else is wanted back */
    str_addf(&sys, L"You are a translator. Translate the user's text into %s. Keep the layout: line breaks, "
                   L"lists and tables stay as they are. Answer with the translation only, without any note.",
             target);
    Str body = {0};
    str_add(&body, L"{\"model\":");
    str_add_json(&body, cfg->model[0] ? cfg->model : LLM_MODEL_DEFAULT);
    str_add(&body, L",\"messages\":[{\"role\":\"system\",\"content\":");
    str_add_json(&body, sys.p ? sys.p : L"");
    str_add(&body, L"},{\"role\":\"user\",\"content\":");
    str_add_json(&body, text);
    str_add(&body, L"}],\"stream\":false}");
    str_free(&sys);

    Str reply = {0};
    DWORD status = 0;
    bool sent = api_post(cfg, body.p ? body.p : L"", &reply, &status);
    bool ok = sent && json_take(reply.n ? reply.p : L"", L"content", out) && out->n > 0;
    if (!ok) {
        Str why = {0};
        json_take(reply.n ? reply.p : L"", L"message", &why); /* the service's own words */
        WCHAR short_why[128] = L""; /* it can be long: err has room for a line */
        if (why.n)
            lstrcpynW(short_why, why.p, COUNTOF(short_why));
        if (why.n)
            wsprintfW(err, L"HTTP %lu: %s", status, short_why);
        else if (status)
            wsprintfW(err, L"HTTP %lu", status);
        else if (sent)
            lstrcpynW(err, L"no answer", errcap);
        else
            wsprintfW(err, L"error %lu", GetLastError());
        str_free(&why);
    }
    str_free(&reply);
    str_free(&body);
    return ok;
}
