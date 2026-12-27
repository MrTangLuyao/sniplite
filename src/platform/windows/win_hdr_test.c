#undef NDEBUG
#include "win_media.h"
#include "win_record_hdr.h"
#include "win_record_verify.h"
#include <assert.h>
#include <stdio.h>

static void recording_rows(RecHdr *lut)
{
    /* Partial final stripe, padded rows and all four desktop orientations. */
    const int w = 1280, h = 722, n = w * h;
    rec_hdr_start_workers(lut, 640, 360);
    assert(!lut->work);
    rec_hdr_start_workers(lut, w, h);
    if (!lut->work) return;
    const int pitch = (w + 8) * 4, swapped = (h + 8) * 4;
    uint16_t *pixels = mem_alloc(swapped * w * 2), *serial = mem_alloc(n * 3), *parallel = mem_alloc(n * 3);
    assert(pixels && serial && parallel);
    for (int i = 0; i < swapped * w; ++i) pixels[i] = (uint16_t)(0x2000 + i % 0x2800);
    const int step[][2] = {{4, pitch}, {-swapped, 4}, {-4, -pitch}, {swapped, -4}};
    for (size_t i = 0; i < COUNTOF(step); ++i) {
        ptrdiff_t dx = step[i][0], dy = step[i][1];
        const uint16_t *src = pixels - MINI(dx, 0) * (w - 1) - MINI(dy, 0) * (h - 1);
        rec_p010(lut, src, dx, dy, serial, serial + n, w, w, h, 1, false);
        rec_hdr_background(lut, src, dx, dy, parallel);
        assert(!memcmp(serial, parallel, n * 3));
    }
    CloseThreadpoolWork(lut->work);
    lut->work = NULL;
    mem_free(pixels);
    mem_free(serial);
    mem_free(parallel);
}

static void recording(void)
{
    /* One scRGB block at 0, 80, 160 and 320 nits. Check both axes and
     * the neutral chroma pair, including the six padding bits of P010. */
    RecHdr *lut = mem_alloc(sizeof *lut);
    assert(lut);
    rec_hdr_init(lut);
    uint16_t pixels[][4] = {{0}, {0x3c00, 0x3c00, 0x3c00}, {0x4000, 0x4000, 0x4000}, {0x4400, 0x4400, 0x4400}};
    uint16_t out[6], rotated[6];
    rec_p010(lut, pixels[0], 4, 8, out, out + 4, 2, 2, 2, 1, false);
    rec_p010(lut, pixels[2], -8, 4, rotated, rotated + 4, 2, 2, 2, 1, false);
    assert(out[0] == (64 << 6) && out[4] == (512 << 6) && out[5] == out[4]);
    assert(out[1] < out[2] && out[2] < out[3] && out[3] < (940 << 6));
    assert(rotated[0] == out[2] && rotated[1] == out[0] && rotated[2] == out[3] && rotated[3] == out[1]);
    for (int i = 0; i < 6; ++i) assert(!(out[i] & 63));
    recording_rows(lut);
    mem_free(lut);

    /* A synthetic Main10 SPS. An outer PQ tag must not override HLG. */
    BYTE sps[] = {0x42, 1, 1, 2, 0, 0, 3, 0, 0, 3, 0, 0, 3, 0, 0, 3, 0, 0, 3, 0,
                  0xa0, 2, 0x80, 0x80, 0x2d, 0x1f, 0xb6, 0x5f, 0xfc, 0x22, 0x6a, 0x12, 0x20, 0x13, 0};
    bool pq = false;
    assert(rec_sps_colour(sps, sizeof sps, &pq) && pq);
    assert(!rec_sps_colour(sps, sizeof sps - 3, &pq));
    sps[32] = 0x24;
    assert(!rec_sps_colour(sps, sizeof sps, &pq));
}

int main(void)
{
    recording();
    HdrTransfer *lut = NULL;
    /* A 160-nit white with FP16 rounding noise, a gray and negative zero.
     * The alpha channel and the row padding deliberately contain highlights. */
    uint16_t pixels[2][4][4] = {
        {{0x4001,0x4001,0x4001,0x4c00}, {0x3800,0x3800,0x3800,0x3c00},
         {0x8000,0x0001,0x0000,0x3c00}, {0x5000}},
        {{0x4000,0,0,0x3c00}, {0,0x4000,0,0x3c00}, {0,0,0x4000,0x3c00}, {0xc000}}
    };
    uint16_t *src = pixels[0][0];
    uint32_t dst[6] = {0};
    assert(shot_scrgb_to_bgra(&lut, dst, 3, src, 32, 3, 2, 2000));
    assert(dst[0] == 0xffffffff && dst[1] == 0xff898989 && dst[2] == 0xff000000);
    assert(dst[3] == 0xffff0000 && dst[4] == 0xff00ff00 && dst[5] == 0xff0000ff);
    assert(shot_scrgb_to_bgra(&lut, dst, 3, src, 32, 3, 2, 1000));
    assert(dst[1] == 0xffbcbcbc);
    assert(!shot_scrgb_to_bgra(&lut, dst, 3, src, 23, 3, 2, 2000));
    assert(!shot_scrgb_to_bgra(&lut, dst, 2, src, 32, 3, 2, 2000));
    assert(!shot_scrgb_to_bgra(&lut, dst, 3, src, 32, 3, 2, 0));
    mem_free(lut);

    uint16_t *copy = shot_copy_hdr(src, 32, 3, 2);
    assert(copy && !memcmp(copy, pixels[0], 24) && !memcmp(copy + 12, pixels[1], 24));
    memset(copy, 0, 48);
    assert(shot_hdr_blank(copy, 24, 3, 2));
    copy[3] = 0x3c00;
    assert(!shot_hdr_blank(copy, 24, 3, 2));
    free(copy);
    puts("Windows HDR transfer tests passed");
    return 0;
}
