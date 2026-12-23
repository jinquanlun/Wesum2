#include "wq_zstd.h"
#include <stdlib.h>

typedef struct ZSTD_DCtx_s ZSTD_DCtx;

#define WQ_ZSTD_CONTENTSIZE_UNKNOWN (0ULL - 1)
#define WQ_ZSTD_CONTENTSIZE_ERROR   (0ULL - 2)

unsigned ZSTD_isError(size_t result);
unsigned long long ZSTD_getFrameContentSize(const void *src, size_t srcSize);
unsigned ZSTD_getDictID_fromFrame(const void *src, size_t srcSize);
ZSTD_DCtx *ZSTD_createDCtx(void);
size_t ZSTD_freeDCtx(ZSTD_DCtx *dctx);
size_t ZSTD_decompressDCtx(ZSTD_DCtx *dctx, void *dst, size_t dstCapacity, const void *src, size_t srcSize);
size_t ZSTD_decompress_usingDict(ZSTD_DCtx *dctx, void *dst, size_t dstCapacity,
                                 const void *src, size_t srcSize, const void *dict, size_t dictSize);

int wq_zstd_is_frame(const uint8_t *src, size_t src_len) {
    if (!src || src_len < 4) return 0;
    return src[0] == 0x28 && src[1] == 0xB5 && src[2] == 0x2F && src[3] == 0xFD;
}

uint32_t wq_zstd_dict_id(const uint8_t *src, size_t src_len) {
    if (!src || src_len < 4) return 0;
    return (uint32_t)ZSTD_getDictID_fromFrame(src, src_len);
}

int wq_zstd_decompress(const uint8_t *src, size_t src_len,
                       const uint8_t *dict, size_t dict_len,
                       uint8_t **dst_out, size_t *dst_len_out) {
    if (!src || src_len == 0 || !dst_out || !dst_len_out) return -1;
    *dst_out = NULL;
    *dst_len_out = 0;

    unsigned long long content_size = ZSTD_getFrameContentSize(src, src_len);
    if (content_size == WQ_ZSTD_CONTENTSIZE_ERROR) return -2;

    size_t cap = 0;
    if (content_size == WQ_ZSTD_CONTENTSIZE_UNKNOWN) {
        cap = src_len * 8;
        if (cap < 4096) cap = 4096;
        if (cap > 16 * 1024 * 1024) cap = 16 * 1024 * 1024;
    } else {
        if (content_size > 16 * 1024 * 1024) return -3;
        cap = (size_t)content_size;
        if (cap == 0) cap = 1;
    }

    uint8_t *dst = (uint8_t *)malloc(cap);
    if (!dst) return -4;

    ZSTD_DCtx *dctx = ZSTD_createDCtx();
    if (!dctx) {
        free(dst);
        return -5;
    }

    size_t res = 0;
    if (dict && dict_len > 0) {
        res = ZSTD_decompress_usingDict(dctx, dst, cap, src, src_len, dict, dict_len);
    } else {
        res = ZSTD_decompressDCtx(dctx, dst, cap, src, src_len);
    }

    if (ZSTD_isError(res) && content_size == WQ_ZSTD_CONTENTSIZE_UNKNOWN && cap < 1024 * 1024) {
        size_t bigger = 1024 * 1024;
        uint8_t *dst2 = (uint8_t *)realloc(dst, bigger);
        if (dst2) {
            dst = dst2;
            cap = bigger;
            if (dict && dict_len > 0) {
                res = ZSTD_decompress_usingDict(dctx, dst, cap, src, src_len, dict, dict_len);
            } else {
                res = ZSTD_decompressDCtx(dctx, dst, cap, src, src_len);
            }
        }
    }

    ZSTD_freeDCtx(dctx);

    if (ZSTD_isError(res)) {
        free(dst);
        return -6;
    }

    *dst_out = dst;
    *dst_len_out = res;
    return 0;
}

void wq_zstd_free(void *ptr) {
    free(ptr);
}
