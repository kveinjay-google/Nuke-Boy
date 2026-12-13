// NUKE BOY original portions only: GPL-2.0-or-later with FBNeo linking exception (Web/legal/FBNeo-Linking-Exception.txt).
#include "Arcade.h"
#include <stdlib.h>
#include <string.h>
#include <stdbool.h>
#include <stdalign.h>
#define CHIPS_IMPL
#define NAMCO_PACMAN
#include "Arcade/chips_common.h"
#include "Arcade/clk.h"
#include "Arcade/mem.h"
#include "Arcade/z80.h"
#include "Arcade/namco.h"

struct NBArcade {namco_t board; float *out; int count;};
static void audio(const float *samples,int n,void *user) {
    NBArcade *a=user;
    if (a->out && n+a->count<=1024) {
        memcpy(a->out+a->count,samples,n*sizeof(float));
        a->count+=n;
    }
}
NBArcade *nb_create(const uint8_t *rom,size_t len) {
    if (!rom || len!=25376) return NULL;
    NBArcade *a=NULL;
    if(posix_memalign((void**)&a,64,sizeof(*a))) return NULL;
    memset(a,0,sizeof(*a));
    namco_desc_t d={0};
    d.audio.callback.func=audio;
    d.audio.callback.user_data=a;
    d.audio.sample_rate=48000;
    d.audio.num_samples=128;
    d.roms.common.cpu_0000_0FFF=(chips_range_t){(void*)rom,4096};
    d.roms.common.cpu_1000_1FFF=(chips_range_t){(void*)rom+4096,4096};
    d.roms.common.cpu_2000_2FFF=(chips_range_t){(void*)rom+8192,4096};
    d.roms.common.cpu_3000_3FFF=(chips_range_t){(void*)rom+12288,4096};
    d.roms.pacman.gfx_0000_0FFF=(chips_range_t){(void*)rom+16384,4096};
    d.roms.pacman.gfx_1000_1FFF=(chips_range_t){(void*)rom+20480,4096};
    d.roms.common.prom_0000_001F=(chips_range_t){(void*)rom+24576,32};
    d.roms.pacman.prom_0020_011F=(chips_range_t){(void*)rom+24608,256};
    d.roms.common.sound_0000_00FF=(chips_range_t){(void*)rom+24864,256};
    d.roms.common.sound_0100_01FF=(chips_range_t){(void*)rom+25120,256};
    namco_init(&a->board,&d);
    return a;
}
void nb_free(NBArcade *a) {if(a){namco_discard(&a->board);free(a);}}
int nb_frame(NBArcade *a,uint32_t input,uint32_t *pixels,float *samples){
    namco_t *b=&a->board;
    namco_input_clear(b,0x7f);
    namco_input_set(b,input);
    a->out=samples;a->count=0;
    namco_exec(b,16667);
    a->out=NULL;
    for(int y=0;y<224;y++) for(int x=0;x<288;x++)
        pixels[(287-x)*224+y]=b->hw_colors[b->fb[y*512+x]&31];
    return a->count;
}
// Only persist mutable emulation state. Never save ROMs, host pointers or mappings.
#define REGS (offsetof(namco_t,valid)-offsetof(namco_t,in0))
#define SOUND offsetof(namco_sound_t,rom)
#define RAM (offsetof(namco_t,rom_cpu)-offsetof(namco_t,video_ram))
size_t nb_state_size(void){return sizeof(z80_t)+REGS+SOUND+RAM;}
void nb_save(NBArcade *a,void *data){
    namco_t *b=&a->board;uint8_t *p=data;
    memcpy(p,&b->cpu,sizeof(z80_t));p+=sizeof(z80_t);
    memcpy(p,&b->in0,REGS);p+=REGS;
    memcpy(p,&b->sound,SOUND);p+=SOUND;
    memcpy(p,b->video_ram,RAM);
}
void nb_load(NBArcade *a,const void *data){
    namco_t *b=&a->board;const uint8_t *p=data;
    memcpy(&b->cpu,p,sizeof(z80_t));p+=sizeof(z80_t);
    memcpy(&b->in0,p,REGS);p+=REGS;
    memcpy(&b->sound,p,SOUND);p+=SOUND;
    memcpy(b->video_ram,p,RAM);
}

#ifdef NUKE_FB
#include "Arcade/libretro.h"
static struct retro_system_av_info av;
static unsigned format,buttons;
static int w,h,count;
static uint32_t *screen;
static float *sound;
static char filename[4096];
static bool environ_cb(unsigned cmd,void *data){
    switch(cmd){
        case RETRO_ENVIRONMENT_SET_PIXEL_FORMAT:
            format=*(enum retro_pixel_format*)data;
            return format==RETRO_PIXEL_FORMAT_RGB565 || format==RETRO_PIXEL_FORMAT_XRGB8888;
        case RETRO_ENVIRONMENT_GET_CAN_DUPE: *(bool*)data=true;return true;
        case RETRO_ENVIRONMENT_SET_INPUT_DESCRIPTORS:
        case RETRO_ENVIRONMENT_SET_VARIABLES:
        case RETRO_ENVIRONMENT_SET_CONTROLLER_INFO:return true;
        case RETRO_ENVIRONMENT_GET_AUDIO_VIDEO_ENABLE:*(int*)data=3;return true;
        case RETRO_ENVIRONMENT_GET_INPUT_BITMASKS:return true;
        case RETRO_ENVIRONMENT_GET_VARIABLE_UPDATE:*(bool*)data=false;return true;
        case RETRO_ENVIRONMENT_SET_SYSTEM_AV_INFO:av=*(struct retro_system_av_info*)data;return true;
        default:return false;
    }
}
static void refresh(const void *data,unsigned width,unsigned height,size_t pitch){
    if(!screen||!data||width>512||height>256||!width||!height)return;
    w=width;h=height;
    for(unsigned y=0;y<height;y++){
        const uint8_t *row=(const uint8_t*)data+y*pitch;
        for(unsigned x=0;x<width;x++){
            uint32_t c;
            if(format==RETRO_PIXEL_FORMAT_XRGB8888) {
                c=((const uint32_t*)row)[x];
                c=((c&255)<<16)|(c&0xff00)|((c>>16)&255);
            }else{
                c=((const uint16_t*)row)[x];
                c=((c>>8)&248)|((c&2016)<<5)|((c&31)<<19);
            }
            screen[y*w+x]=0xff000000|c;
        }
    }
}
static void single(int16_t l,int16_t r){if(sound&&count<2048)sound[count++]=(l+r)/65536.f;}
static size_t batch(const int16_t *data,size_t frames){
    for(size_t i=0;i<frames;i++)single(data[2*i],data[2*i+1]);
    return frames;
}
static void poll(void){}
static int16_t state(unsigned port,unsigned dev,unsigned index,unsigned key){
    if(port||dev!=RETRO_DEVICE_JOYPAD||index)return 0;
    if(key==RETRO_DEVICE_ID_JOYPAD_MASK)return (int16_t)buttons;
    return key<16 ? ((buttons>>key)&1):0;
}
bool nf_open(const char *path){
    if(strlen(path)>=sizeof(filename))return false;
    strcpy(filename,path);
    w=h=buttons=0;
    retro_set_environment(environ_cb);retro_set_video_refresh(refresh);
    retro_set_audio_sample(single);retro_set_audio_sample_batch(batch);
    retro_set_input_poll(poll);retro_set_input_state(state);
    retro_init();
    struct retro_game_info info={.path=filename};
    if(!retro_load_game(&info)){retro_deinit();return false;}
    retro_set_controller_port_device(0,RETRO_DEVICE_JOYPAD);
    retro_get_system_av_info(&av);
    return true;
}
void nf_close(void){retro_unload_game();retro_deinit();}
double nf_fps(void){return av.timing.fps;}
double nf_rate(void){return av.timing.sample_rate;}
int nf_width(void){return w;}
int nf_height(void){return h;}
int nf_frame(uint32_t input,uint32_t *pixels,float *samples){
    buttons=input;screen=pixels;sound=samples;count=0;
    retro_run();
    screen=NULL;sound=NULL;return count;
}
size_t nf_size(void){return retro_serialize_size();}
bool nf_save(void *data,size_t len){return retro_serialize(data,len);}
bool nf_load(const void *data,size_t len){return retro_unserialize(data,len);}
#else
bool nf_open(const char *path){return false;}
void nf_close(void){}
int nf_width(void){return 0;}
int nf_height(void){return 0;}
double nf_fps(void){return 0;}
double nf_rate(void){return 0;}
size_t nf_size(void){return 0;}
bool nf_save(void *data,size_t len){return false;}
bool nf_load(const void *data,size_t len){return false;}
int nf_frame(uint32_t input,uint32_t *pixels,float *samples){return 0;}
#endif
