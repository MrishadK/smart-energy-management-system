import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../data/providers/battery_config_provider.dart';
import '../../data/providers/insights_provider.dart';
import '../../data/providers/telemetry_provider.dart';
import '../../data/services/supabase_service.dart';
import '../../domain/models/solar_telemetry.dart';
import '../themes/app_theme.dart';
import '../widgets/glass_card.dart';
import '../widgets/power_history_chart.dart';

enum ChartTimeWindow {
  min10(Duration(minutes: 10), '10 Min'),
  min30(Duration(minutes: 30), '30 Min'),
  hr1(Duration(hours: 1), '1 Hour'),
  hr6(Duration(hours: 6), '6 Hours'),
  hr12(Duration(hours: 12), '12 Hours'),
  hr24(Duration(hours: 24), '24 Hours'),
  day7(Duration(days: 7), '7 Days'),
  day30(Duration(days: 30), '30 Days');

  final Duration duration;
  final String label;
  const ChartTimeWindow(this.duration, this.label);
}

enum _ChartFilter { all, power, battery, grid }

class AnalyticsScreen extends ConsumerStatefulWidget {
  const AnalyticsScreen({super.key});

  @override
  ConsumerState<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends ConsumerState<AnalyticsScreen> {
  AnalyticsPeriod _selectedPeriod = AnalyticsPeriod.day;
  ChartTimeWindow _selectedChart = ChartTimeWindow.hr1;
  _ChartFilter _chartFilter = _ChartFilter.all;

  String _periodLabel(AnalyticsPeriod p) {
    switch (p) {
      case AnalyticsPeriod.day:
        return 'Today';
      case AnalyticsPeriod.week:
        return 'Week';
      case AnalyticsPeriod.month:
        return 'Month';
      case AnalyticsPeriod.year:
        return 'Year';
      case AnalyticsPeriod.lifetime:
        return 'Lifetime';
    }
  }

  String _filterLabel(_ChartFilter f) {
    switch (f) {
      case _ChartFilter.all:
        return 'All';
      case _ChartFilter.power:
        return 'Solar & Grid';
      case _ChartFilter.battery:
        return 'Battery';
      case _ChartFilter.grid:
        return 'Mains AC';
    }
  }

  String _formatDuration(Duration d) {
    if (d.inMinutes < 1) return '${d.inSeconds}s';
    if (d.inHours < 1) return '${d.inMinutes}m';
    if (d.inDays < 1) return '${d.inHours}h ${d.inMinutes % 60}m';
    return '${d.inDays}d ${d.inHours % 24}h';
  }

  @override
  Widget build(BuildContext context) {
    final summaryAsync = ref.watch(analyticsSummaryProvider(_selectedPeriod));
    final bucketsAsync = ref.watch(
      chartBucketsProvider(_selectedChart.duration),
    );
    final battConfig =
        ref.watch(batteryConfigProvider).value ?? const BatteryConfig();
    final ksebThreshold = ref.watch(gridVoltageThresholdProvider);

    return RefreshIndicator(
      onRefresh: () async {
        HapticFeedback.mediumImpact();
        ref.invalidate(analyticsSummaryProvider(_selectedPeriod));
        ref.invalidate(chartBucketsProvider(_selectedChart.duration));
      },
      color: AppColors.primary,
      backgroundColor: AppColors.surface,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
        children: [
          Text(
            'Energy & Graphs',
            style: Theme.of(context).textTheme.displaySmall?.copyWith(
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Trapezoidal timestamp integration · server-bucketed trends with min/max peaks',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: AppColors.textMuted,
              fontSize: 12.5,
            ),
          ),
          const SizedBox(height: 18),

          // ─── Period Switcher ─────────────────────────────────
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              children: AnalyticsPeriod.values.map((period) {
                final isSelected = _selectedPeriod == period;
                return Expanded(
                  child: GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _selectedPeriod = period);
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 220),
                      padding: const EdgeInsets.symmetric(vertical: 9),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? AppColors.primary.withValues(alpha: 0.16)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(10),
                        border: isSelected
                            ? Border.all(
                                color: AppColors.primary.withValues(
                                  alpha: 0.35,
                                ),
                              )
                            : null,
                      ),
                      child: Center(
                        child: Text(
                          _periodLabel(period),
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            fontWeight: isSelected
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: isSelected
                                ? AppColors.primary
                                : AppColors.textMuted,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 18),

          // ─── Summary Section ─────────────────────────────────
          summaryAsync.when(
            data: (summary) {
              if (summary.totalReadings == 0) {
                return _buildEmptyState(
                  'No Recorded Readings Yet',
                  'No samples were logged for ${_periodLabel(_selectedPeriod).toLowerCase()}. '
                      'Once your gateway sends telemetry, totals and savings appear here.',
                );
              }

              final solarKwh = summary.totalProductionKwh;
              final ksebKwh = summary.ksebGridKwh;
              final inverterKwh = summary.inverterAcKwh;
              final totalVsGrid = solarKwh + ksebKwh;
              final solarShare = totalVsGrid > 0
                  ? (solarKwh / totalVsGrid)
                  : 1.0;

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: _BentoStat(
                          icon: Icons.wb_sunny_rounded,
                          color: AppColors.solar,
                          label: 'Solar Yield',
                          value: solarKwh.toStringAsFixed(3),
                          unit: 'kWh',
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _BentoStat(
                          icon: Icons.electrical_services_rounded,
                          color: AppColors.grid,
                          label: 'KSEB Grid',
                          value: ksebKwh.toStringAsFixed(3),
                          unit: 'kWh',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: _BentoStat(
                          icon: Icons.bolt_rounded,
                          color: AppColors.teal,
                          label: 'Inverter AC',
                          value: inverterKwh.toStringAsFixed(3),
                          unit: 'kWh',
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _BentoStat(
                          icon: Icons.timer_rounded,
                          color: AppColors.success,
                          label: 'Solar Uptime',
                          value: _formatUptime(summary.solarUptimeHours),
                          unit: summary.solarUptimeHours >= 1 ? 'hrs' : 'min',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // ─── Data Integrity & Performance Card ─────────
                  FlatCard(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'SOLAR VS KSEB MIX',
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.2,
                                color: AppColors.textMuted,
                              ),
                            ),
                            Text(
                              '${(solarShare * 100).toStringAsFixed(0)}% Solar · ${((1 - solarShare) * 100).toStringAsFixed(0)}% KSEB',
                              style: GoogleFonts.jetBrainsMono(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: Row(
                            children: [
                              if (solarShare > 0)
                                Expanded(
                                  flex: (solarShare * 1000).round().clamp(
                                    1,
                                    1000,
                                  ),
                                  child: Container(
                                    height: 8,
                                    color: AppColors.solar,
                                  ),
                                ),
                              if (solarShare < 1)
                                Expanded(
                                  flex: ((1 - solarShare) * 1000).round().clamp(
                                    1,
                                    1000,
                                  ),
                                  child: Container(
                                    height: 8,
                                    color: AppColors.grid,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        _detailRow(
                          'Data Coverage',
                          '${summary.coveragePercent.toStringAsFixed(1)}% (${summary.gapCount} gaps)',
                          summary.coveragePercent >= 80
                              ? AppColors.success
                              : AppColors.warning,
                        ),
                        Divider(color: AppColors.borderLight, height: 18),
                        _detailRow(
                          'Missing Telemetry',
                          _formatDuration(summary.missingDuration),
                          AppColors.textSecondary,
                        ),
                        Divider(color: AppColors.borderLight, height: 18),
                        _detailRow(
                          'Peak Solar Power',
                          '${summary.peakSolarWatts.toStringAsFixed(1)} W',
                          AppColors.solar,
                        ),
                        Divider(color: AppColors.borderLight, height: 18),
                        _detailRow(
                          'Time-Weighted Avg Solar',
                          '${summary.avgSolarWatts.toStringAsFixed(1)} W',
                          AppColors.textPrimary,
                        ),
                        Divider(color: AppColors.borderLight, height: 18),
                        _detailRow(
                          'Peak KSEB (≥${ksebThreshold.toStringAsFixed(0)}V)',
                          '${summary.peakKsebWatts.toStringAsFixed(1)} W',
                          AppColors.grid,
                        ),
                        Divider(color: AppColors.borderLight, height: 18),
                        _detailRow(
                          'Peak Inverter (<${ksebThreshold.toStringAsFixed(0)}V)',
                          '${summary.peakInverterWatts.toStringAsFixed(1)} W',
                          AppColors.teal,
                        ),
                        Divider(color: AppColors.borderLight, height: 18),
                        _detailRow(
                          'Total Home AC Output',
                          '${summary.acLoadKwh.toStringAsFixed(3)} kWh',
                          AppColors.textPrimary,
                        ),
                        if (summary.cumulativeCounterAcKwh != null) ...[
                          Divider(color: AppColors.borderLight, height: 18),
                          _detailRow(
                            'PZEM Counter Delta',
                            '${summary.cumulativeCounterAcKwh!.toStringAsFixed(3)} kWh',
                            AppColors.textSecondary,
                          ),
                        ],
                        Divider(color: AppColors.borderLight, height: 18),
                        _detailRow(
                          'Logged Samples',
                          NumberFormat('#,###').format(summary.totalReadings),
                          AppColors.textSecondary,
                        ),
                        if (summary.lastReadingAt != null) ...[
                          Divider(color: AppColors.borderLight, height: 18),
                          _detailRow(
                            'Last Sample',
                            DateFormat(
                              'MMM d, h:mm a',
                            ).format(summary.lastReadingAt!.toLocal()),
                            AppColors.textMuted,
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              );
            },
            loading: () => Padding(
              padding: const EdgeInsets.symmetric(vertical: 40),
              child: Center(
                child: CircularProgressIndicator(
                  color: AppColors.primary,
                  strokeWidth: 2,
                ),
              ),
            ),
            error: (_, __) => _buildErrorCard(
              'Unable to Load Summary',
              'Check your internet connection and pull down to refresh.',
              () => ref.invalidate(analyticsSummaryProvider(_selectedPeriod)),
            ),
          ),
          const SizedBox(height: 12),

          _EnergyInsightsCard(period: _selectedPeriod),
          const SizedBox(height: 26),

          // ─── Interactive Graphs Header ────────────────────────
          Text(
            'Interactive Bucketed Trends',
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            'Bucket interval: ${bucketSecondsForWindow(_selectedChart.duration)}s · Slide finger to inspect time & spikes',
            style: GoogleFonts.inter(fontSize: 12, color: AppColors.textMuted),
          ),
          const SizedBox(height: 14),

          // ─── Time Window Pills ────────────────────────────────
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: ChartTimeWindow.values.map((window) {
                final isSelected = _selectedChart == window;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _selectedChart = window);
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? AppColors.primary.withValues(alpha: 0.16)
                            : AppColors.secondarySurface,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: isSelected
                              ? AppColors.primary.withValues(alpha: 0.45)
                              : AppColors.border,
                        ),
                      ),
                      child: Text(
                        window.label,
                        style: GoogleFonts.inter(
                          color: isSelected
                              ? AppColors.primary
                              : AppColors.textSecondary,
                          fontSize: 12,
                          fontWeight: isSelected
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 10),

          // ─── Metric Category Filter Pills ─────────────────────
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: _ChartFilter.values.map((filter) {
                final isSelected = _chartFilter == filter;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _chartFilter = filter);
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? AppColors.elevatedSurface
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: isSelected
                              ? AppColors.textMuted.withValues(alpha: 0.5)
                              : AppColors.border,
                        ),
                      ),
                      child: Text(
                        _filterLabel(filter),
                        style: GoogleFonts.inter(
                          fontSize: 11.5,
                          fontWeight: isSelected
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: isSelected
                              ? AppColors.textPrimary
                              : AppColors.textMuted,
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 16),

          // ─── Bucketed Charts ──────────────────────────────────
          bucketsAsync.when(
            data: (buckets) {
              if (buckets.isEmpty) {
                return _buildEmptyState(
                  'No Samples in Last ${_selectedChart.label}',
                  'Try selecting a longer time window (like 6 Hours or 7 Days), '
                      'or pull down to refresh once new readings arrive.',
                );
              }

              final solarPoints = [
                for (final b in buckets)
                  TelemetryChartPoint(
                    value: b.solarAvgW,
                    timestamp: b.timestamp,
                    detail:
                        'Max ${b.solarMaxW.toStringAsFixed(0)}W · ${b.solarKwh.toStringAsFixed(3)} kWh',
                  ),
              ];

              final ksebPowerPoints = [
                for (final b in buckets)
                  TelemetryChartPoint(
                    value: b.ksebAvgW,
                    timestamp: b.timestamp,
                    detail: b.gridAvgV >= ksebThreshold
                        ? 'KSEB ${b.gridAvgV.toStringAsFixed(0)}V · ${b.ksebKwh.toStringAsFixed(3)} kWh'
                        : b.gridAvgV > 5.0
                        ? 'Inverter (${b.gridAvgV.toStringAsFixed(0)}V)'
                        : 'AC Off',
                  ),
              ];

              final acOutputPowerPoints = [
                for (final b in buckets)
                  TelemetryChartPoint(
                    value: b.acAvgW,
                    timestamp: b.timestamp,
                    detail:
                        'Max ${b.acMaxW.toStringAsFixed(0)}W · ${b.acKwh.toStringAsFixed(3)} kWh',
                  ),
              ];

              final batteryPoints = [
                for (final b in buckets)
                  TelemetryChartPoint(
                    value: b.batteryAvgV,
                    timestamp: b.timestamp,
                    detail:
                        'Est. ${(battConfig.calculateSoC(b.batteryAvgV) * 100).round()}% · ${b.batteryMinV.toStringAsFixed(2)}–${b.batteryMaxV.toStringAsFixed(2)}V',
                  ),
              ];

              final gridVoltagePoints = [
                for (final b in buckets)
                  TelemetryChartPoint(
                    value: b.gridAvgV,
                    timestamp: b.timestamp,
                    detail: b.gridAvgV >= ksebThreshold
                        ? 'KSEB Grid'
                        : b.gridAvgV > 5.0
                        ? 'Inverter Out'
                        : 'AC Off',
                  ),
              ];

              final gridFreqPoints = [
                for (final b in buckets)
                  TelemetryChartPoint(
                    value: b.gridAvgHz,
                    timestamp: b.timestamp,
                    detail: b.gridAvgV >= ksebThreshold
                        ? 'KSEB Sync'
                        : b.gridAvgV > 5.0
                        ? 'Inverter Out'
                        : 'AC Off',
                  ),
              ];

              final showPower =
                  _chartFilter == _ChartFilter.all ||
                  _chartFilter == _ChartFilter.power;
              final showBattery =
                  _chartFilter == _ChartFilter.all ||
                  _chartFilter == _ChartFilter.battery;
              final showGrid =
                  _chartFilter == _ChartFilter.all ||
                  _chartFilter == _ChartFilter.grid;

              final solarPeakBucket = buckets
                  .map((b) => b.solarMaxW)
                  .reduce((a, b) => a > b ? a : b);
              final acPeakBucket = buckets
                  .map((b) => b.acMaxW)
                  .reduce((a, b) => a > b ? a : b);

              return Column(
                children: [
                  if (showPower) ...[
                    _buildChartCard(
                      title: 'Solar vs KSEB Grid Power',
                      subtitle:
                          'KSEB only counted at ≥${ksebThreshold.toStringAsFixed(0)} V (excludes Inverter)',
                      unit: 'W',
                      icon: Icons.compare_arrows_rounded,
                      color: AppColors.solar,
                      points: solarPoints,
                      secondaryPoints: ksebPowerPoints,
                      secondaryColor: AppColors.grid,
                      primaryLabel: 'Solar W',
                      secondaryLabel: 'KSEB W',
                      minFloor: 0,
                      minSpan: 50,
                    ),
                    const SizedBox(height: 14),
                    _buildChartCard(
                      title: 'Solar Power',
                      subtitle:
                          'Bucketed PV output (true spike peak: ${solarPeakBucket.toStringAsFixed(0)} W)',
                      unit: 'W',
                      icon: Icons.wb_sunny_rounded,
                      color: AppColors.solar,
                      points: solarPoints,
                      minFloor: 0,
                      minSpan: 30,
                      overrideMax: solarPeakBucket,
                    ),
                    const SizedBox(height: 14),
                  ],
                  if (showBattery) ...[
                    _buildChartCard(
                      title: 'Battery Voltage',
                      subtitle:
                          '12V bank terminal voltage & estimated resting SoC',
                      unit: 'V',
                      fractionDigits: 2,
                      icon: Icons.battery_charging_full_rounded,
                      color: AppColors.batteryCharge,
                      points: batteryPoints,
                      minSpan: 1.4,
                      referenceValue: battConfig.lowVoltage,
                      referenceLabel:
                          'Low ${battConfig.lowVoltage.toStringAsFixed(1)}V',
                    ),
                    const SizedBox(height: 14),
                  ],
                  if (showGrid) ...[
                    _buildChartCard(
                      title: 'KSEB Grid Import Power',
                      subtitle:
                          'Mains draw only when AC ≥${ksebThreshold.toStringAsFixed(0)} V',
                      unit: 'W',
                      icon: Icons.electrical_services_rounded,
                      color: AppColors.grid,
                      points: ksebPowerPoints,
                      minFloor: 0,
                      minSpan: 40,
                    ),
                    const SizedBox(height: 14),
                    _buildChartCard(
                      title: 'Total AC Output Power',
                      subtitle:
                          'PZEM-004T Inverter + KSEB (true spike peak: ${acPeakBucket.toStringAsFixed(0)} W)',
                      unit: 'W',
                      icon: Icons.bolt_rounded,
                      color: AppColors.teal,
                      points: acOutputPowerPoints,
                      minFloor: 0,
                      minSpan: 40,
                      overrideMax: acPeakBucket,
                    ),
                    const SizedBox(height: 14),
                    _buildChartCard(
                      title: 'AC Output Voltage',
                      subtitle:
                          '<${ksebThreshold.toStringAsFixed(0)}V = Inverter · ≥${ksebThreshold.toStringAsFixed(0)}V = KSEB',
                      unit: 'V',
                      icon: Icons.power_rounded,
                      color: AppColors.platinum,
                      points: gridVoltagePoints,
                      minFloor: 0,
                      minSpan: 30,
                      referenceValue: ksebThreshold,
                      referenceLabel:
                          'KSEB ${ksebThreshold.toStringAsFixed(0)}V',
                    ),
                    const SizedBox(height: 14),
                    _buildChartCard(
                      title: 'AC Output Frequency',
                      subtitle: 'Inverter / Mains AC frequency',
                      unit: 'Hz',
                      icon: Icons.waves_rounded,
                      color: AppColors.teal,
                      points: gridFreqPoints,
                      minFloor: 0,
                      minSpan: 5,
                      referenceValue: 50.0,
                      referenceLabel: '50 Hz',
                    ),
                  ],
                ],
              );
            },
            loading: () => Padding(
              padding: const EdgeInsets.symmetric(vertical: 60),
              child: Center(
                child: CircularProgressIndicator(
                  color: AppColors.primary,
                  strokeWidth: 2,
                ),
              ),
            ),
            error: (_, __) => _buildErrorCard(
              'Unable to Load Charts',
              'Could not fetch telemetry history. Pull down to retry.',
              () =>
                  ref.invalidate(chartBucketsProvider(_selectedChart.duration)),
            ),
          ),
        ],
      ),
    );
  }

  String _formatUptime(double hours) {
    if (hours < 0.017) return '0';
    if (hours < 1) return (hours * 60).toStringAsFixed(0);
    return hours.toStringAsFixed(1);
  }

  Widget _detailRow(String label, String value, Color color) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: GoogleFonts.inter(
            color: AppColors.textSecondary,
            fontSize: 12.5,
          ),
        ),
        Text(
          value,
          style: GoogleFonts.jetBrainsMono(
            fontWeight: FontWeight.w700,
            color: color,
            fontSize: 12.5,
          ),
        ),
      ],
    );
  }

  Widget _buildChartCard({
    required String title,
    required String subtitle,
    required String unit,
    required IconData icon,
    required Color color,
    required List<TelemetryChartPoint> points,
    int fractionDigits = 1,
    List<TelemetryChartPoint>? secondaryPoints,
    Color? secondaryColor,
    String? primaryLabel,
    String? secondaryLabel,
    double? minSpan,
    double? minFloor,
    double? referenceValue,
    String? referenceLabel,
    double? overrideMax,
  }) {
    double min = 0, max = 0, avg = 0;
    if (points.isNotEmpty) {
      final vals = points.map((p) => p.value);
      min = vals.reduce((a, b) => a < b ? a : b);
      max = overrideMax ?? vals.reduce((a, b) => a > b ? a : b);
      avg = vals.reduce((a, b) => a + b) / points.length;
    }

    return FlatCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(icon, color: color, size: 16),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: GoogleFonts.inter(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              if (points.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.secondarySurface,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Text(
                    '${points.last.value.toStringAsFixed(fractionDigits)} $unit',
                    style: GoogleFonts.jetBrainsMono(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: color,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          PowerHistoryChart(
            height: 165,
            points: points,
            secondaryPoints: secondaryPoints,
            unit: unit,
            fractionDigits: fractionDigits,
            lineColor: color,
            secondaryColor: secondaryColor,
            primaryLabel: primaryLabel,
            secondaryLabel: secondaryLabel,
            minSpan: minSpan,
            minFloor: minFloor,
            referenceValue: referenceValue,
            referenceLabel: referenceLabel,
          ),
          if (points.isNotEmpty) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.secondarySurface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _buildStatItem(
                    'MIN',
                    '${min.toStringAsFixed(fractionDigits)} $unit',
                    color,
                  ),
                  Container(width: 1, height: 26, color: AppColors.border),
                  _buildStatItem(
                    'AVG',
                    '${avg.toStringAsFixed(fractionDigits)} $unit',
                    AppColors.textPrimary,
                  ),
                  Container(width: 1, height: 26, color: AppColors.border),
                  _buildStatItem(
                    'MAX',
                    '${max.toStringAsFixed(fractionDigits)} $unit',
                    color,
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildStatItem(String label, String value, Color color) {
    return Column(
      children: [
        Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 9.5,
            fontWeight: FontWeight.w700,
            color: AppColors.textMuted,
            letterSpacing: 1.1,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          style: GoogleFonts.jetBrainsMono(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: color,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }

  Widget _buildEmptyState(String title, String message) {
    return FlatCard(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 8),
        child: Column(
          children: [
            Icon(
              Icons.analytics_outlined,
              color: AppColors.textMuted,
              size: 42,
            ),
            const SizedBox(height: 12),
            Text(
              title,
              style: GoogleFonts.inter(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              message,
              style: GoogleFonts.inter(
                fontSize: 12.5,
                color: AppColors.textSecondary,
                height: 1.5,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorCard(String title, String message, VoidCallback onRetry) {
    return FlatCard(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 8),
        child: Column(
          children: [
            Icon(Icons.cloud_off_rounded, color: AppColors.error, size: 36),
            const SizedBox(height: 12),
            Text(
              title,
              style: GoogleFonts.inter(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              message,
              style: GoogleFonts.inter(
                fontSize: 12,
                color: AppColors.textSecondary,
                height: 1.5,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: onRetry,
              icon: Icon(
                Icons.refresh_rounded,
                size: 16,
                color: AppColors.primary,
              ),
              label: Text(
                'Try Again',
                style: GoogleFonts.inter(
                  color: AppColors.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BentoStat extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final String value;
  final String unit;

  const _BentoStat({
    required this.icon,
    required this.color,
    required this.label,
    required this.value,
    required this.unit,
  });

  @override
  Widget build(BuildContext context) {
    return FlatCard(
      padding: const EdgeInsets.all(15),
      borderRadius: 18,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, color: color, size: 15),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                value,
                style: GoogleFonts.jetBrainsMono(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 5),
              Text(
                unit,
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _EnergyInsightsCard extends ConsumerWidget {
  final AnalyticsPeriod period;
  const _EnergyInsightsCard({required this.period});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summaryAsync = ref.watch(analyticsSummaryProvider(period));
    final settings = ref.watch(insightsSettingsProvider);
    final summary = summaryAsync.value;

    if (summary == null || summary.totalReadings == 0) {
      return const SizedBox.shrink();
    }

    final solarKwh = summary.totalProductionKwh;
    final ksebKwh = summary.ksebGridKwh;
    final savings = settings.solarSavings(solarKwh);
    final gridCost = settings.gridCost(ksebKwh);
    final co2 = settings.co2Avoided(solarKwh);
    final total = solarKwh + ksebKwh;
    final solarShare = total > 0 ? (solarKwh / total) : 1.0;
    final cur = settings.currencySymbol;

    return FlatCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  Icons.savings_rounded,
                  color: AppColors.primary,
                  size: 16,
                ),
              ),
              const SizedBox(width: 10),
              Text(
                'SAVINGS & IMPACT (EST.)',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                  letterSpacing: 0.8,
                ),
              ),
              const Spacer(),
              GestureDetector(
                onTap: () => _showTariffEditor(context, ref, settings),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.secondarySurface,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.tune_rounded,
                        size: 13,
                        color: AppColors.textSecondary,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        'Tariff',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _InsightTile(
                  icon: Icons.wb_sunny_rounded,
                  color: AppColors.solar,
                  label: 'Solar value',
                  value: '$cur${savings.toStringAsFixed(2)}',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _InsightTile(
                  icon: Icons.receipt_long_rounded,
                  color: AppColors.grid,
                  label: 'KSEB grid cost',
                  value: '$cur${gridCost.toStringAsFixed(2)}',
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _InsightTile(
                  icon: Icons.eco_rounded,
                  color: AppColors.success,
                  label: 'CO₂ avoided',
                  value: '${co2.toStringAsFixed(1)} kg',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _InsightTile(
                  icon: Icons.pie_chart_rounded,
                  color: AppColors.teal,
                  label: 'Solar share',
                  value: '${(solarShare * 100).toStringAsFixed(0)}%',
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            'Calculated at $cur${settings.tariffPerKwh.toStringAsFixed(2)}/kWh '
            'and ${settings.co2FactorKgPerKwh.toStringAsFixed(2)} kg CO₂/kWh using active power (W) only.',
            style: GoogleFonts.inter(fontSize: 11, color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }

  void _showTariffEditor(
    BuildContext context,
    WidgetRef ref,
    InsightsSettings settings,
  ) {
    final currencyCtrl = TextEditingController(text: settings.currencySymbol);
    final tariffCtrl = TextEditingController(
      text: settings.tariffPerKwh.toString(),
    );
    final co2Ctrl = TextEditingController(
      text: settings.co2FactorKgPerKwh.toString(),
    );

    showDialog(
      context: context,
      builder: (dc) => AlertDialog(
        title: Text(
          'Cost & CO₂ settings',
          style: GoogleFonts.inter(
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimary,
          ),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _field('Currency symbol', currencyCtrl),
            const SizedBox(height: 12),
            _field('Tariff per kWh', tariffCtrl, number: true),
            const SizedBox(height: 12),
            _field('CO₂ kg per kWh', co2Ctrl, number: true),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dc).pop(),
            child: Text(
              'Cancel',
              style: TextStyle(color: AppColors.textSecondary),
            ),
          ),
          ElevatedButton(
            onPressed: () {
              ref
                  .read(insightsSettingsProvider.notifier)
                  .update(
                    currencySymbol: currencyCtrl.text.trim().isEmpty
                        ? '\$'
                        : currencyCtrl.text.trim(),
                    tariffPerKwh: double.tryParse(tariffCtrl.text.trim()),
                    co2FactorKgPerKwh: double.tryParse(co2Ctrl.text.trim()),
                  );
              Navigator.of(dc).pop();
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  Widget _field(
    String label,
    TextEditingController controller, {
    bool number = false,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          keyboardType: number
              ? const TextInputType.numberWithOptions(decimal: true)
              : TextInputType.text,
          style: TextStyle(color: AppColors.textPrimary),
        ),
      ],
    );
  }
}

class _InsightTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final String value;

  const _InsightTile({
    required this.icon,
    required this.color,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: AppColors.secondarySurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 17),
          const SizedBox(height: 8),
          Text(
            value,
            style: GoogleFonts.jetBrainsMono(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: GoogleFonts.inter(fontSize: 11, color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }
}
