import 'package:material_ui/material_ui.dart';

import '../../data/database.dart';
import '../../data/task_repository.dart';
import '../../ui/app_theme.dart';
import 'due_label.dart';

/// O que fazer depois de conferir o nome de uma task.
sealed class TitleCheck {
  const TitleCheck();
}

/// Nenhum nome parecido, ou o usuário escolheu criar/salvar mesmo assim.
class TitleOk extends TitleCheck {
  const TitleOk();
}

/// O usuário voltou para mexer no nome.
class TitleBack extends TitleCheck {
  const TitleBack();
}

/// O usuário quer abrir a task que já existe.
class TitleOpen extends TitleCheck {
  const TitleOpen(this.task);
  final Task task;
}

/// Confere se já existe task pendente com nome igual ou parecido com
/// [title] e, se existir, pergunta o que fazer. [exceptId] é a própria
/// task, ao renomear (aí o botão diz "Salvar mesmo assim").
Future<TitleCheck> checkTaskTitle(
  BuildContext context,
  TaskRepository repo,
  String title, {
  int? exceptId,
}) async {
  final clashes = await repo.findTitleClashes(title, exceptId: exceptId);
  if (clashes.isEmpty || !context.mounted) return const TitleOk();
  final result = await showDialog<TitleCheck>(
    context: context,
    builder: (_) => TitleClashDialog(
      title: title.trim(),
      clashes: clashes,
      renaming: exceptId != null,
    ),
  );
  return result ?? const TitleBack();
}

class TitleClashDialog extends StatelessWidget {
  const TitleClashDialog({
    super.key,
    required this.title,
    required this.clashes,
    this.renaming = false,
  });

  final String title;
  final List<TitleClash> clashes;
  final bool renaming;

  /// Mais que isso só enche a tela.
  static const _maxShown = 4;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final same = clashes.first.match == TitleMatch.same;
    final shown = clashes.take(_maxShown).toList();
    final now = DateTime.now();
    return AlertDialog(
      icon: const Icon(Icons.content_copy_outlined),
      title: Text(
        same
            ? 'Já existe uma task com esse nome'
            : 'Já existe uma task parecida',
      ),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Toque numa delas para abrir, em vez de criar outra igual.',
              style: theme.textTheme.bodyMedium?.copyWith(color: muted),
            ),
            const SizedBox(height: Space.sm),
            for (final c in shown)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  c.match == TitleMatch.same
                      ? Icons.drag_handle
                      : Icons.compare_arrows,
                  color: theme.colorScheme.primary,
                ),
                title: Text(c.task.title),
                subtitle: Text(
                  _details(c, now),
                  style: TextStyle(color: muted),
                ),
                trailing: const Icon(Icons.open_in_new, size: 20),
                onTap: () => Navigator.pop(context, TitleOpen(c.task)),
              ),
            if (clashes.length > shown.length)
              Text(
                'e mais ${clashes.length - shown.length}',
                style: theme.textTheme.bodySmall?.copyWith(color: muted),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, const TitleBack()),
          child: const Text('Voltar'),
        ),
        FilledButton.tonal(
          onPressed: () => Navigator.pop(context, const TitleOk()),
          child: Text(renaming ? 'Salvar mesmo assim' : 'Criar mesmo assim'),
        ),
      ],
    );
  }

  static String _details(TitleClash c, DateTime now) {
    final parts = <String>[
      c.match == TitleMatch.same ? 'Mesmo nome' : 'Nome parecido',
      if (c.task.dueAt == null) 'Sem data' else dueLabel(c.task, now),
      if (c.task.parentId != null) 'Subtask',
      if (c.task.recurrence != null) 'Rotina',
    ];
    return parts.join(' · ');
  }
}
