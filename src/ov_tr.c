/* The translation over the picture.
 *
 * The helper reads the text of the picture and has it translated; the answer comes back
 * with the place every line was read from. Here the lines are drawn over the picture:
 * the old text is covered with the background around it, and the translation is written
 * in its place, in the size of the old text.
 *
 * What is drawn here is the capture's canvas (ov_base.S): the screenshot with the
 * annotations in it. What is in the canvas is what the user sees, and what the capture
 * keeps. The canvas is rebuilt when the selection or an annotation changes: the
 * translation goes with it.
 *
 * The places come in the picture's own pixels (the selection's); the canvas holds the
 * screen's, so the selection's corner is added to them. */
#include "common.h"
#include "lang.h"
#include "ov_layout.inc"

extern uint8_t O[];                     /* the capture's state (ov_layout.inc) */
extern void canvas_cover_sel(int how);  /* ov_base.S: the canvas covers the selection */
extern void refresh(void);              /* ov_paint.S: paint what changed */

/* the pixel of the canvas at a point of the screen */
static uint32_t tr_px(const Img *c, const RECT *cr, int x, int y)
{
    if (x < cr->left || y < cr->top || x >= cr->right || y >= cr->bottom)
        return 0;
    return c->px[(size_t)(y - cr->top) * (size_t)c->w + (size_t)(x - cr->left)];
}

/* The background behind a line: the pixels just around it. Their median is the color
 * the text had, and the color the translation is written on. A ring of samples is taken
 * rather than four points: a few of them may land on a letter, and the paper is what
 * most of them show. */
static uint32_t tr_background(const Img *c, const RECT *cr, const RECT *r)
{
    enum { NS = 16 };
    int acc[3][NS];
    int n = 0;
    int w = r->right - r->left, h = r->bottom - r->top;
    for (int i = 0; i < 4; i++) {
        int t = w * (i * 2 + 1) / 8;
        int v = h * (i * 2 + 1) / 8;
        POINT at[4] = {{r->left + t, r->top - 3}, {r->left + t, r->bottom + 3},
                       {r->left - 3, r->top + v}, {r->right + 3, r->top + v}};
        for (int k = 0; k < 4; k++) {
            if (at[k].x < cr->left || at[k].y < cr->top || at[k].x >= cr->right || at[k].y >= cr->bottom)
                continue;
            if (n >= NS)
                break;
            uint32_t p = tr_px(c, cr, at[k].x, at[k].y);
            acc[0][n] = (int)(p >> 16 & 255);
            acc[1][n] = (int)(p >> 8 & 255);
            acc[2][n] = (int)(p & 255);
            n++;
        }
    }
    if (!n)
        return 0xFFFFFF;
    int out[3];
    for (int k = 0; k < 3; k++) {
        for (int i = 1; i < n; i++) { /* a small sort: the median of what was seen */
            int v = acc[k][i], j = i - 1;
            while (j >= 0 && acc[k][j] > v) {
                acc[k][j + 1] = acc[k][j];
                j--;
            }
            acc[k][j + 1] = v;
        }
        out[k] = n % 2 ? acc[k][n / 2] : (acc[k][n / 2 - 1] + acc[k][n / 2]) / 2;
    }
    return (uint32_t)(out[0] << 16 | out[1] << 8 | out[2]);
}

static HFONT tr_font(int size)
{
    return CreateFontW(-size, 0, 0, 0, FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
                       CLEARTYPE_QUALITY, DEFAULT_PITCH, T(FONT));
}

/* One line: the old text is covered with the background around it, and the translation
 * is written in its place. */
static void tr_line(Img *c, const RECT *cr, const RECT *r, const WCHAR *text, int len)
{
    RECT box = *r;
    if (box.left < cr->left)
        box.left = cr->left;
    if (box.top < cr->top)
        box.top = cr->top;
    if (box.right > cr->right)
        box.right = cr->right;
    if (box.bottom > cr->bottom)
        box.bottom = cr->bottom;
    if (box.right <= box.left || box.bottom <= box.top)
        return;

    uint32_t bg = tr_background(c, cr, r);
    HBRUSH br = CreateSolidBrush(RGB((int)(bg >> 16 & 255), (int)(bg >> 8 & 255), (int)(bg & 255)));
    if (!br)
        return;
    FillRect(c->dc, &box, br);
    DeleteObject(br);

    /* the text, in the size of the old one: the box of a line of text is taller than
     * its letters */
    int size = (box.bottom - box.top) * 3 / 4;
    if (size < 8)
        size = 8;
    if (size > 400)
        size = 400;
    HFONT font = tr_font(size);
    if (!font)
        return;
    HGDIOBJ old = SelectObject(c->dc, font);
    SIZE sz = {0, 0};
    GetTextExtentPoint32W(c->dc, text, len, &sz);
    int room = box.right - box.left;
    if (sz.cx > room && sz.cx > 0) {
        /* too wide: smaller, but never so small that it cannot be read */
        int want = size * room / sz.cx;
        if (want > size)
            want = size;
        if (want < size / 2)
            want = size / 2;
        if (want < 8)
            want = 8;
        if (want != size) {
            SelectObject(c->dc, old);
            DeleteObject(font);
            font = tr_font(want);
            if (!font)
                return;
            old = SelectObject(c->dc, font);
        }
    }
    SetBkMode(c->dc, TRANSPARENT);
    int luma = (int)((bg >> 16 & 255) * 299 + (bg >> 8 & 255) * 587 + (bg & 255) * 114) / 1000;
    SetTextColor(c->dc, luma < 128 ? RGB(255, 255, 255) : RGB(24, 24, 24));
    RECT t = box;
    DrawTextW(c->dc, text, len, &t, DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX | DT_END_ELLIPSIS);
    SelectObject(c->dc, old);
    DeleteObject(font);
}

/* The answer of the helper: the lines of the picture, with their translations. The
 * places are in the picture's own pixels, the canvas holds the screen's. */
void ov_tr_draw(const WCHAR *payload)
{
    if (!payload || !*payload)
        return;

    /* the canvas must hold the lines: it covers the selection */
    canvas_cover_sel(1);
    Img *c = (Img *)(O + OV_CANVAS);
    if (!c->dc || !c->px)
        return;

    RECT sel = *(RECT *)(O + OV_SEL);
    RECT cr = *(RECT *)(O + OV_CRECT);
    SetViewportOrgEx(c->dc, -cr.left, -cr.top, NULL);

    int n = 0;
    for (const WCHAR *p = payload; *p;) {
        const WCHAR *eol = p;
        while (*eol && *eol != L'\x1E')
            eol++;
        int v[4] = {0, 0, 0, 0};
        const WCHAR *q = p;
        for (int i = 0; i < 4 && q < eol; i++) {
            int num = 0;
            while (q < eol && *q >= L'0' && *q <= L'9') {
                num = num * 10 + (*q - L'0');
                q++;
            }
            v[i] = num;
            if (q < eol && *q == L',')
                q++;
        }
        const WCHAR *text = q;
        if (q < eol && *q == L'|')
            text = q + 1;
        int len = (int)(eol - text);
        RECT r = {sel.left + v[0], sel.top + v[1], sel.left + v[2], sel.top + v[3]};
        if (len > 0 && r.right > r.left && r.bottom > r.top)
            tr_line(c, &cr, &r, text, len);
        n++;
        p = *eol ? eol + 1 : eol;
    }
    if (!n)
        return;

    /* the canvas changed: it is painted again */
    (*(int32_t *)(O + OV_CANVAS_VER))++;
    refresh();
    InvalidateRect(*(HWND *)(O + OV_HWND), &cr, FALSE);
}
