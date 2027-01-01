/* Native translation settings. Only the address and model are displayed.
 * Bind the protected key to the exact endpoint as well as the Windows user. */
#include "win_platform.h"
#include <wincrypt.h>
#include <string.h>

static bool valid_token(const WCHAR *text, size_t n) {
    for (size_t i = 0; i < n; ++i)
        if (text[i] < 33 || text[i] > 126) return false;
    return n != 0;
}

static bool seal_key(const char *url, const WCHAR *plain, char *hex, DWORD capacity) {
    size_t n = wcslen(plain);
    if (!valid_token(plain, n)) return false;
    DATA_BLOB entropy = {(DWORD)strlen(url), (BYTE *)url};
    DATA_BLOB in = {(DWORD)(n * sizeof(WCHAR)), (BYTE *)plain}, out = {0};
    if (!CryptProtectData(&in, L"sniplite", &entropy, NULL, NULL, CRYPTPROTECT_UI_FORBIDDEN, &out)) return false;
    bool ok = CryptBinaryToStringA(out.pbData, out.cbData, CRYPT_STRING_HEXRAW | CRYPT_STRING_NOCRLF, hex, &capacity);
    LocalFree(out.pbData);
    return ok;
}

bool win_ai_key_open(const char *url, const char *hex, WCHAR *plain, size_t capacity) {
    BYTE blob[576];
    DWORD bytes = sizeof(blob);
    if (!CryptStringToBinaryA(hex, 0, CRYPT_STRING_HEXRAW, blob, &bytes, NULL, NULL)) return false;
    DATA_BLOB entropy = {(DWORD)strlen(url), (BYTE *)url};
    DATA_BLOB in = {bytes, blob}, out = {0};
    if (!CryptUnprotectData(&in, NULL, &entropy, NULL, NULL, CRYPTPROTECT_UI_FORBIDDEN, &out)) return false;
    size_t count = out.cbData / sizeof(WCHAR);
    bool ok = out.cbData % sizeof(WCHAR) == 0 && count < capacity && valid_token((WCHAR *)out.pbData, count);
    if (ok) {
        memcpy(plain, out.pbData, out.cbData);
        plain[count] = 0;
    }
    SecureZeroMemory(out.pbData, out.cbData);
    LocalFree(out.pbData);
    return ok;
}

static bool read_field(HWND parent, int id, char *text, int capacity) {
    WCHAR buffer[256];
    int n = GetWindowTextLengthW(GetDlgItem(parent, id));
    if (n >= (int)ARRAYSIZE(buffer) || GetDlgItemTextW(parent, id, buffer, ARRAYSIZE(buffer)) != (UINT)n) return false;
    while (n && (buffer[n - 1] == ' ' || buffer[n - 1] == '\t')) buffer[--n] = 0;
    const WCHAR *p = buffer;
    while (*p == ' ' || *p == '\t') ++p;
    return WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, p, -1, text, capacity, NULL, NULL) > 0;
}

bool win_ai_save(HWND parent, bool clear) {
    char url[192], model[64], hex[1152];
    if (clear) {
        snip_core_ai_get(SNIP_FIELD_AI_URL, url, sizeof(url));
        snip_core_ai_get(SNIP_FIELD_AI_MODEL, model, sizeof(model));
        return snip_core_ai_save(url, model, "");
    }
    if (!read_field(parent, SNIP_FIELD_AI_URL, url, sizeof(url)) ||
        !read_field(parent, SNIP_FIELD_AI_MODEL, model, sizeof(model))) return false;
    int n = GetWindowTextLengthW(GetDlgItem(parent, SNIP_FIELD_AI_KEY));
    if (!n) return snip_core_ai_save(url, model, NULL);
    WCHAR key[512];
    bool ok = n < (int)ARRAYSIZE(key) && GetDlgItemTextW(parent, SNIP_FIELD_AI_KEY, key, ARRAYSIZE(key)) == (UINT)n &&
              *url && seal_key(url, key, hex, sizeof(hex));
    SecureZeroMemory(key, sizeof(key));
    return ok && snip_core_ai_save(url, model, hex);
}
