import 'package:material_ui/material_ui.dart';

import '../../data/database.dart';
import '../../data/study_repository.dart';
import '../../ui/app_theme.dart';
import '../../ui/widgets.dart';
import 'study_format.dart';

/// Abre o editor de um bloco. Sem [slot], cria um novo no dia e hora dados.
/// Devolve o que foi apagado, se a pessoa apagar.
Future<DeletedStudy?> showStudyBlockEditor(
  BuildContext context,
  StudyRepository repo,
  StudyPlan plan, {
  StudySlot? slot,
  int? weekday,
  int? start,
}) => showModalBottomSheet<DeletedStudy>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => _BlockEditor(
    repo: repo,
    plan: plan,
    slot: slot,
    weekday: weekday,
    start: start,
  ),
);

class _BlockEditor extends StatefulWidget {
  const _BlockEditor({
    required this.repo,
    required this.plan,
    this.slot,
    this.weekday,
    this.start,
  });

  final StudyRepository repo;
  final StudyPlan plan;
  final StudySlot? slot;
  final int? weekday;
  final int? start;

  @override
  State<_BlockEditor> createState() => _BlockEditorState();
}

class _BlockEditorState extends State<_BlockEditor> {
  late final List<StudySubject> _subjects = [...widget.plan.subjects];
  late final TextEditingController _topic;
  int? _subjectId;
  late Set<int> _days;
  late int _start;
  late int _end;
  bool _saving = false;

  bool get _isNew => widget.slot == null;

  @override
  void initState() {
    super.initState();
    final b = widget.slot?.block;
    _topic = TextEditingController(text: b?.topic ?? '');
    if (b != null) {
      _subjectId = b.subjectId;
      _days = {b.weekday};
      _start = b.startMinute;
      _end = b.endMinute;
    } else {
      final day = widget.weekday ?? DateTime.monday;
      _days = {day};
      // Sem hora escolhida: logo depois do último bloco do dia.
      final last = widget.plan
          .on(day)
          .fold(0, (m, s) => s.block.endMinute > m ? s.block.endMinute : m);
      _start = widget.start ?? (last == 0 || last >= 23 * 60 ? 8 * 60 : last);
      _end = _start + 60;
    }
  }

  @override
  void dispose() {
    _topic.dispose();
    super.dispose();
  }

  List<StudySlot> get _clashes => StudyRepository.clashes(
    widget.plan,
    weekdays: _days,
    start: _start,
    end: _end,
    exceptId: widget.slot?.block.id,
  );

  /// O que impede de salvar (nulo = pode).
  String? get _problem {
    if (_end <= _start) return 'O fim precisa ser depois do começo.';
    final c = _clashes;
    if (c.isEmpty) return null;
    final s = c.first;
    return 'Já tem ${s.subject.name} na '
        '${studyWeekdaysLong[s.block.weekday - 1]}, das ${slotTimes(s)}.';
  }

  Future<void> _pickTime(bool isStart) async {
    final now = isStart ? _start : _end % (24 * 60);
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: now ~/ 60, minute: now % 60),
    );
    if (picked == null || !mounted) return;
    final m = picked.hour * 60 + picked.minute;
    setState(() {
      if (isStart) {
        // Mantém a duração.
        final length = _end > _start ? _end - _start : 60;
        _start = m;
        _end = (m + length).clamp(0, 24 * 60);
      } else {
        _end = m == 0 ? 24 * 60 : m; // meia-noite = fim do dia
      }
    });
  }

  Future<void> _newSubject() async {
    final s = await showSubjectDialog(context, widget.repo);
    if (s == null || !mounted) return;
    setState(() {
      if (!_subjects.any((x) => x.id == s.id)) _subjects.add(s);
      _subjectId = s.id;
    });
  }

  Future<void> _save() async {
    final subject = _subjectId;
    if (subject == null || _problem != null || _saving) return;
    setState(() => _saving = true);
    if (widget.slot case final s?) {
      await widget.repo.saveBlock(
        s.block.copyWith(
          subjectId: subject,
          weekday: _days.single,
          startMinute: _start,
          endMinute: _end,
          topic: _topic.text,
        ),
      );
    } else {
      await widget.repo.addBlocks(
        subjectId: subject,
        weekdays: _days,
        start: _start,
        end: _end,
        topic: _topic.text,
      );
    }
    if (mounted) Navigator.pop(context);
  }

  Future<void> _delete() async {
    final deleted = await widget.repo.deleteBlock(widget.slot!.block);
    if (mounted) Navigator.pop(context, deleted);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final problem = _problem;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        Space.lg,
        0,
        Space.lg,
        Space.lg + sheetBottomInset(context),
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _isNew ? 'Novo bloco de estudo' : 'Editar bloco',
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: Space.lg),
            Text('Matéria', style: theme.textTheme.labelLarge),
            const SizedBox(height: Space.sm),
            Wrap(
              spacing: Space.sm,
              children: [
                for (final s in _subjects)
                  ChoiceChip(
                    avatar: CircleAvatar(backgroundColor: Color(s.color)),
                    showCheckmark: false,
                    label: Text(s.name),
                    selected: s.id == _subjectId,
                    onSelected: (_) => setState(() => _subjectId = s.id),
                  ),
                ActionChip(
                  avatar: const Icon(Icons.add),
                  label: const Text('Nova matéria'),
                  onPressed: _newSubject,
                ),
              ],
            ),
            const SizedBox(height: Space.lg),
            Text(
              _isNew ? 'Dias (pode marcar vários)' : 'Dia',
              style: theme.textTheme.labelLarge,
            ),
            const SizedBox(height: Space.sm),
            Wrap(
              spacing: 6,
              children: [
                for (var d = 1; d <= 7; d++)
                  ChoiceChip(
                    showCheckmark: false,
                    label: Text(studyWeekdays[d - 1]),
                    selected: _days.contains(d),
                    onSelected: (on) => setState(() {
                      if (!_isNew) {
                        _days = {d};
                      } else if (on) {
                        _days.add(d);
                      } else if (_days.length > 1) {
                        _days.remove(d);
                      }
                    }),
                  ),
              ],
            ),
            const SizedBox(height: Space.lg),
            Wrap(
              spacing: Space.sm,
              runSpacing: Space.sm,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ActionChip(
                  avatar: const Icon(Icons.schedule),
                  label: Text('Das ${clockOf(_start)}'),
                  onPressed: () => _pickTime(true),
                ),
                ActionChip(
                  avatar: const Icon(Icons.schedule_outlined),
                  label: Text('às ${clockOf(_end)}'),
                  onPressed: () => _pickTime(false),
                ),
                if (_end > _start)
                  Text(
                    durationLabel(_end - _start),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: Space.lg),
            TextField(
              controller: _topic,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Assunto (opcional)',
                hintText: 'Ex.: Equação do 2º grau',
              ),
              onSubmitted: (_) => _save(),
            ),
            if (problem != null) ...[
              const SizedBox(height: Space.md),
              Text(
                problem,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
            const SizedBox(height: Space.lg),
            Row(
              children: [
                if (!_isNew)
                  TextButton.icon(
                    onPressed: _delete,
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Apagar'),
                    style: TextButton.styleFrom(
                      foregroundColor: theme.colorScheme.error,
                    ),
                  ),
                const Spacer(),
                FilledButton(
                  onPressed: _subjectId == null || problem != null || _saving
                      ? null
                      : _save,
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

/// Cria ou edita uma matéria: nome, cor e se é uma pausa.
Future<StudySubject?> showSubjectDialog(
  BuildContext context,
  StudyRepository repo, {
  StudySubject? subject,
}) async {
  final all = await repo.subjects();
  if (!context.mounted) return null;
  return showDialog<StudySubject>(
    context: context,
    builder: (_) => _SubjectDialog(repo: repo, subject: subject, all: all),
  );
}

class _SubjectDialog extends StatefulWidget {
  const _SubjectDialog({required this.repo, this.subject, required this.all});

  final StudyRepository repo;
  final StudySubject? subject;
  final List<StudySubject> all;

  @override
  State<_SubjectDialog> createState() => _SubjectDialogState();
}

class _SubjectDialogState extends State<_SubjectDialog> {
  late final _name = TextEditingController(text: widget.subject?.name ?? '');
  late int _color =
      widget.subject?.color ?? StudyRepository.nextColor(widget.all);
  late bool _isBreak = widget.subject?.isBreak ?? false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    final StudySubject saved;
    if (widget.subject case final s?) {
      saved = s.copyWith(name: name, color: _color, isBreak: _isBreak);
      await widget.repo.saveSubject(saved);
    } else {
      saved = await widget.repo.addSubject(
        name,
        color: _color,
        isBreak: _isBreak,
      );
    }
    if (mounted) Navigator.pop(context, saved);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(widget.subject == null ? 'Nova matéria' : 'Editar matéria'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _name,
              autofocus: true,
              maxLength: 60,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Nome',
                counterText: '',
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _save(),
            ),
            const SizedBox(height: Space.lg),
            Wrap(
              spacing: Space.sm,
              runSpacing: Space.sm,
              children: [
                for (final c in const [
                  ...StudyRepository.colors,
                  StudyRepository.breakColor,
                ])
                  Semantics(
                    button: true,
                    selected: c == _color,
                    label: 'Cor',
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () => setState(() => _color = c),
                      child: Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: Color(c),
                          shape: BoxShape.circle,
                          border: c == _color
                              ? Border.all(color: scheme.onSurface, width: 3)
                              : null,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: Space.sm),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('É uma pausa'),
              subtitle: const Text('Almoço, lanche: não conta como estudo'),
              value: _isBreak,
              onChanged: (v) => setState(() {
                _isBreak = v;
                if (v && widget.subject == null) {
                  _color = StudyRepository.breakColor;
                }
              }),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _name.text.trim().isEmpty ? null : _save,
          child: const Text('Salvar'),
        ),
      ],
    );
  }
}

/// Lista das matérias: criar, editar, apagar e trazer de uma task.
Future<void> showSubjectsSheet(BuildContext context, StudyRepository repo) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _SubjectsSheet(repo: repo),
    );

class _SubjectsSheet extends StatefulWidget {
  const _SubjectsSheet({required this.repo});

  final StudyRepository repo;

  @override
  State<_SubjectsSheet> createState() => _SubjectsSheetState();
}

class _SubjectsSheetState extends State<_SubjectsSheet> {
  late final Stream<StudyPlan> _plan = widget.repo.watchPlan(
    DateTime(2000),
    DateTime(2000),
  );

  Future<void> _delete(StudySubject s, int blocks) async {
    if (blocks > 0) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Apagar ${s.name}?'),
          content: Text(
            blocks == 1
                ? 'O bloco dela sai do quadro junto.'
                : 'Os $blocks blocos dela saem do quadro junto.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Apagar'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    await widget.repo.deleteSubject(s);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return StreamBuilder<StudyPlan>(
      stream: _plan,
      builder: (context, snap) {
        final plan = snap.data;
        return ListView(
          shrinkWrap: true,
          padding: EdgeInsets.fromLTRB(
            Space.lg,
            0,
            Space.lg,
            Space.lg + sheetBottomInset(context),
          ),
          children: [
            Text('Matérias', style: theme.textTheme.titleLarge),
            const SizedBox(height: Space.sm),
            if (plan != null && plan.subjects.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: Space.md),
                child: Text(
                  'Crie as matérias que você estuda, ou traga das subtasks '
                  'de uma task que já existe.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            for (final s in plan?.subjects ?? const <StudySubject>[])
              _tile(s, plan!.slots.where((x) => x.subject.id == s.id).toList()),
            const SizedBox(height: Space.sm),
            Wrap(
              spacing: Space.sm,
              runSpacing: Space.sm,
              children: [
                FilledButton.icon(
                  onPressed: () => showSubjectDialog(context, widget.repo),
                  icon: const Icon(Icons.add),
                  label: const Text('Nova matéria'),
                ),
                OutlinedButton.icon(
                  onPressed: () => importSubjectsFromTask(context, widget.repo),
                  icon: const Icon(Icons.checklist),
                  label: const Text('Trazer de uma task'),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _tile(StudySubject s, List<StudySlot> slots) {
    final minutes = slots.fold(0, (m, x) => m + x.minutes);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        radius: 14,
        backgroundColor: colorFill(Color(s.color)),
        child: s.isBreak
            ? Icon(
                Icons.coffee_outlined,
                size: 16,
                color: Theme.of(context).colorScheme.onPrimary,
              )
            : null,
      ),
      title: Text(s.name),
      subtitle: Text(
        slots.isEmpty
            ? 'Fora do quadro'
            : '${durationLabel(minutes)} por semana'
                  '${s.isBreak ? ' · pausa' : ''}',
      ),
      onTap: () => showSubjectDialog(context, widget.repo, subject: s),
      trailing: IconButton(
        tooltip: 'Apagar ${s.name}',
        icon: const Icon(Icons.delete_outline),
        onPressed: () => _delete(s, slots.length),
      ),
    );
  }
}

/// Escolhe uma task com subtasks e cria uma matéria para cada subtask.
Future<void> importSubjectsFromTask(
  BuildContext context,
  StudyRepository repo,
) async {
  final options = await repo.tasksWithSubtasks();
  if (!context.mounted) return;
  final picked = await showDialog<Task>(
    context: context,
    builder: (context) => SimpleDialog(
      title: const Text('Trazer matérias de uma task'),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: Text(
            options.isEmpty
                ? 'Nenhuma task pendente tem subtasks.'
                : 'Cada subtask vira uma matéria. A task continua como está.',
          ),
        ),
        for (final (task, children) in options)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, task),
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(task.title),
              subtitle: Text(
                children.map((t) => t.title).join(', '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
      ],
    ),
  );
  if (picked == null) return;
  final n = await repo.importSubjects(picked);
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    timedSnackBar(
      content: Text(switch (n) {
        0 => 'Essas matérias já estavam aqui',
        1 => '1 matéria criada',
        _ => '$n matérias criadas',
      }),
    ),
  );
}
