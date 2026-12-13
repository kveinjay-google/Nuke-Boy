/* NUKE BOY San9 WMA host bridge, original integration code GPL-2.0-or-later. */
typedef unsigned long U;typedef long I;typedef long long Q;typedef void* H;
#define API __declspec(dllimport) __attribute__((stdcall))
API H GetStdHandle(U);API int WriteFile(H,const void*,U,U*,H);API U GetTickCount(void);
API H CreateFileA(const char*,U,U,H,U,U,H);API int ReadFile(H,void*,U,U*,H);API int CloseHandle(H);
static int initialized,opened,playing,paused,looped,db;static U started,pauseTick;static Q elapsed;static char current[261];static U generation,lastPoll;static Q nativePosition;static int nativeValid;
static U len(const char*s){U n=0;while(s[n])n++;return n;}
static void emit(const char*op,const char*path,int value,int loop){
 char b[600];U k=0,n;const char*p="[san9-wma] {\"op\":\"";while(*p)b[k++]=*p++;
 p=op;while(*p)b[k++]=*p++;p="\",\"track\":\"";while(*p)b[k++]=*p++;
 if(path){const char*base=path;for(p=path;*p;p++)if(*p=='/'||*p=='\\')base=p+1;for(p=base;*p&&k<400;p++)if((*p>='A'&&*p<='Z')||(*p>='a'&&*p<='z')||(*p>='0'&&*p<='9')||*p=='_'||*p=='.')b[k++]=*p;}
 p="\",\"value\":";while(*p)b[k++]=*p++;if(value<0){b[k++]='-';value=-value;}char digits[12];int c=0;do{digits[c++]=(char)('0'+value%10);value/=10;}while(value);while(c)b[k++]=digits[--c];
 p=",\"loop\":";while(*p)b[k++]=*p++;b[k++]=loop?'1':'0';p=",\"serial\":";while(*p)b[k++]=*p++;U g=generation;c=0;do{digits[c++]=(char)('0'+g%10);g/=10;}while(g);while(c)b[k++]=digits[--c];b[k++]='}';b[k++]='\n';WriteFile(GetStdHandle((U)-11),b,k,&n,(H)0);
}
static void syncState(void){
 U now=GetTickCount();if(now-lastPoll<100)return;lastPoll=now;
 H h=CreateFileA("Z:\\tmp\\nuke-wma-state.bin",0x80000000,3,(H)0,3,0x80,(H)0);
 if(h==(H)-1)return;U state[6],n=0;int ok=ReadFile(h,state,24,&n,(H)0);CloseHandle(h);
 if(ok&&n==24&&state[0]==0x4e574d41&&state[5]==generation){playing=state[1]!=0;paused=state[2]!=0;nativePosition=(Q)state[3]|((Q)state[4]<<32);nativeValid=1;started=now;}
}
static void stop(void){generation++;nativeValid=0;playing=paused=0;elapsed=0;emit("stop",current,0,0);}
void WmaAudioClose(void){stop();opened=0;}
int WmaAudioGetCurrentPositionTime(Q*p){syncState();if(!p||!playing)return 0;*p=nativeValid?nativePosition+(paused?0:(Q)(GetTickCount()-started)*10000):elapsed+(Q)((paused?pauseTick:GetTickCount())-started)*10000;return 1;}
int WmaAudioGetMinMaxVolume(I*a,I*b){if(!a||!b)return 0;*a=-10000;*b=0;return 1;}
int WmaAudioGetVersion(void){return 1000;}
int WmaAudioGetVolume(I*p){if(!p)return 0;*p=db;return 1;}
void WmaAudioInitReport(I arg){(void)arg;}
int WmaAudioInitialize(H hwnd){(void)hwnd;generation++;initialized=1;emit("initialize",0,0,0);return 1;}
int WmaAudioIsPausing(void){return paused;}
int WmaAudioIsPlaying(void){syncState();return playing;}
int WmaAudioOpen(void){opened=initialized;return opened;}
int WmaAudioPause(void){if(!playing)return 0;paused=1;pauseTick=GetTickCount();emit("pause",current,0,0);return 1;}
int WmaAudioPlay(const char*p,I loop){if(!initialized||!opened||!p)return 0;U i;for(i=0;i<260&&p[i];i++)current[i]=p[i];current[i]=0;generation++;nativeValid=0;playing=1;paused=0;looped=loop!=0;started=GetTickCount();elapsed=0;emit("play",current,db,looped);return 1;}
int WmaAudioNextPlay(const char*p,I loop){return WmaAudioPlay(p,loop);}
int WmaAudioResume(void){if(!playing)return 0;if(paused){started+=GetTickCount()-pauseTick;paused=0;}emit("resume",current,0,0);return 1;}
static I toMillis(Q n){if(n<=0)return 0;U hi=(U)(n>>32),lo=(U)n,rem=0,q=0;for(int i=63;i>=0;i--){rem=(rem<<1)|((i>=32?(hi>>(i-32)):(lo>>i))&1);if(rem>=10000){rem-=10000;if(i>=31)return 0x7fffffff;q|=1U<<i;}}return (I)q;}
void WmaAudioSetDelayTime(Q a,Q b){emit("leading",0,toMillis(a),0);emit("trailing",0,toMillis(b),0);}
int WmaAudioSetVolume(I v){db=v< -10000?-10000:v>0?0:v;emit("volume",current,db,0);return 1;}
void WmaAudioStop(I steps,I target){(void)steps;(void)target;stop();}
void WmaAudioTermReport(void){}
void WmaAudioTerminate(void){stop();opened=initialized=0;}
