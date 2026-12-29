import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/agenda_repository.dart';
import '../../data/database.dart';
import '../../data/tag_repository.dart';
import '../../ui/app_theme.dart';
import '../tags/tag_widgets.dart';

/// Cor de um item no calendário: a do evento; tasks usam a cor do tema.
Color itemColor(BuildContext context, AgendaItem item) {
  final scheme = Theme.of(context).colorScheme;
  return switch (item) {
    EventOccurrence(:final event) => Color(event.color),
    TaskOccurrence(:final task) when task.priority == TaskPriority.alta =>
      scheme.error,
    TaskOccurrence() => scheme.tertiary,
    CardOccurrence(:final due) => Color(due.board.color),
  };
}

/// Task ou entrega já concluída (eventos não têm "feito").
bool itemDone(AgendaItem item) => switch (item) {
  TaskOccurrence(:final done) || CardOccurrence(:final done) => done,
  EventOccurrence() => false,
};

/// Próxima vez de uma rotina, que ainda não é uma task de verdade.
bool itemProjected(AgendaItem item) => item is TaskOccurrence && item.projected;

/// Ordem para quando não cabe tudo (grade do mês): compromissos e entregas,
/// depois tasks, depois as rotinas previstas e o que já foi feito. Assim uma
/// rotina de todo dia não esconde o que é diferente naquele dia.
List<AgendaItem> byUse(List<AgendaItem> items) {
  int rank(AgendaItem x) => itemDone(x)
      ? 3
      : itemProjected(x)
      ? 2
      : x is TaskOccurrence
      ? 1
      : 0;
  return [
    for (var r = 0; r <= 3; r++)
      for (final x in items)
        if (rank(x) == r) x,
  ];
}

/// Cartão de um evento ou task na lista do dia/semana: hora à esquerda,
/// faixa com a cor do item e o título com as tags.
class AgendaItemTile extends StatelessWidget {
  const AgendaItemTile({
    super.key,
    required this.item,
    required this.onTap,
    this.onToggle,
  });

  final AgendaItem item;
  final VoidCallback onTap;
  final ValueChanged<bool>? onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final hm = DateFormat.Hm('pt_BR');

    // Coluna da hora: início em destaque, fim (ou tipo) em tom suave.
    final String timeTop;
    final String? timeBottom;
    final String kind;
    final List<Widget> extras = [];
    Widget? check;

    switch (item) {
      case final EventOccurrence e:
        if (e.allDay) {
          timeTop = 'Dia';
          timeBottom = 'inteiro';
          kind = 'Dia inteiro';
        } else {
          timeTop = hm.format(e.start);
          timeBottom = hm.format(e.end);
          kind = '${hm.format(e.start)} – ${hm.format(e.end)}';
        }
        if (e.repeats) {
          extras.add(
            Icon(
              Icons.repeat,
              size: 18,
              color: scheme.onSurfaceVariant,
              semanticLabel: 'Repete',
            ),
          );
        }
      case final TaskOccurrence t:
        // Task sem hora: só o ícone de task no lugar da hora.
        timeTop = t.allDay ? '' : hm.format(t.start);
        timeBottom = null;
        kind = t.projected ? 'Task da rotina (prevista)' : 'Task';
        if (t.projected) {
          extras.add(
            Icon(
              Icons.event_repeat,
              size: 20,
              color: scheme.onSurfaceVariant,
              semanticLabel: 'Prevista',
            ),
          );
        } else {
          check = Checkbox(
            value: t.done,
            onChanged: onToggle == null ? null : (v) => onToggle!(v ?? false),
            semanticLabel: t.done
                ? 'Marcar como pendente'
                : 'Marcar como feita',
          );
        }
        if (t.task.recurrence != null && !t.projected) {
          extras.add(
            Icon(
              Icons.repeat,
              size: 18,
              color: scheme.onSurfaceVariant,
              semanticLabel: 'Rotina',
            ),
          );
        }
        if (t.task.priority == TaskPriority.alta && !t.done) {
          extras.add(
            Icon(
              Icons.priority_high,
              size: 18,
              color: scheme.error,
              semanticLabel: 'Prioridade alta',
            ),
          );
        }
      case final CardOccurrence c:
        timeTop = c.allDay ? '' : hm.format(c.start);
        timeBottom = null;
        kind = 'Entrega · ${c.due.board.name} › ${c.due.list.name}';
        check = Checkbox(
          value: c.done,
          onChanged: onToggle == null ? null : (v) => onToggle!(v ?? false),
          semanticLabel: c.done
              ? 'Marcar entrega como pendente'
              : 'Marcar entrega como feita',
        );
    }

    final task = item is TaskOccurrence ? item as TaskOccurrence : null;
    final cardDone = item is CardOccurrence && (item as CardOccurrence).done;
    final faded = cardDone || (task != null && (task.done || task.projected));
    final color = itemColor(context, item);

    return Card(
      margin: const EdgeInsets.only(bottom: Space.sm),
      clipBehavior: Clip.antiAlias,
      // Um toque da cor do item no fundo, para bater o olho e reconhecer.
      color: faded
          ? scheme.surfaceContainerLow
          : Color.alphaBlend(
              color.withValues(alpha: 0.09),
              scheme.surfaceContainer,
            ),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            Space.md,
            Space.md,
            Space.xs,
            Space.md,
          ),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 48,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (timeTop.isEmpty)
                        Icon(
                          item is CardOccurrence
                              ? Icons.view_kanban_outlined
                              : Icons.task_alt,
                          size: 20,
                          color: scheme.onSurfaceVariant,
                        )
                      else
                        Text(
                          timeTop,
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: faded ? scheme.onSurfaceVariant : null,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      if (timeBottom != null)
                        Text(
                          timeBottom,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                Container(
                  width: 4,
                  margin: const EdgeInsets.only(right: Space.md),
                  decoration: BoxDecoration(
                    color: faded ? color.withValues(alpha: 0.4) : color,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        item.title,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          fontWeight: FontWeight.w500,
                          decoration: (task?.done ?? false) || cardDone
                              ? TextDecoration.lineThrough
                              : null,
                          color: faded ? scheme.onSurfaceVariant : null,
                        ),
                      ),
                      Text(
                        kind,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      switch (item) {
                        EventOccurrence(:final event) => TagPills(
                          target: TagTarget.event,
                          itemId: event.id,
                        ),
                        TaskOccurrence(:final task) => TagPills(
                          target: TagTarget.task,
                          itemId: task.id,
                        ),
                        CardOccurrence() => const SizedBox.shrink(),
                      },
                    ],
                  ),
                ),
                if (extras.isNotEmpty || check != null)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ...extras,
                      if (check != null) check else const SizedBox(width: 8),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
