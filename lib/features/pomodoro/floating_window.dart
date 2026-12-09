import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'pomodoro_controller.dart';
import 'pomodoro_page.dart' show formatClock;

/// Como terminou o pedido para fixar.
enum PinResult { ok, needsPermission, failed }

/// Texto de cima do cronômetro fixado.
String pinLabel(PomodoroController c) =>
    c.isPaused ? '${c.phase.label} (pausado)' : c.phase.label;

/// Janela flutuante do cronômetro ("picture-in-picture") e o que o alarme
/// precisa da janela do app.
///
/// - Android: picture-in-picture do sistema (janelinha por cima dos outros
///   apps). Dá para entrar pelo botão ou sozinho ao sair do app
///   ([setAutoEnter]). Para voltar, toca na janelinha e no ícone de abrir.
/// - Windows e Linux: a própria janela do app fica pequena e sempre por cima
///   das outras; "Voltar" devolve o tamanho e o lugar de antes.
///
/// - Fixar: o cronômetro fica meio transparente por cima de tudo e o
///   mouse/toque "atravessa" ele (dá para clicar no que está atrás). Só o
///   botão de desfixar continua clicável. Windows e Linux: a própria
///   janelinha flutuante ([setHitArea]). Android: o picture-in-picture
///   sempre pega os toques, então lá são janelinhas sobrepostas do app
///   (permissão "Sobrepor a outros apps") e o app vai para trás.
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
  bool _pinned = false;
  bool _autoEnter = false;
  Rect? _hitArea;

  /// Este aparelho tem janela flutuante.
  bool get supported => isAndroid || isDesktop;

  /// O app está agora na janelinha flutuante.
  bool get isFloating => _floating;

  /// Dá para fixar o cronômetro (transparente e sem pegar cliques).
  bool get canPin => isDesktop || isAndroid;

  /// A janelinha está fixada: meio transparente e o mouse passa através.
  bool get isPinned => _pinned;

  Future<Object?> _onCall(MethodCall call) async {
    if (call.method == 'pipMudou') _setFloating(call.arguments == true);
    // Desktop: minimizou/fechou com o pomodoro correndo e a janela flutuou.
    if (call.method == 'flutuou') _setFloating(true);
    // Android: tocaram em "Desfixar" na janelinha sobreposta.
    if (call.method == 'desfixou' && _pinned) {
      _pinned = false;
      notifyListeners();
    }
    return null;
  }

  void _setFloating(bool v) {
    if (v == _floating) return;
    _floating = v;
    if (!v) {
      _pinned = false;
      _hitArea = null;
    }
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
    await unpin();
    await _invoke<bool>('flutuar', false);
    _setFloating(false);
  }

  /// Fixa o cronômetro: meio transparente e os cliques passam para o que
  /// está atrás, menos no botão de desfixar.
  ///
  /// No computador vale para a janelinha já flutuando. No Android abre as
  /// janelinhas sobrepostas com [label]/[clock] e as cores dadas; se faltar
  /// a permissão, abre o ajuste e devolve [PinResult.needsPermission].
  Future<PinResult> pin({
    int? background,
    int? foreground,
    String label = '',
    String clock = '',
  }) async {
    if (!canPin || _pinned) return PinResult.failed;
    if (isDesktop && !_floating) return PinResult.failed;
    final r = await _invoke<Object>('fixar', {
      'ligar': true,
      if (isAndroid) ...{
        'cor': ?background,
        'corTexto': ?foreground,
        'rotulo': label,
        'relogio': clock,
      },
    });
    if (r == 'permissao') return PinResult.needsPermission;
    if (r != true) return PinResult.failed;
    _pinned = true;
    _hitArea = null;
    notifyListeners();
    return PinResult.ok;
  }

  /// Desfixa: a janelinha volta a ser normal (opaca e clicável).
  Future<void> unpin() async {
    if (!_pinned) return;
    _pinned = false;
    _hitArea = null;
    notifyListeners();
    await _invoke<bool>('fixar', {'ligar': false});
  }

  /// Fixada: a única parte que recebe cliques (o botão de desfixar), em
  /// pixels lógicos a partir do canto de cima da janela.
  Future<void> setHitArea(Rect area) async {
    if (!_pinned || area == _hitArea) return;
    _hitArea = area;
    await _invoke<void>('areaClicavel', {
      'x': area.left,
      'y': area.top,
      'largura': area.width,
      'altura': area.height,
    });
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
    pomodoro.addListener(() {
      if (!_pinned) return;
      // O alarme precisa do botão Desativar: desfixa para ele ser clicável.
      if (pomodoro.ringing != null) {
        unawaited(unpin());
      } else if (isAndroid) {
        // A janelinha sobreposta é nativa: recebe o relógio a cada mudança.
        unawaited(
          _invoke<void>('atualizarFixada', {
            'rotulo': pinLabel(pomodoro),
            'relogio': formatClock(pomodoro.remaining),
          }),
        );
      }
    });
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
