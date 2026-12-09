import 'package:material_ui/material_ui.dart';

import 'data/agenda_repository.dart';
import 'data/diary_repository.dart';
import 'data/tag_repository.dart';
import 'features/appearance/appearance_controller.dart';
import 'features/home/home_shell.dart';
import 'features/notifications/notification_controller.dart';
import 'features/pomodoro/floating_window.dart';
import 'features/pomodoro/pomodoro_controller.dart';
import 'features/pomodoro/pomodoro_layer.dart';
import 'features/pomodoro/pomodoro_scope.dart';
import 'features/sync/sync_controller.dart';
import 'features/tags/tag_scope.dart';
import 'features/tones/tone_controller.dart';
import 'features/update/update_controller.dart';
import 'ui/app_theme.dart';

class TdahApp extends StatelessWidget {
  const TdahApp({
    super.key,
    required this.agenda,
    required this.diary,
    required this.tags,
    required this.sync,
    required this.pomodoro,
    this.tones,
    this.appearance,
    this.notifications,
    this.updates,
    this.floating,
  });

  /// Janela flutuante do cronômetro. Fica de fora nos testes.
  final FloatingWindow? floating;

  /// Cor base escolhida nos Ajustes. Sem ele (testes), o azul padrão.
  final AppearanceController? appearance;

  /// Dá acesso aos eventos e às tasks (`agenda.tasks`).
  final AgendaRepository agenda;

  /// Entradas do diário.
  final DiaryRepository diary;

  /// Tags (ficam disponíveis em todo o app pelo [TagScope]).
  final TagRepository tags;

  /// Sincronização (nuvem ou pasta).
  final SyncController sync;

  /// Temporizador do pomodoro (fica disponível pelo [PomodoroScope]).
  final PomodoroController pomodoro;

  /// Galeria de toques (fica disponível pelo [ToneScope]). Fica de fora
  /// nos testes.
  final ToneController? tones;

  /// Avisos do sistema (tasks, agenda e pomodoro). Fica de fora nos testes.
  final NotificationController? notifications;

  /// Atualização pelo GitHub. Fica de fora nos testes.
  final UpdateController? updates;

  @override
  Widget build(BuildContext context) {
    final a = appearance;
    if (a == null) return _build(buildAppTheme());
    return AppearanceScope(
      controller: a,
      child: ListenableBuilder(
        listenable: a,
        builder: (context, _) => _build(a.theme),
      ),
    );
  }

  /// Sempre escuro: por padrão azul entre o azul e o preto, sem branco puro.
  Widget _build(ThemeData theme) {
    final t = tones;
    final app = PomodoroScope(
      controller: pomodoro,
      child: TagScope(
        repo: tags,
        child: MaterialApp(
          title: 'TDAH',
          debugShowCheckedModeBanner: false,
          theme: theme,
          darkTheme: theme,
          themeMode: ThemeMode.dark,
          locale: const Locale('pt', 'BR'),
          supportedLocales: const [Locale('pt', 'BR')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (context, child) => PomodoroLayer(
            controller: pomodoro,
            window: floating,
            child: child ?? const SizedBox.shrink(),
          ),
          home: HomeShell(
            agenda: agenda,
            diary: diary,
            sync: sync,
            pomodoro: pomodoro,
            notifications: notifications,
            updates: updates,
            floating: floating,
          ),
        ),
      ),
    );
    return t == null ? app : ToneScope(controller: t, child: app);
  }
}
