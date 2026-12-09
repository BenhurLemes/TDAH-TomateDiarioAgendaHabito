import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tdah_app/data/database.dart';
import 'package:tdah_app/data/task_repository.dart';
import 'package:tdah_app/features/tasks/due_label.dart';

void main() {
  test('task com horário só conta como atrasada depois de 30 min', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final tasks = TaskRepository(db, clock: () => DateTime(2026, 12, 1, 8));
    final id = await tasks.add(
      title: 'Estudar',
      dueAt: DateTime(2026, 12, 1, 9),
      dueHasTime: true,
    );
    final day = await tasks.add(title: 'Dia', dueAt: DateTime(2026, 12, 1));
    final task = (await tasks.getById(id))!;
    final allDay = (await tasks.getById(day))!;

    expect(isOverdue(task, DateTime(2026, 12, 1, 9, 29)), isFalse);
    expect(isOverdue(task, DateTime(2026, 12, 1, 9, 30)), isFalse);
    expect(isOverdue(task, DateTime(2026, 12, 1, 9, 31)), isTrue);
    // Sem horário: atrasada só no dia seguinte, como antes.
    expect(isOverdue(allDay, DateTime(2026, 12, 1, 23)), isFalse);
    expect(isOverdue(allDay, DateTime(2026, 12, 2)), isTrue);
  });
}
