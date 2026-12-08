import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/task_repository.dart';

void main() {
  late AppDatabase db;
  late TaskRepository repo;
  // Terça-feira, 8/12/2026, 10h.
  var now = DateTime(2026, 12, 8, 10);

  setUp(() {
    now = DateTime(2026, 12, 8, 10);
    db = AppDatabase(NativeDatabase.memory());
    repo = TaskRepository(db, clock: () => now);
  });

  tearDown(() => db.close());

  Future<List<String>> titles(TaskFilter f) async =>
      (await repo.watchItems(f).first).map((i) => i.task.title).toList();

  final daily = Recurrence(frequency: RepeatFrequency.diaria);

  group('Hoje', () {
    test('sem data entra em Hoje; atrasada avulsa fica só em Todas', () async {
      await repo.add(title: 'geral');
      await repo.add(title: 'hoje', dueAt: DateTime(2026, 12, 8));
      await repo.add(title: 'ontem', dueAt: DateTime(2026, 12, 7));
      await repo.add(title: 'amanhã', dueAt: DateTime(2026, 12, 9));

      expect(await titles(TaskFilter.hoje), ['hoje', 'geral']);
      expect(await titles(TaskFilter.proximas), ['amanhã']);
      expect(await titles(TaskFilter.pendentes), [
        'ontem',
        'hoje',
        'amanhã',
        'geral',
      ]);
      expect(await repo.watchTodayCount().first, 2);
    });

    test('subtask sem data de uma mãe pendente não aparece solta', () async {
      final mae = await repo.add(
        title: 'viagem',
        dueAt: DateTime(2026, 12, 20),
      );
      await repo.add(title: 'mala', parentId: mae);
      final solta = await repo.add(title: 'avulsa');
      await repo.add(title: 'passo', parentId: solta);

      // "avulsa" aparece (sem data = geral) com o passo dentro dela.
      expect(await titles(TaskFilter.hoje), ['avulsa']);
      expect(await titles(TaskFilter.proximas), ['viagem']);
    });
  });

  group('rotina atrasada pula para a próxima data', () {
    test('diária de dias atrás vem para hoje, com o horário', () async {
      final id = await repo.add(
        title: 'remédio',
        dueAt: DateTime(2026, 12, 5, 21),
        dueHasTime: true,
        recurrence: daily,
      );
      expect(await repo.rollOverdueRoutines(), 1);
      final t = (await repo.getById(id))!;
      expect(t.dueAt, DateTime(2026, 12, 8, 21));
      expect(t.updatedAt, now);
      expect(t.completedAt, isNull);
      expect(await titles(TaskFilter.hoje), ['remédio']);

      // Rodar de novo não muda nada.
      expect(await repo.rollOverdueRoutines(), 0);
    });

    test('de hoje com hora que já passou continua hoje', () async {
      final id = await repo.add(
        title: 'café',
        dueAt: DateTime(2026, 12, 8, 7),
        dueHasTime: true,
        recurrence: daily,
      );
      expect(await repo.rollOverdueRoutines(), 0);
      expect((await repo.getById(id))!.dueAt, DateTime(2026, 12, 8, 7));
    });

    test('semanal pula para a próxima semana, não para hoje', () async {
      // Segunda passada; hoje é terça.
      final id = await repo.add(
        title: 'academia',
        dueAt: DateTime(2026, 12, 7),
        recurrence: Recurrence(frequency: RepeatFrequency.semanal),
      );
      await repo.rollOverdueRoutines();
      expect((await repo.getById(id))!.dueAt, DateTime(2026, 12, 14));
      expect(await titles(TaskFilter.hoje), isEmpty);
      expect(await titles(TaskFilter.proximas), ['academia']);
    });

    test('subtasks andam junto e voltam a ficar pendentes', () async {
      final mae = await repo.add(
        title: 'faxina',
        dueAt: DateTime(2026, 12, 6),
        recurrence: daily,
      );
      final a = await repo.add(title: 'varrer', parentId: mae);
      final b = await repo.add(
        title: 'lixo',
        parentId: mae,
        dueAt: DateTime(2026, 12, 6, 19),
        dueHasTime: true,
      );
      await repo.setDone(a, true);

      await repo.rollOverdueRoutines();
      expect((await repo.getById(mae))!.dueAt, DateTime(2026, 12, 8));
      expect((await repo.getById(a))!.completedAt, isNull);
      expect((await repo.getById(b))!.dueAt, DateTime(2026, 12, 8, 19));
      // Nada foi duplicado.
      expect(await db.select(db.tasks).get(), hasLength(3));
    });

    test('task avulsa e rotina que já acabou ficam como estão', () async {
      final avulsa = await repo.add(
        title: 'avulsa',
        dueAt: DateTime(2026, 12, 1),
      );
      final acabou = await repo.add(
        title: 'curso',
        dueAt: DateTime(2026, 12, 1),
        recurrence: daily.copyWith(until: () => DateTime(2026, 12, 3)),
      );
      expect(await repo.rollOverdueRoutines(), 0);
      expect((await repo.getById(avulsa))!.dueAt, DateTime(2026, 12, 1));
      expect((await repo.getById(acabou))!.dueAt, DateTime(2026, 12, 1));
    });
  });

  group('rotina pausada', () {
    test('some de Hoje, Próximas e da agenda, mas fica em Todas', () async {
      final id = await repo.add(
        title: 'inglês',
        dueAt: DateTime(2026, 12, 8),
        recurrence: daily.copyWith(paused: true),
      );
      await repo.add(title: 'vocabulário', parentId: id, dueAt: now);
      expect(await titles(TaskFilter.hoje), isEmpty);
      expect(await titles(TaskFilter.proximas), isEmpty);
      expect(await titles(TaskFilter.pendentes), ['inglês']);
      expect(
        await repo.between(DateTime(2026, 12, 1), DateTime(2026, 12, 31)),
        isEmpty,
      );
    });

    test('não anda enquanto pausada; ao reativar pula para hoje', () async {
      final id = await repo.add(
        title: 'inglês',
        dueAt: DateTime(2026, 12, 2),
        recurrence: daily.copyWith(paused: true),
      );
      expect(await repo.rollOverdueRoutines(), 0);
      final t = (await repo.getById(id))!;
      expect(t.recurrence!.paused, isTrue);
      expect(t.dueAt, DateTime(2026, 12, 2));

      await repo.save(
        t.copyWith(recurrence: Value(t.recurrence!.copyWith(paused: false))),
      );
      expect(await repo.rollOverdueRoutines(), 1);
      expect((await repo.getById(id))!.dueAt, DateTime(2026, 12, 8));
      expect(await titles(TaskFilter.hoje), ['inglês']);
    });

    test('a pausa é salva no texto da regra', () {
      final r = daily.copyWith(paused: true);
      expect(r.encode(), 'f=diaria;i=1;p=1');
      expect(Recurrence.decode(r.encode()).paused, isTrue);
      expect(Recurrence.decode('f=diaria;i=1').paused, isFalse);
      expect(r == daily, isFalse);
    });
  });
}
