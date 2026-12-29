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
    this.done = false,
    this.faded = false,
    this.warning = false,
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

  final bool done;

  /// Só o texto, sem fundo (pausas e rotinas previstas).
  final bool faded;

  /// Colide com outra atividade: ganha um sinal de atenção.
  final bool warning;
  final String semanticLabel;
  final VoidCallback onTap;
}

/// Quadro da semana: horas nas linhas, dias nas colunas e blocos no lugar.
///
/// Visual calmo de propósito: blocos num tom suave, sem borda, com o nome no
/// centro; das linhas, só um fio por hora.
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

  static const _gap = 3.0;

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
                              child: _row(context, first + h, gutter),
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
                              ),
                            ),
                          // Atrás dos blocos, para não riscar o texto.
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
                          for (final e in entries)
                            Positioned(
                              key: ValueKey((e.id, e.day)),
                              left:
                                  gutter +
                                  col * e.day +
                                  _gap +
                                  (col - _gap * 2) * lane[e]!.$1 / lane[e]!.$2,
                              width: (col - _gap * 2) / lane[e]!.$2,
                              top: y(e.start) + 1.5,
                              height: math.max(18, y(e.end) - y(e.start) - 3),
                              child: Entrance(
                                index: e.day * 2,
                                scale: true,
                                child: _EntryBox(
                                  entry: e,
                                  width: (col - _gap * 2) / lane[e]!.$2,
                                  height: math.max(
                                    18,
                                    y(e.end) - y(e.start) - 3,
                                  ),
                                ),
                              ),
                            ),
                          // Só a ponta por cima, na beirada do bloco.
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
                                          mark: true,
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
        ? scheme.onPrimaryContainer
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
                color: scheme.primaryContainer.withValues(
                  alpha: d.selected ? 1 : 0,
                ),
                borderRadius: BorderRadius.circular(Radii.md),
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

  /// Uma hora: o número na margem e um fio bem leve.
  Widget _row(BuildContext context, int hour, double gutter) {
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
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(
                  color: scheme.outlineVariant.withValues(alpha: 0.5),
                ),
              ),
            ),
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
    // Feito ou pausa: recua. O que falta fica em destaque.
    final quiet = e.done || e.faded;
    final fg = quiet ? scheme.onSurfaceVariant : scheme.onSurface;
    final base =
        (small ? theme.textTheme.labelSmall : theme.textTheme.labelLarge)!
            .copyWith(
              color: fg,
              fontWeight: quiet ? FontWeight.w400 : FontWeight.w500,
              letterSpacing: 0,
              height: 1.15,
            );
    // Espaço de dentro, sem as margens; em bloco bem curto a
    // letra diminui para a linha caber.
    final vpad = height < 28 ? 1.0 : 4.0;
    final inner = height - vpad * 2;
    final scaler = MediaQuery.textScalerOf(context);
    final fontSize = math.min(
      _fit(context, e.title, base, width - pad * 2),
      inner / 1.2 / (scaler.scale(10) / 10),
    );
    final style = base.copyWith(fontSize: fontSize);
    final line = scaler.scale(fontSize) * 1.15;
    final fitLines = math.max(1, inner ~/ line);
    final subtitle = e.subtitle;
    final showSub = subtitle != null && subtitle.isNotEmpty && fitLines >= 3;
    // Sem espaço para o "feito" embaixo do nome: fica só o texto apagado.
    final checkSize = small ? 12.0 : 16.0;
    final showCheck = e.done && !showSub && inner >= line * 2 + checkSize;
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
                // Opaco, para as linhas das horas não cruzarem o texto.
                color: e.faded
                    ? scheme.surface
                    : Color.alphaBlend(
                        e.color.withValues(alpha: e.done ? 0.07 : 0.2),
                        scheme.surface,
                      ),
                borderRadius: BorderRadius.circular(Radii.sm),
              ),
              foregroundDecoration: e.warning
                  ? BoxDecoration(
                      borderRadius: BorderRadius.circular(Radii.sm),
                      border: Border.all(color: scheme.warning),
                    )
                  : null,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Flexible(
                    child: Text(
                      e.title,
                      textAlign: TextAlign.center,
                      maxLines: showSub || showCheck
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
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: style.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontWeight: FontWeight.w400,
                          fontSize: math.max(9, fontSize - 1.5),
                        ),
                      ),
                    ),
                  if (showCheck)
                    Icon(Icons.check, size: checkSize, color: scheme.success),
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
    this.mark = false,
  });

  /// Só a bolinha e um traço curto, em vez da linha toda.
  final bool mark;
  final double y;
  final double from;
  final double to;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (y < 0 || y > size.height) return;
    final p = Paint()
      ..color = color
      ..strokeWidth = 1.5;
    canvas.drawLine(Offset(from, y), Offset(mark ? from + 10 : to, y), p);
    canvas.drawCircle(Offset(from, y), 3, p);
  }

  @override
  bool shouldRepaint(_NowPainter o) =>
      o.y != y || o.from != from || o.to != to || o.color != color;
}
