import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tdah_app/app.dart';
import 'package:tdah_app/data/agenda_repository.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/diary_repository.dart';
import 'package:tdah_app/data/pomodoro_repository.dart';
import 'package:tdah_app/data/sync_repository.dart';
import 'package:tdah_app/data/tag_repository.dart';
import 'package:tdah_app/data/task_repository.dart';
import 'package:tdah_app/features/pomodoro/pomodoro_controller.dart';
import 'package:tdah_app/features/sync/sync_controller.dart';

AppDatabase _memoryDb() => AppDatabase(
  DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true),
);

void main() {
  setUpAll(() => initializeDateFormatting('pt_BR'));

  group('lista por tag', () {
    late AppDatabase db;
    late TaskRepository tasks;
    late TagRepository tags;

    setUp(() {
      db = _memoryDb();
      tasks = TaskRepository(db);
      tags = TagRepository(db);
    });
    tearDown(() => db.close());

    test('agrupa por tag e ordena por importância', () async {
      final casa = await tags.create('Casa');
      final estudo = await tags.create('Estudo');
      final a = await tasks.add(title: 'a', priority: TaskPriority.baixa);
      final b = await tasks.add(title: 'b', priority: TaskPriority.alta);
      final c = await tasks.add(title: 'c');
      final d = await tasks.add(title: 'd', priority: TaskPriority.alta);
      await tasks.add(title: 'sem', priority: TaskPriority.baixa);
      await tags.setTags(TagTarget.task, a, [estudo]);
      await tags.setTags(TagTarget.task, b, [estudo]);
      await tags.setTags(TagTarget.task, c, [casa]);
      await tags.setTags(TagTarget.task, d, [estudo]);

      final groups = await tasks.watchByTag(TaskFilter.hoje).first;
      List<String> titles(TaskTagGroup g) => [
        for (final i in g.items) i.task.title,
      ];
      expect([for (final g in groups) g.tag?.name], ['Casa', 'Estudo', null]);
      expect(titles(groups[0]), ['c']);
      // Importante (na ordem da lista normal), meio importante, não importante.
      expect(titles(groups[1]), ['b', 'd', 'a']);
      expect(titles(groups[2]), ['sem']);
    });

    test('acompanha mudança de tags', () async {
      final casa = await tags.create('Casa');
      final id = await tasks.add(title: 'Lavar louça');
      final stream = tasks.watchByTag(TaskFilter.hoje);
      final seen = <List<String?>>[];
      final sub = stream.listen(
        (g) => seen.add([for (final x in g) x.tag?.name]),
      );
      await pumpEventQueue();
      await tags.setTags(TagTarget.task, id, [casa]);
      await pumpEventQueue();
      await sub.cancel();
      expect(seen.first, [null]);
      expect(seen.last, ['Casa']);
    });

    test('o ajuste fica salvo', () async {
      expect(await tasks.watchGroupByTag().first, isFalse);
      await tasks.setGroupByTag(true);
      expect(await tasks.watchGroupByTag().first, isTrue);
      await tasks.setGroupByTag(false);
      expect(await tasks.watchGroupByTag().first, isFalse);
    });

    test('task com várias tags (dado antigo) aparece uma vez só', () async {
      final casa = await tags.create('Casa');
      final estudo = await tags.create('Estudo');
      final id = await tasks.add(title: 'c');
      await tags.setTags(TagTarget.task, id, [estudo]);
      final c = (await tasks.getById(id))!;
      final groups = TaskRepository.groupByTag(
        [TaskItem(c)],
        {
          id: [(await tags.getById(estudo))!, (await tags.getById(casa))!],
        },
      );
      expect([for (final g in groups) g.tag?.name], ['Casa']);
      expect(groups.single.items.single.task.title, 'c');
    });

    test('tags de nome parecido ficam em grupos separados', () {
      Tag tag(int id, String name) => Tag(
        id: id,
        syncId: '$id',
        name: name,
        color: 0xFF3F7FBF,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );
      Task task(int id) => Task(
        id: id,
        syncId: 't$id',
        title: 't$id',
        priority: TaskPriority.normal,
        dueHasTime: false,
        estimatedPomodoros: 0,
        completedPomodoros: 0,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );
      final groups = TaskRepository.groupByTag(
        [TaskItem(task(1)), TaskItem(task(2))],
        {
          1: [tag(1, 'Tag 1')],
          2: [tag(2, 'tag 1')],
        },
      );
      expect(groups.length, 2);
      expect(groups[0].items.single.task.id, 1);
      expect(groups[1].items.single.task.id, 2);
    });
  });

  testWidgets('botão da barra organiza a lista por tag', (tester) async {
    final db = _memoryDb();
    final tasks = TaskRepository(db);
    final tagRepo = TagRepository(db);
    await tester.runAsync(() async {
      final casa = await tagRepo.create('Casa');
      final a = await tasks.add(title: 'Varrer', priority: TaskPriority.baixa);
      await tasks.add(title: 'Pagar conta', priority: TaskPriority.alta);
      final c = await tasks.add(
        title: 'Lavar louça',
        priority: TaskPriority.alta,
      );
      await tagRepo.setTags(TagTarget.task, a, [casa]);
      await tagRepo.setTags(TagTarget.task, c, [casa]);
    });
    await tester.pumpWidget(
      TdahApp(
        agenda: AgendaRepository(db, tasks),
        diary: DiaryRepository(db),
        tags: tagRepo,
        sync: SyncController(SyncRepository(db, deviceName: 'teste')),
        pomodoro: PomodoroController(PomodoroRepository(db, tasks)),
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(() => Future.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await settle();
    expect(find.text('Sem tag'), findsNothing);

    await tester.tap(find.byTooltip('Organizar por tag'));
    await settle();
    expect(find.text('Casa'), findsWidgets);
    expect(find.text('Sem tag'), findsOneWidget);
    expect(find.text('IMPORTANTE'), findsWidgets);
    expect(find.text('NÃO IMPORTANTE'), findsOneWidget);
    // Na tag Casa a importante vem antes da não importante.
    final louca = tester.getTopLeft(find.text('Lavar louça')).dy;
    final varrer = tester.getTopLeft(find.text('Varrer')).dy;
    final conta = tester.getTopLeft(find.text('Pagar conta')).dy;
    expect(louca, lessThan(varrer));
    expect(varrer, lessThan(conta));

    await tester.tap(find.byTooltip('Voltar para a lista normal'));
    await settle();
    expect(find.text('Sem tag'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await db.close();
    await tester.pump(const Duration(seconds: 5));
  });
}
