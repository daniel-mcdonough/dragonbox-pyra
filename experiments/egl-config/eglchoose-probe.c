/* Ask eglChooseConfig a set of loose requests; print how many configs each gets. */
#include <dlfcn.h>
#include <stdio.h>
typedef void *D; typedef int I;
#define N 0x3038
int main(void) {
  void *h = dlopen("libEGL.so.1", RTLD_NOW);
  D (*gd)(void *) = dlsym(h, "eglGetDisplay");
  I (*in)(D, I *, I *) = dlsym(h, "eglInitialize");
  I (*ch)(D, const I *, void **, I, I *) = dlsym(h, "eglChooseConfig");
  D d = gd(0); I ma, mi; if (!in(d, &ma, &mi)) { puts("init failed"); return 1; }
  struct { const char *n; I a[20]; } t[] = {
    { "nothing",                 { N } },
    { "rgb 1 (min)",             { 0x3024,1, 0x3023,1, 0x3022,1, N } },
    { "rgb 5 6 5",               { 0x3024,5, 0x3023,6, 0x3022,5, N } },
    { "depth 16",                { 0x3025,16, N } },
    { "depth 24",                { 0x3025,24, N } },
    { "depth 32",                { 0x3025,32, N } },
    { "alpha 0",                 { 0x3021,0, N } },
    { "stencil 1",               { 0x3026,1, N } },
    { "rgba8 d24 s8 window es2", { 0x3024,8,0x3023,8,0x3022,8,0x3021,8,0x3025,24,0x3026,8,0x3033,4,0x3040,4, N } },
    { "rgb8 d16 window es2",     { 0x3024,8,0x3023,8,0x3022,8,0x3025,16,0x3033,4,0x3040,4, N } },
    { "buffer 16",               { 0x3020,16, N } },
  };
  for (unsigned i = 0; i < sizeof t / sizeof t[0]; i++) {
    I n = -1; I ok = ch(d, t[i].a, 0, 0, &n);
    printf("%-26s ok=%d n=%d\n", t[i].n, ok, n);
  }
  return 0;
}
