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

void main() {
  setUpAll(() => initializeDateFormatting('pt_BR'));

  group('normalizeTaskTitle', () {
    test('ignora maiúsculas, acentos, pontuação e espaços extras', () {
      expect(normalizeTaskTitle('  Lavar a LOUÇA!  '), 'lavar a louca');
      expect(normalizeTaskTitle('Ir   à academia'), 'ir a academia');
      expect(normalizeTaskTitle('Estudar - Cálculo'), 'estudar calculo');
      expect(normalizeTaskTitle('🍅 Foco'), 'foco');
      expect(normalizeTaskTitle('!!!'), '');
    });
  });

  group('compareTaskTitles', () {
    TitleMatch? cmp(String a, String b) =>
        compareTaskTitles(normalizeTaskTitle(a), normalizeTaskTitle(b));

    test('iguais depois de limpar', () {
      expect(cmp('Lavar louça', 'lavar  LOUCA'), TitleMatch.same);
    });

    test('uma letra de diferença em nome longo é parecido', () {
      expect(cmp('Lavar louça', 'Lavar louças'), TitleMatch.similar);
      expect(cmp('Estudar inglês', 'Estudra inglês'), null); // troca = 2
      expect(cmp('Estudar inglês', 'Estudar ingles'), TitleMatch.same);
      expect(cmp('Pagar conta', 'Pagar contas'), TitleMatch.similar);
      expect(cmp('Academia', 'Acadenia'), TitleMatch.similar);
    });

    test('números e nomes curtos não contam como parecidos', () {
      expect(cmp('Aula 1', 'Aula 2'), null);
      expect(cmp('Capítulo 1', 'Capítulo 10'), null);
      expect(cmp('Ler', 'Lei'), null);
      expect(cmp('Lavar louça', 'Lavar roupa'), null);
    });
  });

  group('findTitleClashes', () {
    late AppDatabase db;
    late TaskRepository repo;

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      repo = TaskRepository(db);
    });
    tearDown(() => db.close());

    test('acha pendentes iguais e parecidas, iguais primeiro', () async {
      final parecida = await repo.add(title: 'Lavar louças');
      final igual = await repo.add(title: 'LAVAR LOUÇA');
      await repo.add(title: 'Lavar roupa');
      final found = await repo.findTitleClashes('lavar louca');
      expect(found.map((c) => c.task.id), [igual, parecida]);
      expect(found.map((c) => c.match), [TitleMatch.same, TitleMatch.similar]);
    });

    test('feitas não contam (histórico da rotina)', () async {
      final now = DateTime(2026, 12, 15);
      repo = TaskRepository(db, clock: () => now);
      final id = await repo.add(
        title: 'Meditar',
        dueAt: now,
        recurrence: Recurrence(frequency: RepeatFrequency.diaria),
      );
      await repo.setDone(id, true); // nasce a de amanhã, pendente
      final found = await repo.findTitleClashes('Meditar');
      expect(found, hasLength(1));
      expect(found.single.task.completedAt, isNull);
    });

    test('ao renomear, a própria task não conta', () async {
      final id = await repo.add(title: 'Ler livro');
      expect(await repo.findTitleClashes('ler livro', exceptId: id), isEmpty);
      expect(await repo.findTitleClashes('ler livro'), hasLength(1));
    });
  });

  testWidgets('barra rápida avisa nome repetido: voltar, criar ou abrir', (
    tester,
  ) async {
    final db = AppDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    final tasks = TaskRepository(db);
    await tester.runAsync(() => tasks.add(title: 'Lavar louça'));
    await tester.pumpWidget(
      TdahApp(
        agenda: AgendaRepository(db, tasks),
        diary: DiaryRepository(db),
        tags: TagRepository(db),
        sync: SyncController(SyncRepository(db, deviceName: 'teste')),
        pomodoro: PomodoroController(PomodoroRepository(db, tasks)),
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> type(String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await settle();
    }

    Future<int> count() async =>
        (await tester.runAsync(() => db.select(db.tasks).get()))!.length;

    await settle();
    await type('lavar  LOUCA');
    expect(find.text('Já existe uma task com esse nome'), findsOneWidget);
    await tester.tap(find.text('Voltar'));
    await settle();
    expect(await count(), 1);

    await type('lavar  LOUCA');
    await tester.tap(find.text('Criar mesmo assim'));
    await settle();
    expect(await count(), 2);

    // Nome diferente: entra direto, sem aviso.
    await type('Comprar leite');
    expect(find.byType(AlertDialog), findsNothing);
    expect(await count(), 3);

    // Abrir a que já existe.
    await type('Comprar leites');
    expect(find.text('Já existe uma task parecida'), findsOneWidget);
    await tester.tap(find.text('Comprar leite').last);
    await settle();
    expect(find.text('Editar task'), findsOneWidget);
    expect(await count(), 3);

    await tester.pumpWidget(const SizedBox());
    await db.close();
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('editor: renomear para nome de outra avisa e troca para ela', (
    tester,
  ) async {
    final db = AppDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    final tasks = TaskRepository(db);
    late int beber;
    await tester.runAsync(() async {
      await tasks.add(title: 'Lavar louça');
      beber = await tasks.add(title: 'Beber água');
    });
    await tester.pumpWidget(
      TdahApp(
        agenda: AgendaRepository(db, tasks),
        diary: DiaryRepository(db),
        tags: TagRepository(db),
        sync: SyncController(SyncRepository(db, deviceName: 'teste')),
        pomodoro: PomodoroController(PomodoroRepository(db, tasks)),
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await settle();
    await tester.tap(find.text('Beber água'));
    await settle();
    expect(find.text('Editar task'), findsOneWidget);

    // Salvar sem mudar o nome não pergunta nada.
    await tester.ensureVisible(find.text('Salvar'));
    await tester.tap(find.text('Salvar'));
    await settle();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Editar task'), findsNothing);

    await tester.tap(find.text('Beber água'));
    await settle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Beber água'),
      'LAVAR LOUÇA',
    );
    await tester.ensureVisible(find.text('Salvar'));
    await tester.tap(find.text('Salvar'));
    await settle();
    expect(find.text('Salvar mesmo assim'), findsOneWidget);

    // Abrir a existente: o editor troca para "Lavar louça" sem salvar.
    await tester.tap(find.text('Lavar louça').last);
    await settle();
    expect(find.text('Editar task'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Lavar louça'), findsOneWidget);
    final kept = await tester.runAsync(() => tasks.getById(beber));
    expect(kept!.title, 'Beber água');

    await tester.pumpWidget(const SizedBox());
    await db.close();
    await tester.pump(const Duration(seconds: 5));
  });
}
