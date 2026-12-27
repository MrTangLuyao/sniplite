/* MinGW x64 lowering helpers for the small Windows build. */
#include <math.h>
#include <stdint.h>

/* Expand scRGB binary16 without requiring F16C. Keep the sign bit on
 * zeroes and preserve the payload of non-finite values. */
float __extendhfsf2(_Float16 value)
{
    union { _Float16 value; uint16_t bits; } half = { value };
    uint32_t magnitude = half.bits & 0x7fff;
    union { uint32_t bits; float value; } f;
    if (magnitude < 0x400)
        f.value = magnitude * 0x1p-24f;
    else
        f.bits = (magnitude << 13) + (magnitude >= 0x7c00 ? 0x70000000u : 0x38000000u);
    f.bits |= (uint32_t)(half.bits & 0x8000) << 16;
    return f.value;
}

/* Round to binary16 without making F16C a requirement for HDR pins. */
_Float16 __truncsfhf2(float value)
{
    union { float value; uint32_t bits; } f = { value };
    union { uint16_t bits; _Float16 value; } half;
    uint16_t sign = (f.bits >> 16) & 0x8000;
    f.bits &= 0x7fffffff;
    if (f.bits >= 0x47800000u) {
        half.bits = f.bits > 0x7f800000u ? 0x7e00 : 0x7c00;
    } else if (f.bits < 0x38800000u) {
        /* The float spacing at 0.5 is one half subnormal step. */
        f.value += 0.5f;
        half.bits = (uint16_t)(f.bits - 0x3f000000u);
    } else {
        half.bits = (uint16_t)((f.bits - 0x38000000u + 0xfff + ((f.bits >> 13) & 1)) >> 13);
    }
    half.bits |= sign;
    return half.value;
}

void sincosf(float angle, float *s, float *c)
{
    *s = sinf(angle);
    *c = cosf(angle);
}
