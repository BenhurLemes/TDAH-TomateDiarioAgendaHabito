import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/agenda_repository.dart' show dayOf;
import '../../data/study_repository.dart';
import '../../ui/app_theme.dart';
import '../../ui/motion.dart';
import '../../ui/week_grid.dart';
import '../../ui/widgets.dart';
import 'study_format.dart';
import 'study_motion.dart';
import 'study_sheets.dart';

/// Segunda-feira da semana de [d]: o quadro de estudos vai de seg a dom.
DateTime studyWeekStart(DateTime d) =>
    DateTime(d.year, d.month, d.day - (d.weekday - 1));

/// Agenda de estudos dentro da aba Agenda: o quadro de horários da semana e
/// a lista do dia, para marcar o que já foi estudado.
class StudyView extends StatefulWidget {
  const StudyView({
    super.key,
    required this.repo,
    required this.selected,
    required this.onSelect,
    required this.now,
  });

  final StudyRepository repo;
  final DateTime selected;
  final ValueChanged<DateTime> onSelect;
  final DateTime Function() now;

  @override
  State<StudyView> createState() => _StudyViewState();
}

class _StudyViewState extends State<StudyView> {
  /// No celular: quadro da semana em vez da lista do dia.
  bool _board = false;

  DateTime? _from;
  Stream<StudyPlan>? _stream;

  DateTime get _week => studyWeekStart(widget.selected);

  Stream<StudyPlan> _streamFor(DateTime from) {
    if (_from != from || _stream == null) {
      _from = from;
      _stream = widget.repo.watchPlan(
        from,
        DateTime(from.year, from.month, from.day + 7),
      );
    }
    return _stream!;
  }

  DateTime _dayAt(int i) => DateTime(_week.year, _week.month, _week.day + i);

  void _undo(DeletedStudy? deleted) {
    if (deleted == null || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      timedSnackBar(
        content: const Text('Bloco apagado'),
        action: SnackBarAction(
          label: 'Desfazer',
          onPressed: () => widget.repo.restore(deleted),
        ),
      ),
    );
  }

  Future<void> _edit(StudyPlan plan, StudySlot slot) async =>
      _undo(await showStudyBlockEditor(context, widget.repo, plan, slot: slot));

  Future<void> _add(StudyPlan plan, int weekday, int start) =>
      showStudyBlockEditor(
        context,
        widget.repo,
        plan,
        weekday: weekday,
        start: start,
      );

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<StudyPlan>(
      stream: _streamFor(_week),
      builder: (context, snap) {
        final plan = snap.data;
        if (plan == null) return const SizedBox.expand();
        if (plan.slots.isEmpty) return _empty(plan);
        return LayoutBuilder(
          builder: (context, box) {
            final wide = box.maxWidth >= 840;
            if (wide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(
                        Space.sm,
                        0,
                        Space.sm,
                        Space.md,
                      ),
                      child: _grid(plan),
                    ),
                  ),
                  SizedBox(
                    width: 340,
                    child: Column(
                      children: [
                        _summary(plan, toggle: false),
                        Expanded(child: _dayList(plan)),
                      ],
                    ),
                  ),
                ],
              );
            }
            return Column(
              children: [
                _summary(plan, toggle: true),
                Expanded(
                  child: SlideSwitcher(
                    id: _board,
                    forward: _board,
                    child: _board
                        ? Padding(
                            padding: const EdgeInsets.only(
                              left: Space.xs,
                              right: Space.sm,
                            ),
                            child: _grid(plan, bottomPadding: 88),
                          )
                        : Column(
                            children: [
                              _dayStrip(plan),
                              Expanded(child: _dayList(plan)),
                            ],
                          ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _empty(StudyPlan plan) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(Space.xl, Space.lg, Space.xl, 96),
        child: Column(
          children: [
            const StudyMotion(),
            const SizedBox(height: Space.xl),
            Text(
              'Monte o seu cronograma',
              style: theme.textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: Space.sm),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Text(
                'Escolha a matéria, os dias e o horário. Ele se repete toda '
                'semana e você marca o que já estudou.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(height: Space.xl),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: Space.sm,
              runSpacing: Space.sm,
              children: [
                OutlinedButton.icon(
                  onPressed: () => showSubjectsSheet(context, widget.repo),
                  icon: const Icon(Icons.palette_outlined),
                  label: Text(
                    plan.subjects.isEmpty
                        ? 'Matérias'
                        : 'Matérias (${plan.subjects.length})',
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () => importSubjectsFromTask(context, widget.repo),
                  icon: const Icon(Icons.checklist),
                  label: const Text('Trazer de uma task'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Anel do dia escolhido, resumo da semana e os botões do quadro.
  Widget _summary(StudyPlan plan, {required bool toggle}) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final day = plan.progressOn(widget.selected);
    final week = plan.progressOfWeek(_week);
    final today = widget.selected == dayOf(widget.now());
    final name = today
        ? 'Hoje'
        : toBeginningOfSentenceCase(
            studyWeekdaysLong[widget.selected.weekday - 1],
          );
    return Card(
      margin: const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.md),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          Space.md,
          Space.md,
          Space.xs,
          Space.md,
        ),
        child: Row(
          children: [
            ProgressRing(
              value: day.fraction,
              child: Text(
                '${day.done}/${day.total}',
                style: theme.textTheme.labelLarge,
              ),
            ),
            const SizedBox(width: Space.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    day.total == 0
                        ? '$name: sem estudo'
                        : day.complete
                        ? '$name: tudo estudado! 🎉'
                        : '$name: ${durationLabel(day.doneMinutes)} de '
                              '${durationLabel(day.totalMinutes)}',
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Semana: ${durationLabel(week.doneMinutes)} de '
                    '${durationLabel(week.totalMinutes)}',
                    style: muted,
                  ),
                ],
              ),
            ),
            if (toggle)
              IconButton(
                tooltip: _board ? 'Ver o dia' : 'Ver o quadro da semana',
                onPressed: () => setState(() => _board = !_board),
                icon: Icon(
                  _board ? Icons.view_agenda_outlined : Icons.grid_view,
                ),
              ),
            IconButton(
              tooltip: 'Matérias',
              onPressed: () => showSubjectsSheet(context, widget.repo),
              icon: const Icon(Icons.palette_outlined),
            ),
          ],
        ),
      ),
    );
  }

  /// Dias do quadro: seg a sex, e o fim de semana só se tiver bloco (ou se
  /// for o dia escolhido).
  List<int> _visibleDays(StudyPlan plan) => [
    for (var d = 1; d <= 7; d++)
      if (d <= 5 || plan.on(d).isNotEmpty || widget.selected.weekday == d) d,
  ];

  Widget _grid(StudyPlan plan, {double bottomPadding = 0}) {
    final days = _visibleDays(plan);
    final today = dayOf(widget.now());
    return WeekGrid(
      bottomPadding: bottomPadding,
      minHourHeight: 44,
      startHour: _firstHour(plan),
      endHour: _firstHour(plan) + 6,
      now: () => widget.now().hour * 60 + widget.now().minute,
      onDayTap: (i) => widget.onSelect(_dayAt(days[i] - 1)),
      onEmptyTap: (i, minute) => _add(plan, days[i], minute),
      days: [
        for (final d in days)
          GridDay(
            label: studyWeekdays[d - 1],
            number: '${_dayAt(d - 1).day}',
            today: _dayAt(d - 1) == today,
            selected: _dayAt(d - 1) == widget.selected,
            semanticLabel: '${studyWeekdaysLong[d - 1]}, ${_dayAt(d - 1).day}',
          ),
      ],
      entries: [
        for (final s in plan.slots)
          if (days.contains(s.block.weekday))
            GridEntry(
              id: s.block.syncId,
              day: days.indexOf(s.block.weekday),
              start: s.block.startMinute,
              end: s.block.endMinute,
              color: Color(s.subject.color),
              title: s.subject.name,
              subtitle: s.block.topic,
              solid: !s.isBreak,
              faded: s.isBreak,
              done: plan.isDone(s, _dayAt(s.block.weekday - 1)),
              semanticLabel: [
                s.subject.name,
                if (s.block.topic.isNotEmpty) s.block.topic,
                slotTimes(s),
              ].join(' · '),
              onTap: () => _edit(plan, s),
            ),
      ],
    );
  }

  static int _firstHour(StudyPlan plan) => plan.slots.fold(
    18,
    (h, s) => s.block.startMinute ~/ 60 < h ? s.block.startMinute ~/ 60 : h,
  );

  /// Os 7 dias da semana com um anel pequeno de progresso (celular).
  Widget _dayStrip(StudyPlan plan) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final today = dayOf(widget.now());
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.md, 0, Space.md, Space.md),
      child: Row(
        children: [
          for (var i = 0; i < 7; i++)
            Expanded(
              child: Builder(
                builder: (context) {
                  final d = _dayAt(i);
                  final on = d == widget.selected;
                  final p = plan.progressOn(d);
                  return Semantics(
                    button: true,
                    selected: on,
                    label:
                        '${studyWeekdaysLong[i]}, ${p.done} de ${p.total} '
                        'blocos estudados',
                    excludeSemantics: true,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(Radii.md),
                      onTap: () => widget.onSelect(d),
                      child: AnimatedContainer(
                        duration: Motion.of(context, Motion.quick),
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        decoration: BoxDecoration(
                          color: on
                              ? scheme.primaryContainer
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(Radii.md),
                        ),
                        child: Column(
                          children: [
                            Text(
                              studyWeekdays[i],
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: d == today
                                    ? scheme.primary
                                    : on
                                    ? scheme.onPrimaryContainer
                                    : scheme.onSurfaceVariant,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: Space.xs),
                            ProgressRing(
                              value: p.fraction,
                              size: 30,
                              stroke: 3,
                              child: Text(
                                '${d.day}',
                                style: theme.textTheme.labelMedium,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _dayList(StudyPlan plan) {
    final day = widget.selected;
    final slots = plan.on(day.weekday);
    return SlideSwitcher(
      id: day,
      child: slots.isEmpty
          ? const EmptyState(
              icon: Icons.self_improvement,
              title: 'Nenhum estudo neste dia.',
              message: 'Toque em "Bloco" para colocar uma matéria aqui.',
            )
          : MinuteBuilder(
              builder: (context) {
                final now = widget.now();
                final minute = now.hour * 60 + now.minute;
                final isToday = day == dayOf(now);
                return ListView(
                  padding: const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, 88),
                  children: [
                    for (final (i, s) in slots.indexed)
                      Entrance(
                        key: ValueKey(s.block.syncId),
                        index: i,
                        child: _SlotTile(
                          slot: s,
                          done: plan.isDone(s, day),
                          // Quanto do bloco de agora já passou.
                          elapsed:
                              isToday &&
                                  minute >= s.block.startMinute &&
                                  minute < s.block.endMinute
                              ? (minute - s.block.startMinute) / s.minutes
                              : null,
                          onTap: () => _edit(plan, s),
                          onToggle: (v) => widget.repo.setDone(s.block, day, v),
                        ),
                      ),
                  ],
                );
              },
            ),
    );
  }
}

/// Um bloco na lista do dia: hora, matéria, assunto e o "estudei".
class _SlotTile extends StatelessWidget {
  const _SlotTile({
    required this.slot,
    required this.done,
    required this.elapsed,
    required this.onTap,
    required this.onToggle,
  });

  final StudySlot slot;
  final bool done;
  final double? elapsed;
  final VoidCallback onTap;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = Color(slot.subject.color);
    final quiet = done || slot.isBreak;
    final fg = quiet ? scheme.onSurfaceVariant : scheme.onPrimary;
    final topic = slot.block.topic;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.sm),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 50,
              child: Padding(
                padding: const EdgeInsets.only(top: Space.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      clockOf(slot.block.startMinute),
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: elapsed != null ? scheme.primary : null,
                      ),
                    ),
                    Text(
                      clockOf(slot.block.endMinute),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: AnimatedContainer(
                duration: Motion.of(context, Motion.quick),
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: quiet
                      ? Color.alphaBlend(
                          color.withValues(alpha: 0.12),
                          scheme.surfaceContainer,
                        )
                      : colorFill(color),
                  borderRadius: Radii.card,
                  border: Border.all(
                    color: elapsed != null
                        ? scheme.onSurface
                        : color.withValues(alpha: quiet ? 0.3 : 0.8),
                    width: elapsed != null ? 1.5 : 1,
                  ),
                ),
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    onTap: onTap,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                            Space.md,
                            Space.sm,
                            Space.xs,
                            Space.sm,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      slot.subject.name,
                                      style: theme.textTheme.titleSmall
                                          ?.copyWith(
                                            color: fg,
                                            decoration: done
                                                ? TextDecoration.lineThrough
                                                : null,
                                          ),
                                    ),
                                    Text(
                                      [
                                        if (elapsed != null) 'Agora',
                                        if (topic.isNotEmpty) topic,
                                        durationLabel(slot.minutes),
                                      ].join(' · '),
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(color: fg),
                                    ),
                                  ],
                                ),
                              ),
                              if (slot.isBreak)
                                Padding(
                                  padding: const EdgeInsets.all(Space.md),
                                  child: Icon(
                                    Icons.coffee_outlined,
                                    size: 20,
                                    color: fg,
                                  ),
                                )
                              else
                                IconButton(
                                  tooltip: done
                                      ? 'Desmarcar ${slot.subject.name}'
                                      : 'Estudei ${slot.subject.name}',
                                  onPressed: () => onToggle(!done),
                                  icon: AnimatedSwitcher(
                                    duration: Motion.of(
                                      context,
                                      Motion.switchTime,
                                    ),
                                    switchInCurve: Curves.easeOutBack,
                                    transitionBuilder: (child, a) =>
                                        ScaleTransition(scale: a, child: child),
                                    child: Icon(
                                      done
                                          ? Icons.check_circle
                                          : Icons.circle_outlined,
                                      key: ValueKey(done),
                                      size: 28,
                                      color: done ? scheme.success : fg,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (elapsed case final e?)
                          LinearProgressIndicator(
                            value: e,
                            minHeight: 3,
                            color: scheme.onPrimary,
                            backgroundColor: Colors.transparent,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
