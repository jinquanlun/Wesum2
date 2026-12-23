#ifndef WQ_ZSTD_H
#define WQ_ZSTD_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Returns 1 if bytes begin with the standard Zstandard frame magic (0x28 0xB5 0x2F 0xFD).
int wq_zstd_is_frame(const uint8_t *src, size_t src_len);

/// Returns the dictionary ID embedded in the Zstd frame header (0 if none).
uint32_t wq_zstd_dict_id(const uint8_t *src, size_t src_len);

/// Decompresses a Zstd frame (optionally using a dictionary when dict != NULL && dict_len > 0).
/// On success returns 0 and allocates *dst_out (caller must free via wq_zstd_free).
/// On failure returns a negative error code.
int wq_zstd_decompress(const uint8_t *src, size_t src_len,
                       const uint8_t *dict, size_t dict_len,
                       uint8_t **dst_out, size_t *dst_len_out);

void wq_zstd_free(void *ptr);

#ifdef __cplusplus
}
#endif

#endif
