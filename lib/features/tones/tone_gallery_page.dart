import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../ui/app_theme.dart';
import '../../ui/widgets.dart';
import '../boards/board_widgets.dart' show askName;
import 'tone_controller.dart';
import 'tone_player.dart';

/// Abre a galeria de toques.
void openToneGallery(BuildContext context, ToneController controller) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ToneGalleryPage(controller: controller),
    ),
  );
}

/// Galeria pessoal de toques: os que vêm com o app, os que você trouxe, e
/// qual toca no alarme do pomodoro, nas tasks e nos compromissos.
class ToneGalleryPage extends StatefulWidget {
  const ToneGalleryPage({super.key, required this.controller, this.preview});

  final ToneController controller;

  /// Quem toca a prévia (os testes passam um falso).
  final TonePreview? preview;

  @override
  State<ToneGalleryPage> createState() => _ToneGalleryPageState();
}

class _ToneGalleryPageState extends State<ToneGalleryPage> {
  late final TonePreview _preview = widget.preview ?? TonePreview();
  String? _playing;
  bool _adding = false;

  ToneController get _c => widget.controller;

  @override
  void dispose() {
    unawaited(_preview.stop());
    super.dispose();
  }

  Future<void> _togglePlay(Tone t) async {
    if (_playing == t.id) {
      setState(() => _playing = null);
      await _preview.stop();
      return;
    }
    setState(() => _playing = t.id);
    await _preview.play(
      t,
      file: _c.fileOf(t),
      onDone: () {
        if (mounted && _playing == t.id) setState(() => _playing = null);
      },
    );
  }

  void _toast(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(timedSnackBar(content: Text(text)));
  }

  Future<void> _add() async {
    final List<PlatformFile> picked;
    try {
      picked = await FilePicker.pickFiles(
        dialogTitle: 'Escolher um som',
        type: FileType.audio,
      );
    } on Object {
      _toast('Não consegui abrir a escolha de arquivos.');
      return;
    }
    if (picked.isEmpty || !mounted) return;
    final path = picked.first.path;
    if (path == null) {
      _toast('Não consegui ler esse arquivo.');
      return;
    }
    final name = await askName(
      context,
      title: 'Nome do toque',
      initial: ToneRepository.suggestedName(picked.first.name),
      confirm: 'Adicionar',
      maxLength: 60,
    );
    if (name == null || !mounted) return;
    setState(() => _adding = true);
    try {
      final t = await _c.add(path, name);
      _toast('"${t.name}" entrou na galeria.');
    } on ToneImportError catch (e) {
      _toast('$e');
    } on Object {
      _toast('Não consegui trazer esse som.');
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _rename(Tone t) async {
    final name = await askName(
      context,
      title: 'Renomear toque',
      initial: t.name,
      maxLength: 60,
    );
    if (name != null) await _c.rename(t, name);
  }

  Future<void> _remove(Tone t) async {
    final uses = _c.gallery.usesOf(t);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Apagar "${t.name}"?'),
        content: Text(
          uses.isEmpty
              ? 'O arquivo sai da galeria deste aparelho.'
              : 'Ele toca em: ${uses.map((u) => u.label).join(', ')}. '
                    'Esses avisos voltam ao toque padrão.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Apagar'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    if (_playing == t.id) {
      setState(() => _playing = null);
      await _preview.stop();
    }
    await _c.remove(t);
  }

  Future<void> _pick(TonePurpose p) async {
    final chosen = await showModalBottomSheet<Tone>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => _PickSheet(
        controller: _c,
        purpose: p,
        playing: _playing,
        onPlay: _togglePlay,
      ),
    );
    if (chosen != null) await _c.choose(p, chosen);
  }

  static String _kindLabel(Tone t) => switch (t.kind) {
    ToneKind.app => 'Do app',
    ToneKind.sistema => 'Do aparelho',
    ToneKind.arquivo => 'Seu',
  };

  static IconData _purposeIcon(TonePurpose p) => switch (p) {
    TonePurpose.pomodoro => Icons.timer_outlined,
    TonePurpose.tasks => Icons.check_circle_outline,
    TonePurpose.eventos => Icons.event_outlined,
  };

  String? get _platformNote {
    if (kIsWeb) return null;
    if (Platform.isWindows) {
      return 'No Windows, o alarme do pomodoro toca o toque escolhido com o '
          'app aberto (fechado, toca o alarme do sistema). Os lembretes de '
          'tasks e compromissos usam o som do Windows: ele não deixa app '
          'fora da loja mudar o som do aviso. Formatos: .wav e .mp3.';
    }
    if (Platform.isLinux) {
      return 'No Linux, os toques tocam com o app aberto ou na bandeja.';
    }
    if (Platform.isAndroid) {
      return 'Cada toque vira um canal de aviso no Android (Ajustes do '
          'aparelho > Apps > TDAH > Notificações), onde dá para mudar o '
          'volume ou silenciar só ele.';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Toques')),
      body: ListenableBuilder(
        listenable: _c,
        builder: (context, _) {
          final g = _c.gallery;
          final note = _platformNote;
          return ListView(
            padding: withSystemBottom(
              context,
              const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.xl),
            ),
            children: [
              const SectionLabel('Usar em'),
              Card(
                margin: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (final p in TonePurpose.values)
                      ListTile(
                        leading: Icon(_purposeIcon(p)),
                        title: Text(p.label),
                        subtitle: Text(g.toneFor(p).name),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _pick(p),
                      ),
                  ],
                ),
              ),
              const SectionLabel('Galeria'),
              Card(
                margin: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (final t in g.all)
                      _ToneTile(
                        tone: t,
                        subtitle: [
                          _kindLabel(t),
                          ...g.usesOf(t).map((u) => u.label),
                        ].join(' · '),
                        playing: _playing == t.id,
                        onPlay: () => _togglePlay(t),
                        onRename: t.isMine ? () => _rename(t) : null,
                        onRemove: t.isMine ? () => _remove(t) : null,
                      ),
                  ],
                ),
              ),
              const SizedBox(height: Space.md),
              FilledButton.tonalIcon(
                onPressed: _adding ? null : _add,
                icon: _adding
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.library_music_outlined),
                label: const Text('Adicionar som do aparelho'),
              ),
              const SizedBox(height: Space.sm),
              Text(
                'Aceita ${toneExtensions.join(', ')} até 20 MB. O som fica '
                'guardado só neste aparelho.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (note != null) ...[
                const SizedBox(height: Space.sm),
                Text(
                  note,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _ToneTile extends StatelessWidget {
  const _ToneTile({
    required this.tone,
    required this.subtitle,
    required this.playing,
    required this.onPlay,
    this.onRename,
    this.onRemove,
  });

  final Tone tone;
  final String subtitle;
  final bool playing;
  final VoidCallback onPlay;
  final VoidCallback? onRename;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: IconButton(
        tooltip: playing ? 'Parar' : 'Ouvir',
        onPressed: onPlay,
        icon: Icon(playing ? Icons.stop_rounded : Icons.play_arrow_rounded),
      ),
      title: Text(tone.name),
      subtitle: Text(subtitle),
      trailing: onRename == null
          ? null
          : PopupMenuButton<String>(
              tooltip: 'Mais opções',
              onSelected: (v) => v == 'renomear' ? onRename!() : onRemove!(),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'renomear', child: Text('Renomear')),
                PopupMenuItem(value: 'apagar', child: Text('Apagar')),
              ],
            ),
    );
  }
}

/// Escolher o toque de um uso, com botão para ouvir cada um.
class _PickSheet extends StatefulWidget {
  const _PickSheet({
    required this.controller,
    required this.purpose,
    required this.playing,
    required this.onPlay,
  });

  final ToneController controller;
  final TonePurpose purpose;
  final String? playing;
  final Future<void> Function(Tone) onPlay;

  @override
  State<_PickSheet> createState() => _PickSheetState();
}

class _PickSheetState extends State<_PickSheet> {
  late String? _playing = widget.playing;

  @override
  Widget build(BuildContext context) {
    final g = widget.controller.gallery;
    final current = g.toneFor(widget.purpose).id;
    final theme = Theme.of(context);
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: sheetBottomInset(context)),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.7,
          ),
          child: ListView(
            shrinkWrap: true,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  Space.lg,
                  0,
                  Space.lg,
                  Space.sm,
                ),
                child: Text(
                  widget.purpose.label,
                  style: theme.textTheme.titleMedium,
                ),
              ),
              RadioGroup<String>(
                groupValue: current,
                onChanged: (id) {
                  final t = id == null ? null : g.byId(id);
                  if (t != null) Navigator.pop(context, t);
                },
                child: Column(
                  children: [
                    for (final t in g.all)
                      ListTile(
                        leading: Radio<String>(value: t.id),
                        title: Text(t.name),
                        onTap: () => Navigator.pop(context, t),
                        trailing: IconButton(
                          tooltip: _playing == t.id ? 'Parar' : 'Ouvir',
                          icon: Icon(
                            _playing == t.id
                                ? Icons.stop_rounded
                                : Icons.play_arrow_rounded,
                          ),
                          onPressed: () {
                            setState(
                              () => _playing = _playing == t.id ? null : t.id,
                            );
                            unawaited(widget.onPlay(t));
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
