import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../domain/models/solar_telemetry.dart';
import '../themes/app_theme.dart';

/// Photorealistic dark-mode isometric home energy scene backed by
/// `assets/images/home_scene.jpg` with animated glowing power streams pinned
/// directly over the solar roof, wall battery, utility pole, and living room.
class EnergyFlowCard extends StatefulWidget {
  final SolarTelemetry telemetry;
  final BatteryTrend batteryTrend;
  final double soc;
  final double ksebThreshold;
  final List<SolarTelemetry>? recentHistory;
  final VoidCallback? onTapSolar;
  final VoidCallback? onTapBattery;
  final VoidCallback? onTapGrid;
  final VoidCallback? onTapHome;

  const EnergyFlowCard({
    super.key,
    required this.telemetry,
    required this.batteryTrend,
    required this.soc,
    this.ksebThreshold = SolarTelemetry.defaultKsebVoltageThreshold,
    this.recentHistory,
    this.onTapSolar,
    this.onTapBattery,
    this.onTapGrid,
    this.onTapHome,
  });

  @override
  State<EnergyFlowCard> createState() => _EnergyFlowCardState();
}

class _EnergyFlowCardState extends State<EnergyFlowCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3000),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.telemetry;
    final acEval = t.evaluateAcSource(
      widget.ksebThreshold,
      widget.recentHistory,
    );
    final acMode = acEval.mode;
    final acAssess = acEval.assessment;
    final acPresent =
        t.gridValid == true && t.gridAvailable && t.gridVoltage > 5.0;
    final solarMeasured = t.hasSolarVoltage && t.hasSolarCurrent;
    final solarActive = solarMeasured && t.displaySolarPower > 1;
    final gridActive =
        acPresent && acMode == AcSourceMode.ksebGrid && t.gridPower > 1;
    final inverterActive =
        acPresent && acMode == AcSourceMode.inverter && t.gridPower > 1;
    final batteryCharging = widget.batteryTrend == BatteryTrend.charging;
    final batteryDischarging =
        widget.batteryTrend == BatteryTrend.discharging ||
        (inverterActive && !solarActive);

    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFF0C0C0E),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
          boxShadow: AppColors.cardShadow,
        ),
        child: AspectRatio(
          aspectRatio: 4 / 3,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // ── Photorealistic Isometric Home Scene ──────────
              Image.asset(
                'assets/images/home_scene.jpg',
                fit: BoxFit.cover,
                cacheWidth: 1080,
                filterQuality: FilterQuality.medium,
                errorBuilder: (_, __, ___) =>
                    const ColoredBox(color: Color(0xFF0C0C0E)),
              ),

              // Subtle top/bottom vignette so floating glass pills pop crisply
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      const Color(0xFF0C0C0E).withValues(alpha: 0.50),
                      Colors.transparent,
                      Colors.transparent,
                      const Color(0xFF0C0C0E).withValues(alpha: 0.65),
                    ],
                    stops: const [0.0, 0.24, 0.72, 1.0],
                  ),
                ),
              ),

              // ── Animated Glowing Energy Streams ──────────────
              IgnorePointer(
                child: AnimatedBuilder(
                  animation: _controller,
                  builder: (context, _) => CustomPaint(
                    painter: _IsometricFlowPainter(
                      progress: _controller.value,
                      solarActive: solarActive,
                      gridActive: gridActive,
                      inverterActive: inverterActive,
                      batteryCharging: batteryCharging,
                      batteryDischarging: batteryDischarging,
                    ),
                  ),
                ),
              ),

              // ── Subtle Top Header Label ──────────────────────
              Positioned(
                top: 12,
                left: 12,
                child: _NodePill(
                  icon: solarActive
                      ? Icons.wb_sunny_rounded
                      : Icons.nights_stay_rounded,
                  color: solarMeasured
                      ? AppColors.solar
                      : const Color(0xFF9CA3AF),
                  label: 'SOLAR',
                  value: solarMeasured
                      ? '${t.displaySolarPower.toStringAsFixed(0)} W'
                      : 'Unavail.',
                  active: solarActive,
                  onTap: widget.onTapSolar,
                ),
              ),

              Positioned(
                top: 12,
                right: 12,
                child: _NodePill(
                  icon: Icons.electrical_services_rounded,
                  color: gridActive ? AppColors.grid : const Color(0xFF9CA3AF),
                  label: acMode == AcSourceMode.ksebGrid
                      ? 'KSEB LIKELY'
                      : (acMode == AcSourceMode.inverter ? 'KSEB OFF' : 'GRID'),
                  value: acPresent && acMode == AcSourceMode.ksebGrid
                      ? '${t.gridPower.toStringAsFixed(0)} W'
                      : '0 W',
                  active: gridActive,
                  onTap: widget.onTapGrid,
                ),
              ),

              Positioned(
                bottom: 12,
                left: 12,
                child: _NodePill(
                  icon: batteryCharging
                      ? Icons.battery_charging_full_rounded
                      : Icons.battery_std_rounded,
                  color: t.batteryVoltageValid
                      ? (widget.soc > 0.30
                            ? AppColors.batteryCharge
                            : AppColors.warning)
                      : const Color(0xFF9CA3AF),
                  label: batteryCharging
                      ? 'CHARGING'
                      : batteryDischarging
                      ? 'DISCHARGING'
                      : 'BATTERY',
                  value: t.batteryVoltageValid
                      ? '${(widget.soc * 100).round()}% · ${t.batteryVoltage.toStringAsFixed(1)}V'
                      : 'Unavail.',
                  active: batteryCharging || batteryDischarging,
                  onTap: widget.onTapBattery,
                ),
              ),

              Positioned(
                bottom: 12,
                right: 12,
                child: _NodePill(
                  icon: inverterActive
                      ? Icons.bolt_rounded
                      : Icons.home_rounded,
                  color: inverterActive
                      ? AppColors.teal
                      : (acPresent
                            ? AppColors.primary
                            : const Color(0xFF9CA3AF)),
                  label: acAssess == AcSourceAssessment.off
                      ? 'HOME OFF'
                      : 'HOME LOAD',
                  value: t.gridValid == false
                      ? 'Unavail.'
                      : acPresent
                      ? '${t.gridPower.toStringAsFixed(0)} W'
                      : '0 W',
                  active: acPresent && t.gridPower > 1,
                  onTap: widget.onTapHome,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NodePill extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final String value;
  final bool active;
  final VoidCallback? onTap;

  const _NodePill({
    required this.icon,
    required this.color,
    required this.label,
    required this.value,
    required this.active,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: const Color(0xFF101014).withValues(alpha: 0.76),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: active
                    ? color.withValues(alpha: 0.45)
                    : Colors.white.withValues(alpha: 0.12),
                width: 1,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: active ? 0.22 : 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(icon, size: 14, color: color),
                ),
                const SizedBox(width: 7),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: GoogleFonts.inter(
                        fontSize: 8.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.8,
                        color: Colors.white.withValues(alpha: 0.62),
                      ),
                    ),
                    Text(
                      value,
                      style: GoogleFonts.jetBrainsMono(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _IsometricFlowPainter extends CustomPainter {
  final double progress;
  final bool solarActive;
  final bool gridActive;
  final bool inverterActive;
  final bool batteryCharging;
  final bool batteryDischarging;

  // Measured directly against `assets/images/home_scene.jpg` (4:3 framing).
  static const _solar = Offset(0.55, 0.35);
  static const _solarLeft = Offset(0.46, 0.42);
  static const _home = Offset(0.54, 0.59);
  static const _homeRight = Offset(0.62, 0.57);
  static const _battery = Offset(0.40, 0.65);
  static const _grid = Offset(0.80, 0.52);

  _IsometricFlowPainter({
    required this.progress,
    required this.solarActive,
    required this.gridActive,
    required this.inverterActive,
    required this.batteryCharging,
    required this.batteryDischarging,
  });

  Offset _p(Offset n, Size s) => Offset(n.dx * s.width, n.dy * s.height);

  @override
  void paint(Canvas canvas, Size size) {
    final solar = _p(_solar, size);
    final solarLeft = _p(_solarLeft, size);
    final home = _p(_home, size);
    final homeRight = _p(_homeRight, size);
    final battery = _p(_battery, size);
    final grid = _p(_grid, size);

    // Subtle ambient node glows directly on physical hardware elements
    if (solarActive) _drawNodeHalo(canvas, solar, AppColors.solar, 34);
    if (batteryCharging) {
      _drawNodeHalo(canvas, battery, AppColors.batteryCharge, 26);
    } else if (batteryDischarging) {
      _drawNodeHalo(canvas, battery, AppColors.warning, 26);
    }
    if (gridActive) _drawNodeHalo(canvas, grid, AppColors.grid, 28);
    if (inverterActive) _drawNodeHalo(canvas, home, AppColors.teal, 30);

    // Off-grid MPPT topology:
    // 1. Solar panels -> Ashapower NOVA-40 MPPT -> Battery bank (DC), never straight to Home AC.
    if (solarActive) {
      final path = Path()
        ..moveTo(solarLeft.dx, solarLeft.dy)
        ..quadraticBezierTo(
          battery.dx - 12,
          (solarLeft.dy + battery.dy) / 2,
          battery.dx,
          battery.dy,
        );
      _drawStream(canvas, path, AppColors.solar);
    }

    // 2. Battery -> Inverter (DC->AC) -> Home load when on inverter backup or discharging,
    //    or Home -> Battery only when KSEB mains charger charges with zero solar.
    if (inverterActive || batteryDischarging) {
      final path = Path()
        ..moveTo(battery.dx, battery.dy)
        ..quadraticBezierTo(
          (home.dx + battery.dx) / 2,
          battery.dy - 8,
          home.dx,
          home.dy,
        );
      _drawStream(
        canvas,
        path,
        inverterActive ? AppColors.teal : AppColors.batteryDischarge,
      );
    } else if (!solarActive && gridActive && batteryCharging) {
      final path = Path()
        ..moveTo(home.dx, home.dy)
        ..quadraticBezierTo(
          (home.dx + battery.dx) / 2,
          battery.dy + 10,
          battery.dx,
          battery.dy,
        );
      _drawStream(canvas, path, AppColors.batteryCharge);
    }

    if (gridActive) {
      final path = Path()
        ..moveTo(grid.dx, grid.dy)
        ..quadraticBezierTo(
          (grid.dx + homeRight.dx) / 2,
          grid.dy - 14,
          homeRight.dx,
          homeRight.dy,
        );
      _drawStream(canvas, path, AppColors.grid);
    }
  }

  void _drawNodeHalo(Canvas canvas, Offset center, Color color, double radius) {
    final paint = Paint()
      ..shader = RadialGradient(
        colors: [color.withValues(alpha: 0.36), color.withValues(alpha: 0.0)],
      ).createShader(Rect.fromCircle(center: center, radius: radius));
    canvas.drawCircle(center, radius, paint);
  }

  void _drawStream(Canvas canvas, Path path, Color color) {
    final glow = Paint()
      ..color = color.withValues(alpha: 0.16)
      ..strokeWidth = 7.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5);
    canvas.drawPath(path, glow);

    final base = Paint()
      ..color = color.withValues(alpha: 0.40)
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(path, base);

    final metrics = path.computeMetrics();
    for (final metric in metrics) {
      final totalLen = metric.length;
      if (totalLen <= 0) continue;

      // Two evenly spaced directional comet pulses (prevents wagon-wheel
      // reverse-motion illusion on short curves and shows flow direction clearly).
      const pulseCount = 2;
      const tailSegments = 8;
      final tailSpan = totalLen * 0.24;

      for (var i = 0; i < pulseCount; i++) {
        final headFrac = (progress + i / pulseCount) % 1.0;
        final headDist = totalLen * headFrac;

        // Tapered trailing glow behind the leading head (seamless wrap at 0/1)
        for (var s = tailSegments; s >= 1; s--) {
          final segStartDist = headDist - (tailSpan * s / tailSegments);
          final segEndDist = headDist - (tailSpan * (s - 1) / tailSegments);
          final alpha = (1.0 - s / (tailSegments + 1)) * 0.85;
          final segPaint = Paint()
            ..color = color.withValues(alpha: alpha)
            ..strokeWidth = 2.0 + (1.0 - s / tailSegments) * 2.2
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round;
          _drawWrappedSegment(
            canvas,
            metric,
            totalLen,
            segStartDist,
            segEndDist,
            segPaint,
          );
        }

        // Bright leading energy spark
        final tangent = metric.getTangentForOffset(headDist);
        if (tangent != null) {
          final headHalo = Paint()
            ..color = color.withValues(alpha: 0.65)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5);
          canvas.drawCircle(tangent.position, 5.4, headHalo);
          canvas.drawCircle(
            tangent.position,
            2.5,
            Paint()..color = Colors.white,
          );
        }
      }
    }
  }

  void _drawWrappedSegment(
    Canvas canvas,
    PathMetric metric,
    double totalLen,
    double start,
    double end,
    Paint paint,
  ) {
    final s = start < 0 ? start + totalLen : start;
    final e = end <= 0 ? end + totalLen : end;
    if (s <= e) {
      canvas.drawPath(metric.extractPath(s, e), paint);
    } else {
      canvas.drawPath(metric.extractPath(s, totalLen), paint);
      canvas.drawPath(metric.extractPath(0, e), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _IsometricFlowPainter old) =>
      old.progress != progress ||
      old.solarActive != solarActive ||
      old.gridActive != gridActive ||
      old.inverterActive != inverterActive ||
      old.batteryCharging != batteryCharging ||
      old.batteryDischarging != batteryDischarging;
}
