import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;

import '../../data/reminder_repository.dart'
    show pomodoroBreakEndId, pomodoroFocusEndId;
import '../notifications/system_notifier.dart';
import '../tones/tone_player.dart';
import 'floating_window.dart';
import 'pomodoro_controller.dart';

/// Faz o alarme do pomodoro tocar até o usuário desativar.
///
/// Quem toca o som em repetição:
/// - Android: o próprio aviso do sistema (FLAG_INSISTENT, volume do alarme,
///   tela cheia), que chega até com o app fechado, com o toque escolhido na
///   galeria (um canal por toque).
/// - Windows: o aviso do sistema no cenário de alarme (som em repetição).
///   Com um toque da galeria ([toneFile]) e o app aberto, o app tira esse
///   aviso e toca o toque ele mesmo ([AlarmSound]); com o app fechado fica
///   o som do sistema (o Windows não aceita som próprio em app fora da
///   loja).
/// - Linux: o app ([AlarmSound]), já que lá o aviso só tem um som.
///
/// Desativar na tela do app ([PomodoroController.dismissAlarm]) também tira
/// o aviso do sistema, o que cala o som.
class PomodoroAlarm {
  PomodoroAlarm(
    this.pomodoro, {
    this.notifier,
    this.window,
    AlarmSound? sound,
    String? Function()? toneFile,
    DateTime Function()? clock,
  }) : sound = sound ?? AlarmSound.forPlatform(),
       toneFile = toneFile ?? appToneFile,
       _clock = clock ?? DateTime.now;

  final PomodoroController pomodoro;
  final Notifier? notifier;
  final FloatingWindow? window;
  final AlarmSound? sound;

  /// Arquivo do toque do alarme (escolhido na galeria) para o app tocar.
  /// `null` = som de alarme do sistema.
  final String? Function() toneFile;
  final DateTime Function() _clock;

  PomodoroPhase? _ringing;
  AppLifecycleListener? _lifecycle;

  void start({bool watchLifecycle = true}) {
    pomodoro.addListener(_changed);
    if (watchLifecycle) {
      _lifecycle = AppLifecycleListener(onResume: _checkStillRinging);
    }
    _changed();
  }

  /// O aviso do sistema também tem som (Windows); no Linux já vem mudo.
  static bool get _systemPlaysToo => !kIsWeb && Platform.isWindows;

  static int noticeIdFor(PomodoroPhase ended) =>
      ended == PomodoroPhase.foco ? pomodoroFocusEndId : pomodoroBreakEndId;

  void _changed() {
    final now = pomodoro.ringing;
    if (now == _ringing) return;
    final was = _ringing;
    _ringing = now;
    if (was != null) _stop(was);
    if (now != null) _start();
  }

  void _start() {
    unawaited(window?.bringToFront());
    unawaited(window?.setAlarmOnLockScreen(true));
    final s = sound;
    final file = s == null ? null : toneFile();
    s?.start(file: file);
    if (file != null && s != null && s.isPlaying && _systemPlaysToo) {
      // Windows: cala o alarme do sistema, quem toca agora é o app. De novo
      // daqui a pouco, caso o aviso agendado chegue um tiquinho depois.
      final n = notifier;
      final id = noticeIdFor(pomodoro.ringing!);
      if (n != null) {
        unawaited(n.dismiss(id).catchError((Object _) {}));
        Timer(const Duration(seconds: 3), () {
          if (pomodoro.ringing == null) return;
          unawaited(n.dismiss(id).catchError((Object _) {}));
        });
      }
    }
    final since = pomodoro.ringingSince;
    // Abriu o app um tempo depois do fim: o alarme pode já ter sido
    // desativado pelo botão do próprio aviso.
    if (since != null && _clock().difference(since).inSeconds > 10) {
      unawaited(_checkStillRinging());
    }
  }

  void _stop(PomodoroPhase ended) {
    sound?.stop();
    unawaited(window?.setAlarmOnLockScreen(false));
    final n = notifier;
    if (n != null) {
      unawaited(n.dismiss(noticeIdFor(ended)).catchError((Object _) {}));
    }
  }

  /// Android: se o aviso já não está na barra (desativado por lá), a tela
  /// do alarme no app também sai.
  Future<void> _checkStillRinging() async {
    final r = pomodoro.ringing;
    final n = notifier;
    if (r == null || n == null) return;
    final showing = await n.isShowing(noticeIdFor(r));
    if (showing == false && pomodoro.ringing == r) pomodoro.dismissAlarm();
  }

  void dispose() {
    pomodoro.removeListener(_changed);
    _lifecycle?.dispose();
    sound?.stop();
  }
}
