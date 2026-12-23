import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../data/providers/battery_config_provider.dart';
import '../../data/providers/historical_analytics_provider.dart';
import '../../data/providers/telemetry_provider.dart';
import '../../data/services/supabase_service.dart';
import '../../domain/models/solar_telemetry.dart';
import '../../domain/services/battery_health_analyzer.dart';
import '../themes/app_theme.dart';
import '../widgets/glass_card.dart';
import '../widgets/hero_banner_card.dart';
import '../widgets/liquid_battery_box.dart';

final batteryHealthReportProvider = FutureProvider<BatteryHealthReport>((
  ref,
) async {
  final ksebThreshold = ref.watch(gridVoltageThresholdProvider);
  final recentWindow = ref.read(supabaseServiceProvider.notifier).recentBuffer;
  try {
    final rows = await Supabase.instance.client
        .from('telemetry_daily')
        .select(
          'telemetry_date,battery_voltage_min,battery_voltage_max,battery_voltage_avg',
        )
        .eq('device_id', homeGatewayId)
        .order('telemetry_date', ascending: false)
        .limit(14)
        .timeout(const Duration(seconds: 8));
    final snapshots = <DailyBatterySnapshot>[];
    for (final raw in (rows as List)) {
      if (raw is! Map) continue;
      final dateStr = raw['telemetry_date']?.toString();
      final dt = dateStr != null ? DateTime.tryParse(dateStr) : null;
      if (dt == null) continue;
      snapshots.add(
        DailyBatterySnapshot(
          date: dt,
          minV: (raw['battery_voltage_min'] as num?)?.toDouble(),
          maxV: (raw['battery_voltage_max'] as num?)?.toDouble(),
          avgV: (raw['battery_voltage_avg'] as num?)?.toDouble(),
        ),
      );
    }
    return BatteryHealthAnalyzer.evaluate(
      dailyRows: snapshots,
      recentWindow: recentWindow,
      ksebThreshold: ksebThreshold,
    );
  } catch (_) {
    return BatteryHealthAnalyzer.evaluate(
      dailyRows: const [],
      recentWindow: recentWindow,
      ksebThreshold: ksebThreshold,
    );
  }
});

class BatteryScreen extends ConsumerWidget {
  final bool showBackHeader;

  const BatteryScreen({super.key, this.showBackHeader = false});

  String _flowLabel(BatteryFlowState f) {
    switch (f) {
      case BatteryFlowState.charging:
        return 'Charging';
      case BatteryFlowState.discharging:
        return 'Discharging';
      case BatteryFlowState.estimatedCharging:
        return 'Est. Charging';
      case BatteryFlowState.estimatedDischarging:
        return 'Est. Discharging';
      case BatteryFlowState.standby:
        return 'Standby';
      case BatteryFlowState.unknown:
        return 'Unknown';
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final telemetryState = ref.watch(effectiveTelemetryProvider);
    final batteryConfigAsync = ref.watch(batteryConfigProvider);

    final telemetry = telemetryState.reading;
    final socEst = telemetryState.socEstimate;
    final hasBattery = socEst.isAvailable;
    final flow = telemetryState.batteryFlow;
    final runtime = telemetryState.runtimePrediction;
    final todayDayStats = ref.watch(selectedDayAnalyticsProvider).value;

    final body = batteryConfigAsync.when(
      data: (battConfig) {
        final soc = socEst.soc ?? 0.0;
        final measuredV = socEst.rawVoltage ?? telemetry.batteryVoltage;
        final isCritical =
            hasBattery && measuredV <= battConfig.criticalVoltage;
        final isLow =
            hasBattery &&
            measuredV > battConfig.criticalVoltage &&
            measuredV <= battConfig.lowVoltage;

        final Color glowColor;
        if (!hasBattery) {
          glowColor = AppColors.batteryStandby;
        } else if (soc > 0.55) {
          glowColor = AppColors.batteryCharge;
        } else if (soc > 0.25) {
          glowColor = AppColors.batteryDischarge;
        } else {
          glowColor = AppColors.batteryCritical;
        }

        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          children: [
            if (!showBackHeader) ...[
              Text(
                'Battery',
                style: Theme.of(context).textTheme.displaySmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Compensated SoC lookup, Peukert runtime & chemistry configuration',
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(color: AppColors.textMuted),
              ),
              const SizedBox(height: 16),
            ],

            HeroBannerCard(
              heroTag: 'hero_battery_card',
              assetPath: 'assets/images/battery_hero.jpg',
              eyebrow: '12V Storage Bank · 1350 VA Inverter',
              title: hasBattery
                  ? '${(soc * 100).round()}% · ${measuredV.toStringAsFixed(2)} V'
                  : 'Battery Unavailable',
              subtitle: battConfig.displayLabel,
              badgeText: _flowLabel(flow),
              accentColor: glowColor,
            ),
            const SizedBox(height: 12),

            _BatteryStatusStrip(state: telemetryState),
            const SizedBox(height: 14),

            if (isCritical) ...[
              _WarningBanner(
                icon: Icons.warning_amber_rounded,
                color: AppColors.batteryCritical,
                title: 'CRITICAL — Voltage Dangerously Low',
                subtitle:
                    '${measuredV.toStringAsFixed(2)} V is below the safe ${battConfig.criticalVoltage.toStringAsFixed(1)} V threshold.',
                urgent: true,
              ),
              const SizedBox(height: 14),
            ] else if (isLow) ...[
              _WarningBanner(
                icon: Icons.battery_alert_rounded,
                color: AppColors.warning,
                title: 'Battery Low — Consider Easing Load',
                subtitle:
                    'Estimated charge is ${(soc * 100).round()}% (${measuredV.toStringAsFixed(2)} V).',
                urgent: false,
              ),
              const SizedBox(height: 14),
            ],

            // ─── Fluid Battery Box Hero ───────────────────────────
            GlowCard(
              glowColor: glowColor,
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 20),
              child: Column(
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: glowColor.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(
                          Icons.battery_std_rounded,
                          color: glowColor,
                          size: 15,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'ESTIMATED STATE OF CHARGE',
                        style: GoogleFonts.inter(
                          fontSize: 10.5,
                          letterSpacing: 1.4,
                          color: AppColors.textMuted,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const Spacer(),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.secondarySurface,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          'Confidence: ${socEst.confidence.name.toUpperCase()}',
                          style: GoogleFonts.inter(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: glowColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  LiquidBatteryBox(
                    soc: soc,
                    voltage: measuredV,
                    current: telemetry.batteryCurrent,
                    power: telemetry.batteryPower,
                    trend: telemetryState.batteryTrend,
                    hasData: hasBattery,
                    isEstimated: true,
                    isStale: socEst.isStale,
                    showShuntCurrent: telemetry.hasBatteryCurrentSensor,
                    statusLabel: _flowLabel(flow),
                    height: 245,
                  ),
                  const SizedBox(height: 16),
                  _VoltageHealthBar(
                    voltage: measuredV,
                    config: battConfig,
                    hasData: hasBattery,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // ─── 3-Column Metrics ─────────────────────────────────
            Row(
              children: [
                _MiniStatCard(
                  label: 'Terminal V (Meas.)',
                  value: hasBattery
                      ? '${measuredV.toStringAsFixed(2)} V'
                      : 'Unavailable',
                  color: glowColor,
                ),
                const SizedBox(width: 10),
                _MiniStatCard(
                  label: 'Resting Eq. (Est.)',
                  value: socEst.restingEquivalentVoltage != null
                      ? '${socEst.restingEquivalentVoltage!.toStringAsFixed(2)} V'
                      : 'Unavailable',
                  color: AppColors.textPrimary,
                ),
                const SizedBox(width: 10),
                _MiniStatCard(
                  label: telemetry.hasBatteryCurrentSensor
                      ? 'Shunt Current'
                      : 'Battery Shunt',
                  value: telemetry.hasBatteryCurrentSensor
                      ? '${telemetry.batteryCurrent.toStringAsFixed(2)} A'
                      : 'Not Fitted',
                  color: telemetry.hasBatteryCurrentSensor
                      ? AppColors.textPrimary
                      : AppColors.textMuted,
                ),
              ],
            ),
            const SizedBox(height: 14),

            // ─── Peukert Backup Runtime Card ──────────────────────
            FlatCard(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  BatteryScreen._sectionHeader(
                    Icons.timer_outlined,
                    'BACKUP RUNTIME ESTIMATE (PEUKERT)',
                  ),
                  const SizedBox(height: 14),
                  if (!runtime.isCalculable)
                    Text(
                      runtime.explanation,
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        color: AppColors.textSecondary,
                      ),
                    )
                  else ...[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          runtime.expectedHours!.isInfinite
                              ? 'Covered by Solar'
                              : '~${runtime.expectedHours!.toStringAsFixed(1)} hrs',
                          style: GoogleFonts.jetBrainsMono(
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                            color: AppColors.primary,
                          ),
                        ),
                        if (runtime.bestCaseHours != null &&
                            runtime.worstCaseHours != null &&
                            !runtime.expectedHours!.isInfinite)
                          Text(
                            'Range ${runtime.worstCaseHours!.toStringAsFixed(1)}–${runtime.bestCaseHours!.toStringAsFixed(1)} h',
                            style: GoogleFonts.jetBrainsMono(
                              fontSize: 11.5,
                              color: AppColors.textSecondary,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Usable energy: ${runtime.usableEnergyKwh.toStringAsFixed(2)} kWh · Net discharge: ${runtime.netDischargeWatts.toStringAsFixed(0)} W · Confidence: ${runtime.confidence.name}',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),

            // ─── Lead-Acid Battery Health & Aging Score ──────────
            Consumer(
              builder: (_, ref2, __) {
                final healthAsync = ref2.watch(batteryHealthReportProvider);
                return healthAsync.when(
                  data: (h) => _BatteryHealthScoreCard(report: h),
                  loading: () => const SizedBox.shrink(),
                  error: (_, __) => const SizedBox.shrink(),
                );
              },
            ),
            const SizedBox(height: 14),

            // ─── Battery Details Card ─────────────────────────────
            FlatCard(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  BatteryScreen._sectionHeader(
                    Icons.analytics_outlined,
                    'BATTERY DETAILS',
                  ),
                  const SizedBox(height: 16),
                  _DetailRow(
                    label: 'Measured Voltage',
                    value: hasBattery
                        ? '${measuredV.toStringAsFixed(2)} V'
                        : 'Unavailable',
                  ),
                  _DetailDivider(),
                  _DetailRow(
                    label: 'Estimated SoC',
                    value: hasBattery
                        ? '~${(soc * 100).round()}%'
                        : 'Unavailable',
                    valueColor: glowColor,
                  ),
                  _DetailDivider(),
                  _DetailRow(
                    label: 'Flow State',
                    value: _flowLabel(flow),
                    valueColor:
                        flow == BatteryFlowState.charging ||
                            flow == BatteryFlowState.estimatedCharging
                        ? AppColors.batteryCharge
                        : flow == BatteryFlowState.discharging ||
                              flow == BatteryFlowState.estimatedDischarging
                        ? AppColors.batteryDischarge
                        : AppColors.batteryStandby,
                  ),
                  _DetailDivider(),
                  _DetailRow(
                    label: 'Estimation Method',
                    value: socEst.summaryLabel,
                    valueColor: AppColors.textSecondary,
                  ),
                  _DetailDivider(),
                  _DetailRow(
                    label: 'Battery Bank',
                    value: battConfig.displayLabel,
                  ),
                  if (todayDayStats?.batteryMinV != null &&
                      todayDayStats?.batteryMaxV != null) ...[
                    _DetailDivider(),
                    _DetailRow(
                      label: 'Today Min / Max V',
                      value:
                          '${todayDayStats!.batteryMinV!.toStringAsFixed(2)} V / ${todayDayStats.batteryMaxV!.toStringAsFixed(2)} V',
                      valueColor: AppColors.textPrimary,
                    ),
                  ],
                  if (telemetry.createdAt != null) ...[
                    _DetailDivider(),
                    _DetailRow(
                      label: 'Last Updated',
                      value: DateFormat(
                        'MMM d, h:mm:ss a',
                      ).format(telemetry.createdAt!.toLocal()),
                      valueColor: AppColors.textSecondary,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),

            _BatteryConfigCard(config: battConfig),
          ],
        );
      },
      loading: () => Center(
        child: CircularProgressIndicator(
          color: AppColors.primary,
          strokeWidth: 2,
        ),
      ),
      error: (_, __) => Center(
        child: _ErrorCard(
          message: 'Unable to load battery configuration',
          onRetry: () => ref.invalidate(batteryConfigProvider),
        ),
      ),
    );

    if (!showBackHeader) return body;

    return Scaffold(
      appBar: AppBar(title: const Text('Battery Bank')),
      body: SafeArea(top: false, child: body),
    );
  }

  static Widget _sectionHeader(IconData icon, String title) {
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: AppColors.primary.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, color: AppColors.primary, size: 14),
        ),
        const SizedBox(width: 8),
        Text(
          title,
          style: GoogleFonts.inter(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
            letterSpacing: 0.5,
          ),
        ),
      ],
    );
  }
}

class _BatteryStatusStrip extends StatelessWidget {
  final EffectiveTelemetryState state;
  const _BatteryStatusStrip({required this.state});

  @override
  Widget build(BuildContext context) {
    final Color color;
    final String label;
    final IconData icon;

    switch (state.freshness) {
      case FreshnessStatus.live:
        color = state.isUsingBle ? AppColors.teal : AppColors.success;
        icon = state.isUsingBle
            ? Icons.bluetooth_connected_rounded
            : Icons.cloud_done_rounded;
        label = state.isUsingBle
            ? 'Live local Bluetooth stream active'
            : 'Live telemetry active';
        break;
      case FreshnessStatus.delayed:
        color = AppColors.warning;
        icon = Icons.schedule_rounded;
        label = 'Telemetry delayed · waiting for latest sample';
        break;
      case FreshnessStatus.stale:
      case FreshnessStatus.offline:
        color = AppColors.warning;
        icon = Icons.history_rounded;
        final ts = state.reading.createdAt;
        label = ts != null
            ? 'Stale snapshot (${DateFormat('MMM d, h:mm a').format(ts.toLocal())})'
            : 'Showing stale cached snapshot';
        break;
      case FreshnessStatus.unavailable:
        color = AppColors.textMuted;
        icon = Icons.sensors_off_rounded;
        label = 'Battery sensor reading unavailable';
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _VoltageHealthBar extends StatelessWidget {
  final double voltage;
  final BatteryConfig config;
  final bool hasData;

  const _VoltageHealthBar({
    required this.voltage,
    required this.config,
    required this.hasData,
  });

  @override
  Widget build(BuildContext context) {
    final frac = hasData
        ? ((voltage - config.minVoltage) /
                  (config.maxVoltage - config.minVoltage))
              .clamp(0.0, 1.0)
        : 0.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final markerX = (frac * (width - 14)).clamp(0.0, width - 14);
            return SizedBox(
              height: 16,
              child: Stack(
                alignment: Alignment.centerLeft,
                children: [
                  Container(
                    height: 7,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(4),
                      gradient: LinearGradient(
                        colors: [
                          AppColors.batteryCritical,
                          AppColors.warning,
                          AppColors.batteryCharge,
                        ],
                        stops: const [0.0, 0.35, 0.85],
                      ),
                    ),
                  ),
                  if (hasData)
                    Positioned(
                      left: markerX,
                      child: Container(
                        width: 14,
                        height: 14,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: const Color(0xFF131316),
                            width: 2.5,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.45),
                              blurRadius: 4,
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              '${config.minVoltage.toStringAsFixed(1)}V Cutoff',
              style: GoogleFonts.jetBrainsMono(
                fontSize: 10,
                color: AppColors.textMuted,
              ),
            ),
            Text(
              '${config.lowVoltage.toStringAsFixed(1)}V Low',
              style: GoogleFonts.jetBrainsMono(
                fontSize: 10,
                color: AppColors.textMuted,
              ),
            ),
            Text(
              '${config.chemistry.fullRestVoltage.toStringAsFixed(1)}V Rest',
              style: GoogleFonts.jetBrainsMono(
                fontSize: 10,
                color: AppColors.textMuted,
              ),
            ),
            Text(
              '${config.maxVoltage.toStringAsFixed(1)}V Bulk',
              style: GoogleFonts.jetBrainsMono(
                fontSize: 10,
                color: AppColors.textMuted,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _BatteryHealthScoreCard extends StatelessWidget {
  final BatteryHealthReport report;
  const _BatteryHealthScoreCard({required this.report});

  @override
  Widget build(BuildContext context) {
    final Color accent;
    final String badge;
    switch (report.grade) {
      case BatteryHealthGrade.good:
        accent = AppColors.success;
        badge = 'GOOD';
        break;
      case BatteryHealthGrade.fair:
        accent = AppColors.warning;
        badge = 'FAIR';
        break;
      case BatteryHealthGrade.watch:
        accent = AppColors.error;
        badge = 'WATCH';
        break;
      case BatteryHealthGrade.insufficientData:
        accent = AppColors.textMuted;
        badge = 'NO DATA';
        break;
    }

    return FlatCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: BatteryScreen._sectionHeader(
                  Icons.health_and_safety_outlined,
                  'BATTERY HEALTH SCORE (EST.)',
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  badge,
                  style: GoogleFonts.inter(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: accent,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (!report.hasScore)
            Text(
              report.recommendation,
              style: GoogleFonts.inter(
                fontSize: 12.5,
                color: AppColors.textSecondary,
                height: 1.4,
              ),
            )
          else ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '${report.score}',
                  style: GoogleFonts.jetBrainsMono(
                    fontSize: 30,
                    fontWeight: FontWeight.w800,
                    color: accent,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 5, left: 3),
                  child: Text(
                    '/ 100 · ${report.daysEvaluated}d window',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      color: AppColors.textMuted,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              report.headline,
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              report.recommendation,
              style: GoogleFonts.inter(
                fontSize: 12,
                color: AppColors.textSecondary,
                height: 1.4,
              ),
            ),
            const Divider(height: 20),
            _DetailRow(
              label: 'Sulfation Risk',
              value:
                  '${report.sulfationRisk} (${report.underchargedDays}d < 14.0 V)',
              valueColor: report.sulfationRisk == 'Elevated'
                  ? AppColors.error
                  : (report.sulfationRisk == 'Moderate'
                        ? AppColors.warning
                        : AppColors.success),
            ),
            const SizedBox(height: 6),
            _DetailRow(
              label: 'Deep Discharges',
              value:
                  '${report.deepDischargeDays}d < 11.2 V · ${report.severeDischargeDays}d < 10.5 V',
              valueColor: report.severeDischargeDays > 0
                  ? AppColors.error
                  : AppColors.textPrimary,
            ),
            if (report.lowestMinV != null && report.highestMaxV != null) ...[
              const SizedBox(height: 6),
              _DetailRow(
                label: '14-Day Voltage Range',
                value:
                    '${report.lowestMinV!.toStringAsFixed(2)} V – ${report.highestMaxV!.toStringAsFixed(2)} V',
              ),
            ],
            if (report.loadSagPer100W != null) ...[
              const SizedBox(height: 6),
              _DetailRow(
                label: 'Live Load Sag',
                value: '${report.loadSagPer100W!.toStringAsFixed(2)} V / 100 W',
              ),
            ],
            const SizedBox(height: 8),
            Text(
              'Voltage-only estimate (no shunt fitted). Verify distilled water & resting voltage after 2+ hrs off load for exact cell health.',
              style: GoogleFonts.inter(
                fontSize: 10.5,
                color: AppColors.textMuted,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MiniStatCard extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _MiniStatCard({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: FlatCard(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        borderRadius: 16,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: AppColors.textMuted,
              ),
            ),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                style: GoogleFonts.jetBrainsMono(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: color,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  final String label;
  final String value;
  final Color? valueColor;

  const _DetailRow({required this.label, required this.value, this.valueColor});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: GoogleFonts.inter(
              color: AppColors.textSecondary,
              fontSize: 12.5,
            ),
          ),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: GoogleFonts.jetBrainsMono(
                fontWeight: FontWeight.w700,
                color: valueColor ?? AppColors.textPrimary,
                fontSize: 12.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailDivider extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Divider(color: AppColors.borderLight, height: 18);
  }
}

class _WarningBanner extends StatefulWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final bool urgent;

  const _WarningBanner({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.urgent,
  });

  @override
  State<_WarningBanner> createState() => _WarningBannerState();
}

class _WarningBannerState extends State<_WarningBanner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    if (widget.urgent) {
      _pulseController.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _pulseController,
      builder: (context, _) {
        final opacity = widget.urgent
            ? 0.72 + (_pulseController.value * 0.28)
            : 1.0;
        return Opacity(
          opacity: opacity,
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: widget.color.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: widget.color.withValues(alpha: 0.35),
                width: 1.5,
              ),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: widget.color.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(widget.icon, color: widget.color, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.title,
                        style: GoogleFonts.inter(
                          color: widget.color,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        widget.subtitle,
                        style: GoogleFonts.inter(
                          color: AppColors.textSecondary,
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _BatteryConfigCard extends ConsumerStatefulWidget {
  final BatteryConfig config;
  const _BatteryConfigCard({required this.config});

  @override
  ConsumerState<_BatteryConfigCard> createState() => _BatteryConfigCardState();
}

class _BatteryConfigCardState extends ConsumerState<_BatteryConfigCard> {
  late TextEditingController _solarMaxController;
  late TextEditingController _capacityController;

  @override
  void initState() {
    super.initState();
    _solarMaxController = TextEditingController(
      text: widget.config.solarMaxVoltage.toStringAsFixed(0),
    );
    _capacityController = TextEditingController(
      text: widget.config.capacityAh.toStringAsFixed(0),
    );
  }

  @override
  void didUpdateWidget(covariant _BatteryConfigCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.config.solarMaxVoltage != widget.config.solarMaxVoltage) {
      _solarMaxController.text = widget.config.solarMaxVoltage.toStringAsFixed(
        0,
      );
    }
    if (oldWidget.config.capacityAh != widget.config.capacityAh) {
      _capacityController.text = widget.config.capacityAh.toStringAsFixed(0);
    }
  }

  @override
  void dispose() {
    _solarMaxController.dispose();
    _capacityController.dispose();
    super.dispose();
  }

  Future<void> _applySettings() async {
    final voltage = double.tryParse(_solarMaxController.text.trim());
    final cap = double.tryParse(_capacityController.text.trim());
    final notifier = ref.read(batteryConfigProvider.notifier);
    if (voltage != null && voltage > 0) {
      await notifier.setSolarMaxVoltage(voltage);
    }
    if (cap != null && cap >= 20) {
      await notifier.setCapacityAh(cap);
    }
    if (!mounted) return;
    HapticFeedback.selectionClick();
    FocusScope.of(context).unfocus();
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Battery setup updated')));
  }

  @override
  Widget build(BuildContext context) {
    return FlatCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          BatteryScreen._sectionHeader(Icons.tune_rounded, 'BATTERY SETUP'),
          const SizedBox(height: 16),
          Text(
            'Chemistry',
            style: GoogleFonts.inter(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<BatteryChemistry>(
            initialValue: widget.config.chemistry,
            dropdownColor: AppColors.elevatedSurface,
            items: BatteryChemistry.values
                .map(
                  (c) => DropdownMenuItem(
                    value: c,
                    child: Text(
                      c.label,
                      style: GoogleFonts.inter(
                        fontSize: 13.5,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                )
                .toList(),
            onChanged: (chem) {
              if (chem != null) {
                ref.read(batteryConfigProvider.notifier).setChemistry(chem);
              }
            },
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Capacity (Ah)',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _capacityController,
                      keyboardType: TextInputType.number,
                      style: GoogleFonts.jetBrainsMono(
                        color: AppColors.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                      decoration: const InputDecoration(suffixText: 'Ah'),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Solar Max V',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _solarMaxController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      style: GoogleFonts.jetBrainsMono(
                        color: AppColors.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                      decoration: const InputDecoration(suffixText: 'V'),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: _applySettings,
              child: const Text('Save Battery Configuration'),
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.secondarySurface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              children: [
                _infoRow(
                  'Full Resting (100%)',
                  '${widget.config.chemistry.fullRestVoltage.toStringAsFixed(2)} V',
                  AppColors.batteryCharge,
                ),
                const SizedBox(height: 8),
                _infoRow(
                  'Low Warning',
                  '${widget.config.lowVoltage.toStringAsFixed(2)} V',
                  AppColors.warning,
                ),
                const SizedBox(height: 8),
                _infoRow(
                  'Critical',
                  '${widget.config.criticalVoltage.toStringAsFixed(2)} V',
                  AppColors.batteryCritical,
                ),
                const SizedBox(height: 8),
                _infoRow(
                  'Cutoff (0%)',
                  '${widget.config.minVoltage.toStringAsFixed(2)} V',
                  AppColors.textMuted,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _infoRow(String label, String value, Color color) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Row(
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 10),
            Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 12,
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
        Text(
          value,
          style: GoogleFonts.jetBrainsMono(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
          ),
        ),
      ],
    );
  }
}

class _ErrorCard extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _ErrorCard({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return FlatCard(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.error_outline_rounded, color: AppColors.error, size: 36),
          const SizedBox(height: 12),
          Text(
            message,
            style: GoogleFonts.inter(
              color: AppColors.textSecondary,
              fontSize: 14,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: onRetry,
            icon: Icon(
              Icons.refresh_rounded,
              size: 18,
              color: AppColors.primary,
            ),
            label: Text(
              'Retry',
              style: GoogleFonts.inter(
                color: AppColors.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
