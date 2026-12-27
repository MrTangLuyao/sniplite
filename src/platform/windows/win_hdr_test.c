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
