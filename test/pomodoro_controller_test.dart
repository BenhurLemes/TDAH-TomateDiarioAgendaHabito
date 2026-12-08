import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/pomodoro_repository.dart';
import 'package:tdah_app/data/task_repository.dart';
import 'package:tdah_app/features/pomodoro/pomodoro_controller.dart';

void main() {
  late AppDatabase db;
  late TaskRepository tasks;
  late PomodoroRepository repo;
  late DateTime now;
  final controllers = <PomodoroController>[];

  PomodoroController make() {
    final c = PomodoroController(repo, clock: () => now);
    controllers.add(c);
    return c;
  }

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime(2026, 12, 1, 9);
    tasks = TaskRepository(db, clock: () => now);
    repo = PomodoroRepository(db, tasks);
  });

  tearDown(() async {
    for (final c in controllers) {
      await c.flush();
      c.dispose();
    }
    controllers.clear();
    await db.close();
  });

  Future<int> blocksOf(int id) async =>
      (await tasks.getById(id))!.completedPomodoros;

  test('foco, pausa curta e, depois de alguns blocos, pausa longa', () async {
    await repo.saveSettings(const PomodoroSettings(blocksBeforeLongBreak: 2));
    final id = await tasks.add(title: 'estudar', estimatedPomodoros: 3);
    final c = make();
    await c.load();
    final ended = <PomodoroPhase>[];
    c.phaseEnded.listen(ended.add);

    c.selectTask(id);
    c.startFocus();
    expect(c.phase, PomodoroPhase.foco);
    expect(c.remaining, const Duration(minutes: 25));

    now = now.add(const Duration(minutes: 10));
    c.tick();
    expect(c.remaining, const Duration(minutes: 15));

    now = now.add(const Duration(minutes: 15));
    c.tick();
    await c.flush();
    expect(c.phase, PomodoroPhase.pausaCurta);
    expect(c.blocksInCycle, 1);
    expect(await blocksOf(id), 1);

    now = now.add(const Duration(minutes: 5));
    c.tick();
    expect(c.phase, PomodoroPhase.parado);

    c.startFocus();
    now = now.add(const Duration(minutes: 25));
    c.tick();
    await c.flush();
    expect(c.phase, PomodoroPhase.pausaLonga);
    expect(c.remaining, const Duration(minutes: 15));
    expect(await blocksOf(id), 2);

    now = now.add(const Duration(minutes: 15));
    c.tick();
    expect(c.phase, PomodoroPhase.parado);
    expect(c.blocksInCycle, 0, reason: 'a pausa longa fecha o ciclo');

    await Future<void>.delayed(Duration.zero);
    expect(ended, [
      PomodoroPhase.foco,
      PomodoroPhase.pausaCurta,
      PomodoroPhase.foco,
      PomodoroPhase.pausaLonga,
    ]);
  });

  test('blocos de tasks diferentes somam no mesmo ciclo', () async {
    await repo.saveSettings(const PomodoroSettings(blocksBeforeLongBreak: 2));
    final a = await tasks.add(title: 'a');
    final b = await tasks.add(title: 'b');
    final c = make();
    await c.load();

    c.selectTask(a);
    c.startFocus();
    now = now.add(const Duration(minutes: 30));
    c.tick();
    expect(c.phase, PomodoroPhase.parado);

    c.selectTask(b);
    c.startFocus();
    now = now.add(const Duration(minutes: 25));
    c.tick();
    await c.flush();
    expect(c.phase, PomodoroPhase.pausaLonga);
    expect(await blocksOf(a), 1);
    expect(await blocksOf(b), 1);
  });

  test('pausar segura o tempo; parar no foco não conta o bloco', () async {
    final id = await tasks.add(title: 'ler');
    final c = make();
    await c.load();
    c.selectTask(id);
    c.startFocus();

    now = now.add(const Duration(minutes: 5));
    c.pause();
    now = now.add(const Duration(hours: 1));
    c.tick();
    expect(c.phase, PomodoroPhase.foco);
    expect(c.remaining, const Duration(minutes: 20));

    c.resume();
    now = now.add(const Duration(minutes: 19));
    c.tick();
    expect(c.remaining, const Duration(minutes: 1));

    c.stop();
    await c.flush();
    expect(c.phase, PomodoroPhase.parado);
    expect(await blocksOf(id), 0);
  });

  test('app fechado no meio do foco: ao abrir, conta o bloco', () async {
    final id = await tasks.add(title: 'escrever');
    final first = make();
    await first.load();
    first.selectTask(id);
    first.startFocus();
    await first.flush();

    // Volta 27 minutos depois: o foco acabou e a pausa curta está correndo.
    now = now.add(const Duration(minutes: 27));
    final second = make();
    await second.load();
    await second.flush();
    expect(second.phase, PomodoroPhase.pausaCurta);
    expect(second.remaining, const Duration(minutes: 3));
    expect(second.taskId, id);
    expect(await blocksOf(id), 1);
  });

  test('pular a pausa começa o próximo foco', () async {
    final c = make();
    await c.load();
    c.startFocus();
    now = now.add(const Duration(minutes: 25));
    c.tick();
    expect(c.phase, PomodoroPhase.pausaCurta);
    c.startFocus();
    expect(c.phase, PomodoroPhase.foco);
    expect(c.remaining, const Duration(minutes: 25));
  });

  test('pausa curta à mão: não conta bloco e volta a parado', () async {
    final id = await tasks.add(title: 'ler');
    final c = make();
    await c.load();
    c.selectTask(id);
    c.startBreak(PomodoroPhase.pausaCurta);
    expect(c.phase, PomodoroPhase.pausaCurta);
    expect(c.remaining, const Duration(minutes: 5));
    final ended = <PomodoroPhase>[];
    c.phaseEnded.listen(ended.add);
    now = now.add(const Duration(minutes: 5));
    c.tick();
    await c.flush();
    expect(c.phase, PomodoroPhase.parado);
    expect(c.blocksInCycle, 0);
    expect(await blocksOf(id), 0);
    await Future<void>.delayed(Duration.zero);
    expect(ended, [PomodoroPhase.pausaCurta]);
  });

  test('pausa longa à mão fecha o ciclo', () async {
    await repo.saveSettings(const PomodoroSettings(blocksBeforeLongBreak: 3));
    final c = make();
    await c.load();
    c.startFocus();
    now = now.add(const Duration(minutes: 25));
    c.tick();
    c.stop();
    expect(c.blocksInCycle, 1);
    c.startBreak(PomodoroPhase.pausaLonga);
    expect(c.remaining, const Duration(minutes: 15));
    now = now.add(const Duration(minutes: 15));
    c.tick();
    expect(c.phase, PomodoroPhase.parado);
    expect(c.blocksInCycle, 0);
  });

  test('ajustes ficam salvos', () async {
    final c = make();
    await c.load();
    await c.saveSettings(
      const PomodoroSettings(focusMinutes: 50, shortBreakMinutes: 10),
    );
    final again = make();
    await again.load();
    expect(again.settings.focusMinutes, 50);
    expect(again.settings.shortBreakMinutes, 10);
    expect(again.settings.blocksBeforeLongBreak, 4);
    expect(again.settings.alarm, isTrue);
    expect(again.settings.autoFloat, isTrue);
    await again.saveSettings(
      again.settings.copyWith(alarm: false, autoFloat: false),
    );
    final third = make();
    await third.load();
    expect(third.settings.alarm, isFalse);
    expect(third.settings.autoFloat, isFalse);
  });

  test('alarme toca no fim da fase e espera desativar', () async {
    final c = make();
    await c.load();
    c.startFocus();
    expect(c.ringing, isNull);
    now = now.add(const Duration(minutes: 25));
    c.tick();
    expect(c.ringing, PomodoroPhase.foco);
    expect(c.ringingSince, DateTime(2026, 12, 1, 9, 25));
    // Continua tocando enquanto a pausa corre.
    now = now.add(const Duration(minutes: 1));
    c.tick();
    expect(c.ringing, PomodoroPhase.foco);
    c.dismissAlarm();
    expect(c.ringing, isNull);
    expect(c.phase, PomodoroPhase.pausaCurta);

    // Fim da pausa toca de novo; começar o foco também desliga.
    now = now.add(const Duration(minutes: 4));
    c.tick();
    expect(c.ringing, PomodoroPhase.pausaCurta);
    c.startFocus();
    expect(c.ringing, isNull);
  });

  test('alarme não toca se a fase acabou há muito tempo', () async {
    final first = make();
    await first.load();
    first.startFocus();
    await first.flush();
    // Abre o app 40 min depois: a pausa já acabou faz tempo.
    now = now.add(const Duration(minutes: 40));
    final second = make();
    await second.load();
    expect(second.phase, PomodoroPhase.parado);
    expect(second.ringing, isNull);

    // Abre logo depois do fim: toca.
    second.startFocus();
    await second.flush();
    now = now.add(const Duration(minutes: 25, seconds: 30));
    final third = make();
    await third.load();
    expect(third.ringing, PomodoroPhase.foco);
  });

  test('alarme desligado nos ajustes não toca', () async {
    final c = make();
    await c.load();
    await c.saveSettings(c.settings.copyWith(alarm: false));
    c.startFocus();
    now = now.add(const Duration(minutes: 25));
    c.tick();
    expect(c.phase, PomodoroPhase.pausaCurta);
    expect(c.ringing, isNull);
  });

  test('tempos só desta vez: usa outros e volta ao padrão', () async {
    final c = make();
    await c.load();
    c.setCustomTimes(
      c.settings.copyWith(focusMinutes: 50, shortBreakMinutes: 10),
    );
    expect(c.hasCustomTimes, isTrue);
    expect(c.settings.focusMinutes, 25);
    c.startFocus();
    expect(c.remaining, const Duration(minutes: 50));
    now = now.add(const Duration(minutes: 50));
    c.tick();
    expect(c.phase, PomodoroPhase.pausaCurta);
    expect(c.remaining, const Duration(minutes: 10));
    await c.flush();

    // Sobrevive a fechar e abrir o app.
    final again = make();
    await again.load();
    expect(again.timing.focusMinutes, 50);

    again.useDefaultTimes();
    expect(again.hasCustomTimes, isFalse);
    again.startFocus();
    expect(again.remaining, const Duration(minutes: 25));

    // Escolher o mesmo do padrão não conta como diferente.
    again.setCustomTimes(again.settings);
    expect(again.hasCustomTimes, isFalse);
  });

  test('tempos próprios da task valem no foco dela', () async {
    final id = await tasks.add(title: 'ler', pomodoroTimes: '50/10/20');
    final other = await tasks.add(title: 'email');
    final c = make();
    await c.load();
    c.focusOn((await tasks.getById(id))!);
    expect(c.hasTaskTimes, isTrue);
    expect(c.remaining, const Duration(minutes: 50));
    now = now.add(const Duration(minutes: 50));
    c.tick();
    expect(c.remaining, const Duration(minutes: 10));
    c.stop();

    // Task sem tempos próprios: padrão.
    c.selectTask(other, task: await tasks.getById(other));
    expect(c.hasTaskTimes, isFalse);
    c.startFocus();
    expect(c.remaining, const Duration(minutes: 25));
    c.stop();

    // "Só desta vez" passa na frente da task.
    c.selectTask(id);
    await pumpEventQueue();
    expect(c.timing.focusMinutes, 50);
    c.setCustomTimes(c.timing.copyWith(focusMinutes: 15));
    c.startFocus();
    expect(c.remaining, const Duration(minutes: 15));
    c.useDefaultTimes();
    expect(c.timing.focusMinutes, 50);

    // Abrir o app de novo segue a task escolhida.
    await c.flush();
    final again = make();
    await again.load();
    await pumpEventQueue();
    expect(again.timing.shortBreakMinutes, 10);
  });

  test('rotina leva os tempos do pomodoro para a próxima', () async {
    final id = await tasks.add(
      title: 'treino',
      dueAt: now,
      pomodoroTimes: '45/15/30',
      recurrence: Recurrence(frequency: RepeatFrequency.diaria),
    );
    await tasks.setDone(id, true);
    final next = (await tasks.watch(TaskFilter.pendentes).first).single;
    expect(next.pomodoroTimes, '45/15/30');
  });
}
