#ifndef BW_MPEG2_BRIDGE_H
#define BW_MPEG2_BRIDGE_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
#include <mpeg2.h>
mpeg2dec_t* bw_mpeg2_init(void);
void bw_mpeg2_close(mpeg2dec_t*);
const mpeg2_info_t* bw_mpeg2_info(mpeg2dec_t*);
void bw_mpeg2_buffer(mpeg2dec_t*,uint8_t*,uint8_t*);
mpeg2_state_t bw_mpeg2_parse(mpeg2dec_t*);
int bw_mpeg2_stride(mpeg2dec_t*,int);
void bw_mpeg2_set_buf(mpeg2dec_t*,uint8_t* [3],void*);
void bw_mpeg2_custom_fbuf(mpeg2dec_t*,int);
void bw_mpeg2_reset(mpeg2dec_t*,int);
void bw_mpeg2_skip(mpeg2dec_t*,int);
int bw_mpeg2_error(mpeg2dec_t*);
#ifdef __cplusplus
}
#endif
#endif
