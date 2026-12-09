import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'database.dart';

/// De onde vem o som de um toque.
enum ToneKind {
  /// O som padrão do sistema (alarme ou notificação do aparelho).
  sistema,

  /// Toque que vem junto com o app (`assets/som/<asset>.wav` e, no Android,
  /// `res/raw/<asset>.ogg`).
  app,

  /// Arquivo de áudio que o usuário trouxe para a galeria.
  arquivo,
}

/// Um som da galeria de toques.
class Tone {
  const Tone({
    required this.id,
    required this.name,
    required this.kind,
    this.asset,
    this.file,
    this.systemUri,
  });

  /// Fixo para os do app; `meu_...` para os importados. Vira parte do nome
  /// do canal de aviso no Android (o som de um canal não muda depois).
  final String id;
  final String name;
  final ToneKind kind;

  /// Toque do app: nome do arquivo sem extensão.
  final String? asset;

  /// Toque importado: nome do arquivo guardado na pasta de toques.
  final String? file;

  /// Android: endereço do som para o sistema tocar nos avisos (content://).
  final String? systemUri;

  bool get isSystem => kind == ToneKind.sistema;
  bool get isMine => kind == ToneKind.arquivo;

  Tone copyWith({String? name, String? systemUri}) => Tone(
    id: id,
    name: name ?? this.name,
    kind: kind,
    asset: asset,
    file: file,
    systemUri: systemUri ?? this.systemUri,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'nome': name,
    'arquivo': file,
    if (systemUri != null) 'uri': systemUri,
  };

  static Tone? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final name = raw['nome'];
    final file = raw['arquivo'];
    if (id is! String || name is! String || file is! String) return null;
    return Tone(
      id: id,
      name: name,
      kind: ToneKind.arquivo,
      file: file,
      systemUri: raw['uri'] as String?,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is Tone &&
      other.id == id &&
      other.name == name &&
      other.kind == kind &&
      other.asset == asset &&
      other.file == file &&
      other.systemUri == systemUri;

  @override
  int get hashCode => Object.hash(id, name, kind, asset, file, systemUri);

  @override
  String toString() => 'Tone($id, $name)';
}

/// Som padrão do aparelho.
const systemTone = Tone(
  id: 'sistema',
  name: 'Som do sistema',
  kind: ToneKind.sistema,
);

/// Jazz calmo lo-fi de uns 25 s (`tool/toque_alarme.py`).
const jazzTone = Tone(
  id: 'jazz',
  name: 'Jazz calmo',
  kind: ToneKind.app,
  asset: 'toque_tdah',
);

/// Primeira versão do toque do app: groove animado de uns 15 s.
const grooveTone = Tone(
  id: 'groove',
  name: 'Groove animado',
  kind: ToneKind.app,
  asset: 'toque_groove',
);

/// Toques que já vêm com o app (não dá para apagar nem renomear).
const builtInTones = [jazzTone, grooveTone, systemTone];

/// Onde cada toque é usado.
enum TonePurpose {
  pomodoro('Alarme do pomodoro', 'Fim do foco e da pausa'),
  tasks('Tasks e cartões', 'Lembretes de tasks e cartões com data'),
  eventos('Compromissos', 'Lembretes dos compromissos da agenda');

  const TonePurpose(this.label, this.description);
  final String label;
  final String description;

  /// O pomodoro toca o jazz do app; os lembretes, o som do sistema.
  String get defaultToneId => this == pomodoro ? jazzTone.id : systemTone.id;
}

/// A galeria: toques importados e qual toque cada coisa usa.
class ToneGallery {
  const ToneGallery({this.mine = const [], this.choices = const {}});

  /// Toques que o usuário trouxe, na ordem em que entraram.
  final List<Tone> mine;

  /// Toque escolhido para cada uso (faltando = padrão do uso).
  final Map<TonePurpose, String> choices;

  List<Tone> get all => [...builtInTones, ...mine];

  Tone? byId(String id) {
    for (final t in all) {
      if (t.id == id) return t;
    }
    return null;
  }

  /// Toque de um uso. Se o escolhido foi apagado, volta ao padrão.
  Tone toneFor(TonePurpose p) =>
      byId(choices[p] ?? p.defaultToneId) ?? byId(p.defaultToneId)!;

  /// Usos que tocam este toque.
  List<TonePurpose> usesOf(Tone t) => [
    for (final p in TonePurpose.values)
      if (toneFor(p).id == t.id) p,
  ];

  ToneGallery copyWith({List<Tone>? mine, Map<TonePurpose, String>? choices}) =>
      ToneGallery(mine: mine ?? this.mine, choices: choices ?? this.choices);

  Map<String, Object?> toJson() => {
    'meus': [for (final t in mine) t.toJson()],
    'usar': {for (final e in choices.entries) e.key.name: e.value},
  };

  factory ToneGallery.fromJson(Map<String, Object?> j) {
    final mine = <Tone>[
      for (final raw in (j['meus'] as List?) ?? const []) ?Tone.fromJson(raw),
    ];
    final choices = <TonePurpose, String>{};
    final use = j['usar'];
    if (use is Map) {
      for (final p in TonePurpose.values) {
        final id = use[p.name];
        if (id is String) choices[p] = id;
      }
    }
    return ToneGallery(mine: mine, choices: choices);
  }
}

/// Avisa o sistema de um som novo (Android: os avisos só tocam sons que o
/// sistema consegue ler, por isso o arquivo também vai para a pasta de
/// sons do aparelho).
abstract class SystemSounds {
  /// Devolve o endereço do som para os avisos, ou `null` se não precisar.
  Future<String?> register(String path, String name);

  Future<void> unregister(String uri);
}

/// Tamanho máximo de um toque importado.
const maxToneBytes = 20 * 1024 * 1024;

/// Formatos aceitos ao trazer um toque.
const toneExtensions = ['mp3', 'wav', 'ogg', 'm4a', 'flac'];

/// Arquivo grande demais ou de um formato que o app não toca.
class ToneImportError implements Exception {
  const ToneImportError(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Guarda a galeria de toques. Fica só neste aparelho (não sincroniza):
/// os arquivos de som ficam em `<suporte>/toques/`.
class ToneRepository {
  ToneRepository(
    this._db, {
    Future<Directory> Function()? root,
    this.systemSounds,
    DateTime Function()? clock,
  }) : _root = root ?? _defaultRoot,
       _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final Future<Directory> Function() _root;
  final SystemSounds? systemSounds;
  final DateTime Function() _clock;
  Directory? _dir;

  static const _key = 'toques';

  /// Antes da galeria, o pomodoro tinha só "Toque do app" ligado/desligado.
  static const _oldPomodoroKey = 'pomodoro.ajustes';

  static Future<Directory> _defaultRoot() async {
    final base = await getApplicationSupportDirectory();
    return Directory('${base.path}${Platform.pathSeparator}toques');
  }

  Future<Directory> directory() async {
    final dir = _dir ??= await _root();
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<ToneGallery> load() async {
    final raw = await _db.getSetting(_key);
    if (raw != null) {
      try {
        return ToneGallery.fromJson(jsonDecode(raw) as Map<String, Object?>);
      } on Object {
        return const ToneGallery();
      }
    }
    // Primeira vez: quem tinha desligado o toque do app segue com o som do
    // sistema no pomodoro.
    final old = await _db.getSetting(_oldPomodoroKey);
    if (old != null) {
      try {
        final j = jsonDecode(old) as Map<String, Object?>;
        if (j['toqueDoApp'] == false) {
          const g = ToneGallery(choices: {TonePurpose.pomodoro: 'sistema'});
          await save(g);
          return g;
        }
      } on Object {
        // ajustes antigos ilegíveis: fica o padrão
      }
    }
    return const ToneGallery();
  }

  Future<void> save(ToneGallery g) =>
      _db.setSetting(_key, jsonEncode(g.toJson()));

  /// Caminho completo de um toque importado.
  Future<String> pathOf(Tone t) async {
    final dir = await directory();
    return '${dir.path}${Platform.pathSeparator}${t.file}';
  }

  /// Copia um arquivo de áudio para a galeria e devolve o toque novo (ainda
  /// não salvo na lista: quem chama junta e salva).
  Future<Tone> importFile(String source, String name) async {
    final ext = _extension(source);
    if (!toneExtensions.contains(ext)) {
      throw ToneImportError(
        'Formato não aceito. Use ${toneExtensions.join(', ')}.',
      );
    }
    final src = File(source);
    final size = await src.length();
    if (size > maxToneBytes) {
      throw const ToneImportError('O arquivo passa de 20 MB.');
    }
    final id = 'meu_${_clock().microsecondsSinceEpoch.toRadixString(36)}';
    final file = '$id.$ext';
    final dir = await directory();
    final dest = '${dir.path}${Platform.pathSeparator}$file';
    await src.copy(dest);
    final clean = name.trim().isEmpty ? 'Meu toque' : name.trim();
    String? uri;
    try {
      uri = await systemSounds?.register(dest, clean);
    } on Object {
      // Sem o endereço o aviso usa o som do sistema; o app ainda toca.
      uri = null;
    }
    return Tone(
      id: id,
      name: clean,
      kind: ToneKind.arquivo,
      file: file,
      systemUri: uri,
    );
  }

  /// Apaga o arquivo de um toque importado.
  Future<void> deleteFile(Tone t) async {
    if (!t.isMine) return;
    final f = File(await pathOf(t));
    if (await f.exists()) await f.delete();
    final uri = t.systemUri;
    if (uri != null) {
      try {
        await systemSounds?.unregister(uri);
      } on Object {
        // já não estava lá
      }
    }
  }

  /// `mp3` de `Meu Som.MP3`.
  static String _extension(String path) {
    final name = path.split(RegExp(r'[\\/]')).last;
    final dot = name.lastIndexOf('.');
    if (dot <= 0) return '';
    return name.substring(dot + 1).toLowerCase();
  }

  /// Nome sugerido a partir do arquivo: `chuva_leve.mp3` vira "chuva leve".
  static String suggestedName(String path) {
    var name = path.split(RegExp(r'[\\/]')).last;
    final dot = name.lastIndexOf('.');
    if (dot > 0) name = name.substring(0, dot);
    return name.replaceAll(RegExp(r'[_\-]+'), ' ').trim();
  }
}
