import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdah_app/data/attachment_store.dart';
import 'package:tdah_app/data/board_repository.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/task_repository.dart';

void main() {
  late AppDatabase db;
  late TaskRepository tasks;
  late BoardRepository boards;
  late Directory dir;
  var now = DateTime(2026, 12, 7, 9);

  setUp(() async {
    now = DateTime(2026, 12, 7, 9);
    dir = await Directory.systemTemp.createTemp('tdah_ordem_');
    db = AppDatabase(NativeDatabase.memory());
    tasks = TaskRepository(db, clock: () => now);
    boards = BoardRepository(
      db,
      tasks,
      clock: () => now,
      files: AttachmentStore(() async => dir),
    );
  });

  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  Future<List<String>> titles(TaskFilter f) async =>
      (await tasks.watch(f).first).map((t) => t.title).toList();

  test('ordem à mão vale no dia e a task nova vai para o fim', () async {
    final today = DateTime(2026, 12, 7);
    final a = await tasks.add(
      title: 'reunião 8h',
      dueAt: DateTime(2026, 12, 7, 8),
      dueHasTime: true,
    );
    final b = await tasks.add(title: 'remédio', dueAt: today);
    final c = await tasks.add(title: 'atrasada', dueAt: DateTime(2026, 12, 5));
    expect(await titles(TaskFilter.pendentes), [
      'atrasada',
      'remédio',
      'reunião 8h',
    ]);

    // Atrasada conta como hoje na ordem (em "Todas"): dá para pôr depois
    // das de hoje.
    await tasks.reorder([b, a, c]);
    expect(await titles(TaskFilter.pendentes), [
      'remédio',
      'reunião 8h',
      'atrasada',
    ]);

    await tasks.add(title: 'nova', dueAt: today);
    expect(await titles(TaskFilter.pendentes), [
      'remédio',
      'reunião 8h',
      'atrasada',
      'nova',
    ]);

    // Em "Hoje" a atrasada não aparece (fica só em "Todas").
    expect(await titles(TaskFilter.hoje), ['remédio', 'reunião 8h', 'nova']);

    // Em "Todas" a ordem é a mesma dentro do dia; outros dias à parte.
    await tasks.add(title: 'amanhã', dueAt: DateTime(2026, 12, 8));
    await tasks.add(title: 'sem data');
    expect(await titles(TaskFilter.pendentes), [
      'remédio',
      'reunião 8h',
      'atrasada',
      'nova',
      'amanhã',
      'sem data',
    ]);
  });

  test('reordenar só grava quem mudou de lugar', () async {
    final a = await tasks.add(title: 'a');
    final b = await tasks.add(title: 'b');
    await tasks.reorder([a, b]);
    final before = (await tasks.getById(a))!.updatedAt;
    now = now.add(const Duration(minutes: 1));
    await tasks.reorder([a, b]);
    expect((await tasks.getById(a))!.updatedAt, before);
    await tasks.reorder([b, a]);
    expect((await tasks.getById(a))!.updatedAt, now);
    expect(await titles(TaskFilter.pendentes), ['b', 'a']);
  });

  test('a próxima da rotina fica no mesmo lugar, com as subtasks', () async {
    final daily = Recurrence(frequency: RepeatFrequency.diaria);
    final today = DateTime(2026, 12, 7);
    final agua = await tasks.add(
      title: 'beber água',
      dueAt: today,
      recurrence: daily,
    );
    final remedio = await tasks.add(
      title: 'remédio',
      dueAt: today,
      recurrence: daily,
    );
    final s1 = await tasks.add(title: 'passo 1', parentId: remedio);
    final s2 = await tasks.add(title: 'passo 2', parentId: remedio);
    await tasks.reorder([remedio, agua]);
    await tasks.reorder([s2, s1]);
    expect((await tasks.subtasksOf(remedio)).map((t) => t.title), [
      'passo 2',
      'passo 1',
    ]);

    await tasks.setDone(remedio, true);
    await tasks.setDone(agua, true);
    expect(await titles(TaskFilter.proximas), ['remédio', 'beber água']);
    final next = (await tasks.watch(TaskFilter.proximas).first).first;
    expect((await tasks.subtasksOf(next.id)).map((t) => t.title), [
      'passo 2',
      'passo 1',
    ]);
  });

  test('itens da checklist mudam de lugar', () async {
    final id = await boards.addBoard('P');
    final v = (await boards.loadBoard(id))!;
    final card = await boards.addCard(v.columns[0].list.id, 'C');
    final list = await boards.addChecklist(card, 'Passos');
    final i1 = await boards.addChecklistItem(list, 'um');
    await boards.addChecklistItem(list, 'dois');
    final i3 = await boards.addChecklistItem(list, 'três');

    Future<List<String>> items() async => [
      for (final i in (await boards.loadCard(card))!.checklists.single.items)
        i.content,
    ];

    await boards.moveChecklistItem(i3, 0);
    expect(await items(), ['três', 'um', 'dois']);
    await boards.moveChecklistItem(i1, 2);
    expect(await items(), ['três', 'dois', 'um']);
  });

  test('cartão sobe e desce na lista pelo menu', () async {
    final id = await boards.addBoard('P');
    var v = (await boards.loadBoard(id))!;
    final listId = v.columns[0].list.id;
    final a = await boards.addCard(listId, 'A');
    await boards.addCard(listId, 'B');
    final c = await boards.addCard(listId, 'C');

    Future<List<String>> cards() async => [
      for (final s in (await boards.loadBoard(id))!.columns[0].cards)
        s.card.title,
    ];

    await boards.moveCardBy(c, -1);
    expect(await cards(), ['A', 'C', 'B']);
    await boards.moveCardBy(a, -1); // já é o primeiro
    expect(await cards(), ['A', 'C', 'B']);
    await boards.moveCardBy(a, 1);
    expect(await cards(), ['C', 'A', 'B']);
    v = (await boards.loadBoard(id))!;
    expect(v.columns[0].cards.length, 3);
  });

  test('migração da versão 10 acrescenta a ordem sem perder tasks', () async {
    final tmp = await Directory.systemTemp.createTemp('tdah_v10_');
    final file = File('${tmp.path}/v10.sqlite');
    final old = AppDatabase(NativeDatabase(file));
    await TaskRepository(old).add(title: 'antiga');
    for (final sql in [
      'ALTER TABLE tasks DROP COLUMN position',
      'PRAGMA user_version = 10',
    ]) {
      await old.customStatement(sql);
    }
    await old.close();

    final migrated = AppDatabase(NativeDatabase(file));
    final t = (await migrated.select(migrated.tasks).get()).single;
    expect(t.title, 'antiga');
    expect(t.position, isNull);
    await migrated.close();
    await tmp.delete(recursive: true);
  });
}
