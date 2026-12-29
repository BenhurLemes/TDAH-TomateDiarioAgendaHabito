import '../../data/study_repository.dart';

/// Nomes dos dias, na ordem de `DateTime.weekday` (1 = segunda).
const studyWeekdays = ['Seg', 'Ter', 'Qua', 'Qui', 'Sex', 'Sáb', 'Dom'];
const studyWeekdaysLong = [
  'segunda',
  'terça',
  'quarta',
  'quinta',
  'sexta',
  'sábado',
  'domingo',
];

/// "07:30" a partir dos minutos do dia (1440 vira "24:00").
String clockOf(int minute) =>
    '${'${minute ~/ 60}'.padLeft(2, '0')}:${'${minute % 60}'.padLeft(2, '0')}';

/// "1h30", "45 min", "2h".
String durationLabel(int minutes) {
  final h = minutes ~/ 60;
  final m = minutes % 60;
  if (h == 0) return '$m min';
  return m == 0 ? '${h}h' : '${h}h${'$m'.padLeft(2, '0')}';
}

String slotTimes(StudySlot s) =>
    '${clockOf(s.block.startMinute)} – ${clockOf(s.block.endMinute)}';
