import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:drift/drift.dart' show QueryExecutor;
import 'package:drift_flutter/drift_flutter.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/common.dart' show CommonDatabase;
import 'package:sqlite3/sqlite3.dart';

import 'database.dart';
import 'secret_store.dart';
import 'sync_crypto.dart';

/// Situação da criptografia do banco local (para Ajustes).
enum LocalEncryption {
  /// Banco criptografado, chave no cofre do sistema.
  on,

  /// O cofre do sistema não respondeu e o banco ainda era antigo (sem
  /// criptografia): ficou como estava. Tenta de novo ao abrir o app.
  noVault,
}

/// O banco está criptografado mas a chave não está no cofre (cofre
/// trancado, sistema reinstalado...). Destrava com a frase da
/// sincronização ([LocalDatabase.unlockWithPhrase]) ou tentando de novo.
class DatabaseLockedException implements Exception {
  const DatabaseLockedException({
    required this.vaultError,
    required this.canRecover,
  });

  /// O cofre deu erro (em vez de só não ter a chave).
  final bool vaultError;

  /// Existe a cópia da chave protegida pela frase.
  final bool canRecover;
}

/// Abre o banco do app (`tdah_app.sqlite`, na mesma pasta de sempre)
/// criptografado com SQLite3 Multiple Ciphers.
///
/// - a chave (32 bytes aleatórios) fica no cofre do sistema e o app abre
///   sozinho, sem senha;
/// - banco antigo, sem criptografia, é convertido na primeira abertura:
///   cópia com `VACUUM INTO`, criptografa a cópia, confere que todas as
///   tabelas têm as mesmas linhas e só então troca o arquivo;
/// - uma cópia da chave protegida pela frase da sincronização fica em
///   `tdah_app.chave` ao lado do banco (para recuperar se o cofre perder a
///   chave).
class LocalDatabase {
  LocalDatabase(this._store, {Future<Directory> Function()? directory})
    : _directory = directory ?? getApplicationDocumentsDirectory;

  final SecretStore _store;
  final Future<Directory> Function() _directory;

  static const name = 'tdah_app';
  static const _keyName = 'banco.chave';

  LocalEncryption status = LocalEncryption.on;

  Future<File> _file(String ext) async {
    final dir = await _directory();
    return File('${dir.path}${Platform.pathSeparator}$name$ext');
  }

  Future<File> databaseFile() => _file('.sqlite');
  Future<File> recoveryFile() => _file('.chave');

  /// Abre o banco. Lança [DatabaseLockedException].
  Future<AppDatabase> open() async {
    final file = await databaseFile();
    final exists = await file.exists() && await file.length() > 0;
    final plain = exists && await isPlainSqlite(file);

    String? key;
    Object? vaultError;
    try {
      key = await _store.read(_keyName);
    } on Object catch (e) {
      vaultError = e;
    }

    if (vaultError != null) {
      if (exists && !plain) {
        throw DatabaseLockedException(
          vaultError: true,
          canRecover: await (await recoveryFile()).exists(),
        );
      }
      // Banco antigo (ou novo) e cofre fora do ar: segue sem criptografia
      // por ora e tenta de novo na próxima abertura.
      status = LocalEncryption.noVault;
      return AppDatabase(_connection(null));
    }

    if (key == null) {
      if (exists && !plain) {
        throw DatabaseLockedException(
          vaultError: false,
          canRecover: await (await recoveryFile()).exists(),
        );
      }
      key = _hex(SyncCipher.randomBytes(32));
      try {
        await _store.write(_keyName, key);
        // Só usa a chave se o cofre devolver a mesma (senão o banco ficaria
        // trancado para sempre).
        if (await _store.read(_keyName) != key) throw StateError('cofre');
      } on Object {
        status = LocalEncryption.noVault;
        return AppDatabase(_connection(null));
      }
    }

    if (plain) {
      await Isolate.run(() => encryptPlainFile(file.path, key!));
    }
    status = LocalEncryption.on;
    return AppDatabase(_connection(key));
  }

  /// Conexão do drift (numa isolate própria), com a chave se houver.
  QueryExecutor _connection(String? hexKey) => driftDatabase(
    name: name,
    native: DriftNativeOptions(
      databaseDirectory: _directory,
      setup: hexKey == null ? null : _keySetup(hexKey),
    ),
  );

  /// Função estática: vai para a isolate do banco sem levar este objeto.
  static void Function(CommonDatabase) _keySetup(String hexKey) =>
      (db) => applyKey(db, hexKey);

  /// Passa a chave ao SQLite e confere já ao abrir (erro claro em vez de
  /// "file is not a database" no meio do app).
  static void applyKey(CommonDatabase db, String hexKey) {
    if (db.select('PRAGMA cipher;').isEmpty) {
      throw StateError('SQLite sem criptografia');
    }
    db.execute("PRAGMA hexkey = '$hexKey';");
    db.select('SELECT count(*) FROM sqlite_master;');
  }

  /// Guarda a cópia da chave protegida pela frase (chamado ao criar ou
  /// trocar a frase da sincronização).
  Future<void> saveRecovery(String phrase) async {
    if (status != LocalEncryption.on) return;
    final key = await _store.read(_keyName);
    if (key == null) return;
    final sealed = await SyncCipher.encryptWithPhrase(phrase, utf8.encode(key));
    final file = await recoveryFile();
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsBytes(sealed, flush: true);
    await tmp.rename(file.path);
  }

  /// Destrava com a frase: volta a chave para o cofre. Lança
  /// [WrongPhraseException].
  Future<void> unlockWithPhrase(String phrase) async {
    final data = await (await recoveryFile()).readAsBytes();
    final key = utf8.decode(await SyncCipher.openWithPhrase(phrase, data));
    await _store.write(_keyName, key);
  }

  /// Guarda o banco trancado com outro nome (nada é apagado) e deixa o app
  /// começar um banco novo (a sincronização traz os dados de volta).
  Future<File> setAsideLocked() async {
    final file = await databaseFile();
    final stamp = DateTime.now().toIso8601String().replaceAll(':', '-');
    final aside = File('${file.path}.trancado-$stamp');
    await file.rename(aside.path);
    for (final ext in ['-journal', '-wal', '-shm']) {
      final extra = File('${file.path}$ext');
      if (await extra.exists()) await extra.rename('${aside.path}$ext');
    }
    return aside;
  }

  static Future<bool> isPlainSqlite(File file) async {
    final raf = await file.open();
    try {
      final head = await raf.read(16);
      return ascii.decode(head, allowInvalid: true) == 'SQLite format 3\u0000';
    } finally {
      await raf.close();
    }
  }

  /// Criptografa um banco sem criptografia no lugar (síncrono: roda numa
  /// isolate). Se algo falhar, o banco original continua intacto.
  static void encryptPlainFile(String path, String hexKey) {
    final tmp = '$path.cifrando';
    final old = '$path.antigo';
    for (final p in [tmp, old]) {
      final f = File(p);
      if (f.existsSync()) f.deleteSync();
    }
    final counts = <String, int>{};
    final src = sqlite3.open(path);
    try {
      if (src.select('PRAGMA cipher;').isEmpty) {
        throw StateError('SQLite sem criptografia');
      }
      src.execute('PRAGMA temp_store = MEMORY;');
      for (final t in _tables(src)) {
        counts[t] =
            src.select('SELECT count(*) AS n FROM "$t"').first['n'] as int;
      }
      src.execute("VACUUM INTO '${tmp.replaceAll("'", "''")}'");
    } finally {
      src.close();
    }
    final dst = sqlite3.open(tmp);
    try {
      dst.execute("PRAGMA hexrekey = '$hexKey';");
    } finally {
      dst.close();
    }
    // Confere a cópia criptografada.
    if (_isPlainSync(tmp)) throw StateError('cópia sem criptografia');
    final check = sqlite3.open(tmp);
    try {
      check.execute("PRAGMA hexkey = '$hexKey';");
      final tables = _tables(check);
      for (final e in counts.entries) {
        if (!tables.contains(e.key)) throw StateError('falta ${e.key}');
        final n =
            check.select('SELECT count(*) AS n FROM "${e.key}"').first['n']
                as int;
        if (n != e.value) throw StateError('linhas de ${e.key}');
      }
    } finally {
      check.close();
    }
    // Troca: original → .antigo, cópia → original, apaga o texto puro.
    File(path).renameSync(old);
    File(tmp).renameSync(path);
    File(old).deleteSync();
    for (final ext in ['-journal', '-wal', '-shm']) {
      final f = File('$path$ext');
      if (f.existsSync()) f.deleteSync();
    }
  }

  static bool _isPlainSync(String path) {
    final raf = File(path).openSync();
    try {
      return ascii.decode(raf.readSync(16), allowInvalid: true) ==
          'SQLite format 3\u0000';
    } finally {
      raf.closeSync();
    }
  }

  static List<String> _tables(Database db) => [
    for (final r in db.select(
      "SELECT name FROM sqlite_master WHERE type = 'table' "
      "AND name NOT LIKE 'sqlite_%'",
    ))
      r['name'] as String,
  ];

  static String _hex(Uint8List bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}
