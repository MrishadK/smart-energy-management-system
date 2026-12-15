import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../data/providers/battery_config_provider.dart';
import '../../data/providers/telemetry_provider.dart';
import '../../data/services/supabase_service.dart';
import '../../domain/models/solar_telemetry.dart';
import '../../domain/services/solar_analyzer.dart';
import '../themes/app_theme.dart';
import '../widgets/glass_card.dart';
import '../widgets/power_gauge.dart';
import '../widgets/power_history_chart.dart';
import '../widgets/settings_scaffold.dart';

class SolarPerformanceScreen extends ConsumerWidget {
  const SolarPerformanceScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final telemetryState = ref.watch(effectiveTelemetryProvider);
    final config =
        ref.watch(batteryConfigProvider).value ?? const BatteryConfig();
    final bucketsAsync = ref.watch(chartBucketsProvider(const Duration(hours: 6)));
    final report = telemetryState.solarReport;
    final r = telemetryState.reading;

    final Color statusColor;
    switch (report.condition) {
      case SolarCondition.normalProducing:
      case SolarCondition.mpptThrottledBatteryFull:
        statusColor = AppColors.success;
        break;
      case SolarCondition.nightStandby:
        statusColor = AppColors.textMuted;
        break;
      case SolarCondition.suspectedShadingOrCloud:
      case SolarCondition.sensorUnavailable:
        statusColor = AppColors.warning;
        break;
      case SolarCondition.possibleSensorFault:
        statusColor = AppColors.error;
        break;
    }

    return SettingsScaffold(
      title: 'Solar Performance',
      subtitle: '2×180W series array (${config.ratedSolarWp.round()}Wp) · Ashapower NOVA-40 MPPT',
      children: [
        // ─── Live Generation Arc + Clear-Sky Comparison ──────────
        GlowCard(
          glowColor: AppColors.solar,
          padding: const EdgeInsets.all(18),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'LIVE ARRAY OUTPUT',
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.3,
                      color: AppColors.textMuted,
                    ),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      report.headline,
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: statusColor,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              PowerGauge(
                watts: report.currentWatts,
                maxWatts: report.ratedWatts,
                size: 210,
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.secondarySurface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      report.detail,
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Clear-sky model estimate',
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            color: AppColors.textMuted,
                          ),
                        ),
                        Text(
                          '~${report.expectedClearSkyWatts.toStringAsFixed(0)} W',
                          style: GoogleFonts.jetBrainsMono(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: AppColors.solar,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // ─── Key Solar KPIs ──────────────────────────────────────
        Row(
          children: [
            Expanded(
              child: _KpiBox(
                label: 'Daily Yield',
                value: '${report.dailyEnergyKwh.toStringAsFixed(2)} kWh',
                sub: report.vsYesterdayPercent != null
                    ? '${report.vsYesterdayPercent! >= 0 ? '+' : ''}${report.vsYesterdayPercent!.toStringAsFixed(0)}% vs yesterday'
                    : 'Trapezoidal integral',
                color: AppColors.solar,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _KpiBox(
                label: 'Full-Sun Hours',
                value: '${report.equivalentFullSunHours.toStringAsFixed(2)} h',
                sub: 'Yield ÷ ${(report.ratedWatts / 1000).toStringAsFixed(2)} kWp',
                color: AppColors.primary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _KpiBox(
                label: 'Daily Peak',
                value: '${report.dailyPeakWatts.toStringAsFixed(0)} W',
                sub: '${((report.dailyPeakWatts / report.ratedWatts) * 100).round()}% of rated',
                color: AppColors.solar,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _KpiBox(
                label: 'PV V / I (Measured)',
                value: r.solarValid == true
                    ? '${r.displaySolarVoltage.toStringAsFixed(1)} V'
                    : 'Unavailable',
                sub: r.solarValid == true
                    ? '${r.displaySolarCurrent.toStringAsFixed(2)} A · Vmp ~${config.solarVmp.round()}V'
                    : 'Waiting for PV sensor',
                color: AppColors.textPrimary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),

        // ─── 6-Hour Solar Power Trend ────────────────────────────
        FlatCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '6-Hour Solar Harvest Trend',
                style: GoogleFonts.inter(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Bucketed average watts with peak spike metadata',
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  color: AppColors.textMuted,
                ),
              ),
              const SizedBox(height: 12),
              bucketsAsync.when(
                data: (buckets) {
                  final pts = buckets
                      .map(
                        (b) => TelemetryChartPoint(
                          value: b.solarAvgW,
                          timestamp: b.timestamp,
                          detail:
                              'Peak ${b.solarMaxW.toStringAsFixed(0)}W · ${b.solarKwh.toStringAsFixed(3)} kWh',
                        ),
                      )
                      .toList();
                  return PowerHistoryChart(
                    height: 165,
                    points: pts,
                    unit: 'W',
                    lineColor: AppColors.solar,
                    minFloor: 0,
                    minSpan: 40,
                  );
                },
                loading: () => const SizedBox(
                  height: 120,
                  child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                ),
                error: (_, __) => Text(
                  'Unable to load solar chart buckets.',
                  style: GoogleFonts.inter(color: AppColors.textMuted),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // ─── Array Orientation & Capacity Tuning ─────────────────
        FlatCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'ARRAY CONFIGURATION',
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.1,
                  color: AppColors.textMuted,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Orientation / Tilt Derate',
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  Text(
                    '${(config.panelTiltEfficiency * 100).round()}%',
                    style: GoogleFonts.jetBrainsMono(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppColors.solar,
                    ),
                  ),
                ],
              ),
              Slider(
                value: config.panelTiltEfficiency.clamp(0.5, 1.0),
                min: 0.5,
                max: 1.0,
                divisions: 10,
                onChanged: (v) {
                  HapticFeedback.selectionClick();
                  ref
                      .read(batteryConfigProvider.notifier)
                      .setPanelTiltEfficiency(v);
                },
              ),
              Text(
                'Rated Array: ${config.ratedSolarWp.round()} Wp (Vmp ${config.solarVmp.round()}V, Voc ${config.solarMaxVoltage.round()}V, Imp ${config.solarImp.round()}A). Adjust orientation factor if panels face East/West or sit flat.',
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  color: AppColors.textMuted,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _KpiBox extends StatelessWidget {
  final String label;
  final String value;
  final String sub;
  final Color color;

  const _KpiBox({
    required this.label,
    required this.value,
    required this.sub,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return FlatCard(
      padding: const EdgeInsets.all(14),
      borderRadius: 16,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: AppColors.textMuted,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: GoogleFonts.jetBrainsMono(
              fontSize: 19,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            sub,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.inter(
              fontSize: 10.5,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
