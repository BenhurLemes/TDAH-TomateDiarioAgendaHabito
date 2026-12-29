import 'dart:convert';

import 'package:drift/drift.dart' show TableUpdateQuery;
import 'package:intl/intl.dart';

import 'agenda_repository.dart';
import 'database.dart';
import 'pomodoro_repository.dart';
import 'tone_repository.dart';

/// Canal do aviso (no Android vira um canal que dá para silenciar à parte).
enum ReminderChannel {
  /// Tasks e compromissos da agenda.
  lembretes,

  /// Fim de foco e de pausa do pomodoro.
  pomodoro,

  /// Fim de foco e de pausa do pomodoro tocando como alarme (som em
  /// repetição e tela cheia até desativar).
  alarme;

  bool get isAlarm => this == alarme;
}

/// Um aviso a mostrar no sistema numa certa hora.
class PlannedReminder {
  const PlannedReminder({
    required this.id,
    required this.at,
    required this.title,
    required this.body,
    required this.channel,
    this.tone,
  });

  /// Número do aviso no sistema. Para a mesma ocorrência é sempre o mesmo,
  /// então reagendar substitui em vez de duplicar.
  final int id;
  final DateTime at;
  final String title;
  final String body;
  final ReminderChannel channel;

  /// Toque da galeria. `null` (ou o som do sistema) = som padrão do canal.
  final Tone? tone;

  @override
  bool operator ==(Object other) =>
      other is PlannedReminder &&
      other.id == id &&
      other.at == at &&
      other.title == title &&
      other.body == body &&
      other.channel == channel &&
      other.tone == tone;

  @override
  int get hashCode => Object.hash(id, at, title, body, channel, tone);

  @override
  String toString() => 'PlannedReminder($id, $at, $title, $body)';
}

/// Ajustes dos avisos. Ficam só neste aparelho (não sincronizam): cada
/// aparelho decide se quer apitar.
class ReminderSettings {
  const ReminderSettings({
    this.tasks = true,
    this.events = true,
    this.pomodoro = true,
    this.pomodoroTimer = true,
    this.eventMinutesBefore = 10,
    this.taskMinutesBefore = 0,
    this.allDayHour = 8,
    this.taskLate = true,
  });

  /// Avisar tasks com data.
  final bool tasks;

  /// Avisar compromissos da agenda.
  final bool events;

  /// Avisar fim de foco e de pausa.
  final bool pomodoro;

  /// Mostrar a contagem do pomodoro na barra de notificações (Android)
  /// enquanto o foco ou a pausa correm.
  final bool pomodoroTimer;

  /// Quantos minutos antes de um compromisso com horário.
  final int eventMinutesBefore;

  /// Quantos minutos antes de uma task com horário.
  final int taskMinutesBefore;

  /// A que horas avisar itens "o dia todo" (tasks sem horário e eventos de
  /// dia inteiro). `null` = não avisar esses.
  final int? allDayHour;

  /// Avisar que a task com horário está atrasada, [taskLateAfter] (30 min)
  /// depois do horário de começar, se ainda estiver pendente.
  final bool taskLate;

  ReminderSettings copyWith({
    bool? tasks,
    bool? events,
    bool? pomodoro,
    bool? pomodoroTimer,
    int? eventMinutesBefore,
    int? taskMinutesBefore,
    int? Function()? allDayHour,
    bool? taskLate,
  }) => ReminderSettings(
    tasks: tasks ?? this.tasks,
    events: events ?? this.events,
    pomodoro: pomodoro ?? this.pomodoro,
    pomodoroTimer: pomodoroTimer ?? this.pomodoroTimer,
    eventMinutesBefore: eventMinutesBefore ?? this.eventMinutesBefore,
    taskMinutesBefore: taskMinutesBefore ?? this.taskMinutesBefore,
    allDayHour: allDayHour != null ? allDayHour() : this.allDayHour,
    taskLate: taskLate ?? this.taskLate,
  );

  Map<String, Object?> toJson() => {
    'tasks': tasks,
    'eventos': events,
    'pomodoro': pomodoro,
    'pomodoroContagem': pomodoroTimer,
    'eventoMinAntes': eventMinutesBefore,
    'taskMinAntes': taskMinutesBefore,
    'diaTodoHora': allDayHour,
    'taskAtrasada': taskLate,
  };

  factory ReminderSettings.fromJson(Map<String, Object?> j) {
    const d = ReminderSettings();
    return ReminderSettings(
      tasks: (j['tasks'] as bool?) ?? d.tasks,
      events: (j['eventos'] as bool?) ?? d.events,
      pomodoro: (j['pomodoro'] as bool?) ?? d.pomodoro,
      pomodoroTimer: (j['pomodoroContagem'] as bool?) ?? d.pomodoroTimer,
      eventMinutesBefore: (j['eventoMinAntes'] as int?) ?? d.eventMinutesBefore,
      taskMinutesBefore: (j['taskMinAntes'] as int?) ?? d.taskMinutesBefore,
      allDayHour: j.containsKey('diaTodoHora')
          ? j['diaTodoHora'] as int?
          : d.allDayHour,
      taskLate: (j['taskAtrasada'] as bool?) ?? d.taskLate,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ReminderSettings &&
      other.tasks == tasks &&
      other.events == events &&
      other.pomodoro == pomodoro &&
      other.pomodoroTimer == pomodoroTimer &&
      other.eventMinutesBefore == eventMinutesBefore &&
      other.taskMinutesBefore == taskMinutesBefore &&
      other.allDayHour == allDayHour &&
      other.taskLate == taskLate;

  @override
  int get hashCode => Object.hash(
    tasks,
    events,
    pomodoro,
    pomodoroTimer,
    eventMinutesBefore,
    taskMinutesBefore,
    allDayHour,
    taskLate,
  );
}

/// Números fixos dos avisos do pomodoro (os da agenda ficam acima de 1000).
///
/// Fim do foco e fim da pausa têm números diferentes de propósito: quando o
/// foco acaba com o app aberto, a pausa é agendada na mesma hora, e com o
/// mesmo número ela tomaria o lugar do aviso do foco antes de ele aparecer.
const pomodoroFocusEndId = 1;
const pomodoroBreakEndId = 2;

/// A contagem do pomodoro que fica fixa na barra de notificações.
const pomodoroTimerId = 4;

/// Contagem do pomodoro na barra de notificações (fixa enquanto corre).
class PomodoroTimerNotice {
  const PomodoroTimerNotice({
    required this.title,
    required this.body,
    this.endsAt,
  });

  final String title;
  final String body;

  /// Hora em que a fase termina (contagem regressiva). `null` = pausado.
  final DateTime? endsAt;

  /// Monta a contagem da fase atual. `null` quando nada está correndo.
  static PomodoroTimerNotice? of({
    required PomodoroPhase phase,
    required DateTime? endsAt,
    required Duration? pausedRemaining,
    String? taskTitle,
  }) {
    if (phase == PomodoroPhase.parado) return null;
    if (endsAt == null && pausedRemaining == null) return null;
    final title = phase == PomodoroPhase.foco && taskTitle != null
        ? 'Foco: $taskTitle'
        : phase.label;
    if (endsAt == null) {
      final m = (pausedRemaining!.inSeconds / 60).ceil();
      return PomodoroTimerNotice(
        title: '$title (pausado)',
        body: 'Faltam $m min. Abra o app para continuar.',
      );
    }
    return PomodoroTimerNotice(
      title: title,
      body: 'Termina às ${DateFormat('HH:mm').format(endsAt)}',
      endsAt: endsAt,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PomodoroTimerNotice &&
      other.title == title &&
      other.body == body &&
      other.endsAt == endsAt;

  @override
  int get hashCode => Object.hash(title, body, endsAt);
}

/// Monta a lista de avisos a partir da agenda, das tasks e do pomodoro.
class ReminderRepository {
  ReminderRepository(this._db, this._agenda, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final AgendaRepository _agenda;
  final DateTime Function() _clock;

  /// Quantos dias para a frente os avisos ficam agendados. O app refaz a
  /// lista sempre que abre (e de hora em hora enquanto está aberto).
  static const horizonDays = 14;

  /// Limite de avisos agendados de uma vez (o Android aceita até 500 por
  /// app; sobra folga).
  static const maxReminders = 120;

  static const _settingsKey = 'avisos.ajustes';
  static final _hm = DateFormat('HH:mm', 'pt_BR');

  Future<ReminderSettings> loadSettings() async {
    final raw = await _db.getSetting(_settingsKey);
    if (raw == null) return const ReminderSettings();
    try {
      return ReminderSettings.fromJson(jsonDecode(raw) as Map<String, Object?>);
    } on Object {
      return const ReminderSettings();
    }
  }

  Future<void> saveSettings(ReminderSettings s) =>
      _db.setSetting(_settingsKey, jsonEncode(s.toJson()));

  /// Avisa quando tasks ou eventos mudam (inclusive pela sincronização).
  Stream<void> get changes => _db
      .tableUpdates(
        TableUpdateQuery.onAllTables([
          _db.tasks,
          _db.events,
          _db.eventExceptions,
          _db.boards,
          _db.boardLists,
          _db.boardCards,
        ]),
      )
      .map((_) {});

  /// Busca o título de uma task (para o aviso do pomodoro).
  Future<String?> taskTitle(int id) async =>
      (await _agenda.tasks.getById(id))?.title;

  /// Avisos de tasks e compromissos dos próximos [horizonDays] dias, em
  /// ordem de horário.
  /// [taskTone] e [eventTone]: toques da galeria (`null` = som do sistema).
  Future<List<PlannedReminder>> planAgenda(
    ReminderSettings s, {
    Tone? taskTone,
    Tone? eventTone,
  }) async {
    if (!s.tasks && !s.events) return const [];
    final now = _clock();
    // Desde ontem: task das 23:50 (ou que termina depois da meia-noite)
    // ainda pode avisar hoje que está atrasada.
    final from = dayOf(now.subtract(const Duration(days: 1)));
    final to = DateTime(from.year, from.month, from.day + horizonDays + 2);
    final byDay = await _agenda.loadRange(from, to);

    final out = <PlannedReminder>[];
    for (final items in byDay.values) {
      for (final item in items) {
        for (final r in _remindersFor(item, s, taskTone, eventTone)) {
          if (r.at.isAfter(now)) out.add(r);
        }
      }
    }
    out.sort((a, b) => a.at.compareTo(b.at));
    return out.length > maxReminders ? out.sublist(0, maxReminders) : out;
  }

  /// O aviso de um item e, numa task com horário, também o da hora de
  /// começar (se o lembrete for antes) e o de atrasada.
  List<PlannedReminder> _remindersFor(
    AgendaItem item,
    ReminderSettings s,
    Tone? taskTone,
    Tone? eventTone,
  ) {
    final main = _reminderFor(item, s, taskTone, eventTone);
    if (item is! TaskOccurrence ||
        item.allDay ||
        item.done ||
        !s.tasks ||
        item.task.reminderMinutes == noTaskReminder) {
      return [?main];
    }
    final kind = item.projected ? 'Rotina' : 'Task';
    final at = '${item.task.syncId}@${item.start.millisecondsSinceEpoch}';
    // Com hora de fim, só está atrasada quando ela passa. Conta a partir
    // da ocorrência, que pode ser a de outro dia da rotina.
    final lateAt = item.start.add(
      item.task.lateAt!.difference(item.task.dueAt!),
    );
    final byEnd = lateAt.isAfter(item.start.add(taskLateAfter));
    return [
      ?main,
      // Lembrete antes do horário: avisa também na hora de começar.
      if (main != null && main.at.isBefore(item.start))
        PlannedReminder(
          id: reminderId('start:task:$at'),
          at: item.start,
          title: item.title,
          body: 'Hora de começar (${_hm.format(item.start)})',
          channel: ReminderChannel.lembretes,
          tone: taskTone,
        ),
      if (s.taskLate)
        PlannedReminder(
          id: reminderId('late:task:$at'),
          at: lateAt,
          title: item.title,
          body: byEnd
              ? '$kind atrasada: era para terminar às ${_hm.format(lateAt)}'
              : '$kind atrasada: era para começar às '
                    '${_hm.format(item.start)}',
          channel: ReminderChannel.lembretes,
          tone: taskTone,
        ),
    ];
  }

  PlannedReminder? _reminderFor(
    AgendaItem item,
    ReminderSettings s,
    Tone? taskTone,
    Tone? eventTone,
  ) {
    final DateTime at;
    final String body;
    final String key;
    switch (item) {
      case EventOccurrence(:final event):
        if (!s.events) return null;
        key = 'event:${event.syncId}';
        if (item.allDay) {
          final hour = s.allDayHour;
          if (hour == null) return null;
          at = _atHour(item.start, hour);
          body = 'Hoje, o dia todo';
        } else {
          at = item.start.subtract(Duration(minutes: s.eventMinutesBefore));
          body = s.eventMinutesBefore == 0
              ? 'Começa agora (${_hm.format(item.start)})'
              : 'Começa às ${_hm.format(item.start)} '
                    '(em ${_minutes(s.eventMinutesBefore)})';
        }
      case TaskOccurrence(:final task):
        if (!s.tasks || item.done) return null;
        final own = task.reminderMinutes;
        if (own == noTaskReminder) return null;
        key = 'task:${task.syncId}';
        final kind = item.projected ? 'Rotina' : 'Task';
        if (own != null) {
          // Lembrete escolhido na própria task (como o dos cartões).
          final r = _ownReminder(item.start, item.allDay, own, s, kind);
          at = r.$1;
          body = r.$2;
        } else if (item.allDay) {
          final hour = s.allDayHour;
          if (hour == null) return null;
          at = _atHour(item.start, hour);
          body = '$kind para hoje';
        } else {
          at = item.start.subtract(Duration(minutes: s.taskMinutesBefore));
          body = s.taskMinutesBefore == 0
              ? '$kind para agora (${_hm.format(item.start)})'
              : '$kind para as ${_hm.format(item.start)} '
                    '(em ${_minutes(s.taskMinutesBefore)})';
        }
      case CardOccurrence(:final card, :final due):
        final minutes = card.reminderMinutes;
        if (!s.tasks || item.done || minutes == null) return null;
        key = 'card:${card.syncId}';
        final where = '${due.board.name} › ${due.list.name}';
        if (item.allDay) {
          // Sem horário: avisa na hora de "o dia todo" (ou 8h), tantos dias
          // antes quanto o lembrete pede.
          final days = minutes ~/ 1440;
          at = _atHour(
            DateTime(item.start.year, item.start.month, item.start.day - days),
            s.allDayHour ?? 8,
          );
          body = days == 0
              ? 'Entrega hoje · $where'
              : 'Entrega em ${item.start.day.toString().padLeft(2, '0')}/'
                    '${item.start.month.toString().padLeft(2, '0')} · $where';
        } else {
          at = item.start.subtract(Duration(minutes: minutes));
          body = minutes == 0
              ? 'Entrega agora (${_hm.format(item.start)}) · $where'
              : 'Entrega ${_whenLabel(at, item.start)} · $where';
        }
    }
    return PlannedReminder(
      id: reminderId('$key@${item.start.millisecondsSinceEpoch}'),
      at: at,
      title: item.title,
      body: body,
      channel: ReminderChannel.lembretes,
      tone: item is EventOccurrence ? eventTone : taskTone,
    );
  }

  /// Hora e texto de um lembrete "tantos minutos antes" escolhido no item.
  /// Sem horário: avisa na hora de "o dia todo" (ou 8h), tantos dias antes
  /// quanto o lembrete pede.
  static (DateTime, String) _ownReminder(
    DateTime start,
    bool allDay,
    int minutes,
    ReminderSettings s,
    String kind,
  ) {
    if (allDay) {
      final days = minutes ~/ 1440;
      final at = _atHour(
        DateTime(start.year, start.month, start.day - days),
        s.allDayHour ?? 8,
      );
      return (
        at,
        days == 0
            ? '$kind para hoje'
            : '$kind para ${days == 1 ? 'amanhã' : DateFormat('dd/MM').format(start)}',
      );
    }
    final at = start.subtract(Duration(minutes: minutes));
    return (
      at,
      minutes == 0
          ? '$kind para agora (${_hm.format(start)})'
          : minutes < 1440
          ? '$kind ${_whenLabel(at, start)} (em ${_minutes(minutes)})'
          : '$kind ${_whenLabel(at, start)}',
    );
  }

  /// Avisos do pomodoro: fim da fase atual e, se estiver no foco, também o
  /// fim da pausa que começa sozinha logo depois.
  static List<PlannedReminder> planPomodoro({
    required PomodoroPhase phase,
    required DateTime? endsAt,
    required PomodoroSettings settings,
    required int blocksInCycle,
    String? taskTitle,
    Tone? tone,
  }) {
    if (endsAt == null || phase == PomodoroPhase.parado) return const [];
    final channel = settings.alarm
        ? ReminderChannel.alarme
        : ReminderChannel.pomodoro;
    const breakOver = 'Pausa acabou';
    const breakBody = 'Bora para o próximo bloco? Abra o app para começar.';
    if (phase.isBreak) {
      return [
        PlannedReminder(
          id: pomodoroBreakEndId,
          at: endsAt,
          title: breakOver,
          body: breakBody,
          channel: channel,
          tone: tone,
        ),
      ];
    }
    final next = blocksInCycle + 1 >= settings.blocksBeforeLongBreak
        ? PomodoroPhase.pausaLonga
        : PomodoroPhase.pausaCurta;
    final pause = settings.durationOf(next);
    final what = taskTitle == null ? '' : ' em "$taskTitle"';
    return [
      PlannedReminder(
        id: pomodoroFocusEndId,
        at: endsAt,
        title: 'Bloco de foco feito!',
        body:
            'Terminou o foco$what. ${next.label} de '
            '${_minutes(pause.inMinutes)} começou.',
        channel: channel,
        tone: tone,
      ),
      PlannedReminder(
        id: pomodoroBreakEndId,
        at: endsAt.add(pause),
        title: breakOver,
        body: breakBody,
        channel: channel,
        tone: tone,
      ),
    ];
  }

  /// "às 14:00" no mesmo dia; "amanhã às 14:00"; "em 05/12 às 14:00".
  static String _whenLabel(DateTime at, DateTime due) {
    final days = dayOf(due).difference(dayOf(at)).inDays;
    final hm = _hm.format(due);
    if (days == 0) return 'às $hm';
    if (days == 1) return 'amanhã às $hm';
    return 'em ${DateFormat('dd/MM').format(due)} às $hm';
  }

  static DateTime _atHour(DateTime day, int hour) =>
      DateTime(day.year, day.month, day.day, hour);

  static String _minutes(int m) {
    if (m < 60) return '$m min';
    final h = m ~/ 60;
    final rest = m % 60;
    return rest == 0 ? '$h h' : '$h h $rest min';
  }

  /// Número estável (entre 1000 e 2^31) para um aviso da agenda.
  static int reminderId(String key) {
    var h = 0x811c9dc5;
    for (final c in key.codeUnits) {
      h ^= c;
      h = (h * 0x01000193) & 0xffffffff;
    }
    return 1000 + h % 0x7fff0000;
  }
}
