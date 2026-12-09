#include <gdk-pixbuf/gdk-pixbuf.h>
int main(int argc,char**argv){
  GdkPixbuf*a=gdk_pixbuf_new_from_file(argv[1],NULL),*b=gdk_pixbuf_new_from_file(argv[2],NULL);
  int w=gdk_pixbuf_get_width(a),h=gdk_pixbuf_get_height(a);
  GdkPixbuf*o=gdk_pixbuf_new(GDK_COLORSPACE_RGB,FALSE,8,2*w+8,h);
  gdk_pixbuf_fill(o,0xffffffff);
  gdk_pixbuf_copy_area(a,0,0,w,h,o,0,0); gdk_pixbuf_copy_area(b,0,0,w,h,o,w+8,0);
  gdk_pixbuf_save(o,argv[3],"png",NULL,NULL); return 0; }
