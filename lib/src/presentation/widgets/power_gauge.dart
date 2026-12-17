import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../data/services/sun_tracking_service.dart';
import '../themes/app_theme.dart';

/// Animated arc gauge for displaying real-time power output with gradient glow
class PowerGauge extends ConsumerStatefulWidget {
  final double? watts;
  final double maxWatts;
  final double size;

  const PowerGauge({
    super.key,
    required this.watts,
    this.maxWatts = 1000.0,
    this.size = 200,
  });

  @override
  ConsumerState<PowerGauge> createState() => _PowerGaugeState();
}

class _PowerGaugeState extends ConsumerState<PowerGauge>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _animation;
  double _previousWatts = 0;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    );
    _animation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
    );
    _previousWatts = widget.watts ?? 0;
  }

  @override
  void didUpdateWidget(covariant PowerGauge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.watts != widget.watts) {
      _previousWatts = oldWidget.watts ?? 0;
      _controller
        ..reset()
        ..forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sunStateAsync = ref.watch(sunTrackingProvider);
    final sunState = sunStateAsync.value ?? SunTrackingState.initial();

    return CustomPaint(
      size: Size(widget.size, widget.size / 2),
      painter: _PowerGaugePainter(
        watts: widget.watts,
        maxWatts: widget.maxWatts,
        animation: _animation,
        previousWatts: _previousWatts,
        primaryColor: AppColors.primary,
        accentColor: AppColors.accent,
        successColor: AppColors.success,
        borderColor: AppColors.border,
        textColor: AppColors.textPrimary,
        bgColor: AppColors.secondarySurface,
        sunProgress: sunState.sunProgress,
        isNight: sunState.isNight,
      ),
    );
  }
}

class _PowerGaugePainter extends CustomPainter {
  final double? watts;
  final double maxWatts;
  final Animation<double> animation;
  final double previousWatts;
  final Color primaryColor;
  final Color accentColor;
  final Color successColor;
  final Color borderColor;
  final Color textColor;
  final Color bgColor;
  final double sunProgress;
  final bool isNight;

  _PowerGaugePainter({
    required this.watts,
    required this.maxWatts,
    required this.animation,
    required this.previousWatts,
    required this.primaryColor,
    required this.accentColor,
    required this.successColor,
    required this.borderColor,
    required this.textColor,
    required this.bgColor,
    required this.sunProgress,
    required this.isNight,
  }) : super(repaint: animation);

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height);
    final radius = (size.width / 2) * 0.85;

    // Background arc
    final backgroundArcPaint = Paint()
      ..color = borderColor.withValues(alpha: AppColors.isDark ? 0.12 : 0.30)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 18
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      math.pi,
      math.pi,
      false,
      backgroundArcPaint,
    );

    // Animated foreground arc with premium gradient
    final targetWatts = watts ?? 0.0;
    final animatedWatts =
        previousWatts + (targetWatts - previousWatts) * animation.value;
    final progress = (animatedWatts / maxWatts).clamp(0.0, 1.0);
    final sweepAngle = math.pi * progress;

    if (sweepAngle > 0) {
      final rect = Rect.fromCircle(center: center, radius: radius);

      // Sweep gradient along the arc path
      final gradient = SweepGradient(
        colors: [
          primaryColor.withValues(alpha: 0.5),
          primaryColor,
          accentColor,
        ],
        stops: const [0.0, 0.5, 1.0],
        startAngle: math.pi,
        endAngle: math.pi * 2,
      );

      final foregroundArcPaint = Paint()
        ..shader = gradient.createShader(rect)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 18
        ..strokeCap = StrokeCap.round;

      canvas.drawArc(rect, math.pi, sweepAngle, false, foregroundArcPaint);

      // Add a subtle outer neon glow overlay
      final glowPaint = Paint()
        ..color = primaryColor.withValues(alpha: AppColors.isDark ? 0.20 : 0.08)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 30
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(rect, math.pi, sweepAngle, false, glowPaint);
    }

    // Inner decorative ring
    final innerRingPaint = Paint()
      ..color = borderColor.withValues(alpha: AppColors.isDark ? 0.08 : 0.15)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius * 0.70),
      math.pi,
      math.pi,
      false,
      innerRingPaint,
    );

    // Tick marks
    for (var i = 0; i <= 10; i++) {
      final angle = math.pi + (math.pi * i / 10);
      final outerR = radius + 14;
      final innerR = radius + 8;
      final isMajor = i % 5 == 0;
      final outer = Offset(
        center.dx + outerR * math.cos(angle),
        center.dy + outerR * math.sin(angle),
      );
      final inner = Offset(
        center.dx + innerR * math.cos(angle),
        center.dy + innerR * math.sin(angle),
      );
      canvas.drawLine(
        inner,
        outer,
        Paint()
          ..color = borderColor.withValues(alpha: isMajor ? 0.35 : 0.15)
          ..strokeWidth = isMajor ? 2.0 : 1.0
          ..strokeCap = StrokeCap.round,
      );
    }

    // Draw Sun or Moon based on progress
    final iconAngle = math.pi + (math.pi * sunProgress);
    final iconRadius = radius + 26;
    final iconX = center.dx + iconRadius * math.cos(iconAngle);
    final iconY = center.dy + iconRadius * math.sin(iconAngle);

    final iconPainter = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(
          isNight
              ? Icons.nightlight_round.codePoint
              : Icons.wb_sunny_rounded.codePoint,
        ),
        style: TextStyle(
          fontSize: 18,
          fontFamily: Icons.wb_sunny_rounded.fontFamily,
          color: isNight ? const Color(0xFFD4D4D8) : const Color(0xFFF59E0B),
        ),
      ),
      textDirection: TextDirection.ltr,
    );
    iconPainter.layout();
    iconPainter.paint(
      canvas,
      Offset(iconX - iconPainter.width / 2, iconY - iconPainter.height / 2),
    );

    // Wattage Value (or Unavailable if null)
    if (watts == null) {
      final unavailPainter = TextPainter(
        text: TextSpan(
          text: 'Unavailable',
          style: GoogleFonts.inter(
            color: borderColor,
            fontSize: radius * 0.22,
            fontWeight: FontWeight.w700,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      unavailPainter.paint(
        canvas,
        Offset(
          center.dx - unavailPainter.width / 2,
          center.dy - unavailPainter.height - 18,
        ),
      );
      return;
    }

    final textStyle = GoogleFonts.jetBrainsMono(
      color: textColor,
      fontSize: radius * 0.34,
      fontWeight: FontWeight.w800,
      letterSpacing: -1.0,
    );
    final textSpan = TextSpan(
      text: animatedWatts.toStringAsFixed(1),
      style: textStyle,
    );
    final textPainter = TextPainter(
      text: textSpan,
      textDirection: TextDirection.ltr,
    );
    textPainter.layout();

    final unitSpan = TextSpan(
      text: 'W',
      style: GoogleFonts.inter(
        color: primaryColor,
        fontSize: radius * 0.16,
        fontWeight: FontWeight.w800,
      ),
    );
    final unitPainter = TextPainter(
      text: unitSpan,
      textDirection: TextDirection.ltr,
    );
    unitPainter.layout();

    final totalWidth = textPainter.width + 6 + unitPainter.width;
    final startX = center.dx - totalWidth / 2;

    final textOffset = Offset(startX, center.dy - textPainter.height - 14);
    textPainter.paint(canvas, textOffset);

    final unitOffset = Offset(
      startX + textPainter.width + 6,
      textOffset.dy + textPainter.height - unitPainter.height - 6,
    );
    unitPainter.paint(canvas, unitOffset);
  }

  @override
  bool shouldRepaint(covariant _PowerGaugePainter old) {
    return watts != old.watts ||
        maxWatts != old.maxWatts ||
        primaryColor != old.primaryColor;
  }
}
