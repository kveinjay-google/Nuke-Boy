#define main test_avutil
#include "../../Wine/avtest.c"
#undef main
int main(void) {
 const char *lib[] = {
  "libX11.so.6.4.0", "libXcursor.so.1.0.2", "libXext.so.6.4.0",
  "libXi.so.6.1.0", "libXinerama.so.1.0.0", "libXrandr.so.2.2.0", "libXrender.so.1.3.0"
 };
 const char *symbol[] = {"XOpenDisplay","XcursorImagesDestroy","XShmDetach",
                         "XIQueryVersion","XineramaQueryScreens","XRRGetProviderInfo","Xrenderer_dummy"};
 for(int i=0;i<7;i++) {
  char path[128];
  snprintf(path,sizeof(path),"/usr/local/lib/%s",lib[i]);
  void *handle=dlopen(path,RTLD_NOW|RTLD_LOCAL);
  if(!handle || !dlsym(handle,symbol[i])) {
   fprintf(stderr,"Failed %s: %s\n",path,dlerror());
   return 5;
  }
 }
 puts("X11 loaded 7");
 fflush(stdout);
 return test_avutil();
}
