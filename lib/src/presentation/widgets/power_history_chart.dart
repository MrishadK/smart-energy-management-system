import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../themes/app_theme.dart';

/// A single timestamped sample plotted in [PowerHistoryChart].
class TelemetryChartPoint {
  final double value;
  final DateTime? timestamp;
  final String? detail;

  const TelemetryChartPoint({
    required this.value,
    this.timestamp,
    this.detail,
  });
}

/// Interactive, touch-scrubbable telemetry chart with clear Y-axis values,
/// X-axis timestamps, optional comparison overlay, and threshold reference line.
class PowerHistoryChart extends StatefulWidget {
  final double height;
  final List<TelemetryChartPoint> points;
  final List<double> dataPoints; // fallback if points is empty
  final List<TelemetryChartPoint>? secondaryPoints;
  final String unit;
  final int fractionDigits;
  final Color? lineColor;
  final Color? secondaryColor;
  final String? primaryLabel;
  final String? secondaryLabel;
  final double? minSpan;
  final double? minFloor;
  final double? referenceValue;
  final String? referenceLabel;
  final ValueChanged<TelemetryChartPoint?>? onSelectionChanged;

  const PowerHistoryChart({
    super.key,
    this.height = 175,
    this.points = const [],
    this.dataPoints = const [],
    this.secondaryPoints,
    this.unit = '',
    this.fractionDigits = 1,
    this.lineColor,
    this.secondaryColor,
    this.primaryLabel,
    this.secondaryLabel,
    this.minSpan,
    this.minFloor,
    this.referenceValue,
    this.referenceLabel,
    this.onSelectionChanged,
  });

  @override
  State<PowerHistoryChart> createState() => _PowerHistoryChartState();
}

class _PowerHistoryChartState extends State<PowerHistoryChart> {
  int? _selectedIndex;

  List<TelemetryChartPoint> get _resolvedPoints {
    if (widget.points.isNotEmpty) return widget.points;
    return [
      for (final v in widget.dataPoints) TelemetryChartPoint(value: v),
    ];
  }

  @override
  void didUpdateWidget(covariant PowerHistoryChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    final len = _resolvedPoints.length;
    if (_selectedIndex != null && _selectedIndex! >= len) {
      _selectedIndex = len > 0 ? len - 1 : null;
    }
  }

  void _scrubTo(double dx, double plotWidth) {
    final pts = _resolvedPoints;
    if (pts.isEmpty || plotWidth <= 0) return;
    final ratio = (dx / plotWidth).clamp(0.0, 1.0);
    final idx = pts.length == 1
        ? 0
        : (ratio * (pts.length - 1)).round().clamp(0, pts.length - 1);
    if (idx != _selectedIndex) {
      HapticFeedback.selectionClick();
      setState(() => _selectedIndex = idx);
      widget.onSelectionChanged?.call(pts[idx]);
    }
  }

  void _clearSelection() {
    if (_selectedIndex == null) return;
    setState(() => _selectedIndex = null);
    widget.onSelectionChanged?.call(null);
  }

  String _formatTimestamp(DateTime? dt) {
    if (dt == null) return 'Sample';
    final local = dt.toLocal();
    final now = DateTime.now();
    final sameDay = local.year == now.year &&
        local.month == now.month &&
        local.day == now.day;
    if (sameDay) {
      return DateFormat('h:mm:ss a').format(local);
    }
    return DateFormat('MMM d, h:mm a').format(local);
  }

  String _formatAxisTime(DateTime? dt, Duration totalSpan) {
    if (dt == null) return '';
    final local = dt.toLocal();
    if (totalSpan.inHours >= 36) {
      return DateFormat('MMM d').format(local);
    }
    return DateFormat('h:mm a').format(local);
  }

  @override
  Widget build(BuildContext context) {
    final pts = _resolvedPoints;
    final color = widget.lineColor ?? AppColors.primary;
    final secColor = widget.secondaryColor ?? AppColors.grid;
    final secPts = widget.secondaryPoints;
    final selected = (_selectedIndex != null && _selectedIndex! < pts.length)
        ? pts[_selectedIndex!]
        : null;
    final selectedSec = (secPts != null &&
            _selectedIndex != null &&
            _selectedIndex! < secPts.length)
        ? secPts[_selectedIndex!]
        : null;

    Duration span = Duration.zero;
    if (pts.length >= 2 &&
        pts.first.timestamp != null &&
        pts.last.timestamp != null) {
      span = pts.last.timestamp!.difference(pts.first.timestamp!).abs();
    }

    const rightAxisWidth = 44.0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // ─── Inspection Readout / Interactive Prompt ───────────────
        AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: selected != null
                ? color.withValues(alpha: AppColors.isDark ? 0.14 : 0.08)
                : AppColors.secondarySurface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected != null
                  ? color.withValues(alpha: 0.35)
                  : AppColors.border,
            ),
          ),
          child: selected != null
              ? Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: color,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 10,
                        runSpacing: 2,
                        children: [
                          Text(
                            '${selected.value.toStringAsFixed(widget.fractionDigits)} ${widget.unit}',
                            style: GoogleFonts.jetBrainsMono(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: AppColors.textPrimary,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          if (selectedSec != null &&
                              widget.secondaryLabel != null)
                            Text(
                              '${widget.secondaryLabel}: ${selectedSec.value.toStringAsFixed(widget.fractionDigits)} ${widget.unit}',
                              style: GoogleFonts.jetBrainsMono(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: secColor,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          if (selected.detail != null)
                            Text(
                              selected.detail!,
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: color,
                              ),
                            ),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          _formatTimestamp(selected.timestamp),
                          style: GoogleFonts.jetBrainsMono(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(width: 8),
                    GestureDetector(
                      onTap: _clearSelection,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.cardBackground,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Text(
                          'Live',
                          style: GoogleFonts.inter(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                    ),
                  ],
                )
              : Row(
                  children: [
                    Icon(
                      Icons.touch_app_rounded,
                      size: 14,
                      color: AppColors.textMuted,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        pts.length < 2
                            ? 'Waiting for enough samples to plot trend'
                            : 'Slide or tap graph to inspect reading & time',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ),
                    if (pts.isNotEmpty && pts.last.timestamp != null)
                      Text(
                        _formatTimestamp(pts.last.timestamp),
                        style: GoogleFonts.jetBrainsMono(
                          fontSize: 10,
                          color: AppColors.textMuted,
                        ),
                      ),
                  ],
                ),
        ),
        const SizedBox(height: 12),

        // ─── Interactive Plot Canvas ─────────────────────────────
        LayoutBuilder(
          builder: (context, constraints) {
            final plotWidth = math.max(40.0, constraints.maxWidth - rightAxisWidth);
            return GestureDetector(
              key: const ValueKey('chart_plot_gesture'),
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => _scrubTo(d.localPosition.dx, plotWidth),
              onHorizontalDragStart: (d) =>
                  _scrubTo(d.localPosition.dx, plotWidth),
              onHorizontalDragUpdate: (d) =>
                  _scrubTo(d.localPosition.dx, plotWidth),
              onLongPressStart: (d) => _scrubTo(d.localPosition.dx, plotWidth),
              onLongPressMoveUpdate: (d) =>
                  _scrubTo(d.localPosition.dx, plotWidth),
              child: SizedBox(
                height: widget.height,
                width: constraints.maxWidth,
                child: CustomPaint(
                  painter: _InteractiveChartPainter(
                    points: pts,
                    secondaryPoints: secPts,
                    selectedIndex: _selectedIndex,
                    lineColor: color,
                    secondaryColor: secColor,
                    borderColor: AppColors.border,
                    mutedColor: AppColors.textMuted,
                    surfaceColor: AppColors.surface,
                    textPrimaryColor: AppColors.textPrimary,
                    unit: widget.unit,
                    fractionDigits: widget.fractionDigits,
                    rightAxisWidth: rightAxisWidth,
                    minSpan: widget.minSpan,
                    minFloor: widget.minFloor,
                    referenceValue: widget.referenceValue,
                    referenceLabel: widget.referenceLabel,
                  ),
                ),
              ),
            );
          },
        ),

        // ─── Bottom X-Axis Time Labels ───────────────────────────
        if (pts.length >= 2 &&
            pts.first.timestamp != null &&
            pts.last.timestamp != null) ...[
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.only(right: rightAxisWidth),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  _formatAxisTime(pts.first.timestamp, span),
                  style: GoogleFonts.jetBrainsMono(
                    fontSize: 10,
                    color: AppColors.textMuted,
                  ),
                ),
                Text(
                  _formatAxisTime(pts[pts.length ~/ 2].timestamp, span),
                  style: GoogleFonts.jetBrainsMono(
                    fontSize: 10,
                    color: AppColors.textMuted,
                  ),
                ),
                Text(
                  _formatAxisTime(pts.last.timestamp, span),
                  style: GoogleFonts.jetBrainsMono(
                    fontSize: 10,
                    color: AppColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ],

        // Optional dual-series legend
        if (secPts != null &&
            widget.primaryLabel != null &&
            widget.secondaryLabel != null) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              _LegendItem(color: color, label: widget.primaryLabel!),
              const SizedBox(width: 16),
              _LegendItem(color: secColor, label: widget.secondaryLabel!),
            ],
          ),
        ],
      ],
    );
  }
}

class _LegendItem extends StatelessWidget {
  final Color color;
  final String label;
  const _LegendItem({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 3,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: AppColors.textSecondary,
          ),
        ),
      ],
    );
  }
}

class _InteractiveChartPainter extends CustomPainter {
  final List<TelemetryChartPoint> points;
  final List<TelemetryChartPoint>? secondaryPoints;
  final int? selectedIndex;
  final Color lineColor;
  final Color secondaryColor;
  final Color borderColor;
  final Color mutedColor;
  final Color surfaceColor;
  final Color textPrimaryColor;
  final String unit;
  final int fractionDigits;
  final double rightAxisWidth;
  final double? minSpan;
  final double? minFloor;
  final double? referenceValue;
  final String? referenceLabel;

  _InteractiveChartPainter({
    required this.points,
    required this.secondaryPoints,
    required this.selectedIndex,
    required this.lineColor,
    required this.secondaryColor,
    required this.borderColor,
    required this.mutedColor,
    required this.surfaceColor,
    required this.textPrimaryColor,
    required this.unit,
    required this.fractionDigits,
    required this.rightAxisWidth,
    required this.minSpan,
    required this.minFloor,
    required this.referenceValue,
    required this.referenceLabel,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final plotWidth = math.max(10.0, size.width - rightAxisWidth);
    const topPad = 8.0;
    const bottomPad = 6.0;
    final plotHeight = math.max(10.0, size.height - topPad - bottomPad);

    // Subtle horizontal grid lines
    final gridPaint = Paint()
      ..color = borderColor.withValues(alpha: AppColors.isDark ? 0.55 : 0.7)
      ..strokeWidth = 0.8;

    const numLines = 3;
    for (var i = 0; i < numLines; i++) {
      final y = topPad + (plotHeight * i / (numLines - 1));
      _drawDashedHorizontal(canvas, 0, plotWidth, y, gridPaint);
    }

    if (points.length < 2) {
      final emptyPaint = Paint()
        ..color = mutedColor.withValues(alpha: 0.3)
        ..strokeWidth = 1.2;
      canvas.drawLine(
        Offset(0, topPad + plotHeight),
        Offset(plotWidth, topPad + plotHeight),
        emptyPaint,
      );
      return;
    }

    final allValues = <double>[
      for (final p in points) p.value,
      if (secondaryPoints != null)
        for (final p in secondaryPoints!) p.value,
    ];

    var rawMax = allValues.reduce(math.max);
    var rawMin = allValues.reduce(math.min);
    if (minFloor != null) {
      rawMin = math.min(rawMin, minFloor!);
    }

    var span = rawMax - rawMin;
    if (minSpan != null && span < minSpan!) {
      final center = (rawMax + rawMin) / 2;
      rawMin = minFloor != null
          ? math.max(minFloor!, center - minSpan! / 2)
          : center - minSpan! / 2;
      rawMax = rawMin + minSpan!;
      span = rawMax - rawMin;
    } else if (span == 0) {
      span = math.max(1.0, rawMax.abs() * 0.2);
      rawMax += span * 0.5;
      rawMin = minFloor != null
          ? math.max(minFloor!, rawMin - span * 0.5)
          : rawMin - span * 0.5;
    } else {
      final pad = span * 0.14;
      rawMax += pad;
      rawMin = minFloor != null
          ? math.max(minFloor!, rawMin - pad * 0.4)
          : rawMin - pad;
    }

    final displayRange = math.max(0.001, rawMax - rawMin);

    double getY(double val) {
      final norm = ((val - rawMin) / displayRange).clamp(0.0, 1.0);
      return topPad + plotHeight - (norm * plotHeight);
    }

    // Draw right Y-axis labels
    _drawAxisLabel(
      canvas,
      _fmtAxisNum(rawMax),
      Offset(plotWidth + 6, topPad - 5),
      mutedColor,
    );
    _drawAxisLabel(
      canvas,
      _fmtAxisNum((rawMax + rawMin) / 2),
      Offset(plotWidth + 6, topPad + plotHeight / 2 - 5),
      mutedColor,
    );
    _drawAxisLabel(
      canvas,
      _fmtAxisNum(rawMin),
      Offset(plotWidth + 6, topPad + plotHeight - 6),
      mutedColor,
    );

    // Optional threshold reference line
    if (referenceValue != null &&
        referenceValue! >= rawMin &&
        referenceValue! <= rawMax) {
      final ry = getY(referenceValue!);
      final refPaint = Paint()
        ..color = AppColors.warning.withValues(alpha: 0.55)
        ..strokeWidth = 1.1;
      _drawDashedHorizontal(canvas, 0, plotWidth, ry, refPaint);
      if (referenceLabel != null) {
        _drawAxisLabel(
          canvas,
          referenceLabel!,
          Offset(4, math.max(2, ry - 13)),
          AppColors.warning,
        );
      }
    }

    // Secondary curve first (if present)
    if (secondaryPoints != null && secondaryPoints!.length >= 2) {
      _drawSeries(
        canvas: canvas,
        pts: secondaryPoints!,
        plotWidth: plotWidth,
        bottomY: topPad + plotHeight,
        getY: getY,
        color: secondaryColor,
        fillAlphaTop: 0.14,
        strokeWidth: 2.0,
      );
    }

    // Primary curve
    _drawSeries(
      canvas: canvas,
      pts: points,
      plotWidth: plotWidth,
      bottomY: topPad + plotHeight,
      getY: getY,
      color: lineColor,
      fillAlphaTop: AppColors.isDark ? 0.28 : 0.18,
      strokeWidth: 2.5,
    );

    // Active / selected point or latest tail marker
    final dx = plotWidth / (points.length - 1);
    if (selectedIndex != null &&
        selectedIndex! >= 0 &&
        selectedIndex! < points.length) {
      final sx = selectedIndex! * dx;
      final sy = getY(points[selectedIndex!].value);

      // Vertical crosshair
      final crossPaint = Paint()
        ..color = textPrimaryColor.withValues(alpha: 0.35)
        ..strokeWidth = 1.2;
      _drawDashedVertical(canvas, sx, topPad, topPad + plotHeight, crossPaint);

      // Secondary highlight ring
      if (secondaryPoints != null && selectedIndex! < secondaryPoints!.length) {
        final sdx = plotWidth / (secondaryPoints!.length - 1);
        final ssx = selectedIndex! * sdx;
        final ssy = getY(secondaryPoints![selectedIndex!].value);
        canvas.drawCircle(
          Offset(ssx, ssy),
          5,
          Paint()..color = secondaryColor,
        );
        canvas.drawCircle(
          Offset(ssx, ssy),
          5,
          Paint()
            ..color = surfaceColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.8,
        );
      }

      // Primary glowing marker
      canvas.drawCircle(
        Offset(sx, sy),
        9,
        Paint()..color = lineColor.withValues(alpha: 0.22),
      );
      canvas.drawCircle(Offset(sx, sy), 5, Paint()..color = lineColor);
      canvas.drawCircle(
        Offset(sx, sy),
        5,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8,
      );
    } else {
      final lx = plotWidth;
      final ly = getY(points.last.value);
      canvas.drawCircle(
        Offset(lx, ly),
        7,
        Paint()..color = lineColor.withValues(alpha: 0.18),
      );
      canvas.drawCircle(Offset(lx, ly), 3.8, Paint()..color = lineColor);
      canvas.drawCircle(
        Offset(lx, ly),
        3.8,
        Paint()
          ..color = surfaceColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }
  }

  void _drawSeries({
    required Canvas canvas,
    required List<TelemetryChartPoint> pts,
    required double plotWidth,
    required double bottomY,
    required double Function(double) getY,
    required Color color,
    required double fillAlphaTop,
    required double strokeWidth,
  }) {
    final path = Path();
    final dx = plotWidth / (pts.length - 1);
    path.moveTo(0, getY(pts[0].value));

    for (var i = 0; i < pts.length - 1; i++) {
      final x1 = i * dx;
      final y1 = getY(pts[i].value);
      final x2 = (i + 1) * dx;
      final y2 = getY(pts[i + 1].value);
      final cx = (x1 + x2) / 2;
      path.cubicTo(cx, y1, cx, y2, x2, y2);
    }

    final fillPath = Path.from(path)
      ..lineTo(plotWidth, bottomY)
      ..lineTo(0, bottomY)
      ..close();

    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          color.withValues(alpha: fillAlphaTop),
          color.withValues(alpha: 0.02),
          color.withValues(alpha: 0.0),
        ],
        stops: const [0.0, 0.72, 1.0],
      ).createShader(Rect.fromLTWH(0, 0, plotWidth, bottomY))
      ..style = PaintingStyle.fill;
    canvas.drawPath(fillPath, fillPaint);

    final glowPaint = Paint()
      ..color = color.withValues(alpha: AppColors.isDark ? 0.18 : 0.08)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5.5
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(path, glowPaint);

    final strokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(path, strokePaint);
  }

  void _drawDashedHorizontal(
      Canvas canvas, double x1, double x2, double y, Paint paint) {
    const dash = 4.0;
    const gap = 4.0;
    var x = x1;
    while (x < x2) {
      canvas.drawLine(
        Offset(x, y),
        Offset(math.min(x + dash, x2), y),
        paint,
      );
      x += dash + gap;
    }
  }

  void _drawDashedVertical(
      Canvas canvas, double x, double y1, double y2, Paint paint) {
    const dash = 4.0;
    const gap = 3.5;
    var y = y1;
    while (y < y2) {
      canvas.drawLine(
        Offset(x, y),
        Offset(x, math.min(y + dash, y2)),
        paint,
      );
      y += dash + gap;
    }
  }

  String _fmtAxisNum(double v) {
    if (v.abs() >= 100 || fractionDigits == 0) {
      return v.toStringAsFixed(0);
    }
    return v.toStringAsFixed(1);
  }

  void _drawAxisLabel(
      Canvas canvas, String text, Offset position, Color color) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: GoogleFonts.jetBrainsMono(
          color: color.withValues(alpha: 0.85),
          fontSize: 9.5,
          fontWeight: FontWeight.w600,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(canvas, position);
  }

  @override
  bool shouldRepaint(covariant _InteractiveChartPainter old) {
    return old.selectedIndex != selectedIndex ||
        old.points.length != points.length ||
        old.lineColor != lineColor ||
        old.borderColor != borderColor ||
        (points.isNotEmpty &&
            old.points.isNotEmpty &&
            old.points.last.value != points.last.value);
  }
}
