#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

static GtkWindow* find_preview_window(GtkWindow* main_window) {
  GList* toplevels = gtk_window_list_toplevels();
  GtkWindow* found = nullptr;
  for (GList* l = toplevels; l != nullptr; l = l->next) {
    GtkWindow* candidate = GTK_WINDOW(l->data);
    if (candidate != main_window) {
      found = candidate;
      break;
    }
  }
  g_list_free(toplevels);
  return found;
}

static gboolean preview_on_x11() {
#ifdef GDK_WINDOWING_X11
  return GDK_IS_X11_DISPLAY(gdk_display_get_default());
#else
  return FALSE;
#endif
}

static void report_preview_bounds(GtkWindow* preview) {
  if (!preview_on_x11() ||
      !gtk_widget_get_realized(GTK_WIDGET(preview)) ||
      !gtk_widget_get_visible(GTK_WIDGET(preview))) {
    return;
  }
  FlMethodChannel* channel = FL_METHOD_CHANNEL(
      g_object_get_data(G_OBJECT(preview), "todo-bounds-channel"));
  if (channel == nullptr) {
    return;
  }
  gint x = 0, y = 0, width = 0, height = 0;
  gtk_window_get_position(preview, &x, &y);
  gtk_window_get_size(preview, &width, &height);
  g_autoptr(FlValue) bounds = fl_value_new_map();
  fl_value_set_string_take(bounds, "x", fl_value_new_int(x));
  fl_value_set_string_take(bounds, "y", fl_value_new_int(y));
  fl_value_set_string_take(bounds, "width", fl_value_new_int(width));
  fl_value_set_string_take(bounds, "height", fl_value_new_int(height));
  fl_method_channel_invoke_method(channel, "bounds", bounds, nullptr, nullptr,
                                  nullptr);
}

static gboolean preview_bounds_timeout_cb(gpointer data) {
  GtkWindow* preview = GTK_WINDOW(data);
  g_object_set_data(G_OBJECT(preview), "todo-bounds-timeout",
                    GUINT_TO_POINTER(0));
  report_preview_bounds(preview);
  return G_SOURCE_REMOVE;
}

static gboolean preview_configure_event_cb(GtkWidget* widget,
                                           GdkEventConfigure*,
                                           gpointer) {
  guint timeout_id = GPOINTER_TO_UINT(
      g_object_get_data(G_OBJECT(widget), "todo-bounds-timeout"));
  if (timeout_id != 0) {
    g_source_remove(timeout_id);
  }
  timeout_id = g_timeout_add(500, preview_bounds_timeout_cb, widget);
  g_object_set_data(G_OBJECT(widget), "todo-bounds-timeout",
                    GUINT_TO_POINTER(timeout_id));
  return FALSE;
}

static gboolean preview_delete_event_cb(GtkWidget* widget, GdkEvent*,
                                        gpointer) {
  report_preview_bounds(GTK_WINDOW(widget));
  return FALSE;
}

static void preview_destroy_cb(GtkWidget* widget, gpointer) {
  guint timeout_id = GPOINTER_TO_UINT(
      g_object_get_data(G_OBJECT(widget), "todo-bounds-timeout"));
  if (timeout_id != 0) {
    g_source_remove(timeout_id);
  }
}

static void track_preview_bounds(GtkWindow* preview, FlMethodChannel* channel) {
  if (g_object_get_data(G_OBJECT(preview), "todo-bounds-channel") != nullptr) {
    return;
  }
  g_object_set_data_full(G_OBJECT(preview), "todo-bounds-channel",
                         g_object_ref(channel), g_object_unref);
  g_signal_connect(preview, "configure-event",
                   G_CALLBACK(preview_configure_event_cb), nullptr);
  g_signal_connect(preview, "delete-event",
                   G_CALLBACK(preview_delete_event_cb), nullptr);
  g_signal_connect(preview, "destroy", G_CALLBACK(preview_destroy_cb), nullptr);
}

static void preview_method_call_cb(FlMethodChannel* channel,
                                   FlMethodCall* method_call,
                                   gpointer user_data) {
  GtkWindow* main_window = GTK_WINDOW(user_data);
  g_autoptr(FlMethodResponse) response = nullptr;
  const gchar* method = fl_method_call_get_name(method_call);
  GtkWindow* preview = find_preview_window(main_window);
  if (g_strcmp0(method, "configure") == 0) {
    if (preview != nullptr) {
      FlValue* args = fl_method_call_get_args(method_call);
      if (fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
        FlValue* title_value = fl_value_lookup_string(args, "title");
        if (title_value != nullptr &&
            fl_value_get_type(title_value) == FL_VALUE_TYPE_STRING) {
          gtk_window_set_title(preview, fl_value_get_string(title_value));
        }
        gint width = 640;
        gint height = 480;
        FlValue* width_value = fl_value_lookup_string(args, "width");
        if (width_value != nullptr &&
            fl_value_get_type(width_value) == FL_VALUE_TYPE_INT) {
          width = static_cast<gint>(fl_value_get_int(width_value));
        }
        FlValue* height_value = fl_value_lookup_string(args, "height");
        if (height_value != nullptr &&
            fl_value_get_type(height_value) == FL_VALUE_TYPE_INT) {
          height = static_cast<gint>(fl_value_get_int(height_value));
        }
        gtk_window_resize(preview, width, height);
        FlValue* x_value = fl_value_lookup_string(args, "x");
        FlValue* y_value = fl_value_lookup_string(args, "y");
        if (x_value != nullptr && y_value != nullptr &&
            fl_value_get_type(x_value) == FL_VALUE_TYPE_INT &&
            fl_value_get_type(y_value) == FL_VALUE_TYPE_INT &&
            preview_on_x11()) {
          gtk_window_move(preview, fl_value_get_int(x_value),
                          fl_value_get_int(y_value));
        } else {
          gtk_window_set_position(preview, GTK_WIN_POS_CENTER);
        }
        track_preview_bounds(preview, channel);
      }
    }
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_null()));
  } else if (g_strcmp0(method, "close") == 0) {
    if (preview != nullptr) {
      report_preview_bounds(preview);
      gtk_window_close(preview);
    }
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_null()));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(method_call, response, &error)) {
    g_warning("Failed to respond to preview method call: %s", error->message);
  }
}

static void window_is_active_cb(FlMethodChannel* channel, GtkWindow* window,
                                GParamSpec*) {
  if (gtk_window_is_active(window)) {
    fl_method_channel_invoke_method(channel, "active", nullptr, nullptr,
                                    nullptr, nullptr);
  }
}

static void active_channel_weak_notify(gpointer data, GObject*) {
  g_object_unref(data);
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  // Use a header bar when running in GNOME as this is the common style used
  // by applications and is the setup most users will be using (e.g. Ubuntu
  // desktop).
  // If running on X and not using GNOME then just use a traditional title bar
  // in case the window manager does more exotic layout, e.g. tiling.
  // If running on Wayland assume the header bar will work (may need changing
  // if future cases occur).
  gboolean use_header_bar = TRUE;
#ifdef GDK_WINDOWING_X11
  GdkScreen* screen = gtk_window_get_screen(window);
  if (GDK_IS_X11_SCREEN(screen)) {
    const gchar* wm_name = gdk_x11_screen_get_window_manager_name(screen);
    if (g_strcmp0(wm_name, "GNOME Shell") != 0) {
      use_header_bar = FALSE;
    }
  }
#endif
  if (use_header_bar) {
    GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
    gtk_widget_show(GTK_WIDGET(header_bar));
    gtk_header_bar_set_title(header_bar, "todo");
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
  } else {
    gtk_window_set_title(window, "todo");
  }

  gtk_window_set_default_size(window, 1300, 900);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  g_autoptr(FlStandardMethodCodec) preview_codec = fl_standard_method_codec_new();
  g_autoptr(FlMethodChannel) preview_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "todo/preview_window", FL_METHOD_CODEC(preview_codec));
  fl_method_channel_set_method_call_handler(
      preview_channel, preview_method_call_cb, g_object_ref(window),
      g_object_unref);

  g_autoptr(FlStandardMethodCodec) active_codec = fl_standard_method_codec_new();
  FlMethodChannel* active_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "todo/app_active", FL_METHOD_CODEC(active_codec));
  g_signal_connect_swapped(window, "notify::is-active",
                           G_CALLBACK(window_is_active_cb), active_channel);
  g_object_weak_ref(G_OBJECT(window), active_channel_weak_notify,
                    active_channel);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
