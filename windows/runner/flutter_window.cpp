#include "flutter_window.h"

#include <optional>

#include "flutter/generated_plugin_registrant.h"

#include <flutter_windows.h>

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  janela_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "tdah/janela",
      &flutter::StandardMethodCodec::GetInstance());
  janela_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "flutuar") {
          const auto* ligar = std::get_if<bool>(call.arguments());
          Flutuar(ligar != nullptr && *ligar);
          result->Success(flutter::EncodableValue(true));
        } else if (call.method_name() == "flutuarAoSair") {
          const auto* ligar = std::get_if<bool>(call.arguments());
          flutuar_ao_sair_ = ligar != nullptr && *ligar;
          result->Success();
        } else if (call.method_name() == "trazerParaFrente") {
          TrazerParaFrente();
          result->Success();
        } else {
          result->NotImplemented();
        }
      });

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

// Cronômetro flutuante: a janela fica pequena, no canto de baixo à direita
// da tela, e sempre por cima das outras. Ao voltar, retoma o lugar e o
// tamanho de antes (inclusive maximizada).
void FlutterWindow::Flutuar(bool ligar) {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr || ligar == flutuando_) return;
  if (ligar) {
    antes_.length = sizeof(WINDOWPLACEMENT);
    GetWindowPlacement(hwnd, &antes_);
    if (IsZoomed(hwnd) || IsIconic(hwnd)) ShowWindow(hwnd, SW_RESTORE);
    const double escala = FlutterDesktopGetDpiForHWND(hwnd) / 96.0;
    const int largura = static_cast<int>(300 * escala);
    const int altura = static_cast<int>(190 * escala);
    MONITORINFO mi = {sizeof(MONITORINFO)};
    GetMonitorInfo(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST), &mi);
    const int margem = static_cast<int>(16 * escala);
    const int x = mi.rcWork.right - largura - margem;
    const int y = mi.rcWork.bottom - altura - margem;
    SetWindowPos(hwnd, HWND_TOPMOST, x, y, largura, altura, SWP_SHOWWINDOW);
  } else {
    SetWindowPos(hwnd, HWND_NOTOPMOST, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_SHOWWINDOW);
    SetWindowPlacement(hwnd, &antes_);
  }
  flutuando_ = ligar;
}

// Alarme: traz a janela para a frente (mesmo minimizada).
void FlutterWindow::TrazerParaFrente() {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr) return;
  if (IsIconic(hwnd)) ShowWindow(hwnd, SW_RESTORE);
  ShowWindow(hwnd, SW_SHOW);
  // O Windows só deixa roubar o foco em certas condições; ficar por cima um
  // instante garante que a janela apareça.
  if (!flutuando_) {
    SetWindowPos(hwnd, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE);
    SetWindowPos(hwnd, HWND_NOTOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE);
  }
  SetForegroundWindow(hwnd);
  FLASHWINFO piscar = {sizeof(FLASHWINFO), hwnd, FLASHW_TRAY | FLASHW_TIMERNOFG,
                       5, 0};
  FlashWindowEx(&piscar);
}

void FlutterWindow::OnDestroy() {
  janela_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Pomodoro correndo: minimizar ou fechar deixa o cronômetro flutuando em
  // vez de sumir com a janela.
  if (flutuar_ao_sair_ && !flutuando_ &&
      ((message == WM_SYSCOMMAND && (wparam & 0xFFF0) == SC_MINIMIZE) ||
       message == WM_CLOSE)) {
    Flutuar(true);
    if (janela_) janela_->InvokeMethod("flutuou", nullptr);
    return 0;
  }
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
