#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <memory>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Canal "tdah/janela": janela flutuante do pomodoro e alarme.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> janela_;

  // Janela pequena e sempre por cima (cronômetro do pomodoro).
  bool flutuando_ = false;

  // Minimizar ou fechar vira janela flutuante (pomodoro correndo).
  bool flutuar_ao_sair_ = false;

  // Lugar e tamanho de antes de flutuar, para voltar igual.
  WINDOWPLACEMENT antes_ = {sizeof(WINDOWPLACEMENT)};

  // Fixada: meio transparente e o mouse atravessa, menos na área do botão
  // de desfixar (pixels lógicos dentro da janela).
  bool fixada_ = false;
  RECT area_clicavel_ = {0, 0, 0, 0};
  LONG estilo_antes_ = 0;

  void Flutuar(bool ligar);
  void Fixar(bool ligar);
  // Liga ou desliga o "atravessar" conforme o mouse está no botão.
  void AtualizarAtravessar();
  void TrazerParaFrente();
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
