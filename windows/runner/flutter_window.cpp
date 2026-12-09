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
        } else if (call.method_name() == "fixar") {
          bool ligar = false;
          if (const auto* mapa =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            auto it = mapa->find(flutter::EncodableValue("ligar"));
            if (it != mapa->end()) {
              if (const auto* v = std::get_if<bool>(&it->second)) ligar = *v;
            }
          }
          Fixar(ligar);
          result->Success(flutter::EncodableValue(fixada_ == ligar));
        } else if (call.method_name() == "areaClicavel") {
          if (const auto* mapa =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            auto numero = [mapa](const char* chave) {
              auto it = mapa->find(flutter::EncodableValue(chave));
              if (it == mapa->end()) return 0.0;
              const auto* v = std::get_if<double>(&it->second);
              return v != nullptr ? *v : 0.0;
            };
            const double x = numero("x"), y = numero("y");
            area_clicavel_ = {static_cast<LONG>(x), static_cast<LONG>(y),
                              static_cast<LONG>(x + numero("largura")),
                              static_cast<LONG>(y + numero("altura"))};
          }
          result->Success();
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
    Fixar(false);
    SetWindowPos(hwnd, HWND_NOTOPMOST, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_SHOWWINDOW);
    SetWindowPlacement(hwnd, &antes_);
  }
  flutuando_ = ligar;
}

// Id do relógio que confere onde está o mouse com a janela fixada.
static constexpr UINT_PTR kRelogioFixada = 0x7DA4;

// Fixar: a janela inteira fica meio transparente (janela "layered") e sem
// barra de título; o mouse atravessa ela (WS_EX_TRANSPARENT), menos quando
// está em cima do botão de desfixar. O Windows não deixa uma janela pegar
// cliques só numa parte e passar o resto para outro programa, por isso um
// relógio curto liga e desliga o "atravessar" conforme o mouse anda.
void FlutterWindow::Fixar(bool ligar) {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr || ligar == fixada_) return;
  if (ligar && !flutuando_) return;
  const LONG_PTR ex = GetWindowLongPtr(hwnd, GWL_EXSTYLE);
  if (ligar) {
    RECT r;
    GetWindowRect(hwnd, &r);
    estilo_antes_ = static_cast<LONG>(GetWindowLongPtr(hwnd, GWL_STYLE));
    SetWindowLongPtr(hwnd, GWL_STYLE,
                     estilo_antes_ & ~(WS_CAPTION | WS_THICKFRAME));
    SetWindowLongPtr(hwnd, GWL_EXSTYLE, ex | WS_EX_LAYERED | WS_EX_TRANSPARENT);
    SetLayeredWindowAttributes(hwnd, 0, 150, LWA_ALPHA);
    area_clicavel_ = {0, 0, 0, 0};
    SetWindowPos(hwnd, HWND_TOPMOST, r.left, r.top, r.right - r.left,
                 r.bottom - r.top, SWP_FRAMECHANGED | SWP_NOACTIVATE);
    SetTimer(hwnd, kRelogioFixada, 50, nullptr);
  } else {
    KillTimer(hwnd, kRelogioFixada);
    SetWindowLongPtr(hwnd, GWL_EXSTYLE,
                     ex & ~(WS_EX_LAYERED | WS_EX_TRANSPARENT));
    if (estilo_antes_ != 0) SetWindowLongPtr(hwnd, GWL_STYLE, estilo_antes_);
    SetWindowPos(hwnd, HWND_TOPMOST, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_FRAMECHANGED);
    RedrawWindow(hwnd, nullptr, nullptr,
                 RDW_ERASE | RDW_INVALIDATE | RDW_FRAME | RDW_ALLCHILDREN);
  }
  fixada_ = ligar;
}

void FlutterWindow::AtualizarAtravessar() {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr || !fixada_) return;
  POINT p;
  if (!GetCursorPos(&p)) return;
  // A área vem em pixels lógicos a partir do canto da parte desenhada pelo
  // Flutter (sem barra de título, é a janela toda).
  ScreenToClient(hwnd, &p);
  const double escala = FlutterDesktopGetDpiForHWND(hwnd) / 96.0;
  const RECT& a = area_clicavel_;
  const bool no_botao = a.right > a.left && p.x >= a.left * escala &&
                        p.x < a.right * escala && p.y >= a.top * escala &&
                        p.y < a.bottom * escala;
  const LONG_PTR ex = GetWindowLongPtr(hwnd, GWL_EXSTYLE);
  const LONG_PTR novo =
      no_botao ? (ex & ~WS_EX_TRANSPARENT) : (ex | WS_EX_TRANSPARENT);
  if (novo != ex) SetWindowLongPtr(hwnd, GWL_EXSTYLE, novo);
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
  if (message == WM_TIMER && wparam == kRelogioFixada) {
    AtualizarAtravessar();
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
