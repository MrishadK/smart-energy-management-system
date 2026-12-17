import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../themes/app_theme.dart';

/// Premium circular arc gauge for battery State of Charge with color-coded levels
/// and refined glow effects.
class BatteryGauge extends StatefulWidget {
  final double soc; // 0.0 to 1.0
  final double voltage;
  final double size;

  const BatteryGauge({
    super.key,
    required this.soc,
    required this.voltage,
    this.size = 180,
  });

  @override
  State<BatteryGauge> createState() => _BatteryGaugeState();
}

class _BatteryGaugeState extends State<BatteryGauge>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _animation;
  double _previousSoc = 0;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    );
    _animation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
    );
    _previousSoc = widget.soc;
    _controller.forward();
  }

  @override
  void didUpdateWidget(covariant BatteryGauge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.soc != widget.soc) {
      _previousSoc = oldWidget.soc;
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

  Color _getSocColor(double soc) {
    if (soc > 0.6) return AppColors.batteryCharge;
    if (soc > 0.3) return AppColors.warning;
    return AppColors.batteryCritical;
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: CustomPaint(
        painter: _BatteryGaugePainter(
          soc: widget.soc,
          previousSoc: _previousSoc,
          animation: _animation,
          borderColor: AppColors.border,
          successColor: AppColors.batteryCharge,
          warningColor: AppColors.warning,
          errorColor: AppColors.batteryCritical,
          bgColor: AppColors.secondarySurface,
        ),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedBuilder(
                animation: _animation,
                builder: (context, child) {
                  final animSoc =
                      _previousSoc +
                      (widget.soc - _previousSoc) * _animation.value;
                  return Text(
                    '${(animSoc * 100).toStringAsFixed(0)}%',
                    style: GoogleFonts.jetBrainsMono(
                      fontSize: widget.size * 0.19,
                      fontWeight: FontWeight.w800,
                      color: _getSocColor(animSoc),
                      letterSpacing: -1,
                    ),
                  );
                },
              ),
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 3,
                ),
                decoration: BoxDecoration(
                  color: AppColors.secondarySurface,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '${widget.voltage.toStringAsFixed(2)} V',
                  style: GoogleFonts.jetBrainsMono(
                    fontSize: widget.size * 0.075,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textSecondary,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BatteryGaugePainter extends CustomPainter {
  final double soc;
  final double previousSoc;
  final Animation<double> animation;
  final Color borderColor;
  final Color successColor;
  final Color warningColor;
  final Color errorColor;
  final Color bgColor;

  _BatteryGaugePainter({
    required this.soc,
    required this.previousSoc,
    required this.animation,
    required this.borderColor,
    required this.successColor,
    required this.warningColor,
    required this.errorColor,
    required this.bgColor,
  }) : super(repaint: animation);

  Color _getSocColor(double soc) {
    if (soc > 0.6) return successColor;
    if (soc > 0.3) return warningColor;
    return errorColor;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 18;
    const startAngle = math.pi * 0.75;
    const totalSweep = math.pi * 1.5;

    // Background track
    final bgPaint = Paint()
      ..color = borderColor.withValues(alpha: AppColors.isDark ? 0.12 : 0.30)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 16
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      startAngle,
      totalSweep,
      false,
      bgPaint,
    );

    // Inner thin decorative track
    final innerTrack = Paint()
      ..color = borderColor.withValues(alpha: AppColors.isDark ? 0.06 : 0.12)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius - 14),
      startAngle,
      totalSweep,
      false,
      innerTrack,
    );

    // Animated SoC
    final animSoc = (previousSoc + (soc - previousSoc) * animation.value).clamp(
      0.0,
      1.0,
    );
    final sweepAngle = totalSweep * animSoc;

    if (sweepAngle > 0) {
      final color = _getSocColor(animSoc);
      final rect = Rect.fromCircle(center: center, radius: radius);

      // Gradient sweep along the battery track
      final gradient = SweepGradient(
        colors: [
          color.withValues(alpha: 0.5),
          color,
          color.withValues(alpha: 0.85),
        ],
        stops: const [0.0, 0.5, 1.0],
        startAngle: startAngle,
        endAngle: startAngle + totalSweep,
      );

      final fgPaint = Paint()
        ..shader = gradient.createShader(rect)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 16
        ..strokeCap = StrokeCap.round;

      canvas.drawArc(rect, startAngle, sweepAngle, false, fgPaint);

      // Outer Glow arc
      final glowPaint = Paint()
        ..color = color.withValues(alpha: AppColors.isDark ? 0.20 : 0.08)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 28
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(rect, startAngle, sweepAngle, false, glowPaint);

      // End cursor indicator dot
      final endAngle = startAngle + sweepAngle;
      final dotX = center.dx + radius * math.cos(endAngle);
      final dotY = center.dy + radius * math.sin(endAngle);

      // Glow around cursor
      canvas.drawCircle(
        Offset(dotX, dotY),
        8,
        Paint()..color = color.withValues(alpha: AppColors.isDark ? 0.3 : 0.15),
      );
      canvas.drawCircle(Offset(dotX, dotY), 5, Paint()..color = Colors.white);
      canvas.drawCircle(
        Offset(dotX, dotY),
        5,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0,
      );
    }

    // Draw tick marks at key levels
    _drawTick(canvas, center, radius, startAngle, totalSweep, 0.0, borderColor);
    _drawTick(
      canvas,
      center,
      radius,
      startAngle,
      totalSweep,
      0.25,
      borderColor,
    );
    _drawTick(canvas, center, radius, startAngle, totalSweep, 0.5, borderColor);
    _drawTick(
      canvas,
      center,
      radius,
      startAngle,
      totalSweep,
      0.75,
      borderColor,
    );
    _drawTick(canvas, center, radius, startAngle, totalSweep, 1.0, borderColor);
  }

  void _drawTick(
    Canvas canvas,
    Offset center,
    double radius,
    double startAngle,
    double totalSweep,
    double fraction,
    Color color,
  ) {
    final angle = startAngle + totalSweep * fraction;
    final outerR = radius + 12;
    final innerR = radius + 6;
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
        ..color = color.withValues(alpha: AppColors.isDark ? 0.20 : 0.35)
        ..strokeWidth = 1.5
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _BatteryGaugePainter old) {
    return soc != old.soc || borderColor != old.borderColor;
  }
}
