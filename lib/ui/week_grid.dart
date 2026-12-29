import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'motion.dart';

/// Uma coluna (um dia) do [WeekGrid].
class GridDay {
  const GridDay({
    required this.label,
    this.number,
    this.today = false,
    this.selected = false,
    this.semanticLabel,
    this.top = const [],
  });

  final String label;
  final String? number;
  final bool today;
  final bool selected;
  final String? semanticLabel;

  /// Itens sem horário, mostrados acima da grade.
  final List<Widget> top;
}

/// Um bloco com horário no [WeekGrid].
class GridEntry {
  const GridEntry({
    required this.id,
    required this.day,
    required this.start,
    required this.end,
    required this.color,
    required this.title,
    this.subtitle,
    this.solid = false,
    this.done = false,
    this.faded = false,
    required this.semanticLabel,
    required this.onTap,
  });

  final Object id;

  /// Índice da coluna.
  final int day;

  /// Minutos desde a meia-noite.
  final int start;
  final int end;
  final Color color;
  final String title;
  final String? subtitle;

  /// Cor cheia (quadro de estudos) em vez de só um tom de fundo.
  final bool solid;
  final bool done;
  final bool faded;
  final String semanticLabel;
  final VoidCallback onTap;
}

/// Quadro da semana: horas nas linhas, dias nas colunas e blocos no lugar.
class WeekGrid extends StatelessWidget {
  const WeekGrid({
    super.key,
    required this.days,
    required this.entries,
    this.startHour = 8,
    this.endHour = 18,
    this.minHourHeight = 48,
    this.now,
    this.onDayTap,
    this.onEmptyTap,
    this.bottomPadding = 0,
  });

  final List<GridDay> days;
  final List<GridEntry> entries;

  /// Horas mostradas no mínimo; cresce para caber todos os blocos.
  final int startHour;
  final int endHour;
  final double minHourHeight;

  /// Hora atual em minutos, para a linha do "agora" na coluna de hoje.
  final int Function()? now;
  final ValueChanged<int>? onDayTap;

  /// Toque num espaço vazio: coluna e hora cheia, em minutos.
  final void Function(int day, int minute)? onEmptyTap;
  final double bottomPadding;

  static const _gap = 2.0;

  /// Blocos que se cruzam no mesmo dia dividem a largura da coluna:
  /// devolve a faixa de cada um e em quantas faixas o grupo se divide.
  static Map<GridEntry, (int, int)> lanes(List<GridEntry> entries) {
    final out = <GridEntry, (int, int)>{};
    final byDay = <int, List<GridEntry>>{};
    for (final e in entries) {
      (byDay[e.day] ??= []).add(e);
    }
    for (final list in byDay.values) {
      list.sort((a, b) {
        final c = a.start.compareTo(b.start);
        return c != 0 ? c : b.end.compareTo(a.end);
      });
      var group = <GridEntry, int>{};
      var ends = <int>[];
      void close() {
        for (final MapEntry(:key, :value) in group.entries) {
          out[key] = (value, ends.length);
        }
        group = {};
        ends = [];
      }

      for (final e in list) {
        if (ends.isNotEmpty && ends.every((x) => x <= e.start)) close();
        var lane = ends.indexWhere((x) => x <= e.start);
        if (lane < 0) {
          lane = ends.length;
          ends.add(e.end);
        } else {
          ends[lane] = e.end;
        }
        group[e] = lane;
      }
      close();
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    var first = startHour;
    var last = endHour;
    for (final e in entries) {
      first = math.min(first, e.start ~/ 60);
      last = math.max(last, (e.end + 59) ~/ 60);
    }
    final hours = last - first;
    final lane = lanes(entries);
    final hasTop = days.any((d) => d.top.isNotEmpty);

    return LayoutBuilder(
      builder: (context, box) {
        final compact = box.maxWidth < 600;
        final gutter = compact ? 36.0 : 52.0;
        final col = (box.maxWidth - gutter) / days.length;
        return Column(
          children: [
            Row(
              children: [
                SizedBox(width: gutter),
                for (final (i, d) in days.indexed)
                  Expanded(child: _header(context, i, d, compact)),
              ],
            ),
            if (hasTop)
              Padding(
                padding: const EdgeInsets.only(top: Space.xs),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: gutter),
                    for (final d in days)
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: _gap),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: d.top,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: Space.sm),
            Expanded(
              child: LayoutBuilder(
                builder: (context, area) {
                  // Enche a altura que tem; se não couber, rola.
                  final hour = math.max(
                    minHourHeight,
                    (area.maxHeight - bottomPadding) / hours,
                  );
                  double y(int minute) => (minute - first * 60) * hour / 60;
                  return SingleChildScrollView(
                    padding: EdgeInsets.only(bottom: bottomPadding),
                    child: SizedBox(
                      height: hour * hours,
                      child: Stack(
                        children: [
                          for (var h = 0; h < hours; h++)
                            Positioned(
                              top: hour * h,
                              left: 0,
                              right: 0,
                              height: hour,
                              child: _row(context, first + h, h, gutter),
                            ),
                          for (var i = 0; i < days.length; i++)
                            Positioned(
                              left: gutter + col * i,
                              width: col,
                              top: 0,
                              bottom: 0,
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                excludeFromSemantics: true,
                                onTapUp: onEmptyTap == null
                                    ? null
                                    : (t) => onEmptyTap!(
                                        i,
                                        (first + t.localPosition.dy ~/ hour)
                                                .clamp(first, last - 1) *
                                            60,
                                      ),
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: days[i].selected
                                        ? scheme.primary.withValues(alpha: 0.05)
                                        : null,
                                    border: Border(
                                      left: BorderSide(
                                        color: scheme.outlineVariant,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          for (final (i, e) in entries.indexed)
                            Positioned(
                              key: ValueKey((e.id, e.day)),
                              left:
                                  gutter +
                                  col * e.day +
                                  _gap +
                                  (col - _gap * 2) * lane[e]!.$1 / lane[e]!.$2,
                              width: (col - _gap * 2) / lane[e]!.$2,
                              top: y(e.start) + 1,
                              height: math.max(18, y(e.end) - y(e.start) - 2),
                              child: Entrance(
                                index: i,
                                scale: true,
                                child: _EntryBox(
                                  entry: e,
                                  width: (col - _gap * 2) / lane[e]!.$2,
                                  height: math.max(
                                    18,
                                    y(e.end) - y(e.start) - 2,
                                  ),
                                ),
                              ),
                            ),
                          if (now case final now?)
                            for (final (i, d) in days.indexed)
                              if (d.today)
                                Positioned.fill(
                                  child: IgnorePointer(
                                    child: MinuteBuilder(
                                      builder: (_) => CustomPaint(
                                        painter: _NowPainter(
                                          y: y(now()),
                                          from: gutter + col * i,
                                          to: gutter + col * (i + 1),
                                          color: scheme.error,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _header(BuildContext context, int i, GridDay d, bool compact) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fg = d.selected
        ? scheme.onPrimary
        : d.today
        ? scheme.primary
        : scheme.onSurfaceVariant;
    return Semantics(
      button: onDayTap != null,
      selected: d.selected,
      label: d.semanticLabel ?? d.label,
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: _gap),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(Radii.md),
            onTap: onDayTap == null ? null : () => onDayTap!(i),
            child: AnimatedContainer(
              duration: Motion.of(context, Motion.quick),
              padding: const EdgeInsets.symmetric(vertical: 6),
              decoration: BoxDecoration(
                color: d.selected
                    ? scheme.primaryFill
                    : scheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(Radii.md),
                border: Border.all(
                  color: d.today ? scheme.primary : Colors.transparent,
                ),
              ),
              child: Column(
                children: [
                  Text(
                    d.label,
                    maxLines: 1,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: fg,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (d.number != null)
                    Text(
                      d.number!,
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: d.selected || d.today ? fg : scheme.onSurface,
                        height: 1.2,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Faixa de uma hora: fundo alternado, como num quadro de papel.
  Widget _row(BuildContext context, int hour, int index, double gutter) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: gutter,
          child: Padding(
            padding: const EdgeInsets.only(top: 2, right: 6),
            child: Text(
              gutter < 40 ? '${hour}h' : '${'$hour'.padLeft(2, '0')}:00',
              textAlign: TextAlign.right,
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
        Expanded(
          child: ColoredBox(
            color: index.isEven
                ? scheme.surfaceContainerHigh.withValues(alpha: 0.55)
                : Colors.transparent,
          ),
        ),
      ],
    );
  }
}

class _EntryBox extends StatelessWidget {
  const _EntryBox({
    required this.entry,
    required this.width,
    required this.height,
  });

  final GridEntry entry;
  final double width;
  final double height;

  /// Tamanho de letra em que a maior palavra cabe na largura do bloco (até
  /// um mínimo), para não quebrar "Matemátic-a" no celular.
  static double _fit(BuildContext context, String text, TextStyle s, double w) {
    final longest = text
        .split(RegExp(r'\s+'))
        .reduce((a, b) => b.length > a.length ? b : a);
    final p = TextPainter(
      text: TextSpan(text: longest, style: s),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final size = s.fontSize!;
    final fits = p.width <= w ? size : size * w / p.width;
    p.dispose();
    return fits.clamp(math.min(9.0, size), size);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final e = entry;
    final small = width < 96;
    final pad = small ? 4.0 : 8.0;
    // Feito: a cor recua para o fundo, o que falta fica em destaque.
    final solid = e.solid && !e.done;
    final fg = solid
        ? scheme.onPrimary
        : e.done || e.faded
        ? scheme.onSurfaceVariant
        : scheme.onSurface;
    final base =
        (small ? theme.textTheme.labelSmall : theme.textTheme.labelLarge)!
            .copyWith(
              color: fg,
              fontWeight: FontWeight.w600,
              letterSpacing: 0,
              height: 1.15,
            );
    // Espaço de dentro, sem as margens e a borda; em bloco bem curto a
    // letra diminui para a linha caber.
    final vpad = height < 28 ? 1.0 : 4.0;
    final inner = height - vpad * 2 - 2;
    final scaler = MediaQuery.textScalerOf(context);
    final fontSize = math.min(
      _fit(context, e.title, base, width - pad * 2 - 2),
      inner / 1.2 / (scaler.scale(10) / 10),
    );
    final style = base.copyWith(fontSize: fontSize);
    final line = scaler.scale(fontSize) * 1.15;
    final fitLines = math.max(1, inner ~/ line);
    final subtitle = e.subtitle;
    final showSub = subtitle != null && subtitle.isNotEmpty && fitLines >= 3;
    return Semantics(
      button: true,
      label: e.semanticLabel,
      excludeSemantics: true,
      child: Tooltip(
        message: e.semanticLabel,
        excludeFromSemantics: true,
        waitDuration: const Duration(milliseconds: 500),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: e.onTap,
            borderRadius: BorderRadius.circular(Radii.sm),
            child: AnimatedContainer(
              duration: Motion.of(context, Motion.quick),
              clipBehavior: Clip.hardEdge,
              padding: EdgeInsets.symmetric(horizontal: pad, vertical: vpad),
              decoration: BoxDecoration(
                color: solid
                    ? colorFill(e.color)
                    : Color.alphaBlend(
                        e.color.withValues(
                          alpha: e.done || e.faded ? 0.12 : 0.26,
                        ),
                        scheme.surfaceContainer,
                      ),
                borderRadius: BorderRadius.circular(Radii.sm),
                border: Border.all(
                  color: e.color.withValues(
                    alpha: e.done || e.faded ? 0.35 : 0.8,
                  ),
                ),
              ),
              child: Stack(
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Flexible(
                        child: Text(
                          e.title,
                          maxLines: showSub
                              ? math.min(2, fitLines - 1)
                              : fitLines,
                          overflow: TextOverflow.ellipsis,
                          style: style,
                        ),
                      ),
                      if (showSub)
                        Flexible(
                          child: Text(
                            subtitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: style.copyWith(
                              fontWeight: FontWeight.w400,
                              fontSize: math.max(9, fontSize - 1.5),
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (e.done)
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: Icon(
                        Icons.check_circle,
                        size: small ? 12 : 16,
                        color: scheme.success,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NowPainter extends CustomPainter {
  _NowPainter({
    required this.y,
    required this.from,
    required this.to,
    required this.color,
  });

  final double y;
  final double from;
  final double to;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (y < 0 || y > size.height) return;
    final p = Paint()
      ..color = color
      ..strokeWidth = 2;
    canvas.drawLine(Offset(from, y), Offset(to, y), p);
    canvas.drawCircle(Offset(from + 1, y), 4, p);
  }

  @override
  bool shouldRepaint(_NowPainter o) =>
      o.y != y || o.from != from || o.to != to || o.color != color;
}
