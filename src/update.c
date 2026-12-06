/* Update check: GitHub answers /releases/latest with a redirect to
 * /releases/tag/<newest tag>, so one request without following redirects gives
 * the newest version: no API, no JSON, no rate limit worries. The installer is
 * then at /releases/download/<tag>/sniplite_win_setup_amd64.exe. */
#include "update.h"
#include "http.h"

/* ---- versions ------------------------------------------------------------------- */

static void version_parse(const WCHAR *s, int v[3])
{
    v[0] = v[1] = v[2] = 0;
    if (*s == L'v' || *s == L'V')
        s++;
    for (int i = 0; i < 3; i++) {
        while (*s >= L'0' && *s <= L'9' && v[i] < 100000)
            v[i] = v[i] * 10 + (*s++ - L'0');
        if (*s != L'.')
            break;
        s++;
    }
}

int version_cmp(const WCHAR *a, const WCHAR *b)
{
    int x[3], y[3];
    version_parse(a, x);
    version_parse(b, y);
    for (int i = 0; i < 3; i++)
        if (x[i] != y[i])
            return x[i] < y[i] ? -1 : 1;
    return 0;
}

static bool tag_char_ok(WCHAR c)
{
    return (c >= L'0' && c <= L'9') || (c >= L'a' && c <= L'z') || (c >= L'A' && c <= L'Z') || c == L'.' ||
           c == L'-' || c == L'_';
}

/* ---- check ------------------------------------------------------------------------- */

void update_check(UpdateResult *r)
{
    memset(r, 0, sizeof *r);
    r->state = UPD_ERROR;
    Http h;
    DWORD status;
    if (http_request(&h, L"GET", UPDATE_HOST, UPDATE_REPO L"/releases/latest", NULL, NULL, 0, false, true, 0,
                     &status, NULL)) {
        if (status >= 300 && status < 400) {
            WCHAR loc[1024];
            DWORD sz = sizeof loc;
            if (http_header(&h, WINHTTP_QUERY_LOCATION, loc, &sz)) {
                const WCHAR *t = wcsstr(loc, L"/releases/tag/");
                if (t) {
                    t += 14;
                    int n = 0;
                    while (n < COUNTOF(r->tag) - 1 && tag_char_ok(t[n]))
                        n++;
                    memcpy(r->tag, t, (size_t)n * sizeof(WCHAR));
                    r->tag[n] = 0;
                    if (n > 0)
                        r->state = version_cmp(r->tag, SNIPLITE_VERSION) > 0 ? UPD_NEWER : UPD_LATEST;
                } else {
                    r->state = UPD_NONE; /* sent to /releases: nothing published yet */
                }
            }
        } else if (status == 404) {
            r->state = UPD_NONE;
        }
    }
    http_close(&h);
}

/* ---- download ----------------------------------------------------------------------- */

bool update_download(const WCHAR *tag, WCHAR *path, int cap, void (*progress)(int, void *), void *ctx)
{
    for (const WCHAR *p = tag; *p; p++)
        if (!tag_char_ok(*p))
            return false;
    if (!*tag)
        return false;
    WCHAR tmp[MAX_PATH], part[MAX_PATH + 8], url[256];
    DWORD n = GetTempPathW(MAX_PATH, tmp);
    if (!n || n + lstrlenW(SETUP_FILE) + 8 >= MAX_PATH || cap < MAX_PATH)
        return false;
    wsprintfW(path, L"%s%s", tmp, SETUP_FILE);
    wsprintfW(part, L"%s.part", path);
    wsprintfW(url, L"%s/releases/download/%s/%s", UPDATE_REPO, tag, SETUP_FILE);

    Http h;
    DWORD status;
    bool ok = false;
    if (http_request(&h, L"GET", UPDATE_HOST, url, NULL, NULL, 0, true, true, 0, &status, NULL) && status == 200) {
        DWORD len = 0, sz = sizeof len;
        if (!http_header(&h, WINHTTP_QUERY_CONTENT_LENGTH | WINHTTP_QUERY_FLAG_NUMBER, &len, &sz))
            len = 0;
        enum { BUF = 64 * 1024 };
        BYTE *buf = mem_alloc(BUF); /* on the heap: a static buffer would sit in the exe's data */
        HANDLE f = buf ? CreateFileW(part, GENERIC_WRITE | DELETE, FILE_SHARE_DELETE, NULL, CREATE_ALWAYS,
                                     FILE_ATTRIBUTE_NORMAL, NULL)
                       : INVALID_HANDLE_VALUE;
        if (f != INVALID_HANDLE_VALUE) {
            /* delete on close, so a cancelled or killed download leaves nothing in %TEMP% */
            FILE_DISPOSITION_INFO del = {TRUE};
            SetFileInformationByHandle(f, FileDispositionInfo, &del, sizeof del);
            DWORD total = 0, got, w;
            BYTE head[2] = {0, 0};
            ok = true;
            for (;;) {
                if (!http_read(&h, buf, BUF, &got)) {
                    ok = false;
                    break;
                }
                if (!got)
                    break;
                if (total < 2)
                    memcpy(head + total, buf, MINI(2 - total, got));
                if (!WriteFile(f, buf, got, &w, NULL) || w != got || total + got > 64u * 1024 * 1024) {
                    ok = false;
                    break;
                }
                total += got;
                if (progress)
                    progress(len ? (int)((unsigned long long)total * 100 / len) : -1, ctx);
            }
            /* a Windows executable of plausible size, complete if the size was announced */
            ok = ok && head[0] == 'M' && head[1] == 'Z' && total >= 32 * 1024 && (!len || total == len);
            if (ok) {
                del.DeleteFile = FALSE; /* keep it */
                ok = SetFileInformationByHandle(f, FileDispositionInfo, &del, sizeof del) != 0;
            }
            CloseHandle(f);
            if (ok)
                ok = MoveFileExW(part, path, MOVEFILE_REPLACE_EXISTING) != 0;
            if (!ok)
                DeleteFileW(part);
        }
        mem_free(buf);
    }
    http_close(&h);
    return ok;
}

/* this program's folder, ending in a backslash; 0 when it cannot be told */
static int own_dir(WCHAR *dir)
{
    DWORD n = GetModuleFileNameW(NULL, dir, MAX_PATH);
    if (n >= MAX_PATH)
        n = 0;
    while (n > 0 && dir[n - 1] != L'\\')
        n--;
    dir[n] = 0;
    return (int)n;
}

bool update_installed_copy(void)
{
    WCHAR com[MAX_PATH + 16];
    if (!own_dir(com))
        return false;
    lstrcatW(com, L"sniplite.com");
    return GetFileAttributesW(com) != INVALID_FILE_ATTRIBUTES;
}

void update_setup_cmd(Str *cmd, const WCHAR *setup)
{
    WCHAR arg[MAX_PATH + 8] = L"/D=";
    int n = own_dir(arg + 3);
    str_add_quoted(cmd, setup);
    str_add(cmd, L" /update");
    if (n > 1) {
        arg[3 + n - 1] = 0; /* without the last backslash */
        str_add(cmd, L" ");
        str_add_quoted(cmd, arg);
    }
}

int update_check_main(void)
{
    UpdateResult r;
    update_check(&r);
    if (r.state != UPD_NEWER)
        return EXIT_NOTHING;
    HWND d = ipc_find();
    if (d) {
        WCHAR *argv[2] = {L"_update", r.tag};
        Str reply = {0};
        ipc_call(d, 2, argv, &reply);
        str_free(&reply);
    }
    return EXIT_OK;
}
