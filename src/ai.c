/* Translation by an OpenAI-compatible chat service: whatever address the user gives in the
 * preferences, the model there, and the key. Nothing is sent until all three are set.
 *
 * The request is built as UTF-16 and escaped by str_add_json (non-ASCII as \uXXXX, which
 * every JSON reader takes), then handed over as UTF-8. The answer is read piece by piece
 * into one buffer and picked apart by hand: the few fields that matter, not a JSON parser.
 *
 * Blocking throughout: the text panel's helper calls this from a worker thread. */
#include "ai.h"
#include "config.h"
#include "lang.h"
#include "update.h"
#include <wincrypt.h>

enum { AI_TEXT_MAX = 8000, AI_BODY_MAX = 1 << 20 };

typedef struct {
    char *p;
    int n, cap;
    bool over;
} Bytes;

static bool bytes_add(Bytes *b, const char *data, int n)
{
    if (b->over || b->n + n > AI_BODY_MAX) {
        b->over = true;
        return false;
    }
    if (b->n + n + 1 > b->cap) {
        int cap = b->cap ? b->cap : 4096;
        while (cap < b->n + n + 1)
            cap *= 2;
        char *p = mem_grow(b->p, (size_t)cap);
        if (!p)
            return false;
        b->p = p;
        b->cap = cap;
    }
    memcpy(b->p + b->n, data, (size_t)n);
    b->n += n;
    b->p[b->n] = 0;
    return true;
}

static void bytes_free(Bytes *b)
{
    mem_free(b->p);
    memset(b, 0, sizeof *b);
}

/* what http_post() wants: the answer, piece by piece, into one buffer */
static bool bytes_add_sink(const void *data, DWORD n, void *ctx)
{
    return bytes_add((Bytes *)ctx, (const char *)data, (int)n);
}

/* ---- the key -------------------------------------------------------------------- */

typedef BOOL(WINAPI *PFN_Protect)(DATA_BLOB *, LPCWSTR, DATA_BLOB *, void *, void *, DWORD, DATA_BLOB *);
typedef BOOL(WINAPI *PFN_Unprotect)(DATA_BLOB *, void **, DATA_BLOB *, void *, void *, DWORD, DATA_BLOB *);

static struct {
    PFN_Protect protect;
    PFN_Unprotect unprotect;
} CR;

static bool crypt_load(void)
{
    if (CR.protect)
        return true;
    HMODULE h = LoadLibraryExW(L"crypt32.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!h)
        return false;
    CR.protect = (PFN_Protect)(void *)GetProcAddress(h, "CryptProtectData");
    CR.unprotect = (PFN_Unprotect)(void *)GetProcAddress(h, "CryptUnprotectData");
    return CR.protect && CR.unprotect;
}

/* Opened only by the same Windows user on the same computer. */
static const char kEntropy[] = "sniplite.translate";

static void to_hex(WCHAR *out, const BYTE *b, int n)
{
    static const WCHAR k[] = L"0123456789abcdef";
    for (int i = 0; i < n; i++) {
        out[i * 2] = k[b[i] >> 4];
        out[i * 2 + 1] = k[b[i] & 15];
    }
    out[n * 2] = 0;
}

static int hex_digit(WCHAR c)
{
    if (c >= L'0' && c <= L'9')
        return c - L'0';
    if (c >= L'a' && c <= L'f')
        return c - L'a' + 10;
    if (c >= L'A' && c <= L'F')
        return c - L'A' + 10;
    return -1;
}

/* the bytes of a hex string; -1 when it is not one, or holds more than cap */
static int from_hex(const WCHAR *s, BYTE *b, int cap)
{
    int n = 0;
    for (; s[0]; s += 2) {
        int hi = hex_digit(s[0]), lo = s[1] ? hex_digit(s[1]) : -1;
        if (hi < 0 || lo < 0 || n >= cap)
            return -1;
        b[n++] = (BYTE)(hi << 4 | lo);
    }
    return n;
}

bool ai_key_seal(const WCHAR *plain, WCHAR *hex, int cap)
{
    hex[0] = 0;
    if (!plain || !*plain)
        return true; /* forgotten */
    if (!crypt_load())
        return false;
    DATA_BLOB in = {(DWORD)(wcslen(plain) * sizeof(WCHAR)), (BYTE *)(void *)plain}, out = {0};
    DATA_BLOB ent = {sizeof kEntropy - 1, (BYTE *)(void *)kEntropy};
    if (!CR.protect(&in, L"sniplite", &ent, NULL, NULL, CRYPTPROTECT_UI_FORBIDDEN, &out))
        return false;
    bool ok = (int)out.cbData * 2 + 1 <= cap;
    if (ok)
        to_hex(hex, out.pbData, (int)out.cbData);
    LocalFree(out.pbData);
    return ok;
}

bool ai_key_open(const WCHAR *hex, WCHAR *plain, int cap)
{
    plain[0] = 0;
    if (!hex || !*hex)
        return true; /* no key yet */
    BYTE blob[AI_KEY_HEX / 2];
    int n = from_hex(hex, blob, COUNTOF(blob));
    if (n <= 0 || !crypt_load())
        return false;
    DATA_BLOB in = {(DWORD)n, blob}, out = {0};
    DATA_BLOB ent = {sizeof kEntropy - 1, (BYTE *)(void *)kEntropy};
    if (!CR.unprotect(&in, NULL, &ent, NULL, NULL, CRYPTPROTECT_UI_FORBIDDEN, &out))
        return false;
    int w = (int)(out.cbData / sizeof(WCHAR));
    bool ok = w > 0 && w < cap;
    if (ok) {
        memcpy(plain, out.pbData, (size_t)w * sizeof(WCHAR));
        plain[w] = 0;
    }
    LocalFree(out.pbData);
    return ok;
}

/* ---- the request ------------------------------------------------------------------ */

/* the language to translate into: the one this program speaks */
static const WCHAR *ai_target(void)
{
    static const WCHAR *const kNames[LG_COUNT] = {L"Simplified Chinese", L"Traditional Chinese", L"English", L"Japanese",
                                                  L"Korean",             L"French",              L"German",  L"Spanish"};
    int lg = lang_choice();
    if (lg < 0 || lg >= LG_COUNT)
        lg = lang_system();
    return lg >= 0 && lg < LG_COUNT ? kNames[lg] : L"English";
}

/* ---- the answer ------------------------------------------------------------------- */

static const char *find_text(const char *p, const char *end, const char *t)
{
    int n = lstrlenA(t);
    for (; p + n <= end; p++)
        if (!memcmp(p, t, (size_t)n))
            return p;
    return NULL;
}

static int hex4(const char *p)
{
    int v = 0;
    for (int i = 0; i < 4; i++) {
        char c = p[i];
        int d = c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : c >= 'A' && c <= 'F' ? c - 'A' + 10 : -1;
        if (d < 0)
            return -1;
        v = v << 4 | d;
    }
    return v;
}

static void utf8_put(Bytes *b, unsigned cp)
{
    char d[4];
    int n;
    if (cp < 0x80) {
        d[0] = (char)cp;
        n = 1;
    } else if (cp < 0x800) {
        d[0] = (char)(0xC0 | cp >> 6);
        d[1] = (char)(0x80 | (cp & 0x3F));
        n = 2;
    } else if (cp < 0x10000) {
        d[0] = (char)(0xE0 | cp >> 12);
        d[1] = (char)(0x80 | (cp >> 6 & 0x3F));
        d[2] = (char)(0x80 | (cp & 0x3F));
        n = 3;
    } else {
        d[0] = (char)(0xF0 | cp >> 18);
        d[1] = (char)(0x80 | (cp >> 12 & 0x3F));
        d[2] = (char)(0x80 | (cp >> 6 & 0x3F));
        d[3] = (char)(0x80 | (cp & 0x3F));
        n = 4;
    }
    bytes_add(b, d, n);
}

/* A JSON string at p (its opening quote) as UTF-8 into out; pp goes past its end. */
static bool json_bytes(const char **pp, const char *end, Bytes *out)
{
    const char *p = *pp;
    if (p >= end || *p != '"')
        return false;
    for (p++; p < end; p++) {
        char c = *p;
        if (c == '"') {
            *pp = p + 1;
            return true;
        }
        if (c != '\\') { /* UTF-8 as it came: one character may be several bytes */
            bytes_add(out, p, 1);
            continue;
        }
        if (++p >= end)
            return false;
        switch (*p) {
        case 'n': bytes_add(out, "\n", 1); break;
        case 'r': bytes_add(out, "\r", 1); break;
        case 't': bytes_add(out, "\t", 1); break;
        case 'b': bytes_add(out, "\b", 1); break;
        case 'f': bytes_add(out, "\f", 1); break;
        case 'u': {
            if (p + 4 >= end)
                return false;
            int u = hex4(p + 1);
            if (u < 0)
                return false;
            p += 4;
            unsigned cp = (unsigned)u;
            if (cp >= 0xD800 && cp <= 0xDBFF && p + 6 < end && p[1] == '\\' && p[2] == 'u') {
                int lo = hex4(p + 3); /* a character outside the BMP: its two halves */
                if (lo >= 0xDC00 && lo <= 0xDFFF) {
                    cp = 0x10000 + ((cp - 0xD800) << 10) + ((unsigned)lo - 0xDC00);
                    p += 6;
                }
            }
            utf8_put(out, cp);
            break;
        }
        default: bytes_add(out, p, 1); break; /* \" \\ \/ and anything else odd */
        }
    }
    return false;
}

/* out gets the value of "key" in the JSON at p, decoded. A null value is skipped and the
 * search goes on: some services send "content": null beside the real text. */
static bool json_field(const char *p, const char *end, const char *key, Str *out)
{
    char pat[32];
    wsprintfA(pat, "\"%s\"", key);
    int n = lstrlenA(pat);
    for (const char *q; (q = find_text(p, end, pat));) {
        q += n;
        while (q < end && (*q == ' ' || *q == '\t' || *q == '\r' || *q == '\n'))
            q++;
        if (q < end && *q == ':')
            q++;
        while (q < end && (*q == ' ' || *q == '\t' || *q == '\r' || *q == '\n'))
            q++;
        if (q < end && *q == '"') {
            Bytes b = {0};
            bool ok = json_bytes(&q, end, &b) && b.n >= 0;
            int w = ok && b.n ? MultiByteToWideChar(CP_UTF8, 0, b.p, b.n, NULL, 0) : 0;
            out->n = 0;
            WCHAR *t = w > 0 ? mem_alloc(((size_t)w + 1) * sizeof(WCHAR)) : NULL;
            if (t) {
                MultiByteToWideChar(CP_UTF8, 0, b.p, b.n, t, w);
                t[w] = 0;
                str_addn(out, t, w);
                mem_free(t);
            }
            bytes_free(&b);
            return ok;
        }
        p = q > p ? q : q + 1;
    }
    return false;
}

/* The line for a code: what went wrong, for the user. */
const WCHAR *ai_why(int code)
{
    return code == AI_NO_CONF ? T(AI_NO_CONF)
         : code == AI_AUTH   ? T(AI_AUTH)
         : code == AI_LIMIT  ? T(AI_LIMIT)
         : code == AI_HTTP   ? T(AI_HTTP)
         : code == AI_REPLY  ? T(AI_REPLY)
         : code == AI_NET    ? T(AI_NET)
                             : T(AI_FAILED);
}

/* ---- the call ---------------------------------------------------------------------- */

static int fail_with(int code, const WCHAR *line, const WCHAR *detail, WCHAR *why, int cap)
{
    lstrcpynW(why, line ? line : L"", cap);
    if (detail && *detail && lstrlenW(why) + 3 < cap) {
        lstrcatW(why, L" — ");
        lstrcatW(why, detail);
    }
    return code;
}

/* The service and its key: AI_OK when both are there, why says what is missing. */
static int ai_ready(Config *c, WCHAR *key, int cap, WCHAR *why, int wcap)
{
    config_load(c);
    if (!c->ai_url[0] || !c->ai_model[0])
        return fail_with(AI_NO_CONF, T(AI_NO_CONF), NULL, why, wcap);
    if (!ai_key_open(c->ai_key, key, cap) || !key[0])
        return fail_with(AI_NO_CONF, T(AI_NO_KEY), NULL, why, wcap);
    for (const WCHAR *k = key; *k; k++) /* a line break in it would go into the request's headers */
        if (*k < L' ' || *k == 0x7F)
            return fail_with(AI_NO_CONF, T(AI_NO_KEY), NULL, why, wcap);
    return AI_OK;
}

/* The body of the request: the model, the system prompt and the user's text. */
static void ai_body(Str *body, const Config *c, const WCHAR *system, const WCHAR *user)
{
    str_add(body, L"{\"model\":");
    str_add_json(body, c->ai_model);
    str_add(body, L",\"messages\":[{\"role\":\"system\",\"content\":");
    str_add_json(body, system);
    str_add(body, L"},{\"role\":\"user\",\"content\":");
    str_add_json(body, user);
    str_add(body, L"}],\"temperature\":0,\"stream\":false}");
}

/* Sends the body and reads the answer into rb. The code says what happened; why, when
 * it did not go well, holds a line for the user. */
static int ai_post(const Config *c, const WCHAR *key, const Str *body, Bytes *rb, WCHAR *why, int cap)
{
    int n = body->n ? WideCharToMultiByte(CP_UTF8, 0, body->p, body->n, NULL, 0, NULL, NULL) : 0;
    char *utf8 = n > 0 ? mem_alloc((size_t)n) : NULL;
    if (!utf8)
        return fail_with(AI_NET, T(AI_FAILED), NULL, why, cap);
    WideCharToMultiByte(CP_UTF8, 0, body->p, body->n, utf8, n, NULL, NULL);

    Str head = {0};
    str_add(&head, L"Content-Type: application/json\r\nAccept: application/json\r\nAuthorization: Bearer ");
    str_add(&head, key);
    str_add(&head, L"\r\n");

    DWORD status = 0;
    /* the status tells what happened; a body cut short shows when it is read */
    http_post(c->ai_url, head.p, utf8, (DWORD)n, &status, bytes_add_sink, rb);
    str_free(&head);
    mem_free(utf8);

    int code = AI_OK;
    if (!status) /* nothing answered at all: no connection, no name, no TLS */
        code = AI_NET;
    else if (status == 401 || status == 403)
        code = AI_AUTH;
    else if (status == 429)
        code = AI_LIMIT;
    else if (status != 200)
        code = AI_HTTP;
    if (code == AI_OK)
        return AI_OK;

    const char *p = rb->p ? rb->p : "", *end = p + rb->n;
    Str detail = {0};
    const char *e = rb->p ? find_text(p, end, "\"error\"") : NULL; /* what the service said */
    if (e)
        json_field(e, end, "message", &detail);
    const WCHAR *line = ai_why(code);
    WCHAR st[40] = L"";
    if (!detail.n && status && code != AI_REPLY)
        wsprintfW(st, T(AI_STATUS), (int)status);
    fail_with(code, line, detail.n ? detail.p : st, why, cap);
    str_free(&detail);
    return code;
}

int ai_translate(const WCHAR *text, Str *out, WCHAR *why, int cap)
{
    why[0] = 0;
    Config c;
    WCHAR key[AI_KEY_CAP];
    int code = ai_ready(&c, key, COUNTOF(key), why, cap);
    if (code != AI_OK)
        return code;
    int len = lstrlenW(text);
    if (!len)
        return fail_with(AI_REPLY, T(AI_NONE), NULL, why, cap);

    /* A long selection is cut: an answer costs what it costs, and a paragraph that long is
     * a mistake rather than a request. */
    WCHAR *cut = NULL;
    if (len > AI_TEXT_MAX) {
        cut = mem_alloc((AI_TEXT_MAX + 1) * sizeof(WCHAR));
        if (!cut)
            return fail_with(AI_NET, T(AI_FAILED), NULL, why, cap);
        lstrcpynW(cut, text, AI_TEXT_MAX + 1);
        text = cut;
    }

    Str prompt = {0}, body = {0};
    str_addf(&prompt, T(AI_PROMPT), ai_target());
    ai_body(&body, &c, prompt.p ? prompt.p : L"", text);
    str_free(&prompt);
    mem_free(cut);

    Bytes rb = {0};
    code = ai_post(&c, key, &body, &rb, why, cap);
    str_free(&body);

    if (code == AI_OK) {
        const char *p = rb.p ? rb.p : "", *end = p + rb.n;
        if (!rb.p || !json_field(p, end, "content", out) || !out->n) {
            out->n = 0;
            fail_with(AI_REPLY, T(AI_REPLY), NULL, why, cap);
            code = AI_REPLY;
        }
    }
    bytes_free(&rb);
    return code;
}

/* ---- several lines at once ----------------------------------------------------------- */

/* The lines as they go to the service: numbered, one per line. */
static void ai_lines_ask(Str *s, const AiLine *lines, int n)
{
    for (int i = 0; i < n; i++) {
        str_addf(s, L"%d. ", i + 1);
        str_addn(s, lines[i].text, lines[i].len);
        str_add(s, L"\n");
    }
}

/* the length of a line of the answer, without the end of line it may end with */
static int ai_line_len(const WCHAR *p, int len)
{
    if (len > 0 && p[len - 1] == L'\r')
        len--;
    return len;
}

/* The answer: one line for each line that was asked about, in the same order, each with
 * its number in front. out[i] gets the translation of lines[i]; a line the service did
 * not answer keeps its own text. */
static void ai_lines_answer(Str *out, const AiLine *lines, int n, const WCHAR *ans, int alen)
{
    if (n <= 0)
        return;
    BYTE *has = mem_alloc((size_t)n);
    if (!has)
        return;
    int found = 0;
    for (const WCHAR *p = ans, *end = ans + alen; p < end;) {
        const WCHAR *nl = p;
        while (nl < end && *nl != L'\n')
            nl++;
        int k = 0;
        const WCHAR *q = p;
        while (q < nl && *q >= L'0' && *q <= L'9') {
            k = k * 10 + (*q - L'0');
            q++;
        }
        if (q > p && k >= 1 && k <= n) { /* the number, then a separator, then the text */
            while (q < nl && (*q == L'.' || *q == L')' || *q == L':' || *q == L'\xFF1A' || *q == L',' || *q == L'\x3001'))
                q++;
            while (q < nl && (*q == L' ' || *q == L'\t'))
                q++;
            int len = ai_line_len(q, (int)(nl - q));
            if (len > 0 && !has[k - 1]) {
                str_addn(&out[k - 1], q, len);
                has[k - 1] = 1;
                found++;
            }
        }
        p = nl < end ? nl + 1 : end;
    }
    if (!found) {
        /* no numbers in front: the lines come in the order they were asked in, but only
         * when there are exactly as many of them */
        int count = 0;
        for (const WCHAR *p = ans, *end = ans + alen; p < end;) {
            const WCHAR *nl = p;
            while (nl < end && *nl != L'\n')
                nl++;
            if (nl > p)
                count++;
            p = nl < end ? nl + 1 : end;
        }
        if (count == n) {
            int i = 0;
            for (const WCHAR *p = ans, *end = ans + alen; p < end && i < n;) {
                const WCHAR *nl = p;
                while (nl < end && *nl != L'\n')
                    nl++;
                const WCHAR *q = p;
                while (q < nl && (*q == L' ' || *q == L'\t'))
                    q++;
                int len = ai_line_len(q, (int)(nl - q));
                if (len > 0) {
                    str_addn(&out[i], q, len);
                    i++;
                }
                p = nl < end ? nl + 1 : end;
            }
        }
    }
    /* a line the service did not answer keeps its own text */
    for (int i = 0; i < n; i++)
        if (!out[i].n)
            str_addn(&out[i], lines[i].text, lines[i].len);
    mem_free(has);
}

int ai_translate_lines(const AiLine *lines, int n, Str *out, WCHAR *why, int cap)
{
    why[0] = 0;
    if (!lines || n <= 0)
        return fail_with(AI_REPLY, T(AI_NONE), NULL, why, cap);
    Config c;
    WCHAR key[AI_KEY_CAP];
    int code = ai_ready(&c, key, COUNTOF(key), why, cap);
    if (code != AI_OK)
        return code;

    /* The lines, numbered. A picture with a lot of text is cut short: an answer costs
     * what it costs. */
    Str ask = {0};
    int total = 0, asked = 0;
    for (int i = 0; i < n; i++) {
        if (total + lines[i].len > AI_TEXT_MAX)
            break;
        total += lines[i].len;
        asked++;
    }
    if (!asked) {
        str_free(&ask);
        return fail_with(AI_REPLY, T(AI_NONE), NULL, why, cap);
    }
    ai_lines_ask(&ask, lines, asked);

    Str prompt = {0}, body = {0}, raw = {0};
    str_addf(&prompt, T(AI_PROMPT_LINES), ai_target());
    ai_body(&body, &c, prompt.p ? prompt.p : L"", ask.p ? ask.p : L"");
    str_free(&prompt);
    str_free(&ask);

    Bytes rb = {0};
    code = ai_post(&c, key, &body, &rb, why, cap);
    str_free(&body);

    if (code == AI_OK) {
        const char *p = rb.p ? rb.p : "", *end = p + rb.n;
        if (!rb.p || !json_field(p, end, "content", &raw) || !raw.n) {
            fail_with(AI_REPLY, T(AI_REPLY), NULL, why, cap);
            code = AI_REPLY;
        } else {
            ai_lines_answer(out, lines, asked, raw.p, raw.n);
            for (int i = asked; i < n; i++) /* the lines that did not fit in the request */
                str_addn(&out[i], lines[i].text, lines[i].len);
        }
    }
    bytes_free(&rb);
    str_free(&raw);
    return code;
}
