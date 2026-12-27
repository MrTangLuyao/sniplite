/* From src/platform/windows:
 * zig cc -Oz -I../../../include win_hdr.c win_hdr_test.c -luser32 -lgdi32 -o win_hdr_test.exe */
#undef NDEBUG
#include "win_media.h"
#include <assert.h>
#include <stdio.h>

int main(void)
{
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
    assert(!shot_has_hdr(src, 32, 3, 2, 2000));
    assert(!shot_tonemap_crop(dst, src, 32, 3, 2, 2000) && dst[0] == 0);
    assert(shot_scrgb_to_bgra(&lut, dst, 3, src, 32, 3, 2, 2000));
    assert(dst[0] == 0xffffffff && dst[1] == 0xff898989 && dst[2] == 0xff000000);
    assert(dst[3] == 0xffff0000 && dst[4] == 0xff00ff00 && dst[5] == 0xff0000ff);
    assert(shot_has_hdr(src, 32, 3, 2, 1000));
    assert(shot_scrgb_to_bgra(&lut, dst, 3, src, 32, 3, 2, 1000));
    assert(dst[1] == 0xffbcbcbc);
    free(lut);

    /* No row, pixel or unaligned read outside the supplied rectangle. */
    assert(!shot_has_hdr(src, 23, 3, 2, 2000));
    assert(!shot_tonemap_crop(dst, src, 22, 3, 2, 2000));
    assert(!shot_tonemap_crop(dst, src, 32, 3, 2, 0));
    pixels[1][2][0] = 0xb400;
    assert(shot_has_hdr(src, 32, 3, 2, 2000));
    assert(!shot_has_hdr(src, 32, 2, 2, 2000));
    assert(shot_tonemap_crop(dst, src, 32, 3, 2, 2000));
    assert((dst[5] >> 16) == 0xff00 && (dst[5] & 255) > ((dst[5] >> 8) & 255));

    /* Distinct 80, 160, 320, 640 and 1280 nit grays, plus one color
     * whose channel ratios must survive highlight compression. */
    const uint16_t ramp[][4] = {
        {0x3c00,0x3c00,0x3c00,0}, {0x4000,0x4000,0x4000,0}, {0x4400,0x4400,0x4400,0},
        {0x4800,0x4800,0x4800,0}, {0x4c00,0x4c00,0x4c00,0}, {0x4c00,0x4800,0x4400,0},
    };
    assert(shot_tonemap_crop(dst, ramp[0], sizeof ramp, 6, 1, 2000));
    assert(dst[0] == 0xffbcbcbc && dst[4] == 0xffffffff && dst[5] == 0xffffbc89);
    for (int i = 1; i < 5; i++) {
        assert(dst[i] > dst[i - 1]);
        assert(dst[i] == 0xff000000u + (dst[i] & 255) * 0x010101u);
    }

    /* Exercise parallel conversion and an incomplete final 16-row batch. */
    enum { width = 1026, height = 513 };
    uint16_t *large = malloc(width * height * 8);
    uint32_t *output = calloc(width * height, 4);
    assert(large && output);
    for (int i = 0; i < width * height; i += 6)
        memcpy(large + i * 4, ramp, sizeof ramp);
    assert(shot_tonemap_crop(output, large, width * 8, width, height, 2000));
    for (int i = 0; i < width * height; ++i) assert(output[i] == dst[i % 6]);
    free(output);
    free(large);

    /* Every binary16 code, including NaNs, infinities and subnormals. */
    uint16_t row[256][4];
    uint32_t mapped[256];
    for (int i = 0; i < 65536; i += 256) {
        for (int j = 0; j < 256; ++j) {
            row[j][0] = i + j;
            row[j][1] = 0x3c00;
            row[j][2] = 0x4900;
            row[j][3] = 0xffff;
        }
        assert(shot_tonemap_crop(mapped, row[0], sizeof row, 256, 1, 2538));
        for (int j = 0; j < 256; ++j) assert(mapped[j] >> 24 == 255);
    }
    puts("Windows HDR transfer tests passed");
    return 0;
}
