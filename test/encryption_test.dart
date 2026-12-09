import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:tdah_app/data/cloud_account.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/local_database.dart';
import 'package:tdah_app/data/secret_store.dart';
import 'package:tdah_app/data/sync_crypto.dart';
import 'package:tdah_app/data/sync_repository.dart';
import 'package:tdah_app/data/task_repository.dart';

const _key = '00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff';

class _FakePaths extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _FakePaths(this.dir);
  final String dir;
  @override
  Future<String?> getTemporaryPath() async => dir;
  @override
  Future<String?> getApplicationDocumentsPath() async => dir;
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('cripto'));
  tearDown(() => tmp.deleteSync(recursive: true));

  group('SyncCipher', () {
    test('mesma frase em dois aparelhos abre; outra frase não', () async {
      final a = SyncCipher(MemorySecretStore(), iterations: 1000);
      final b = SyncCipher(MemorySecretStore(), iterations: 1000);
      final c = SyncCipher(MemorySecretStore(), iterations: 1000);
      await a.setPhrase('minha frase secreta');
      await b.setPhrase('minha frase secreta');
      await c.setPhrase('outra frase qualquer');

      final sealed = await a.encryptText('{"diario":"desabafo 😅"}');
      expect(sealed, isNot(contains('desabafo')));
      final json = jsonDecode(sealed) as Map<String, dynamic>;
      expect(SyncCipher.isEnvelope(json), isTrue);
      expect(await b.decryptEnvelope(json), '{"diario":"desabafo 😅"}');
      expect(
        () => c.decryptEnvelope(json),
        throwsA(isA<WrongPhraseException>()),
      );
    });

    test('bytes mexidos não abrem', () async {
      final a = SyncCipher(MemorySecretStore(), iterations: 1000);
      await a.setPhrase('minha frase secreta');
      final data = await a.encryptBytes(utf8.encode('anexo'));
      expect(SyncCipher.isEncrypted(data), isTrue);
      expect(utf8.decode(await a.decryptBytes(data)), 'anexo');
      final broken = Uint8List.fromList(data)..[data.length - 20] ^= 1;
      expect(
        () => a.decryptBytes(broken),
        throwsA(isA<WrongPhraseException>()),
      );
    });

    test('frase curta é recusada', () async {
      final a = SyncCipher(MemorySecretStore(), iterations: 1000);
      expect(() => a.setPhrase('curta'), throwsArgumentError);
      expect(await a.hasPhrase(), isFalse);
    });
  });

  group('Banco local', () {
    test('converte banco antigo sem perder dados', () async {
      final path = '${tmp.path}/tdah_app.sqlite';
      final plain = AppDatabase(NativeDatabase(File(path)));
      await TaskRepository(plain).add(title: 'Comprar pão');
      await plain.setSetting('x', 'y');
      await plain.close();
      expect(await LocalDatabase.isPlainSqlite(File(path)), isTrue);

      LocalDatabase.encryptPlainFile(path, _key);

      expect(await LocalDatabase.isPlainSqlite(File(path)), isFalse);
      expect(
        utf8.decode(File(path).readAsBytesSync(), allowMalformed: true),
        isNot(contains('Comprar')),
      );
      expect(File('$path.cifrando').existsSync(), isFalse);
      expect(File('$path.antigo').existsSync(), isFalse);

      final enc = AppDatabase(
        NativeDatabase(
          File(path),
          setup: (db) => LocalDatabase.applyKey(db, _key),
        ),
      );
      final tasks = await enc.select(enc.tasks).get();
      expect(tasks.single.title, 'Comprar pão');
      expect(await enc.getSetting('x'), 'y');
      await enc.close();

      // Chave errada não abre.
      final wrong = sqlite3.open(path);
      wrong.execute("PRAGMA hexkey = '${'ff' * 32}';");
      expect(() => wrong.select('SELECT * FROM tasks'), throwsA(anything));
      wrong.close();
    });

    test('abrir: converte, reabre sozinho e tranca sem a chave', () async {
      PathProviderPlatform.instance = _FakePaths(tmp.path);
      final path = '${tmp.path}/tdah_app.sqlite';
      final plain = AppDatabase(NativeDatabase(File(path)));
      await TaskRepository(plain).add(title: 'Diário antigo');
      await plain.close();

      final store = MemorySecretStore();
      final local = LocalDatabase(store, directory: () async => tmp);
      var db = await local.open();
      expect(local.status, LocalEncryption.on);
      expect((await db.select(db.tasks).get()).single.title, 'Diário antigo');
      await db.close();
      expect(await LocalDatabase.isPlainSqlite(File(path)), isFalse);

      db = await local.open();
      expect(await db.select(db.tasks).get(), hasLength(1));
      await db.close();

      await local.saveRecovery('minha frase secreta');
      final key = store.values.remove('banco.chave');
      await expectLater(
        local.open(),
        throwsA(
          isA<DatabaseLockedException>().having(
            (e) => e.canRecover,
            'canRecover',
            isTrue,
          ),
        ),
      );
      store.broken = true;
      await expectLater(
        local.open(),
        throwsA(
          isA<DatabaseLockedException>().having(
            (e) => e.vaultError,
            'vaultError',
            isTrue,
          ),
        ),
      );
      store.broken = false;
      await local.unlockWithPhrase('minha frase secreta');
      expect(store.values['banco.chave'], key);
      db = await local.open();
      expect(await db.select(db.tasks).get(), hasLength(1));
      await db.close();
    });

    test('cofre fora do ar: banco antigo fica como está', () async {
      PathProviderPlatform.instance = _FakePaths(tmp.path);
      final path = '${tmp.path}/tdah_app.sqlite';
      final plain = AppDatabase(NativeDatabase(File(path)));
      await TaskRepository(plain).add(title: 'Nada se perde');
      await plain.close();
      final local = LocalDatabase(
        MemorySecretStore()..broken = true,
        directory: () async => tmp,
      );
      final db = await local.open();
      expect(local.status, LocalEncryption.noVault);
      expect(await db.select(db.tasks).get(), hasLength(1));
      await db.close();
      expect(await LocalDatabase.isPlainSqlite(File(path)), isTrue);
    });

    test('chave recuperada pela frase', () async {
      final store = MemorySecretStore()..values['banco.chave'] = _key;
      final local = LocalDatabase(store, directory: () async => tmp);
      await local.saveRecovery('minha frase secreta');
      store.values.clear();

      expect(
        () => local.unlockWithPhrase('frase errada demais'),
        throwsA(isA<WrongPhraseException>()),
      );
      await local.unlockWithPhrase('minha frase secreta');
      expect(store.values['banco.chave'], _key);
    });
  });

  test('senha da nuvem sai do banco e vai para o cofre', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final vault = MemorySecretStore();
    await db.setSetting('nuvem.senha', 'segredo');
    await CloudAccount(db, secrets: vault).moveOldPassword();
    expect(await db.getSetting('nuvem.senha'), isNull);
    expect(vault.values['nuvem.senha'], 'segredo');
    await db.close();
  });

  test('sincronização pela pasta vai criptografada', () async {
    Future<(AppDatabase, SyncRepository)> device(String name) async {
      final db = AppDatabase(NativeDatabase.memory());
      final cipher = SyncCipher(MemorySecretStore(), iterations: 1000);
      final repo = SyncRepository(db, deviceName: name, cipher: cipher);
      await repo.setFolder(tmp.path);
      return (db, repo);
    }

    final (dbA, a) = await device('A');
    final (dbB, b) = await device('B');
    await TaskRepository(dbA).add(title: 'Desabafo secreto');

    await expectLater(a.syncNow(), throwsA(isA<SyncException>()));
    await a.cipher!.setPhrase('minha frase secreta');
    await a.syncNow();

    final files = Directory('${tmp.path}/${SyncRepository.subfolder}')
        .listSync()
        .whereType<File>()
        .toList();
    expect(files, hasLength(1));
    expect(files.single.readAsStringSync(), isNot(contains('Desabafo')));

    await b.cipher!.setPhrase('outra frase qualquer');
    final wrong = await b.syncNow();
    expect(wrong.warnings.single, contains('outra frase'));
    expect(await dbB.select(dbB.tasks).get(), isEmpty);

    await b.cipher!.setPhrase('minha frase secreta');
    await b.phraseChanged();
    await b.syncNow();
    expect(
      (await dbB.select(dbB.tasks).get()).single.title,
      'Desabafo secreto',
    );
    await dbA.close();
    await dbB.close();
  });
}
