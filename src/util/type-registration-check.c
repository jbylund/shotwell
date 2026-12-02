/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

/* The check of the rule of TypeRegistration.register_types_used_by_threads(), in -Dbenchmark builds only.
 * The executable is linked with -Wl,--wrap=g_type_register_fundamental, so every registration of a class
 * that has no base class, in the code of Shotwell, comes here first. A registration on a thread that is not
 * the main thread stops the process with the name of the class: two of them at the same moment can get the
 * same type id and hang, and a class that a thread uses first must be in the list. */

#include <glib-object.h>

GType __real_g_type_register_fundamental (GType type_id, const gchar *type_name, const GTypeInfo *info,
                                          const GTypeFundamentalInfo *finfo, GTypeFlags flags);

static GThread *main_thread = NULL;

void
type_registration_check_set_main_thread (void)
{
    main_thread = g_thread_self ();
}

GType
__wrap_g_type_register_fundamental (GType type_id, const gchar *type_name, const GTypeInfo *info,
                                    const GTypeFundamentalInfo *finfo, GTypeFlags flags)
{
    if (main_thread != NULL && g_thread_self () != main_thread)
        g_error ("The class %s is registered on a thread that is not the main thread: add it to "
                 "TypeRegistration.register_types_used_by_threads()", type_name);

    return __real_g_type_register_fundamental (type_id, type_name, info, finfo, flags);
}
