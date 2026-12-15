import 'package:material_ui/material_ui.dart';

import '../../data/database.dart';
import '../../data/task_repository.dart';
import '../../ui/app_theme.dart';
import '../../ui/widgets.dart';
import 'task_editor_sheet.dart';
import 'task_tile.dart';
import 'title_clash_dialog.dart';

class TaskListPage extends StatefulWidget {
  const TaskListPage({super.key, required this.repo});

  final TaskRepository repo;

  @override
  State<TaskListPage> createState() => _TaskListPageState();
}

class _TaskListPageState extends State<TaskListPage> {
  late final Stream<bool> _grouped = widget.repo.watchGroupByTag();

  TaskRepository get repo => widget.repo;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<bool>(
      stream: _grouped,
      builder: (context, snap) => _build(context, snap.data ?? false),
    );
  }

  Widget _build(BuildContext context, bool grouped) {
    return DefaultTabController(
      length: TaskFilter.values.length,
      child: Builder(
        builder: (context) {
          return Scaffold(
            appBar: AppBar(
              title: const Text('Tasks'),
              actions: [
                IconButton(
                  isSelected: grouped,
                  tooltip: grouped
                      ? 'Voltar para a lista normal'
                      : 'Organizar por tag',
                  icon: const Icon(Icons.label_outline),
                  selectedIcon: const Icon(Icons.label),
                  onPressed: () => repo.setGroupByTag(!grouped),
                ),
              ],
              bottom: TabBar(
                tabs: [
                  for (final f in TaskFilter.values)
                    Tab(
                      child: f == TaskFilter.hoje
                          ? _TodayTabLabel(repo: repo)
                          : Text(f.label),
                    ),
                ],
              ),
            ),
            body: Column(
              children: [
                Expanded(
                  child: TabBarView(
                    children: [
                      for (final f in TaskFilter.values)
                        _TaskListView(repo: repo, filter: f, grouped: grouped),
                    ],
                  ),
                ),
                _QuickAddBar(repo: repo),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _TodayTabLabel extends StatelessWidget {
  const _TodayTabLabel({required this.repo});

  final TaskRepository repo;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<int>(
      stream: repo.watchTodayCount(),
      builder: (context, snap) {
        final n = snap.data ?? 0;
        return Badge(
          isLabelVisible: n > 0,
          label: Text('$n'),
          offset: const Offset(14, -6),
          child: Text(TaskFilter.hoje.label),
        );
      },
    );
  }
}

class _TaskListView extends StatefulWidget {
  const _TaskListView({
    required this.repo,
    required this.filter,
    this.grouped = false,
  });

  final TaskRepository repo;
  final TaskFilter filter;

  /// Organizada por tag (e por importância dentro de cada tag).
  final bool grouped;

  @override
  State<_TaskListView> createState() => _TaskListViewState();
}

class _TaskListViewState extends State<_TaskListView>
    with AutomaticKeepAliveClientMixin {
  late final Stream<List<TaskItem>> _stream = widget.repo.watchItems(
    widget.filter,
  );
  late final Stream<List<TaskTagGroup>> _groups = widget.repo.watchByTag(
    widget.filter,
  );

  @override
  bool get wantKeepAlive => true;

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

  Future<void> _toggle(Task task, bool done) async {
    await widget.repo.setDone(task.id, done);
    if (done) {
      _showUndo('Feito! 🎉', () => widget.repo.setDone(task.id, false));
    }
  }

  Future<void> _delete(Task task) async {
    final subtasks = await widget.repo.delete(task.id);
    _showUndo(deletedMessage(subtasks), () => widget.repo.restore(task));
  }

  Future<void> _edit(Task task) async {
    final result = await showTaskEditor(context, widget.repo, task: task);
    if (result == EditorResult.deleted && mounted) {
      _showUndo('Task apagada', () => widget.repo.restore(task));
    }
  }

  /// Ordem nova mostrada enquanto o banco grava (evita o item "voltar"
  /// por um instante). Vale só enquanto a lista do banco for [_orderBase].
  List<TaskItem>? _order;
  List<TaskItem>? _orderBase;

  bool get _reorderable => widget.filter != TaskFilter.concluidas;

  /// Arrastou uma task: a ordem vale dentro do mesmo dia (atrasadas contam
  /// como hoje). Levar para outro dia é mudar a data, não a ordem.
  Future<void> _reorder(List<TaskItem> items, int from, int to) async {
    final target = to;
    if (target == from) return;
    final moved = items[from];
    final list = [...items]
      ..removeAt(from)
      ..insert(target, moved);
    final now = DateTime.now();
    int key(TaskItem i) {
      final g = TaskRepository.orderGroup(i.task, now);
      return g == null ? 1 << 62 : g.millisecondsSinceEpoch;
    }

    for (var i = 1; i < list.length; i++) {
      if (key(list[i - 1]) > key(list[i])) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            timedSnackBar(
              content: const Text(
                'A ordem vale dentro do mesmo dia. Para levar a task para '
                'outro dia, mude a data dela.',
              ),
            ),
          );
        return;
      }
    }
    final group = key(moved);
    setState(() {
      _order = list;
      _orderBase = items;
    });
    await widget.repo.reorder([
      for (final i in list)
        if (key(i) == group) i.task.id,
    ]);
  }

  static const _padding = EdgeInsets.fromLTRB(
    Space.lg,
    Space.md,
    Space.lg,
    Space.sm,
  );

  /// Lista por tag: um título por tag e, dentro, as tasks da mais
  /// importante para a menos (sem arrastar; a ordem é a da importância).
  Widget _buildGrouped(BuildContext context) {
    return StreamBuilder<List<TaskTagGroup>>(
      stream: _groups,
      builder: (context, snap) {
        if (!snap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final groups = snap.data!;
        if (groups.isEmpty) return _EmptyState(filter: widget.filter);
        final rows = <Widget>[];
        for (final (gi, g) in groups.indexed) {
          rows.add(
            _TagHeader(tag: g.tag, count: g.items.length, first: gi == 0),
          );
          TaskPriority? last;
          for (final item in g.items) {
            final p = item.task.priority;
            if (p != last) {
              rows.add(_PriorityLabel(priority: p));
              last = p;
            }
            rows.add(
              _TaskBranch(
                key: ValueKey('${g.tag?.id}-${item.task.id}'),
                repo: widget.repo,
                item: item,
                depth: 0,
                onToggle: _toggle,
                onDelete: _delete,
                onEdit: _edit,
              ),
            );
          }
        }
        return ListView(padding: _padding, children: rows);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (widget.grouped) return _buildGrouped(context);
    return StreamBuilder<List<TaskItem>>(
      stream: _stream,
      builder: (context, snap) {
        if (!snap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final items = identical(snap.data, _orderBase) ? _order! : snap.data!;
        if (items.isEmpty) return _EmptyState(filter: widget.filter);
        const padding = _padding;
        Widget branch(int i) => _TaskBranch(
          key: ValueKey(items[i].task.id),
          repo: widget.repo,
          item: items[i],
          depth: 0,
          index: _reorderable ? i : null,
          onToggle: _toggle,
          onDelete: _delete,
          onEdit: _edit,
        );
        if (!_reorderable) {
          return ListView.builder(
            padding: padding,
            itemCount: items.length,
            itemBuilder: (context, i) => branch(i),
          );
        }
        return ReorderableListView.builder(
          padding: padding,
          buildDefaultDragHandles: false,
          proxyDecorator: reorderProxy,
          itemCount: items.length,
          onReorderItem: (from, to) => _reorder(items, from, to),
          itemBuilder: (context, i) => branch(i),
        );
      },
    );
  }
}

/// Texto do "Desfazer" depois de apagar uma task com [subtasks] subtasks.
String deletedMessage(int subtasks) => switch (subtasks) {
  0 => 'Task apagada',
  1 => 'Task e 1 subtask apagadas',
  _ => 'Task e $subtasks subtasks apagadas',
};

/// Uma task da lista e, se aberta, as subtasks dela embaixo (com recuo).
class _TaskBranch extends StatefulWidget {
  const _TaskBranch({
    super.key,
    required this.repo,
    required this.item,
    required this.depth,
    this.index,
    required this.onToggle,
    required this.onDelete,
    required this.onEdit,
  });

  final TaskRepository repo;
  final TaskItem item;
  final int depth;

  /// Lugar na lista reordenável em que está (nulo = não dá para arrastar).
  final int? index;
  final Future<void> Function(Task task, bool done) onToggle;
  final Future<void> Function(Task task) onDelete;
  final Future<void> Function(Task task) onEdit;

  @override
  State<_TaskBranch> createState() => _TaskBranchState();
}

class _TaskBranchState extends State<_TaskBranch> {
  bool _expanded = false;
  Stream<List<TaskItem>>? _subtasks;

  /// Ordem nova das subtasks enquanto o banco grava (como na lista).
  List<TaskItem>? _order;
  List<TaskItem>? _orderBase;

  Future<void> _reorderSubtasks(List<TaskItem> subs, int from, int to) async {
    final target = to;
    if (target == from) return;
    final list = [...subs]
      ..removeAt(from)
      ..insert(target, subs[from]);
    setState(() {
      _order = list;
      _orderBase = subs;
    });
    await widget.repo.reorder([for (final s in list) s.task.id]);
  }

  void _toggleExpanded() => setState(() {
    _expanded = !_expanded;
    _subtasks ??= widget.repo.watchSubtasks(widget.item.task.id);
  });

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final task = item.task;
    final tile = Dismissible(
      key: ValueKey(task.id),
      direction: DismissDirection.endToStart,
      background: const DeleteSwipeBackground(),
      onDismissed: (_) => widget.onDelete(task),
      child: Padding(
        padding: EdgeInsets.only(
          left: Space.xl * widget.depth,
          bottom: Space.sm,
        ),
        child: TaskTile(
          task: task,
          // Dentro da mãe não precisa repetir o nome dela.
          parentTitle: widget.depth == 0 ? item.parentTitle : null,
          subtasksDone: item.subtasksDone,
          subtasksTotal: item.subtasksTotal,
          expanded: _expanded,
          onExpand: _toggleExpanded,
          onToggle: (done) => widget.onToggle(task, done),
          onTap: () => widget.onEdit(task),
          dragHandle: widget.index == null
              ? null
              : ReorderHandle(index: widget.index!),
        ),
      ),
    );
    // Segurar a task (toque longo) também começa a arrastar.
    final movable = widget.index == null
        ? tile
        : ReorderableDelayedDragStartListener(
            index: widget.index!,
            child: tile,
          );
    if (!_expanded || !item.hasSubtasks) return movable;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        movable,
        StreamBuilder<List<TaskItem>>(
          stream: _subtasks,
          builder: (context, snap) {
            final data = snap.data ?? const <TaskItem>[];
            final subs = identical(data, _orderBase) ? _order! : data;
            Widget sub(int i) => _TaskBranch(
              key: ValueKey(subs[i].task.id),
              repo: widget.repo,
              item: subs[i],
              depth: widget.depth + 1,
              // Subtasks só mudam de ordem onde a mãe também muda.
              index: widget.index == null ? null : i,
              onToggle: widget.onToggle,
              onDelete: widget.onDelete,
              onEdit: widget.onEdit,
            );
            if (widget.index == null) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [for (var i = 0; i < subs.length; i++) sub(i)],
              );
            }
            return ReorderableListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              proxyDecorator: reorderProxy,
              itemCount: subs.length,
              onReorderItem: (from, to) => _reorderSubtasks(subs, from, to),
              itemBuilder: (context, i) => sub(i),
            );
          },
        ),
      ],
    );
  }
}

/// Título de um grupo da lista por tag: bolinha com a cor da tag, nome e
/// quantas tasks tem.
class _TagHeader extends StatelessWidget {
  const _TagHeader({
    required this.tag,
    required this.count,
    this.first = false,
  });

  final Tag? tag;
  final int count;
  final bool first;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tag = this.tag;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        Space.xs,
        first ? Space.xs : Space.lg,
        Space.xs,
        Space.xs,
      ),
      child: Row(
        children: [
          Icon(
            tag == null ? Icons.label_off_outlined : Icons.label,
            size: 18,
            // Cor escolhida pelo usuário para a tag (dado, não cor do tema).
            color: tag == null ? scheme.onSurfaceVariant : Color(tag.color),
          ),
          const SizedBox(width: Space.sm),
          Expanded(
            child: Text(
              tag?.name ?? 'Sem tag',
              style: theme.textTheme.titleSmall,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Text(
            '$count',
            style: theme.textTheme.labelMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// Rótulo pequeno da importância dentro de um grupo da lista por tag.
class _PriorityLabel extends StatelessWidget {
  const _PriorityLabel({required this.priority});

  final TaskPriority priority;

  @override
  Widget build(BuildContext context) {
    return SectionLabel(
      priorityLabel(priority),
      padding: const EdgeInsets.fromLTRB(
        Space.xl,
        Space.xs,
        Space.xs,
        Space.xs,
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.filter});

  final TaskFilter filter;

  @override
  Widget build(BuildContext context) {
    final (icon, title, message) = switch (filter) {
      TaskFilter.hoje => (
        Icons.wb_sunny_outlined,
        'Nada para hoje. Respira!',
        'Escreva embaixo para anotar algo para hoje.',
      ),
      TaskFilter.proximas => (
        Icons.upcoming_outlined,
        'Nenhuma task agendada.',
        'Tasks com data aparecem aqui e na agenda.',
      ),
      TaskFilter.pendentes => (
        Icons.inbox_outlined,
        'Nenhuma task pendente.',
        null,
      ),
      TaskFilter.concluidas => (Icons.done_all, 'Nada concluído ainda.', null),
    };
    return EmptyState(icon: icon, title: title, message: message);
  }
}

/// Barra de criação rápida: digita e Enter. Na aba "Hoje" a task já nasce
/// com a data de hoje. O botão de ajustes abre o editor completo.
class _QuickAddBar extends StatefulWidget {
  const _QuickAddBar({required this.repo});

  final TaskRepository repo;

  @override
  State<_QuickAddBar> createState() => _QuickAddBarState();
}

class _QuickAddBarState extends State<_QuickAddBar> {
  final _controller = TextEditingController();
  final _focus = FocusNode();

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  DateTime? _defaultDue() {
    final tab = DefaultTabController.of(context).index;
    if (TaskFilter.values[tab] != TaskFilter.hoje) return null;
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  Future<void> _add() async {
    final title = _controller.text.trim();
    if (title.isEmpty) return;
    final due = _defaultDue();
    final check = await checkTaskTitle(context, widget.repo, title);
    if (!mounted) return;
    switch (check) {
      case TitleOk():
        await widget.repo.add(title: title, dueAt: due);
      case TitleBack():
        _focus.requestFocus();
        return;
      case TitleOpen(:final task):
        _controller.clear();
        await showTaskEditor(context, widget.repo, task: task);
        return;
    }
    _controller.clear();
    _focus.requestFocus();
  }

  Future<void> _openEditor() async {
    final result = await showTaskEditor(
      context,
      widget.repo,
      initialDue: _defaultDue(),
    );
    if (result == EditorResult.saved) _controller.clear();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            Space.lg,
            Space.md,
            Space.md,
            Space.md,
          ),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  focusNode: _focus,
                  textCapitalization: TextCapitalization.sentences,
                  textInputAction: TextInputAction.done,
                  decoration: InputDecoration(
                    hintText: 'Adicionar task…',
                    prefixIcon: Icon(Icons.add, color: scheme.primary),
                    isDense: true,
                  ),
                  onSubmitted: (_) => _add(),
                ),
              ),
              const SizedBox(width: Space.sm),
              IconButton.filledTonal(
                tooltip: 'Mais detalhes',
                onPressed: _openEditor,
                icon: const Icon(Icons.tune),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
