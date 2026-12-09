import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/tone_repository.dart';
import 'tone_player.dart';

export '../../data/tone_repository.dart';

/// Galeria de toques: quais existem e qual toca em cada aviso.
class ToneController extends ChangeNotifier {
  ToneController(this.repo);

  final ToneRepository repo;

  ToneGallery _gallery = const ToneGallery();
  String? _dir;

  ToneGallery get gallery => _gallery;

  Future<void> load() async {
    _gallery = await repo.load();
    try {
      _dir = (await repo.directory()).path;
    } on Object {
      _dir = null;
    }
    notifyListeners();
  }

  Tone toneFor(TonePurpose p) => _gallery.toneFor(p);

  /// Arquivo do toque para o app tocar (Windows, Linux e prévia). `null` =
  /// som do sistema (ou o Android, que toca os do app pelo `res/raw`).
  String? fileOf(Tone t) {
    switch (t.kind) {
      case ToneKind.sistema:
        return null;
      case ToneKind.app:
        if (kIsWeb || Platform.isAndroid) return null;
        return appToneFile(t.asset!);
      case ToneKind.arquivo:
        final dir = _dir;
        if (dir == null) return null;
        return '$dir${Platform.pathSeparator}${t.file}';
    }
  }

  /// Arquivo do toque do alarme do pomodoro (para o `PomodoroAlarm`).
  String? pomodoroFile() => fileOf(toneFor(TonePurpose.pomodoro));

  Future<void> choose(TonePurpose p, Tone t) async {
    await _save(_gallery.copyWith(choices: {..._gallery.choices, p: t.id}));
  }

  /// Traz um arquivo de áudio para a galeria. Pode lançar
  /// [ToneImportError].
  Future<Tone> add(String path, String name) async {
    final t = await repo.importFile(path, name);
    await _save(_gallery.copyWith(mine: [..._gallery.mine, t]));
    return t;
  }

  Future<void> rename(Tone t, String name) async {
    final clean = name.trim();
    if (!t.isMine || clean.isEmpty) return;
    await _save(
      _gallery.copyWith(
        mine: [
          for (final m in _gallery.mine)
            m.id == t.id ? m.copyWith(name: clean) : m,
        ],
      ),
    );
  }

  /// Apaga um toque importado. Quem usava ele volta ao toque padrão.
  Future<void> remove(Tone t) async {
    if (!t.isMine) return;
    await _save(
      _gallery.copyWith(
        mine: [
          for (final m in _gallery.mine)
            if (m.id != t.id) m,
        ],
        choices: {
          for (final e in _gallery.choices.entries)
            if (e.value != t.id) e.key: e.value,
        },
      ),
    );
    await repo.deleteFile(t);
  }

  Future<void> _save(ToneGallery g) async {
    _gallery = g;
    notifyListeners();
    await repo.save(g);
  }
}

/// Android: copia o toque para a pasta de sons do aparelho, onde os avisos
/// conseguem ler (canal `tdah/som`).
class AndroidSystemSounds implements SystemSounds {
  static const _channel = MethodChannel('tdah/som');

  @override
  Future<String?> register(String path, String name) => _channel
      .invokeMethod<String>('registrarToque', {'caminho': path, 'nome': name});

  @override
  Future<void> unregister(String uri) =>
      _channel.invokeMethod<void>('apagarToque', {'uri': uri});
}

/// Deixa o [ToneController] disponível para as telas (acima do
/// `MaterialApp`).
class ToneScope extends InheritedNotifier<ToneController> {
  const ToneScope({
    super.key,
    required ToneController controller,
    required super.child,
  }) : super(notifier: controller);

  static ToneController? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ToneScope>()?.notifier;

  static ToneController? read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ToneScope>()?.notifier;
}
