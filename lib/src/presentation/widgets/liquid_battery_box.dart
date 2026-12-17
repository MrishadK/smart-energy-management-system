import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../domain/models/solar_telemetry.dart';
import '../themes/app_theme.dart';

/// Compact horizontal battery summary card for Overview (left compact liquid graphic,
/// right percentage, terminal voltage & flow status). Never invents shunt current/runtime.
class CompactBatteryBankCard extends StatelessWidget {
  final double? soc; // null if unavailable
  final double? voltage;
  final double? currentAmps;
  final bool hasShuntCurrent;
  final BatteryTrend trend;
  final bool isEstimated;
  final bool isStale;
  final String statusLabel;
  final String bankLabel;
  final String? confidenceLabel;
  final VoidCallback? onTap;

  const CompactBatteryBankCard({
    super.key,
    required this.soc,
    required this.voltage,
    this.currentAmps,
    this.hasShuntCurrent = false,
    this.trend = BatteryTrend.standby,
    this.isEstimated = true,
    this.isStale = false,
    required this.statusLabel,
    required this.bankLabel,
    this.confidenceLabel,
    this.onTap,
  });

  Color _accentFor(double? socVal, bool available) {
    if (!available || socVal == null) return AppColors.batteryStandby;
    if (socVal > 0.55) return AppColors.batteryCharge;
    if (socVal > 0.25) return AppColors.batteryDischarge;
    return AppColors.batteryCritical;
  }

  @override
  Widget build(BuildContext context) {
    final available = soc != null && voltage != null;
    final clampedSoc = (soc ?? 0.0).clamp(0.0, 1.0);
    final accent = _accentFor(soc, available);
    final pct = available ? '${(clampedSoc * 100).round()}%' : '--%';

    final card = InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: AppColors.cardBackground,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: available
                ? accent.withValues(alpha: 0.28)
                : AppColors.border,
          ),
        ),
        child: Row(
          children: [
            // Compact vertical terminal + fluid fill illustration on left
            SizedBox(
              width: 54,
              height: 68,
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      Container(
                        width: 10,
                        height: 4,
                        decoration: BoxDecoration(
                          color: available
                              ? accent.withValues(alpha: 0.85)
                              : AppColors.textMuted.withValues(alpha: 0.4),
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(2),
                          ),
                        ),
                      ),
                      Container(
                        width: 10,
                        height: 4,
                        decoration: BoxDecoration(
                          color: available
                              ? accent.withValues(alpha: 0.85)
                              : AppColors.textMuted.withValues(alpha: 0.4),
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(2),
                          ),
                        ),
                      ),
                    ],
                  ),
                  Expanded(
                    child: Container(
                      width: 52,
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(
                          color: available
                              ? accent.withValues(alpha: 0.55)
                              : AppColors.border,
                          width: 1.5,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Stack(
                        alignment: Alignment.bottomCenter,
                        children: [
                          FractionallySizedBox(
                            heightFactor: available
                                ? clampedSoc.clamp(0.08, 1.0)
                                : 0.0,
                            widthFactor: 1.0,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    accent.withValues(alpha: 0.72),
                                    accent.withValues(alpha: 0.95),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          Center(
                            child: Icon(
                              trend == BatteryTrend.charging
                                  ? Icons.bolt_rounded
                                  : trend == BatteryTrend.discharging
                                  ? Icons.arrow_downward_rounded
                                  : Icons.battery_std_rounded,
                              size: 18,
                              color: available
                                  ? Colors.white.withValues(alpha: 0.95)
                                  : AppColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            // Essential percentage, voltage, status & availability on right
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          'BATTERY BANK',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.2,
                            color: AppColors.textMuted,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          available
                              ? (isStale ? 'Est. (Stale)' : 'Est.')
                              : 'Unavailable',
                          style: GoogleFonts.inter(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            color: available ? accent : AppColors.textMuted,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        pct,
                        style: GoogleFonts.jetBrainsMono(
                          fontSize: 23,
                          fontWeight: FontWeight.w800,
                          color: available
                              ? AppColors.textPrimary
                              : AppColors.textMuted,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        available ? '${voltage!.toStringAsFixed(2)} V' : '-- V',
                        style: GoogleFonts.jetBrainsMono(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: accent,
                        ),
                      ),
                      if (hasShuntCurrent && currentAmps != null) ...[
                        const SizedBox(width: 8),
                        Text(
                          '${currentAmps!.toStringAsFixed(1)} A',
                          style: GoogleFonts.jetBrainsMono(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '$statusLabel · $bankLabel',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 16,
                        color: AppColors.textMuted,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    return card;
  }
}

/// Tactile, hardware-inspired battery enclosure filled with animated dual-layer
/// liquid waves displaying State of Charge (%) and live terminal voltage (V).
class LiquidBatteryBox extends StatefulWidget {
  final double soc; // 0.0 .. 1.0
  final double voltage;
  final double current;
  final double power;
  final BatteryTrend trend;
  final bool hasData;
  final bool isEstimated;
  final bool isStale;
  final bool showShuntCurrent;
  final String? statusLabel;
  final double height;
  final double? width;
  final VoidCallback? onTap;

  const LiquidBatteryBox({
    super.key,
    required this.soc,
    required this.voltage,
    this.current = 0.0,
    this.power = 0.0,
    this.trend = BatteryTrend.standby,
    this.hasData = true,
    this.isEstimated = true,
    this.isStale = false,
    this.showShuntCurrent = false,
    this.statusLabel,
    this.height = 220,
    this.width,
    this.onTap,
  });

  @override
  State<LiquidBatteryBox> createState() => _LiquidBatteryBoxState();
}

class _LiquidBatteryBoxState extends State<LiquidBatteryBox>
    with SingleTickerProviderStateMixin {
  late final AnimationController _waveController;
  double _displaySoc = 0.0;

  @override
  void initState() {
    super.initState();
    _displaySoc = widget.soc.clamp(0.0, 1.0);
    _waveController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2800),
    )..repeat();
  }

  @override
  void didUpdateWidget(covariant LiquidBatteryBox oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.soc != widget.soc) {
      _displaySoc = widget.soc.clamp(0.0, 1.0);
    }
  }

  @override
  void dispose() {
    _waveController.dispose();
    super.dispose();
  }

  Color _liquidColor(double soc) {
    if (!widget.hasData) return AppColors.batteryStandby;
    if (soc > 0.55) return AppColors.batteryCharge;
    if (soc > 0.25) return AppColors.batteryDischarge;
    return AppColors.batteryCritical;
  }

  @override
  Widget build(BuildContext context) {
    final targetSoc = widget.hasData ? _displaySoc : 0.0;
    final liquidColor = _liquidColor(targetSoc);
    final isCharging = widget.trend == BatteryTrend.charging;
    final isDischarging = widget.trend == BatteryTrend.discharging;

    final boxContent = TweenAnimationBuilder<double>(
      duration: const Duration(milliseconds: 750),
      curve: Curves.easeOutCubic,
      tween: Tween<double>(begin: targetSoc, end: targetSoc),
      builder: (context, animatedSoc, _) {
        final pct = (animatedSoc * 100).round().clamp(0, 100);
        final isDark = AppColors.isDark;

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Metallic battery terminal cap
            Container(
              width: (widget.width ?? 180) * 0.36,
              height: 11,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: isDark
                      ? [const Color(0xFF42424D), const Color(0xFF27272E)]
                      : [const Color(0xFFD4D4DC), const Color(0xFFB4B4C0)],
                ),
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(6),
                ),
                border: Border.all(
                  color: isDark
                      ? const Color(0xFF52525E)
                      : const Color(0xFFA1A1AA),
                  width: 1,
                ),
                boxShadow: isCharging
                    ? [
                        BoxShadow(
                          color: liquidColor.withValues(alpha: 0.45),
                          blurRadius: 12,
                          offset: const Offset(0, -1),
                        ),
                      ]
                    : null,
              ),
              child: Center(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 300),
                  width: 24,
                  height: 3,
                  decoration: BoxDecoration(
                    color: isCharging
                        ? liquidColor
                        : isDark
                        ? const Color(0xFF62626E)
                        : const Color(0xFF8C8C98),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ),

            // Main recessed glass-and-metal tank
            Container(
              width: widget.width ?? double.infinity,
              height: widget.height,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(24),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: isDark
                      ? [const Color(0xFF1A1A20), const Color(0xFF101013)]
                      : [const Color(0xFFF6F6F9), const Color(0xFFE8E8EE)],
                ),
                border: Border.all(
                  color: isDark
                      ? (widget.hasData
                            ? Color.lerp(
                                const Color(0xFF34343D),
                                liquidColor,
                                0.28,
                              )!
                            : const Color(0xFF2D2D35))
                      : const Color(0xFFD4D4DC),
                  width: 1.8,
                ),
                boxShadow: [
                  BoxShadow(
                    color: liquidColor.withValues(alpha: isDark ? 0.14 : 0.08),
                    blurRadius: 28,
                    offset: const Offset(0, 10),
                  ),
                  ...AppColors.cardShadow,
                ],
              ),
              child: Padding(
                padding: const EdgeInsets.all(5),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(19),
                  child: Stack(
                    children: [
                      // Inner dark recessed chamber
                      Positioned.fill(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: isDark
                                  ? [
                                      const Color(0xFF0D0D10),
                                      const Color(0xFF131317),
                                    ]
                                  : [
                                      const Color(0xFFEAEAEF),
                                      const Color(0xFFDFDFE7),
                                    ],
                            ),
                          ),
                        ),
                      ),

                      // Animated dual-layer fluid waves + charging bubbles
                      Positioned.fill(
                        child: RepaintBoundary(
                          child: AnimatedBuilder(
                            animation: _waveController,
                            builder: (context, _) {
                              return CustomPaint(
                                painter: _LiquidWavePainter(
                                  phase: _waveController.value * 2 * math.pi,
                                  level: animatedSoc,
                                  color: liquidColor,
                                  isCharging: isCharging,
                                  isDischarging: isDischarging,
                                  isDark: isDark,
                                ),
                              );
                            },
                          ),
                        ),
                      ),

                      // Left vertical glass specular reflection
                      Positioned(
                        left: 10,
                        top: 14,
                        bottom: 14,
                        width: 6,
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(4),
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  Colors.white.withValues(
                                    alpha: isDark ? 0.09 : 0.45,
                                  ),
                                  Colors.white.withValues(
                                    alpha: isDark ? 0.02 : 0.15,
                                  ),
                                  Colors.white.withValues(alpha: 0.0),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),

                      // Right calibration ticks (100%, 75%, 50%, 25%)
                      Positioned(
                        right: 10,
                        top: 16,
                        bottom: 16,
                        child: IgnorePointer(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: const [
                              _ScaleTick(label: '100', major: true),
                              _ScaleTick(label: '75', major: false),
                              _ScaleTick(label: '50', major: true),
                              _ScaleTick(label: '25', major: false),
                              _ScaleTick(label: '0', major: true),
                            ],
                          ),
                        ),
                      ),

                      // Center telemetry readout (high-contrast pill + crisp text)
                      Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // Trend badge
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color:
                                      (isDark
                                              ? const Color(0xFF101014)
                                              : Colors.white)
                                          .withValues(alpha: 0.72),
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: liquidColor.withValues(alpha: 0.35),
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      isCharging
                                          ? Icons.bolt_rounded
                                          : isDischarging
                                          ? Icons.south_east_rounded
                                          : Icons.pause_rounded,
                                      size: 13,
                                      color: liquidColor,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      !widget.hasData
                                          ? 'Unavailable'
                                          : widget.statusLabel ??
                                                (isCharging
                                                    ? 'Charging'
                                                    : isDischarging
                                                    ? 'Discharging'
                                                    : 'Standby'),
                                      style: GoogleFonts.inter(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: isDark
                                            ? Colors.white
                                            : const Color(0xFF18181B),
                                      ),
                                    ),
                                    if (widget.hasData && widget.isStale) ...[
                                      const SizedBox(width: 4),
                                      Text(
                                        '· Stale',
                                        style: GoogleFonts.inter(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.warning,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(height: 8),

                              // Big percentage readout
                              Text(
                                widget.hasData ? '$pct%' : '--%',
                                style: GoogleFonts.jetBrainsMono(
                                  fontSize: widget.height * 0.24,
                                  fontWeight: FontWeight.w800,
                                  height: 1.0,
                                  letterSpacing: -1.5,
                                  color: isDark
                                      ? Colors.white
                                      : const Color(0xFF111114),
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                  shadows: [
                                    Shadow(
                                      color:
                                          (isDark ? Colors.black : Colors.white)
                                              .withValues(alpha: 0.55),
                                      blurRadius: 12,
                                      offset: const Offset(0, 2),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 10),

                              // Voltage + Current pill
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color:
                                      (isDark
                                              ? const Color(0xFF111115)
                                              : Colors.white)
                                          .withValues(alpha: 0.78),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color:
                                        (isDark ? Colors.white : Colors.black)
                                            .withValues(alpha: 0.12),
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      widget.hasData
                                          ? '${widget.voltage.toStringAsFixed(2)} V'
                                          : '--.-- V',
                                      style: GoogleFonts.jetBrainsMono(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                        color: isDark
                                            ? const Color(0xFFF4F4F6)
                                            : const Color(0xFF18181B),
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                    if (widget.hasData &&
                                        widget.showShuntCurrent &&
                                        (widget.current.abs() > 0.01 ||
                                            widget.power > 0)) ...[
                                      Container(
                                        width: 1,
                                        height: 12,
                                        margin: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                        ),
                                        color: AppColors.textMuted.withValues(
                                          alpha: 0.4,
                                        ),
                                      ),
                                      Text(
                                        '${widget.current.toStringAsFixed(1)} A',
                                        style: GoogleFonts.jetBrainsMono(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: liquidColor,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ] else if (widget.hasData &&
                                        widget.isEstimated) ...[
                                      Container(
                                        width: 1,
                                        height: 12,
                                        margin: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                        ),
                                        color: AppColors.textMuted.withValues(
                                          alpha: 0.4,
                                        ),
                                      ),
                                      Text(
                                        'Est.',
                                        style: GoogleFonts.inter(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.textMuted,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );

    if (widget.onTap != null) {
      return GestureDetector(
        onTap: widget.onTap,
        behavior: HitTestBehavior.opaque,
        child: boxContent,
      );
    }
    return boxContent;
  }
}

class _ScaleTick extends StatelessWidget {
  final String label;
  final bool major;

  const _ScaleTick({required this.label, required this.major});

  @override
  Widget build(BuildContext context) {
    final tickColor = AppColors.isDark
        ? Colors.white.withValues(alpha: major ? 0.28 : 0.14)
        : Colors.black.withValues(alpha: major ? 0.25 : 0.12);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (major)
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Text(
              label,
              style: GoogleFonts.jetBrainsMono(
                fontSize: 8,
                fontWeight: FontWeight.w600,
                color: AppColors.isDark
                    ? Colors.white.withValues(alpha: 0.28)
                    : Colors.black.withValues(alpha: 0.35),
              ),
            ),
          ),
        Container(width: major ? 10 : 6, height: 1.2, color: tickColor),
      ],
    );
  }
}

class _LiquidWavePainter extends CustomPainter {
  final double phase;
  final double level;
  final Color color;
  final bool isCharging;
  final bool isDischarging;
  final bool isDark;

  _LiquidWavePainter({
    required this.phase,
    required this.level,
    required this.color,
    required this.isCharging,
    required this.isDischarging,
    required this.isDark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (level <= 0.005) return;

    // Keep fluid visible at low levels while never clipping wave peaks at 100%
    final clampedLevel = level.clamp(0.03, 0.96);
    final baseY = size.height * (1.0 - clampedLevel);
    final amplitude = isCharging
        ? 7.5
        : isDischarging
        ? 5.5
        : 3.5;

    // 1. Back wave (offset phase, translucent deeper tint)
    final backPath = _buildWavePath(
      size: size,
      baseY: baseY - 2,
      amplitude: amplitude * 0.85,
      frequency: 1.5,
      phaseShift: -phase + 1.6,
    );
    final backPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          color.withValues(alpha: isDark ? 0.34 : 0.38),
          color.withValues(alpha: isDark ? 0.18 : 0.22),
        ],
      ).createShader(Rect.fromLTWH(0, baseY - 12, size.width, size.height));
    canvas.drawPath(backPath, backPaint);

    // 2. Front wave (primary fluid body)
    final frontPath = _buildWavePath(
      size: size,
      baseY: baseY,
      amplitude: amplitude,
      frequency: 1.8,
      phaseShift: phase,
    );
    final frontPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color.lerp(
            color,
            Colors.white,
            isDark ? 0.18 : 0.05,
          )!.withValues(alpha: isDark ? 0.85 : 0.78),
          color.withValues(alpha: isDark ? 0.75 : 0.72),
          Color.lerp(
            color,
            Colors.black,
            0.30,
          )!.withValues(alpha: isDark ? 0.88 : 0.82),
        ],
        stops: const [0.0, 0.45, 1.0],
      ).createShader(Rect.fromLTWH(0, baseY - 12, size.width, size.height));
    canvas.drawPath(frontPath, frontPaint);

    // 3. Glowing meniscus highlight along the front wave crest
    final crestPath = Path();
    const steps = 64;
    for (int i = 0; i <= steps; i++) {
      final t = i / steps;
      final x = t * size.width;
      final y = baseY + math.sin(t * math.pi * 2 * 1.8 + phase) * amplitude;
      if (i == 0) {
        crestPath.moveTo(x, y);
      } else {
        crestPath.lineTo(x, y);
      }
    }
    final crestPaint = Paint()
      ..color = Color.lerp(color, Colors.white, 0.55)!.withValues(alpha: 0.75)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(crestPath, crestPaint);

    // 4. Subtle rising micro-bubbles inside fluid (more energetic when charging)
    final bubbleCount = isCharging ? 10 : 4;
    final normProgress = phase / (2 * math.pi);
    final bubblePaint = Paint()..style = PaintingStyle.fill;
    for (int i = 0; i < bubbleCount; i++) {
      final seedX = ((i * 73 + 19) % 86 + 7) / 100.0;
      final speed = 1.0 + (i % 3) * 0.35;
      final t = (normProgress * speed + i * 0.17) % 1.0;
      final bx = seedX * size.width + math.sin(t * math.pi * 2 + i) * 4;
      final by = size.height - t * (size.height - baseY - 6);
      if (by > baseY + 6 && by < size.height - 6) {
        final alpha = (1.0 - t) * (isCharging ? 0.38 : 0.18);
        final r = 1.8 + (i % 3) * 1.1;
        bubblePaint.color = Colors.white.withValues(alpha: alpha);
        canvas.drawCircle(Offset(bx, by), r, bubblePaint);
      }
    }
  }

  Path _buildWavePath({
    required Size size,
    required double baseY,
    required double amplitude,
    required double frequency,
    required double phaseShift,
  }) {
    final path = Path();
    const steps = 64;
    path.moveTo(0, size.height);
    for (int i = 0; i <= steps; i++) {
      final t = i / steps;
      final x = t * size.width;
      final y =
          baseY +
          math.sin(t * math.pi * 2 * frequency + phaseShift) * amplitude;
      path.lineTo(x, y);
    }
    path.lineTo(size.width, size.height);
    path.close();
    return path;
  }

  @override
  bool shouldRepaint(covariant _LiquidWavePainter oldDelegate) =>
      oldDelegate.phase != phase ||
      oldDelegate.level != level ||
      oldDelegate.color != color ||
      oldDelegate.isCharging != isCharging ||
      oldDelegate.isDischarging != isDischarging ||
      oldDelegate.isDark != isDark;
}
