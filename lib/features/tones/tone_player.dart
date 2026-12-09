import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../data/tone_repository.dart';

/// Caminho de um toque do app dentro da pasta do app instalado (Windows e
/// Linux guardam os assets em `data/flutter_assets` ao lado do executável).
String appToneFile([String asset = 'toque_tdah']) {
  final dir = File(Platform.resolvedExecutable).parent.path;
  final sep = Platform.pathSeparator;
  return [
    dir,
    'data',
    'flutter_assets',
    'assets',
    'som',
    '$asset.wav',
  ].join(sep);
}

/// Windows: o som de alarme do sistema (o mesmo do aviso), para a prévia.
String? windowsAlarmFile() {
  final win = Platform.environment['WINDIR'] ?? r'C:\Windows';
  final f = '$win\\Media\\Alarm01.wav';
  return File(f).existsSync() ? f : null;
}

/// Som tocado pelo próprio app, em repetição (alarme no Windows e Linux).
///
/// Com um arquivo, toca ele em loop; sem arquivo, no Linux repete o som de
/// alarme do sistema a cada [every] (no Windows o aviso do sistema já toca,
/// então não faz nada).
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

  void start({String? file}) {
    if (_playing) return;
    final hasFile = file != null && File(file).existsSync();
    if (Platform.isWindows) {
      if (!hasFile) return;
      final player = _WindowsPlayer.loop(file);
      if (player == null) return;
      _windows = player;
      _playing = true;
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

  /// Linux: toca um arquivo uma vez (lembrete de task ou compromisso).
  static Future<void> playOnce(
    String file, {
    Duration max = const Duration(seconds: 40),
  }) async {
    if (kIsWeb || !Platform.isLinux || !File(file).existsSync()) return;
    final exe = await _firstAvailable(const ['pw-play', 'paplay']);
    if (exe == null) return;
    try {
      final p = await Process.start(exe, [file]);
      final limit = Timer(max, p.kill);
      unawaited(p.exitCode.then((_) => limit.cancel()));
    } on Object catch (e) {
      debugPrint('Lembrete: não deu para tocar o toque: $e');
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

/// Windows: toca um arquivo em loop sem travar o app. `.wav` vai pelo
/// `PlaySoundW`; os outros formatos (mp3...) pelo MCI do winmm.
abstract class _WindowsPlayer {
  static _WindowsPlayer? loop(String file) =>
      file.toLowerCase().endsWith('.wav')
      ? _WavPlayer.loop(file)
      : _MciPlayer.loop(file);

  void stop();
}

typedef _PlaySoundC = Int32 Function(Pointer<Utf16>, IntPtr, Uint32);
typedef _PlaySoundDart = int Function(Pointer<Utf16>, int, int);

class _WavPlayer implements _WindowsPlayer {
  _WavPlayer._(this._path);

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

  static _WavPlayer? loop(String file) {
    try {
      final path = file.toNativeUtf16();
      final ok = _fn()(path, 0, _filename | _async | _loop | _noDefault);
      if (ok == 0) {
        malloc.free(path);
        return null;
      }
      return _WavPlayer._(path);
    } on Object catch (e) {
      debugPrint('Alarme: não deu para tocar o toque: $e');
      return null;
    }
  }

  @override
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

typedef _MciC = Uint32 Function(Pointer<Utf16>, Pointer<Utf16>, Uint32, IntPtr);
typedef _MciDart = int Function(Pointer<Utf16>, Pointer<Utf16>, int, int);

class _MciPlayer implements _WindowsPlayer {
  _MciPlayer._();

  static const _alias = 'tdah_toque';
  static _MciDart? _mci;

  static _MciDart _fn() =>
      _mci ??= DynamicLibrary.open('winmm.dll')
          .lookupFunction<_MciC, _MciDart>('mciSendStringW');

  static int _send(String command) {
    final cmd = command.toNativeUtf16();
    try {
      return _fn()(cmd, nullptr, 0, 0);
    } finally {
      malloc.free(cmd);
    }
  }

  static _MciPlayer? loop(String file) {
    try {
      _send('close $_alias');
      if (_send('open "$file" type mpegvideo alias $_alias') != 0) {
        return null;
      }
      // Sem "repeat" no driver: toca uma vez só.
      if (_send('play $_alias repeat') != 0 && _send('play $_alias') != 0) {
        _send('close $_alias');
        return null;
      }
      return _MciPlayer._();
    } on Object catch (e) {
      debugPrint('Alarme: não deu para tocar o toque: $e');
      return null;
    }
  }

  @override
  void stop() {
    try {
      _send('stop $_alias');
      _send('close $_alias');
    } on Object {
      // nada tocando
    }
  }
}

/// Ouvir um toque da galeria sem esperar o alarme ou o aviso.
class TonePreview {
  TonePreview({AlarmSound? sound})
    : _sound = sound ?? AlarmSound(maxRinging: const Duration(seconds: 30));

  static const _android = MethodChannel('tdah/som');

  /// A prévia para sozinha depois disso.
  static const limit = Duration(seconds: 30);

  final AlarmSound _sound;
  Timer? _auto;

  /// Toca [tone] (até [limit]); [file] é o arquivo dele no aparelho (ver
  /// `ToneController.fileOf`). [onDone] avisa quando acabou sozinho.
  Future<void> play(Tone tone, {String? file, void Function()? onDone}) async {
    await stop();
    _auto = Timer(limit, () {
      unawaited(stop());
      onDone?.call();
    });
    if (!kIsWeb && Platform.isAndroid) {
      try {
        await _android.invokeMethod<void>('ouvirToque', {
          if (tone.asset != null) 'raw': tone.asset,
          if (tone.isMine) 'caminho': file,
          if (tone.isSystem) 'sistema': true,
        });
      } on Object catch (e) {
        debugPrint('Toque: não deu para tocar: $e');
      }
      return;
    }
    final path = tone.isSystem && Platform.isWindows
        ? windowsAlarmFile()
        : file;
    _sound.start(file: path);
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
