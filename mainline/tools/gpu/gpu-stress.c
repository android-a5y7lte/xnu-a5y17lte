// Headless EGL + GLES2 test on the first render device: draw a triangle into an FBO many times, read pixels back.
#define EGL_EGLEXT_PROTOTYPES
#define GL_GLEXT_PROTOTYPES
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES2/gl2.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

static double now(void){struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return t.tv_sec+t.tv_nsec*1e-9;}
static GLuint sh(GLenum t,const char*s){GLuint h=glCreateShader(t);glShaderSource(h,1,&s,0);glCompileShader(h);GLint ok;glGetShaderiv(h,GL_COMPILE_STATUS,&ok);if(!ok){char l[512];glGetShaderInfoLog(h,512,0,l);fprintf(stderr,"shader: %s\n",l);exit(1);}return h;}
int main(int argc,char**argv){
  int n = argc>1?atoi(argv[1]):50; int W = argc>2?atoi(argv[2]):512; int H = argc>3?atoi(argv[3]):512; int fin = argc>4?atoi(argv[4]):0;
  EGLDisplay d = eglGetPlatformDisplay(EGL_PLATFORM_SURFACELESS_MESA, EGL_DEFAULT_DISPLAY, NULL);
  if(d==EGL_NO_DISPLAY){fprintf(stderr,"no display\n");return 1;}
  EGLint maj,min; if(!eglInitialize(d,&maj,&min)){fprintf(stderr,"eglInitialize failed 0x%x\n",eglGetError());return 1;}
  eglBindAPI(EGL_OPENGL_ES_API);
  EGLint ca[]={EGL_CONTEXT_CLIENT_VERSION,2,EGL_NONE};
  EGLContext c=eglCreateContext(d,EGL_NO_CONFIG_KHR,EGL_NO_CONTEXT,ca);
  if(c==EGL_NO_CONTEXT){fprintf(stderr,"ctx failed 0x%x\n",eglGetError());return 1;}
  if(!eglMakeCurrent(d,EGL_NO_SURFACE,EGL_NO_SURFACE,c)){fprintf(stderr,"makecurrent failed 0x%x\n",eglGetError());return 1;}
  printf("GL_RENDERER: %s\nGL_VERSION: %s\n",glGetString(GL_RENDERER),glGetString(GL_VERSION));
  GLuint tex,fb; glGenTextures(1,&tex);glBindTexture(GL_TEXTURE_2D,tex);
  glTexImage2D(GL_TEXTURE_2D,0,GL_RGBA,W,H,0,GL_RGBA,GL_UNSIGNED_BYTE,0);
  glGenFramebuffers(1,&fb);glBindFramebuffer(GL_FRAMEBUFFER,fb);glFramebufferTexture2D(GL_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_2D,tex,0);
  if(glCheckFramebufferStatus(GL_FRAMEBUFFER)!=GL_FRAMEBUFFER_COMPLETE){fprintf(stderr,"fbo incomplete\n");return 1;}
  GLuint p=glCreateProgram();
  glAttachShader(p,sh(GL_VERTEX_SHADER,"attribute vec2 v; void main(){gl_Position=vec4(v,0.,1.);}"));
  glAttachShader(p,sh(GL_FRAGMENT_SHADER,"precision mediump float; uniform float t; void main(){gl_FragColor=vec4(1.,0.5,t,1.);}"));
  glLinkProgram(p);glUseProgram(p);
  float tri[]={-1,-1, 3,-1, -1,3}; glEnableVertexAttribArray(0);glVertexAttribPointer(0,2,GL_FLOAT,0,0,tri);
  glViewport(0,0,W,H); GLint tl=glGetUniformLocation(p,"t");
  double t0=now();
  for(int i=0;i<n;i++){glUniform1f(tl,(i%2)?1.f:0.f);glClearColor(0,0,0,1);glClear(GL_COLOR_BUFFER_BIT);glDrawArrays(GL_TRIANGLES,0,3); if(fin) glFinish();}
  glFinish();
  double t1=now();
  unsigned char px[4]; glReadPixels(W/2,H/2,1,1,GL_RGBA,GL_UNSIGNED_BYTE,px);
  printf("%d full-screen draws of %dx%d in %.3f s (%.1f ms each); centre pixel = %d %d %d %d (expect 255 128 %d 255)\n",n,W,H,t1-t0,(t1-t0)*1000/n,px[0],px[1],px[2],px[3],((n-1)%2)?255:0);
  return (px[0]==255 && px[1]>=127 && px[1]<=128)?0:2;
}
