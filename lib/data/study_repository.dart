import 'package:drift/drift.dart';

import 'database.dart';
import 'task_repository.dart';

/// Um bloco do quadro de horários junto com a matéria dele.
class StudySlot {
  const StudySlot(this.block, this.subject);

  final StudyBlock block;
  final StudySubject subject;

  int get minutes => block.endMinute - block.startMinute;
  bool get isBreak => subject.isBreak;
}

/// O quadro de horários e o que já foi estudado no intervalo pedido.
class StudyPlan {
  StudyPlan({
    required this.subjects,
    required this.slots,
    this.done = const {},
  });

  final List<StudySubject> subjects;

  /// Todos os blocos, por dia da semana e horário.
  final List<StudySlot> slots;

  /// Blocos estudados: (id do bloco, dia como `aaaammdd`).
  final Set<(int, int)> done;

  List<StudySlot> on(int weekday) => [
    for (final s in slots)
      if (s.block.weekday == weekday) s,
  ];

  bool isDone(StudySlot slot, DateTime day) =>
      done.contains((slot.block.id, StudyRepository.dayKey(day)));

  /// Progresso de um dia, sem contar as pausas.
  StudyProgress progressOn(DateTime day) {
    var p = const StudyProgress();
    for (final s in on(day.weekday)) {
      if (!s.isBreak) p = p.add(s.minutes, isDone(s, day));
    }
    return p;
  }

  /// Progresso dos 7 dias a partir de [weekStart].
  StudyProgress progressOfWeek(DateTime weekStart) {
    var p = const StudyProgress();
    for (var i = 0; i < 7; i++) {
      p =
          p +
          progressOn(
            DateTime(weekStart.year, weekStart.month, weekStart.day + i),
          );
    }
    return p;
  }
}

/// Quantos blocos (e minutos) já foram estudados de um total.
class StudyProgress {
  const StudyProgress({
    this.done = 0,
    this.total = 0,
    this.doneMinutes = 0,
    this.totalMinutes = 0,
  });

  final int done;
  final int total;
  final int doneMinutes;
  final int totalMinutes;

  double get fraction => total == 0 ? 0 : done / total;
  bool get complete => total > 0 && done == total;

  StudyProgress add(int minutes, bool isDone) => StudyProgress(
    done: done + (isDone ? 1 : 0),
    total: total + 1,
    doneMinutes: doneMinutes + (isDone ? minutes : 0),
    totalMinutes: totalMinutes + minutes,
  );

  StudyProgress operator +(StudyProgress o) => StudyProgress(
    done: done + o.done,
    total: total + o.total,
    doneMinutes: doneMinutes + o.doneMinutes,
    totalMinutes: totalMinutes + o.totalMinutes,
  );
}

/// O que foi apagado, para o "Desfazer".
class DeletedStudy {
  const DeletedStudy({
    this.subject,
    this.blocks = const [],
    this.logs = const [],
  });

  final StudySubject? subject;
  final List<StudyBlock> blocks;
  final List<StudyLog> logs;
}

/// Agenda de estudos: matérias, blocos fixos da semana e o que foi estudado.
///
/// É opcional: [watchEnabled] segue o interruptor de Ajustes, que vale só
/// neste aparelho. Desligar esconde a tela e não apaga nada.
class StudyRepository {
  StudyRepository(this._db, this._tasks, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final TaskRepository _tasks;
  final DateTime Function() _clock;

  static const _enabledKey = 'estudos.ligada';

  /// Cores das matérias novas, na ordem em que são sugeridas. Vivas, mas
  /// com contraste para o texto claro por cima (ver `colorFill`).
  static const colors = <int>[
    0xFFE0703A, // laranja
    0xFF3F7FBF, // azul
    0xFF2E9E6A, // verde
    0xFF8E5BC9, // roxo
    0xFFD45D8C, // rosa
    0xFFB8860B, // mostarda
    0xFF2E9E8F, // verde-água
    0xFFE5533D, // tomate
    0xFF5B6FD6, // índigo
    0xFF8D6E63, // marrom
    0xFF7A9A2E, // oliva
    0xFFB04AB5, // magenta
    0xFF2A9BC4, // ciano
    0xFFA3485C, // vinho
  ];

  /// Cor das pausas novas.
  static const breakColor = 0xFF6D7A86;

  static int dayKey(DateTime d) => d.year * 10000 + d.month * 100 + d.day;

  Stream<bool> watchEnabled() =>
      (_db.select(_db.settings)..where((s) => s.key.equals(_enabledKey)))
          .watchSingleOrNull()
          .map((s) => s?.value == '1')
          .distinct();

  Future<void> setEnabled(bool on) =>
      _db.setSetting(_enabledKey, on ? '1' : null);

  // -------------------------------------------------------------------------
  // Leitura
  // -------------------------------------------------------------------------

  /// O quadro de horários e os dias estudados em `[from, to)`.
  Stream<StudyPlan> watchPlan(DateTime from, DateTime to) async* {
    yield await loadPlan(from, to);
    final updates = _db.tableUpdates(
      TableUpdateQuery.onAllTables([
        _db.studySubjects,
        _db.studyBlocks,
        _db.studyLogs,
      ]),
    );
    await for (final _ in updates) {
      yield await loadPlan(from, to);
    }
  }

  Future<StudyPlan> loadPlan(DateTime from, DateTime to) async {
    final subjects = await this.subjects();
    final byId = {for (final s in subjects) s.id: s};
    final blocks =
        await (_db.select(_db.studyBlocks)..orderBy([
              (b) => OrderingTerm(expression: b.weekday),
              (b) => OrderingTerm(expression: b.startMinute),
              (b) => OrderingTerm(expression: b.syncId),
            ]))
            .get();
    final logs =
        await (_db.select(_db.studyLogs)..where(
              (l) =>
                  l.day.isBiggerOrEqualValue(dayKey(from)) &
                  l.day.isSmallerThanValue(dayKey(to)),
            ))
            .get();
    return StudyPlan(
      subjects: subjects,
      slots: [
        for (final b in blocks)
          if (byId[b.subjectId] case final s?) StudySlot(b, s),
      ],
      done: {for (final l in logs) (l.blockId, l.day)},
    );
  }

  Future<List<StudySubject>> subjects() =>
      (_db.select(_db.studySubjects)..orderBy([
            (s) => OrderingTerm(expression: s.isBreak),
            (s) => OrderingTerm(expression: s.position),
            (s) => OrderingTerm(expression: s.syncId),
          ]))
          .get();

  // -------------------------------------------------------------------------
  // Matérias
  // -------------------------------------------------------------------------

  /// Cria uma matéria. Se já existe uma com o mesmo nome (sem ligar para
  /// maiúsculas e acentos), devolve a que existe.
  Future<StudySubject> addSubject(
    String name, {
    int? color,
    bool isBreak = false,
  }) async {
    final all = await subjects();
    final wanted = normalizeTaskTitle(name);
    for (final s in all) {
      if (normalizeTaskTitle(s.name) == wanted) return s;
    }
    final now = _clock();
    final last = all.fold(-1.0, (m, s) => s.position > m ? s.position : m);
    return _db
        .into(_db.studySubjects)
        .insertReturning(
          StudySubjectsCompanion.insert(
            name: _fitName(name),
            color: color ?? (isBreak ? breakColor : nextColor(all)),
            isBreak: Value(isBreak),
            position: Value(last + 1),
            createdAt: Value(now),
            updatedAt: Value(now),
          ),
        );
  }

  /// A cor menos usada entre as sugeridas.
  static int nextColor(List<StudySubject> existing) {
    int uses(int c) => existing.where((s) => s.color == c).length;
    return colors.reduce((a, b) => uses(b) < uses(a) ? b : a);
  }

  Future<void> saveSubject(StudySubject s) => _db
      .update(_db.studySubjects)
      .replace(s.copyWith(name: _fitName(s.name), updatedAt: _clock()));

  /// Apaga a matéria com os blocos e o histórico dela.
  Future<DeletedStudy> deleteSubject(StudySubject subject) =>
      _db.transaction(() async {
        final blocks = await (_db.select(
          _db.studyBlocks,
        )..where((b) => b.subjectId.equals(subject.id))).get();
        final logs = <StudyLog>[];
        for (final b in blocks) {
          logs.addAll((await deleteBlock(b)).logs);
        }
        await (_db.delete(
          _db.studySubjects,
        )..where((s) => s.id.equals(subject.id))).go();
        await _mark(subject.syncId, 'materia', subject.updatedAt);
        return DeletedStudy(subject: subject, blocks: blocks, logs: logs);
      });

  /// Tasks pendentes que têm subtasks: dá para trazer as matérias delas.
  Future<List<(Task, List<Task>)>> tasksWithSubtasks() async {
    final pending =
        await (_db.select(_db.tasks)
              ..where((t) => t.completedAt.isNull())
              ..orderBy([(t) => OrderingTerm(expression: t.title)]))
            .get();
    final out = <(Task, List<Task>)>[];
    for (final t in pending) {
      final children = await _tasks.subtasksOf(t.id);
      if (children.isNotEmpty) out.add((t, children));
    }
    return out;
  }

  /// Cria uma matéria para cada subtask de [parent]. A task e as subtasks
  /// continuam como estão. Devolve quantas matérias novas nasceram.
  Future<int> importSubjects(Task parent) => _db.transaction(() async {
    final before = (await subjects()).length;
    for (final t in await _tasks.subtasksOf(parent.id)) {
      if (t.title.trim().isNotEmpty) await addSubject(t.title);
    }
    return (await subjects()).length - before;
  });

  // -------------------------------------------------------------------------
  // Blocos
  // -------------------------------------------------------------------------

  /// Blocos que já ocupam algum pedaço desse horário nos [weekdays].
  static List<StudySlot> clashes(
    StudyPlan plan, {
    required Iterable<int> weekdays,
    required int start,
    required int end,
    int? exceptId,
  }) {
    final days = weekdays.toSet();
    return [
      for (final s in plan.slots)
        if (s.block.id != exceptId &&
            days.contains(s.block.weekday) &&
            s.block.startMinute < end &&
            s.block.endMinute > start)
          s,
    ];
  }

  /// Cria um bloco igual em cada um dos [weekdays].
  Future<void> addBlocks({
    required int subjectId,
    required Iterable<int> weekdays,
    required int start,
    required int end,
    String topic = '',
  }) => _db.transaction(() async {
    _checkTimes(start, end);
    final now = _clock();
    for (final d in weekdays.toSet()) {
      await _db
          .into(_db.studyBlocks)
          .insert(
            StudyBlocksCompanion.insert(
              subjectId: subjectId,
              weekday: d,
              startMinute: start,
              endMinute: end,
              topic: Value(topic.trim()),
              createdAt: Value(now),
              updatedAt: Value(now),
            ),
          );
    }
  });

  Future<void> saveBlock(StudyBlock b) {
    _checkTimes(b.startMinute, b.endMinute);
    return _db
        .update(_db.studyBlocks)
        .replace(b.copyWith(topic: b.topic.trim(), updatedAt: _clock()));
  }

  Future<DeletedStudy> deleteBlock(StudyBlock b) => _db.transaction(() async {
    final logs = await (_db.select(
      _db.studyLogs,
    )..where((l) => l.blockId.equals(b.id))).get();
    for (final l in logs) {
      await _mark(l.syncId, 'estudo', l.updatedAt);
    }
    await (_db.delete(
      _db.studyLogs,
    )..where((l) => l.blockId.equals(b.id))).go();
    await (_db.delete(_db.studyBlocks)..where((x) => x.id.equals(b.id))).go();
    await _mark(b.syncId, 'bloco', b.updatedAt);
    return DeletedStudy(blocks: [b], logs: logs);
  });

  /// Traz de volta o que foi apagado.
  Future<void> restore(DeletedStudy d) => _db.transaction(() async {
    final now = _clock();
    const mode = InsertMode.insertOrReplace;
    if (d.subject case final s?) {
      final at = await _db.unmarkDeleted(s.syncId, now);
      await _db
          .into(_db.studySubjects)
          .insert(s.copyWith(updatedAt: at), mode: mode);
    }
    for (final b in d.blocks) {
      final at = await _db.unmarkDeleted(b.syncId, now);
      await _db
          .into(_db.studyBlocks)
          .insert(b.copyWith(updatedAt: at), mode: mode);
    }
    for (final l in d.logs) {
      final at = await _db.unmarkDeleted(l.syncId, now);
      await _db
          .into(_db.studyLogs)
          .insert(l.copyWith(updatedAt: at), mode: mode);
    }
  });

  /// Marca (ou desmarca) um bloco como estudado em [day].
  Future<void> setDone(StudyBlock block, DateTime day, bool done) =>
      _db.transaction(() async {
        final key = dayKey(day);
        final syncId = deriveSyncId(block.syncId, 'estudo-$key');
        final row = await (_db.select(
          _db.studyLogs,
        )..where((l) => l.syncId.equals(syncId))).getSingleOrNull();
        if (done == (row != null)) return;
        if (row != null) {
          await (_db.delete(
            _db.studyLogs,
          )..where((l) => l.id.equals(row.id))).go();
          await _mark(syncId, 'estudo', row.updatedAt);
          return;
        }
        final at = await _db.unmarkDeleted(syncId, _clock());
        await _db
            .into(_db.studyLogs)
            .insert(
              StudyLogsCompanion.insert(
                syncId: Value(syncId),
                blockId: block.id,
                day: key,
                createdAt: Value(at),
                updatedAt: Value(at),
              ),
            );
      });

  Future<void> _mark(String syncId, String kind, DateTime updatedAt) {
    final now = _clock();
    return _db.markDeleted(
      syncId,
      kind,
      updatedAt.isAfter(now) ? updatedAt : now,
    );
  }

  static void _checkTimes(int start, int end) {
    if (start < 0 || end > 24 * 60 || end <= start) {
      throw ArgumentError('Horário inválido: $start–$end');
    }
  }

  static String _fitName(String name) {
    final n = name.trim();
    return n.length > 60 ? n.substring(0, 60).trimRight() : n;
  }
}
