import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';

/// Movimentos do app: curtos e uma vez só (nada fica se mexendo sozinho, que
/// distrai e gasta bateria). Quem pediu "remover animações" no sistema vê
/// tudo já no lugar.
abstract final class Motion {
  /// Troca de tela ou de período.
  static const switchTime = Duration(milliseconds: 220);

  /// Destaques (dia escolhido, bloco marcado).
  static const quick = Duration(milliseconds: 180);

  /// Anéis e barras de progresso.
  static const progress = Duration(milliseconds: 600);

  static bool off(BuildContext context) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  static Duration of(BuildContext context, Duration d) =>
      off(context) ? Duration.zero : d;
}

/// Entrada de um item: aparece subindo de leve. Numa lista, [index] atrasa
/// um pouco cada um, para entrarem em sequência.
class Entrance extends StatefulWidget {
  const Entrance({
    super.key,
    this.index = 0,
    this.offset = 14,
    this.scale = false,
    required this.child,
  });

  final int index;
  final double offset;

  /// Cresce até o tamanho em vez de subir (blocos do quadro).
  final bool scale;
  final Widget child;

  @override
  State<Entrance> createState() => _EntranceState();
}

class _EntranceState extends State<Entrance>
    with SingleTickerProviderStateMixin {
  static const _each = 260;
  late final AnimationController _c;
  late final Animation<double> _t;

  @override
  void initState() {
    super.initState();
    final delay = math.min(widget.index, 14) * 28;
    final total = _each + delay;
    _c = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: total),
    );
    _t = CurvedAnimation(
      parent: _c,
      curve: Interval(delay / total, 1, curve: Curves.easeOutCubic),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (Motion.off(context)) {
      _c.value = 1;
    } else if (_c.isDismissed) {
      _c.forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _t,
    child: widget.child,
    builder: (context, child) => Opacity(
      opacity: _t.value,
      child: widget.scale
          ? Transform.scale(scale: 0.8 + 0.2 * _t.value, child: child)
          : Transform.translate(
              offset: Offset(0, widget.offset * (1 - _t.value)),
              child: child,
            ),
    ),
  );
}

/// Troca o conteúdo deslizando de lado quando [id] muda. [forward] = o novo
/// vem da direita (próximo mês, próximo dia).
class SlideSwitcher extends StatelessWidget {
  const SlideSwitcher({
    super.key,
    required this.id,
    this.forward = true,
    this.distance = 0.12,
    this.alignment = Alignment.topCenter,
    required this.child,
  });

  final Object id;
  final bool forward;

  /// Quanto desliza, em fração da largura.
  final double distance;
  final Alignment alignment;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: AnimatedSwitcher(
        duration: Motion.of(context, Motion.switchTime),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        layoutBuilder: (current, previous) => Stack(
          alignment: alignment,
          children: [
            // O que sai não recebe mais toques nem é lido em voz alta.
            for (final c in [...previous, ?current])
              IgnorePointer(
                key: c.key,
                ignoring: c != current,
                child: ExcludeSemantics(excluding: c != current, child: c),
              ),
          ],
        ),
        transitionBuilder: (child, animation) {
          final entering = child.key == ValueKey(id);
          final side = (forward ? 1 : -1) * (entering ? 1 : -1);
          return FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween(
                begin: Offset(distance * side, 0),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          );
        },
        child: KeyedSubtree(key: ValueKey(id), child: child),
      ),
    );
  }
}

/// Anel de progresso que enche até [value] (0 a 1) e vira um "feito" ao
/// completar.
class ProgressRing extends StatelessWidget {
  const ProgressRing({
    super.key,
    required this.value,
    this.size = 56,
    this.stroke = 6,
    this.color,
    this.child,
  });

  final double value;
  final double size;
  final double stroke;
  final Color? color;

  /// O que aparece no meio enquanto não está completo.
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final complete = value >= 1;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: value.clamp(0, 1)),
      duration: Motion.of(context, Motion.progress),
      curve: Curves.easeOutCubic,
      builder: (context, v, child) => SizedBox.square(
        dimension: size,
        child: CustomPaint(
          painter: _RingPainter(
            v,
            stroke,
            complete ? scheme.success : color ?? scheme.primary,
            scheme.surfaceContainerHighest,
          ),
          child: Center(child: child),
        ),
      ),
      child: AnimatedSwitcher(
        duration: Motion.of(context, Motion.switchTime),
        transitionBuilder: (child, a) =>
            ScaleTransition(scale: a, child: child),
        child: complete
            ? Icon(
                Icons.check_rounded,
                key: const ValueKey('feito'),
                size: size * 0.5,
                color: scheme.success,
              )
            : child ?? const SizedBox.shrink(),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.value, this.stroke, this.color, this.track);

  final double value;
  final double stroke;
  final Color color;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final r = (Offset.zero & size).deflate(stroke / 2);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(r, 0, math.pi * 2, false, p..color = track);
    if (value > 0) {
      canvas.drawArc(
        r,
        -math.pi / 2,
        math.pi * 2 * value,
        false,
        p..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(_RingPainter o) =>
      o.value != value || o.color != color || o.track != track;
}

/// Refaz o conteúdo de meio em meio minuto (linha do "agora").
class MinuteBuilder extends StatefulWidget {
  const MinuteBuilder({super.key, required this.builder});

  final WidgetBuilder builder;

  @override
  State<MinuteBuilder> createState() => _MinuteBuilderState();
}

class _MinuteBuilderState extends State<MinuteBuilder> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => setState(() {}),
    );
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}
