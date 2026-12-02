#define _GNU_SOURCE
#include <dlfcn.h>
#include <glib-object.h>
#include <stdio.h>
#include <unistd.h>
#include <sys/syscall.h>

GType g_type_register_fundamental (GType type_id, const gchar *type_name, const GTypeInfo *info,
                                   const GTypeFundamentalInfo *finfo, GTypeFlags flags)
{
    static GType (*real)(GType, const gchar *, const GTypeInfo *, const GTypeFundamentalInfo *, GTypeFlags);
    if (!real)
        real = dlsym (RTLD_NEXT, "g_type_register_fundamental");
    GType r = real (type_id, type_name, info, finfo, flags);
    const char *path = getenv ("SHIM_LOG");
    if (path) {
        FILE *f = fopen (path, "a");
        if (f) {
            long tid = syscall (SYS_gettid);
            fprintf (f, "%d %s %s %s\n", (int) getpid (), tid == getpid () ? "main" : "thread", type_name, r == 0 ? "FAILED" : "ok");
            fclose (f);
        }
    }
    return r;
}
