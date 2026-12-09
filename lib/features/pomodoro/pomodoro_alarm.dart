import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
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
///   tela cheia), que chega até com o app fechado. O toque do app vai junto
///   no APK (`res/raw/toque_tdah`).
/// - Windows: o aviso do sistema no cenário de alarme (som em repetição).
///   Com o toque do app ([PomodoroSettings.appTone]) e o app aberto, o app
///   tira esse aviso e toca o toque ele mesmo ([AlarmSound]); com o app
///   fechado fica o som do sistema (o Windows não aceita som próprio em app
///   fora da loja).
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
    final appTone = pomodoro.settings.appTone;
    final s = sound;
    s?.start(appTone: appTone);
    if (appTone && s != null && s.isPlaying && _systemPlaysToo) {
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

/// Caminho do toque do app dentro da pasta do app instalado (Windows e
/// Linux guardam os assets em `data/flutter_assets` ao lado do executável).
String appToneFile() {
  final dir = File(Platform.resolvedExecutable).parent.path;
  final sep = Platform.pathSeparator;
  return [
    dir,
    'data',
    'flutter_assets',
    'assets',
    'som',
    'toque_tdah.wav',
  ].join(sep);
}

/// Som do alarme tocado pelo próprio app, em repetição (Windows e Linux).
///
/// Com `appTone` toca o toque do app em loop; sem ele, no Linux repete o som
/// de alarme do sistema a cada [every] (no Windows o aviso do sistema já
/// toca, então não faz nada).
class AlarmSound {
  AlarmSound({this.every = const Duration(seconds: 3), this.maxRinging});

  /// Android toca pelo próprio aviso do sistema.
  static AlarmSound? forPlatform() {
    if (kIsWeb || !(Platform.isLinux || Platform.isWindows)) return null;
    return AlarmSound(maxRinging: const Duration(minutes: 10));
  }

  final Duration every;

  /// Para de tocar sozinho depois disso (a tela do alarme continua).
  final Duration? maxRinging;

  Timer? _timer;
  Timer? _limit;
  List<String>? _command;
  Process? _process;
  _WindowsPlayer? _windows;
  var _playing = false;

  bool get isPlaying => _playing;

  void start({bool appTone = true}) {
    if (_playing) return;
    final file = appTone ? appToneFile() : null;
    final hasFile = file != null && File(file).existsSync();
    if (Platform.isWindows) {
      if (!hasFile) return;
      _playing = true;
      _windows = _WindowsPlayer.loop(file);
    } else {
      _playing = true;
      if (hasFile) {
        unawaited(_loopFile(file));
      } else {
        _repeatSystemSound();
      }
    }
    final max = maxRinging;
    if (max != null) _limit = Timer(max, stop);
  }

  void stop() {
    _playing = false;
    _timer?.cancel();
    _timer = null;
    _limit?.cancel();
    _limit = null;
    _process?.kill();
    _process = null;
    _windows?.stop();
    _windows = null;
  }

  void _repeatSystemSound() {
    unawaited(_play());
    _timer = Timer.periodic(every, (_) => unawaited(_play()));
  }

  /// Linux: toca o arquivo do começo ao fim e emenda de novo até parar.
  Future<void> _loopFile(String file) async {
    final exe = await _firstAvailable(const ['pw-play', 'paplay']);
    if (exe == null) {
      if (_playing) _repeatSystemSound();
      return;
    }
    while (_playing) {
      final started = DateTime.now();
      try {
        final p = await Process.start(exe, [file]);
        if (!_playing) {
          p.kill();
          return;
        }
        _process = p;
        final code = await p.exitCode;
        if (_process == p) _process = null;
        // Não conseguiu tocar (ex.: formato não aceito): volta ao som do
        // sistema em vez de ficar tentando sem parar.
        final quick = DateTime.now().difference(started).inSeconds < 1;
        if (code != 0 && quick && _playing) {
          _repeatSystemSound();
          return;
        }
      } on Object catch (e) {
        debugPrint('Alarme: não deu para tocar o toque: $e');
        if (_playing) _repeatSystemSound();
        return;
      }
    }
  }

  static const _files = [
    '/usr/share/sounds/freedesktop/stereo/alarm-clock-elapsed.oga',
    '/usr/share/sounds/freedesktop/stereo/complete.oga',
    '/usr/share/sounds/freedesktop/stereo/bell.oga',
  ];

  static Future<String?> _firstAvailable(List<String> exes) async {
    for (final exe in exes) {
      try {
        final r = await Process.run('which', [exe]);
        if (r.exitCode == 0) return exe;
      } on Object {
        // segue para o próximo
      }
    }
    return null;
  }

  /// Acha um jeito de tocar som: arquivo do tema de sons + `pw-play`
  /// (PipeWire) ou `paplay` (PulseAudio); senão o `canberra-gtk-play`.
  Future<List<String>> _findCommand() async {
    final file = _files.firstWhere(
      (f) => File(f).existsSync(),
      orElse: () => '',
    );
    if (file.isNotEmpty) {
      final exe = await _firstAvailable(const ['pw-play', 'paplay']);
      if (exe != null) return [exe, file];
    }
    if (await _firstAvailable(const ['canberra-gtk-play']) != null) {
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

typedef _PlaySoundC = Int32 Function(Pointer<Utf16>, IntPtr, Uint32);
typedef _PlaySoundDart = int Function(Pointer<Utf16>, int, int);

/// Windows: `PlaySoundW` do winmm toca um .wav em loop sem travar o app.
class _WindowsPlayer {
  _WindowsPlayer._(this._path);

  static const _async = 0x0001;
  static const _noDefault = 0x0002;
  static const _loop = 0x0008;
  static const _filename = 0x00020000;

  static _PlaySoundDart? _playSound;

  static _PlaySoundDart _fn() =>
      _playSound ??= DynamicLibrary.open('winmm.dll')
          .lookupFunction<_PlaySoundC, _PlaySoundDart>('PlaySoundW');

  /// O nome do arquivo fica guardado enquanto toca.
  Pointer<Utf16>? _path;

  static _WindowsPlayer? loop(String file) {
    try {
      final path = file.toNativeUtf16();
      final ok = _fn()(path, 0, _filename | _async | _loop | _noDefault);
      if (ok == 0) {
        malloc.free(path);
        return null;
      }
      return _WindowsPlayer._(path);
    } on Object catch (e) {
      debugPrint('Alarme: não deu para tocar o toque: $e');
      return null;
    }
  }

  void stop() {
    try {
      _fn()(nullptr, 0, 0);
    } on Object {
      // nada tocando
    }
    final p = _path;
    _path = null;
    if (p != null) malloc.free(p);
  }
}

/// Ouvir o toque do app nos ajustes, sem esperar o pomodoro acabar.
class TonePreview {
  TonePreview({AlarmSound? sound})
    : _sound = sound ?? AlarmSound(maxRinging: const Duration(seconds: 20));

  static const _android = MethodChannel('tdah/som');

  final AlarmSound _sound;
  Timer? _auto;

  /// Toca uma vez (uns 15 s); [onDone] avisa quando acabou sozinho.
  Future<void> play({void Function()? onDone}) async {
    await stop();
    _auto = Timer(const Duration(seconds: 16), () {
      unawaited(stop());
      onDone?.call();
    });
    if (!kIsWeb && Platform.isAndroid) {
      try {
        await _android.invokeMethod<void>('ouvirToque');
      } on Object catch (e) {
        debugPrint('Toque: não deu para tocar: $e');
      }
      return;
    }
    _sound.start(appTone: true);
  }

  Future<void> stop() async {
    _auto?.cancel();
    _auto = null;
    if (!kIsWeb && Platform.isAndroid) {
      try {
        await _android.invokeMethod<void>('pararToque');
      } on Object {
        // nada tocando
      }
      return;
    }
    _sound.stop();
  }
}
