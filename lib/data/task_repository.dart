import 'package:drift/drift.dart';

import 'database.dart';
import 'tag_repository.dart';

/// Escolhas do lembrete de uma task (minutos antes). `null` = o padrão de
/// Ajustes > Avisos; [noTaskReminder] = não avisar.
const taskReminderOptions = <int?>[
  null,
  noTaskReminder,
  0,
  5,
  15,
  30,
  60,
  120,
  1440,
  2880,
];

/// Texto de uma escolha de lembrete. [hasTime] = a task tem horário (sem
/// horário o aviso sai na hora de "itens do dia todo").
String taskReminderLabel(int? minutes, {bool hasTime = true}) =>
    switch (minutes) {
      null => 'Padrão (Ajustes > Avisos)',
      noTaskReminder => 'Sem lembrete',
      0 => hasTime ? 'Na hora' : 'No dia',
      1440 => '1 dia antes',
      2880 => '2 dias antes',
      final m when !hasTime && m < 1440 => 'No dia',
      final m when m >= 60 => '${m ~/ 60} h antes',
      final m => '$m min antes',
    };

/// Nome de task "limpo" para comparar: sem diferença de maiúsculas,
/// acentos, pontuação e espaços extras ("  Lavar a LOUÇA!" = "lavar a louca").
String normalizeTaskTitle(String title) {
  final buf = StringBuffer();
  var space = false;
  for (final rune in title.toLowerCase().runes) {
    final ch = _foldAccent(String.fromCharCode(rune));
    if (_wordChar.hasMatch(ch)) {
      if (space && buf.isNotEmpty) buf.write(' ');
      space = false;
      buf.write(ch);
    } else {
      space = true;
    }
  }
  return buf.toString();
}

/// Letra ou número de qualquer escrita (pontuação e emoji viram espaço).
final _wordChar = RegExp(r'[\p{L}\p{N}]', unicode: true);

const _accentMap = {
  'á': 'a',
  'à': 'a',
  'â': 'a',
  'ã': 'a',
  'ä': 'a',
  'å': 'a',
  'é': 'e',
  'è': 'e',
  'ê': 'e',
  'ë': 'e',
  'í': 'i',
  'ì': 'i',
  'î': 'i',
  'ï': 'i',
  'ó': 'o',
  'ò': 'o',
  'ô': 'o',
  'õ': 'o',
  'ö': 'o',
  'ú': 'u',
  'ù': 'u',
  'û': 'u',
  'ü': 'u',
  'ç': 'c',
  'ñ': 'n',
  'ý': 'y',
  'ÿ': 'y',
};

String _foldAccent(String ch) => _accentMap[ch] ?? ch;

/// Quão perto dois nomes de task estão.
enum TitleMatch {
  /// Iguais depois de [normalizeTaskTitle].
  same,

  /// Diferem por uma letra só (erro de digitação, plural com "s"). Não vale
  /// para números ("Aula 1" e "Aula 2" são tasks diferentes) nem para
  /// nomes curtos, onde uma letra muda a palavra.
  similar,
}

/// Compara dois nomes já normalizados. `null` = diferentes.
TitleMatch? compareTaskTitles(String a, String b) {
  if (a.isEmpty || b.isEmpty) return null;
  if (a == b) return TitleMatch.same;
  final x = a.runes.toList();
  final y = b.runes.toList();
  if (x.length < 6 || y.length < 6) return null;
  bool letter(int r) =>
      r != 0x20 &&
      !RegExp(r'\p{N}', unicode: true).hasMatch(String.fromCharCode(r));
  if (x.length == y.length) {
    var diff = -1;
    for (var i = 0; i < x.length; i++) {
      if (x[i] == y[i]) continue;
      if (diff >= 0) return null;
      diff = i;
    }
    return letter(x[diff]) && letter(y[diff]) ? TitleMatch.similar : null;
  }
  final (long, short) = x.length > y.length ? (x, y) : (y, x);
  if (long.length - short.length != 1) return null;
  var i = 0;
  while (i < short.length && long[i] == short[i]) {
    i++;
  }
  // A letra a mais está em long[i]; o resto precisa ser igual.
  for (var j = i; j < short.length; j++) {
    if (long[j + 1] != short[j]) return null;
  }
  return letter(long[i]) ? TitleMatch.similar : null;
}

/// Uma task já cadastrada com nome igual ou parecido.
class TitleClash {
  const TitleClash(this.task, this.match);
  final Task task;
  final TitleMatch match;
}

/// Filtros das abas da task list.
enum TaskFilter {
  /// Pendentes de hoje e as sem data (são "gerais", valem para qualquer
  /// dia). As de dias anteriores não entram: rotina atrasada pula sozinha
  /// para a próxima data ([TaskRepository.rollOverdueRoutines]) e task
  /// avulsa atrasada fica só em "Todas", marcada como atrasada.
  hoje('Hoje'),

  /// Pendentes com data depois de hoje.
  proximas('Próximas'),

  /// Todas as pendentes, com ou sem data.
  pendentes('Todas'),

  /// Concluídas, as mais recentes primeiro.
  concluidas('Feitas');

  const TaskFilter(this.label);
  final String label;
}

DateTime _endOfDay(DateTime d) => DateTime(d.year, d.month, d.day + 1);

/// Uma task com o que a lista mostra junto: de qual task ela é subtask e o
/// progresso das subtasks dela.
class TaskItem {
  const TaskItem(
    this.task, {
    this.parentTitle,
    this.subtasksDone = 0,
    this.subtasksTotal = 0,
  });

  final Task task;

  /// Título da task "mãe" (nulo se não for subtask).
  final String? parentTitle;

  /// Subtasks diretas feitas / no total.
  final int subtasksDone;
  final int subtasksTotal;

  bool get hasSubtasks => subtasksTotal > 0;
}

/// Um grupo da lista organizada por tag: a tag (nula = "Sem tag") e as
/// tasks dela, das mais importantes para as menos.
class TaskTagGroup {
  const TaskTagGroup(this.tag, this.items);

  final Tag? tag;
  final List<TaskItem> items;
}

/// Nome da importância mostrado na lista por tag.
String priorityLabel(TaskPriority p) => switch (p) {
  TaskPriority.alta => 'Importante',
  TaskPriority.normal => 'Meio importante',
  TaskPriority.baixa => 'Não importante',
};

/// Retrato leve de todas as tasks: títulos, quem está pendente e quantas
/// subtasks cada uma tem.
class _Family {
  _Family(List<Task> all) {
    for (final t in all) {
      titles[t.id] = t.title;
      if (t.completedAt == null) pending.add(t.id);
      final p = t.parentId;
      if (p != null) {
        total[p] = (total[p] ?? 0) + 1;
        if (t.completedAt != null) done[p] = (done[p] ?? 0) + 1;
      }
    }
  }

  final titles = <int, String>{};
  final pending = <int>{};
  final total = <int, int>{};
  final done = <int, int>{};

  TaskItem item(Task t) => TaskItem(
    t,
    parentTitle: t.parentId == null ? null : titles[t.parentId],
    subtasksDone: done[t.id] ?? 0,
    subtasksTotal: total[t.id] ?? 0,
  );
}

/// Único ponto de acesso às tasks. As telas não falam com o banco direto.
class TaskRepository {
  TaskRepository(this._db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _clock;

  /// Ajuste (só neste aparelho): mostrar a lista organizada por tag.
  static const groupByTagKey = 'tasks.agruparPorTag';

  /// Se a lista de tasks está organizada por tag (desligado por padrão).
  Stream<bool> watchGroupByTag() =>
      (_db.select(_db.settings)..where((s) => s.key.equals(groupByTagKey)))
          .watchSingleOrNull()
          .map((s) => s?.value == '1');

  Future<void> setGroupByTag(bool on) =>
      _db.setSetting(groupByTagKey, on ? '1' : null);

  /// Subtasks apagadas junto com cada task (para o "Desfazer" trazer tudo).
  final _deletedWith = <int, List<Task>>{};

  Stream<List<Task>> watch(TaskFilter filter) {
    final q = _db.select(_db.tasks);
    if (filter == TaskFilter.concluidas) {
      q.where((t) => t.completedAt.isNotNull());
      q.orderBy([(t) => OrderingTerm.desc(t.completedAt)]);
      return q.watch();
    }
    q.where((t) => t.completedAt.isNull());
    // O filtro é feito aqui (e não no SQL) para valer o dia de agora a cada
    // mudança, e para saber quem está pausado ou dentro de outra task.
    return q.watch().map((pending) {
      final now = _clock();
      return sortPending(filterPending(pending, filter, now), now);
    });
  }

  /// Escolhe, entre as tasks pendentes, as de uma aba.
  ///
  /// - Rotina pausada (e as subtasks dela) só aparece em "Todas".
  /// - Sem data entra em "Hoje", menos a subtask sem data de uma mãe
  ///   pendente (ela já aparece dentro da mãe).
  static List<Task> filterPending(
    List<Task> pending,
    TaskFilter filter,
    DateTime now,
  ) {
    if (filter == TaskFilter.pendentes || filter == TaskFilter.concluidas) {
      return pending;
    }
    final today = DateTime(now.year, now.month, now.day);
    final endOfToday = _endOfDay(now);
    final byId = {for (final t in pending) t.id: t};
    final paused = <int, bool>{};
    bool isPaused(Task t) => paused[t.id] ??= () {
      if (t.recurrence?.paused ?? false) return true;
      paused[t.id] = false; // evita laço se a família tiver ciclo
      final parent = byId[t.parentId];
      return parent != null && isPaused(parent);
    }();

    return [
      for (final t in pending)
        if (!isPaused(t))
          if (switch (filter) {
            TaskFilter.hoje =>
              t.dueAt == null
                  ? !byId.containsKey(t.parentId)
                  : !t.dueAt!.isBefore(today) && t.dueAt!.isBefore(endOfToday),
            _ => t.dueAt != null && !t.dueAt!.isBefore(endOfToday),
          })
            t,
    ];
  }

  /// Grupo em que a ordem à mão vale: o dia da task, com as atrasadas
  /// juntas com as de hoje (é tudo "para fazer hoje"). Sem data = nulo.
  static DateTime? orderGroup(Task t, DateTime now) {
    final due = t.dueAt;
    if (due == null) return null;
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(due.year, due.month, due.day);
    return day.isBefore(today) ? today : day;
  }

  /// Ordem das tasks pendentes: por dia (sem data no fim); dentro do dia,
  /// primeiro as que têm ordem escolhida à mão, depois pela hora,
  /// prioridade e criação.
  static List<Task> sortPending(List<Task> tasks, DateTime now) {
    int cmp(Task a, Task b) {
      final ga = orderGroup(a, now), gb = orderGroup(b, now);
      if (ga != gb) {
        if (ga == null) return 1;
        if (gb == null) return -1;
        return ga.compareTo(gb);
      }
      final byPosition = _comparePosition(a, b);
      if (byPosition != 0) return byPosition;
      final da = a.dueAt, db = b.dueAt;
      if (da != null && db != null && da != db) return da.compareTo(db);
      if (a.priority != b.priority) {
        return b.priority.index.compareTo(a.priority.index);
      }
      final c = a.createdAt.compareTo(b.createdAt);
      return c != 0 ? c : a.id.compareTo(b.id);
    }

    return [...tasks]..sort(cmp);
  }

  /// Com ordem à mão primeiro (menor número antes); sem ordem empata.
  static int _comparePosition(Task a, Task b) {
    final pa = a.position, pb = b.position;
    if (pa == null && pb == null) return 0;
    if (pa == null) return 1;
    if (pb == null) return -1;
    return pa.compareTo(pb);
  }

  /// Grava a ordem escolhida à mão: [orderedIds] são as tasks de um mesmo
  /// grupo (mesmo dia, ou subtasks da mesma mãe) já na ordem nova. Só as
  /// que mudaram de número ganham `updatedAt` novo (para sincronizar).
  Future<void> reorder(List<int> orderedIds) => _db.transaction(() async {
    final now = _clock();
    for (final (i, id) in orderedIds.indexed) {
      final pos = i + 1.0;
      await (_db.update(_db.tasks)..where(
            (t) =>
                t.id.equals(id) &
                (t.position.isNull() | t.position.equals(pos).not()),
          ))
          .write(TasksCompanion(position: Value(pos), updatedAt: Value(now)));
    }
  });

  /// Como [watch], com o progresso das subtasks e o nome da task "mãe".
  ///
  /// Nas abas "Todas" e "Feitas" a subtask aparece dentro da mãe, não solta
  /// na lista (só sai sozinha se estiver num estado diferente do da mãe).
  /// Em "Hoje" e "Próximas" ela aparece sozinha quando a data dela combina
  /// e a mãe não está na mesma aba, com o nome da mãe embaixo.
  Stream<List<TaskItem>> watchItems(TaskFilter filter) =>
      watch(filter).asyncMap((tasks) async {
        final family = _Family(await _db.select(_db.tasks).get());
        final shown = {for (final t in tasks) t.id};
        bool insideParent(Task t) {
          final p = t.parentId;
          if (p == null || !family.titles.containsKey(p)) return false;
          return switch (filter) {
            TaskFilter.pendentes => family.pending.contains(p),
            TaskFilter.concluidas => !family.pending.contains(p),
            // A mãe está na mesma aba: a subtask aparece dentro dela.
            _ => shown.contains(p),
          };
        }

        return [
          for (final t in tasks)
            if (!insideParent(t)) family.item(t),
        ];
      });

  /// A mesma lista de [watchItems], organizada por tag (ver [groupByTag]).
  /// Acompanha também mudanças nas tags e nas ligações das tasks.
  Stream<List<TaskTagGroup>> watchByTag(TaskFilter filter) {
    Future<List<TaskTagGroup>> load() async {
      final items = await watchItems(filter).first;
      final ids = {for (final i in items) i.task.id};
      final rows = await _db.select(_db.taskTags).join([
        innerJoin(_db.tags, _db.tags.id.equalsExp(_db.taskTags.tagId)),
      ]).get();
      final tagsOf = <int, List<Tag>>{};
      for (final r in rows) {
        final link = r.readTable(_db.taskTags);
        if (!ids.contains(link.taskId)) continue;
        (tagsOf[link.taskId] ??= []).add(r.readTable(_db.tags));
      }
      return groupByTag(items, tagsOf);
    }

    // Carrega agora e de novo a cada mudança em tasks, tags ou ligações.
    final changes = Stream<void>.multi((c) {
      c.add(null);
      final sub = _db
          .tableUpdates(
            TableUpdateQuery.onAllTables([_db.tasks, _db.taskTags, _db.tags]),
          )
          .listen((_) => c.add(null));
      c.onCancel = sub.cancel;
    });
    return changes.asyncMap((_) => load());
  }

  /// Junta as tasks por tag. Cada tag é um grupo próprio (mesmo que duas
  /// tenham nomes parecidos), em ordem alfabética; cada task aparece uma vez
  /// só (task tem no máximo uma tag; se ainda houver várias, vale
  /// [TagRepository.pickTaskTag]); sem tag vai para "Sem tag", no fim.
  /// Dentro do grupo: importante, meio importante, não importante; empate
  /// mantém a ordem da lista normal. Tag sem task da aba não aparece.
  static List<TaskTagGroup> groupByTag(
    List<TaskItem> items,
    Map<int, List<Tag>> tagsOf,
  ) {
    final tags = <int, Tag>{};
    final byTag = <int, List<TaskItem>>{};
    final untagged = <TaskItem>[];
    for (final item in items) {
      final t = TagRepository.pickTaskTag(tagsOf[item.task.id] ?? const []);
      if (t == null) {
        untagged.add(item);
        continue;
      }
      tags[t.id] = t;
      (byTag[t.id] ??= []).add(item);
    }

    List<TaskItem> byImportance(List<TaskItem> list) {
      final order = {for (final (i, item) in list.indexed) item.task.id: i};
      return [...list]..sort((a, b) {
        final c = b.task.priority.index.compareTo(a.task.priority.index);
        return c != 0 ? c : order[a.task.id]!.compareTo(order[b.task.id]!);
      });
    }

    final sortedTags = tags.values.toList()
      ..sort((a, b) {
        final c = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        return c != 0 ? c : a.id.compareTo(b.id);
      });
    return [
      for (final t in sortedTags) TaskTagGroup(t, byImportance(byTag[t.id]!)),
      if (untagged.isNotEmpty) TaskTagGroup(null, byImportance(untagged)),
    ];
  }

  /// Ordem das subtasks: a escolhida à mão primeiro, depois a de criação.
  static final _subtaskOrder = <OrderClauseGenerator<$TasksTable>>[
    (t) => OrderingTerm.asc(t.position.isNull()),
    (t) => OrderingTerm.asc(t.position),
    (t) => OrderingTerm.asc(t.createdAt),
    (t) => OrderingTerm.asc(t.id),
  ];

  /// Subtasks diretas de uma task, na ordem escolhida (ou de criação).
  Stream<List<TaskItem>> watchSubtasks(int parentId) =>
      (_db.select(_db.tasks)
            ..where((t) => t.parentId.equals(parentId))
            ..orderBy(_subtaskOrder))
          .watch()
          .asyncMap((tasks) async {
            final family = _Family(await _db.select(_db.tasks).get());
            return [for (final t in tasks) family.item(t)];
          });

  /// Subtasks diretas de uma task.
  Future<List<Task>> subtasksOf(int parentId) =>
      (_db.select(_db.tasks)
            ..where((t) => t.parentId.equals(parentId))
            ..orderBy(_subtaskOrder))
          .get();

  /// Quantas tasks aparecem na aba "Hoje".
  Stream<int> watchTodayCount() =>
      watchItems(TaskFilter.hoje).map((items) => items.length);

  Future<Task?> getById(int id) =>
      (_db.select(_db.tasks)..where((t) => t.id.equals(id))).getSingleOrNull();

  /// Acompanha uma task (some com `null` se for apagada).
  Stream<Task?> watchById(int id) => (_db.select(
    _db.tasks,
  )..where((t) => t.id.equals(id))).watchSingleOrNull();

  /// Soma um bloco de foco (pomodoro) feito na task. Atualiza o `updatedAt`
  /// para a contagem chegar aos outros aparelhos.
  Future<void> addCompletedPomodoro(int id) => _db.transaction(() async {
    final task = await getById(id);
    if (task == null) return;
    await (_db.update(_db.tasks)..where((t) => t.id.equals(id))).write(
      TasksCompanion(
        completedPomodoros: Value(task.completedPomodoros + 1),
        updatedAt: Value(_clock()),
      ),
    );
  });

  /// Tasks pendentes com nome igual ou parecido com [title] (ver
  /// [compareTaskTitles]), as iguais primeiro. Feitas não contam: são
  /// histórico (cada dia concluído de uma rotina fica lá com o mesmo nome).
  /// [exceptId] é a própria task, ao renomear.
  Future<List<TitleClash>> findTitleClashes(
    String title, {
    int? exceptId,
  }) async {
    final wanted = normalizeTaskTitle(title);
    if (wanted.isEmpty) return const [];
    final pending = await (_db.select(
      _db.tasks,
    )..where((t) => t.completedAt.isNull())).get();
    final found = <TitleClash>[];
    for (final t in pending) {
      if (t.id == exceptId) continue;
      final match = compareTaskTitles(wanted, normalizeTaskTitle(t.title));
      if (match != null) found.add(TitleClash(t, match));
    }
    found.sort((a, b) {
      final byMatch = a.match.index.compareTo(b.match.index);
      return byMatch != 0 ? byMatch : a.task.id.compareTo(b.task.id);
    });
    return found;
  }

  Future<int> add({
    required String title,
    String? notes,
    TaskPriority priority = TaskPriority.normal,
    DateTime? dueAt,
    bool dueHasTime = false,
    int? durationMinutes,
    int? reminderMinutes,
    int estimatedPomodoros = 0,
    String? pomodoroTimes,
    Recurrence? recurrence,
    int? parentId,
  }) {
    final now = _clock();
    return _db
        .into(_db.tasks)
        .insert(
          TasksCompanion.insert(
            title: title.trim(),
            notes: Value(_blankToNull(notes)),
            priority: Value(priority),
            dueAt: Value(_normalizeDue(dueAt, dueHasTime)),
            dueHasTime: Value(dueAt != null && dueHasTime),
            // Hora de fim só faz sentido com hora de começo.
            durationMinutes: Value(
              dueAt != null && dueHasTime ? durationMinutes : null,
            ),
            // Lembrete só faz sentido com data.
            reminderMinutes: Value(dueAt == null ? null : reminderMinutes),
            estimatedPomodoros: Value(estimatedPomodoros),
            pomodoroTimes: Value(pomodoroTimes),
            // Rotina só faz sentido com data.
            recurrence: Value(dueAt == null ? null : recurrence),
            parentId: Value(parentId),
            createdAt: Value(now),
            updatedAt: Value(now),
          ),
        );
  }

  Future<void> save(Task task) {
    final fixed = task.copyWith(
      title: task.title.trim(),
      notes: Value(_blankToNull(task.notes)),
      dueAt: Value(_normalizeDue(task.dueAt, task.dueHasTime)),
      dueHasTime: task.dueAt != null && task.dueHasTime,
      durationMinutes: Value(
        task.dueAt != null && task.dueHasTime ? task.durationMinutes : null,
      ),
      reminderMinutes: Value(task.dueAt == null ? null : task.reminderMinutes),
      recurrence: Value(task.dueAt == null ? null : task.recurrence),
      updatedAt: _clock(),
    );
    return _db.update(_db.tasks).replace(fixed);
  }

  /// Marca como feita/pendente.
  ///
  /// Subtasks: concluir a task conclui junto as subtasks que faltavam (com
  /// a mesma hora); desmarcar volta só essas, as que já estavam feitas antes
  /// continuam feitas.
  ///
  /// Task de rotina: ao concluir, nasce uma nova task pendente na próxima
  /// data da regra (a concluída fica no histórico), com cópias pendentes das
  /// subtasks. Ao desmarcar, essa próxima (e as subtasks dela) é removida se
  /// ainda estiver pendente, para não duplicar.
  Future<void> setDone(int id, bool done) {
    final now = _clock();
    return _db.transaction(() async {
      final task = await getById(id);
      if (task == null) return;
      if ((task.completedAt != null) == done) return;

      await (_db.update(_db.tasks)..where((t) => t.id.equals(id))).write(
        TasksCompanion(
          completedAt: Value(done ? now : null),
          updatedAt: Value(now),
        ),
      );
      if (done) {
        await _completeSubtasks(id, now, {id});
      } else {
        await _reopenSubtasks(id, task.completedAt!, now, {id});
      }

      final rule = task.recurrence;
      final due = task.dueAt;
      if (rule == null || due == null) return;

      if (done) {
        final already = await (_db.select(
          _db.tasks,
        )..where((t) => t.repeatedFromId.equals(id))).get();
        if (already.isNotEmpty) return;
        final next = rule.nextAfter(due, due);
        if (next == null) return;
        final nextSyncId = deriveSyncId(task.syncId, 'next');
        final stamp = await _db.unmarkDeleted(nextSyncId, now);
        final nextId = await _db
            .into(_db.tasks)
            .insert(
              TasksCompanion.insert(
                syncId: Value(nextSyncId),
                title: task.title,
                notes: Value(task.notes),
                priority: Value(task.priority),
                dueAt: Value(next),
                dueHasTime: Value(task.dueHasTime),
                durationMinutes: Value(task.durationMinutes),
                reminderMinutes: Value(task.reminderMinutes),
                estimatedPomodoros: Value(task.estimatedPomodoros),
                pomodoroTimes: Value(task.pomodoroTimes),
                recurrence: Value(rule),
                repeatedFromId: Value(id),
                parentId: Value(task.parentId),
                // A próxima fica no mesmo lugar da lista.
                position: Value(task.position),
                createdAt: Value(now),
                updatedAt: Value(stamp),
              ),
            );
        await _copySubtasks(
          from: id,
          toId: nextId,
          toSyncId: nextSyncId,
          shiftDays: _daysBetween(due, next),
          now: now,
          seen: {id},
        );
      } else {
        final spawned =
            await (_db.select(_db.tasks)..where(
                  (t) => t.repeatedFromId.equals(id) & t.completedAt.isNull(),
                ))
                .get();
        for (final s in spawned) {
          await _deleteTree(s, now);
        }
      }
    });
  }

  /// Conclui (com a hora [now]) as subtasks pendentes, em todos os níveis.
  /// Aqui a rotina de uma subtask não gera a próxima: quem segue é a mãe.
  Future<void> _completeSubtasks(
    int parentId,
    DateTime now,
    Set<int> seen,
  ) async {
    for (final child in await subtasksOf(parentId)) {
      if (!seen.add(child.id)) continue;
      if (child.completedAt == null) {
        await (_db.update(
          _db.tasks,
        )..where((t) => t.id.equals(child.id))).write(
          TasksCompanion(completedAt: Value(now), updatedAt: Value(now)),
        );
      }
      await _completeSubtasks(child.id, now, seen);
    }
  }

  /// Desfaz [_completeSubtasks]: volta só as concluídas junto com a mãe
  /// (mesma hora de conclusão).
  Future<void> _reopenSubtasks(
    int parentId,
    DateTime completedAt,
    DateTime now,
    Set<int> seen,
  ) async {
    for (final child in await subtasksOf(parentId)) {
      if (!seen.add(child.id)) continue;
      if (child.completedAt != completedAt) continue;
      await (_db.update(_db.tasks)..where((t) => t.id.equals(child.id))).write(
        TasksCompanion(completedAt: const Value(null), updatedAt: Value(now)),
      );
      await _reopenSubtasks(child.id, completedAt, now, seen);
    }
  }

  /// Copia as subtasks de [from] (pendentes, sem pomodoros feitos) para a
  /// próxima ocorrência [toId] de uma rotina, com as datas andando junto.
  /// Os códigos de sincronização são previsíveis, como o da própria rotina.
  Future<void> _copySubtasks({
    required int from,
    required int toId,
    required String toSyncId,
    required int shiftDays,
    required DateTime now,
    required Set<int> seen,
  }) async {
    for (final child in await subtasksOf(from)) {
      if (!seen.add(child.id)) continue;
      // Subtask com rotina própria que já gerou a próxima: a próxima
      // (irmã dela) é que vai para a cópia.
      final superseded = await (_db.select(
        _db.tasks,
      )..where((t) => t.repeatedFromId.equals(child.id))).get();
      if (superseded.isNotEmpty) continue;
      final syncId = deriveSyncId(child.syncId, 'sub:$toSyncId');
      final exists = await (_db.select(
        _db.tasks,
      )..where((t) => t.syncId.equals(syncId))).getSingleOrNull();
      if (exists != null) continue;
      final stamp = await _db.unmarkDeleted(syncId, now);
      final due = child.dueAt;
      final newId = await _db
          .into(_db.tasks)
          .insert(
            TasksCompanion.insert(
              syncId: Value(syncId),
              title: child.title,
              notes: Value(child.notes),
              priority: Value(child.priority),
              dueAt: Value(
                due == null
                    ? null
                    : DateTime(
                        due.year,
                        due.month,
                        due.day + shiftDays,
                        due.hour,
                        due.minute,
                      ),
              ),
              dueHasTime: Value(child.dueHasTime),
              durationMinutes: Value(child.durationMinutes),
              reminderMinutes: Value(child.reminderMinutes),
              estimatedPomodoros: Value(child.estimatedPomodoros),
              pomodoroTimes: Value(child.pomodoroTimes),
              recurrence: Value(child.recurrence),
              parentId: Value(toId),
              position: Value(child.position),
              createdAt: Value(child.createdAt),
              updatedAt: Value(stamp),
            ),
          );
      await _copySubtasks(
        from: child.id,
        toId: newId,
        toSyncId: syncId,
        shiftDays: shiftDays,
        now: now,
        seen: seen,
      );
    }
  }

  static int _daysBetween(DateTime a, DateTime b) => DateTime.utc(
    b.year,
    b.month,
    b.day,
  ).difference(DateTime.utc(a.year, a.month, a.day)).inDays;

  /// Tasks com data em `[from, to)`, mais as tasks de rotina pendentes que
  /// começam antes de `to` (as próximas ocorrências delas aparecem na agenda).
  /// Rotina pausada (e as subtasks pendentes dela) fica de fora: não
  /// aparece na agenda nem avisa.
  Future<List<Task>> between(DateTime from, DateTime to) async {
    final q = _db.select(_db.tasks)
      ..where(
        (t) =>
            (t.dueAt.isBiggerOrEqualValue(from) &
                t.dueAt.isSmallerThanValue(to)) |
            (t.recurrence.isNotNull() &
                t.completedAt.isNull() &
                t.dueAt.isSmallerThanValue(to)),
      )
      ..orderBy([(t) => OrderingTerm.asc(t.dueAt)]);
    final found = await q.get();
    final pausedIds = await _pausedIds();
    return [
      for (final t in found)
        if (t.completedAt != null || !pausedIds.contains(t.id)) t,
    ];
  }

  /// Tasks pendentes com a rotina pausada, mais as subtasks delas.
  Future<Set<int>> _pausedIds() async {
    final pending = await (_db.select(
      _db.tasks,
    )..where((t) => t.completedAt.isNull())).get();
    final byId = {for (final t in pending) t.id: t};
    final paused = <int>{};
    for (final t in pending) {
      final seen = <int>{};
      for (Task? c = t; c != null && seen.add(c.id); c = byId[c.parentId]) {
        if (c.recurrence?.paused ?? false) {
          paused.add(t.id);
          break;
        }
      }
    }
    return paused;
  }

  /// "Reseta" as tasks de rotina atrasadas: a que ficou para trás num dia
  /// que já passou pula para a próxima data da regra a partir de hoje (o
  /// dia perdido não vira pendência). As subtasks andam junto e as que
  /// estavam marcadas voltam a ficar pendentes, como numa ocorrência nova.
  ///
  /// Rotina pausada não anda (ao voltar a ativar, ela pula). Rotina que
  /// já acabou ("até" no passado) fica como está, atrasada.
  /// Devolve quantas tasks andaram.
  Future<int> rollOverdueRoutines() => _db.transaction(() async {
    final now = _clock();
    final today = DateTime(now.year, now.month, now.day);
    final overdue =
        await (_db.select(_db.tasks)..where(
              (t) =>
                  t.completedAt.isNull() &
                  t.recurrence.isNotNull() &
                  t.dueAt.isSmallerThanValue(today),
            ))
            .get();
    if (overdue.isEmpty) return 0;
    // Mães antes das filhas: a mãe que anda leva as subtasks junto.
    final all = {for (final t in await _db.select(_db.tasks).get()) t.id: t};
    int depth(Task t) {
      var d = 0;
      final seen = <int>{t.id};
      for (
        var p = all[t.parentId];
        p != null && seen.add(p.id);
        p = all[p.parentId]
      ) {
        d++;
      }
      return d;
    }

    overdue.sort((a, b) => depth(a).compareTo(depth(b)));
    final pausedIds = await _pausedIds();
    var rolled = 0;
    for (final stale in overdue) {
      // Relê: pode ter andado junto com a mãe.
      final t = await getById(stale.id);
      final rule = t?.recurrence;
      final due = t?.dueAt;
      if (t == null || rule == null || due == null) continue;
      if (t.completedAt != null || !due.isBefore(today)) continue;
      if (pausedIds.contains(t.id)) continue;
      final next = rule.firstFrom(due, today);
      if (next == null) continue;
      await (_db.update(_db.tasks)..where((r) => r.id.equals(t.id))).write(
        TasksCompanion(dueAt: Value(next), updatedAt: Value(now)),
      );
      await _resetSubtasks(t.id, _daysBetween(due, next), now, {t.id});
      rolled++;
    }
    return rolled;
  });

  /// Subtasks de uma rotina que pulou de data: as datas andam [shiftDays]
  /// e as marcadas voltam a pendentes (menos a subtask de rotina própria
  /// que já gerou a próxima, para não duplicar).
  Future<void> _resetSubtasks(
    int parentId,
    int shiftDays,
    DateTime now,
    Set<int> seen,
  ) async {
    for (final child in await subtasksOf(parentId)) {
      if (!seen.add(child.id)) continue;
      final due = child.dueAt;
      var reopen = child.completedAt != null;
      if (reopen) {
        final spawned = await (_db.select(
          _db.tasks,
        )..where((t) => t.repeatedFromId.equals(child.id))).get();
        reopen = spawned.isEmpty;
      }
      await (_db.update(_db.tasks)..where((t) => t.id.equals(child.id))).write(
        TasksCompanion(
          dueAt: due == null
              ? const Value.absent()
              : Value(
                  DateTime(
                    due.year,
                    due.month,
                    due.day + shiftDays,
                    due.hour,
                    due.minute,
                  ),
                ),
          completedAt: reopen ? const Value(null) : const Value.absent(),
          updatedAt: Value(now),
        ),
      );
      await _resetSubtasks(child.id, shiftDays, now, seen);
    }
  }

  /// Apaga a task e todas as subtasks dela. Devolve quantas subtasks
  /// foram junto. O [restore] da task traz as subtasks de volta.
  Future<int> delete(int id) => _db.transaction(() async {
    final task = await getById(id);
    if (task == null) return 0;
    final removed = await _deleteTree(task, _clock());
    _deletedWith[id] = removed.skip(1).toList();
    return removed.length - 1;
  });

  /// Apaga a task e as subtasks (todos os níveis), cada uma com a sua marca
  /// de apagado. Devolve tudo o que saiu, a task primeiro.
  Future<List<Task>> _deleteTree(Task task, DateTime now) async {
    final removed = <Task>[];
    final seen = <int>{};
    Future<void> walk(Task t) async {
      if (!seen.add(t.id)) return;
      removed.add(t);
      for (final child in await subtasksOf(t.id)) {
        await walk(child);
      }
    }

    await walk(task);
    for (final t in removed) {
      await _deleteRow(t, now);
    }
    return removed;
  }

  /// Apaga e deixa a marca de apagado para a sincronização.
  Future<void> _deleteRow(Task task, DateTime now) async {
    await (_db.delete(_db.tasks)..where((t) => t.id.equals(task.id))).go();
    await _db.markDeleted(
      task.syncId,
      'task',
      task.updatedAt.isAfter(now) ? task.updatedAt : now,
    );
  }

  /// Recoloca uma task apagada (para o "Desfazer"), com as subtasks que
  /// foram apagadas junto.
  Future<void> restore(Task task) => _db.transaction(() async {
    final now = _clock();
    for (final t in [task, ...?_deletedWith.remove(task.id)]) {
      final stamp = await _db.unmarkDeleted(t.syncId, now);
      await _db
          .into(_db.tasks)
          .insert(
            t.copyWith(updatedAt: stamp),
            mode: InsertMode.insertOrReplace,
          );
    }
  });

  static String? _blankToNull(String? s) =>
      (s == null || s.trim().isEmpty) ? null : s.trim();

  /// Sem horário, guarda a data à meia-noite para comparar só o dia.
  static DateTime? _normalizeDue(DateTime? dueAt, bool hasTime) {
    if (dueAt == null || hasTime) return dueAt;
    return DateTime(dueAt.year, dueAt.month, dueAt.day);
  }
}
