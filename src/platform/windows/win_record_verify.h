/* MF can omit colour attributes from the native media type, or silently
 * produce 8-bit HEVC. Check the finalized track, including its actual SPS.
 * The ISO colour codes in these boxes differ from MF's enum values. */
typedef struct {
    const BYTE *data;
    unsigned pos, end;
    bool bad;
} RecBits;

static unsigned rec_bits(RecBits *b, unsigned n)
{
    if (n > b->end - b->pos) {
        b->bad = true;
        return 0;
    }
    unsigned v = 0;
    while (n--) {
        unsigned i = b->pos++;
        v = (v << 1) | ((b->data[i >> 3] >> (7 - (i & 7))) & 1);
    }
    return v;
}

static unsigned rec_ue(RecBits *b)
{
    unsigned zeros = 0;
    while (!rec_bits(b, 1)) {
        if (b->bad || ++zeros > 30) {
            b->bad = true;
            return 0;
        }
    }
    return (1u << zeros) - 1 + rec_bits(b, zeros);
}

/* Skip scaling lists and reference pictures to reach the VUI in a Main10
 * sequence parameter set. Counts are bounded by the HEVC syntax. */
static bool rec_sps_colour(const BYTE *nal, unsigned len, bool *pq)
{
    BYTE data[4096];
    if (len < 4 || len - 2 > sizeof data || (nal[0] >> 1) != 33) return false;
    unsigned count = 0;
    for (unsigned i = 2; i < len; ++i) {
        if (i >= 4 && nal[i] == 3 && !nal[i-1] && !nal[i-2]) continue;
        data[count++] = nal[i];
    }
    RecBits s = {data, 0, count * 8, false};
    rec_bits(&s, 4);
    unsigned layers = rec_bits(&s, 3);
    rec_bits(&s, 4); /* nesting, profile space and tier */
    if (layers > 6 || rec_bits(&s, 5) != 2) return false;
    rec_bits(&s, 88);
    if (layers) {
        unsigned flags = rec_bits(&s, 16);
        for (unsigned i = 0; i < layers; ++i, flags <<= 2) {
            if (flags & 0x8000) rec_bits(&s, 88);
            if (flags & 0x4000) rec_bits(&s, 8);
        }
    }
    rec_ue(&s);
    if (rec_ue(&s) != 1 || !rec_ue(&s) || !rec_ue(&s)) return false; /* 4:2:0, width, height */
    if (rec_bits(&s, 1)) for (int i = 0; i < 4; ++i) rec_ue(&s);
    if (rec_ue(&s) != 2 || rec_ue(&s) != 2) return false; /* luma and chroma bit_depth_minus8 */
    unsigned poc = rec_ue(&s);
    if (poc > 12) return false;
    unsigned sets = rec_bits(&s, 1) ? layers + 1 : 1;
    for (unsigned i = 0; i < 3 * sets + 6; ++i) rec_ue(&s);
    if (rec_bits(&s, 1) && rec_bits(&s, 1)) {
        for (unsigned size = 0; size < 4; ++size) {
            for (unsigned m = 0; m < 6; m += size == 3 ? 3 : 1) {
                if (!rec_bits(&s, 1)) rec_ue(&s);
                else {
                    if (size > 1) rec_ue(&s);
                    for (int j = 0; j < (size ? 64 : 16); ++j) rec_ue(&s);
                }
            }
        }
    }
    rec_bits(&s, 2);
    if (rec_bits(&s, 1)) {
        rec_bits(&s, 8);
        rec_ue(&s);
        rec_ue(&s);
        rec_bits(&s, 1);
    }
    unsigned refs = rec_ue(&s), deltas = 0;
    if (refs > 64) return false;
    for (unsigned i = 0; i < refs; ++i) {
        if (i && rec_bits(&s, 1)) {
            rec_bits(&s, 1);
            rec_ue(&s);
            unsigned used = 0;
            for (unsigned j = 0; j <= deltas; ++j)
                if (rec_bits(&s, 1) || rec_bits(&s, 1)) ++used;
            deltas = used;
        } else {
            unsigned neg = rec_ue(&s), pos = rec_ue(&s);
            if (neg > 16 || pos > 16 || neg + pos > 16) return false;
            deltas = neg + pos;
            for (unsigned j = 0; j < deltas; ++j) {
                rec_ue(&s);
                rec_bits(&s, 1);
            }
        }
    }
    if (rec_bits(&s, 1)) {
        unsigned n = rec_ue(&s);
        if (n > 32) return false;
        rec_bits(&s, n * (poc + 5));
    }
    rec_bits(&s, 2);
    if (!rec_bits(&s, 1)) return !s.bad; /* no VUI, require container colour */
    if (rec_bits(&s, 1) && rec_bits(&s, 8) == 255) rec_bits(&s, 32);
    if (rec_bits(&s, 1)) rec_bits(&s, 1);
    if (!rec_bits(&s, 1)) return !s.bad;
    rec_bits(&s, 3);
    if (rec_bits(&s, 1)) return false; /* full range */
    if (rec_bits(&s, 1)) {
        unsigned colour = rec_bits(&s, 24);
        if (colour == 0x091009) *pq = true; /* BT.2020, ST 2084, BT.2020 NCL */
        else if (colour != 0x020202) return false;
    }
    return !s.bad;
}

static bool rec_hvcc(const BYTE *p, unsigned bytes, bool *pq)
{
    if (bytes < 23 || p[0] != 1 || (p[1] & 31) != 2 || (p[16] & 3) != 1 ||
        (p[17] & 7) != 2 || (p[18] & 7) != 2) return false;
    bool sps = false;
    unsigned at = 23;
    for (unsigned i = 0; i < p[22]; ++i) {
        if (bytes - at < 3) return false;
        unsigned type = p[at] & 63, n = p[at+1] * 256u + p[at+2];
        at += 3;
        for (unsigned j = 0; j < n; ++j) {
            if (bytes - at < 2) return false;
            unsigned len = p[at] * 256u + p[at+1];
            at += 2;
            if (len < 2 || len > bytes - at) return false;
            if (type == 33) {
                if (!rec_sps_colour(p + at, len, pq)) return false;
                sps = true;
            }
            at += len;
        }
    }
    return sps && at == bytes;
}

static DWORD rec_be32(const BYTE *p)
{
    DWORD v;
    memcpy(&v, p, 4);
    return __builtin_bswap32(v);
}

static bool rec_hdr_stsd(const BYTE *p, DWORD bytes)
{
    if (bytes < 94 || rec_be32(p + 4) != 1 || rec_be32(p + 8) != bytes - 8 ||
        (memcmp(p + 12, "hvc1", 4) && memcmp(p + 12, "hev1", 4))) return false;
    bool config = false, pq = false;
    for (DWORD at = 94; at < bytes;) {
        if (bytes - at < 8) return false;
        DWORD size = rec_be32(p + at);
        if (size < 8 || size > bytes - at) return false;
        if (!memcmp(p + at + 4, "hvcC", 4)) {
            if (config || !rec_hvcc(p + at + 8, size - 8, &pq)) return false;
            config = true;
        } else if (!memcmp(p + at + 4, "colr", 4)) {
            static const BYTE nclx[] = {'n','c','l','x', 0,9,0,16,0,9,0};
            if (size < 19 || memcmp(p + at + 8, nclx, sizeof nclx)) return false;
            pq = true;
        }
        at += size;
    }
    return config && pq;
}

/* Read box headers and the sample description only. Skip even a 64-bit
 * mdat by offset, without mapping the movie or loading sample tables. */
static bool rec_hdr_boxes(HANDLE f, LONGLONG pos, LONGLONG end, const char *path)
{
    while (end - pos >= 8) {
        BYTE head[8];
        LARGE_INTEGER off = {.QuadPart = pos};
        DWORD n;
        if (!SetFilePointerEx(f, off, NULL, FILE_BEGIN) || !ReadFile(f, head, 8, &n, NULL) || n != 8) return false;
        LONGLONG size = rec_be32(head), header = 8;
        if (size == 1) {
            uint64_t wide;
            if (!ReadFile(f, &wide, 8, &n, NULL) || n != 8) return false;
            size = (LONGLONG)__builtin_bswap64(wide);
            header = 16;
        }
        if (size < header || size > end - pos) return false;
        if (!memcmp(head + 4, path, 4)) {
            if (path[4]) {
                if (rec_hdr_boxes(f, pos + header, pos + size, path + 4)) return true;
            } else if (size - header <= 65536) {
                DWORD bytes = (DWORD)(size - header);
                BYTE *data = mem_alloc(bytes);
                bool ok = data && ReadFile(f, data, bytes, &n, NULL) && n == bytes && rec_hdr_stsd(data, bytes);
                mem_free(data);
                return ok;
            }
        }
        pos += size;
    }
    return false;
}

static bool rec_verify_hdr(const WCHAR *path)
{
    HANDLE f = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING, 0, NULL);
    if (f == INVALID_HANDLE_VALUE) return false;
    LARGE_INTEGER length;
    bool ok = GetFileSizeEx(f, &length) && rec_hdr_boxes(f, 0, length.QuadPart, "moovtrakmdiaminfstblstsd");
    CloseHandle(f);
    return ok;
}
