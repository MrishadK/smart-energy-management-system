import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../domain/models/solar_telemetry.dart';
import '../themes/app_theme.dart';

/// Signature "energy flow" visual (Tesla/Enphase style): a central home hub with
/// Solar, Battery and Grid nodes. Animated dots travel along a connector when
/// power is flowing on that edge, and their direction follows the real telemetry
/// (solar producing, battery charging/discharging, grid supplying the AC load).
class EnergyFlowCard extends StatefulWidget {
  final SolarTelemetry telemetry;
  final BatteryTrend batteryTrend;
  final double soc;
  final double ksebThreshold;

  const EnergyFlowCard({
    super.key,
    required this.telemetry,
    required this.batteryTrend,
    required this.soc,
    this.ksebThreshold = SolarTelemetry.defaultKsebVoltageThreshold,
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
      duration: const Duration(milliseconds: 2400),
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
    final acMode = t.acSourceMode(widget.ksebThreshold);
    final acAssess = t.assessAcSource(widget.ksebThreshold);
    final solarMeasured = t.hasSolarVoltage && t.hasSolarCurrent;
    final solarActive = solarMeasured && t.displaySolarPower > 1;
    final gridActive =
        acAssess == AcSourceAssessment.ksebLikely && t.gridPower > 1;
    final inverterActive =
        acAssess == AcSourceAssessment.inverterLikely && t.gridPower > 1;
    final batteryCharging = widget.batteryTrend == BatteryTrend.charging;
    final batteryDischarging =
        widget.batteryTrend == BatteryTrend.discharging ||
        (inverterActive && !solarActive);

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 14),
      decoration: BoxDecoration(
        gradient: AppColors.heroGradient,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppColors.border),
        boxShadow: AppColors.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  Icons.auto_awesome,
                  color: AppColors.primary,
                  size: 14,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                'ENERGY FLOW',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  letterSpacing: 2.0,
                  color: AppColors.textMuted,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              _LivePill(
                active:
                    solarActive ||
                    gridActive ||
                    inverterActive ||
                    batteryDischarging,
              ),
            ],
          ),
          const SizedBox(height: 4),
          AspectRatio(
            aspectRatio: 1.15,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final size = Size(constraints.maxWidth, constraints.maxHeight);
                return Stack(
                  children: [
                    // Animated connectors behind the nodes.
                    Positioned.fill(
                      child: AnimatedBuilder(
                        animation: _controller,
                        builder: (context, _) => CustomPaint(
                          painter: _FlowPainter(
                            progress: _controller.value,
                            solarActive: solarActive,
                            gridActive: gridActive,
                            batteryCharging: batteryCharging,
                            batteryDischarging: batteryDischarging,
                          ),
                        ),
                      ),
                    ),
                    // Nodes — use honest sensor validity & inferred source labels.
                    _node(
                      size,
                      _kSolar,
                      icon: solarActive
                          ? Icons.wb_sunny_rounded
                          : Icons.nights_stay_rounded,
                      color: solarMeasured
                          ? AppColors.solar
                          : AppColors.textMuted,
                      label: 'Solar',
                      value: solarMeasured
                          ? '${t.displaySolarPower.toStringAsFixed(0)} W'
                          : 'Unavail.',
                      active: solarActive,
                    ),
                    _node(
                      size,
                      _kHome,
                      icon: Icons.home_rounded,
                      color: AppColors.primary,
                      label: acAssess == AcSourceAssessment.off
                          ? 'Home (Off)'
                          : acAssess.label,
                      value: t.gridValid == false
                          ? 'Unavail.'
                          : t.gridAvailable
                          ? '${t.gridPower.toStringAsFixed(0)} W'
                          : '0 W',
                      active:
                          gridActive ||
                          inverterActive ||
                          solarActive ||
                          batteryDischarging,
                      big: true,
                    ),
                    _node(
                      size,
                      _kBattery,
                      icon: batteryCharging
                          ? Icons.battery_charging_full_rounded
                          : Icons.battery_std_rounded,
                      color: t.batteryVoltageValid
                          ? (widget.soc > 0.3
                                ? AppColors.batteryCharge
                                : AppColors.warning)
                          : AppColors.textMuted,
                      label: batteryCharging
                          ? 'Charging'
                          : batteryDischarging
                          ? 'Discharging'
                          : 'Standby',
                      value: t.batteryVoltageValid
                          ? '${(widget.soc * 100).toStringAsFixed(0)}%'
                          : 'Unavail.',
                      active: batteryCharging || batteryDischarging,
                    ),
                    _node(
                      size,
                      _kGrid,
                      icon: Icons.electrical_services_rounded,
                      color: AppColors.grid,
                      label: acAssess == AcSourceAssessment.ksebLikely
                          ? 'KSEB likely'
                          : (acAssess == AcSourceAssessment.inverterLikely
                                ? 'Inv. likely'
                                : acAssess.label),
                      value: acMode == AcSourceMode.ksebGrid
                          ? '${t.gridPower.toStringAsFixed(0)} W'
                          : '0 W',
                      active: gridActive,
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  // Fractional anchor points (x, y) within the diagram.
  static const _kSolar = Offset(0.5, 0.12);
  static const _kHome = Offset(0.5, 0.5);
  static const _kBattery = Offset(0.16, 0.86);
  static const _kGrid = Offset(0.84, 0.86);

  Widget _node(
    Size size,
    Offset anchor, {
    required IconData icon,
    required Color color,
    required String label,
    required String value,
    required bool active,
    bool big = false,
  }) {
    final diameter = big ? 72.0 : 58.0;
    final left = anchor.dx * size.width - diameter / 2;
    final top = anchor.dy * size.height - diameter / 2;

    return Positioned(
      left: left,
      top: top - (big ? 0 : 6),
      child: SizedBox(
        width: math.max(diameter, 76),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: diameter,
              height: diameter,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: active
                    ? LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          color.withValues(
                            alpha: AppColors.isDark ? 0.22 : 0.15,
                          ),
                          color.withValues(
                            alpha: AppColors.isDark ? 0.10 : 0.06,
                          ),
                        ],
                      )
                    : null,
                color: active ? null : AppColors.secondarySurface,
                border: Border.all(
                  color: active
                      ? color.withValues(alpha: AppColors.isDark ? 0.65 : 0.45)
                      : AppColors.border,
                  width: active ? 2.0 : 1,
                ),
                boxShadow: active
                    ? [
                        BoxShadow(
                          color: color.withValues(
                            alpha: AppColors.isDark ? 0.30 : 0.12,
                          ),
                          blurRadius: 20,
                          spreadRadius: 2,
                        ),
                      ]
                    : [],
              ),
              child: Icon(
                icon,
                color: active ? color : AppColors.textMuted,
                size: big ? 30 : 24,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              value,
              style: GoogleFonts.jetBrainsMono(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                fontSize: 10,
                color: AppColors.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LivePill extends StatelessWidget {
  final bool active;
  const _LivePill({required this.active});

  @override
  Widget build(BuildContext context) {
    final color = active ? AppColors.success : AppColors.textMuted;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.2), width: 0.5),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              boxShadow: active
                  ? [
                      BoxShadow(
                        color: color.withValues(alpha: 0.5),
                        blurRadius: 4,
                      ),
                    ]
                  : [],
            ),
          ),
          const SizedBox(width: 5),
          Text(
            active ? 'Active' : 'Idle',
            style: GoogleFonts.inter(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _FlowPainter extends CustomPainter {
  final double progress;
  final bool solarActive;
  final bool gridActive;
  final bool batteryCharging;
  final bool batteryDischarging;

  _FlowPainter({
    required this.progress,
    required this.solarActive,
    required this.gridActive,
    required this.batteryCharging,
    required this.batteryDischarging,
  });

  Offset _p(Offset anchor, Size size) =>
      Offset(anchor.dx * size.width, anchor.dy * size.height);

  @override
  void paint(Canvas canvas, Size size) {
    final home = _p(_EnergyFlowCardState._kHome, size);
    final solar = _p(_EnergyFlowCardState._kSolar, size);
    final battery = _p(_EnergyFlowCardState._kBattery, size);
    final grid = _p(_EnergyFlowCardState._kGrid, size);

    // Base (inactive) connectors — dashed look via low-opacity lines.
    final base = Paint()
      ..color = AppColors.border.withValues(
        alpha: AppColors.isDark ? 0.25 : 0.35,
      )
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    canvas.drawLine(solar, home, base);
    canvas.drawLine(battery, home, base);
    canvas.drawLine(grid, home, base);

    // Active edges with travelling dots.
    if (solarActive) {
      _drawFlow(canvas, solar, home, AppColors.solar);
    }
    if (batteryCharging) {
      _drawFlow(canvas, home, battery, AppColors.batteryCharge);
    } else if (batteryDischarging) {
      _drawFlow(canvas, battery, home, AppColors.batteryDischarge);
    }
    if (gridActive) {
      _drawFlow(canvas, grid, home, AppColors.grid);
    }
  }

  void _drawFlow(Canvas canvas, Offset from, Offset to, Color color) {
    // Path connector line
    final line = Paint()
      ..color = color.withValues(alpha: AppColors.isDark ? 0.40 : 0.50)
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke;
    canvas.drawLine(from, to, line);

    // Glowing halo path underneath
    final glowLine = Paint()
      ..color = color.withValues(alpha: AppColors.isDark ? 0.12 : 0.06)
      ..strokeWidth = 8.0
      ..style = PaintingStyle.stroke;
    canvas.drawLine(from, to, glowLine);

    final dot = Paint()..color = color;
    // Glowing outline dot paint
    final dotGlow = Paint()
      ..color = color.withValues(alpha: 0.35)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);

    for (int i = 0; i < 3; i++) {
      final tt = (progress + i / 3.0) % 1.0;
      final pos = Offset.lerp(from, to, tt)!;
      // Draw glowing outline first
      canvas.drawCircle(pos, 5.5, dotGlow);
      // Draw solid inner dot
      canvas.drawCircle(pos, 3.0, dot);
    }
  }

  @override
  bool shouldRepaint(covariant _FlowPainter old) =>
      old.progress != progress ||
      old.solarActive != solarActive ||
      old.gridActive != gridActive ||
      old.batteryCharging != batteryCharging ||
      old.batteryDischarging != batteryDischarging;
}
