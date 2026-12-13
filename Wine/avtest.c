#include <stdio.h>
#include <dlfcn.h>
int main(void) {
 void *h=dlopen("/usr/local/lib/libavutil.so.56.70.100",RTLD_NOW);
 if(!h){puts(dlerror());return 2;}
 unsigned (*version)(void)=dlsym(h,"avutil_version");
 const char *(*config)(void)=dlsym(h,"avutil_configuration");
 if(!version||!config)return 3;
 printf("AVTEST %u %s\n",version(),config()); fflush(stdout);
 return version() == ((56<<16)|(70<<8)|100) ? 0 : 4;
}
