/*
 * win_ai.c
 *
 * Native settings dialog for the translation service (OpenAI-compatible
 * endpoint, model and DPAPI-sealed API key). The key is sealed with the same
 * entropy the 1.x build used, so an existing sniplite.ini keeps working.
 */
#include "win_platform.h"
#include "win_labels.h"
#include <wincrypt.h>
#include <string.h>

static const char kEntropy[] = "sniplite.translate";

static void to_hex(char *out, const BYTE *bytes, int n) {
    static const char digits[] = "0123456789abcdef";
    for (int i = 0; i < n; i++) {
        out[i * 2] = digits[bytes[i] >> 4];
        out[i * 2 + 1] = digits[bytes[i] & 15];
    }
    out[n * 2] = 0;
}

/* Seal a plain key (UTF-16 as typed) into the hex form stored in ai_key. */
bool win_ai_key_seal(const WCHAR *plain, char *hex, size_t capacity) {
    if (!hex || capacity < 2) return false;
    hex[0] = 0;
    if (!plain || !*plain) return true;
    DATA_BLOB in = {(DWORD)(wcslen(plain) * sizeof(WCHAR)), (BYTE *)(void *)plain}, out = {0};
    DATA_BLOB ent = {sizeof(kEntropy) - 1, (BYTE *)(void *)kEntropy};
    if (!CryptProtectData(&in, L"sniplite", &ent, NULL, NULL, CRYPTPROTECT_UI_FORBIDDEN, &out)) return false;
    bool ok = (size_t)out.cbData * 2 + 1 <= capacity;
    if (ok) to_hex(hex, out.pbData, (int)out.cbData);
    LocalFree(out.pbData);
    return ok;
}

static void set_label(HWND parent, HWND control, unsigned which) {
    (void)parent;
    win_label_t wide;
    if (win_wide(snip_core_ai_label(which), wide, ARRAYSIZE(wide))) SetWindowTextW(control, wide);
}

static void apply_utf8(HWND control, uint32_t field, bool seal, bool *ok) {
    int len = GetWindowTextLengthW(control);
    if (len <= 0) return;
    WCHAR *wide = (WCHAR *)malloc(((size_t)len + 1) * sizeof(WCHAR));
    char utf8[2048];
    if (!wide) {
        *ok = false;
        return;
    }
    GetWindowTextW(control, wide, len + 1);
    if (seal) {
        char hex[1400];
        bool sealed = win_ai_key_seal(wide, hex, sizeof(hex));
        SecureZeroMemory(wide, ((size_t)len + 1) * sizeof(WCHAR));
        if (!sealed) {
            free(wide);
            *ok = false;
            return;
        }
        if (!snip_core_ai_set(field, hex)) *ok = false;
    } else {
        if (WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, wide, -1, utf8, sizeof(utf8), NULL, NULL))
            *ok = snip_core_ai_set(field, utf8);
        else
            *ok = false;
    }
    free(wide);
}

static const wchar_t *kAiClass = L"sniplite.ai.dialog";

typedef struct {
    HWND url, model, key;
    bool done;
} ai_dialog_t;

static ai_dialog_t g_ai;

static void ai_save(HWND hwnd) {
    bool ok = true;
    apply_utf8(g_ai.url, SNIP_FIELD_AI_URL, false, &ok);
    apply_utf8(g_ai.model, SNIP_FIELD_AI_MODEL, false, &ok);
    apply_utf8(g_ai.key, SNIP_FIELD_AI_KEY, true, &ok);
    if (!ok) {
        win_label_t text;
        MessageBoxW(hwnd, win_label(text, WL_SAVE_FAILED), L"sniplite", MB_OK | MB_ICONWARNING);
        return;
    }
    g_ai.done = true;
    DestroyWindow(hwnd);
}

static LRESULT CALLBACK ai_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    switch (msg) {
        case WM_COMMAND:
            switch (LOWORD(wp)) {
                case 201: ai_save(hwnd); return 0;
                case 202:
                    snip_core_ai_set(SNIP_FIELD_AI_KEY, "");
                    SetWindowTextW(g_ai.key, L"");
                    return 0;
                case 203: DestroyWindow(hwnd); return 0;
            }
            break;
        case WM_CLOSE:
            DestroyWindow(hwnd);
            return 0;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

static HWND child(HWND parent, const wchar_t *cls, const wchar_t *text, DWORD style, int x, int y, int w, int h, int id) {
    return CreateWindowExW(0, cls, text, WS_CHILD | WS_VISIBLE | style, x, y, w, h, parent, (HMENU)(INT_PTR)id, GetModuleHandleW(NULL), NULL);
}

static void set_text_utf8(HWND control, uint32_t field) {
    char buf[2048];
    snip_core_ai_get(field, buf, sizeof(buf));
    win_label_t wide;
    if (win_wide(buf, wide, ARRAYSIZE(wide))) SetWindowTextW(control, wide);
}

void win_ai_dialog(HWND owner) {
    static bool registered;
    HINSTANCE inst = GetModuleHandleW(NULL);
    if (!registered) {
        WNDCLASSEXW wc = {.cbSize = sizeof(wc), .lpfnWndProc = ai_proc, .hInstance = inst, .lpszClassName = kAiClass,
                          .hCursor = LoadCursorW(NULL, IDC_ARROW), .hbrBackground = (HBRUSH)(COLOR_BTNFACE + 1)};
        if (!RegisterClassExW(&wc) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) return;
        registered = true;
    }
    RECT work = {0, 0, 480, 320};
    UINT dpi = 96;
    if (owner) {
        HDC dc = GetDC(owner);
        if (dc) {
            dpi = (UINT)GetDeviceCaps(dc, LOGPIXELSX);
            ReleaseDC(owner, dc);
        }
    }
    int s = MulDiv(1, (int)dpi, 96);
    int W = 460 * s, H = 300 * s;
    if (owner) {
        RECT r;
        GetWindowRect(owner, &r);
        work.left = (r.left + r.right - W) / 2;
        work.top = (r.top + r.bottom - H) / 2;
    } else {
        work.left = (GetSystemMetrics(SM_CXSCREEN) - W) / 2;
        work.top = (GetSystemMetrics(SM_CYSCREEN) - H) / 2;
    }
    win_label_t title;
    if (!win_wide(snip_core_ai_label(0), title, ARRAYSIZE(title))) title[0] = 0;
    HWND hwnd = CreateWindowExW(WS_EX_DLGMODALFRAME | WS_EX_CONTROLPARENT, kAiClass, title,
                                WS_POPUP | WS_CAPTION | WS_SYSMENU | WS_VISIBLE, work.left, work.top, W, H,
                                owner, NULL, inst, NULL);
    if (!hwnd) return;
    HFONT font = (HFONT)GetStockObject(DEFAULT_GUI_FONT);
    int pad = 14 * s, lh = 20 * s, eh = 24 * s, gap = 8 * s, ew = W - 2 * pad;
    int y = 12 * s;
    HWND l1 = child(hwnd, L"STATIC", L"", 0, pad, y, ew, lh, 111);
    y += lh;
    g_ai.url = child(hwnd, L"EDIT", L"", WS_BORDER | ES_AUTOHSCROLL, pad, y, ew, eh, 101);
    y += eh + gap + 4 * s;
    HWND l2 = child(hwnd, L"STATIC", L"", 0, pad, y, ew, lh, 112);
    y += lh;
    g_ai.model = child(hwnd, L"EDIT", L"", WS_BORDER | ES_AUTOHSCROLL, pad, y, ew, eh, 102);
    y += eh + gap + 4 * s;
    HWND l3 = child(hwnd, L"STATIC", L"", 0, pad, y, ew, lh, 113);
    y += lh;
    g_ai.key = child(hwnd, L"EDIT", L"", WS_BORDER | ES_AUTOHSCROLL | ES_PASSWORD, pad, y, ew, eh, 103);
    y += eh + 4 * s;
    HWND l4 = child(hwnd, L"STATIC", L"", 0, pad, y, ew, lh, 114);
    y += lh + 4 * s;
    HWND note = child(hwnd, L"STATIC", L"", 0, pad, y, ew, lh * 2, 115);
    int by = H - 40 * s;
    HWND save = child(hwnd, L"BUTTON", L"", BS_DEFPUSHBUTTON, pad, by, 92 * s, 26 * s, 201);
    HWND clear = child(hwnd, L"BUTTON", L"", BS_PUSHBUTTON, pad + 100 * s, by, 104 * s, 26 * s, 202);
    HWND cancel = child(hwnd, L"BUTTON", L"", BS_PUSHBUTTON, W - pad - 92 * s, by, 92 * s, 26 * s, 203);
    HWND controls[] = {l1, g_ai.url, l2, g_ai.model, l3, g_ai.key, l4, note, save, clear, cancel};
    for (size_t i = 0; i < ARRAYSIZE(controls); i++) SendMessageW(controls[i], WM_SETFONT, (WPARAM)font, TRUE);
    set_label(hwnd, l1, 1);
    set_label(hwnd, l2, 2);
    set_label(hwnd, l3, 3);
    set_label(hwnd, l4, 8);
    set_label(hwnd, note, 4);
    set_label(hwnd, save, 5);
    set_label(hwnd, clear, 7);
    set_label(hwnd, cancel, 6);
    set_text_utf8(g_ai.url, SNIP_FIELD_AI_URL);
    set_text_utf8(g_ai.model, SNIP_FIELD_AI_MODEL);
    SendMessageW(g_ai.url, EM_SETLIMITTEXT, 191, 0);
    SendMessageW(g_ai.model, EM_SETLIMITTEXT, 63, 0);
    SendMessageW(g_ai.key, EM_SETLIMITTEXT, 1023, 0);
    if (owner) EnableWindow(owner, FALSE);
    g_ai.done = false;
    SetFocus(g_ai.url);
    MSG msg;
    while (IsWindow(hwnd) && GetMessageW(&msg, NULL, 0, 0) > 0) {
        if (IsDialogMessageW(hwnd, &msg)) continue;
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }
    if (owner) {
        EnableWindow(owner, TRUE);
        SetForegroundWindow(owner);
    }
}
