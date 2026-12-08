import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'pomodoro_controller.dart';

/// Janela flutuante do cronômetro ("picture-in-picture") e o que o alarme
/// precisa da janela do app.
///
/// - Android: picture-in-picture do sistema (janelinha por cima dos outros
///   apps). Dá para entrar pelo botão ou sozinho ao sair do app
///   ([setAutoEnter]). Para voltar, toca na janelinha e no ícone de abrir.
/// - Windows e Linux: a própria janela do app fica pequena e sempre por cima
///   das outras; "Voltar" devolve o tamanho e o lugar de antes.
///
/// O lado nativo fica no `MainActivity.kt` (Android), no
/// `flutter_window.cpp` (Windows) e no `my_application.cc` (Linux), pelo
/// canal `tdah/janela`.
class FloatingWindow extends ChangeNotifier {
  FloatingWindow({MethodChannel? channel, bool? android, bool? desktop})
    : _channel = channel ?? const MethodChannel('tdah/janela'),
      isAndroid = android ?? (!kIsWeb && Platform.isAndroid),
      isDesktop =
          desktop ?? (!kIsWeb && (Platform.isWindows || Platform.isLinux)) {
    _channel.setMethodCallHandler(_onCall);
  }

  final MethodChannel _channel;
  final bool isAndroid;
  final bool isDesktop;

  bool _floating = false;
  bool _autoEnter = false;

  /// Este aparelho tem janela flutuante.
  bool get supported => isAndroid || isDesktop;

  /// O app está agora na janelinha flutuante.
  bool get isFloating => _floating;

  Future<Object?> _onCall(MethodCall call) async {
    if (call.method == 'pipMudou') _setFloating(call.arguments == true);
    // Desktop: minimizou/fechou com o pomodoro correndo e a janela flutuou.
    if (call.method == 'flutuou') _setFloating(true);
    return null;
  }

  void _setFloating(bool v) {
    if (v == _floating) return;
    _floating = v;
    notifyListeners();
  }

  Future<T?> _invoke<T>(String method, [Object? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      debugPrint('Janela flutuante: ${e.message}');
      return null;
    }
  }

  /// Fixa o cronômetro numa janelinha por cima de tudo.
  Future<void> enter() async {
    if (!supported || _floating) return;
    if (isAndroid) {
      // O Android avisa pelo 'pipMudou' quando entrou de verdade.
      await _invoke<bool>('entrarPip');
      return;
    }
    final ok = await _invoke<bool>('flutuar', true);
    if (ok ?? false) _setFloating(true);
  }

  /// Volta ao tamanho normal (desktop) ou abre o app em tela cheia (Android).
  Future<void> exit() async {
    if (!_floating) return;
    if (isAndroid) {
      await _invoke<void>('sairPip');
      return;
    }
    await _invoke<bool>('flutuar', false);
    _setFloating(false);
  }

  /// Entrar sozinho na janelinha: no Android ao sair do app (início ou
  /// troca de app); no Windows e no Linux ao minimizar ou fechar a janela.
  Future<void> setAutoEnter(bool on) async {
    if (!supported || on == _autoEnter) return;
    _autoEnter = on;
    await _invoke<void>(isAndroid ? 'pipAutomatico' : 'flutuarAoSair', on);
  }

  /// Liga o "entrar sozinho" só enquanto o pomodoro conta e o ajuste
  /// [PomodoroSettings.autoFloat] está ligado.
  void follow(PomodoroController pomodoro) {
    void update() => unawaited(
      setAutoEnter(
        pomodoro.settings.autoFloat &&
            (pomodoro.isRunning || pomodoro.isPaused),
      ),
    );
    pomodoro.addListener(update);
    update();
  }

  /// Traz a janela do app para a frente (alarme no computador).
  Future<void> bringToFront() async {
    if (!isDesktop) return;
    await _invoke<void>('trazerParaFrente');
  }

  /// Android: o alarme tocou ou parou. Enquanto toca o app pode aparecer por
  /// cima da tela de bloqueio; depois volta a pedir o desbloqueio.
  Future<void> setAlarmOnLockScreen(bool on) async {
    if (!isAndroid) return;
    await _invoke<void>('alarmeNaTelaBloqueada', on);
  }

  /// Android 14+: o app pode abrir o alarme em tela cheia? `null` quando
  /// não dá para saber (ou não se aplica).
  Future<bool?> canUseFullScreen() async {
    if (!isAndroid) return null;
    return _invoke<bool>('podeTelaCheia');
  }

  @override
  void dispose() {
    _channel.setMethodCallHandler(null);
    super.dispose();
  }
}
