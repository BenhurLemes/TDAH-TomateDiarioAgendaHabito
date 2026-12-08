import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;

import '../../data/reminder_repository.dart'
    show pomodoroBreakEndId, pomodoroFocusEndId;
import '../notifications/system_notifier.dart';
import 'floating_window.dart';
import 'pomodoro_controller.dart';

/// Faz o alarme do pomodoro tocar até o usuário desativar.
///
/// Quem toca o som em repetição:
/// - Android: o próprio aviso do sistema (FLAG_INSISTENT, volume do alarme,
///   tela cheia), que chega até com o app fechado.
/// - Windows: o aviso do sistema no cenário de alarme (som em repetição).
/// - Linux: o app, tocando o som de alarme do sistema de novo e de novo
///   ([AlarmSound]), já que lá o aviso só tem um som.
///
/// Desativar na tela do app ([PomodoroController.dismissAlarm]) também tira
/// o aviso do sistema, o que cala o som.
class PomodoroAlarm {
  PomodoroAlarm(
    this.pomodoro, {
    this.notifier,
    this.window,
    AlarmSound? sound,
    DateTime Function()? clock,
  }) : sound = sound ?? AlarmSound.forPlatform(),
       _clock = clock ?? DateTime.now;

  final PomodoroController pomodoro;
  final Notifier? notifier;
  final FloatingWindow? window;
  final AlarmSound? sound;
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
    sound?.start();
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

/// Som do alarme tocado pelo próprio app, em repetição (Linux).
class AlarmSound {
  AlarmSound({this.every = const Duration(seconds: 3), this.maxRinging});

  /// Linux toca pelo app; nos outros o aviso do sistema já repete o som.
  static AlarmSound? forPlatform() {
    if (kIsWeb || !Platform.isLinux) return null;
    return AlarmSound(maxRinging: const Duration(minutes: 10));
  }

  final Duration every;

  /// Para de tocar sozinho depois disso (a tela do alarme continua).
  final Duration? maxRinging;

  Timer? _timer;
  Timer? _limit;
  List<String>? _command;

  bool get isPlaying => _timer != null;

  void start() {
    if (_timer != null) return;
    unawaited(_play());
    _timer = Timer.periodic(every, (_) => unawaited(_play()));
    final max = maxRinging;
    if (max != null) _limit = Timer(max, stop);
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _limit?.cancel();
    _limit = null;
  }

  static const _files = [
    '/usr/share/sounds/freedesktop/stereo/alarm-clock-elapsed.oga',
    '/usr/share/sounds/freedesktop/stereo/complete.oga',
    '/usr/share/sounds/freedesktop/stereo/bell.oga',
  ];

  /// Acha um jeito de tocar som: arquivo do tema de sons + `pw-play`
  /// (PipeWire) ou `paplay` (PulseAudio); senão o `canberra-gtk-play`.
  Future<List<String>> _findCommand() async {
    final file = _files.firstWhere(
      (f) => File(f).existsSync(),
      orElse: () => '',
    );
    Future<bool> has(String exe) async {
      try {
        final r = await Process.run('which', [exe]);
        return r.exitCode == 0;
      } on Object {
        return false;
      }
    }

    if (file.isNotEmpty) {
      for (final exe in ['pw-play', 'paplay']) {
        if (await has(exe)) return [exe, file];
      }
    }
    if (await has('canberra-gtk-play')) {
      return ['canberra-gtk-play', '-i', 'alarm-clock-elapsed'];
    }
    return const [];
  }

  Future<void> _play() async {
    try {
      final cmd = _command ??= await _findCommand();
      if (_timer == null) return;
      if (cmd.isEmpty) {
        await SystemSound.play(SystemSoundType.alert);
        return;
      }
      await Process.start(
        cmd.first,
        cmd.sublist(1),
        mode: ProcessStartMode.detached,
      );
    } on Object catch (e) {
      debugPrint('Alarme: não deu para tocar o som: $e');
    }
  }
}
