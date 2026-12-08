import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/pomodoro_repository.dart';
import 'package:tdah_app/data/reminder_repository.dart';
import 'package:tdah_app/data/task_repository.dart';
import 'package:tdah_app/features/pomodoro/pomodoro_alarm.dart';
import 'package:tdah_app/features/pomodoro/pomodoro_controller.dart';

import 'notification_controller_test.dart' show FakeNotifier;

/// Som de mentira: só marca se está tocando.
class FakeSound extends AlarmSound {
  var playing = false;

  @override
  void start() => playing = true;

  @override
  void stop() => playing = false;
}

void main() {
  setUpAll(() => initializeDateFormatting('pt_BR'));

  test('alarme: som até desativar e tira o aviso do sistema', () async {
    final db = AppDatabase(NativeDatabase.memory());
    var now = DateTime(2026, 12, 1, 9);
    final tasks = TaskRepository(db, clock: () => now);
    final pomodoro = PomodoroController(
      PomodoroRepository(db, tasks),
      clock: () => now,
    );
    await pomodoro.load();
    final notifier = FakeNotifier();
    final sound = FakeSound();
    final alarm = PomodoroAlarm(
      pomodoro,
      notifier: notifier,
      sound: sound,
      clock: () => now,
    )..start(watchLifecycle: false);

    pomodoro.startFocus();
    now = now.add(const Duration(minutes: 25));
    pomodoro.tick();
    expect(sound.playing, isTrue);
    pomodoro.dismissAlarm();
    expect(sound.playing, isFalse);
    expect(notifier.dismissed, [pomodoroFocusEndId]);

    now = now.add(const Duration(minutes: 5));
    pomodoro.tick();
    expect(sound.playing, isTrue);
    pomodoro.stop();
    expect(sound.playing, isFalse);
    expect(notifier.dismissed, [pomodoroFocusEndId, pomodoroBreakEndId]);

    alarm.dispose();
    await pomodoro.flush();
    pomodoro.dispose();
    await db.close();
  });

  test('aberto tempo depois: se o aviso já saiu da barra, para', () async {
    final db = AppDatabase(NativeDatabase.memory());
    var now = DateTime(2026, 12, 1, 9);
    final tasks = TaskRepository(db, clock: () => now);
    final first = PomodoroController(
      PomodoroRepository(db, tasks),
      clock: () => now,
    );
    await first.load();
    first.startFocus();
    await first.flush();
    first.dispose();

    now = now.add(const Duration(minutes: 26));
    final pomodoro = PomodoroController(
      PomodoroRepository(db, tasks),
      clock: () => now,
    );
    await pomodoro.load();
    expect(pomodoro.ringing, PomodoroPhase.foco);
    final notifier = FakeNotifier()..showing = false;
    final alarm = PomodoroAlarm(
      pomodoro,
      notifier: notifier,
      sound: FakeSound(),
      clock: () => now,
    )..start(watchLifecycle: false);
    await Future<void>.delayed(Duration.zero);
    expect(pomodoro.ringing, isNull);

    alarm.dispose();
    await pomodoro.flush();
    pomodoro.dispose();
    await db.close();
  });

  test('aviso do pomodoro usa o canal de alarme quando ligado', () {
    final list = ReminderRepository.planPomodoro(
      phase: PomodoroPhase.foco,
      endsAt: DateTime(2026, 12, 1, 9, 25),
      settings: const PomodoroSettings(),
      blocksInCycle: 0,
    );
    expect(list.map((r) => r.channel).toSet(), {ReminderChannel.alarme});
    final off = ReminderRepository.planPomodoro(
      phase: PomodoroPhase.foco,
      endsAt: DateTime(2026, 12, 1, 9, 25),
      settings: const PomodoroSettings(alarm: false),
      blocksInCycle: 0,
    );
    expect(off.map((r) => r.channel).toSet(), {ReminderChannel.pomodoro});
  });
}
