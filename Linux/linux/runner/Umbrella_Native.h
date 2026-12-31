#ifndef RUNNER_UMBRELLA_NATIVE_H_
#define RUNNER_UMBRELLA_NATIVE_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

void umbrella_native_register(FlView* view, GtkWindow* window,
                              char** dart_arguments);

#endif
