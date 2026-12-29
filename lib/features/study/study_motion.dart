import 'package:material_ui/material_ui.dart';

import '../../data/study_repository.dart';
import '../../ui/app_theme.dart';
import '../../ui/motion.dart';

/// Animação curta de um quadro de estudos se montando: os dias descem, as
/// matérias encaixam e a primeira ganha um "feito". Toca uma vez; um toque
/// repete.
class StudyMotion extends StatefulWidget {
  const StudyMotion({super.key, this.width = 260});

  final double width;

  @override
  State<StudyMotion> createState() => _StudyMotionState();
}

class _StudyMotionState extends State<StudyMotion>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );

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
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: GestureDetector(
        onTap: Motion.off(context) ? null : () => _c.forward(from: 0),
        child: RepaintBoundary(
          child: CustomPaint(
            size: Size(widget.width, widget.width * 0.62),
            painter: _BoardPainter(
              _c,
              header: scheme.primaryFill,
              row: scheme.surfaceContainerHigh,
              check: scheme.onPrimary,
            ),
          ),
        ),
      ),
    );
  }
}

class _BoardPainter extends CustomPainter {
  _BoardPainter(
    this.t, {
    required this.header,
    required this.row,
    required this.check,
  }) : super(repaint: t);

  final Animation<double> t;
  final Color header;
  final Color row;
  final Color check;

  static const _cols = 5;
  static const _rows = 5;

  /// Cor de cada bloco (coluna, linha, altura em linhas, índice da cor).
  static const _blocks = <(int, int, int, int)>[
    (0, 0, 1, 0),
    (1, 0, 2, 1),
    (0, 1, 2, 2),
    (2, 1, 1, 3),
    (3, 0, 1, 4),
    (1, 3, 1, 0),
    (2, 3, 2, 5),
    (4, 0, 2, 2),
    (3, 2, 2, 1),
    (0, 4, 1, 3),
    (4, 3, 1, 4),
  ];

  double _part(double from, double to, [Curve curve = Curves.easeOutCubic]) =>
      curve.transform(((t.value - from) / (to - from)).clamp(0.0, 1.0));

  @override
  void paint(Canvas canvas, Size size) {
    final headH = size.height * 0.14;
    final top = headH + 8;
    final cw = size.width / _cols;
    final rh = (size.height - top) / _rows;
    const r = Radius.circular(6);

    // Linhas do quadro se abrem da esquerda para a direita.
    for (var i = 0; i < _rows; i += 2) {
      final w = size.width * _part(0.05 + i * 0.03, 0.3 + i * 0.03);
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(0, top + rh * i, w, rh), r),
        Paint()..color = row,
      );
    }
    // Dias caem no lugar.
    for (var i = 0; i < _cols; i++) {
      final p = _part(i * 0.04, 0.22 + i * 0.04, Curves.easeOutBack);
      final a = p.clamp(0.0, 1.0);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(cw * i + 3, -headH * (1 - p), cw - 6, headH),
          Radius.circular(headH / 2),
        ),
        Paint()..color = header.withValues(alpha: a),
      );
    }
    // Matérias encaixam uma a uma.
    for (final (i, (c, l, h, color)) in _blocks.indexed) {
      final from = 0.25 + i * 0.04;
      final p = _part(from, from + 0.18, Curves.easeOutBack);
      if (p <= 0) continue;
      final box = Rect.fromLTWH(
        cw * c + 3,
        top + rh * l + 2,
        cw - 6,
        rh * h - 4,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: box.center,
            width: box.width * p,
            height: box.height * p,
          ),
          r,
        ),
        Paint()..color = colorFill(Color(StudyRepository.colors[color])),
      );
    }
    // O "feito" é desenhado no primeiro bloco.
    final p = _part(0.86, 1);
    if (p > 0) {
      final c = Offset(cw / 2, top + rh / 2);
      final s = rh * 0.28;
      final path = Path()
        ..moveTo(c.dx - s, c.dy)
        ..lineTo(c.dx - s * 0.25, c.dy + s * 0.75)
        ..lineTo(c.dx + s, c.dy - s * 0.7);
      final m = path.computeMetrics().first;
      canvas.drawPath(
        m.extractPath(0, m.length * p),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = check,
      );
    }
  }

  @override
  bool shouldRepaint(_BoardPainter o) =>
      o.header != header || o.row != row || o.check != check;
}
