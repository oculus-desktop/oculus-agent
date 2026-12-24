#pragma once
#include <gio/gio.h>

/* Vala 0.56 binds GSubprocessLauncher.spawnv without the const of "const gchar * const *argv", so calling it
 * directly warns on every build. The array is only read; this is the one place that says so. */
static inline GSubprocess *
oculus_agent_spawnv (GSubprocessLauncher *launcher, gchar **argv, GError **error)
{
    return g_subprocess_launcher_spawnv (launcher, (const gchar * const *) argv, error);
}
