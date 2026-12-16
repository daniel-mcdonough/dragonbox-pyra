/* Does GLU draw through gl4es? Draws three things whose GL calls GLU makes,
 * reads pixels back, and prints PASS or FAIL for each.
 *
 *   linked   the program links libGL and libGLU (most programs, SDL 1.2 games)
 *   dlopen   the program links libGLU only and dlopens libGL.so.1 (RTLD_LOCAL)
 *   dlopen-global   the same with RTLD_GLOBAL, as SDL 1.2 and SDL2 do
 *
 * No GLU headers on the image, so the prototypes are declared here. */
#include <stdio.h>
#include <string.h>
#include <dlfcn.h>
#include <X11/Xlib.h>
#include <GL/gl.h>
#include <GL/glx.h>

typedef struct GLUquadric GLUquadric;
void gluPerspective(GLdouble, GLdouble, GLdouble, GLdouble);
void gluLookAt(GLdouble, GLdouble, GLdouble, GLdouble, GLdouble, GLdouble,
               GLdouble, GLdouble, GLdouble);
GLint gluBuild2DMipmaps(GLenum, GLint, GLsizei, GLsizei, GLenum, GLenum, const void *);
GLUquadric *gluNewQuadric(void);
void gluSphere(GLUquadric *, GLdouble, GLint, GLint);

#define W 200
#define H 200

/* In dlopen mode the program's own GL calls go through these pointers. */
#define FN(ret, name, args) static ret (*p_##name) args;
FN(XVisualInfo *, glXChooseVisual, (Display *, int, int *))
FN(GLXContext, glXCreateContext, (Display *, XVisualInfo *, GLXContext, Bool))
FN(Bool, glXMakeCurrent, (Display *, GLXDrawable, GLXContext))
FN(void, glXSwapBuffers, (Display *, GLXDrawable))
FN(void, glClear, (GLbitfield))
FN(void, glClearColor, (GLclampf, GLclampf, GLclampf, GLclampf))
FN(void, glMatrixMode, (GLenum))
FN(void, glLoadIdentity, (void))
FN(void, glColor3f, (GLfloat, GLfloat, GLfloat))
FN(void, glBegin, (GLenum))
FN(void, glEnd, (void))
FN(void, glVertex3f, (GLfloat, GLfloat, GLfloat))
FN(void, glTexCoord2f, (GLfloat, GLfloat))
FN(void, glEnable, (GLenum))
FN(void, glDisable, (GLenum))
FN(void, glBindTexture, (GLenum, GLuint))
FN(void, glGenTextures, (GLsizei, GLuint *))
FN(void, glTexParameteri, (GLenum, GLenum, GLint))
FN(void, glReadPixels, (GLint, GLint, GLsizei, GLsizei, GLenum, GLenum, void *))
FN(void, glFinish, (void))
FN(void, glViewport, (GLint, GLint, GLsizei, GLsizei))
FN(const GLubyte *, glGetString, (GLenum))

static int load(int use_dlopen, int global)
{
    void *h = RTLD_DEFAULT;
    if (use_dlopen && !(h = dlopen("libGL.so.1", RTLD_NOW | (global ? RTLD_GLOBAL : RTLD_LOCAL)))) {
        fprintf(stderr, "dlopen: %s\n", dlerror());
        return -1;
    }
#define L(name) if (!(*(void **)&p_##name = dlsym(h, #name))) { \
        fprintf(stderr, "no %s\n", #name); return -1; }
    L(glXChooseVisual) L(glXCreateContext) L(glXMakeCurrent) L(glXSwapBuffers)
    L(glClear) L(glClearColor) L(glMatrixMode) L(glLoadIdentity) L(glColor3f)
    L(glBegin) L(glEnd) L(glVertex3f) L(glTexCoord2f) L(glEnable) L(glDisable)
    L(glBindTexture) L(glGenTextures) L(glTexParameteri) L(glReadPixels)
    L(glFinish) L(glViewport) L(glGetString)
    return 0;
}

static void px(int x, int y, unsigned char *rgb)
{
    unsigned char p[4];
    p_glReadPixels(x, y, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, p);
    memcpy(rgb, p, 3);
}

static void reset(void)
{
    p_glClearColor(0, 0, 0, 1);
    p_glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT);
    p_glMatrixMode(GL_PROJECTION);
    p_glLoadIdentity();
    p_glMatrixMode(GL_MODELVIEW);
    p_glLoadIdentity();
}

static int report(const char *what, int ok, const unsigned char *c, const unsigned char *k)
{
    printf("%-28s %s  centre %3d %3d %3d  corner %3d %3d %3d\n", what,
           ok ? "PASS" : "FAIL", c[0], c[1], c[2], k[0], k[1], k[2]);
    return ok ? 0 : 1;
}

int main(int argc, char **argv)
{
    int use_dlopen = argc > 1 && !strncmp(argv[1], "dlopen", 6);
    int global = argc > 1 && !strcmp(argv[1], "dlopen-global");
    unsigned char c[3], k[3];
    int fails = 0;

    if (load(use_dlopen, global))
        return 2;
    Display *d = XOpenDisplay(NULL);
    if (!d) { fprintf(stderr, "no display\n"); return 2; }
    int attr[] = { GLX_RGBA, GLX_DOUBLEBUFFER, GLX_DEPTH_SIZE, 16, None };
    XVisualInfo *vi = p_glXChooseVisual(d, DefaultScreen(d), attr);
    if (!vi) { fprintf(stderr, "no visual\n"); return 2; }
    XSetWindowAttributes swa = { 0 };
    swa.colormap = XCreateColormap(d, RootWindow(d, vi->screen), vi->visual, AllocNone);
    Window w = XCreateWindow(d, RootWindow(d, vi->screen), 0, 0, W, H, 0, vi->depth,
                             InputOutput, vi->visual, CWColormap, &swa);
    XMapWindow(d, w);
    XSync(d, False);
    GLXContext ctx = p_glXCreateContext(d, vi, NULL, True);
    p_glXMakeCurrent(d, w, ctx);
    p_glViewport(0, 0, W, H);
    printf("mode %s, GL_RENDERER %s\n", argc > 1 ? argv[1] : "linked",
           (const char *)p_glGetString(GL_RENDERER));

    /* 1. gluPerspective + gluLookAt (glMultMatrixd, glTranslated).
     * A red 2x2 quad at the origin seen from z=5 with a 45 degree view covers
     * the middle half of the window. If GLU's calls are lost the matrices stay
     * identity and the quad fills the window, corner included. */
    reset();
    p_glMatrixMode(GL_PROJECTION);
    gluPerspective(45, 1, 1, 10);
    p_glMatrixMode(GL_MODELVIEW);
    gluLookAt(0, 0, 5, 0, 0, 0, 0, 1, 0);
    p_glColor3f(1, 0, 0);
    p_glBegin(GL_QUADS);
    p_glVertex3f(-1, -1, 0); p_glVertex3f(1, -1, 0);
    p_glVertex3f(1, 1, 0);   p_glVertex3f(-1, 1, 0);
    p_glEnd();
    p_glFinish();
    px(W / 2, H / 2, c); px(5, 5, k);
    fails += report("gluPerspective+gluLookAt", c[0] > 200 && k[0] < 50, c, k);

    /* 2. gluBuild2DMipmaps (glTexImage2D per level). A green texture on a
     * full-window quad. Lost uploads leave the texture incomplete: white. */
    static unsigned char tex[64 * 64 * 3];
    for (int i = 0; i < 64 * 64; i++) { tex[i * 3] = 0; tex[i * 3 + 1] = 255; tex[i * 3 + 2] = 0; }
    reset();
    GLuint t;
    p_glGenTextures(1, &t);
    p_glBindTexture(GL_TEXTURE_2D, t);
    p_glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR_MIPMAP_LINEAR);
    p_glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    GLint r = gluBuild2DMipmaps(GL_TEXTURE_2D, GL_RGB, 64, 64, GL_RGB, GL_UNSIGNED_BYTE, tex);
    p_glEnable(GL_TEXTURE_2D);
    p_glColor3f(1, 1, 1);
    p_glBegin(GL_QUADS);
    p_glTexCoord2f(0, 0); p_glVertex3f(-1, -1, 0);
    p_glTexCoord2f(1, 0); p_glVertex3f(1, -1, 0);
    p_glTexCoord2f(1, 1); p_glVertex3f(1, 1, 0);
    p_glTexCoord2f(0, 1); p_glVertex3f(-1, 1, 0);
    p_glEnd();
    p_glDisable(GL_TEXTURE_2D);
    p_glFinish();
    px(W / 2, H / 2, c); px(5, 5, k);
    printf("  gluBuild2DMipmaps returned %d\n", r);
    fails += report("gluBuild2DMipmaps", c[1] > 200 && c[0] < 50, c, k);

    /* 3. gluSphere (glBegin/glVertex3f/glNormal3f from inside GLU). A blue
     * sphere of radius 0.5: centre blue, corner black. */
    reset();
    p_glColor3f(0, 0, 1);
    GLUquadric *q = gluNewQuadric();
    gluSphere(q, 0.5, 24, 12);
    p_glFinish();
    px(W / 2, H / 2, c); px(5, 5, k);
    fails += report("gluSphere", c[2] > 200 && k[2] < 50, c, k);

    p_glXSwapBuffers(d, w);
    return fails ? 1 : 0;
}
