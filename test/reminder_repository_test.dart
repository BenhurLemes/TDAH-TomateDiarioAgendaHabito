import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:tdah_app/data/agenda_repository.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/pomodoro_repository.dart';
import 'package:tdah_app/data/reminder_repository.dart';
import 'package:tdah_app/data/task_repository.dart';

void main() {
  late AppDatabase db;
  late TaskRepository tasks;
  late AgendaRepository agenda;
  late ReminderRepository repo;
  late DateTime now;

  setUpAll(() => initializeDateFormatting('pt_BR'));

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime(2026, 12, 1, 9); // terça
    tasks = TaskRepository(db, clock: () => now);
    agenda = AgendaRepository(db, tasks, clock: () => now);
    repo = ReminderRepository(db, agenda, clock: () => now);
  });

  tearDown(() => db.close());

  test(
    'compromisso avisa minutos antes; os que já passaram ficam de fora',
    () async {
      await agenda.addEvent(
        title: 'Dentista',
        startAt: DateTime(2026, 12, 1, 14),
      );
      await agenda.addEvent(title: 'Passou', startAt: DateTime(2026, 12, 1, 8));

      final list = await repo.planAgenda(const ReminderSettings());
      expect(list, hasLength(1));
      expect(list.single.title, 'Dentista');
      expect(list.single.at, DateTime(2026, 12, 1, 13, 50));
      expect(list.single.body, 'Começa às 14:00 (em 10 min)');
    },
  );

  test(
    'evento repetido gera um aviso por ocorrência, sem os dias pulados',
    () async {
      final id = await agenda.addEvent(
        title: 'Remédio',
        startAt: DateTime(2026, 12, 1, 20),
        recurrence: Recurrence(frequency: RepeatFrequency.diaria),
      );
      final event = (await agenda.getEvent(id))!;
      await agenda.deleteEvent(
        event,
        occurrence: DateTime(2026, 12, 2, 20),
        scope: DeleteScope.thisOne,
      );

      final list = await repo.planAgenda(
        const ReminderSettings(eventMinutesBefore: 0),
      );
      final days = list.map((r) => r.at).toList();
      expect(days.first, DateTime(2026, 12, 1, 20));
      expect(days, isNot(contains(DateTime(2026, 12, 2, 20))));
      expect(days, contains(DateTime(2026, 12, 3, 20)));
      // Números diferentes por ocorrência, e iguais se planejar de novo.
      expect(list.map((r) => r.id).toSet(), hasLength(list.length));
      final again = await repo.planAgenda(
        const ReminderSettings(eventMinutesBefore: 0),
      );
      expect(again.map((r) => r.id), list.map((r) => r.id));
    },
  );

  test('tasks: com horário, sem horário (dia todo) e concluídas', () async {
    await tasks.add(
      title: 'Pagar conta',
      dueAt: DateTime(2026, 12, 1, 18),
      dueHasTime: true,
    );
    await tasks.add(title: 'Lavar roupa', dueAt: DateTime(2026, 12, 2));
    final done = await tasks.add(
      title: 'Feita',
      dueAt: DateTime(2026, 12, 1, 19),
      dueHasTime: true,
    );
    await tasks.setDone(done, true);
    await tasks.add(title: 'Sem data');

    final list = await repo.planAgenda(const ReminderSettings());
    expect(list.map((r) => (r.title, r.at)), [
      ('Pagar conta', DateTime(2026, 12, 1, 18)),
      ('Pagar conta', DateTime(2026, 12, 1, 18, 30)),
      ('Lavar roupa', DateTime(2026, 12, 2, 8)),
    ]);
    expect(list.first.body, 'Task para agora (18:00)');
    expect(list[1].body, 'Task atrasada: era para começar às 18:00');

    // Desligar o dia todo tira a task sem horário.
    final noAllDay = await repo.planAgenda(
      const ReminderSettings().copyWith(allDayHour: () => null),
    );
    expect(noAllDay.map((r) => r.title), ['Pagar conta', 'Pagar conta']);

    // Desligar tasks tira tudo.
    expect(
      await repo.planAgenda(const ReminderSettings(tasks: false)),
      isEmpty,
    );
  });

  test('lembrete próprio da task vale no lugar do padrão', () async {
    await tasks.add(
      title: 'Consulta',
      dueAt: DateTime(2026, 12, 1, 15),
      dueHasTime: true,
      reminderMinutes: 30,
    );
    await tasks.add(
      title: 'Prova',
      dueAt: DateTime(2026, 12, 4, 10),
      dueHasTime: true,
      reminderMinutes: 1440,
    );
    await tasks.add(
      title: 'Boleto',
      dueAt: DateTime(2026, 12, 3),
      reminderMinutes: 1440,
    );
    await tasks.add(
      title: 'Quieta',
      dueAt: DateTime(2026, 12, 1, 16),
      dueHasTime: true,
      reminderMinutes: noTaskReminder,
    );

    // Sem aviso de "dia todo" nos ajustes: o lembrete próprio ainda vale
    // (às 8h), como nos cartões.
    final list = await repo.planAgenda(
      const ReminderSettings().copyWith(allDayHour: () => null),
    );
    expect(
      list
          .where((r) => r.at.day < 3 || r.title != 'Prova')
          .map((r) => (r.title, r.at, r.body)),
      [
        (
          'Consulta',
          DateTime(2026, 12, 1, 14, 30),
          'Task às 15:00 (em 30 min)',
        ),
        ('Consulta', DateTime(2026, 12, 1, 15), 'Hora de começar (15:00)'),
        (
          'Consulta',
          DateTime(2026, 12, 1, 15, 30),
          'Task atrasada: era para começar às 15:00',
        ),
        ('Boleto', DateTime(2026, 12, 2, 8), 'Task para amanhã'),
      ],
    );
    expect(list.where((r) => r.title == 'Prova').map((r) => r.at), [
      DateTime(2026, 12, 3, 10),
      DateTime(2026, 12, 4, 10),
      DateTime(2026, 12, 4, 10, 30),
    ]);
    // "Sem lembrete" não avisa nem a hora nem o atraso.
    expect(list.where((r) => r.title == 'Quieta'), isEmpty);
  });

  test(
    'aviso de atrasada: 30 min depois, sem repetir e pode desligar',
    () async {
      now = DateTime(2026, 12, 1, 9, 10);
      // Começava às 9h: o aviso da hora já passou, o de atrasada ainda vem.
      await tasks.add(
        title: 'Estudar',
        dueAt: DateTime(2026, 12, 1, 9),
        dueHasTime: true,
      );
      // Sem horário não tem atraso de 30 min.
      await tasks.add(title: 'Dia todo', dueAt: DateTime(2026, 12, 1));

      final list = await repo.planAgenda(
        const ReminderSettings().copyWith(allDayHour: () => null),
      );
      expect(list.map((r) => (r.title, r.at)), [
        ('Estudar', DateTime(2026, 12, 1, 9, 30)),
      ]);
      expect(list.single.channel, ReminderChannel.lembretes);

      // Passou dos 30 min: nada mais (só avisa uma vez).
      now = DateTime(2026, 12, 1, 9, 31);
      expect(
        await repo.planAgenda(
          const ReminderSettings().copyWith(allDayHour: () => null),
        ),
        isEmpty,
      );

      now = DateTime(2026, 12, 1, 8);
      final off = await repo.planAgenda(
        const ReminderSettings(taskLate: false)
            .copyWith(allDayHour: () => null),
      );
      expect(off.map((r) => r.at), [DateTime(2026, 12, 1, 9)]);
    },
  );

  test('task das 23:50 de ontem ainda avisa o atraso à 00:20', () async {
    now = DateTime(2026, 12, 2, 0, 5);
    await tasks.add(
      title: 'Tarde',
      dueAt: DateTime(2026, 12, 1, 23, 50),
      dueHasTime: true,
    );
    final list = await repo.planAgenda(const ReminderSettings());
    expect(list.map((r) => r.at), [DateTime(2026, 12, 2, 0, 20)]);
  });

  test('rotina leva o lembrete para a próxima', () async {
    final id = await tasks.add(
      title: 'Remédio',
      dueAt: DateTime(2026, 12, 1, 20),
      dueHasTime: true,
      reminderMinutes: 5,
      recurrence: Recurrence(frequency: RepeatFrequency.diaria),
    );
    await tasks.setDone(id, true);
    final next = (await db.select(db.tasks).get()).firstWhere(
      (t) => t.completedAt == null,
    );
    expect(next.reminderMinutes, 5);
    final list = await repo.planAgenda(const ReminderSettings());
    expect(list.first.at, DateTime(2026, 12, 2, 19, 55));
  });

  test('ajustes são salvos e lidos', () async {
    expect(await repo.loadSettings(), const ReminderSettings());
    const s = ReminderSettings(
      pomodoro: false,
      eventMinutesBefore: 30,
      allDayHour: null,
      taskLate: false,
    );
    await repo.saveSettings(s);
    expect(await repo.loadSettings(), s);
  });

  test('pomodoro: no foco avisa o fim dele e o fim da pausa seguinte', () {
    final end = DateTime(2026, 12, 1, 9, 25);
    final list = ReminderRepository.planPomodoro(
      phase: PomodoroPhase.foco,
      endsAt: end,
      settings: const PomodoroSettings(),
      blocksInCycle: 0,
      taskTitle: 'Relatório',
    );
    expect(list.map((r) => r.at), [end, end.add(const Duration(minutes: 5))]);
    expect(list.first.body, contains('"Relatório"'));
    expect(list.first.body, contains('Pausa curta de 5 min'));

    // Último bloco do ciclo: a pausa é longa.
    final last = ReminderRepository.planPomodoro(
      phase: PomodoroPhase.foco,
      endsAt: end,
      settings: const PomodoroSettings(),
      blocksInCycle: 3,
    );
    expect(last[1].at, end.add(const Duration(minutes: 15)));

    // Parado: nada.
    expect(
      ReminderRepository.planPomodoro(
        phase: PomodoroPhase.parado,
        endsAt: null,
        settings: const PomodoroSettings(),
        blocksInCycle: 0,
      ),
      isEmpty,
    );
  });
}
