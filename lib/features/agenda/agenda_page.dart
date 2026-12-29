import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/agenda_repository.dart';
import '../../data/study_repository.dart';
import '../boards/card_page.dart';
import '../tasks/task_editor_sheet.dart';
import '../../ui/app_theme.dart';
import '../../ui/motion.dart';
import '../../ui/week_grid.dart';
import '../../ui/widgets.dart';
import '../study/study_format.dart';
import '../study/study_sheets.dart';
import '../study/study_view.dart';
import 'agenda_item_tile.dart';
import 'event_editor_sheet.dart';

enum AgendaView { mes, semana, estudos }

/// Calendário com eventos (inclusive os que se repetem) e tasks com data. Com
/// a agenda de estudos ligada em Ajustes, ganha também a vista "Estudos".
class AgendaPage extends StatefulWidget {
  const AgendaPage({super.key, required this.repo, this.clock});

  final AgendaRepository repo;

  /// Para testes com data fixa.
  final DateTime Function()? clock;

  @override
  State<AgendaPage> createState() => _AgendaPageState();
}

class _AgendaPageState extends State<AgendaPage> {
  AgendaView _view = AgendaView.mes;
  late DateTime _selected;

  /// Intervalo carregado e o stream dele.
  (DateTime, DateTime)? _range;
  Stream<Map<DateTime, List<AgendaItem>>>? _stream;

  /// Agenda de estudos ligada em Ajustes.
  bool _studyOn = false;
  StreamSubscription<bool>? _studySub;

  /// Para onde o conteúdo desliza na troca de mês, semana ou dia.
  bool _forward = true;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _selected = dayOf(_now());
    _studySub = widget.repo.study.watchEnabled().listen((on) {
      if (!mounted) return;
      setState(() {
        _studyOn = on;
        if (!on && _view == AgendaView.estudos) _view = AgendaView.mes;
      });
    });
  }

  @override
  void dispose() {
    _studySub?.cancel();
    super.dispose();
  }

  void _select(DateTime d) => setState(() {
    _forward = d.isAfter(_selected);
    _selected = d;
  });

  /// 0 = domingo, como no calendário brasileiro.
  int get _firstWeekday =>
      MaterialLocalizations.of(context).firstDayOfWeekIndex;

  DateTime _weekStart(DateTime d) {
    final offset = (d.weekday % 7 - _firstWeekday) % 7;
    return DateTime(d.year, d.month, d.day - offset);
  }

  /// Primeiro dia mostrado na grade do mês (completa a 1ª semana).
  DateTime get _gridStart =>
      _weekStart(DateTime(_selected.year, _selected.month, 1));

  (DateTime, DateTime) get _visibleRange {
    if (_view == AgendaView.estudos) {
      // Um dia antes: o que passa da meia-noite pode colidir na segunda.
      final s = studyWeekStart(_selected);
      return (
        DateTime(s.year, s.month, s.day - 1),
        DateTime(s.year, s.month, s.day + 7),
      );
    }
    if (_view == AgendaView.semana) {
      final s = _weekStart(_selected);
      return (s, DateTime(s.year, s.month, s.day + 7));
    }
    final s = _gridStart;
    return (s, DateTime(s.year, s.month, s.day + 42));
  }

  Stream<Map<DateTime, List<AgendaItem>>> _streamFor((DateTime, DateTime) r) {
    if (_range != r || _stream == null) {
      _range = r;
      _stream = widget.repo.watchRange(r.$1, r.$2);
    }
    return _stream!;
  }

  void _move(int delta) {
    setState(() {
      _forward = delta > 0;
      if (_view != AgendaView.mes) {
        _selected = DateTime(
          _selected.year,
          _selected.month,
          _selected.day + 7 * delta,
        );
      } else {
        // Mantém o dia, limitado ao fim do mês novo.
        final m = DateTime(_selected.year, _selected.month + delta, 1);
        final last = DateTime(m.year, m.month + 1, 0).day;
        _selected = DateTime(
          m.year,
          m.month,
          _selected.day > last ? last : _selected.day,
        );
      }
    });
  }

  void _showUndo(String message, Future<void> Function() undo) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      timedSnackBar(
        content: Text(message),
        action: SnackBarAction(label: 'Desfazer', onPressed: undo),
      ),
    );
  }

  Future<void> _newEvent() async {
    await showEventEditor(context, widget.repo, initialDay: _selected);
  }

  Future<void> _newStudyBlock() async {
    final study = widget.repo.study;
    final plan = await study.loadPlan(_selected, _selected);
    if (!mounted) return;
    await showStudyBlockEditor(
      context,
      widget.repo,
      plan,
      weekday: _selected.weekday,
    );
  }

  Future<void> _newTask() async {
    await showTaskEditor(context, widget.repo.tasks, initialDue: _selected);
  }

  Future<void> _open(AgendaItem item) async {
    switch (item) {
      case EventOccurrence(:final event, :final start):
        final result = await showEventEditor(
          context,
          widget.repo,
          event: event,
          occurrence: start,
        );
        if (result is EventDeleted && mounted) {
          final before = result.before;
          switch (result.scope) {
            case DeleteScope.thisOne:
              _showUndo(
                'Apagado só neste dia',
                () => widget.repo.unskip(before.id, result.occurrence!),
              );
            case DeleteScope.thisAndFollowing:
              _showUndo(
                'Repetições a partir deste dia apagadas',
                () => widget.repo.saveEvent(before),
              );
            case DeleteScope.all:
              _showUndo(
                'Evento apagado',
                () => widget.repo.restoreEvent(before),
              );
          }
        }
      case TaskOccurrence(:final task):
        final result = await showTaskEditor(
          context,
          widget.repo.tasks,
          task: task,
        );
        if (result == EditorResult.deleted && mounted) {
          _showUndo('Task apagada', () => widget.repo.tasks.restore(task));
        }
      case CardOccurrence(:final card):
        await openCard(context, widget.repo.boards, card.id);
    }
  }

  Future<void> _toggle(AgendaItem item, bool done) async {
    switch (item) {
      case TaskOccurrence():
        await _toggleTask(item, done);
      case CardOccurrence(:final card):
        await widget.repo.boards.setDueDone(card.id, done);
        if (done && mounted) {
          _showUndo(
            'Entrega feita! 🎉',
            () => widget.repo.boards.setDueDone(card.id, false),
          );
        }
      case EventOccurrence():
        break;
    }
  }

  Future<void> _toggleTask(TaskOccurrence item, bool done) async {
    await widget.repo.tasks.setDone(item.task.id, done);
    if (done && mounted) {
      _showUndo(
        item.task.recurrence != null
            ? 'Feito! A próxima já está na agenda 🔁'
            : 'Feito! 🎉',
        () => widget.repo.tasks.setDone(item.task.id, false),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final range = _visibleRange;
    final study = _view == AgendaView.estudos;
    final period = _view == AgendaView.mes ? 'mês' : 'semana';
    final next = _view == AgendaView.mes ? 'Próximo mês' : 'Próxima semana';
    final wide = MediaQuery.sizeOf(context).width >= 840;
    final views = _ViewPicker(
      view: _view,
      study: _studyOn,
      expand: !wide,
      onView: (v) => setState(() {
        _forward = v.index > _view.index;
        _view = v;
      }),
    );
    return Scaffold(
      appBar: AppBar(
        title: SlideSwitcher(
          id: _title(),
          forward: _forward,
          alignment: Alignment.centerLeft,
          child: FittedBox(fit: BoxFit.scaleDown, child: Text(_title())),
        ),
        actions: [
          if (wide) ...[views, const SizedBox(width: Space.md)],
          TextButton(
            onPressed: () => _select(dayOf(_now())),
            child: const Text('Hoje'),
          ),
          IconButton(
            tooltip: _view == AgendaView.mes
                ? 'Mês anterior'
                : 'Semana anterior',
            onPressed: () => _move(-1),
            icon: const Icon(Icons.chevron_left),
          ),
          IconButton(
            tooltip: next,
            onPressed: () => _move(1),
            icon: const Icon(Icons.chevron_right),
          ),
          const SizedBox(width: Space.sm),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: null,
        onPressed: study ? _newStudyBlock : _newEvent,
        icon: const Icon(Icons.add),
        label: Text(study ? 'Bloco' : 'Evento'),
      ),
      body: Column(
        children: [
          if (!wide)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                Space.lg,
                0,
                Space.lg,
                Space.md,
              ),
              child: views,
            ),
          Expanded(
            child: StreamBuilder<Map<DateTime, List<AgendaItem>>>(
              stream: _streamFor(range),
              builder: (context, snap) {
                final byDay = snap.data ?? const {};
                return SlideSwitcher(
                  id: _view,
                  forward: _forward,
                  distance: 0.05,
                  child: Semantics(
                    label: 'Agenda por $period',
                    container: true,
                    explicitChildNodes: true,
                    child: switch (_view) {
                      AgendaView.mes => _monthLayout(byDay),
                      AgendaView.semana => _weekLayout(range.$1, byDay),
                      AgendaView.estudos => StudyView(
                        agenda: widget.repo,
                        activities: [for (final l in byDay.values) ...l],
                        selected: _selected,
                        onSelect: _select,
                        now: _now,
                      ),
                    },
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  String _title() {
    if (_view == AgendaView.mes) {
      return _capitalize(DateFormat('MMMM y', 'pt_BR').format(_selected));
    }
    // O quadro de estudos vai de segunda a domingo.
    final s = _view == AgendaView.estudos
        ? studyWeekStart(_selected)
        : _weekStart(_selected);
    final e = DateTime(s.year, s.month, s.day + 6);
    final f = DateFormat('d/M', 'pt_BR');
    return '${f.format(s)} – ${f.format(e)}';
  }

  /// Arrastar de lado troca o mês ou a semana.
  Widget _swipe(Widget child) => GestureDetector(
    onHorizontalDragEnd: (d) {
      final v = d.primaryVelocity ?? 0;
      if (v.abs() > 200) _move(v < 0 ? 1 : -1);
    },
    child: child,
  );

  Widget _monthLayout(Map<DateTime, List<AgendaItem>> byDay) {
    final start = _gridStart;
    // Só as semanas que o mês usa (4 a 6): sobra mais espaço para o dia.
    final end = DateTime(_selected.year, _selected.month + 1, 1);
    var weeks = 6;
    while (weeks > 4 &&
        !DateTime(
          start.year,
          start.month,
          start.day + 7 * (weeks - 1),
        ).isBefore(end)) {
      weeks--;
    }
    final grid = _swipe(
      SlideSwitcher(
        id: (_selected.year, _selected.month),
        forward: _forward,
        child: _MonthGrid(
          gridStart: start,
          weeks: weeks,
          month: _selected.month,
          today: dayOf(_now()),
          selected: _selected,
          firstWeekday: _firstWeekday,
          byDay: byDay,
          onSelect: _select,
        ),
      ),
    );
    final items = byDay[_selected] ?? const <AgendaItem>[];
    final day = _DayPanel(
      day: _selected,
      forward: _forward,
      items: items,
      now: _now,
      onOpen: _open,
      onToggle: _toggle,
      onAddTask: _newTask,
      study: _studyOn ? widget.repo.study : null,
      onStudy: () => setState(() {
        _forward = true;
        _view = AgendaView.estudos;
      }),
    );
    return LayoutBuilder(
      builder: (context, c) {
        // Tela larga (desktop): grade à esquerda, dia à direita.
        if (c.maxWidth >= 840) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 3,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    Space.lg,
                    0,
                    Space.sm,
                    Space.lg,
                  ),
                  child: grid,
                ),
              ),
              Expanded(flex: 2, child: day),
            ],
          );
        }
        return Column(
          children: [
            // Altura conforme as semanas, até metade da tela no celular.
            SizedBox(
              height: (28.0 + weeks * 54).clamp(0, c.maxHeight * 0.52),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.sm),
                child: grid,
              ),
            ),
            const SizedBox(height: Space.sm),
            Expanded(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerLow,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(Radii.xl),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.only(top: Space.md),
                  child: day,
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _weekLayout(DateTime start, Map<DateTime, List<AgendaItem>> byDay) {
    return LayoutBuilder(
      builder: (context, c) => SlideSwitcher(
        id: start,
        forward: _forward,
        child: c.maxWidth >= 840
            ? Padding(
                padding: const EdgeInsets.fromLTRB(
                  Space.sm,
                  0,
                  Space.lg,
                  Space.md,
                ),
                child: _weekGrid(start, byDay),
              )
            : _swipe(
                _WeekList(
                  start: start,
                  today: dayOf(_now()),
                  selected: _selected,
                  byDay: byDay,
                  onSelect: _select,
                  onOpen: _open,
                  onToggle: _toggle,
                ),
              ),
      ),
    );
  }

  /// Semana em colunas com as horas do lado (tela larga).
  Widget _weekGrid(DateTime start, Map<DateTime, List<AgendaItem>> byDay) {
    final today = dayOf(_now());
    final f = DateFormat('EEE', 'pt_BR');
    final days = [
      for (var i = 0; i < 7; i++)
        DateTime(start.year, start.month, start.day + i),
    ];
    const maxTop = 3;
    return WeekGrid(
      startHour: 8,
      endHour: 20,
      minHourHeight: 40,
      // O botão "Evento" não cobre o fim do dia.
      bottomPadding: 80,
      now: () => _now().hour * 60 + _now().minute,
      onDayTap: (i) => setState(() {
        _selected = days[i];
        _view = AgendaView.mes;
      }),
      days: [
        for (final d in days)
          GridDay(
            label: _capitalize(f.format(d).replaceAll('.', '')),
            number: '${d.day}',
            today: d == today,
            selected: d == _selected,
            semanticLabel:
                'Abrir ${DateFormat("d 'de' MMMM", 'pt_BR').format(d)}',
            top: () {
              final all = byUse([
                for (final x in byDay[d] ?? const <AgendaItem>[])
                  if (x.allDay) x,
              ]);
              return [
                for (final x in all.take(maxTop))
                  _TopChip(item: x, onTap: () => _open(x)),
                if (all.length > maxTop)
                  Text(
                    '+${all.length - maxTop}',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
              ];
            }(),
          ),
      ],
      entries: [
        for (final (i, d) in days.indexed)
          for (final x in byDay[d] ?? const <AgendaItem>[])
            if (!x.allDay) _entry(i, x),
      ],
    );
  }

  GridEntry _entry(int day, AgendaItem x) {
    final from = x.start.hour * 60 + x.start.minute;
    // Sem hora de fim (tasks, entregas): ocupa meia hora no quadro.
    final minutes = switch (x) {
      EventOccurrence(:final event) => event.durationMinutes,
      TaskOccurrence(:final task) => task.durationMinutes ?? 30,
      CardOccurrence() => 30,
    };
    return GridEntry(
      id:
          '${switch (x) {
            EventOccurrence(:final event) => event.syncId,
            TaskOccurrence(:final task) => task.syncId,
            CardOccurrence(:final card) => card.syncId,
          }}@${x.start.millisecondsSinceEpoch}',
      day: day,
      start: from,
      end: (from + minutes).clamp(from + 1, 24 * 60),
      color: itemColor(context, x),
      title: x.title,
      subtitle: DateFormat.Hm('pt_BR').format(x.start),
      done: itemDone(x),
      faded: itemProjected(x),
      semanticLabel: '${x.title} · ${DateFormat.Hm('pt_BR').format(x.start)}',
      onTap: () => _open(x),
    );
  }
}

String _capitalize(String s) =>
    s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// Mês, Semana e, se ligada, Estudos.
class _ViewPicker extends StatelessWidget {
  const _ViewPicker({
    required this.view,
    required this.study,
    required this.expand,
    required this.onView,
  });

  final AgendaView view;
  final bool study;

  /// Ocupa a largura toda (celular).
  final bool expand;
  final ValueChanged<AgendaView> onView;

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<AgendaView>(
      showSelectedIcon: false,
      expandedInsets: expand ? EdgeInsets.zero : null,
      segments: [
        const ButtonSegment(value: AgendaView.mes, label: Text('Mês')),
        const ButtonSegment(value: AgendaView.semana, label: Text('Semana')),
        if (study)
          const ButtonSegment(
            value: AgendaView.estudos,
            label: Text('Estudos'),
          ),
      ],
      selected: {view},
      onSelectionChanged: (s) => onView(s.first),
    );
  }
}

/// Item sem horário no topo do quadro da semana.
class _TopChip extends StatelessWidget {
  const _TopChip({required this.item, required this.onTap});

  final AgendaItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final quiet = itemDone(item) || itemProjected(item);
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: itemColor(context, item).withValues(alpha: quiet ? 0.1 : 0.24),
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            child: Text(
              item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: quiet ? theme.colorScheme.onSurfaceVariant : null,
                decoration: itemDone(item) ? TextDecoration.lineThrough : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MonthGrid extends StatelessWidget {
  const _MonthGrid({
    required this.gridStart,
    required this.weeks,
    required this.month,
    required this.today,
    required this.selected,
    required this.firstWeekday,
    required this.byDay,
    required this.onSelect,
  });

  final DateTime gridStart;
  final int weeks;
  final int month;
  final DateTime today;
  final DateTime selected;
  final int firstWeekday;
  final Map<DateTime, List<AgendaItem>> byDay;
  final ValueChanged<DateTime> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final names = MaterialLocalizations.of(context).narrowWeekdays;
    return Padding(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          Row(
            children: [
              for (var i = 0; i < 7; i++)
                Expanded(
                  child: Center(
                    child: Text(
                      names[(firstWeekday + i) % 7],
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: Space.sm),
          Expanded(
            child: Column(
              children: [
                for (var w = 0; w < weeks; w++)
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < 7; i++)
                          Expanded(child: _dayCell(context, w * 7 + i)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _dayCell(BuildContext context, int index) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final d = DateTime(gridStart.year, gridStart.month, gridStart.day + index);
    final items = byUse(byDay[d] ?? const <AgendaItem>[]);
    final inMonth = d.month == month;
    final isToday = d == today;
    final isSelected = d == selected;

    // Dia escolhido: círculo cheio. Hoje: anel. Outro mês: apagado.
    final numberColor = isSelected
        ? scheme.onPrimary
        : isToday
        ? scheme.primary
        : inMonth
        ? scheme.onSurface
        : scheme.onSurfaceVariant.withValues(alpha: 0.45);

    return Semantics(
      button: true,
      selected: isSelected,
      label:
          '${DateFormat("d 'de' MMMM", 'pt_BR').format(d)}, '
          '${items.length} ${items.length == 1 ? 'item' : 'itens'}',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(Radii.sm),
        onTap: () => onSelect(d),
        child: LayoutBuilder(
          builder: (context, c) {
            // Cabe texto? Em telas grandes mostra os títulos; senão, pontos.
            final showTitles = c.maxHeight >= 68 && c.maxWidth >= 72;
            return AnimatedContainer(
              duration: Motion.of(context, Motion.quick),
              margin: EdgeInsets.all(showTitles ? 2 : 1),
              decoration: BoxDecoration(
                color: isSelected
                    ? scheme.primaryContainer.withValues(alpha: 0.45)
                    // Em tela larga cada dia é um cartão.
                    : showTitles
                    ? inMonth
                          ? scheme.surfaceContainer
                          : scheme.surfaceContainerLow.withValues(alpha: 0.5)
                    : scheme.surfaceContainer.withValues(alpha: 0),
                borderRadius: BorderRadius.circular(Radii.sm),
              ),
              child: Column(
                children: [
                  const SizedBox(height: 2),
                  AnimatedContainer(
                    duration: Motion.of(context, Motion.quick),
                    width: 28,
                    height: 28,
                    alignment: Alignment.center,
                    decoration: isSelected
                        ? BoxDecoration(
                            color: scheme.primaryFill,
                            shape: BoxShape.circle,
                          )
                        : isToday
                        ? BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: scheme.primary,
                              width: 1.5,
                            ),
                          )
                        : null,
                    child: Text(
                      '${d.day}',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: numberColor,
                        fontWeight: isToday || isSelected
                            ? FontWeight.w700
                            : FontWeight.w500,
                        height: 1,
                      ),
                    ),
                  ),
                  if (items.isNotEmpty)
                    Expanded(
                      child: showTitles
                          ? _titles(context, items, c.maxHeight)
                          : _dots(context, items),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _dots(BuildContext context, List<AgendaItem> items) {
    return Padding(
      padding: const EdgeInsets.only(top: 3),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 3,
        runSpacing: 2,
        children: [
          for (final item in items.take(4))
            Container(
              width: 5,
              height: 5,
              decoration: BoxDecoration(
                color: itemColor(context, item).withValues(
                  alpha: itemDone(item) || itemProjected(item) ? 0.35 : 1,
                ),
                shape: BoxShape.circle,
              ),
            ),
        ],
      ),
    );
  }

  Widget _titles(BuildContext context, List<AgendaItem> items, double h) {
    final fit = ((h - 38) / 18).floor().clamp(1, 6);
    final shown = items.length > fit ? fit - 1 : items.length;
    final style = Theme.of(context).textTheme.labelSmall;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final item in items.take(shown))
            Container(
              height: 16,
              margin: const EdgeInsets.only(top: 2),
              padding: const EdgeInsets.symmetric(horizontal: 5),
              decoration: BoxDecoration(
                color: itemColor(context, item).withValues(
                  alpha: itemDone(item) || itemProjected(item) ? 0.08 : 0.26,
                ),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style?.copyWith(
                  color: itemDone(item) || itemProjected(item)
                      ? Theme.of(context).colorScheme.onSurfaceVariant
                      : null,
                  decoration: itemDone(item)
                      ? TextDecoration.lineThrough
                      : null,
                ),
              ),
            ),
          if (shown < items.length)
            Text('+${items.length - shown}', style: style),
        ],
      ),
    );
  }
}

/// Lista do dia escolhido, com o quanto já foi feito e a hora de agora.
class _DayPanel extends StatelessWidget {
  const _DayPanel({
    required this.day,
    required this.forward,
    required this.items,
    required this.now,
    required this.onOpen,
    required this.onToggle,
    required this.onAddTask,
    required this.study,
    required this.onStudy,
  });

  final DateTime day;
  final bool forward;
  final List<AgendaItem> items;
  final DateTime Function() now;
  final ValueChanged<AgendaItem> onOpen;
  final void Function(AgendaItem, bool) onToggle;
  final VoidCallback onAddTask;

  /// Nulo = agenda de estudos desligada.
  final StudyRepository? study;
  final VoidCallback onStudy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final n = items.length;
    // O que dá para marcar como feito neste dia.
    final checkable = items.where(
      (x) => x is! EventOccurrence && !itemProjected(x),
    );
    final done = checkable.where(itemDone).length;
    final total = checkable.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            Space.lg + 4,
            Space.xs,
            Space.sm,
            Space.sm,
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _capitalize(
                        DateFormat("EEEE, d 'de' MMMM", 'pt_BR').format(day),
                      ),
                      style: theme.textTheme.titleMedium,
                    ),
                    Text(
                      [
                        n == 0
                            ? 'Nada marcado'
                            : '$n ${n == 1 ? 'item' : 'itens'}',
                        if (total > 0) '$done de $total feitas',
                      ].join(' · '),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (total > 0) ...[
                ProgressRing(value: done / total, size: 28, stroke: 4),
                const SizedBox(width: Space.xs),
              ],
              TextButton.icon(
                onPressed: onAddTask,
                icon: const Icon(Icons.add_task),
                label: const Text('Task'),
              ),
            ],
          ),
        ),
        if (study case final study?)
          _StudyCard(repo: study, day: day, now: now, onTap: onStudy),
        Expanded(
          child: SlideSwitcher(
            id: day,
            forward: forward,
            child: items.isEmpty
                ? const EmptyState(
                    icon: Icons.wb_sunny_outlined,
                    title: 'Dia livre.',
                  )
                : MinuteBuilder(builder: _list),
          ),
        ),
      ],
    );
  }

  Widget _list(BuildContext context) {
    final t = now();
    // Linha do "agora": antes do primeiro item com horário que ainda vem.
    var line = -1;
    if (day == dayOf(t) && items.any((x) => !x.allDay)) {
      line = items.indexWhere((x) => !x.allDay && x.start.isAfter(t));
      if (line < 0) line = items.length;
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, 88),
      children: [
        for (final (i, item) in items.indexed) ...[
          if (i == line) _NowLine(time: t),
          Entrance(
            index: i,
            child: AgendaItemTile(
              item: item,
              onTap: () => onOpen(item),
              onToggle: item is EventOccurrence
                  ? null
                  : (v) => onToggle(item, v),
            ),
          ),
        ],
        if (line == items.length) _NowLine(time: t),
      ],
    );
  }
}

/// Marca da hora atual entre os itens de hoje.
class _NowLine extends StatelessWidget {
  const _NowLine({required this.time});

  final DateTime time;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.error;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.sm),
      child: Row(
        children: [
          Text(
            'Agora ${DateFormat.Hm('pt_BR').format(time)}',
            style: Theme.of(context).textTheme.labelSmall
                ?.copyWith(color: color, fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: Space.sm),
          Expanded(
            child: Container(height: 1.5, color: color.withValues(alpha: 0.6)),
          ),
        ],
      ),
    );
  }
}

/// Resumo dos estudos do dia no painel da agenda; abre a vista Estudos.
class _StudyCard extends StatefulWidget {
  const _StudyCard({
    required this.repo,
    required this.day,
    required this.now,
    required this.onTap,
  });

  final StudyRepository repo;
  final DateTime day;
  final DateTime Function() now;
  final VoidCallback onTap;

  @override
  State<_StudyCard> createState() => _StudyCardState();
}

class _StudyCardState extends State<_StudyCard> {
  late Stream<StudyPlan> _plan = _watch();

  Stream<StudyPlan> _watch() {
    final d = widget.day;
    return widget.repo.watchPlan(d, DateTime(d.year, d.month, d.day + 1));
  }

  @override
  void didUpdateWidget(_StudyCard old) {
    super.didUpdateWidget(old);
    if (old.day != widget.day || old.repo != widget.repo) _plan = _watch();
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<StudyPlan>(
    stream: _plan,
    builder: (context, snap) {
      final plan = snap.data;
      if (plan == null || plan.progressOn(widget.day).total == 0) {
        return const SizedBox.shrink();
      }
      return _card(context, plan);
    },
  );

  Widget _card(BuildContext context, StudyPlan plan) {
    final theme = Theme.of(context);
    final day = widget.day;
    final now = widget.now();
    final p = plan.progressOn(day);
    final minute = day == dayOf(now) ? now.hour * 60 + now.minute : 0;
    final next = plan
        .on(day.weekday)
        .where(
          (s) =>
              !s.isBreak && !plan.isDone(s, day) && s.block.endMinute > minute,
        )
        .firstOrNull;
    return Card(
      margin: const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.sm),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onTap,
        child: Padding(
          padding: const EdgeInsets.all(Space.md),
          child: Row(
            children: [
              ProgressRing(
                value: p.fraction,
                size: 36,
                stroke: 4,
                child: const Icon(Icons.school_outlined, size: 18),
              ),
              const SizedBox(width: Space.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Estudos: ${p.done} de ${p.total}',
                      style: theme.textTheme.titleSmall,
                    ),
                    if (next != null)
                      Text(
                        '${clockOf(next.block.startMinute)} '
                        '${next.subject.name}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Semana como lista (celular): o dia fica à esquerda e os itens dele ao
/// lado. Dia sem nada ocupa só uma linha.
class _WeekList extends StatelessWidget {
  const _WeekList({
    required this.start,
    required this.today,
    required this.selected,
    required this.byDay,
    required this.onSelect,
    required this.onOpen,
    required this.onToggle,
  });

  final DateTime start;
  final DateTime today;
  final DateTime selected;
  final Map<DateTime, List<AgendaItem>> byDay;
  final ValueChanged<DateTime> onSelect;
  final ValueChanged<AgendaItem> onOpen;
  final void Function(AgendaItem, bool) onToggle;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(Space.sm, 0, Space.lg, 88),
      children: [
        for (var i = 0; i < 7; i++)
          Entrance(
            index: i,
            child: _day(
              context,
              DateTime(start.year, start.month, start.day + i),
            ),
          ),
      ],
    );
  }

  Widget _day(BuildContext context, DateTime d) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final items = byDay[d] ?? const <AgendaItem>[];
    final isToday = d == today;
    final isSelected = d == selected;
    final short = DateFormat('EEE', 'pt_BR').format(d).replaceAll('.', '');
    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      padding: const EdgeInsets.only(top: Space.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            button: true,
            selected: isSelected,
            label: DateFormat("EEEE, d 'de' MMMM", 'pt_BR').format(d),
            excludeSemantics: true,
            child: InkWell(
              borderRadius: BorderRadius.circular(Radii.md),
              onTap: () => onSelect(d),
              child: SizedBox(
                width: 52,
                child: Column(
                  children: [
                    Text(
                      _capitalize(short),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: isToday
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    AnimatedContainer(
                      duration: Motion.of(context, Motion.quick),
                      width: 36,
                      height: 36,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isSelected
                            ? scheme.primaryFill
                            : scheme.primaryFill.withValues(alpha: 0),
                        border: Border.all(
                          color: isToday && !isSelected
                              ? scheme.primary
                              : Colors.transparent,
                          width: 1.5,
                        ),
                      ),
                      child: Text(
                        '${d.day}',
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: isSelected
                              ? scheme.onPrimary
                              : isToday
                              ? scheme.primary
                              : null,
                        ),
                      ),
                    ),
                    const SizedBox(height: Space.sm),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: Space.sm),
          Expanded(
            child: items.isEmpty
                ? Padding(
                    padding: const EdgeInsets.only(top: Space.lg),
                    child: Text(
                      'Livre',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  )
                : Column(
                    children: [
                      for (final item in items)
                        AgendaItemTile(
                          item: item,
                          onTap: () => onOpen(item),
                          onToggle: item is EventOccurrence
                              ? null
                              : (v) => onToggle(item, v),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
