import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/agenda_repository.dart';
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
    required this.agenda,
    required this.activities,
    required this.selected,
    required this.onSelect,
    required this.now,
  });

  final AgendaRepository agenda;
  StudyRepository get repo => agenda.study;

  /// Compromissos, tasks e entregas da semana, para avisar colisões.
  final List<AgendaItem> activities;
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

  /// Atividades no mesmo horário do bloco. Pausas, dias que já passaram e
  /// o que já foi estudado não precisam de aviso.
  List<AgendaItem> _clashes(StudyPlan plan, StudySlot s, DateTime day) =>
      s.isBreak || day.isBefore(dayOf(widget.now())) || plan.isDone(s, day)
      ? const []
      : activitiesAt(
          widget.activities,
          day,
          s.block.startMinute,
          s.block.endMinute,
        );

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

  Future<void> _edit(StudyPlan plan, StudySlot slot, DateTime day) async =>
      _undo(
        await showStudyBlockEditor(
          context,
          widget.agenda,
          plan,
          slot: slot,
          day: day,
        ),
      );

  Future<void> _add(StudyPlan plan, int weekday, int start) =>
      showStudyBlockEditor(
        context,
        widget.agenda,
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
            // Na tela larga cabe a semana toda: só o quadro.
            final wide = box.maxWidth >= 840;
            final board = wide || _board;
            return Column(
              children: [
                _summary(plan, toggle: !wide),
                Expanded(
                  child: SlideSwitcher(
                    id: board,
                    forward: board,
                    child: board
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.lg + 4, 0, Space.sm, Space.md),
      child: Row(
        children: [
          ProgressRing(value: day.fraction, size: 32, stroke: 4),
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
              icon: Icon(_board ? Icons.view_agenda_outlined : Icons.grid_view),
            ),
          IconButton(
            tooltip: 'Matérias',
            onPressed: () => showSubjectsSheet(context, widget.repo),
            icon: const Icon(Icons.palette_outlined),
          ),
        ],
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
    List<AgendaItem> clashes(StudySlot s) =>
        _clashes(plan, s, _dayAt(s.block.weekday - 1));
    return WeekGrid(
      bottomPadding: bottomPadding,
      minHourHeight: 48,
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
              faded: s.isBreak,
              done: plan.isDone(s, _dayAt(s.block.weekday - 1)),
              warning: clashes(s).isNotEmpty,
              semanticLabel: [
                if (clashes(s).isNotEmpty) clashText(clashes(s)),
                s.subject.name,
                if (s.block.topic.isNotEmpty) s.block.topic,
                slotTimes(s),
              ].join(' · '),
              onTap: () => _edit(plan, s, _dayAt(s.block.weekday - 1)),
            ),
      ],
    );
  }

  static int _firstHour(StudyPlan plan) => plan.slots.fold(
    18,
    (h, s) => s.block.startMinute ~/ 60 < h ? s.block.startMinute ~/ 60 : h,
  );

  /// Os 7 dias da semana; um ponto marca o dia com tudo estudado (celular).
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
                            Text(
                              '${d.day}',
                              style: theme.textTheme.titleSmall?.copyWith(
                                color: on ? scheme.onPrimaryContainer : null,
                              ),
                            ),
                            const SizedBox(height: Space.xs),
                            // Ponto verde: dia com tudo estudado.
                            Container(
                              width: 5,
                              height: 5,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: scheme.success.withValues(
                                  alpha: p.complete ? 1 : 0,
                                ),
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
                          clashes: _clashes(plan, s, day),
                          current:
                              isToday &&
                              minute >= s.block.startMinute &&
                              minute < s.block.endMinute,
                          onTap: () => _edit(plan, s, day),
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
    required this.current,
    required this.clashes,
    required this.onTap,
    required this.onToggle,
  });

  final StudySlot slot;
  final bool done;

  /// É o bloco de agora.
  final bool current;

  /// Outras atividades no mesmo horário.
  final List<AgendaItem> clashes;
  final VoidCallback onTap;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final quiet = done || slot.isBreak;
    final fg = quiet ? scheme.onSurfaceVariant : scheme.onSurface;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    final detail = [
      if (current) 'Agora',
      if (slot.block.topic.isNotEmpty) slot.block.topic,
    ].join(' · ');
    // Mesma largura dos dois lados, para a matéria ficar no centro.
    const side = 52.0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: AnimatedContainer(
        duration: Motion.of(context, Motion.quick),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: Color(slot.subject.color).withValues(
            alpha: slot.isBreak
                ? 0
                : done
                ? 0.07
                : 0.2,
          ),
          borderRadius: BorderRadius.circular(Radii.md),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: slot.isBreak ? 40 : 60),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.sm),
                child: Row(
                  children: [
                    SizedBox(
                      width: side,
                      child: Text(
                        clockOf(slot.block.startMinute),
                        style: current
                            ? muted?.copyWith(
                                color: scheme.primary,
                                fontWeight: FontWeight.w600,
                              )
                            : muted,
                      ),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: Space.sm),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              slot.subject.name,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.titleSmall?.copyWith(
                                color: fg,
                                fontWeight: quiet
                                    ? FontWeight.w400
                                    : FontWeight.w500,
                              ),
                            ),
                            if (detail.isNotEmpty)
                              Text(
                                detail,
                                textAlign: TextAlign.center,
                                style: muted,
                              ),
                            if (clashes.isNotEmpty)
                              Text(
                                clashText(clashes),
                                textAlign: TextAlign.center,
                                style: muted?.copyWith(color: scheme.warning),
                              ),
                          ],
                        ),
                      ),
                    ),
                    SizedBox(
                      width: side,
                      child: slot.isBreak
                          ? null
                          : IconButton(
                              tooltip: done
                                  ? 'Desmarcar ${slot.subject.name}'
                                  : 'Estudei ${slot.subject.name}',
                              onPressed: () => onToggle(!done),
                              icon: AnimatedSwitcher(
                                duration: Motion.of(context, Motion.switchTime),
                                switchInCurve: Curves.easeOutBack,
                                transitionBuilder: (child, a) =>
                                    ScaleTransition(scale: a, child: child),
                                child: Icon(
                                  done ? Icons.check : Icons.circle_outlined,
                                  key: ValueKey(done),
                                  size: 22,
                                  color: done
                                      ? scheme.success
                                      : scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
