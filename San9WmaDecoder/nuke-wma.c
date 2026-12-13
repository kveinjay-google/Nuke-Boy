/* NUKE BOY WMA decode adapter. Original integration; FFmpeg remains LGPL-2.1-or-later. */
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>
#include <libavutil/channel_layout.h>
#include <libavutil/error.h>
#include <libavutil/mem.h>
#include <libswresample/swresample.h>
#define LIMIT (256U*1024U*1024U)
static uint8_t *output;
static size_t used,capacity;
static int rate,channels;
static char error_text[256];
typedef struct { const uint8_t *data; int size,pos; } Input;
static int read_input(void *opaque,uint8_t *buf,int size) {Input *in=opaque;if(in->pos>=in->size)return AVERROR_EOF;int n=in->size-in->pos;if(n>size)n=size;memcpy(buf,in->data+in->pos,n);in->pos+=n;return n;}
static int64_t seek_input(void *opaque,int64_t offset,int whence) {Input *in=opaque;if(whence==AVSEEK_SIZE)return in->size;whence&=~AVSEEK_FORCE;int64_t p=whence==SEEK_SET?offset:whence==SEEK_CUR?in->pos+offset:whence==SEEK_END?in->size+offset:-1;if(p<0||p>in->size)return AVERROR(EINVAL);in->pos=(int)p;return p;}
void nuke_free(void) {av_freep(&output);used=capacity=0;rate=channels=0;}
uintptr_t nuke_output_ptr(void) {return (uintptr_t)output;}
int nuke_output_bytes(void) {return (int)used;}
int nuke_sample_rate(void) {return rate;}
int nuke_channels(void) {return channels;}
const char *nuke_error(void) {return error_text;}
static int append_frame(SwrContext *swr,AVFrame *frame) {
 int samples=swr_get_out_samples(swr,frame->nb_samples);if(samples<0)return samples;
 size_t need=used+(size_t)samples*channels*2;if(need>LIMIT)return AVERROR(ENOMEM);
 if(need>capacity) {size_t next=capacity?capacity*2:1048576;if(next<need)next=need;if(next>LIMIT)next=LIMIT;void *p=av_realloc(output,next);if(!p)return AVERROR(ENOMEM);output=p;capacity=next;}
 uint8_t *dst=output+used;int n=swr_convert(swr,&dst,samples,(const uint8_t**)frame->extended_data,frame->nb_samples);if(n<0)return n;used+=(size_t)n*channels*2;return 0;
}
int nuke_decode(const uint8_t *data,int length) {
 nuke_free();error_text[0]=0;
 if(!data||length<16||length>64*1024*1024) {strcpy(error_text,"Invalid WMA input length");return -1;}
 av_log_set_level(AV_LOG_ERROR);
 Input input={data,length,0};AVFormatContext *fmt=avformat_alloc_context();AVIOContext *io=NULL;AVCodecContext *codec=NULL;AVPacket *pkt=NULL;AVFrame *frame=NULL;SwrContext *swr=NULL;int result=0,stream=-1;
 uint8_t *buffer=av_malloc(32768);if(!fmt||!buffer){result=AVERROR(ENOMEM);goto done;}
 io=avio_alloc_context(buffer,32768,0,&input,read_input,NULL,seek_input);if(!io){av_free(buffer);result=AVERROR(ENOMEM);goto done;}
 fmt->pb=io;fmt->flags|=AVFMT_FLAG_CUSTOM_IO;
 result=avformat_open_input(&fmt,NULL,NULL,NULL);if(result<0)goto done;
 result=avformat_find_stream_info(fmt,NULL);if(result<0)goto done;
 stream=av_find_best_stream(fmt,AVMEDIA_TYPE_AUDIO,-1,-1,NULL,0);if(stream<0){result=stream;goto done;}
 const AVCodec *decoder=avcodec_find_decoder(fmt->streams[stream]->codecpar->codec_id);if(!decoder){result=AVERROR_DECODER_NOT_FOUND;goto done;}
 codec=avcodec_alloc_context3(decoder);if(!codec){result=AVERROR(ENOMEM);goto done;}
 result=avcodec_parameters_to_context(codec,fmt->streams[stream]->codecpar);if(result<0)goto done;
 codec->thread_count=1;result=avcodec_open2(codec,decoder,NULL);if(result<0)goto done;
 rate=codec->sample_rate;channels=codec->ch_layout.nb_channels==1?1:2;
 if(rate<8000||rate>192000){result=AVERROR(EINVAL);goto done;}
 AVChannelLayout out_layout;av_channel_layout_default(&out_layout,channels);
 result=swr_alloc_set_opts2(&swr,&out_layout,AV_SAMPLE_FMT_S16,rate,&codec->ch_layout,codec->sample_fmt,rate,0,NULL);av_channel_layout_uninit(&out_layout);if(result<0)goto done;
 result=swr_init(swr);if(result<0)goto done;
 pkt=av_packet_alloc();frame=av_frame_alloc();if(!pkt||!frame){result=AVERROR(ENOMEM);goto done;}
 while(av_read_frame(fmt,pkt)>=0) {
  if(pkt->stream_index==stream) {
   result=avcodec_send_packet(codec,pkt);if(result<0){av_packet_unref(pkt);goto done;}
   while((result=avcodec_receive_frame(codec,frame))>=0){result=append_frame(swr,frame);av_frame_unref(frame);if(result<0){av_packet_unref(pkt);goto done;}}
   if(result!=AVERROR(EAGAIN)&&result!=AVERROR_EOF){av_packet_unref(pkt);goto done;}
  }
  av_packet_unref(pkt);
 }
 result=avcodec_send_packet(codec,NULL);if(result<0&&result!=AVERROR_EOF)goto done;
 while((result=avcodec_receive_frame(codec,frame))>=0){result=append_frame(swr,frame);av_frame_unref(frame);if(result<0)goto done;}
 if(result==AVERROR_EOF||result==AVERROR(EAGAIN))result=0;
 if(!used)result=AVERROR_INVALIDDATA;
 done:
 av_packet_free(&pkt);av_frame_free(&frame);swr_free(&swr);avcodec_free_context(&codec);avformat_close_input(&fmt);
 if(io){av_freep(&io->buffer);avio_context_free(&io);}
 if(result<0){av_strerror(result,error_text,sizeof(error_text));nuke_free();}
 return result;
}
