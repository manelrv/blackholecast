#include "my_application.h"

#include <flutter_linux/flutter_linux.h>

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;

  // The `blackholecast/window` channel (lib/data/window/
  // method_channel_desktop_window.dart) and the window it drives.
  FlMethodChannel* window_channel;
  GtkWindow* window;

  // The `blackholecast/desktop_open` channel (lib/data/desktop/
  // desktop_open_channel.dart): the files and links of the command line, from
  // this launch and from later ones. What arrives before Dart calls
  // `takePending` waits in pending_open.
  FlMethodChannel* open_channel;
  GPtrArray* pending_open;  // gchar*
  gboolean open_ready;

  // `blackholecast/file_drop` and `blackholecast/file_drop_hover` (lib/data/
  // file_drop/method_channel_file_drop_source.dart): files dragged onto the
  // window, as the macOS window sends them.
  FlMethodChannel* drop_channel;
  FlMethodChannel* drop_hover_channel;
  GPtrArray* pending_drops;  // FlValue*
  gboolean drop_ready;
  gboolean drop_declined;
  gboolean drop_over;
  gint64 next_drop_token;

  // Player-only mode: the size to go back to, and whether the window was
  // maximized before it shrank.
  gboolean player_only;
  gint saved_width;
  gint saved_height;
  gboolean saved_maximized;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Smallest window, like the macOS app: 360x480 of content.
static const gint kMinWidth = 360;
static const gint kMinHeight = 480;

// Player-only minimum (S8): the header row, title, seek bar and transport
// (lib/ui/shell/player_only_view.dart, minWindowWidth / minWindowHeight).
static const gint kPlayerOnlyMinWidth = 320;
static const gint kPlayerOnlyMinHeight = 220;
// The mini window of the player-only mode, like the macOS app: 360x600.
static const gint kPlayerOnlyWidth = 360;
static const gint kPlayerOnlyHeight = 600;

// True on a Wayland session. There the compositor decides the stacking order:
// an app cannot keep itself above other windows.
static gboolean is_wayland() {
  GdkDisplay* display = gdk_display_get_default();
  return display != nullptr &&
         g_str_has_prefix(G_OBJECT_TYPE_NAME(display), "GdkWayland");
}

static gboolean is_fullscreen(GtkWindow* window) {
  GdkWindow* gdk_window = gtk_widget_get_window(GTK_WIDGET(window));
  return gdk_window != nullptr &&
         (gdk_window_get_state(gdk_window) & GDK_WINDOW_STATE_FULLSCREEN) != 0;
}

// Moves the window with the mouse until the button is released (the header
// bar's empty area). The pointer position is where the drag started.
static void start_drag(GtkWindow* window) {
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
  GdkSeat* seat = gdk_display_get_default_seat(display);
  GdkDevice* pointer = gdk_seat_get_pointer(seat);
  gint x = 0;
  gint y = 0;
  gdk_device_get_position(pointer, nullptr, &x, &y);
  gtk_window_begin_move_drag(window, 1, x, y, GDK_CURRENT_TIME);
}

// Opens the compositor's window menu at the pointer (GNOME's has "Always on
// top"), for where the app cannot keep itself above others. On Wayland GDK
// sends xdg_toplevel.show_window_menu, which needs the pointer event that
// asked: the one being handled if there is one, else a button press rebuilt
// from the pointer's position. Returns FALSE when no menu could be shown.
static gboolean show_window_menu(GtkWindow* window) {
  GdkWindow* gdk_window = gtk_widget_get_window(GTK_WIDGET(window));
  if (gdk_window == nullptr) {
    return FALSE;
  }
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
  GdkSeat* seat = gdk_display_get_default_seat(display);
  GdkDevice* pointer = gdk_seat_get_pointer(seat);
  if (pointer == nullptr) {
    return FALSE;
  }
  GdkEvent* current = gtk_get_current_event();
  GdkEvent* event = current;
  if (event == nullptr || (event->type != GDK_BUTTON_PRESS &&
                           event->type != GDK_BUTTON_RELEASE)) {
    gdouble x = 0;
    gdouble y = 0;
    gdk_window_get_device_position_double(gdk_window, pointer, &x, &y, nullptr);
    event = gdk_event_new(GDK_BUTTON_PRESS);
    event->button.window = GDK_WINDOW(g_object_ref(gdk_window));
    event->button.send_event = TRUE;
    event->button.time = GDK_CURRENT_TIME;
    event->button.x = x;
    event->button.y = y;
    event->button.button = 1;
    gdk_event_set_device(event, pointer);
    gdk_event_set_source_device(event, pointer);
  }
  const gboolean shown = gdk_window_show_window_menu(gdk_window, event);
  if (event != current) {
    gdk_event_free(event);
  }
  if (current != nullptr) {
    gdk_event_free(current);
  }
  return shown;
}

static void toggle_maximize(GtkWindow* window) {
  if (gtk_window_is_maximized(window)) {
    gtk_window_unmaximize(window);
  } else {
    gtk_window_maximize(window);
  }
}

static void set_min_size(GtkWindow* window, gint width, gint height) {
  GdkGeometry minimum = {};
  minimum.min_width = width;
  minimum.min_height = height;
  gtk_window_set_geometry_hints(window, nullptr, &minimum, GDK_HINT_MIN_SIZE);
}

static void set_player_only(MyApplication* self, gboolean on) {
  GtkWindow* window = self->window;
  if (on == self->player_only) {
    return;
  }
  self->player_only = on;
  if (on) {
    self->saved_maximized = gtk_window_is_maximized(window);
    gtk_window_get_size(window, &self->saved_width, &self->saved_height);
    if (is_fullscreen(window)) {
      gtk_window_unfullscreen(window);
    }
    if (self->saved_maximized) {
      gtk_window_unmaximize(window);
    }
    set_min_size(window, kPlayerOnlyMinWidth, kPlayerOnlyMinHeight);
    gtk_window_resize(window, kPlayerOnlyWidth, kPlayerOnlyHeight);
  } else {
    set_min_size(window, kMinWidth, kMinHeight);
    gtk_window_resize(window, self->saved_width, self->saved_height);
    if (self->saved_maximized) {
      gtk_window_maximize(window);
    }
  }
}

static FlMethodResponse* success() {
  return FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
}

static FlMethodResponse* bad_args() {
  return FL_METHOD_RESPONSE(
      fl_method_error_response_new("bad-args", "bool expected", nullptr));
}

// The `blackholecast/window` channel: what the macOS app's
// MainFlutterWindow.swift serves, plus the window buttons of our own header
// bar (this window has no native title bar).
static void window_method_cb(FlMethodChannel* channel, FlMethodCall* call,
                             gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  GtkWindow* window = self->window;
  const gchar* method = fl_method_call_get_name(call);
  FlValue* args = fl_method_call_get_args(call);
  const gboolean has_bool =
      args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_BOOL;

  g_autoptr(FlMethodResponse) response = nullptr;
  if (g_strcmp0(method, "setPlayerOnly") == 0) {
    if (!has_bool) {
      response = bad_args();
    } else {
      set_player_only(self, fl_value_get_bool(args));
      response = success();
    }
  } else if (g_strcmp0(method, "setAlwaysOnTop") == 0) {
    if (!has_bool) {
      response = bad_args();
    } else if (is_wayland()) {
      response = FL_METHOD_RESPONSE(fl_method_error_response_new(
          "unsupported", "Keep on top is not available on Wayland", nullptr));
    } else {
      gtk_window_set_keep_above(window, fl_value_get_bool(args));
      response = success();
    }
  } else if (g_strcmp0(method, "keepOnTopSupported") == 0) {
    g_autoptr(FlValue) supported = fl_value_new_bool(!is_wayland());
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(supported));
  } else if (g_strcmp0(method, "showWindowMenu") == 0) {
    g_autoptr(FlValue) shown = fl_value_new_bool(show_window_menu(window));
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(shown));
  } else if (g_strcmp0(method, "startDrag") == 0) {
    start_drag(window);
    response = success();
  } else if (g_strcmp0(method, "zoom") == 0 ||
             g_strcmp0(method, "toggleMaximize") == 0) {
    toggle_maximize(window);
    response = success();
  } else if (g_strcmp0(method, "minimize") == 0) {
    gtk_window_iconify(window);
    response = success();
  } else if (g_strcmp0(method, "toggleFullScreen") == 0) {
    if (is_fullscreen(window)) {
      gtk_window_unfullscreen(window);
    } else {
      gtk_window_fullscreen(window);
    }
    response = success();
  } else if (g_strcmp0(method, "close") == 0) {
    gtk_window_close(window);
    response = success();
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(call, response, nullptr);
}

// Tells the header bar when the window is maximized or restored, to show the
// right button.
static gboolean window_state_cb(GtkWidget* widget, GdkEventWindowState* event,
                                gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if ((event->changed_mask & GDK_WINDOW_STATE_MAXIMIZED) != 0 &&
      self->window_channel != nullptr) {
    g_autoptr(FlValue) maximized = fl_value_new_bool(
        (event->new_window_state & GDK_WINDOW_STATE_MAXIMIZED) != 0);
    fl_method_channel_invoke_method(self->window_channel, "maximized",
                                    maximized, nullptr, nullptr, nullptr);
  }
  return FALSE;
}

// Sets the window icon from data/app_icon.png next to the executable. A
// missing file only means the default icon.
static void set_window_icon(GtkWindow* window) {
  g_autofree gchar* executable = g_file_read_link("/proc/self/exe", nullptr);
  if (executable == nullptr) {
    return;
  }
  g_autofree gchar* directory = g_path_get_dirname(executable);
  g_autofree gchar* icon =
      g_build_filename(directory, "data", "app_icon.png", nullptr);
  g_autoptr(GError) error = nullptr;
  if (!gtk_window_set_icon_from_file(window, icon, &error)) {
    g_warning("Window icon not set: %s", error->message);
  }
}

// Hands one command-line argument (a file path or a link) to Dart, or keeps it
// until Dart asks.
static void deliver_open(MyApplication* self, const gchar* argument) {
  if (self->open_ready && self->open_channel != nullptr) {
    g_autoptr(FlValue) value = fl_value_new_string(argument);
    fl_method_channel_invoke_method(self->open_channel, "open", value, nullptr,
                                    nullptr, nullptr);
  } else {
    g_ptr_array_add(self->pending_open, g_strdup(argument));
  }
}

// `takePending` returns, once, what arrived before Dart was ready and marks
// Dart as listening.
static void open_method_cb(FlMethodChannel* channel, FlMethodCall* call,
                           gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  g_autoptr(FlMethodResponse) response = nullptr;
  if (g_strcmp0(fl_method_call_get_name(call), "takePending") == 0) {
    g_autoptr(FlValue) pending = fl_value_new_list();
    for (guint i = 0; i < self->pending_open->len; i++) {
      fl_value_append_take(
          pending,
          fl_value_new_string(
              static_cast<const gchar*>(g_ptr_array_index(self->pending_open, i))));
    }
    g_ptr_array_set_size(self->pending_open, 0);
    self->open_ready = TRUE;
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(pending));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(call, response, nullptr);
}

// Tells the Files screen when files are dragged over the window (only on a
// change: GTK reports every motion).
static void set_drop_over(MyApplication* self, gboolean over) {
  if (over == self->drop_over || self->drop_hover_channel == nullptr) {
    return;
  }
  self->drop_over = over;
  g_autoptr(FlValue) value = fl_value_new_bool(over);
  fl_method_channel_invoke_method(self->drop_hover_channel, "hover", value,
                                  nullptr, nullptr, nullptr);
}

static gboolean drag_motion_cb(GtkWidget* widget, GdkDragContext* context,
                               gint x, gint y, guint time,
                               gpointer user_data) {
  set_drop_over(MY_APPLICATION(user_data), TRUE);
  // FALSE: GTK's default handling accepts the drag and shows the highlight.
  return FALSE;
}

static void drag_leave_cb(GtkWidget* widget, GdkDragContext* context,
                          guint time, gpointer user_data) {
  set_drop_over(MY_APPLICATION(user_data), FALSE);
}

// The window's drop targets: GTK's URI targets, with the document portal's
// first. gtk_target_list_add_uri_targets (GTK 3.24.37 and later; the GNOME 50
// runtime has 3.24.52) appends text/uri-list, then, when the FileTransfer
// portal is there, application/vnd.portal.filetransfer and
// application/vnd.portal.files (gtk/gtkselection.c). When the source offers
// several, gtk_drag_dest_find_target takes the first target of OUR list that
// the source offers (gtk/gtkdragdest.c), so with the plain order a GTK 4 file
// manager's text/uri-list wins and carries host paths the Flatpak sandbox
// cannot open. Putting the portal targets first makes GTK ask for them, and
// gtk_selection_data_get_uris then returns /run/user/<uid>/doc/... paths. When
// the portal is not there (native install, no portal) the list is just
// text/uri-list, as before.
static void set_uri_drop_targets(GtkWidget* widget) {
  GtkTargetList* uri_targets = gtk_target_list_new(nullptr, 0);
  gtk_target_list_add_uri_targets(uri_targets, 0);
  gint count = 0;
  GtkTargetEntry* table = gtk_target_table_new_from_list(uri_targets, &count);
  GtkTargetList* ordered = gtk_target_list_new(nullptr, 0);
  for (gint i = count - 1; i >= 0; i--) {
    gtk_target_list_add(ordered, gdk_atom_intern(table[i].target, FALSE),
                        table[i].flags, table[i].info);
  }
  gtk_drag_dest_set_target_list(widget, ordered);
  gtk_target_table_free(table, count);
  gtk_target_list_unref(ordered);
  gtk_target_list_unref(uri_targets);
}

// Hands one `drop` payload to Dart, or keeps it until Dart asks.
static void deliver_drop(MyApplication* self, FlValue* drop) {
  if (self->drop_ready) {
    fl_method_channel_invoke_method(self->drop_channel, "drop", drop, nullptr,
                                    nullptr, nullptr);
  } else if (self->pending_drops->len < 32) {
    g_ptr_array_add(self->pending_drops, fl_value_ref(drop));
  }
}

// One drop is one `drop` call with `{files: [{path, token}]}`, the macOS
// window's payload; the files stay where they are, so `release` does nothing
// and the tokens only tell deliveries apart. What cannot be handed over is
// never dropped silently: `unreadable: N` counts the items that did not become
// a local path, and `tooMany: true` (with no files) is a drop over 256 files;
// Dart shows a message for both.
static void drag_data_received_cb(GtkWidget* widget, GdkDragContext* context,
                                  gint x, gint y, GtkSelectionData* data,
                                  guint info, guint time, gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  set_drop_over(self, FALSE);
  if (self->drop_declined || self->drop_channel == nullptr) {
    return;
  }
  g_autoptr(FlValue) drop = fl_value_new_map();
  g_autoptr(FlValue) files = fl_value_new_list();
  // In the Flatpak sandbox the data is the file-transfer portal's key and this
  // call asks the document portal for the files: the paths are then
  // /run/user/<uid>/doc/... (see the targets in my_application_activate).
  // NULL when the portal fails or the data holds no URIs.
  gchar** uris = gtk_selection_data_get_uris(data);
  gint64 unreadable = 0;
  if (uris == nullptr) {
    unreadable = 1;
  } else if (g_strv_length(uris) > 256) {
    // At most 256 files in one drop: a bigger one is refused whole, never cut
    // to the first ones.
    fl_value_set_string_take(drop, "tooMany", fl_value_new_bool(TRUE));
  } else {
    for (guint i = 0; uris[i] != nullptr; i++) {
      // Only a file on this machine: a URI with another host in its authority
      // (file://server/share/a.opml) is not a local path and is not read.
      g_autofree gchar* hostname = nullptr;
      g_autofree gchar* path = g_filename_from_uri(uris[i], &hostname, nullptr);
      if (path == nullptr ||
          (hostname != nullptr &&
           g_ascii_strcasecmp(hostname, "localhost") != 0 &&
           g_strcmp0(hostname, g_get_host_name()) != 0)) {
        unreadable++;
        continue;
      }
      g_autoptr(FlValue) file = fl_value_new_map();
      fl_value_set_string_take(file, "path", fl_value_new_string(path));
      fl_value_set_string_take(file, "token",
                               fl_value_new_int(self->next_drop_token++));
      fl_value_append(files, file);
    }
  }
  g_strfreev(uris);
  if (unreadable > 0) {
    fl_value_set_string_take(drop, "unreadable", fl_value_new_int(unreadable));
  }
  if (fl_value_get_length(files) == 0 && unreadable == 0 &&
      fl_value_lookup_string(drop, "tooMany") == nullptr) {
    return;
  }
  fl_value_set_string(drop, "files", files);
  deliver_drop(self, drop);
}

static void drop_method_cb(FlMethodChannel* channel, FlMethodCall* call,
                           gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(call);
  g_autoptr(FlMethodResponse) response = nullptr;
  if (g_strcmp0(method, "takePending") == 0) {
    g_autoptr(FlValue) pending = fl_value_new_list();
    for (guint i = 0; i < self->pending_drops->len; i++) {
      fl_value_append(pending,
                      static_cast<FlValue*>(g_ptr_array_index(self->pending_drops, i)));
    }
    g_ptr_array_set_size(self->pending_drops, 0);
    self->drop_ready = TRUE;
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(pending));
  } else if (g_strcmp0(method, "unavailable") == 0) {
    // The start-up error screen: nobody will take drops.
    self->drop_declined = TRUE;
    g_ptr_array_set_size(self->pending_drops, 0);
    response = success();
  } else if (g_strcmp0(method, "release") == 0) {
    response = success();
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(call, response, nullptr);
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);

  // One instance (S17): the application is unique, so launching it again
  // sends `activate` here, to the running process. Bring its window to the
  // front (like macOS) instead of creating a second one.
  GList* windows = gtk_application_get_windows(GTK_APPLICATION(application));
  if (windows != nullptr) {
    // No UI text here (the app's strings are localized): the window coming
    // forward is the cue, and the outcome is logged.
    g_message("Launched again: presenting the running window");
    gtk_window_present(GTK_WINDOW(windows->data));
    return;
  }

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  gtk_window_set_default_size(window, 1280, 720);
  set_min_size(window, kMinWidth, kMinHeight);
  set_window_icon(window);

  // Our Flutter header bar is the title bar (client-side decorations): it has
  // the search field, the menu and the window buttons. The GTK title bar is an
  // empty widget with no height, so no system title bar or header bar shows,
  // while GTK keeps drawing the window shadow and the resize edges.
  GtkWidget* empty_title_bar = gtk_fixed_new();
  gtk_widget_show(empty_title_bar);
  gtk_window_set_titlebar(window, empty_title_bar);
  self->window = window;
  g_signal_connect(window, "window-state-event",
                   G_CALLBACK(window_state_cb), self);

  gtk_window_set_title(window, "BlackholeCast");

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  // Skia, not Impeller: Impeller's OpenGL ES backend drew radial gradients
  // as hard-edged discs on a software GL stack (Ubuntu 26.04 VM, Mesa
  // llvmpipe/zink), the player's glow among them; Skia draws them as on
  // macOS. BHC_RENDERER=impeller turns Impeller back on to compare.
  fl_dart_project_set_enable_impeller(
      project, g_strcmp0(g_getenv("BHC_RENDERER"), "impeller") == 0);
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

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->window_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "blackholecast/window", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->window_channel,
                                            window_method_cb, self, nullptr);

  FlBinaryMessenger* messenger =
      fl_engine_get_binary_messenger(fl_view_get_engine(view));
  self->open_channel = fl_method_channel_new(
      messenger, "blackholecast/desktop_open", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->open_channel, open_method_cb,
                                            self, nullptr);

  // Files dropped on the window: GTK walks up from the widget under the
  // pointer, so the window takes the drags of the whole Flutter view.
  self->drop_channel = fl_method_channel_new(
      messenger, "blackholecast/file_drop", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->drop_channel,
                                            drop_method_cb, self, nullptr);
  self->drop_hover_channel = fl_method_channel_new(
      messenger, "blackholecast/file_drop_hover", FL_METHOD_CODEC(codec));
  gtk_drag_dest_set(GTK_WIDGET(window), GTK_DEST_DEFAULT_ALL, nullptr, 0,
                    GDK_ACTION_COPY);
  set_uri_drop_targets(GTK_WIDGET(window));
  g_signal_connect(window, "drag-motion", G_CALLBACK(drag_motion_cb), self);
  g_signal_connect(window, "drag-leave", G_CALLBACK(drag_leave_cb), self);
  g_signal_connect(window, "drag-data-received",
                   G_CALLBACK(drag_data_received_cb), self);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::open: the files and links on the command line, of
// this launch or of a later one forwarded here by GApplication.
static void my_application_open(GApplication* application, GFile** files,
                                gint n_files, const gchar* hint) {
  MyApplication* self = MY_APPLICATION(application);
  // The window first: created on a first launch, presented when it exists.
  g_application_activate(application);
  for (gint i = 0; i < n_files; i++) {
    g_autofree gchar* argument = g_file_is_native(files[i])
                                     ? g_file_get_path(files[i])
                                     : g_file_get_uri(files[i]);
    if (argument != nullptr) {
      deliver_open(self, argument);
    }
  }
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

  if (g_application_get_is_remote(application)) {
    g_message("Another instance is running: asking it to show its window");
  }
  // Files and links on the command line (%U of the .desktop file) are opened
  // by the running instance, this one when it is the first (`open` below);
  // with none this is a plain launch. Arguments become GFiles here so that a
  // relative path means what it meant where the user typed it, not in the
  // running instance's folder.
  g_autoptr(GPtrArray) files = g_ptr_array_new_with_free_func(g_object_unref);
  for (gchar** argument = *arguments + 1; *argument != nullptr; argument++) {
    if ((*argument)[0] != '\0') {
      g_ptr_array_add(files, g_file_new_for_commandline_arg(*argument));
    }
  }
  if (files->len > 0) {
    g_application_open(application, reinterpret_cast<GFile**>(files->pdata),
                       files->len, "");
  } else {
    g_application_activate(application);
  }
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
  g_clear_object(&self->window_channel);
  g_clear_object(&self->open_channel);
  g_clear_object(&self->drop_channel);
  g_clear_object(&self->drop_hover_channel);
  g_clear_pointer(&self->pending_open, g_ptr_array_unref);
  g_clear_pointer(&self->pending_drops, g_ptr_array_unref);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->open = my_application_open;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {
  self->pending_open = g_ptr_array_new_with_free_func(g_free);
  self->pending_drops =
      g_ptr_array_new_with_free_func(reinterpret_cast<GDestroyNotify>(fl_value_unref));
  self->next_drop_token = 1;
}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_HANDLES_OPEN, nullptr));
}
