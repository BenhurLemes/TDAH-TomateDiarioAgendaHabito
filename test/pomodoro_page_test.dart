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
import 'package:flutter/services.dart';
import 'package:tdah_app/features/pomodoro/floating_window.dart';
import 'package:tdah_app/features/pomodoro/pomodoro_controller.dart';
import 'package:tdah_app/features/sync/sync_controller.dart';

void main() {
  setUpAll(() => initializeDateFormatting('pt_BR'));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('botão da task começa o foco e conta o bloco', (tester) async {
    final db = AppDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    var now = DateTime(2026, 12, 1, 9);
    final tasks = TaskRepository(db);
    final pomodoro = PomodoroController(
      PomodoroRepository(db, tasks),
      clock: () => now,
    );
    late int id;
    await tester.runAsync(() async {
      id = await tasks.add(
        title: 'Relatório',
        dueAt: DateTime.now(),
        estimatedPomodoros: 2,
      );
    });

    await tester.pumpWidget(
      TdahApp(
        agenda: AgendaRepository(db, tasks),
        diary: DiaryRepository(db),
        tags: TagRepository(db),
        sync: SyncController(SyncRepository(db, deviceName: 'teste')),
        pomodoro: pomodoro,
      ),
    );
    await settle(tester);

    await tester.tap(find.byTooltip('Focar nesta task'));
    await settle(tester);
    expect(pomodoro.phase, PomodoroPhase.foco);
    expect(find.text('Relatório'), findsWidgets);
    expect(find.text('0 de 2 blocos estimados'), findsOneWidget);
    // Relógio grande e rótulo da aba mostram o tempo.
    expect(find.text('25:00'), findsNWidgets(2));
    expect(find.text('Pausar'), findsOneWidget);

    now = now.add(const Duration(minutes: 25));
    await tester.pump(const Duration(seconds: 1));
    await tester.runAsync(pomodoro.flush);
    await settle(tester);
    // Toca como alarme: tela cheia até desativar.
    expect(pomodoro.ringing, PomodoroPhase.foco);
    expect(find.text('Foco terminou!'), findsOneWidget);
    expect(find.text('Pausa curta de 5 min começou.'), findsOneWidget);
    await tester.tap(find.text('Desativar'));
    await settle(tester);
    expect(pomodoro.ringing, isNull);
    expect(find.text('Foco terminou!'), findsNothing);
    expect(find.text('Pausa curta'), findsOneWidget);
    expect(find.text('1 de 2 blocos estimados'), findsOneWidget);
    await tester.runAsync(() async {
      expect((await tasks.getById(id))!.completedPomodoros, 1);
    });

    await tester.tap(find.text('Pular pausa'));
    await settle(tester);
    expect(pomodoro.phase, PomodoroPhase.foco);

    pomodoro.stop();
    await settle(tester);
    // Parado, dá para começar uma pausa curta à mão.
    await tester.ensureVisible(find.text('Pausa curta (5 min)'));
    await settle(tester);
    await tester.tap(find.text('Pausa curta (5 min)'));
    await settle(tester);
    expect(pomodoro.phase, PomodoroPhase.pausaCurta);
    expect(find.text('05:00'), findsWidgets);

    // Tempos só desta vez: foco de 30 min, depois volta ao padrão.
    pomodoro.stop();
    await settle(tester);
    await tester.ensureVisible(find.text('Mudar tempos'));
    await settle(tester);
    await tester.tap(find.text('Mudar tempos'));
    await settle(tester);
    await tester.tap(find.byTooltip('Mais Foco'));
    await tester.tap(find.text('Usar'));
    await settle(tester);
    expect(pomodoro.timing.focusMinutes, 30);
    expect(pomodoro.settings.focusMinutes, 25);
    expect(find.text('Tempos só desta vez'), findsOneWidget);
    await tester.tap(find.text('Voltar ao padrão'));
    await settle(tester);
    expect(pomodoro.hasCustomTimes, isFalse);
    expect(find.text('Tempos padrão'), findsOneWidget);

    pomodoro.stop();
    await tester.runAsync(pomodoro.flush);
    await tester.pumpWidget(const SizedBox());
    pomodoro.dispose();
    await db.close();
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('sem alarme: só o recado; janela flutuante mostra o relógio', (
    tester,
  ) async {
    final db = AppDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    );
    var now = DateTime(2026, 12, 1, 9);
    final tasks = TaskRepository(db);
    final pomodoro = PomodoroController(
      PomodoroRepository(db, tasks),
      clock: () => now,
    );
    await tester.runAsync(
      () => pomodoro.saveSettings(const PomodoroSettings(alarm: false)),
    );
    // Lado nativo de mentira: guarda os pedidos.
    const channel = MethodChannel('tdah/janela-teste');
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      return true;
    });
    final floating = FloatingWindow(
      channel: channel,
      android: false,
      desktop: true,
    );

    await tester.pumpWidget(
      TdahApp(
        agenda: AgendaRepository(db, tasks),
        diary: DiaryRepository(db),
        tags: TagRepository(db),
        sync: SyncController(SyncRepository(db, deviceName: 'teste')),
        pomodoro: pomodoro,
        floating: floating,
      ),
    );
    await settle(tester);

    pomodoro.startFocus();
    await settle(tester);
    now = now.add(const Duration(minutes: 25));
    await tester.pump(const Duration(seconds: 1));
    await tester.runAsync(pomodoro.flush);
    await settle(tester);
    expect(pomodoro.ringing, isNull);
    expect(find.text('Foco terminou!'), findsNothing);
    expect(find.text('Bloco feito! Hora de uma pausa curta.'), findsOneWidget);

    // Fixa o cronômetro: só ele aparece, com os botões.
    await floating.enter();
    await settle(tester);
    expect(calls.last.method, 'flutuar');
    expect(calls.last.arguments, true);
    expect(find.text('05:00'), findsOneWidget);
    expect(find.byTooltip('Pausar'), findsOneWidget);
    expect(find.text('Tasks'), findsNothing);
    await tester.tap(find.byTooltip('Pausar'));
    await settle(tester);
    expect(pomodoro.isPaused, isTrue);
    expect(find.text('Pausa curta (pausado)'), findsOneWidget);

    // Fixa: some o resto dos botões, fica só o de desfixar.
    await tester.tap(find.byTooltip('Fixar (dá para ver e clicar atrás)'));
    await settle(tester);
    expect(floating.isPinned, isTrue);
    expect(calls.any((c) => c.method == 'fixar'), isTrue);
    expect(calls.last.method, 'areaClicavel');
    expect(find.byTooltip('Continuar'), findsNothing);
    expect(find.text('05:00'), findsOneWidget);
    await tester.tap(find.byTooltip('Desfixar'));
    await settle(tester);
    expect(floating.isPinned, isFalse);
    expect(calls.last.arguments, {'ligar': false});
    expect(find.byTooltip('Continuar'), findsOneWidget);

    await tester.tap(find.byTooltip('Voltar ao app'));
    await settle(tester);
    expect(calls.last.arguments, false);
    expect(floating.isFloating, isFalse);
    expect(find.text('Tasks'), findsWidgets);

    pomodoro.stop();
    await tester.runAsync(pomodoro.flush);
    await tester.pumpWidget(const SizedBox());
    pomodoro.dispose();
    floating.dispose();
    await db.close();
    await tester.pump(const Duration(seconds: 5));
  });
}
