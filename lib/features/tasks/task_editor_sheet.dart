import 'package:drift/drift.dart' show Value;
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/database.dart';
import '../../data/pomodoro_repository.dart' show PomodoroSettings;
import '../../data/tag_repository.dart';
import '../../data/task_repository.dart';
import '../../ui/widgets.dart';
import '../agenda/recurrence_picker.dart';
import '../pomodoro/pomodoro_page.dart' show showPomodoroTimesDialog;
import '../pomodoro/pomodoro_scope.dart';
import '../tags/tag_widgets.dart';
import 'title_clash_dialog.dart';

/// O que aconteceu no editor.
enum EditorResult { saved, deleted }

/// Abre o editor de task (nova se [task] for nulo).
///
/// Se, ao salvar, o nome bater com uma task que já existe e o usuário
/// escolher abri-la, o editor troca para ela. Aí o resultado volta como
/// `saved` (nada de "desfazer" da task de antes) e, se a outra for apagada,
/// o aviso com "Desfazer" sai daqui mesmo.
Future<EditorResult?> showTaskEditor(
  BuildContext context,
  TaskRepository repo, {
  Task? task,
  DateTime? initialDue,
}) async {
  var current = task;
  var due = initialDue;
  var switched = false;
  while (true) {
    final result = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) =>
          TaskEditorSheet(repo: repo, task: current, initialDue: due),
    );
    if (result is TitleOpen && context.mounted) {
      final fresh = await repo.getById(result.task.id);
      if (fresh == null || !context.mounted) return null;
      current = fresh;
      due = null;
      switched = true;
      continue;
    }
    if (!switched || result is! EditorResult) return result as EditorResult?;
    if (result == EditorResult.deleted && context.mounted) {
      final deleted = current!;
      final messenger = ScaffoldMessenger.of(context);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        timedSnackBar(
          content: const Text('Task apagada'),
          action: SnackBarAction(
            label: 'Desfazer',
            onPressed: () => repo.restore(deleted),
          ),
        ),
      );
    }
    return EditorResult.saved;
  }
}

class TaskEditorSheet extends StatefulWidget {
  const TaskEditorSheet({
    super.key,
    required this.repo,
    this.task,
    this.initialDue,
  });

  final TaskRepository repo;
  final Task? task;
  final DateTime? initialDue;

  @override
  State<TaskEditorSheet> createState() => _TaskEditorSheetState();
}

class _TaskEditorSheetState extends State<TaskEditorSheet> with ItemTagsMixin {
  late final TextEditingController _title;
  late final TextEditingController _notes;
  late TaskPriority _priority;
  DateTime? _date;
  TimeOfDay? _time;

  /// Duração em minutos, quando a task tem hora de fim (opcional).
  int? _duration;
  late int _pomodoros;

  /// Tempos do pomodoro próprios ("50/10/20"). `null` = padrão do Foco.
  String? _pomodoroTimes;

  /// Regra da rotina, sempre sem a pausa (a pausa fica em [_paused]).
  Recurrence? _recurrence;

  /// Rotina desativada por enquanto.
  bool _paused = false;

  /// Lembrete próprio (minutos antes). `null` = padrão dos ajustes.
  int? _reminder;

  /// Campo "Adicionar subtask…".
  final _subtaskField = TextEditingController();

  /// Task nova: subtasks ficam aqui até salvar.
  final _newSubtasks = <String>[];

  /// Task existente: subtasks salvas direto no banco.
  Stream<List<TaskItem>>? _subtasks;

  /// Última subtask apagada aqui (para o "Desfazer" dentro do editor).
  Task? _deletedSubtask;

  /// Nome da task "mãe", se esta for uma subtask.
  Future<String?>? _parentTitle;

  bool get _isNew => widget.task == null;

  @override
  TagTarget get tagTarget => TagTarget.task;

  @override
  int? get tagItemId => widget.task?.id;

  @override
  void initState() {
    super.initState();
    final t = widget.task;
    _title = TextEditingController(text: t?.title ?? '');
    _notes = TextEditingController(text: t?.notes ?? '');
    _priority = t?.priority ?? TaskPriority.normal;
    _date = t?.dueAt ?? widget.initialDue;
    if (t != null && t.dueAt != null && t.dueHasTime) {
      _time = TimeOfDay.fromDateTime(t.dueAt!);
      _duration = t.durationMinutes;
    }
    _pomodoros = t?.estimatedPomodoros ?? 0;
    _pomodoroTimes = t?.pomodoroTimes;
    _recurrence = t?.recurrence?.copyWith(paused: false);
    _paused = t?.recurrence?.paused ?? false;
    _reminder = t?.reminderMinutes;
    if (t != null) {
      _subtasks = widget.repo.watchSubtasks(t.id);
      final parentId = t.parentId;
      if (parentId != null) {
        _parentTitle = widget.repo.getById(parentId).then((p) => p?.title);
      }
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _notes.dispose();
    _subtaskField.dispose();
    super.dispose();
  }

  DateTime? get _dueAt {
    final d = _date;
    if (d == null) return null;
    final t = _time;
    return DateTime(d.year, d.month, d.day, t?.hour ?? 0, t?.minute ?? 0);
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _date ?? now,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 5),
    );
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _time ?? TimeOfDay.now(),
    );
    if (picked != null) {
      setState(() {
        _time = picked;
        _date ??= DateTime.now();
      });
    }
  }

  /// Hora de fim, contada a partir do começo e da duração (assim mudar o
  /// começo leva o fim junto).
  TimeOfDay? get _end {
    final t = _time;
    final d = _duration;
    if (t == null || d == null) return null;
    final m = (t.hour * 60 + t.minute + d) % (24 * 60);
    return TimeOfDay(hour: m ~/ 60, minute: m % 60);
  }

  Future<void> _pickEnd() async {
    final start = _time!;
    final picked = await showTimePicker(
      context: context,
      helpText: 'Hora de fim',
      initialTime:
          _end ?? TimeOfDay(hour: (start.hour + 1) % 24, minute: start.minute),
    );
    if (picked == null || !mounted) return;
    final d = (picked.hour - start.hour) * 60 + picked.minute - start.minute;
    setState(
      // Fim antes do começo = passa da meia-noite; igual = sem fim.
      () => _duration = d == 0
          ? null
          : d < 0
          ? d + 24 * 60
          : d,
    );
  }

  Future<void> _save() async {
    final title = _title.text.trim();
    if (title.isEmpty) return;
    final t = widget.task;
    // Nome igual ou parecido com outra task: pergunta antes (ao criar, ou
    // ao renomear para outro nome).
    if (t == null || normalizeTaskTitle(t.title) != normalizeTaskTitle(title)) {
      final check = await checkTaskTitle(
        context,
        widget.repo,
        title,
        exceptId: t?.id,
      );
      if (!mounted) return;
      switch (check) {
        case TitleOk():
          break;
        case TitleBack():
          return;
        case TitleOpen():
          Navigator.pop(context, check);
          return;
      }
    }
    final recurrence = _recurrence?.copyWith(paused: _paused);
    final int id;
    if (t == null) {
      id = await widget.repo.add(
        title: title,
        notes: _notes.text,
        priority: _priority,
        dueAt: _dueAt,
        dueHasTime: _time != null,
        durationMinutes: _duration,
        reminderMinutes: _reminder,
        estimatedPomodoros: _pomodoros,
        pomodoroTimes: _pomodoroTimes,
        recurrence: recurrence,
      );
    } else {
      id = t.id;
      await widget.repo.save(
        t.copyWith(
          title: title,
          notes: Value(_notes.text),
          priority: _priority,
          dueAt: Value(_dueAt),
          dueHasTime: _time != null,
          durationMinutes: Value(_duration),
          reminderMinutes: Value(_reminder),
          estimatedPomodoros: _pomodoros,
          pomodoroTimes: Value(_pomodoroTimes),
          recurrence: Value(recurrence),
        ),
      );
      // Rotina que voltou a ficar ativa com data passada pula para a
      // próxima data a partir de hoje.
      if (recurrence != null && !_paused) {
        await widget.repo.rollOverdueRoutines();
      }
    }
    if (t == null) {
      // O que ficou digitado no campo também entra.
      final typed = _subtaskField.text.trim();
      for (final sub in [..._newSubtasks, if (typed.isNotEmpty) typed]) {
        await widget.repo.add(title: sub, parentId: id);
      }
    }
    await saveTags(id);
    if (mounted) Navigator.pop(context, EditorResult.saved);
  }

  Future<void> _addSubtask() async {
    final title = _subtaskField.text.trim();
    if (title.isEmpty) return;
    _subtaskField.clear();
    final t = widget.task;
    if (t == null) {
      setState(() => _newSubtasks.add(title));
    } else {
      await widget.repo.add(title: title, parentId: t.id);
    }
  }

  Future<void> _openSubtask(Task sub) async {
    final result = await showTaskEditor(context, widget.repo, task: sub);
    if (result == EditorResult.deleted && mounted) {
      setState(() => _deletedSubtask = sub);
    }
  }

  Future<void> _deleteSubtask(Task sub) async {
    await widget.repo.delete(sub.id);
    if (mounted) setState(() => _deletedSubtask = sub);
  }

  Future<void> _undoDeleteSubtask() async {
    final sub = _deletedSubtask;
    if (sub == null) return;
    setState(() => _deletedSubtask = null);
    await widget.repo.restore(sub);
  }

  Widget _subtasksSection(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;

    Widget field() => TextField(
      controller: _subtaskField,
      textCapitalization: TextCapitalization.sentences,
      textInputAction: TextInputAction.done,
      decoration: const InputDecoration(
        hintText: 'Adicionar subtask…',
        prefixIcon: Icon(Icons.subdirectory_arrow_right),
        isDense: true,
      ),
      onSubmitted: (_) => _addSubtask(),
    );

    Widget header(int done, int total) => Row(
      children: [
        Text('Subtasks', style: theme.textTheme.labelLarge),
        const SizedBox(width: 8),
        if (total > 0) ...[
          Expanded(
            child: LinearProgressIndicator(
              value: done / total,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          const SizedBox(width: 8),
          Text('$done/$total', style: TextStyle(color: muted)),
        ],
      ],
    );

    if (_subtasks == null) {
      // Task nova: lista simples, salva junto com a task.
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header(0, 0),
          ReorderableListView(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            proxyDecorator: reorderProxy,
            onReorderItem: (from, to) => setState(
              () => _newSubtasks.insert(to, _newSubtasks.removeAt(from)),
            ),
            children: [
              for (final (i, sub) in _newSubtasks.indexed)
                ListTile(
                  key: ValueKey((i, sub)),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.check_box_outline_blank),
                  title: Text(sub),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Tirar subtask',
                        icon: const Icon(Icons.close),
                        onPressed: () =>
                            setState(() => _newSubtasks.removeAt(i)),
                      ),
                      ReorderHandle(index: i),
                    ],
                  ),
                ),
            ],
          ),
          field(),
        ],
      );
    }

    return StreamBuilder<List<TaskItem>>(
      stream: _subtasks,
      builder: (context, snap) {
        final subs = snap.data ?? const <TaskItem>[];
        final done = subs.where((s) => s.task.completedAt != null).length;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header(done, subs.length),
            ReorderableListView(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              proxyDecorator: reorderProxy,
              onReorderItem: (from, to) {
                final ids = [for (final s in subs) s.task.id];
                ids.insert(to, ids.removeAt(from));
                widget.repo.reorder(ids);
              },
              children: [
                for (final (i, sub) in subs.indexed)
                  ListTile(
                    key: ValueKey(sub.task.id),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Checkbox(
                      value: sub.task.completedAt != null,
                      onChanged: (v) =>
                          widget.repo.setDone(sub.task.id, v ?? false),
                    ),
                    title: Text(
                      sub.task.title,
                      style: sub.task.completedAt != null
                          ? TextStyle(
                              decoration: TextDecoration.lineThrough,
                              color: muted,
                            )
                          : null,
                    ),
                    subtitle: _subtaskDetails(sub),
                    onTap: () => _openSubtask(sub.task),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Apagar subtask',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => _deleteSubtask(sub.task),
                        ),
                        ReorderHandle(index: i),
                      ],
                    ),
                  ),
              ],
            ),
            if (_deletedSubtask != null)
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '"${_deletedSubtask!.title}" apagada',
                      style: TextStyle(color: muted),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  TextButton(
                    onPressed: _undoDeleteSubtask,
                    child: const Text('Desfazer'),
                  ),
                ],
              ),
            field(),
          ],
        );
      },
    );
  }

  /// Linha curta com o que a subtask tem de próprio (data, subtasks dela).
  Widget? _subtaskDetails(TaskItem sub) {
    final parts = [
      if (sub.task.dueAt != null)
        DateFormat("d 'de' MMM", 'pt_BR').format(sub.task.dueAt!),
      if (sub.task.recurrence != null) '🔁',
      if (sub.hasSubtasks) '${sub.subtasksDone}/${sub.subtasksTotal} subtasks',
    ];
    return parts.isEmpty ? null : Text(parts.join(' · '));
  }

  /// Lembrete da task, igual ao dos cartões do quadro.
  Widget _reminderField(BuildContext context) {
    final hasTime = _time != null;
    final String? hint;
    if (_date == null) {
      hint = 'Escolha uma data para a task avisar.';
    } else if (!hasTime && _reminder != noTaskReminder) {
      hint =
          'Sem horário: avisa na hora de "itens do dia todo" '
          '(Ajustes > Avisos). Para avisar numa hora certa, escolha o horário.';
    } else {
      hint = null;
    }
    return DropdownButtonFormField<int?>(
      key: ValueKey('lembrete-$hasTime'),
      initialValue: _reminder,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: 'Lembrete',
        prefixIcon: Icon(
          _reminder == noTaskReminder
              ? Icons.notifications_off_outlined
              : Icons.notifications_outlined,
        ),
        helperText: hint,
        helperMaxLines: 3,
        border: const OutlineInputBorder(),
      ),
      items: [
        for (final m in taskReminderOptions)
          // Sem horário, "5 min antes" e "No dia" seriam a mesma coisa.
          if (hasTime || m == null || m <= 0 || m >= 1440 || m == _reminder)
            DropdownMenuItem(
              value: m,
              child: Text(taskReminderLabel(m, hasTime: hasTime)),
            ),
      ],
      onChanged: (v) => setState(() {
        _reminder = v;
        // Lembrete precisa de data: sem data, vale hoje.
        if (v != null && v != noTaskReminder) _date ??= DateTime.now();
      }),
    );
  }

  Future<void> _delete() async {
    await widget.repo.delete(widget.task!.id);
    if (mounted) Navigator.pop(context, EditorResult.deleted);
  }

  /// Tempos do pomodoro desta task (ou o padrão do Foco).
  Widget _pomodoroTimesTile(BuildContext context) {
    final defaults =
        PomodoroScope.read(context)?.settings ?? const PomodoroSettings();
    final own = defaults.withTaskTimes(_pomodoroTimes);
    final t = own ?? defaults;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.av_timer),
      title: const Text('Tempos do pomodoro'),
      subtitle: Text(
        '${own == null ? 'Padrão' : 'Desta task'}: foco ${t.focusMinutes} · '
        'pausa ${t.shortBreakMinutes} · longa ${t.longBreakMinutes} min',
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () async {
        final choice = await showPomodoroTimesDialog(
          context,
          initial: t,
          title: 'Tempos desta task',
          note:
              'Valem sempre que focar nesta task. "Usar o padrão" volta '
              'aos tempos do Foco.',
          offerDefault: true,
        );
        if (choice == null || !mounted) return;
        final times = choice.times;
        setState(
          () => _pomodoroTimes = times == null || times.sameTimes(defaults)
              ? null
              : times.taskTimesText,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final dateText = _date == null
        ? 'Sem data'
        : DateFormat("EEE, d 'de' MMM", 'pt_BR').format(_date!);
    final timeText = _time == null ? 'Sem horário' : _time!.format(context);

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + sheetBottomInset(context)),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _isNew
                  ? 'Nova task'
                  : widget.task!.parentId != null
                  ? 'Editar subtask'
                  : 'Editar task',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (_parentTitle != null)
              FutureBuilder<String?>(
                future: _parentTitle,
                builder: (context, snap) => snap.data == null
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.subdirectory_arrow_right,
                              size: 16,
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                'Dentro de "${snap.data}"',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
              ),
            const SizedBox(height: 16),
            TextField(
              controller: _title,
              autofocus: _isNew,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'O que precisa ser feito?',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _save(),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _notes,
              minLines: 2,
              maxLines: 5,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Notas (opcional)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                InputChip(
                  avatar: const Icon(Icons.event),
                  label: Text(dateText),
                  onPressed: _pickDate,
                  onDeleted: _date == null
                      ? null
                      : () => setState(() {
                          _date = null;
                          _time = null;
                          _duration = null;
                          _recurrence = null;
                          _reminder = null;
                        }),
                ),
                InputChip(
                  avatar: const Icon(Icons.schedule),
                  label: Text(timeText),
                  onPressed: _pickTime,
                  onDeleted: _time == null
                      ? null
                      : () => setState(() {
                          _time = null;
                          _duration = null;
                        }),
                ),
                if (_time != null)
                  InputChip(
                    avatar: const Icon(Icons.schedule_outlined),
                    label: Text(
                      _end == null
                          ? 'Hora de fim'
                          : 'até ${_end!.format(context)}',
                    ),
                    onPressed: _pickEnd,
                    onDeleted: _duration == null
                        ? null
                        : () => setState(() => _duration = null),
                  ),
                // Rotina: ao concluir, a task volta na próxima data.
                RecurrenceChip(
                  value: _recurrence,
                  anchor: _date ?? DateTime.now(),
                  onChanged: (r) => setState(() {
                    _recurrence = r;
                    if (r != null) _date ??= DateTime.now();
                    if (r == null) _paused = false;
                  }),
                ),
              ],
            ),
            if (_recurrence != null)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: Icon(
                  _paused ? Icons.pause_circle_outline : Icons.repeat,
                ),
                title: const Text('Rotina ativa'),
                subtitle: Text(
                  _paused
                      ? 'Pausada: não aparece em Hoje, Próximas, na agenda '
                            'nem nos avisos. Fica guardada em Todas.'
                      : 'Desligue para pausar a rotina sem apagar a task.',
                ),
                value: !_paused,
                onChanged: (on) => setState(() => _paused = !on),
              ),
            const SizedBox(height: 12),
            _reminderField(context),
            const SizedBox(height: 12),
            TagSelector(selected: tagIds, onChanged: setTagIds, single: true),
            const SizedBox(height: 16),
            Text('Prioridade', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 8),
            SegmentedButton<TaskPriority>(
              segments: const [
                ButtonSegment(value: TaskPriority.baixa, label: Text('Baixa')),
                ButtonSegment(
                  value: TaskPriority.normal,
                  label: Text('Normal'),
                ),
                ButtonSegment(value: TaskPriority.alta, label: Text('Alta')),
              ],
              selected: {_priority},
              onSelectionChanged: (s) => setState(() => _priority = s.first),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                const Icon(Icons.timer_outlined),
                const SizedBox(width: 8),
                const Expanded(child: Text('Pomodoros estimados')),
                IconButton(
                  tooltip: 'Menos',
                  onPressed: _pomodoros > 0
                      ? () => setState(() => _pomodoros--)
                      : null,
                  icon: const Icon(Icons.remove),
                ),
                Text(
                  '$_pomodoros',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                IconButton(
                  tooltip: 'Mais',
                  onPressed: _pomodoros < 20
                      ? () => setState(() => _pomodoros++)
                      : null,
                  icon: const Icon(Icons.add),
                ),
              ],
            ),
            _pomodoroTimesTile(context),
            const SizedBox(height: 16),
            _subtasksSection(context),
            const SizedBox(height: 16),
            Row(
              children: [
                if (!_isNew)
                  TextButton.icon(
                    onPressed: _delete,
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Apagar'),
                    style: TextButton.styleFrom(
                      foregroundColor: Theme.of(context).colorScheme.error,
                    ),
                  ),
                const Spacer(),
                FilledButton(
                  onPressed: _title.text.trim().isEmpty ? null : _save,
                  child: const Text('Salvar'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
