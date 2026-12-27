/* DXGI scRGB to limited-range P010. One table per HDR session, no transfer
 * functions or half conversions in the frame loop. Match graphics/hdr.zig. */
#define REC_TILE 128
typedef struct {
    float linear[65536], srgb[256], pq[41 * 512 + 1];
    uint32_t black[REC_TILE * REC_TILE], white[REC_TILE * REC_TILE];
    PTP_WORK work;
    DWORD workers;
    volatile LONG next_row;
    int width, height;
    const uint16_t *src;
    uint16_t *dst;
    ptrdiff_t dx, dy;
} RecHdr;

static void rec_hdr_init(RecHdr *t)
{
    for (unsigned i = 0; i < 65536; ++i) {
        union { uint16_t bits; _Float16 f; } v = {(uint16_t)i};
        t->linear[i] = (i & 0x7fff) < 0x7c00 ? (float)v.f : 0;
    }
    for (unsigned i = 0; i < 256; ++i) {
        double x = i / 255.0;
        t->srgb[i] = (float)(x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4));
    }
    /* scRGB 1.0 = 80 nits. The top nine mantissa bits keep PQ quantization
     * error below a tenth of a 10-bit code, even near black. */
    for (unsigned i = 0; i <= 41 * 512; ++i) {
        union { uint32_t bits; float f; } x = {((127 - 34) * 512 + i) << 14};
        double l = pow(x.f / 125.0, 2610.0 / 16384.0);
        t->pq[i] = (float)pow((3424 + 2413 * 32 * l) / (4096 + 2392 * 32 * l), 2523.0 / 32.0);
    }
}

static inline float rec_pq(const RecHdr *t, float value)
{
    if (!(value >= 0x1p-34f)) return 0;
    if (value >= 125.f) return 1;
    union { float f; uint32_t bits; } v = {value};
    return t->pq[((v.bits + 8192) >> 14) - (127 - 34) * 512];
}

/* Drawing a Windows cursor against black and white separates coverage from
 * colour, including legacy XOR cursors, without flattening the desktop. */
static inline float rec_overlay(const RecHdr *t, float bg, unsigned lo, unsigned hi, float white)
{
    lo &= 255;
    hi &= 255;
    if (hi < lo) return white > bg ? white - bg : 0;
    unsigned a = 255 - hi + lo;
    if (!a) return bg;
    return bg + (t->srgb[(255 * lo + a / 2) / a] * white - bg) * (a / 255.f);
}

static inline float rec_luma(const RecHdr *t, const uint16_t *src, int overlay, float white,
                             float *cb, float *cr)
{
    float r = t->linear[src[0]], g = t->linear[src[1]], b = t->linear[src[2]];
    if (overlay >= 0) {
        uint32_t lo = t->black[overlay], hi = t->white[overlay];
        r = rec_overlay(t, r, lo >> 16, hi >> 16, white);
        g = rec_overlay(t, g, lo >> 8, hi >> 8, white);
        b = rec_overlay(t, b, lo, hi, white);
    }
    /* Keep negative scRGB components through the BT.2020 conversion. */
    float rp = rec_pq(t, .6274039f*r + .3292830f*g + .0433131f*b);
    float gp = rec_pq(t, .0690973f*r + .9195404f*g + .0113623f*b);
    float bp = rec_pq(t, .0163914f*r + .0880133f*g + .8955953f*b);
    float y = .2627f*rp + .6780f*gp + .0593f*bp;
    *cb += bp - y;
    *cr += rp - y;
    return 64.5f + 876.f*y;
}

static void rec_p010(const RecHdr *t, const uint16_t *src, ptrdiff_t dx, ptrdiff_t dy,
                     uint16_t *luma, uint16_t *uv, int stride, int w, int h, float white, bool draw)
{
    for (int y = 0; y < h; y += 2) {
        for (int x = 0; x < w; x += 2) {
            float cb = 0, cr = 0;
            for (int i = 0; i < 4; ++i) {
                int col = x + (i & 1), row = y + (i >> 1);
                float v = rec_luma(t, src + col * dx + row * dy, draw ? row * w + col : -1, white, &cb, &cr);
                luma[row * stride + col] = (uint16_t)v << 6;
            }
            /* Average chroma over the four PQ pixels before quantization. */
            int at = (y / 2) * stride + x;
            uv[at] = (uint16_t)(512.5f + cb * (224.f / 1.8814f)) << 6;
            uv[at+1] = (uint16_t)(512.5f + cr * (224.f / 1.4746f)) << 6;
        }
    }
}

/* Even row boundaries keep both the luma and the shared chroma rows disjoint. */
static void CALLBACK rec_hdr_rows(PTP_CALLBACK_INSTANCE instance, void *context, PTP_WORK work)
{
    (void)instance;
    (void)work;
    RecHdr *t = context;
    int y, w = t->width;
    while ((y = InterlockedExchangeAdd(&t->next_row, 32)) < t->height) {
        rec_p010(t, t->src + y * t->dy, t->dx, t->dy, t->dst + (size_t)y * w,
                 t->dst + (size_t)(t->height + y / 2) * w, w, w, MINI(32, t->height - y), 1, false);
    }
}

static void rec_hdr_start_workers(RecHdr *t, int w, int h)
{
    if ((size_t)w * h < 1280 * 720 || h < 128) return;
    SYSTEM_INFO cpu;
    GetSystemInfo(&cpu);
    if (cpu.dwNumberOfProcessors < 2) return;
    t->width = w;
    t->height = h;
    t->workers = MINI(4, cpu.dwNumberOfProcessors) - 1;
    t->work = CreateThreadpoolWork(rec_hdr_rows, t, NULL);
}

static void rec_hdr_background(RecHdr *t, const uint16_t *src, ptrdiff_t dx, ptrdiff_t dy, uint16_t *dst)
{
    t->src = src;
    t->dx = dx;
    t->dy = dy;
    t->dst = dst;
    t->next_row = 0;
    for (DWORD i = 0; i < t->workers; ++i) SubmitThreadpoolWork(t->work);
    rec_hdr_rows(NULL, t, NULL);
    /* Finish before drawing the cursor, unmapping DXGI or handing the buffer to MF. */
    WaitForThreadpoolWorkCallbacks(t->work, FALSE);
}
