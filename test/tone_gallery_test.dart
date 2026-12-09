import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tdah_app/data/agenda_repository.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/pomodoro_repository.dart';
import 'package:tdah_app/data/reminder_repository.dart';
import 'package:tdah_app/data/task_repository.dart';
import 'package:tdah_app/features/notifications/notification_controller.dart';
import 'package:tdah_app/features/notifications/system_notifier.dart';
import 'package:tdah_app/features/pomodoro/pomodoro_controller.dart';
import 'package:tdah_app/features/tones/tone_controller.dart';
import 'package:tdah_app/features/tones/tone_gallery_page.dart';
import 'package:tdah_app/features/tones/tone_player.dart';
import 'package:tdah_app/ui/app_theme.dart';

import 'notification_controller_test.dart' show FakeNotifier;

/// Android de mentira: devolve um endereço para cada som registrado.
class FakeSystemSounds implements SystemSounds {
  final registered = <String>[];
  final removed = <String>[];

  @override
  Future<String?> register(String path, String name) async {
    registered.add(name);
    return 'content://media/$name';
  }

  @override
  Future<void> unregister(String uri) async => removed.add(uri);
}

/// Prévia de mentira: só anota o que tocou.
class FakePreview extends TonePreview {
  final played = <String>[];

  @override
  Future<void> play(Tone tone, {String? file, void Function()? onDone}) async =>
      played.add(tone.id);

  @override
  Future<void> stop() async {}
}

void main() {
  setUpAll(() => initializeDateFormatting('pt_BR'));

  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('toques'));
  tearDown(() => tmp.deleteSync(recursive: true));

  ToneRepository repoFor(AppDatabase db, [SystemSounds? sounds]) =>
      ToneRepository(
        db,
        root: () async => Directory('${tmp.path}/toques'),
        systemSounds: sounds,
        clock: () => DateTime(2026, 12, 9, 15),
      );

  File audio(String name) =>
      File('${tmp.path}/$name')..writeAsBytesSync([1, 2, 3, 4]);

  test('padrão: jazz no pomodoro e som do sistema nos lembretes', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final g = await repoFor(db).load();
    expect(g.toneFor(TonePurpose.pomodoro), jazzTone);
    expect(g.toneFor(TonePurpose.tasks), systemTone);
    expect(g.toneFor(TonePurpose.eventos), systemTone);
    expect(g.all.map((t) => t.id), ['jazz', 'groove', 'sistema']);
    await db.close();
  });

  test('quem tinha desligado o toque do app fica com o do sistema', () async {
    final db = AppDatabase(NativeDatabase.memory());
    await db.setSetting(
      'pomodoro.ajustes',
      '{"alarme":true,"toqueDoApp":false}',
    );
    final g = await repoFor(db).load();
    expect(g.toneFor(TonePurpose.pomodoro), systemTone);
    // Já fica salvo na galeria.
    expect(await db.getSetting('toques'), isNotNull);
    await db.close();
  });

  test('trazer, escolher, renomear e apagar um toque', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final sounds = FakeSystemSounds();
    final c = ToneController(repoFor(db, sounds));
    await c.load();

    final t = await c.add(audio('chuva_leve.MP3').path, ' Chuva leve ');
    expect(t.name, 'Chuva leve');
    expect(t.file, endsWith('.mp3'));
    expect(t.systemUri, 'content://media/Chuva leve');
    expect(File(c.fileOf(t)!).existsSync(), isTrue);

    await c.choose(TonePurpose.tasks, t);
    await c.rename(t, 'Chuva');
    // Lido de novo do banco: fica tudo salvo.
    final again = ToneController(repoFor(db, sounds));
    await again.load();
    expect(again.toneFor(TonePurpose.tasks).name, 'Chuva');
    expect(again.gallery.usesOf(again.toneFor(TonePurpose.tasks)), [
      TonePurpose.tasks,
    ]);

    await c.remove(c.toneFor(TonePurpose.tasks));
    expect(c.toneFor(TonePurpose.tasks), systemTone);
    expect(c.gallery.mine, isEmpty);
    expect(File('${tmp.path}/toques/${t.file}').existsSync(), isFalse);
    expect(sounds.removed, ['content://media/Chuva leve']);
    await db.close();
  });

  test('recusa formato estranho e arquivo grande', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final repo = repoFor(db);
    await expectLater(
      repo.importFile(audio('nota.txt').path, 'x'),
      throwsA(isA<ToneImportError>()),
    );
    final big = File('${tmp.path}/grande.wav')
      ..writeAsBytesSync(List.filled(maxToneBytes + 1, 0));
    await expectLater(
      repo.importFile(big.path, 'x'),
      throwsA(isA<ToneImportError>()),
    );
    expect(
      ToneRepository.suggestedName('/a/b/chuva_leve-2.mp3'),
      'chuva leve 2',
    );
    await db.close();
  });

  test('canal do Android: um por toque, o jazz do alarme mantém o antigo', () {
    expect(SystemNotifier.channelId('lembretes', null), 'lembretes');
    expect(SystemNotifier.channelId('lembretes', systemTone), 'lembretes');
    expect(
      SystemNotifier.channelId('pomodoro_alarme', jazzTone),
      'pomodoro_alarme_toque',
    );
    expect(
      SystemNotifier.channelId('lembretes', grooveTone),
      'lembretes_groove',
    );
    const mine = Tone(
      id: 'meu_1',
      name: 'Chuva',
      kind: ToneKind.arquivo,
      file: 'meu_1.mp3',
      systemUri: 'content://x',
    );
    expect(SystemNotifier.channelId('lembretes', mine), 'lembretes_meu_1');
    // Sem endereço no sistema, o aviso fica no canal comum.
    const lost = Tone(
      id: 'meu_2',
      name: 'Sem',
      kind: ToneKind.arquivo,
      file: 'meu_2.mp3',
    );
    expect(SystemNotifier.channelId('lembretes', lost), 'lembretes');
  });

  test('lembretes de tasks e compromissos levam o toque de cada um', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final now = DateTime(2026, 12, 1, 9);
    final tasks = TaskRepository(db, clock: () => now);
    final agenda = AgendaRepository(db, tasks, clock: () => now);
    final pomodoro = PomodoroController(
      PomodoroRepository(db, tasks),
      clock: () => now,
    );
    await pomodoro.load();
    final tones = ToneController(repoFor(db));
    await tones.load();
    final notifier = FakeNotifier();
    final c = NotificationController(
      ReminderRepository(db, agenda, clock: () => now),
      notifier,
      pomodoro: pomodoro,
      tones: tones,
      clock: () => now,
      debounce: const Duration(milliseconds: 10),
    );
    await c.start(watchLifecycle: false);
    Future<void> settle() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await c.flush();
    }

    await tasks.add(
      title: 'Ligar pro médico',
      dueAt: DateTime(2026, 12, 1, 15),
      dueHasTime: true,
    );
    await settle();
    expect(notifier.current.map((r) => r.tone), [systemTone, systemTone]);

    // Trocar o toque reagenda sozinho.
    await tones.choose(TonePurpose.tasks, grooveTone);
    await settle();
    expect(notifier.current.map((r) => r.tone), [grooveTone, grooveTone]);

    await tones.choose(TonePurpose.pomodoro, systemTone);
    pomodoro.startFocus();
    await settle();
    final alarms = notifier.current.where((r) => r.channel.isAlarm);
    expect(alarms.map((r) => r.tone).toSet(), {systemTone});

    pomodoro.stop();
    c.dispose();
    await pomodoro.flush();
    pomodoro.dispose();
    await db.close();
  });

  testWidgets('galeria: escolher o toque das tasks e ouvir', (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    final c = ToneController(repoFor(db));
    await tester.runAsync(c.load);
    final preview = FakePreview();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: ToneGalleryPage(controller: c, preview: preview),
      ),
    );
    expect(find.text('Alarme do pomodoro'), findsWidgets);
    expect(find.text('Groove animado'), findsOneWidget);

    await tester.tap(find.byTooltip('Ouvir').first);
    await tester.pump();
    expect(preview.played, ['jazz']);

    await tester.tap(find.text('Tasks e cartões').first);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('Groove animado').last);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(c.toneFor(TonePurpose.tasks), grooveTone);
    expect(find.text('Do app · Tasks e cartões'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(db.close);
  });
}
