import 'dart:io';

import 'package:drift/drift.dart' hide Column, isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tdah_app/data/agenda_repository.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/reminder_repository.dart';
import 'package:tdah_app/data/sync_repository.dart';
import 'package:tdah_app/data/task_repository.dart';
import 'package:tdah_app/features/agenda/agenda_page.dart';
import 'package:tdah_app/features/tasks/due_label.dart';
import 'package:tdah_app/features/tasks/task_editor_sheet.dart';
import 'package:tdah_app/ui/app_theme.dart';

void main() {
  setUpAll(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    await initializeDateFormatting('pt_BR');
  });

  var now = DateTime(2026, 12, 28, 9);
  setUp(() => now = DateTime(2026, 12, 28, 9));
  DateTime at(int day, int h, [int m = 0]) => DateTime(2026, 12, day, h, m);

  group('hora de fim', () {
    late AppDatabase db;
    late TaskRepository tasks;
    late AgendaRepository agenda;
    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      tasks = TaskRepository(db, clock: () => now);
      agenda = AgendaRepository(db, tasks, clock: () => now);
    });
    tearDown(() => db.close());

    test('é opcional, some sem horário e a rotina leva junto', () async {
      final id = await tasks.add(
        title: 'Relatório',
        dueAt: at(28, 14),
        dueHasTime: true,
        durationMinutes: 90,
        recurrence: Recurrence(frequency: RepeatFrequency.diaria),
      );
      await tasks.add(title: 'Filha', parentId: id);
      var t = (await tasks.getById(id))!;
      expect(t.endAt, at(28, 15, 30));
      expect(dueLabel(t, now), 'Hoje 14:00 – 15:30');

      await tasks.setDone(id, true);
      final next = (await db.select(db.tasks).get()).firstWhere(
        (x) => x.repeatedFromId == id,
      );
      expect(next.endAt, at(29, 15, 30));

      await tasks.save(next.copyWith(dueHasTime: false));
      t = (await tasks.getById(next.id))!;
      expect(t.durationMinutes, isNull);
      expect(t.endAt, isNull);
    });

    test('só atrasa quando o fim passa, e o aviso segue isso', () async {
      Future<Task> add(String title, int? minutes) async =>
          (await tasks.getById(
            await tasks.add(
              title: title,
              dueAt: at(28, 14),
              dueHasTime: true,
              durationMinutes: minutes,
            ),
          ))!;
      final long = await add('Longa', 120);
      final short = await add('Curta', 10);
      final open = await add('Sem fim', null);
      expect(isOverdue(long, at(28, 15)), isFalse);
      expect(isOverdue(long, at(28, 16, 1)), isTrue);
      expect(isOverdue(short, at(28, 14, 20)), isFalse);
      expect(isOverdue(open, at(28, 14, 31)), isTrue);

      final plan = await ReminderRepository(
        db,
        agenda,
        clock: () => now,
      ).planAgenda(const ReminderSettings());
      final late = {
        for (final r in plan)
          if (r.body.contains('atrasada')) r.title: (r.at, r.body),
      };
      expect(late['Longa']!.$1, at(28, 16));
      expect(late['Longa']!.$2, contains('terminar às 16:00'));
      expect(late['Curta']!.$1, at(28, 14, 30));
      expect(late['Sem fim']!.$2, contains('começar às 14:00'));

      // Termina depois da meia-noite: ainda avisa no dia seguinte.
      await tasks.add(
        title: 'Noite',
        dueAt: at(28, 23),
        dueHasTime: true,
        durationMinutes: 120,
      );
      now = at(29, 0, 45);
      final after = await ReminderRepository(
        db,
        agenda,
        clock: () => now,
      ).planAgenda(const ReminderSettings());
      expect(after.single.at, at(29, 1));
    });

    test('colisões com o horário de estudo', () async {
      await agenda.addEvent(
        title: 'Dentista',
        startAt: at(28, 14, 30),
        durationMinutes: 45,
      );
      await agenda.addEvent(title: 'Feriado', startAt: at(28, 0), allDay: true);
      await tasks.add(
        title: 'Com fim',
        dueAt: at(28, 13),
        dueHasTime: true,
        durationMinutes: 75,
      );
      await tasks.add(title: 'Sem fim', dueAt: at(28, 13), dueHasTime: true);
      final done = await tasks.add(
        title: 'Feita',
        dueAt: at(28, 14),
        dueHasTime: true,
      );
      await tasks.setDone(done, true);
      await agenda.addEvent(
        title: 'Festa',
        startAt: at(27, 23),
        durationMinutes: 120,
      );
      final items = [
        for (final l in (await agenda.loadRange(at(27, 0), at(30, 0))).values)
          ...l,
      ];
      List<String> clash(int day, int from, int to) => [
        for (final x in activitiesAt(items, at(day, 0), from * 60, to * 60))
          x.title,
      ]..sort();
      expect(clash(28, 14, 15), ['Com fim', 'Dentista']);
      expect(clash(28, 13, 14), ['Com fim', 'Sem fim']);
      expect(clash(28, 0, 1), ['Festa']); // passa da meia-noite
      expect(clash(28, 16, 17), isEmpty);
      expect(clash(29, 14, 15), isEmpty);
    });
  });

  test('sincroniza a hora de fim e a migração 14 não perde tasks', () async {
    final tmp = await Directory.systemTemp.createTemp('tdah_fim_');
    final file = File('${tmp.path}/v14.sqlite');
    final old = AppDatabase(NativeDatabase(file));
    await TaskRepository(
      old,
      clock: () => now,
    ).add(title: 'antiga', dueAt: at(28, 10), dueHasTime: true);
    await old.customStatement('ALTER TABLE tasks DROP COLUMN duration_minutes');
    await old.customStatement('PRAGMA user_version = 14');
    await old.close();

    final a = AppDatabase(NativeDatabase(file));
    final b = AppDatabase(NativeDatabase.memory());
    final tasksA = TaskRepository(a, clock: () => now);
    final t = (await a.select(a.tasks).get()).single;
    expect(t.title, 'antiga');
    expect(t.durationMinutes, isNull);
    await tasksA.save(t.copyWith(durationMinutes: const Value(45)));
    for (final (db, name) in [(a, 'A'), (b, 'B')]) {
      final sync = SyncRepository(db, clock: () => now, deviceName: name);
      await sync.setFolder(tmp.path);
      await sync.syncNow();
    }
    expect((await b.select(b.tasks).get()).single.endAt, at(28, 10, 45));
    await a.close();
    await b.close();
    await tmp.delete(recursive: true);
  });

  testWidgets('editor mostra o fim, e o bloco de estudo avisa a colisão', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Future<void> settle() async {
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
    }

    final db = AppDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    final tasks = TaskRepository(db, clock: () => now);
    final agenda = AgendaRepository(db, tasks, clock: () => now);
    final id = await tasks.add(
      title: 'Consulta',
      dueAt: at(28, 10),
      dueHasTime: true,
      durationMinutes: 60,
    );
    await agenda.study.setEnabled(true);
    final s = await agenda.study.addSubject('Física');
    await agenda.study.addBlocks(
      subjectId: s.id,
      weekdays: [1],
      start: 600,
      end: 660,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        locale: const Locale('pt', 'BR'),
        supportedLocales: const [Locale('pt', 'BR')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: AgendaPage(repo: agenda, clock: () => now),
      ),
    );
    await settle();
    await tester.tap(find.text('Estudos'));
    await settle();
    expect(find.text('Colide com Consulta (10:00)'), findsOneWidget);
    await tester.tap(find.text('Física'));
    await settle();
    expect(
      find.textContaining('Colide com Consulta (28/12, 10:00)'),
      findsOneWidget,
    );
    // Só avisa: continua dando para salvar.
    await tester.ensureVisible(find.text('Salvar'));
    await tester.tap(find.text('Salvar'));
    await settle();

    final context = tester.element(find.byType(AgendaPage));
    final task = await tester.runAsync(() => tasks.getById(id));
    // ignore: use_build_context_synchronously
    showTaskEditor(context, tasks, task: task);
    await settle();
    expect(find.text('até 11:00'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.widgetWithText(InputChip, 'até 11:00'),
        matching: find.byIcon(Icons.clear),
      ),
    );
    await settle();
    expect(find.text('Hora de fim'), findsOneWidget);
    await tester.ensureVisible(find.text('Salvar'));
    await tester.tap(find.text('Salvar'));
    await settle();
    final saved = await tester.runAsync(() => tasks.getById(id));
    expect(saved!.endAt, isNull);
    expect(saved.dueHasTime, isTrue);

    await tester.pumpWidget(const SizedBox());
    await db.close();
    await tester.pump(const Duration(seconds: 5));
  });
}
