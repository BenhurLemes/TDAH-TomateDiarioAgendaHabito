import 'dart:io';

import 'package:drift/drift.dart' hide Column, isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tdah_app/data/agenda_repository.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/study_repository.dart';
import 'package:tdah_app/data/sync_repository.dart';
import 'package:tdah_app/data/task_repository.dart';
import 'package:tdah_app/features/agenda/agenda_page.dart';
import 'package:tdah_app/features/study/study_switch_card.dart';
import 'package:tdah_app/ui/app_theme.dart';
import 'package:tdah_app/ui/week_grid.dart';

void main() {
  setUpAll(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    await initializeDateFormatting('pt_BR');
  });

  final monday = DateTime(2026, 12, 28);
  var now = DateTime(2026, 12, 28, 9, 30);
  setUp(() => now = DateTime(2026, 12, 28, 9, 30));

  group('repositório', () {
    late AppDatabase db;
    late TaskRepository tasks;
    late StudyRepository study;

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      tasks = TaskRepository(db, clock: () => now);
      study = StudyRepository(db, tasks, clock: () => now);
    });
    tearDown(() => db.close());

    Future<StudyPlan> plan() => study.loadPlan(
      monday,
      DateTime(monday.year, monday.month, monday.day + 7),
    );

    test('vem desligada e o interruptor fica salvo', () async {
      expect(await study.watchEnabled().first, isFalse);
      await study.setEnabled(true);
      expect(await study.watchEnabled().first, isTrue);
      await study.setEnabled(false);
      expect(await study.watchEnabled().first, isFalse);
    });

    test('bloco em vários dias, progresso sem contar pausa', () async {
      final mat = await study.addSubject('Matemática');
      final lunch = await study.addSubject('Almoço', isBreak: true);
      await study.addBlocks(
        subjectId: mat.id,
        weekdays: [1, 3],
        start: 7 * 60,
        end: 8 * 60 + 30,
        topic: ' Frações ',
      );
      await study.addBlocks(
        subjectId: lunch.id,
        weekdays: [1],
        start: 720,
        end: 780,
      );
      var p = await plan();
      expect(p.slots, hasLength(3));
      expect(p.slots.first.block.topic, 'Frações');
      expect(p.progressOn(monday).total, 1);

      await study.setDone(p.slots.first.block, monday, true);
      await study.setDone(p.slots.first.block, monday, true); // sem duplicar
      p = await plan();
      expect(p.progressOn(monday).complete, isTrue);
      final week = p.progressOfWeek(monday);
      expect((week.done, week.total), (1, 2));
      expect((week.doneMinutes, week.totalMinutes), (90, 180));
      // Na semana que vem o mesmo bloco começa sem marcar.
      final next = DateTime(2027, 1, 4);
      final p2 = await study.loadPlan(next, DateTime(2027, 1, 11));
      expect(p2.progressOn(next).done, 0);

      // Desmarcar e marcar de novo no mesmo segundo.
      await study.setDone(p.slots.first.block, monday, false);
      expect((await plan()).done, isEmpty);
      await study.setDone(p.slots.first.block, monday, true);
      expect((await plan()).done, hasLength(1));
    });

    test('horário inválido e horário ocupado', () async {
      final s = await study.addSubject('Física');
      expect(
        () => study.addBlocks(
          subjectId: s.id,
          weekdays: [1],
          start: 600,
          end: 600,
        ),
        throwsArgumentError,
      );
      await study.addBlocks(
        subjectId: s.id,
        weekdays: [1],
        start: 600,
        end: 660,
      );
      final p = await plan();
      List<StudySlot> at(int start, int end, {int day = 1, int? except}) =>
          StudyRepository.clashes(
            p,
            weekdays: [day],
            start: start,
            end: end,
            exceptId: except,
          );
      expect(at(630, 690), hasLength(1));
      expect(at(660, 720), isEmpty); // encostado pode
      expect(at(630, 690, day: 2), isEmpty);
      expect(at(630, 690, except: p.slots.single.block.id), isEmpty);
    });

    test('apagar matéria leva os blocos, e desfazer traz tudo', () async {
      final s = await study.addSubject('História');
      await study.addBlocks(
        subjectId: s.id,
        weekdays: [1, 2],
        start: 600,
        end: 660,
      );
      await study.setDone((await plan()).slots.first.block, monday, true);
      final deleted = await study.deleteSubject(s);
      var p = await plan();
      expect(p.subjects, isEmpty);
      expect(p.slots, isEmpty);
      final kinds = [
        for (final t in await db.select(db.syncTombstones).get()) t.kind,
      ]..sort();
      expect(kinds, ['bloco', 'bloco', 'estudo', 'materia']);

      await study.restore(deleted);
      p = await plan();
      expect(p.slots, hasLength(2));
      expect(p.done, hasLength(1));
      expect(await db.select(db.syncTombstones).get(), isEmpty);
    });

    test('matérias a partir das subtasks de uma task', () async {
      final mother = await tasks.add(title: 'Estudos');
      for (final t in ['Química', 'Biologia', 'quimica']) {
        await tasks.add(title: t, parentId: mother);
      }
      final options = await study.tasksWithSubtasks();
      expect(options.single.$2, hasLength(3));
      expect(await study.importSubjects(options.single.$1), 2);
      final all = await study.subjects();
      expect(all.map((s) => s.name), ['Química', 'Biologia']);
      expect(all[0].color, isNot(all[1].color));
      // A task continua lá, e trazer de novo não duplica.
      expect(await db.select(db.tasks).get(), hasLength(4));
      expect(await study.importSubjects(options.single.$1), 0);
    });

    test('texto claro sobre a cor das matérias tem contraste', () {
      for (final c in [...StudyRepository.colors, StudyRepository.breakColor]) {
        expect(
          contrastRatio(AppColors.onPrimary, colorFill(Color(c))),
          greaterThanOrEqualTo(4.5),
          reason: c.toRadixString(16),
        );
      }
    });
  });

  test('migração da versão 13 cria as tabelas sem perder tasks', () async {
    final tmp = await Directory.systemTemp.createTemp('tdah_v13_');
    final file = File('${tmp.path}/v13.sqlite');
    final old = AppDatabase(NativeDatabase(file));
    await TaskRepository(old).add(title: 'antiga');
    for (final sql in [
      'DROP TABLE study_logs',
      'DROP TABLE study_blocks',
      'DROP TABLE study_subjects',
      'PRAGMA user_version = 13',
    ]) {
      await old.customStatement(sql);
    }
    await old.close();

    final db = AppDatabase(NativeDatabase(file));
    final tasks = TaskRepository(db);
    expect((await db.select(db.tasks).get()).single.title, 'antiga');
    final study = StudyRepository(db, tasks);
    await study.addSubject('Nova');
    expect(await study.subjects(), hasLength(1));
    await db.close();
    await tmp.delete(recursive: true);
  });

  test('sincroniza matérias, blocos e estudados entre aparelhos', () async {
    final folder = await Directory.systemTemp.createTemp('tdah_estudos_');
    (AppDatabase, StudyRepository, SyncRepository) device(String name) {
      final db = AppDatabase(NativeDatabase.memory());
      return (
        db,
        StudyRepository(
          db,
          TaskRepository(db, clock: () => now),
          clock: () => now,
        ),
        SyncRepository(db, clock: () => now, deviceName: name),
      );
    }

    final (dbA, a, syncA) = device('A');
    final (dbB, b, syncB) = device('B');
    await syncA.setFolder(folder.path);
    await syncB.setFolder(folder.path);
    Future<void> tick() async => now = now.add(const Duration(seconds: 5));
    Future<StudyPlan> plan(StudyRepository r) =>
        r.loadPlan(monday, DateTime(2027, 1, 4));

    // Ids locais diferentes nos dois aparelhos.
    await b.addSubject('Só do B');
    final s = await a.addSubject('Português');
    await a.addBlocks(subjectId: s.id, weekdays: [1], start: 600, end: 660);
    await a.setDone((await plan(a)).slots.single.block, monday, true);
    await syncA.syncNow();
    await syncB.syncNow();

    var pb = await plan(b);
    expect(pb.slots.single.subject.name, 'Português');
    expect(pb.progressOn(monday).complete, isTrue);

    // Desmarca no B, chega no A; e apagar a matéria no A chega no B.
    await tick();
    await b.setDone(pb.slots.single.block, monday, false);
    await syncB.syncNow();
    await syncA.syncNow();
    expect((await plan(a)).done, isEmpty);

    await tick();
    await a.deleteSubject((await plan(a)).slots.single.subject);
    await syncA.syncNow();
    await syncB.syncNow();
    pb = await plan(b);
    expect(pb.slots, isEmpty);
    expect(pb.subjects.map((x) => x.name), ['Só do B']);

    await dbA.close();
    await dbB.close();
    await folder.delete(recursive: true);
  });

  test('blocos que se cruzam dividem a coluna', () {
    GridEntry e(String id, int start, int end) => GridEntry(
      id: id,
      day: 0,
      start: start,
      end: end,
      color: Colors.blue,
      title: id,
      semanticLabel: id,
      onTap: () {},
    );
    final a = e('a', 60, 180);
    final b = e('b', 90, 120);
    final c = e('c', 120, 150);
    final d = e('d', 180, 240);
    final lanes = WeekGrid.lanes([d, c, b, a]);
    expect(lanes[a], (0, 2));
    expect(lanes[b], (1, 2));
    expect(lanes[c], (1, 2));
    expect(lanes[d], (0, 1));
  });

  for (final scale in [1.0, 1.6]) {
    testWidgets('blocos curtos cabem com letra $scale', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: Scaffold(
              body: SizedBox(
                width: 360,
                height: 500,
                child: WeekGrid(
                  days: [for (var i = 0; i < 7; i++) const GridDay(label: 'S')],
                  entries: [
                    for (final (i, m) in [10, 20, 30, 45, 60, 90, 240].indexed)
                      GridEntry(
                        id: i,
                        day: i,
                        start: 480,
                        end: 480 + m,
                        color: Colors.blue,
                        title: 'Inglês/Espanhol avançado',
                        subtitle: 'Verbos irregulares',
                        semanticLabel: 'x',
                        onTap: () {},
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  for (final (name, size) in [
    ('celular', const Size(400, 860)),
    ('celular estreito', const Size(340, 640)),
    ('desktop', const Size(1280, 800)),
  ]) {
    testWidgets('liga em Ajustes, cria bloco e marca ($name)', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final db = AppDatabase(
        DatabaseConnection(
          NativeDatabase.memory(),
          closeStreamsSynchronously: true,
        ),
      );
      final tasks = TaskRepository(db, clock: () => now);
      final agenda = AgendaRepository(db, tasks, clock: () => now);
      Widget app(Widget home) => MaterialApp(
        theme: buildAppTheme(),
        locale: const Locale('pt', 'BR'),
        supportedLocales: const [Locale('pt', 'BR')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: home,
      );
      await tester.pumpWidget(
        app(
          Column(
            children: [
              Material(child: StudySwitchCard(repo: agenda.study)),
              Expanded(
                child: AgendaPage(repo: agenda, clock: () => now),
              ),
            ],
          ),
        ),
      );
      await settle(tester);
      expect(find.text('Estudos'), findsNothing);

      await tester.tap(find.byType(Switch));
      await settle(tester);
      await tester.tap(find.text('Estudos'));
      await settle(tester);
      expect(find.text('Monte o seu cronograma'), findsOneWidget);
      expect(find.text('28/12 – 3/1'), findsOneWidget);

      await tester.tap(find.text('Bloco'));
      await settle(tester);
      await tester.tap(find.text('Nova matéria'));
      await settle(tester);
      await tester.enterText(find.byType(TextField).last, 'Matemática');
      await tester.pump();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Salvar'),
        ),
      );
      await settle(tester);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Qua'));
      await tester.pump();
      await tester.ensureVisible(find.text('Salvar'));
      await tester.tap(find.text('Salvar'));
      await settle(tester);

      final plan = await tester.runAsync(
        () => agenda.study.loadPlan(monday, DateTime(2027, 1, 4)),
      );
      expect(plan!.slots.map((s) => s.block.weekday), [1, 3]);

      if (size.width < 840) {
        await tester.tap(find.byTooltip('Estudei Matemática'));
      } else {
        // No quadro: abre o bloco e marca ali.
        await tester.tap(find.text('Matemática').first);
        await settle(tester);
        await tester.tap(find.text('Estudei Matemática em 28/12'));
        await settle(tester);
        tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      }
      await settle(tester);
      expect(find.text('Hoje: tudo estudado! 🎉'), findsOneWidget);

      if (size.width < 840) {
        await tester.tap(find.byTooltip('Ver o quadro da semana'));
        await settle(tester);
      }
      expect(find.byType(WeekGrid), findsOneWidget);

      // O resumo aparece no mês; desligar tira a vista sem apagar nada.
      await tester.tap(find.text('Mês'));
      await settle(tester);
      expect(find.text('Estudos: 1 de 1'), findsOneWidget);
      await tester.tap(find.byType(Switch));
      await settle(tester);
      expect(find.text('Estudos'), findsNothing);
      expect(find.text('Estudos: 1 de 1'), findsNothing);
      expect(await tester.runAsync(agenda.study.subjects), hasLength(1));

      await tester.pumpWidget(const SizedBox());
      await db.close();
      await tester.pump(const Duration(seconds: 5));
    });
  }
}
