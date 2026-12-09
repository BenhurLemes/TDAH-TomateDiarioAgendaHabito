import 'dart:io' show Platform;

import 'package:material_ui/material_ui.dart';

import '../../ui/app_theme.dart';
import 'floating_window.dart';
import 'pomodoro_controller.dart';
import 'pomodoro_page.dart' show formatClock;

/// Camada do pomodoro por cima do app inteiro (fica no `builder` do
/// `MaterialApp`):
/// - na janela flutuante, mostra só o cronômetro ([MiniTimer]) e esconde o
///   resto sem perder nada (aba aberta, rolagem…);
/// - quando o alarme toca, cobre a tela com o [AlarmScreen] até desativar.
class PomodoroLayer extends StatelessWidget {
  const PomodoroLayer({
    super.key,
    required this.controller,
    required this.child,
    this.window,
  });

  final PomodoroController controller;
  final FloatingWindow? window;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final w = window;
    return ListenableBuilder(
      listenable: Listenable.merge([controller, ?w]),
      builder: (context, _) {
        final floating = w?.isFloating ?? false;
        final ringing = controller.ringing;
        return Stack(
          fit: StackFit.expand,
          children: [
            Offstage(
              offstage: floating,
              child: TickerMode(enabled: !floating, child: child),
            ),
            if (floating)
              _OwnOverlay(
                child: MiniTimer(
                  controller: controller,
                  // No Android a janelinha não recebe toques (os botões
                  // são do sistema).
                  interactive: !(w?.isAndroid ?? false),
                  onExit: w?.exit,
                  pinned: w?.isPinned ?? false,
                  onPin: (w?.isDesktop ?? false) ? w?.pin : null,
                  onUnpin: w?.unpin,
                  onHitArea: w?.setHitArea,
                  // No Linux a transparência vem do próprio desenho (a
                  // janela tem fundo transparente); no Windows a janela
                  // inteira fica transparente.
                  translucent: Platform.isLinux,
                ),
              )
            else if (ringing != null)
              _OwnOverlay(
                child: AlarmScreen(controller: controller, ended: ringing),
              ),
          ],
        );
      },
    );
  }
}

/// Dá um `Overlay` próprio (dicas dos botões precisam de um), já que esta
/// camada fica acima do `Navigator` do app.
class _OwnOverlay extends StatefulWidget {
  const _OwnOverlay({required this.child});

  final Widget child;

  @override
  State<_OwnOverlay> createState() => _OwnOverlayState();
}

class _OwnOverlayState extends State<_OwnOverlay> {
  late final _entry = OverlayEntry(builder: (_) => widget.child);

  @override
  void didUpdateWidget(_OwnOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    _entry.markNeedsBuild();
  }

  @override
  void dispose() {
    _entry.remove();
    _entry.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Overlay(initialEntries: [_entry]);
}

/// Título do alarme para a fase que acabou.
String alarmTitle(PomodoroPhase ended) =>
    ended == PomodoroPhase.foco ? 'Foco terminou!' : 'Pausa acabou!';

/// Tela cheia do alarme: fica até tocar em "Desativar".
class AlarmScreen extends StatelessWidget {
  const AlarmScreen({super.key, required this.controller, required this.ended});

  final PomodoroController controller;
  final PomodoroPhase ended;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final next = controller.phase;
    final detail = ended == PomodoroPhase.foco
        ? (next.isBreak
              ? '${next.label} de ${controller.total.inMinutes} min começou.'
              : 'Bloco feito!')
        : 'Bora para o próximo bloco?';
    return Material(
      color: scheme.surface,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(Space.xl),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const _Pulse(child: Icon(Icons.alarm, size: 96)),
                  const SizedBox(height: Space.xl),
                  Text(
                    alarmTitle(ended),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineMedium,
                  ),
                  const SizedBox(height: Space.sm),
                  Text(
                    detail,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  if (next.isBreak) ...[
                    const SizedBox(height: Space.lg),
                    Text(
                      formatClock(controller.remaining),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.displaySmall?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                  const SizedBox(height: Space.xxl),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(64),
                      textStyle: theme.textTheme.titleLarge,
                    ),
                    onPressed: controller.dismissAlarm,
                    icon: const Icon(Icons.alarm_off),
                    label: const Text('Desativar'),
                  ),
                  if (ended.isBreak) ...[
                    const SizedBox(height: Space.md),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(52),
                      ),
                      onPressed: controller.startFocus,
                      icon: const Icon(Icons.play_arrow),
                      label: const Text('Desativar e começar foco'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Ícone do alarme "pulsando" (cresce e volta), na cor de destaque.
class _Pulse extends StatefulWidget {
  const _Pulse({required this.child});

  final Widget child;

  @override
  State<_Pulse> createState() => _PulseState();
}

class _PulseState extends State<_Pulse> with SingleTickerProviderStateMixin {
  late final _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IconTheme.merge(
      data: IconThemeData(color: Theme.of(context).colorScheme.primary),
      child: ScaleTransition(
        scale: Tween(
          begin: 0.9,
          end: 1.08,
        ).animate(CurvedAnimation(parent: _anim, curve: Curves.easeInOut)),
        child: widget.child,
      ),
    );
  }
}

/// O cronômetro sozinho, para a janela flutuante.
class MiniTimer extends StatelessWidget {
  const MiniTimer({
    super.key,
    required this.controller,
    this.interactive = true,
    this.onExit,
    this.pinned = false,
    this.onPin,
    this.onUnpin,
    this.onHitArea,
    this.translucent = false,
  });

  final PomodoroController controller;

  /// Fixada: meio transparente, sem botões, só o de desfixar.
  final bool pinned;

  /// Fixa a janelinha (só no computador).
  final VoidCallback? onPin;

  /// Desfixa a janelinha.
  final VoidCallback? onUnpin;

  /// Fixada: onde fica o botão de desfixar, a única parte clicável.
  final ValueChanged<Rect>? onHitArea;

  /// Fixada: pinta o fundo meio transparente (Linux).
  final bool translucent;

  /// Mostra os botões (no computador). No Android a janelinha só mostra.
  final bool interactive;

  /// Volta ao app normal.
  final VoidCallback? onExit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final c = controller;
    final ringing = c.ringing;
    final color = ringing != null
        ? scheme.primary
        : c.phase.isBreak
        ? scheme.tertiary
        : scheme.primary;
    final label = ringing != null
        ? alarmTitle(ringing)
        : c.isPaused
        ? '${c.phase.label} (pausado)'
        : c.phase.label;
    final total = c.total.inMilliseconds;
    final progress = c.phase == PomodoroPhase.parado || total == 0
        ? 0.0
        : 1 - c.remaining.inMilliseconds / total;

    final buttons = <Widget>[
      if (ringing != null)
        FilledButton.icon(
          onPressed: c.dismissAlarm,
          icon: const Icon(Icons.alarm_off),
          label: const Text('Desativar'),
        )
      else ...[
        if (c.phase == PomodoroPhase.parado)
          IconButton(
            tooltip: 'Começar foco',
            onPressed: c.startFocus,
            icon: const Icon(Icons.play_arrow),
          )
        else if (c.isPaused)
          IconButton(
            tooltip: 'Continuar',
            onPressed: c.resume,
            icon: const Icon(Icons.play_arrow),
          )
        else
          IconButton(
            tooltip: 'Pausar',
            onPressed: c.pause,
            icon: const Icon(Icons.pause),
          ),
        if (c.phase.isBreak)
          IconButton(
            tooltip: 'Pular pausa',
            onPressed: c.startFocus,
            icon: const Icon(Icons.skip_next),
          ),
      ],
      if (onPin != null)
        IconButton(
          tooltip: 'Fixar (dá para ver e clicar atrás)',
          onPressed: onPin,
          icon: const Icon(Icons.push_pin_outlined),
        ),
      if (onExit != null)
        IconButton(
          tooltip: 'Voltar ao app',
          onPressed: onExit,
          icon: const Icon(Icons.open_in_full),
        ),
    ];

    final showButtons = interactive && !pinned;
    final content = Material(
      color: pinned && translucent
          ? scheme.surface.withValues(alpha: 0.55)
          : scheme.surface,
      child: Padding(
        padding: const EdgeInsets.all(Space.sm),
        child: Column(
          children: [
            Expanded(
              child: FittedBox(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: color,
                      ),
                    ),
                    Text(
                      formatClock(c.remaining),
                      style: theme.textTheme.displayMedium?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            LinearProgressIndicator(
              value: progress,
              color: color,
              backgroundColor: scheme.surfaceContainerHighest,
            ),
            if (showButtons) ...[
              const SizedBox(height: Space.xs),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: Space.xs,
                children: buttons,
              ),
            ],
          ],
        ),
      ),
    );
    if (!pinned) return content;
    return Stack(
      children: [
        Positioned.fill(child: content),
        Positioned(
          top: 0,
          right: 0,
          child: _ReportRect(
            onRect: onHitArea,
            child: Material(
              color: scheme.surfaceContainerHighest,
              shape: const CircleBorder(),
              child: IconButton(
                tooltip: 'Desfixar',
                onPressed: onUnpin,
                icon: const Icon(Icons.push_pin),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Avisa onde o filho ficou na tela depois de cada desenho (a área que
/// continua clicável com a janelinha fixada).
class _ReportRect extends StatefulWidget {
  const _ReportRect({required this.child, this.onRect});

  final Widget child;
  final ValueChanged<Rect>? onRect;

  @override
  State<_ReportRect> createState() => _ReportRectState();
}

class _ReportRectState extends State<_ReportRect> {
  void _report(Duration _) {
    if (!mounted) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    widget.onRect?.call(box.localToGlobal(Offset.zero) & box.size);
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback(_report);
    return widget.child;
  }
}
