import 'package:intl/intl.dart';

import '../../data/database.dart';

/// Texto curto da data de uma task: "Hoje", "Amanhã 14:30", "Atrasada · ontem"...
String dueLabel(Task task, DateTime now) {
  final due = task.dueAt;
  if (due == null) return '';
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(due.year, due.month, due.day);
  final diff = day.difference(today).inDays;

  final String dayText;
  if (diff == 0) {
    dayText = 'Hoje';
  } else if (diff == 1) {
    dayText = 'Amanhã';
  } else if (diff == -1) {
    dayText = 'Ontem';
  } else if (day.year == today.year) {
    dayText = DateFormat("EEE, d 'de' MMM", 'pt_BR').format(due);
  } else {
    dayText = DateFormat('d/M/y', 'pt_BR').format(due);
  }
  if (!task.dueHasTime) return dayText;
  final hm = DateFormat.Hm('pt_BR');
  final end = task.endAt;
  return '$dayText ${hm.format(due)}${end == null ? '' : ' – ${hm.format(end)}'}';
}

/// Atrasada = pendente e o prazo já passou (rotina pausada não conta). Com
/// horário, só depois de [TaskTimes.lateAt] (30 min do começo, ou o fim).
bool isOverdue(Task task, DateTime now) {
  final due = task.dueAt;
  if (due == null || task.completedAt != null) return false;
  if (task.recurrence?.paused ?? false) return false;
  if (task.lateAt case final late?) return late.isBefore(now);
  return due.isBefore(DateTime(now.year, now.month, now.day));
}
