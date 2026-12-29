import 'package:intl/intl.dart';

import '../../data/agenda_repository.dart';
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

/// "Colide com Dentista (14:30)", com o dia se [withDay].
String clashText(List<AgendaItem> items, {bool withDay = false}) {
  final first = items.first;
  final when = DateFormat(withDay ? 'd/M, HH:mm' : 'HH:mm', 'pt_BR');
  final more = items.length - 1;
  return 'Colide com ${first.title} (${when.format(first.start)})'
      '${more == 0 ? '' : ' e mais $more'}';
}
