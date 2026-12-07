import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdah_app/data/attachment_store.dart';
import 'package:tdah_app/data/board_repository.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/recurrence.dart';
import 'package:tdah_app/data/sync_repository.dart';
import 'package:tdah_app/data/task_repository.dart';

/// Quadro ligado a uma task (de rotina): marcar item de checklist conta
/// como feita a task do dia.
void main() {
  late AppDatabase db;
  late TaskRepository tasks;
  late BoardRepository boards;
  late Directory dir;
  // Segunda-feira, 7 de dezembro de 2026.
  var now = DateTime(2026, 12, 7, 15);

  final weekdays = Recurrence(
    frequency: RepeatFrequency.semanal,
    weekdays: {1, 2, 3, 4, 5},
  );

  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  setUp(() async {
    now = DateTime(2026, 12, 7, 15);
    dir = await Directory.systemTemp.createTemp('tdah_quadro_task_');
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

  /// Quadro "Scitec" com um cartão e uma checklist de três itens.
  Future<(int, List<int>)> scitec() async {
    final board = await boards.addBoard('Scitec');
    final v = (await boards.loadBoard(board))!;
    final card = await boards.addCard(v.columns[1].list.id, 'Site tutorial');
    final list = await boards.addChecklist(card, 'Checklist');
    final items = [
      for (final t in ['Mostrar o caminho do portal', 'Subir os nodes', 'Abas'])
        await boards.addChecklistItem(list, t),
    ];
    return (board, items);
  }

  Future<int> estagio({DateTime? due}) => tasks.add(
    title: 'Estágio',
    dueAt: due ?? DateTime(2026, 12, 7, 8),
    dueHasTime: true,
    recurrence: weekdays,
  );

  test('marcar um item conclui a rotina de hoje e nasce a próxima', () async {
    final (board, items) = await scitec();
    final task = await estagio();
    await boards.linkBoardTask(board, task);

    final done = await boards.setChecklistItemDone(items[0], true);
    expect(done!.id, task);
    expect(done.completedAt, now);
    final pending = await tasks.watch(TaskFilter.pendentes).first;
    expect(pending.single.title, 'Estágio');
    expect(pending.single.dueAt, DateTime(2026, 12, 8, 8));

    // O quadro mostra a próxima (terça), já feita a de hoje.
    final view = (await boards.loadBoard(board))!;
    expect(view.task!.dueAt, DateTime(2026, 12, 8, 8));

    // Outro item no mesmo dia não adianta a de amanhã.
    expect(await boards.setChecklistItemDone(items[1], true), isNull);
    expect(await tasks.watch(TaskFilter.pendentes).first, hasLength(1));

    // Desmarcar o item não mexe na task.
    expect(await boards.setChecklistItemDone(items[0], false), isNull);
    expect((await tasks.getById(task))!.completedAt, isNotNull);
  });

  test('no dia seguinte segue a ligação até a ocorrência atual', () async {
    final (board, items) = await scitec();
    final task = await estagio();
    await boards.linkBoardTask(board, task);
    await boards.setChecklistItemDone(items[0], true);

    now = DateTime(2026, 12, 8, 10);
    final done = await boards.setChecklistItemDone(items[1], true);
    expect(done!.title, 'Estágio');
    expect(done.dueAt, DateTime(2026, 12, 8, 8));
    final pending = await tasks.watch(TaskFilter.pendentes).first;
    expect(pending.single.dueAt, DateTime(2026, 12, 9, 8));
  });

  test('atrasada vem para hoje (dias perdidos não viram feitos)', () async {
    final (board, items) = await scitec();
    // Ficou pendente desde sexta.
    final task = await estagio(due: DateTime(2026, 12, 4, 8));
    await boards.linkBoardTask(board, task);

    final done = await boards.setChecklistItemDone(items[0], true);
    expect(done!.dueAt, DateTime(2026, 12, 7, 8));
    final pending = await tasks.watch(TaskFilter.pendentes).first;
    expect(pending.single.dueAt, DateTime(2026, 12, 8, 8));
  });

  test('task marcada para depois de hoje fica como está', () async {
    final (board, items) = await scitec();
    final task = await estagio(due: DateTime(2026, 12, 8, 8));
    await boards.linkBoardTask(board, task);
    expect(await boards.setChecklistItemDone(items[0], true), isNull);
    expect((await tasks.getById(task))!.completedAt, isNull);
  });

  test('desfazer volta a task e tira a próxima', () async {
    final (board, items) = await scitec();
    final task = await estagio();
    await boards.linkBoardTask(board, task);
    final done = await boards.setChecklistItemDone(items[0], true);
    await tasks.setDone(done!.id, false);
    final pending = await tasks.watch(TaskFilter.pendentes).first;
    expect(pending.single.id, task);
  });

  test('quadro sem task ligada não mexe em nada', () async {
    final (_, items) = await scitec();
    final task = await estagio();
    expect(await boards.setChecklistItemDone(items[0], true), isNull);
    expect((await tasks.getById(task))!.completedAt, isNull);
  });

  test('ligação viaja na sincronização', () async {
    final root = await Directory.systemTemp.createTemp('tdah_sync_qt_');
    final folder = Directory('${root.path}/pasta')..createSync();
    final other = AppDatabase(NativeDatabase.memory());
    final otherTasks = TaskRepository(other, clock: () => now);
    final otherBoards = BoardRepository(other, otherTasks, clock: () => now);
    final syncA = SyncRepository(db, clock: () => now, deviceName: 'A');
    final syncB = SyncRepository(other, clock: () => now, deviceName: 'B');
    await syncA.setFolder(folder.path);
    await syncB.setFolder(folder.path);

    final (board, _) = await scitec();
    await boards.linkBoardTask(board, await estagio());
    await syncA.syncNow();
    await syncB.syncNow();

    final b = (await otherBoards.loadBoards()).single.board;
    final view = (await otherBoards.loadBoard(b.id))!;
    expect(view.task!.title, 'Estágio');

    // Desligar num aparelho desliga no outro.
    now = now.add(const Duration(minutes: 1));
    await otherBoards.linkBoardTask(b.id, null);
    await syncB.syncNow();
    await syncA.syncNow();
    expect((await boards.getBoard(board))!.taskId, isNull);

    await other.close();
    await root.delete(recursive: true);
  });

  test(
    'migração da versão 8 acrescenta a ligação sem perder quadros',
    () async {
      final tmp = await Directory.systemTemp.createTemp('tdah_v8_');
      final file = File('${tmp.path}/v8.sqlite');
      final old = AppDatabase(NativeDatabase(file));
      await BoardRepository(old, TaskRepository(old)).addBoard('Scitec');
      for (final sql in [
        'ALTER TABLE boards DROP COLUMN task_id',
        'PRAGMA user_version = 8',
      ]) {
        await old.customStatement(sql);
      }
      await old.close();

      final migrated = AppDatabase(NativeDatabase(file));
      final repo = BoardRepository(migrated, TaskRepository(migrated));
      final board = (await repo.loadBoards()).single.board;
      expect(board.name, 'Scitec');
      expect(board.taskId, isNull);
      await migrated.close();
      await tmp.delete(recursive: true);
    },
  );
}
