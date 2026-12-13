#ifndef BW_MPEG2_PROTOCOL_H
#define BW_MPEG2_PROTOCOL_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
#include "include/mpeg2.h"
#ifdef __cplusplus
}
#endif
#define BW_MPEG2_VERSION 1u
#define BW_MPEG2_IOCTL 0xc020b701u
#define BW_MPEG2_MAX_INPUT (4u * 1024u * 1024u)
#define BW_MPEG2_MAX_DIMENSION 2048u
#define BW_MPEG2_MAX_BUFFER_BYTES (32u * 1024u * 1024u)
enum { BW_MPEG2_QUERY=0, BW_MPEG2_BUFFER, BW_MPEG2_PARSE, BW_MPEG2_SET_BUF,
       BW_MPEG2_CUSTOM, BW_MPEG2_STRIDE, BW_MPEG2_RESET, BW_MPEG2_SKIP };
/* All addresses are guest uint32 offsets, never native pointers. */
#pragma pack(push, 4)
typedef struct { uint32_t version, op, args[4], response, response_size; } BwMpeg2Request;
typedef struct { uint32_t planes[3], id; } BwMpeg2Buffer;
typedef struct {
    uint32_t version, state, present, stride;
    mpeg2_sequence_t sequence;
    mpeg2_gop_t gop;
    mpeg2_picture_t pictures[4]; /* current, current2, display, display2 */
    BwMpeg2Buffer buffers[3]; /* current, display, discard */
    uint32_t frames, reserved;
    uint64_t decode_us, input_us, output_us, output_bytes;
} BwMpeg2Response;
#pragma pack(pop)
#endif
