import 'package:material_ui/material_ui.dart';

import '../../data/study_repository.dart';

/// Interruptor da agenda de estudos, em Ajustes.
class StudySwitchCard extends StatefulWidget {
  const StudySwitchCard({super.key, required this.repo});

  final StudyRepository repo;

  @override
  State<StudySwitchCard> createState() => _StudySwitchCardState();
}

class _StudySwitchCardState extends State<StudySwitchCard> {
  late final Stream<bool> _enabled = widget.repo.watchEnabled();

  @override
  Widget build(BuildContext context) => StreamBuilder<bool>(
    stream: _enabled,
    builder: (context, snap) => Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: SwitchListTile(
        secondary: const Icon(Icons.school_outlined),
        title: const Text('Agenda de estudos'),
        subtitle: Text(
          snap.data ?? false
              ? 'Ligada: veja em Agenda > Estudos'
              : 'Cronograma semanal com matérias e horários',
        ),
        value: snap.data ?? false,
        onChanged: snap.hasData ? widget.repo.setEnabled : null,
      ),
    ),
  );
}
