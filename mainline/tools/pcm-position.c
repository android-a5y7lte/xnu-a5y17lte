// PCM position test: how does the reported playback position (written - delay) move against real time?
#include <alsa/asoundlib.h>
#include <math.h>
#include <stdlib.h>
#include <time.h>
#include <stdio.h>
#include <stdlib.h>
static double now(void){struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return t.tv_sec+t.tv_nsec*1e-9;}
#define MAXS 20000
int main(int argc,char**argv){
 unsigned per=argc>1?atoi(argv[1]):256, np=argc>2?atoi(argv[2]):8; int secs=argc>3?atoi(argv[3]):6; int us=argc>4?atoi(argv[4]):1000;
 snd_pcm_t*h; if(snd_pcm_open(&h,"hw:0,0",SND_PCM_STREAM_PLAYBACK,0)<0){puts("open failed");return 1;}
 snd_pcm_hw_params_t*hp;snd_pcm_hw_params_alloca(&hp);snd_pcm_hw_params_any(h,hp);
 snd_pcm_hw_params_set_access(h,hp,SND_PCM_ACCESS_RW_INTERLEAVED);snd_pcm_hw_params_set_format(h,hp,SND_PCM_FORMAT_S16_LE);
 snd_pcm_hw_params_set_channels(h,hp,2);unsigned r=48000;snd_pcm_hw_params_set_rate_near(h,hp,&r,0);
 snd_pcm_uframes_t p=per;snd_pcm_hw_params_set_period_size_near(h,hp,&p,0);unsigned n=np;snd_pcm_hw_params_set_periods_near(h,hp,&n,0);
 int e=snd_pcm_hw_params(h,hp);if(e<0){printf("hw_params: %s\n",snd_strerror(e));return 1;}
 if(getenv("POKE")){snd_pcm_prepare(h);system(getenv("POKE"));}
 snd_pcm_uframes_t buf;snd_pcm_hw_params_get_buffer_size(hp,&buf);snd_pcm_hw_params_get_period_size(hp,&p,0);
 printf("rate %u period %lu buffer %lu\n",r,(unsigned long)p,(unsigned long)buf);
 snd_pcm_sw_params_t*sp;snd_pcm_sw_params_alloca(&sp);snd_pcm_sw_params_current(h,sp);
 snd_pcm_sw_params_set_start_threshold(h,sp,buf*2);snd_pcm_sw_params_set_avail_min(h,sp,p);snd_pcm_sw_params(h,sp);
 static short tone[8192*2];for(int i=0;i<8192;i++)tone[2*i]=tone[2*i+1]=(short)(3000*sin(i*0.05));
 long written=0;long ph=0;
 // prefill about half the buffer, then start
 long want=buf/2;while(written<want){int k=want-written>2048?2048:want-written;snd_pcm_sframes_t w=snd_pcm_writei(h,tone,k);if(w<0){snd_pcm_recover(h,w,1);continue;}written+=w;}
 snd_pcm_start(h);
 static double T[MAXS],P[MAXS];static long D[MAXS];int m=0;double t0=now();snd_pcm_status_t*st;snd_pcm_status_alloca(&st);long xr=0;
 while(now()-t0<secs&&m<MAXS){
  e=snd_pcm_status(h,st);if(e<0)break;
  snd_pcm_sframes_t delay=snd_pcm_status_get_delay(st);snd_pcm_uframes_t av=snd_pcm_status_get_avail(st);
  if(snd_pcm_status_get_state(st)==SND_PCM_STATE_XRUN){xr++;snd_pcm_prepare(h);snd_pcm_start(h);}
  T[m]=now()-t0;P[m]=written-delay;D[m]=delay;m++;
  while((long)buf-(long)av>=0&&av>=p){snd_pcm_sframes_t w=snd_pcm_writei(h,tone+(ph%4096)*2,p);if(w<0){snd_pcm_recover(h,w,1);break;}written+=w;ph+=w;av-=w;}
  usleep(us);
 }
 snd_pcm_drop(h);snd_pcm_close(h);
 // linear fit played = a*t + b over samples after the first 0.5 s
 int s0=0;while(s0<m&&T[s0]<0.5)s0++;double sx=0,sy=0,sxx=0,sxy=0;int c=m-s0;
 for(int i=s0;i<m;i++){sx+=T[i];sy+=P[i];sxx+=T[i]*T[i];sxy+=T[i]*P[i];}
 double a=(c*sxy-sx*sy)/(c*sxx-sx*sx),b=(sy-a*sx)/c;double mx=0,mn=0;int back=0;long big=0;double lastd=0;int nstep=0;
 for(int i=s0;i<m;i++){double res=P[i]-(a*T[i]+b);if(res>mx)mx=res;if(res<mn)mn=res;if(i>s0){if(P[i]<P[i-1])back++;if(P[i]!=P[i-1])nstep++;}}
 for(int w=0;w<secs;w++){int a=-1,b=-1;for(int i=0;i<m;i++){if(a<0&&T[i]>=w)a=i;if(T[i]<w+1)b=i;}if(a>=0&&b>a)printf("  t=%d..%ds: %.0f frames/s\n",w,w+1,(P[b]-P[a])/(T[b]-T[a]));}
 printf("samples %d, xruns %ld, fitted rate %.1f frames/s (nominal %u), residual %.0f .. %.0f frames, went backwards %d times, position changed in %d of %d samples\n",m,xr,a,r,mn,mx,back,nstep,c);
 // step-size histogram of position changes
 int h1=0,h2=0,h3=0,h4=0;for(int i=s0+1;i<m;i++){long d=(long)(P[i]-P[i-1]);if(d<=0)continue;if(d<=8)h1++;else if(d<=64)h2++;else if(d<=300)h3++;else h4++;}
 printf("step sizes of position changes: <=8: %d, <=64: %d, <=300: %d, >300: %d\n",h1,h2,h3,h4);
 printf("delay min %ld max %ld\n",({long x=1e9;for(int i=s0;i<m;i++)if(D[i]<x)x=D[i];x;}),({long x=-1e9;for(int i=s0;i<m;i++)if(D[i]>x)x=D[i];x;}));
 return 0;}
