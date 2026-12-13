#include "bridge.h"
#include "bw_protocol.h"
#include <fcntl.h>
#include <sys/ioctl.h>
#include <unistd.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <errno.h>
#include <stddef.h>
#include <time.h>
_Static_assert(sizeof(BwMpeg2Request)==32,"wire request size");
/* Protocol is packed to four bytes on both x86-32 and WASM32. */
_Static_assert(offsetof(BwMpeg2Response,decode_us)%4==0,"wire counter alignment");
typedef struct {
    int fd,error;
    mpeg2dec_t* fallback;
    BwMpeg2Response response;
    mpeg2_info_t info;
    mpeg2_fbuf_t buffers[3];
    uint32_t logged_frames, timed_frames;
    uint64_t first_frame_us,last_frame_us,max_interval_us;
    uint64_t legacy_decode_us,legacy_calls;
    uint32_t legacy_frames;
} Bridge;
static uint64_t wall_us(void) {
    struct timespec t; clock_gettime(CLOCK_MONOTONIC,&t);
    return (uint64_t)t.tv_sec*1000000u+t.tv_nsec/1000u;
}
static void log_stats(Bridge* b) {
    fprintf(stderr,"[BW MPEG2] displayFrames=%u decodeUs=%llu inputUs=%llu outputUs=%llu outputBytes=%llu displayWallUs=%llu maxDisplayIntervalUs=%llu\n",b->response.frames,(unsigned long long)b->response.decode_us,(unsigned long long)b->response.input_us,(unsigned long long)b->response.output_us,(unsigned long long)b->response.output_bytes,(unsigned long long)(b->last_frame_us-b->first_frame_us),(unsigned long long)b->max_interval_us);
}
static int command(Bridge* b,unsigned op,uint32_t a,uint32_t c) {
    BwMpeg2Request r={BW_MPEG2_VERSION,op,{a,c,0,0},(uint32_t)(uintptr_t)&b->response,sizeof(b->response)};
    if (ioctl(b->fd,BW_MPEG2_IOCTL,&r)<0) { b->error=errno ? errno : EIO; return -1; }
    return 0;
}
static void mirror(Bridge* b) {
    BwMpeg2Response* r=&b->response;
    b->info.sequence=(r->present&1)?&r->sequence:NULL;
    b->info.gop=(r->present&2)?&r->gop:NULL;
    const mpeg2_picture_t** p[4]={&b->info.current_picture,&b->info.current_picture_2nd,&b->info.display_picture,&b->info.display_picture_2nd};
    for (unsigned i=0;i<4;++i) *p[i]=(r->present&(4u<<i))?&r->pictures[i]:NULL;
    const mpeg2_fbuf_t** f[3]={&b->info.current_fbuf,&b->info.display_fbuf,&b->info.discard_fbuf};
    for (unsigned i=0;i<3;++i) {
        for (unsigned j=0;j<3;++j) b->buffers[i].buf[j]=(uint8_t*)(uintptr_t)r->buffers[i].planes[j];
        b->buffers[i].id=(void*)(uintptr_t)r->buffers[i].id;
        *f[i]=(r->present&(64u<<i))?&b->buffers[i]:NULL;
    }
}
mpeg2dec_t* bw_mpeg2_init(void) {
    Bridge* b=calloc(1,sizeof(*b)); if (!b) return NULL;
    const char* force_legacy=getenv("NUKE_MPEG2_LEGACY");
    int legacy=force_legacy && strcmp(force_legacy,"1")==0;
    b->fd=legacy?-1:open("/dev/bw-mpeg2",O_RDWR|O_CLOEXEC);
    if (b->fd>=0 && command(b,BW_MPEG2_QUERY,0,0)==0 && b->response.version==BW_MPEG2_VERSION) {
        fprintf(stderr,"[BW MPEG2] native WASM decoder selected, protocol=%u\n",b->response.version);
        return (mpeg2dec_t*)b;
    }
    if (b->fd>=0) close(b->fd);
    b->fd=-1; b->error=0; b->fallback=mpeg2_init();
    if (!b->fallback) { free(b); return NULL; }
    fprintf(stderr,"[BW MPEG2 legacy] reason=%s; using x86 decoder\n",legacy?"NUKE_MPEG2_LEGACY=1":"device unavailable or protocol mismatch");
    return (mpeg2dec_t*)b;
}
void bw_mpeg2_close(mpeg2dec_t* decoder) {
    Bridge* b=(Bridge*)decoder; if (!b) return;
    if (b->fallback) {
        fprintf(stderr,"[BW MPEG2 legacy] displayFrames=%u parseCalls=%llu decodeUs=%llu\n",b->legacy_frames,(unsigned long long)b->legacy_calls,(unsigned long long)b->legacy_decode_us);
        mpeg2_close(b->fallback);
    } else { log_stats(b);close(b->fd); }
    free(b);
}
const mpeg2_info_t* bw_mpeg2_info(mpeg2dec_t* decoder) {
    Bridge* b=(Bridge*)decoder; return b->fallback?mpeg2_info(b->fallback):&b->info;
}
void bw_mpeg2_buffer(mpeg2dec_t* decoder,uint8_t* start,uint8_t* end) {
    Bridge* b=(Bridge*)decoder;
    if (b->fallback) { mpeg2_buffer(b->fallback,start,end); return; }
    uintptr_t size=(uintptr_t)end-(uintptr_t)start;
    if ((uintptr_t)end<(uintptr_t)start || !size || size>BW_MPEG2_MAX_INPUT) { b->error=EINVAL; return; }
    command(b,BW_MPEG2_BUFFER,(uint32_t)(uintptr_t)start,(uint32_t)size);
}
mpeg2_state_t bw_mpeg2_parse(mpeg2dec_t* decoder) {
    Bridge* b=(Bridge*)decoder;
    if (b->fallback) {
        uint64_t start=wall_us();
        mpeg2_state_t state=mpeg2_parse(b->fallback);
        b->legacy_decode_us+=wall_us()-start;
        ++b->legacy_calls;
        const mpeg2_info_t* info=mpeg2_info(b->fallback);
        if ((state==STATE_SLICE || state==STATE_END || state==STATE_INVALID_END) && info->display_fbuf && info->display_fbuf->id && info->display_picture) ++b->legacy_frames;
        return state;
    }
    if (b->error || command(b,BW_MPEG2_PARSE,0,0)<0) return STATE_INVALID;
    mirror(b);
    if (b->response.frames!=b->timed_frames) {
        uint64_t now=wall_us();
        if (b->last_frame_us) {
            uint64_t interval=now-b->last_frame_us;
            if (interval>b->max_interval_us) b->max_interval_us=interval;
        } else b->first_frame_us=now;
        b->last_frame_us=now;b->timed_frames=b->response.frames;
    }
    if (b->response.frames && b->response.frames%120==0 && b->logged_frames!=b->response.frames) {
        b->logged_frames=b->response.frames;
        log_stats(b);
    }
    return (mpeg2_state_t)b->response.state;
}
int bw_mpeg2_stride(mpeg2dec_t* decoder,int stride) {
    Bridge* b=(Bridge*)decoder;
    if (b->fallback) return mpeg2_stride(b->fallback,stride);
    if (command(b,BW_MPEG2_STRIDE,stride,0)<0) return -1;
    return b->response.stride;
}
void bw_mpeg2_set_buf(mpeg2dec_t* decoder,uint8_t* planes[3],void* id) {
    Bridge* b=(Bridge*)decoder;
    if (b->fallback) { mpeg2_set_buf(b->fallback,planes,id); return; }
    BwMpeg2Buffer buffer;
    for (unsigned i=0;i<3;++i) buffer.planes[i]=(uint32_t)(uintptr_t)planes[i];
    buffer.id=(uint32_t)(uintptr_t)id;
    command(b,BW_MPEG2_SET_BUF,(uint32_t)(uintptr_t)&buffer,0);
}
void bw_mpeg2_custom_fbuf(mpeg2dec_t* decoder,int enabled) {
    Bridge* b=(Bridge*)decoder;
    if (b->fallback) mpeg2_custom_fbuf(b->fallback,enabled);
    else command(b,BW_MPEG2_CUSTOM,enabled,0);
}
void bw_mpeg2_reset(mpeg2dec_t* decoder,int full) {
    Bridge* b=(Bridge*)decoder;
    if (b->fallback) mpeg2_reset(b->fallback,full);
    else { b->error=0; command(b,BW_MPEG2_RESET,full,0); mirror(b); }
}
void bw_mpeg2_skip(mpeg2dec_t* decoder,int skip) {
    Bridge* b=(Bridge*)decoder;
    if (b->fallback) mpeg2_skip(b->fallback,skip);
    else command(b,BW_MPEG2_SKIP,skip,0);
}
int bw_mpeg2_error(mpeg2dec_t* decoder) { return ((Bridge*)decoder)->error; }
