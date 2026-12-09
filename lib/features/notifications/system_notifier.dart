import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../data/reminder_repository.dart';
import '../../data/tone_repository.dart';

/// Situação das permissões de aviso neste aparelho.
enum NotifierStatus {
  /// Ainda não sabe (iniciando).
  desconhecido,

  /// Tudo certo: avisos chegam na hora.
  ok,

  /// Android: chegam, mas podem atrasar alguns minutos (sem alarme exato).
  semHorarioExato,

  /// O usuário bloqueou as notificações do app.
  bloqueado,

  /// O sistema não tem como mostrar avisos (ex.: Linux sem servidor de
  /// notificações).
  indisponivel,
}

/// O sistema recusou agendar alguns avisos (os outros foram agendados).
class ScheduleFailure implements Exception {
  const ScheduleFailure(this.count, this.cause);

  final int count;
  final Object cause;

  @override
  String toString() => count == 1
      ? 'O sistema recusou 1 aviso: $cause'
      : 'O sistema recusou $count avisos: $cause';
}

/// Quem entrega os avisos ao sistema. Separado para os testes usarem um
/// falso.
abstract class Notifier {
  /// O sistema guarda os avisos sozinho (chegam com o app fechado)? Se não,
  /// eles só aparecem enquanto o app estiver aberto.
  bool get worksWhenClosed;

  /// Dá para deixar a contagem do pomodoro fixa na barra (Android).
  bool get hasTimer;

  Future<NotifierStatus> init();

  /// Pede para o usuário liberar os avisos (Android 13+).
  Future<NotifierStatus> requestPermission();

  /// Deixa agendados exatamente estes avisos (tira os que sobraram).
  Future<void> sync(List<PlannedReminder> wanted);

  /// Mostra um aviso agora (botão "testar").
  Future<void> showNow(PlannedReminder r);

  /// Deixa fixa na barra de notificações a contagem do pomodoro (ou tira,
  /// com `null`). Só faz algo onde o sistema tem contagem (Android).
  Future<void> showTimer(PomodoroTimerNotice? notice);

  /// Tira um aviso que já apareceu (desliga o alarme que está tocando).
  Future<void> dismiss(int id);

  /// O aviso ainda está na barra? `null` quando o sistema não diz.
  Future<bool?> isShowing(int id);
}

/// Avisos de verdade, pelo `flutter_local_notifications`.
///
/// - Android e Windows: o próprio sistema guarda o agendamento (alarme no
///   Android, "toast agendado" no Windows), então o aviso chega mesmo com o
///   app fechado.
/// - Linux: não existe agendador de avisos no sistema; o app conta o tempo
///   enquanto está aberto (pode estar minimizado) e mostra na hora.
class SystemNotifier implements Notifier {
  SystemNotifier({DateTime Function()? clock, this.onOpen})
    : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;

  /// Clicaram num aviso com o app rodando (ex.: trazer a janela de volta da
  /// bandeja no Linux).
  final void Function()? onOpen;

  /// Desativaram o alarme pelo próprio aviso (Windows e Linux; no Android
  /// o botão fecha o aviso sem passar pelo app).
  void Function()? onAlarmDismissed;

  /// Linux: toca uma vez o toque da galeria de um lembrete (lá o aviso só
  /// tem o som do sistema). O alarme do pomodoro quem toca é o
  /// `PomodoroAlarm`.
  void Function(Tone tone)? playTone;
  final _plugin = FlutterLocalNotificationsPlugin();

  /// O que já foi entregue ao sistema, por número. `null` até a primeira
  /// sincronização (aí limpa o que tiver ficado de uma execução anterior).
  Map<int, PlannedReminder>? _applied;
  final _timers = <int, Timer>{};
  bool _ready = false;
  bool _exact = true;
  Future<void> _queue = Future.value();

  bool get _isAndroid => Platform.isAndroid;

  @override
  bool get worksWhenClosed => Platform.isAndroid || Platform.isWindows;

  @override
  bool get hasTimer => Platform.isAndroid;

  AndroidFlutterLocalNotificationsPlugin? get _android => _plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();

  @override
  Future<NotifierStatus> init() async {
    try {
      final ok = await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('ic_notificacao'),
          linux: LinuxInitializationSettings(defaultActionName: 'Abrir'),
          windows: WindowsInitializationSettings(
            appName: 'TDAH',
            appUserModelId: 'BenhurLemes.TDAH.App',
            guid: '38e2077c-bcd5-4dff-809c-66b016567507',
          ),
        ),
        onDidReceiveNotificationResponse: (r) {
          // "Dispensar"/"Desativar" só fecha o aviso; o resto traz o app.
          if (r.actionId == _dismissAction) {
            if (r.payload == 'alarme') onAlarmDismissed?.call();
            return;
          }
          onOpen?.call();
        },
      );
      _ready = ok ?? true;
    } on Object {
      _ready = false;
    }
    return status();
  }

  /// Confere de novo as permissões (o usuário pode ter mudado nos ajustes).
  Future<NotifierStatus> status() async {
    if (!_ready) return NotifierStatus.indisponivel;
    if (!_isAndroid) return NotifierStatus.ok;
    final android = _android;
    if (android == null) return NotifierStatus.ok;
    final enabled = await android.areNotificationsEnabled() ?? true;
    if (!enabled) return NotifierStatus.bloqueado;
    final exact = await android.canScheduleExactNotifications() ?? true;
    if (exact != _exact) {
      _exact = exact;
      // O modo mudou: agenda tudo de novo no modo novo.
      final applied = _applied;
      if (applied != null) {
        _applied = {};
        await sync(applied.values.toList());
      }
    }
    return exact ? NotifierStatus.ok : NotifierStatus.semHorarioExato;
  }

  @override
  Future<NotifierStatus> requestPermission() async {
    if (!_ready) return NotifierStatus.indisponivel;
    if (_isAndroid) await _android?.requestNotificationsPermission();
    return status();
  }

  @override
  Future<void> sync(List<PlannedReminder> wanted) {
    // Uma de cada vez, na ordem em que foram pedidas.
    final run = _queue.then((_) => _sync(wanted));
    _queue = run.catchError((Object _) {});
    return run;
  }

  Future<void> _sync(List<PlannedReminder> wanted) async {
    if (!_ready) return;
    final now = _clock();
    // O Windows recusa agendar no passado; uma folguinha evita a corrida.
    final soon = now.add(const Duration(seconds: 2));
    final next = {
      for (final r in wanted)
        if (r.at.isAfter(soon)) r.id: r,
    };

    var applied = _applied;
    if (applied == null) {
      applied = {};
      if (worksWhenClosed) {
        // Sobras da última vez que o app rodou: o conteúdo pode ter mudado.
        for (final p in await _plugin.pendingNotificationRequests()) {
          await _plugin.cancel(id: p.id);
        }
      }
    }

    for (final MapEntry(key: id, value: old) in applied.entries) {
      if (next[id] == old) continue;
      // Só cancela o que ainda não apareceu: cancelar um aviso que já foi
      // mostrado apagaria ele da bandeja de notificações. E o que está para
      // aparecer agora fica: quando o foco acaba com o app aberto, a lista
      // é refeita no mesmo segundo e não pode levar junto o aviso do fim.
      if (old.at.isAfter(soon)) await _cancel(id);
    }
    // Um aviso que o sistema recusar não pode impedir os outros. Os que
    // falharam ficam de fora de [_applied] para tentar de novo na próxima.
    final failed = <PlannedReminder>[];
    Object? firstError;
    for (final r in next.values) {
      if (applied[r.id] == r) continue;
      try {
        await _schedule(r);
      } on Object catch (e) {
        failed.add(r);
        firstError ??= e;
      }
    }
    for (final r in failed) {
      next.remove(r.id);
    }
    _applied = next;
    if (firstError != null) {
      throw ScheduleFailure(failed.length, firstError);
    }
  }

  Future<void> _cancel(int id) async {
    if (worksWhenClosed) {
      await _plugin.cancel(id: id);
    } else {
      _timers.remove(id)?.cancel();
    }
  }

  Future<void> _schedule(PlannedReminder r) async {
    if (!worksWhenClosed) {
      _timers.remove(r.id)?.cancel();
      _timers[r.id] = Timer(r.at.difference(_clock()), () {
        _timers.remove(r.id);
        unawaited(showNow(r).catchError((Object _) {}));
      });
      return;
    }
    await _plugin.zonedSchedule(
      id: r.id,
      // Hora absoluta: a conversão para o fuso local já foi feita no app.
      scheduledDate: tz.TZDateTime.from(r.at, tz.UTC),
      title: r.title,
      body: r.body,
      notificationDetails: _details(r),
      payload: _payload(r),
      androidScheduleMode: _exact
          ? AndroidScheduleMode.exactAllowWhileIdle
          : AndroidScheduleMode.inexactAllowWhileIdle,
    );
  }

  @override
  Future<void> showNow(PlannedReminder r) async {
    if (!_ready) return;
    await _plugin.show(
      id: r.id,
      title: r.title,
      body: r.body,
      notificationDetails: _details(r),
      payload: _payload(r),
    );
    final tone = r.tone;
    if (Platform.isLinux && !r.channel.isAlarm && _hasOwnSound(tone)) {
      playTone?.call(tone!);
    }
  }

  static bool _hasOwnSound(Tone? t) => t != null && !t.isSystem;

  /// O Android lê isto para abrir o app por cima da tela de bloqueio só
  /// quando é o alarme (`MainActivity`).
  static String? _payload(PlannedReminder r) =>
      r.channel.isAlarm ? 'alarme' : null;

  @override
  Future<void> dismiss(int id) async {
    if (!_ready) return;
    _timers.remove(id)?.cancel();
    await _plugin.cancel(id: id);
  }

  @override
  Future<bool?> isShowing(int id) async {
    if (!_ready || !_isAndroid) return null;
    try {
      final active = await _android?.getActiveNotifications();
      if (active == null) return null;
      return active.any((n) => n.id == id);
    } on Object {
      return null;
    }
  }

  /// Android 14+: liberar o alarme em tela cheia (abre os ajustes).
  Future<void> requestFullScreen() async {
    if (!_ready || !_isAndroid) return;
    await _android?.requestFullScreenIntentPermission();
  }

  PomodoroTimerNotice? _timer;
  bool _timerSent = false;

  @override
  Future<void> showTimer(PomodoroTimerNotice? notice) {
    final run = _queue.then((_) => _showTimer(notice));
    _queue = run.catchError((Object _) {});
    return run;
  }

  Future<void> _showTimer(PomodoroTimerNotice? notice) async {
    if (!_ready || !_isAndroid) return;
    // A primeira vez sempre aplica: tira uma contagem que tenha sobrado de
    // quando o app foi fechado.
    if (_timerSent && notice == _timer) return;
    _timerSent = true;
    _timer = notice;
    if (notice == null) {
      await _plugin.cancel(id: pomodoroTimerId);
      return;
    }
    final ends = notice.endsAt;
    final left = ends?.difference(_clock());
    await _plugin.show(
      id: pomodoroTimerId,
      title: notice.title,
      body: notice.body,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          'pomodoro_contagem',
          'Pomodoro: contagem',
          channelDescription:
              'Tempo do foco ou da pausa, fixo na barra enquanto corre',
          // Discreto: sem som nem vibração; quem apita é o aviso do fim.
          importance: Importance.low,
          priority: Priority.low,
          category: AndroidNotificationCategory.progress,
          ongoing: true,
          autoCancel: false,
          onlyAlertOnce: true,
          silent: true,
          showWhen: ends != null,
          when: ends?.millisecondsSinceEpoch,
          usesChronometer: ends != null,
          chronometerCountDown: ends != null,
          // Some sozinha no fim, mesmo se o app tiver sido fechado.
          timeoutAfter: left == null || left.isNegative
              ? null
              : left.inMilliseconds,
        ),
      ),
    );
  }

  /// Botão do aviso do Windows que só fecha o aviso.
  static const _dismissAction = 'dispensar';

  /// Android: FLAG_INSISTENT, o som repete até o aviso sair da barra.
  static final _insistent = Int32List.fromList([4]);

  /// No Windows o aviso comum aparece uns 5 segundos no canto e vai para a
  /// central (fácil de perder: às vezes só se ouve o som). Por isso os avisos
  /// usam o cenário de lembrete/alarme: abrem grandes e ficam na tela até
  /// clicar num botão, e passam pelo "Não incomodar" quando o Windows está
  /// configurado para deixar lembretes e alarmes passarem (o padrão). O
  /// Windows só respeita o cenário se o aviso tiver ao menos um botão.
  static const _windowsButtons = [
    WindowsAction(content: 'Abrir', arguments: 'abrir'),
    WindowsAction(content: 'Dispensar', arguments: _dismissAction),
  ];

  /// Android: canal do aviso. O som de um canal não muda depois de criado,
  /// por isso cada toque da galeria tem o seu canal (`<base>_<toque>`).
  static String channelId(String base, Tone? tone) {
    if (!_androidSound(tone)) return base;
    // O jazz do alarme já tinha canal antes da galeria.
    if (base == 'pomodoro_alarme' && tone!.id == jazzTone.id) {
      return 'pomodoro_alarme_toque';
    }
    return '${base}_${tone!.id}';
  }

  /// O toque tem um som que o Android consegue tocar no aviso.
  static bool _androidSound(Tone? t) =>
      t != null && (t.asset != null || t.systemUri != null);

  static AndroidNotificationSound? _soundOf(Tone? t) {
    if (t == null) return null;
    if (t.asset case final a?) return RawResourceAndroidNotificationSound(a);
    if (t.systemUri case final u?) return UriAndroidNotificationSound(u);
    return null;
  }

  static String _channelName(String base, Tone? tone) =>
      _androidSound(tone) ? '$base (${tone!.name})' : base;

  static NotificationDetails _details(PlannedReminder r) {
    final tone = r.tone;
    final own = _hasOwnSound(tone);
    return switch (r.channel) {
      ReminderChannel.lembretes => NotificationDetails(
        android: AndroidNotificationDetails(
          channelId('lembretes', tone),
          _channelName('Tasks e agenda', tone),
          channelDescription: 'Lembretes de tasks e compromissos',
          importance: Importance.high,
          priority: Priority.high,
          category: AndroidNotificationCategory.reminder,
          sound: _soundOf(tone),
        ),
        windows: WindowsNotificationDetails(
          scenario: WindowsNotificationScenario.reminder,
          actions: _windowsButtons,
          audio: WindowsNotificationAudio.preset(
            sound: WindowsNotificationSound.reminder,
          ),
        ),
        // Linux: com toque da galeria, quem toca é o app ([playTone]).
        linux: own ? const LinuxNotificationDetails(suppressSound: true) : null,
      ),
      ReminderChannel.pomodoro => NotificationDetails(
        android: AndroidNotificationDetails(
          channelId('pomodoro', tone),
          _channelName('Pomodoro', tone),
          channelDescription: 'Fim do foco e fim da pausa',
          importance: Importance.high,
          priority: Priority.high,
          category: AndroidNotificationCategory.alarm,
          sound: _soundOf(tone),
        ),
        windows: const WindowsNotificationDetails(
          scenario: WindowsNotificationScenario.reminder,
          actions: _windowsButtons,
        ),
      ),
      ReminderChannel.alarme => _alarm(tone),
    };
  }

  /// Como alarme de celular: toca o som em repetição até tocar em
  /// "Desativar". No Android abre em tela cheia (inclusive com a tela
  /// bloqueada) e usa o volume do alarme.
  ///
  /// O Android toca o toque da galeria ([tone]); sem toque, o alarme do
  /// sistema. O Windows só aceita som próprio em app instalado por MSIX: lá
  /// o aviso segue com o alarme do sistema (vale com o app fechado) e, com o
  /// app aberto, [PomodoroAlarm] tira o aviso e toca o toque pelo app.
  static NotificationDetails _alarm(Tone? tone) => NotificationDetails(
    android: AndroidNotificationDetails(
      channelId('pomodoro_alarme', tone),
      _channelName('Pomodoro: alarme', tone),
      channelDescription:
          'Fim do foco e da pausa tocando como alarme até desativar',
      importance: Importance.max,
      priority: Priority.max,
      category: AndroidNotificationCategory.alarm,
      fullScreenIntent: true,
      audioAttributesUsage: AudioAttributesUsage.alarm,
      sound:
          _soundOf(tone) ??
          const UriAndroidNotificationSound(
            'content://settings/system/alarm_alert',
          ),
      enableVibration: true,
      vibrationPattern: Int64List.fromList([0, 800, 600, 800, 600]),
      additionalFlags: _insistent,
      ongoing: true,
      autoCancel: false,
      visibility: NotificationVisibility.public,
      actions: const [
        AndroidNotificationAction(
          _dismissAction,
          'Desativar',
          cancelNotification: true,
        ),
      ],
    ),
    windows: WindowsNotificationDetails(
      scenario: WindowsNotificationScenario.alarm,
      actions: const [
        WindowsAction(content: 'Abrir', arguments: 'abrir'),
        WindowsAction(content: 'Desativar', arguments: _dismissAction),
      ],
      audio: WindowsNotificationAudio.preset(
        sound: WindowsNotificationSound.alarm1,
        shouldLoop: true,
      ),
    ),
    // Linux: fica até fechar; o som em repetição quem toca é o app.
    linux: const LinuxNotificationDetails(
      urgency: LinuxNotificationUrgency.critical,
      resident: true,
      suppressSound: true,
      actions: [
        LinuxNotificationAction(key: _dismissAction, label: 'Desativar'),
      ],
    ),
  );
}
