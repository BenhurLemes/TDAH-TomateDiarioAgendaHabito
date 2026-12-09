import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/database.dart';
import '../../data/pomodoro_repository.dart';
import '../../data/task_repository.dart';
import '../../ui/app_theme.dart';
import '../../ui/widgets.dart';
import 'floating_window.dart';
import 'pomodoro_alarm.dart';
import 'pomodoro_controller.dart';

/// "12:05" a partir de uma duração (arredonda para cima: 0,4 s mostra 0:01).
String formatClock(Duration d) {
  final secs = (d.inMilliseconds / 1000).ceil();
  final m = secs ~/ 60;
  final s = secs % 60;
  return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
}

/// Tela do pomodoro: temporizador de foco ligado a uma task e as pausas.
class PomodoroPage extends StatelessWidget {
  const PomodoroPage({super.key, required this.controller, this.floating});

  final PomodoroController controller;

  /// Janela flutuante (fixar o cronômetro por cima dos outros apps).
  final FloatingWindow? floating;

  Future<void> _pinOnAndroid(BuildContext context, FloatingWindow f) async {
    final scheme = Theme.of(context).colorScheme;
    final messenger = ScaffoldMessenger.of(context);
    final r = await f.pin(
      background: scheme.surface.toARGB32(),
      foreground: scheme.onSurface.toARGB32(),
      label: pinLabel(controller),
      clock: formatClock(controller.remaining),
    );
    final msg = switch (r) {
      PinResult.ok => null,
      PinResult.needsPermission =>
        'Ligue "Sobrepor a outros apps" para o TDAH e toque em fixar de novo.',
      PinResult.failed => 'Não deu para fixar o cronômetro.',
    };
    if (msg != null) {
      messenger.showSnackBar(timedSnackBar(content: Text(msg)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Foco'),
        actions: [
          if (floating case final f? when f.supported)
            IconButton(
              tooltip: 'Janela flutuante (cronômetro por cima de tudo)',
              icon: const Icon(Icons.picture_in_picture_alt),
              onPressed: f.enter,
            ),
          // Android: fixar fica aqui (a janelinha do sistema não tem
          // botões do app). No computador fica na própria janelinha.
          if (floating case final f? when f.isAndroid && f.canPin)
            ListenableBuilder(
              listenable: f,
              builder: (context, _) => f.isPinned
                  ? IconButton(
                      tooltip: 'Desfixar o cronômetro',
                      icon: const Icon(Icons.push_pin),
                      onPressed: f.unpin,
                    )
                  : IconButton(
                      tooltip:
                          'Fixar na tela (meio transparente, o toque '
                          'passa para trás)',
                      icon: const Icon(Icons.push_pin_outlined),
                      onPressed: () => _pinOnAndroid(context, f),
                    ),
            ),
          IconButton(
            tooltip: 'Tempos padrão e ajustes do pomodoro',
            icon: const Icon(Icons.tune),
            onPressed: () => showPomodoroSettings(
              context,
              controller,
              pipAvailable: floating?.supported ?? false,
              desktop: floating?.isDesktop ?? false,
            ),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: controller,
        builder: (context, _) => Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: ListView(
              padding: const EdgeInsets.all(Space.xl),
              children: [
                _Dial(controller: controller),
                const SizedBox(height: 16),
                _CycleDots(controller: controller),
                const SizedBox(height: 8),
                _Hint(controller: controller),
                const SizedBox(height: 24),
                _Controls(controller: controller),
                const SizedBox(height: 24),
                _TaskCard(controller: controller),
                const SizedBox(height: Space.sm),
                _TimesCard(controller: controller),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Dial extends StatelessWidget {
  const _Dial({required this.controller});

  final PomodoroController controller;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final phase = controller.phase;
    final color = phase.isBreak ? scheme.tertiary : scheme.primary;
    final total = controller.total.inMilliseconds;
    final left = controller.remaining.inMilliseconds;
    final progress = phase == PomodoroPhase.parado || total == 0
        ? 0.0
        : 1 - left / total;

    return Center(
      child: SizedBox.square(
        dimension: 260,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Fundo do mostrador: um disco um pouco mais claro que a tela.
            Padding(
              padding: const EdgeInsets.all(14),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: scheme.surfaceContainer,
                ),
              ),
            ),
            CircularProgressIndicator(
              value: progress,
              strokeWidth: 10,
              strokeCap: StrokeCap.round,
              color: color,
              backgroundColor: scheme.surfaceContainerHighest,
            ),
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  phase.label,
                  style: Theme.of(context).textTheme.titleMedium
                      ?.copyWith(color: color),
                ),
                Text(
                  formatClock(controller.remaining),
                  style: Theme.of(context).textTheme.displayMedium?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (controller.isPaused)
                  Text(
                    'pausado',
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Bolinhas do ciclo: quantos blocos faltam para a pausa longa.
class _CycleDots extends StatelessWidget {
  const _CycleDots({required this.controller});

  final PomodoroController controller;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final n = controller.settings.blocksBeforeLongBreak;
    final done = controller.blocksInCycle.clamp(0, n);
    return Semantics(
      label: '$done de $n blocos até a pausa longa',
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var i = 0; i < n; i++)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Icon(
                i < done ? Icons.circle : Icons.circle_outlined,
                size: 14,
                color: i < done ? scheme.primary : scheme.outline,
              ),
            ),
        ],
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint({required this.controller});

  final PomodoroController controller;

  @override
  Widget build(BuildContext context) {
    final s = controller.settings;
    final left = s.blocksBeforeLongBreak - controller.blocksInCycle;
    final text = switch (controller.phase) {
      PomodoroPhase.parado =>
        left <= 1
            ? 'Próximo bloco e depois vem a pausa longa.'
            : 'Faltam $left blocos para a pausa longa.',
      PomodoroPhase.foco => 'Uma coisa só. Celular longe.',
      PomodoroPhase.pausaCurta => 'Levanta, bebe água, alonga.',
      PomodoroPhase.pausaLonga =>
        controller.blocksInCycle == 0
            ? 'Descansa de verdade!'
            : 'Você fez ${controller.blocksInCycle} blocos. '
                  'Descansa de verdade!',
    };
    return Text(
      text,
      textAlign: TextAlign.center,
      style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
    );
  }
}

class _Controls extends StatelessWidget {
  const _Controls({required this.controller});

  final PomodoroController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final buttons = <Widget>[
      if (c.phase == PomodoroPhase.parado) ...[
        FilledButton.icon(
          onPressed: c.startFocus,
          icon: const Icon(Icons.play_arrow),
          label: const Text('Começar foco'),
        ),
        OutlinedButton.icon(
          onPressed: () => c.startBreak(PomodoroPhase.pausaCurta),
          icon: const Icon(Icons.local_cafe_outlined),
          label: Text('Pausa curta (${c.timing.shortBreakMinutes} min)'),
        ),
        OutlinedButton.icon(
          onPressed: () => c.startBreak(PomodoroPhase.pausaLonga),
          icon: const Icon(Icons.self_improvement),
          label: Text('Pausa longa (${c.timing.longBreakMinutes} min)'),
        ),
      ] else ...[
        if (c.isPaused)
          FilledButton.icon(
            onPressed: c.resume,
            icon: const Icon(Icons.play_arrow),
            label: const Text('Continuar'),
          )
        else
          FilledButton.tonalIcon(
            onPressed: c.pause,
            icon: const Icon(Icons.pause),
            label: const Text('Pausar'),
          ),
        if (c.phase.isBreak)
          OutlinedButton.icon(
            onPressed: c.startFocus,
            icon: const Icon(Icons.skip_next),
            label: const Text('Pular pausa'),
          )
        else
          OutlinedButton.icon(
            onPressed: c.stop,
            icon: const Icon(Icons.stop),
            label: const Text('Parar'),
          ),
      ],
    ];
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 12,
      runSpacing: 8,
      children: buttons,
    );
  }
}

/// Tempos em uso (padrão ou só desta vez), com atalho para mudar e para
/// voltar ao padrão.
class _TimesCard extends StatelessWidget {
  const _TimesCard({required this.controller});

  final PomodoroController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final t = c.timing;
    final custom = c.hasCustomTimes;
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.timer_outlined, color: scheme.onSurfaceVariant),
                const SizedBox(width: Space.md),
                Expanded(
                  child: Text(
                    custom
                        ? 'Tempos só desta vez'
                        : c.hasTaskTimes
                        ? 'Tempos desta task'
                        : 'Tempos padrão',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: Space.xs),
            Text(
              'Foco ${t.focusMinutes} min · Pausa ${t.shortBreakMinutes} min'
              ' · Pausa longa ${t.longBreakMinutes} min',
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
            if (custom)
              Text(
                'Padrão: ${c.settings.focusMinutes} / '
                '${c.settings.shortBreakMinutes} / '
                '${c.settings.longBreakMinutes} min',
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.end,
                children: [
                  if (custom)
                    TextButton.icon(
                      onPressed: c.useDefaultTimes,
                      icon: const Icon(Icons.restart_alt),
                      label: const Text('Voltar ao padrão'),
                    ),
                  TextButton.icon(
                    onPressed: () => _edit(context),
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Mudar tempos'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _edit(BuildContext context) async {
    final result = await showPomodoroTimesDialog(
      context,
      initial: controller.timing,
      title: 'Tempos só desta vez',
      note: controller.phase != PomodoroPhase.parado
          ? 'Vale a partir do próximo foco ou pausa. O tempo padrão '
                'continua guardado; volte a ele quando quiser.'
          : 'O tempo padrão continua guardado; volte a ele quando quiser.',
    );
    if (result?.times case final t?) controller.setCustomTimes(t);
  }
}

/// Resposta do [showPomodoroTimesDialog]: [times] `null` = usar o padrão.
class PomodoroTimesChoice {
  const PomodoroTimesChoice(this.times);
  final PomodoroSettings? times;
}

/// Escolhe tempos de foco e pausas. Com [offerDefault], tem também o botão
/// "Usar o padrão". `null` = cancelou.
Future<PomodoroTimesChoice?> showPomodoroTimesDialog(
  BuildContext context, {
  required PomodoroSettings initial,
  required String title,
  required String note,
  bool offerDefault = false,
}) => showDialog<PomodoroTimesChoice>(
  context: context,
  builder: (context) => _TimesDialog(
    initial: initial,
    title: title,
    note: note,
    offerDefault: offerDefault,
  ),
);

class _TimesDialog extends StatefulWidget {
  const _TimesDialog({
    required this.initial,
    required this.title,
    required this.note,
    required this.offerDefault,
  });

  final PomodoroSettings initial;
  final String title;
  final String note;
  final bool offerDefault;

  @override
  State<_TimesDialog> createState() => _TimesDialogState();
}

class _TimesDialogState extends State<_TimesDialog> {
  late PomodoroSettings _s = widget.initial;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _Stepper(
              label: 'Foco',
              unit: 'min',
              value: _s.focusMinutes,
              min: 5,
              max: 90,
              step: 5,
              onChanged: (v) =>
                  setState(() => _s = _s.copyWith(focusMinutes: v)),
            ),
            _Stepper(
              label: 'Pausa curta',
              unit: 'min',
              value: _s.shortBreakMinutes,
              min: 1,
              max: 30,
              onChanged: (v) =>
                  setState(() => _s = _s.copyWith(shortBreakMinutes: v)),
            ),
            _Stepper(
              label: 'Pausa longa',
              unit: 'min',
              value: _s.longBreakMinutes,
              min: 5,
              max: 60,
              step: 5,
              onChanged: (v) =>
                  setState(() => _s = _s.copyWith(longBreakMinutes: v)),
            ),
            const SizedBox(height: Space.sm),
            Text(
              widget.note,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        if (widget.offerDefault)
          TextButton(
            onPressed: () =>
                Navigator.pop(context, const PomodoroTimesChoice(null)),
            child: const Text('Usar o padrão'),
          ),
        FilledButton(
          onPressed: () => Navigator.pop(context, PomodoroTimesChoice(_s)),
          child: const Text('Usar'),
        ),
      ],
    );
  }
}

/// A task em foco: quantos blocos já foram feitos contra a estimativa.
class _TaskCard extends StatelessWidget {
  const _TaskCard({required this.controller});

  final PomodoroController controller;

  TaskRepository get _tasks => controller.repo.tasks;

  Future<void> _pick(BuildContext context) async {
    final picked = await showTaskPicker(context, _tasks);
    if (picked == null) return;
    controller.selectTask(picked.id, task: picked);
  }

  Future<void> _finish(BuildContext context, Task task) async {
    final messenger = ScaffoldMessenger.of(context);
    await _tasks.setDone(task.id, true);
    controller.selectTask(null);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      timedSnackBar(
        content: const Text('Task concluída! 🎉 Escolha a próxima.'),
        action: SnackBarAction(
          label: 'Desfazer',
          onPressed: () async {
            await _tasks.setDone(task.id, false);
            controller.selectTask(task.id);
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final id = controller.taskId;
    if (id == null) {
      return Card(
        child: ListTile(
          leading: const Icon(Icons.task_alt),
          title: const Text('Nenhuma task escolhida'),
          subtitle: const Text('Os blocos contam na task escolhida.'),
          trailing: TextButton(
            onPressed: () => _pick(context),
            child: const Text('Escolher'),
          ),
        ),
      );
    }
    return StreamBuilder<Task?>(
      key: ValueKey(id),
      stream: _tasks.watchById(id),
      builder: (context, snap) {
        final task = snap.data;
        if (task == null) {
          return Card(
            child: ListTile(
              leading: const Icon(Icons.task_alt),
              title: Text(
                snap.connectionState == ConnectionState.waiting
                    ? '…'
                    : 'Task apagada',
              ),
              trailing: TextButton(
                onPressed: () => _pick(context),
                child: const Text('Escolher'),
              ),
            ),
          );
        }
        return Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  task.title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                _Estimate(task: task),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => _pick(context),
                      child: const Text('Trocar'),
                    ),
                    if (task.completedAt == null)
                      TextButton.icon(
                        onPressed: () => _finish(context, task),
                        icon: const Icon(Icons.check),
                        label: const Text('Concluir task'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Estimate extends StatelessWidget {
  const _Estimate({required this.task});

  final Task task;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final done = task.completedPomodoros;
    final est = task.estimatedPomodoros;
    if (est == 0) {
      return Text(
        done == 1
            ? '1 bloco feito (sem estimativa)'
            : '$done blocos feitos (sem estimativa)',
        style: TextStyle(color: scheme.onSurfaceVariant),
      );
    }
    final over = done - est;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LinearProgressIndicator(
          value: (done / est).clamp(0, 1).toDouble(),
          color: over > 0 ? scheme.error : null,
        ),
        const SizedBox(height: 6),
        Text(
          over > 0
              ? '$done de $est blocos · passou $over da estimativa'
              : '$done de $est blocos estimados',
          style: TextStyle(
            color: over > 0 ? scheme.error : scheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

/// Lista as tasks pendentes para escolher uma (a do foco, por padrão).
Future<Task?> showTaskPicker(
  BuildContext context,
  TaskRepository tasks, {
  String title = 'Focar em qual task?',
}) {
  return showModalBottomSheet<Task>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => StreamBuilder<List<Task>>(
      stream: tasks.watch(TaskFilter.pendentes),
      builder: (context, snap) {
        final list = snap.data;
        if (list == null) {
          return const SizedBox(
            height: 160,
            child: Center(child: CircularProgressIndicator()),
          );
        }
        if (list.isEmpty) {
          return const SizedBox(
            height: 160,
            child: Center(child: Text('Nenhuma task pendente.')),
          );
        }
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.7,
          ),
          child: ListView(
            shrinkWrap: true,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(title),
              ),
              for (final t in list)
                ListTile(
                  leading: Icon(
                    t.recurrence == null
                        ? Icons.radio_button_unchecked
                        : Icons.repeat,
                  ),
                  title: Text(t.title),
                  subtitle: t.recurrence == null
                      ? null
                      : Text(t.recurrence!.describe()),
                  trailing: t.estimatedPomodoros > 0
                      ? Text('${t.completedPomodoros}/${t.estimatedPomodoros}')
                      : null,
                  onTap: () => Navigator.pop(context, t),
                ),
            ],
          ),
        );
      },
    ),
  );
}

/// Ajustes dos tempos: foco, pausas e quantos blocos até a pausa longa.
Future<void> showPomodoroSettings(
  BuildContext context,
  PomodoroController controller, {
  bool pipAvailable = false,
  bool desktop = false,
}) async {
  final result = await showDialog<PomodoroSettings>(
    context: context,
    builder: (context) => _SettingsDialog(
      initial: controller.settings,
      pipAvailable: pipAvailable,
      desktop: desktop,
    ),
  );
  if (result != null) await controller.saveSettings(result);
}

class _SettingsDialog extends StatefulWidget {
  const _SettingsDialog({
    required this.initial,
    this.pipAvailable = false,
    this.desktop = false,
  });

  /// Computador: a janela flutua ao minimizar/fechar.
  final bool desktop;

  final PomodoroSettings initial;

  /// Mostra a opção de entrar sozinho na janela flutuante (Android).
  final bool pipAvailable;

  @override
  State<_SettingsDialog> createState() => _SettingsDialogState();
}

class _SettingsDialogState extends State<_SettingsDialog> {
  late PomodoroSettings _s = widget.initial;
  final _preview = TonePreview();
  var _previewing = false;

  @override
  void dispose() {
    unawaited(_preview.stop());
    super.dispose();
  }

  void _togglePreview() {
    if (_previewing) {
      unawaited(_preview.stop());
      setState(() => _previewing = false);
      return;
    }
    setState(() => _previewing = true);
    unawaited(
      _preview.play(
        onDone: () {
          if (mounted) setState(() => _previewing = false);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Tempos padrão do pomodoro'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _Stepper(
              label: 'Foco',
              unit: 'min',
              value: _s.focusMinutes,
              min: 5,
              max: 90,
              step: 5,
              onChanged: (v) =>
                  setState(() => _s = _s.copyWith(focusMinutes: v)),
            ),
            _Stepper(
              label: 'Pausa curta',
              unit: 'min',
              value: _s.shortBreakMinutes,
              min: 1,
              max: 30,
              onChanged: (v) =>
                  setState(() => _s = _s.copyWith(shortBreakMinutes: v)),
            ),
            _Stepper(
              label: 'Pausa longa',
              unit: 'min',
              value: _s.longBreakMinutes,
              min: 5,
              max: 60,
              step: 5,
              onChanged: (v) =>
                  setState(() => _s = _s.copyWith(longBreakMinutes: v)),
            ),
            _Stepper(
              label: 'Pausa longa a cada',
              unit: 'blocos',
              value: _s.blocksBeforeLongBreak,
              min: 2,
              max: 8,
              onChanged: (v) =>
                  setState(() => _s = _s.copyWith(blocksBeforeLongBreak: v)),
            ),
            const Divider(),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Tocar como alarme'),
              subtitle: const Text(
                'No fim do foco e da pausa, o som repete até você tocar em '
                'Desativar.',
              ),
              value: _s.alarm,
              onChanged: (v) => setState(() => _s = _s.copyWith(alarm: v)),
            ),
            if (_s.alarm)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Toque do app'),
                subtitle: Text(
                  _s.appTone
                      ? 'Um jazz calmo de uns 25 s em loop, feito só para o app.'
                      : 'Usa o som de alarme do sistema.',
                ),
                value: _s.appTone,
                onChanged: (v) => setState(() => _s = _s.copyWith(appTone: v)),
              ),
            if (_s.alarm && _s.appTone)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _togglePreview,
                  icon: Icon(
                    _previewing ? Icons.stop_rounded : Icons.play_arrow_rounded,
                  ),
                  label: Text(_previewing ? 'Parar' : 'Ouvir o toque'),
                ),
              ),
            if (widget.pipAvailable)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Janela flutuante ao sair do app'),
                subtitle: const Text(
                  'Com o pomodoro contando, o cronômetro fica numa janelinha '
                  'por cima dos outros apps.',
                ),
                value: _s.autoFloat,
                onChanged: (v) =>
                    setState(() => _s = _s.copyWith(autoFloat: v)),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          // Volta os tempos ao padrão; alarme e janela ficam como estão.
          onPressed: () => setState(
            () => _s = const PomodoroSettings().copyWith(
              alarm: _s.alarm,
              autoFloat: _s.autoFloat,
              appTone: _s.appTone,
            ),
          ),
          child: const Text('Padrão'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _s),
          child: const Text('Salvar'),
        ),
      ],
    );
  }
}

class _Stepper extends StatelessWidget {
  const _Stepper({
    required this.label,
    required this.unit,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.step = 1,
  });

  final String label;
  final String unit;
  final int value;
  final int min;
  final int max;
  final int step;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(child: Text(label)),
        IconButton(
          tooltip: 'Menos $label',
          onPressed: value > min
              ? () => onChanged((value - step).clamp(min, max))
              : null,
          icon: const Icon(Icons.remove),
        ),
        SizedBox(
          width: 64,
          child: Text('$value $unit', textAlign: TextAlign.center),
        ),
        IconButton(
          tooltip: 'Mais $label',
          onPressed: value < max
              ? () => onChanged((value + step).clamp(min, max))
              : null,
          icon: const Icon(Icons.add),
        ),
      ],
    );
  }
}
