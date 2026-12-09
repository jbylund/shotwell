#include <glib.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <dirent.h>
#include <fcntl.h>
#include <unistd.h>
#include <time.h>
#include <xxhash.h>
static double now(void){struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return t.tv_sec+t.tv_nsec*1e-9;}
#define CHUNK (64*1024)
static char *names[8000]; static int n;
static int cmp(const void*a,const void*b){return strcmp(*(char**)a,*(char**)b);}
static double pass(const char *dir,int mode,long *bytes_out){
  unsigned char *buf=malloc(CHUNK); double t0=now(); long total=0;
  for(int i=0;i<n;i++){
    char path[512]; snprintf(path,sizeof path,"%s/%s",dir,names[i]);
    int fd=open(path,O_RDONLY); if(fd<0) continue;
    GChecksum *md5=NULL; XXH3_state_t *s3=NULL; XXH64_state_t *s64=NULL;
    if(mode==1) md5=g_checksum_new(G_CHECKSUM_MD5);
    if(mode==2||mode==3){ s3=XXH3_createState(); if(mode==2) XXH3_64bits_reset(s3); else XXH3_128bits_reset(s3);}
    if(mode==4){ s64=XXH64_createState(); XXH64_reset(s64,0);}
    ssize_t r;
    while((r=read(fd,buf,CHUNK))>0){
      total+=r;
      if(mode==1) g_checksum_update(md5,buf,r);
      else if(mode==2) XXH3_64bits_update(s3,buf,r);
      else if(mode==3) XXH3_128bits_update(s3,buf,r);
      else if(mode==4) XXH64_update(s64,buf,r);
    }
    volatile unsigned long long sink=0;
    if(mode==1){ sink=(unsigned long long)(size_t)g_checksum_get_string(md5); g_checksum_free(md5);}
    if(mode==2){ sink=XXH3_64bits_digest(s3); XXH3_freeState(s3);}
    if(mode==3){ XXH128_hash_t h=XXH3_128bits_digest(s3); sink=h.low64; XXH3_freeState(s3);}
    if(mode==4){ sink=XXH64_digest(s64); XXH64_freeState(s64);}
    (void)sink; close(fd);
  }
  *bytes_out=total; free(buf); return now()-t0;
}
int main(int argc,char**argv){
  const char *dir=argv[1]; DIR *d=opendir(dir); struct dirent *e;
  while((e=readdir(d))&&n<8000) if(e->d_name[0]!='.') names[n++]=strdup(e->d_name);
  closedir(d); qsort(names,n,sizeof(char*),cmp);
  long bytes; pass(dir,0,&bytes);   // warm the page cache
  const char *label[]={"read only (64 KB reads)","MD5 (GLib GChecksum, as md5_file)","XXH3 64-bit (streaming)","XXH3 128-bit (streaming)","XXH64 (streaming)"};
  printf("%d files, %.2f GB\n",n,bytes/1e9);
  for(int m=0;m<5;m++){ double best=1e9; for(int k=0;k<3;k++){ double t=pass(dir,m,&bytes); if(t<best) best=t;} printf("%-36s %6.2f s  %7.0f MB/s\n",label[m],best,bytes/1e6/best); }
  return 0;
}
