import 'dart:async';
import 'dart:io';

import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'data/agenda_repository.dart';
import 'data/appearance_repository.dart';
import 'data/attachment_store.dart';
import 'data/board_repository.dart';
import 'data/database.dart';
import 'data/local_database.dart';
import 'data/secret_store.dart';
import 'data/sync_crypto.dart';
import 'data/diary_repository.dart';
import 'data/pomodoro_repository.dart';
import 'data/reminder_repository.dart';
import 'data/cloud_account.dart';
import 'data/sync_repository.dart';
import 'data/tag_repository.dart';
import 'data/task_repository.dart';
import 'features/appearance/appearance_controller.dart';
import 'features/notifications/notification_controller.dart';
import 'features/notifications/system_notifier.dart';
import 'features/pomodoro/floating_window.dart';
import 'features/pomodoro/pomodoro_alarm.dart';
import 'features/pomodoro/pomodoro_controller.dart';
import 'features/tray/autostart.dart';
import 'features/tray/desktop_tray.dart';
import 'features/sync/encryption_widgets.dart';
import 'features/sync/sync_controller.dart';
import 'features/tones/tone_controller.dart';
import 'features/tones/tone_player.dart';
import 'features/update/update_checker.dart';
import 'features/update/update_controller.dart';
import 'features/update/update_installer.dart';
import 'ui/app_theme.dart';

/// Abre o banco; se ele estiver trancado (chave fora do cofre), mostra a
/// tela de destravar até dar certo.
Future<AppDatabase> _openDatabase(LocalDatabase local) async {
  while (true) {
    try {
      return await local.open();
    } on DatabaseLockedException catch (locked) {
      final retry = Completer<void>();
      runApp(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(),
          home: UnlockScreen(
            local: local,
            locked: locked,
            onDone: () {
              if (!retry.isCompleted) retry.complete();
            },
          ),
        ),
      );
      await retry.future;
    }
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('pt_BR');
  // Segredos (chave do banco, frase da sincronização, senha da nuvem) no
  // cofre do sistema; banco local criptografado.
  final secrets = SystemSecretStore();
  final local = LocalDatabase(secrets);
  final db = await _openDatabase(local);
  // Anexos dos cartões dos quadros (a sincronização leva os arquivos junto).
  final files = AttachmentStore();
  final cloud = CloudAccount(db, secrets: secrets);
  await cloud.moveOldPassword();
  final sync = SyncController(
    SyncRepository(db, cloud: cloud, files: files, cipher: SyncCipher(secrets)),
    local: local,
  );
  await sync.start();
  final tasks = TaskRepository(db);
  // Rotina atrasada de um dia que já passou pula para a próxima data. Roda
  // ao abrir, ao voltar para o app e de tempos em tempos (virada do dia).
  await tasks.rollOverdueRoutines();
  Timer.periodic(
    const Duration(minutes: 10),
    (_) => unawaited(tasks.rollOverdueRoutines()),
  );
  AppLifecycleListener(onResume: () => unawaited(tasks.rollOverdueRoutines()));
  final pomodoro = PomodoroController(PomodoroRepository(db, tasks));
  await pomodoro.load();
  final agenda = AgendaRepository(
    db,
    tasks,
    boards: BoardRepository(db, tasks, files: files),
  );
  // Galeria de toques (só neste aparelho).
  final tones = ToneController(
    ToneRepository(
      db,
      systemSounds: Platform.isAndroid ? AndroidSystemSounds() : null,
    ),
  );
  await tones.load();
  final appearance = AppearanceController(AppearanceRepository(db));
  await appearance.load();
  // Linux: ícone na bandeja para o app seguir rodando (e avisando) com a
  // janela fechada.
  late final SystemNotifier notifier;
  final tray = DesktopTray(
    onFirstHide: () => notifier.showNow(
      PlannedReminder(
        id: 4,
        at: DateTime.now(),
        title: 'O TDAH continua na bandeja',
        body:
            'Os avisos seguem chegando. Para fechar de vez, use "Sair" no '
            'ícone perto do relógio.',
        channel: ReminderChannel.lembretes,
      ),
    ),
  )..start();
  notifier = SystemNotifier(onOpen: tray.show)
    ..playTone = (t) {
      final file = tones.fileOf(t);
      if (file != null) unawaited(AlarmSound.playOnce(file));
    };
  final notifications = NotificationController(
    ReminderRepository(db, agenda),
    notifier,
    pomodoro: pomodoro,
    tones: tones,
    autostart: DesktopTray.supported ? Autostart() : null,
    trayActive: tray.active,
  );
  // Cronômetro na janela flutuante e alarme do fim do foco/pausa.
  final floating = FloatingWindow()..follow(pomodoro);
  notifier.onAlarmDismissed = pomodoro.dismissAlarm;
  PomodoroAlarm(
    pomodoro,
    notifier: notifier,
    window: floating,
    toneFile: tones.pomodoroFile,
  ).start();
  // Atualização pelo GitHub (Android, Windows e Linux).
  final updatePlatform = UpdatePlatform.current;
  final updates = updatePlatform == null
      ? null
      : UpdateController(
          checker: UpdateChecker(platform: updatePlatform),
          installer: SystemUpdateInstaller(updatePlatform),
        );
  runApp(
    TdahApp(
      agenda: agenda,
      diary: DiaryRepository(db),
      tags: TagRepository(db),
      sync: sync,
      pomodoro: pomodoro,
      tones: tones,
      appearance: appearance,
      notifications: notifications,
      updates: updates,
      floating: floating,
    ),
  );
  // Depois de abrir a tela: no Android 13+ pode aparecer o pedido de
  // permissão para mandar avisos.
  unawaited(notifications.start());
  unawaited(updates?.start());
}
