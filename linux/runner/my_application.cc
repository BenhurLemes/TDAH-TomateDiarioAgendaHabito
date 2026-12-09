#include "my_application.h"

#include <flutter_linux/flutter_linux.h>

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  // Aberto com --bandeja (ao ligar o computador): começa só com o ícone na
  // bandeja, sem mostrar a janela.
  gboolean start_hidden;
  // Canal "tdah/janela": janela flutuante do pomodoro e alarme.
  FlMethodChannel* janela;
  GtkWindow* window;
  // Janela pequena e sempre por cima (cronômetro do pomodoro), e como ela
  // estava antes, para voltar igual.
  gboolean flutuando;
  // Minimizar ou fechar vira janela flutuante (pomodoro correndo).
  gboolean flutuar_ao_sair;
  gboolean antes_maximizada;
  // Fixada: fundo transparente e o mouse atravessa, menos no botão de
  // desfixar.
  gboolean fixada;
  FlView* view;
  gint antes_x, antes_y, antes_largura, antes_altura;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  if (self->start_hidden) return;
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Só a área do botão de desfixar recebe cliques; o resto passa para o que
// está atrás (região de entrada da janela; vale no X11 e no Wayland).
static void area_clicavel(MyApplication* self, const cairo_rectangle_int_t* r) {
  GdkWindow* gdk =
      self->window != nullptr ? gtk_widget_get_window(GTK_WIDGET(self->window))
                              : nullptr;
  if (gdk == nullptr) return;
  if (r == nullptr) {
    gdk_window_input_shape_combine_region(gdk, nullptr, 0, 0);
    return;
  }
  cairo_region_t* regiao = cairo_region_create_rectangle(r);
  gdk_window_input_shape_combine_region(gdk, regiao, 0, 0);
  cairo_region_destroy(regiao);
}

// Fixar: a janela perde a moldura, o fundo fica transparente (o Flutter
// pinta o cronômetro meio transparente por cima) e o mouse atravessa ela.
static void fixar(MyApplication* self, gboolean ligar) {
  GtkWindow* w = self->window;
  if (w == nullptr || ligar == self->fixada) return;
  if (ligar && !self->flutuando) return;
  GdkRGBA fundo;
  gdk_rgba_parse(&fundo, ligar ? "rgba(0,0,0,0)" : "#000000");
  if (self->view != nullptr) {
    fl_view_set_background_color(self->view, &fundo);
    gtk_widget_queue_draw(GTK_WIDGET(self->view));
  }
  gtk_window_set_decorated(w, !ligar);
  if (ligar) {
    // Nada clicável até o Flutter dizer onde ficou o botão.
    cairo_rectangle_int_t nada = {0, 0, 0, 0};
    area_clicavel(self, &nada);
  } else {
    area_clicavel(self, nullptr);
  }
  self->fixada = ligar;
}

// Cronômetro flutuante: janela pequena e sempre por cima das outras. No
// Wayland o app não escolhe o lugar nem pode se pôr por cima sozinho: aí o
// "manter acima" fica pelo menu da janela (Alt+F3 no KDE).
static void flutuar(MyApplication* self, gboolean ligar) {
  GtkWindow* w = self->window;
  if (w == nullptr || ligar == self->flutuando) return;
  if (ligar) {
    self->antes_maximizada = gtk_window_is_maximized(w);
    if (self->antes_maximizada) gtk_window_unmaximize(w);
    gtk_window_get_position(w, &self->antes_x, &self->antes_y);
    gtk_window_get_size(w, &self->antes_largura, &self->antes_altura);
    gtk_window_set_keep_above(w, TRUE);
    gtk_window_resize(w, 300, 190);
    GdkWindow* gdk = gtk_widget_get_window(GTK_WIDGET(w));
    if (gdk != nullptr) {
      GdkMonitor* monitor = gdk_display_get_monitor_at_window(
          gdk_window_get_display(gdk), gdk);
      if (monitor != nullptr) {
        GdkRectangle area;
        gdk_monitor_get_workarea(monitor, &area);
        gtk_window_move(w, area.x + area.width - 300 - 16,
                        area.y + area.height - 190 - 16);
      }
    }
  } else {
    fixar(self, FALSE);
    gtk_window_set_keep_above(w, FALSE);
    gtk_window_resize(w, self->antes_largura, self->antes_altura);
    gtk_window_move(w, self->antes_x, self->antes_y);
    if (self->antes_maximizada) gtk_window_maximize(w);
  }
  self->flutuando = ligar;
}

static void janela_cb(FlMethodChannel* channel, FlMethodCall* call,
                      gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* metodo = fl_method_call_get_name(call);
  if (g_strcmp0(metodo, "flutuar") == 0) {
    FlValue* args = fl_method_call_get_args(call);
    gboolean ligar = args != nullptr &&
                     fl_value_get_type(args) == FL_VALUE_TYPE_BOOL &&
                     fl_value_get_bool(args);
    flutuar(self, ligar);
    g_autoptr(FlValue) ok = fl_value_new_bool(TRUE);
    fl_method_call_respond_success(call, ok, nullptr);
  } else if (g_strcmp0(metodo, "fixar") == 0) {
    FlValue* args = fl_method_call_get_args(call);
    FlValue* v = args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP
                     ? fl_value_lookup_string(args, "ligar")
                     : nullptr;
    gboolean ligar = v != nullptr && fl_value_get_type(v) == FL_VALUE_TYPE_BOOL &&
                     fl_value_get_bool(v);
    fixar(self, ligar);
    g_autoptr(FlValue) ok = fl_value_new_bool(self->fixada == ligar);
    fl_method_call_respond_success(call, ok, nullptr);
  } else if (g_strcmp0(metodo, "areaClicavel") == 0) {
    FlValue* args = fl_method_call_get_args(call);
    if (self->fixada && args != nullptr &&
        fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      auto numero = [args](const char* chave) {
        FlValue* v = fl_value_lookup_string(args, chave);
        return v != nullptr && fl_value_get_type(v) == FL_VALUE_TYPE_FLOAT
                   ? fl_value_get_float(v)
                   : 0.0;
      };
      cairo_rectangle_int_t r = {
          static_cast<int>(numero("x")), static_cast<int>(numero("y")),
          static_cast<int>(numero("largura") + 0.5),
          static_cast<int>(numero("altura") + 0.5)};
      area_clicavel(self, &r);
    }
    fl_method_call_respond_success(call, nullptr, nullptr);
  } else if (g_strcmp0(metodo, "flutuarAoSair") == 0) {
    FlValue* args = fl_method_call_get_args(call);
    self->flutuar_ao_sair = args != nullptr &&
                            fl_value_get_type(args) == FL_VALUE_TYPE_BOOL &&
                            fl_value_get_bool(args);
    fl_method_call_respond_success(call, nullptr, nullptr);
  } else if (g_strcmp0(metodo, "trazerParaFrente") == 0) {
    // Alarme: mostra a janela (mesmo escondida na bandeja) e pede atenção.
    if (self->window != nullptr) {
      gtk_widget_show(GTK_WIDGET(self->window));
      gtk_window_deiconify(self->window);
      gtk_window_present(self->window);
      gtk_window_set_urgency_hint(self->window, TRUE);
    }
    fl_method_call_respond_success(call, nullptr, nullptr);
  } else {
    fl_method_call_respond_not_implemented(call, nullptr);
  }
}

// Flutua no lugar de sumir e avisa o Dart para mostrar só o cronômetro.
static void flutuar_ao_sair(MyApplication* self) {
  flutuar(self, TRUE);
  fl_method_channel_invoke_method(self->janela, "flutuou", nullptr, nullptr,
                                  nullptr, nullptr);
}

// Fechar a janela com o pomodoro correndo: vira a janela flutuante (antes
// da bandeja, que esconderia a janela).
static gboolean delete_cb(GtkWidget* widget, GdkEvent* event,
                          gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (!self->flutuar_ao_sair || self->flutuando) return FALSE;
  flutuar_ao_sair(self);
  return TRUE;
}

// Depois de minimizar: mostra de novo (no Wayland só esconder e mostrar
// traz a janela de volta) e flutua.
static gboolean voltar_flutuando(gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  GtkWindow* w = self->window;
  if (w != nullptr) {
    gtk_window_deiconify(w);
    gtk_widget_hide(GTK_WIDGET(w));
    gtk_widget_show(GTK_WIDGET(w));
    flutuar_ao_sair(self);
    gtk_window_present(w);
  }
  return G_SOURCE_REMOVE;
}

static gboolean state_cb(GtkWidget* widget, GdkEventWindowState* event,
                         gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (self->flutuar_ao_sair && !self->flutuando &&
      (event->changed_mask & GDK_WINDOW_STATE_ICONIFIED) &&
      (event->new_window_state & GDK_WINDOW_STATE_ICONIFIED)) {
    g_idle_add(voltar_flutuando, self);
  }
  return FALSE;
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);

  // Só um app por vez: abrir de novo (pelo menu) enquanto ele está na
  // bandeja só traz a janela de volta, em vez de abrir um segundo app.
  GList* windows = gtk_application_get_windows(GTK_APPLICATION(application));
  if (windows != nullptr) {
    self->start_hidden = FALSE;
    gtk_window_present(GTK_WINDOW(windows->data));
    return;
  }

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  gtk_window_set_default_size(window, 1280, 720);

  // If you want to use a header bar, uncomment the following lines.
  // Header bars are commonly used in GNOME based desktop environments and
  // allow additional widgets to be added to the title bar.
  // See https://docs.gtk.org/gtk3/class.HeaderBar.html
  // GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
  // gtk_widget_show(GTK_WIDGET(header_bar));
  // gtk_header_bar_set_show_close_button(header_bar, TRUE);
  // gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));

  gtk_window_set_title(window, "TDAH");

  // Ícone da janela: vem dos assets do Flutter, ao lado do executável
  // (data/flutter_assets/assets/icon/icone.png).
  g_autofree gchar* exe_path = g_file_read_link("/proc/self/exe", nullptr);
  if (exe_path != nullptr) {
    g_autofree gchar* exe_dir = g_path_get_dirname(exe_path);
    g_autofree gchar* icon_path =
        g_build_filename(exe_dir, "data", "flutter_assets", "assets", "icon",
                         "icone.png", nullptr);
    gtk_window_set_icon_from_file(window, icon_path, nullptr);
  }

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  // Fundo com transparência (para a janelinha fixada do pomodoro): a janela
  // não pinta o próprio fundo e usa cores com alfa quando a tela permite.
  GdkScreen* tela = gtk_window_get_screen(window);
  GdkVisual* rgba = tela != nullptr ? gdk_screen_get_rgba_visual(tela) : nullptr;
  if (rgba != nullptr) gtk_widget_set_visual(GTK_WIDGET(window), rgba);
  gtk_widget_set_app_paintable(GTK_WIDGET(window), TRUE);

  FlView* view = fl_view_new(project);
  self->view = view;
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

  self->window = window;
  g_signal_connect(window, "delete-event", G_CALLBACK(delete_cb), self);
  g_signal_connect(window, "window-state-event", G_CALLBACK(state_cb), self);
  // O pedido de atenção do alarme sai quando a janela recebe o foco.
  g_signal_connect(window, "focus-in-event",
                   G_CALLBACK(+[](GtkWidget* w, GdkEvent*, gpointer) {
                     gtk_window_set_urgency_hint(GTK_WINDOW(w), FALSE);
                     return FALSE;
                   }),
                   nullptr);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->janela = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)), "tdah/janela",
      FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->janela, janela_cb, self,
                                            nullptr);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);
  for (char** arg = self->dart_entrypoint_arguments; *arg != nullptr; arg++) {
    if (g_strcmp0(*arg, "--bandeja") == 0) self->start_hidden = TRUE;
  }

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
  g_clear_object(&self->janela);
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
                                     G_APPLICATION_DEFAULT_FLAGS, nullptr));
}
