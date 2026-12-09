#include <gdk-pixbuf/gdk-pixbuf.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
int main(void){ char a[1024],b[1024];
  while(scanf("%1023s %1023s",a,b)==2){
    GdkPixbuf*x=gdk_pixbuf_new_from_file(a,NULL),*y=gdk_pixbuf_new_from_file(b,NULL);
    if(!x||!y){printf("ERR\n");continue;}
    int wx=gdk_pixbuf_get_width(x),hx=gdk_pixbuf_get_height(x),wy=gdk_pixbuf_get_width(y),hy=gdk_pixbuf_get_height(y);
    if(wx!=wy||hx!=hy){printf("DIM %d %d %d %d\n",wx,hx,wy,hy);continue;}
    int n=gdk_pixbuf_get_n_channels(x),rx=gdk_pixbuf_get_rowstride(x),ry=gdk_pixbuf_get_rowstride(y);
    guchar*px=gdk_pixbuf_get_pixels(x),*py=gdk_pixbuf_get_pixels(y); double sum=0;int mx=0;
    for(int r=0;r<hx;r++)for(int c=0;c<wx*n;c++){int d=abs(px[r*rx+c]-py[r*ry+c]);sum+=d;if(d>mx)mx=d;}
    printf("OK %d %d %.3f %d\n",wx,hx,sum/((double)wx*hx*n),mx);
    g_object_unref(x);g_object_unref(y);}
}
