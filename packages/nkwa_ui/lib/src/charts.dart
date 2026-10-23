import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'theme.dart';
import 'tokens.dart';

/// One series of values aligned to the chart's x labels.
class ChartSeries {
  const ChartSeries(this.name, this.values);
  final String name;
  final List<double?> values; // null = no data that day
}

typedef ValueFormat = String Function(double v);

/// Bar chart (single or stacked). Thin bars, 4 px rounded data-end, 2 px
/// surface gap between stacked segments, recessive grid, one axis.
/// Hover (desktop) or tap (touch) shows a tooltip for the column.
class NkwaBarChart extends StatefulWidget {
  const NkwaBarChart({super.key, required this.labels, required this.series, required this.format, this.height = 200});
  final List<String> labels;
  final List<ChartSeries> series;
  final ValueFormat format;
  final double height;

  @override
  State<NkwaBarChart> createState() => _NkwaBarChartState();
}

class _NkwaBarChartState extends State<NkwaBarChart> {
  int? _hover;

  @override
  Widget build(BuildContext context) => _ChartFrame(
        labels: widget.labels,
        series: widget.series,
        format: widget.format,
        height: widget.height,
        hover: _hover,
        onHover: (i) => setState(() => _hover = i),
        painter: (ui, max) => _BarPainter(widget.series, ui, max, _hover),
        stacked: true,
      );
}

/// Line chart with an optional dashed target line (e.g. the 25-minute wait goal).
class NkwaLineChart extends StatefulWidget {
  const NkwaLineChart({super.key, required this.labels, required this.series, required this.format, this.target, this.targetLabel, this.height = 200});
  final List<String> labels;
  final List<ChartSeries> series;
  final ValueFormat format;
  final double? target;
  final String? targetLabel;
  final double height;

  @override
  State<NkwaLineChart> createState() => _NkwaLineChartState();
}

class _NkwaLineChartState extends State<NkwaLineChart> {
  int? _hover;

  @override
  Widget build(BuildContext context) => _ChartFrame(
        labels: widget.labels,
        series: widget.series,
        format: widget.format,
        height: widget.height,
        hover: _hover,
        onHover: (i) => setState(() => _hover = i),
        minMax: widget.target,
        painter: (ui, max) => _LinePainter(widget.series, ui, max, _hover, widget.target),
        footer: widget.target == null
            ? null
            : Text('- - - ${widget.targetLabel ?? 'Target'}: ${widget.format(widget.target!)}',
                style: Theme.of(context).textTheme.bodySmall),
      );
}

class _ChartFrame extends StatelessWidget {
  const _ChartFrame({
    required this.labels,
    required this.series,
    required this.format,
    required this.height,
    required this.hover,
    required this.onHover,
    required this.painter,
    this.stacked = false,
    this.minMax,
    this.footer,
  });
  final List<String> labels;
  final List<ChartSeries> series;
  final ValueFormat format;
  final double height;
  final int? hover;
  final ValueChanged<int?> onHover;
  final CustomPainter Function(BaobabPalette ui, double max) painter;
  final bool stacked;
  final double? minMax;
  final Widget? footer;

  double get _max {
    var m = minMax ?? 0;
    for (var i = 0; i < labels.length; i++) {
      final col = series.map((s) => s.values[i] ?? 0);
      m = math.max(m, stacked ? col.fold(0.0, (a, b) => a + b) : col.fold(0.0, math.max));
    }
    return m <= 0 ? 1 : _nice(m);
  }

  static double _nice(double v) {
    final mag = math.pow(10, (math.log(v) / math.ln10).floor()).toDouble();
    for (final f in [1, 2, 2.5, 5, 10]) {
      if (f * mag >= v) return f * mag;
    }
    return 10 * mag;
  }

  int? _index(Offset local, double width) {
    if (labels.isEmpty) return null;
    final i = (local.dx / width * labels.length).floor();
    return i.clamp(0, labels.length - 1);
  }

  @override
  Widget build(BuildContext context) {
    final ui = context.ui;
    final t = Theme.of(context).textTheme;
    final max = _max;
    final h = hover;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (series.length > 1)
        // Legend: always present for ≥ 2 series; identity never by colour alone.
        Padding(
          padding: const EdgeInsets.only(bottom: NkwaSpace.sm),
          child: Wrap(spacing: NkwaSpace.md, children: [
            for (var s = 0; s < series.length; s++)
              Row(mainAxisSize: MainAxisSize.min, children: [
                Container(width: 10, height: 10, decoration: BoxDecoration(color: ui.series[s % ui.series.length], borderRadius: BorderRadius.circular(2))),
                const SizedBox(width: NkwaSpace.xs),
                Text(series[s].name, style: t.labelMedium),
              ]),
          ]),
        ),
      SizedBox(
        height: 20,
        child: h == null
            ? Text('Max ${format(max)}', style: t.bodySmall)
            : Text(
                '${labels[h]}: ${[for (final s in series) '${series.length > 1 ? '${s.name} ' : ''}${s.values[h] == null ? '—' : format(s.values[h]!)}'].join(' · ')}',
                style: t.labelMedium),
      ),
      LayoutBuilder(builder: (context, c) {
        return MouseRegion(
          onHover: (e) => onHover(_index(e.localPosition, c.maxWidth)),
          onExit: (_) => onHover(null),
          child: GestureDetector(
            onTapDown: (e) => onHover(_index(e.localPosition, c.maxWidth)),
            child: Semantics(
              label: 'Chart: ${series.map((s) => s.name).join(', ')} over ${labels.length} days',
              child: CustomPaint(size: Size(c.maxWidth, height), painter: painter(ui, max)),
            ),
          ),
        );
      }),
      const SizedBox(height: NkwaSpace.xs),
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        if (labels.isNotEmpty) Text(labels.first, style: t.bodySmall),
        if (labels.length > 1) Text(labels.last, style: t.bodySmall),
      ]),
      if (footer != null) Padding(padding: const EdgeInsets.only(top: NkwaSpace.xs), child: footer),
    ]);
  }
}

void _grid(Canvas canvas, Size size, BaobabPalette ui) {
  final p = Paint()
    ..color = ui.border
    ..strokeWidth = 1;
  for (final f in [0.0, 0.5, 1.0]) {
    final y = size.height * (1 - f);
    canvas.drawLine(Offset(0, y), Offset(size.width, y), p);
  }
}

class _BarPainter extends CustomPainter {
  _BarPainter(this.series, this.ui, this.max, this.hover);
  final List<ChartSeries> series;
  final BaobabPalette ui;
  final double max;
  final int? hover;

  @override
  void paint(Canvas canvas, Size size) {
    _grid(canvas, size, ui);
    final n = series.first.values.length;
    if (n == 0) return;
    final slot = size.width / n;
    final w = math.min(24.0, slot * .6);
    for (var i = 0; i < n; i++) {
      if (hover == i) {
        canvas.drawRect(Rect.fromLTWH(i * slot, 0, slot, size.height), Paint()..color = ui.background); // hover tint
      }
      var base = size.height;
      final x = i * slot + (slot - w) / 2;
      final segs = [for (var s = 0; s < series.length; s++) (s, series[s].values[i] ?? 0)]..removeWhere((e) => e.$2 <= 0);
      for (var k = 0; k < segs.length; k++) {
        final (s, v) = segs[k];
        final hgt = v / max * size.height;
        final top = base - hgt;
        final bottom = base - (k > 0 ? 2 : 0); // 2 px surface gap above the segment below
        final isTop = k == segs.length - 1;
        if (bottom > top) {
          final r = RRect.fromRectAndCorners(Rect.fromLTRB(x, top, x + w, bottom),
              topLeft: isTop ? const Radius.circular(4) : Radius.zero, topRight: isTop ? const Radius.circular(4) : Radius.zero);
          canvas.drawRRect(r, Paint()..color = ui.series[s % ui.series.length]);
        }
        base = top;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _BarPainter old) => old.hover != hover || old.series != series || old.ui != ui;
}

class _LinePainter extends CustomPainter {
  _LinePainter(this.series, this.ui, this.max, this.hover, this.target);
  final List<ChartSeries> series;
  final BaobabPalette ui;
  final double max;
  final int? hover;
  final double? target;

  @override
  void paint(Canvas canvas, Size size) {
    _grid(canvas, size, ui);
    final n = series.first.values.length;
    if (n == 0) return;
    final slot = size.width / n;
    Offset pt(int i, double v) => Offset(i * slot + slot / 2, size.height - v / max * size.height);
    if (target != null) {
      final y = size.height - target! / max * size.height;
      final p = Paint()
        ..color = ui.mutedForeground
        ..strokeWidth = 1.5;
      for (double x = 0; x < size.width; x += 8) {
        canvas.drawLine(Offset(x, y), Offset(math.min(x + 4, size.width), y), p);
      }
    }
    if (hover != null) {
      canvas.drawLine(Offset(hover! * slot + slot / 2, 0), Offset(hover! * slot + slot / 2, size.height),
          Paint()..color = ui.border..strokeWidth = 1);
    }
    for (var s = 0; s < series.length; s++) {
      final c = ui.series[s % ui.series.length];
      final line = Paint()
        ..color = c
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;
      Path? path;
      for (var i = 0; i < n; i++) {
        final v = series[s].values[i];
        if (v == null) {
          path = null; // gap for missing days, never interpolate
          continue;
        }
        final p = pt(i, v);
        if (path == null) {
          path = Path()..moveTo(p.dx, p.dy);
          canvas.drawCircle(p, 2, Paint()..color = c);
        } else {
          path.lineTo(p.dx, p.dy);
          canvas.drawPath(path, line);
        }
        if (hover == i) {
          canvas.drawCircle(p, 6, Paint()..color = ui.surface); // 2 px surface ring
          canvas.drawCircle(p, 4, Paint()..color = c);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _LinePainter old) => old.hover != hover || old.series != series || old.ui != ui;
}
