import 'dart:convert';

import 'database.dart';
import 'task_repository.dart';

/// Em que parte do ciclo o pomodoro está.
enum PomodoroPhase {
  /// Nada correndo: esperando começar um bloco de foco.
  parado('Pronto para focar'),

  /// Bloco de foco numa task.
  foco('Foco'),

  /// Pausa depois de cada bloco.
  pausaCurta('Pausa curta'),

  /// Pausa maior depois de alguns blocos.
  pausaLonga('Pausa longa');

  const PomodoroPhase(this.label);
  final String label;

  bool get isBreak => this == pausaCurta || this == pausaLonga;
}

/// Tempos do pomodoro. Ficam só neste aparelho (não sincronizam).
class PomodoroSettings {
  const PomodoroSettings({
    this.focusMinutes = 25,
    this.shortBreakMinutes = 5,
    this.longBreakMinutes = 15,
    this.blocksBeforeLongBreak = 4,
    this.alarm = true,
    this.autoFloat = true,
    this.appTone = true,
  });

  final int focusMinutes;
  final int shortBreakMinutes;
  final int longBreakMinutes;

  /// Quantos blocos de foco (de qualquer task) até a pausa longa.
  final int blocksBeforeLongBreak;

  /// O fim do foco e da pausa toca como alarme de celular: som em repetição
  /// até tocar em "Desativar".
  final bool alarm;

  /// Ao sair do app (Android) ou minimizar/fechar a janela (Windows e
  /// Linux) com o pomodoro correndo, o cronômetro fica numa janela
  /// flutuante por cima de tudo.
  final bool autoFloat;

  /// O alarme toca o toque próprio do app (`assets/som/toque_tdah.wav`, um
  /// jazz calmo de uns 25 s em loop). Desligado, usa o som de alarme do sistema.
  final bool appTone;

  /// Tempos próprios de uma task, como ficam no banco ("50/10/20").
  String get taskTimesText =>
      '$focusMinutes/$shortBreakMinutes/$longBreakMinutes';

  /// Estes ajustes com os tempos próprios de uma task ([Task.pomodoroTimes]).
  /// `null` quando a task não tem tempos próprios (ou o texto não serve).
  PomodoroSettings? withTaskTimes(String? text) {
    if (text == null) return null;
    final parts = text.split('/').map(int.tryParse).toList();
    if (parts.length != 3 || parts.any((m) => m == null || m <= 0)) {
      return null;
    }
    return copyWith(
      focusMinutes: parts[0],
      shortBreakMinutes: parts[1],
      longBreakMinutes: parts[2],
    );
  }

  /// Mesmos tempos de foco e pausas.
  bool sameTimes(PomodoroSettings o) =>
      o.focusMinutes == focusMinutes &&
      o.shortBreakMinutes == shortBreakMinutes &&
      o.longBreakMinutes == longBreakMinutes;

  Duration durationOf(PomodoroPhase phase) => Duration(
    minutes: switch (phase) {
      PomodoroPhase.foco => focusMinutes,
      PomodoroPhase.pausaCurta => shortBreakMinutes,
      PomodoroPhase.pausaLonga => longBreakMinutes,
      PomodoroPhase.parado => 0,
    },
  );

  PomodoroSettings copyWith({
    int? focusMinutes,
    int? shortBreakMinutes,
    int? longBreakMinutes,
    int? blocksBeforeLongBreak,
    bool? alarm,
    bool? autoFloat,
    bool? appTone,
  }) => PomodoroSettings(
    focusMinutes: focusMinutes ?? this.focusMinutes,
    shortBreakMinutes: shortBreakMinutes ?? this.shortBreakMinutes,
    longBreakMinutes: longBreakMinutes ?? this.longBreakMinutes,
    blocksBeforeLongBreak: blocksBeforeLongBreak ?? this.blocksBeforeLongBreak,
    alarm: alarm ?? this.alarm,
    autoFloat: autoFloat ?? this.autoFloat,
    appTone: appTone ?? this.appTone,
  );

  Map<String, Object?> toJson() => {
    'foco': focusMinutes,
    'pausaCurta': shortBreakMinutes,
    'pausaLonga': longBreakMinutes,
    'blocos': blocksBeforeLongBreak,
    'alarme': alarm,
    'flutuarAoSair': autoFloat,
    'toqueDoApp': appTone,
  };

  factory PomodoroSettings.fromJson(Map<String, Object?> j) {
    const d = PomodoroSettings();
    int read(String k, int fallback) => (j[k] as int?) ?? fallback;
    return PomodoroSettings(
      focusMinutes: read('foco', d.focusMinutes),
      shortBreakMinutes: read('pausaCurta', d.shortBreakMinutes),
      longBreakMinutes: read('pausaLonga', d.longBreakMinutes),
      blocksBeforeLongBreak: read('blocos', d.blocksBeforeLongBreak),
      alarm: (j['alarme'] as bool?) ?? d.alarm,
      autoFloat: (j['flutuarAoSair'] as bool?) ?? d.autoFloat,
      appTone: (j['toqueDoApp'] as bool?) ?? d.appTone,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PomodoroSettings &&
      other.focusMinutes == focusMinutes &&
      other.shortBreakMinutes == shortBreakMinutes &&
      other.longBreakMinutes == longBreakMinutes &&
      other.blocksBeforeLongBreak == blocksBeforeLongBreak &&
      other.alarm == alarm &&
      other.autoFloat == autoFloat &&
      other.appTone == appTone;

  @override
  int get hashCode => Object.hash(
    focusMinutes,
    shortBreakMinutes,
    longBreakMinutes,
    blocksBeforeLongBreak,
    alarm,
    autoFloat,
    appTone,
  );
}

/// Estado do temporizador, salvo para sobreviver ao app ser fechado.
class PomodoroState {
  const PomodoroState({
    this.phase = PomodoroPhase.parado,
    this.endsAt,
    this.pausedRemaining,
    this.taskId,
    this.blocksInCycle = 0,
    this.customTimes,
  });

  final PomodoroPhase phase;

  /// Quando a fase termina (se está correndo).
  final DateTime? endsAt;

  /// Tempo que faltava quando foi pausado (se está pausado).
  final Duration? pausedRemaining;

  /// Task em foco (pode não ter nenhuma).
  final int? taskId;

  /// Blocos de foco feitos desde a última pausa longa.
  final int blocksInCycle;

  /// Tempos "só desta vez" (foco e pausas), no lugar dos padrões até
  /// voltar ao padrão. `null` = usa os tempos padrão.
  final PomodoroSettings? customTimes;

  Map<String, Object?> toJson() => {
    'fase': phase.name,
    'terminaEm': endsAt?.millisecondsSinceEpoch,
    'faltavaMs': pausedRemaining?.inMilliseconds,
    'task': taskId,
    'blocos': blocksInCycle,
    'tempos': customTimes?.toJson(),
  };

  factory PomodoroState.fromJson(Map<String, Object?> j) {
    final ends = j['terminaEm'] as int?;
    final left = j['faltavaMs'] as int?;
    return PomodoroState(
      phase: PomodoroPhase.values.firstWhere(
        (p) => p.name == j['fase'],
        orElse: () => PomodoroPhase.parado,
      ),
      endsAt: ends == null ? null : DateTime.fromMillisecondsSinceEpoch(ends),
      pausedRemaining: left == null ? null : Duration(milliseconds: left),
      taskId: j['task'] as int?,
      blocksInCycle: (j['blocos'] as int?) ?? 0,
      customTimes: j['tempos'] is Map
          ? PomodoroSettings.fromJson(
              (j['tempos'] as Map).cast<String, Object?>(),
            )
          : null,
    );
  }
}

/// Guarda os tempos e o estado do pomodoro, e soma os blocos nas tasks.
class PomodoroRepository {
  PomodoroRepository(this._db, this.tasks);

  final AppDatabase _db;
  final TaskRepository tasks;

  static const _settingsKey = 'pomodoro.ajustes';
  static const _stateKey = 'pomodoro.estado';

  Future<PomodoroSettings> loadSettings() async {
    final raw = await _db.getSetting(_settingsKey);
    if (raw == null) return const PomodoroSettings();
    try {
      return PomodoroSettings.fromJson(jsonDecode(raw) as Map<String, Object?>);
    } on Object {
      return const PomodoroSettings();
    }
  }

  Future<void> saveSettings(PomodoroSettings s) =>
      _db.setSetting(_settingsKey, jsonEncode(s.toJson()));

  Future<PomodoroState> loadState() async {
    final raw = await _db.getSetting(_stateKey);
    if (raw == null) return const PomodoroState();
    try {
      return PomodoroState.fromJson(jsonDecode(raw) as Map<String, Object?>);
    } on Object {
      return const PomodoroState();
    }
  }

  Future<void> saveState(PomodoroState s) =>
      _db.setSetting(_stateKey, jsonEncode(s.toJson()));

  /// Um bloco de foco terminou: conta na task (se houver).
  Future<void> recordFocusBlock(int? taskId) async {
    if (taskId != null) await tasks.addCompletedPomodoro(taskId);
  }
}
