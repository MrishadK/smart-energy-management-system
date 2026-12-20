import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../data/providers/battery_config_provider.dart';
import '../../data/providers/historical_analytics_provider.dart';
import '../../data/services/supabase_service.dart';
import '../../domain/models/solar_telemetry.dart';
import '../themes/app_theme.dart';
import '../widgets/glass_card.dart';
import '../widgets/power_history_chart.dart';

enum _ChartFilter { all, solarGrid, battery, mainsAc, health }

class AnalyticsScreen extends ConsumerStatefulWidget {
  const AnalyticsScreen({super.key});

  @override
  ConsumerState<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends ConsumerState<AnalyticsScreen> {
  _ChartFilter _chartFilter = _ChartFilter.all;
  bool _showDetailedBreakdown = false;

  String _filterLabel(_ChartFilter f) {
    switch (f) {
      case _ChartFilter.all:
        return 'All';
      case _ChartFilter.solarGrid:
        return 'Solar & Grid';
      case _ChartFilter.battery:
        return 'Battery';
      case _ChartFilter.mainsAc:
        return 'Mains AC';
      case _ChartFilter.health:
        return 'Device Health';
    }
  }

  String _formatDuration(Duration d) {
    if (d.inMinutes < 1) return '${d.inSeconds}s';
    if (d.inHours < 1) return '${d.inMinutes}m';
    if (d.inDays < 1) return '${d.inHours}h ${d.inMinutes % 60}m';
    return '${d.inDays}d ${d.inHours % 24}h';
  }

  Future<void> _open60DayCalendarPicker(
    BuildContext context,
    DateTime selectedDay,
    Map<DateTime, CalendarDaySummary> markers,
  ) async {
    final todayIst = currentIstCalendarDate();
    final oldestIst = oldestPermittedHistoryDate();

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => _SixtyDayCalendarSheet(
        selectedDay: selectedDay,
        todayIst: todayIst,
        oldestIst: oldestIst,
        markers: markers,
        onPickDay: (d) {
          ref.read(selectedHistoryDateProvider.notifier).selectDate(d);
          if (d != todayIst &&
              ref.read(selectedGraphWindowProvider).duration <
                  const Duration(hours: 24)) {
            ref
                .read(selectedGraphWindowProvider.notifier)
                .setWindow(GraphTimeWindow.hr24);
          }
          Navigator.of(ctx).pop();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final selectedDay = ref.watch(selectedHistoryDateProvider);
    final window = ref.watch(selectedGraphWindowProvider);
    final calendarMap =
        ref.watch(historicalCalendarDaysProvider).value ?? const {};
    final dayDetailAsync = ref.watch(selectedDayAnalyticsProvider);
    final bucketsAsync = ref.watch(historicalBucketsV2Provider);
    final battConfig =
        ref.watch(batteryConfigProvider).value ?? const BatteryConfig();
    final ksebThreshold = ref.watch(gridVoltageThresholdProvider);

    final todayIst = currentIstCalendarDate();
    final oldestIst = oldestPermittedHistoryDate();
    final isToday = selectedDay == todayIst;
    final canPrev = selectedDay.isAfter(oldestIst);
    final canNext = selectedDay.isBefore(todayIst);

    return RefreshIndicator(
      onRefresh: () async {
        HapticFeedback.mediumImpact();
        ref.invalidate(historicalCalendarDaysProvider);
        ref.invalidate(selectedDayAnalyticsProvider);
        ref.invalidate(historicalBucketsV2Provider);
      },
      color: AppColors.primary,
      backgroundColor: AppColors.surface,
      child: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          MediaQuery.of(context).padding.bottom + 104,
        ),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Energy & Graphs',
                  style: Theme.of(context).textTheme.displaySmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              if (!isToday)
                FilledButton.tonalIcon(
                  onPressed: () {
                    HapticFeedback.selectionClick();
                    ref.read(selectedHistoryDateProvider.notifier).goToday();
                  },
                  icon: const Icon(Icons.today_rounded, size: 16),
                  label: const Text('Today'),
                ),
            ],
          ),
          const SizedBox(height: 14),

          // ─── Calendar Navigation Bar (60-day bounded IST) ──────
          FlatCard(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Previous day',
                  onPressed: canPrev
                      ? () {
                          HapticFeedback.selectionClick();
                          ref
                              .read(selectedHistoryDateProvider.notifier)
                              .previousDay();
                          if (window.duration < const Duration(hours: 24)) {
                            ref
                                .read(selectedGraphWindowProvider.notifier)
                                .setWindow(GraphTimeWindow.hr24);
                          }
                        }
                      : null,
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => _open60DayCalendarPicker(
                      context,
                      selectedDay,
                      calendarMap,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.calendar_month_rounded,
                                size: 16,
                                color: AppColors.primary,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                isToday
                                    ? 'Today · ${DateFormat('dd MMM yyyy').format(selectedDay)}'
                                    : DateFormat(
                                        'EEE, dd MMM yyyy',
                                      ).format(selectedDay),
                                style: GoogleFonts.inter(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ],
                          ),
                          Text(
                            isToday
                                ? 'Live today · Tap for calendar'
                                : 'Past day · Tap for calendar',
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              color: isToday
                                  ? AppColors.success
                                  : AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Next day',
                  onPressed: canNext
                      ? () {
                          HapticFeedback.selectionClick();
                          ref
                              .read(selectedHistoryDateProvider.notifier)
                              .nextDay();
                        }
                      : null,
                  icon: const Icon(Icons.chevron_right_rounded),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // ─── Daily Historical Dashboard ────────────────────────
          dayDetailAsync.when(
            data: (day) {
              if (day.dataStatus == CalendarDataStatus.unavailable) {
                return FlatCard(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    children: [
                      Icon(
                        Icons.event_busy_rounded,
                        size: 32,
                        color: AppColors.textMuted,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'No telemetry recorded for ${DateFormat('dd MMM yyyy').format(selectedDay)}',
                        style: GoogleFonts.inter(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Select another marked date on the 60-day calendar.',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                );
              }

              final Color statusColor;
              switch (day.dataStatus) {
                case CalendarDataStatus.complete:
                  statusColor = AppColors.success;
                case CalendarDataStatus.partial:
                case CalendarDataStatus.summaryOnly:
                  statusColor = AppColors.warning;
                case CalendarDataStatus.sparse:
                case CalendarDataStatus.unavailable:
                  statusColor = AppColors.textMuted;
              }

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'DAILY ENERGY & HEALTH SUMMARY',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.2,
                          color: AppColors.textMuted,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: statusColor.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          day.hasLegacyFallbackOnly
                              ? 'Daily summary only'
                              : '${day.dataStatus.label} (${day.coveragePercent.toStringAsFixed(0)}%)',
                          style: GoogleFonts.inter(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: statusColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (day.hasLegacyFallbackOnly) ...[
                    const SizedBox(height: 8),
                    FlatCard(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        'Note: 5-second raw telemetry for pre-upgrade dates (${DateFormat('dd MMM').format(selectedDay)}) was archived into daily summary statistics before the retention fix. Detailed totals below show all preserved daily averages and peaks without fabricating missing intervals.',
                        style: GoogleFonts.inter(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: _BentoStat(
                          icon: Icons.wb_sunny_rounded,
                          color: AppColors.solar,
                          label: 'Solar Yield',
                          value: day.hasLegacyFallbackOnly
                              ? 'Partial'
                              : day.solarKwh.toStringAsFixed(3),
                          unit: day.hasLegacyFallbackOnly ? '' : 'kWh',
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _BentoStat(
                          icon: Icons.electrical_services_rounded,
                          color: AppColors.grid,
                          label: 'Measured AC',
                          value: day.hasLegacyFallbackOnly
                              ? 'Partial'
                              : day.acTotalKwh.toStringAsFixed(3),
                          unit: day.hasLegacyFallbackOnly ? '' : 'kWh',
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
                          label: 'Est. Grid Import',
                          value: day.hasLegacyFallbackOnly
                              ? '--'
                              : day.ksebGridKwh.toStringAsFixed(3),
                          unit: day.hasLegacyFallbackOnly ? '' : 'kWh',
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _BentoStat(
                          icon: Icons.speed_rounded,
                          color: AppColors.primary,
                          label: 'Peak Solar / AC',
                          value:
                              '${day.peakSolarW.round()}W / ${day.peakAcW.round()}W',
                          unit: '',
                        ),
                      ),
                    ],
                  ),
                ],
              );
            },
            loading: () => const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            ),
            error: (_, __) => FlatCard(
              padding: const EdgeInsets.all(16),
              child: Text(
                'Unable to load daily analytics.',
                style: GoogleFonts.inter(color: AppColors.error),
              ),
            ),
          ),
          const SizedBox(height: 18),

          // ─── Interactive Bucketed Trends (Classic Simple UI) ──
          Text(
            'Interactive Bucketed Trends',
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '${window.bucketSeconds}s buckets · Slide finger to inspect values',
            style: GoogleFonts.inter(fontSize: 12, color: AppColors.textMuted),
          ),
          const SizedBox(height: 12),

          // ─── Intuitive Time Window Pills ────────────────────────
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: GraphTimeWindow.values.map((w) {
                final isSelected = window == w;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      ref
                          .read(selectedGraphWindowProvider.notifier)
                          .setWindow(w);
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
                        w.label,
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

          // ─── Category Filter Pills (All, Solar & Grid, Battery, Mains AC, Device Health) ─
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
          const SizedBox(height: 14),

          bucketsAsync.when(
            data: (buckets) {
              if (buckets.length < 2) {
                return FlatCard(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    'No samples in ${window.label} window yet. Try selecting a longer time window.',
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      color: AppColors.textMuted,
                    ),
                  ),
                );
              }

              final gapLimit = window.maxContinuousGap;

              List<TelemetryChartPoint> mapPoints(
                GraphMetric metric, {
                String Function(TelemetryBucketV2, double?)? detailBuilder,
              }) {
                return [
                  for (final b in buckets)
                    () {
                      final st = b.statsFor(metric);
                      if (st.avg == null) {
                        return TelemetryChartPoint(
                          value: double.nan,
                          isMissingGap: true,
                          timestamp: b.timestampUtc,
                        );
                      }
                      return TelemetryChartPoint(
                        value: st.avg!,
                        timestamp: b.timestampUtc,
                        detail: detailBuilder != null
                            ? detailBuilder(b, st.max)
                            : (st.max != null
                                  ? 'Max ${st.max!.toStringAsFixed(1)} ${metric.unit}'
                                  : null),
                      );
                    }(),
                ];
              }

              final solarPts = mapPoints(
                GraphMetric.solarPower,
                detailBuilder: (b, mx) =>
                    'Max ${(mx ?? b.solarAvgW ?? 0).toStringAsFixed(0)}W · ${b.solarKwh.toStringAsFixed(3)} kWh',
              );
              final ksebPts = [
                for (final b in buckets)
                  if (b.ksebAvgW == null)
                    TelemetryChartPoint(
                      value: double.nan,
                      isMissingGap: true,
                      timestamp: b.timestampUtc,
                    )
                  else
                    TelemetryChartPoint(
                      value: b.ksebAvgW!,
                      timestamp: b.timestampUtc,
                      detail: (b.gridAvgV ?? 0) >= ksebThreshold
                          ? 'KSEB ${b.gridAvgV!.toStringAsFixed(0)}V · ${b.ksebKwh.toStringAsFixed(3)} kWh'
                          : 'Off / Inverter',
                    ),
              ];
              final solarVPts = mapPoints(GraphMetric.solarVoltage);
              final solarIPts = mapPoints(GraphMetric.solarCurrent);
              final batteryPts = mapPoints(GraphMetric.batteryVoltage);
              final acPts = mapPoints(
                GraphMetric.acPower,
                detailBuilder: (b, mx) =>
                    'Max ${(mx ?? b.acAvgW ?? 0).toStringAsFixed(0)}W · ${b.acKwh.toStringAsFixed(3)} kWh',
              );
              final acVPts = mapPoints(GraphMetric.acVoltage);
              final acIPts = mapPoints(GraphMetric.acCurrent);
              final acHzPts = mapPoints(GraphMetric.frequency);
              final acPfPts = mapPoints(GraphMetric.powerFactor);
              final tempPts = mapPoints(GraphMetric.chipTemp);
              final rssiPts = mapPoints(GraphMetric.wifiRssi);
              final heapPts = mapPoints(GraphMetric.heapMemory);

              final showAll = _chartFilter == _ChartFilter.all;
              final showSolarGrid =
                  showAll || _chartFilter == _ChartFilter.solarGrid;
              final showBattery =
                  showAll || _chartFilter == _ChartFilter.battery;
              final showMains = showAll || _chartFilter == _ChartFilter.mainsAc;
              final showHealth = _chartFilter == _ChartFilter.health;

              return Column(
                children: [
                  if (showSolarGrid) ...[
                    _buildClassicChartCard(
                      title: 'Solar vs KSEB Grid Power',
                      subtitle:
                          'KSEB only counted at ≥${ksebThreshold.round()} V (excludes Inverter)',
                      unit: 'W',
                      icon: Icons.compare_arrows_rounded,
                      color: AppColors.solar,
                      points: solarPts,
                      secondaryPoints: ksebPts,
                      secondaryColor: AppColors.grid,
                      primaryLabel: 'Solar W',
                      secondaryLabel: 'KSEB W',
                      minFloor: 0,
                      minSpan: 50,
                      maxGap: gapLimit,
                    ),
                    const SizedBox(height: 14),
                    _buildClassicChartCard(
                      title: 'Solar Power',
                      subtitle: 'PV panel power production',
                      unit: 'W',
                      icon: Icons.wb_sunny_rounded,
                      color: AppColors.solar,
                      points: solarPts,
                      minFloor: 0,
                      minSpan: 30,
                      maxGap: gapLimit,
                    ),
                    const SizedBox(height: 14),
                    if (_chartFilter == _ChartFilter.solarGrid) ...[
                      _buildClassicChartCard(
                        title: 'Solar Panel Voltage',
                        subtitle: 'Open circuit / MPPT operating voltage',
                        unit: 'V',
                        icon: Icons.electric_bolt_rounded,
                        color: AppColors.solar,
                        points: solarVPts,
                        minFloor: 0,
                        maxGap: gapLimit,
                      ),
                      const SizedBox(height: 14),
                      _buildClassicChartCard(
                        title: 'Solar Current',
                        subtitle: 'ACS712 PV array current',
                        unit: 'A',
                        fractionDigits: 2,
                        icon: Icons.trending_up_rounded,
                        color: AppColors.solar,
                        points: solarIPts,
                        minFloor: 0,
                        maxGap: gapLimit,
                      ),
                      const SizedBox(height: 14),
                    ],
                  ],
                  if (showBattery) ...[
                    _buildClassicChartCard(
                      title: 'Battery Voltage',
                      subtitle: '12V bank terminal voltage trend',
                      unit: 'V',
                      fractionDigits: 2,
                      icon: Icons.battery_charging_full_rounded,
                      color: AppColors.batteryCharge,
                      points: batteryPts,
                      minSpan: 1.4,
                      referenceValue: battConfig.lowVoltage,
                      referenceLabel:
                          'Low ${battConfig.lowVoltage.toStringAsFixed(1)}V',
                      maxGap: gapLimit,
                    ),
                    const SizedBox(height: 14),
                  ],
                  if (showMains) ...[
                    _buildClassicChartCard(
                      title: 'Total AC Output Power',
                      subtitle: 'Combined Inverter + KSEB active load',
                      unit: 'W',
                      icon: Icons.bolt_rounded,
                      color: AppColors.teal,
                      points: acPts,
                      minFloor: 0,
                      minSpan: 40,
                      maxGap: gapLimit,
                    ),
                    const SizedBox(height: 14),
                    _buildClassicChartCard(
                      title: 'AC Output Voltage',
                      subtitle:
                          '<${ksebThreshold.round()}V Inverter · ≥${ksebThreshold.round()}V KSEB',
                      unit: 'V',
                      icon: Icons.power_rounded,
                      color: AppColors.platinum,
                      points: acVPts,
                      minFloor: 0,
                      minSpan: 30,
                      referenceValue: ksebThreshold,
                      referenceLabel: 'KSEB ${ksebThreshold.round()}V',
                      maxGap: gapLimit,
                    ),
                    const SizedBox(height: 14),
                    if (_chartFilter == _ChartFilter.mainsAc) ...[
                      _buildClassicChartCard(
                        title: 'KSEB Grid Import Power',
                        subtitle: 'Mains power at ≥${ksebThreshold.round()} V',
                        unit: 'W',
                        icon: Icons.electrical_services_rounded,
                        color: AppColors.grid,
                        points: ksebPts,
                        minFloor: 0,
                        minSpan: 40,
                        maxGap: gapLimit,
                      ),
                      const SizedBox(height: 14),
                      _buildClassicChartCard(
                        title: 'AC Load Current',
                        subtitle: 'PZEM-004T AC RMS current',
                        unit: 'A',
                        fractionDigits: 2,
                        icon: Icons.speed_rounded,
                        color: AppColors.grid,
                        points: acIPts,
                        minFloor: 0,
                        maxGap: gapLimit,
                      ),
                      const SizedBox(height: 14),
                      _buildClassicChartCard(
                        title: 'AC Frequency',
                        subtitle: 'Inverter / Mains AC frequency',
                        unit: 'Hz',
                        fractionDigits: 2,
                        icon: Icons.waves_rounded,
                        color: AppColors.teal,
                        points: acHzPts,
                        minFloor: 0,
                        minSpan: 5,
                        referenceValue: 50.0,
                        referenceLabel: '50 Hz',
                        maxGap: gapLimit,
                      ),
                      const SizedBox(height: 14),
                      _buildClassicChartCard(
                        title: 'Power Factor',
                        subtitle: 'AC load power factor',
                        unit: 'PF',
                        fractionDigits: 2,
                        icon: Icons.tune_rounded,
                        color: AppColors.primary,
                        points: acPfPts,
                        minFloor: 0,
                        maxGap: gapLimit,
                      ),
                      const SizedBox(height: 14),
                    ],
                  ],
                  if (showHealth) ...[
                    _buildClassicChartCard(
                      title: 'ESP32 Chip Temp (Est.)',
                      subtitle: 'Internal MCU temperature estimate',
                      unit: '°C',
                      icon: Icons.thermostat_rounded,
                      color: AppColors.warning,
                      points: tempPts,
                      maxGap: gapLimit,
                    ),
                    const SizedBox(height: 14),
                    _buildClassicChartCard(
                      title: 'Wi-Fi Signal Strength',
                      subtitle: 'ESP32 station RSSI (closer to 0 is stronger)',
                      unit: 'dBm',
                      fractionDigits: 0,
                      icon: Icons.wifi_rounded,
                      color: AppColors.teal,
                      points: rssiPts,
                      maxGap: gapLimit,
                    ),
                    const SizedBox(height: 14),
                    _buildClassicChartCard(
                      title: 'ESP32 Free Heap Memory',
                      subtitle: 'Available MCU RAM during sampling',
                      unit: 'KB',
                      icon: Icons.memory_rounded,
                      color: AppColors.primary,
                      points: heapPts,
                      minFloor: 0,
                      maxGap: gapLimit,
                    ),
                    const SizedBox(height: 14),
                  ],
                ],
              );
            },
            loading: () => const Padding(
              padding: EdgeInsets.symmetric(vertical: 30),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            ),
            error: (_, __) => FlatCard(
              padding: const EdgeInsets.all(16),
              child: Text(
                'Unable to load chart data.',
                style: GoogleFonts.inter(color: AppColors.error),
              ),
            ),
          ),

          // ─── Collapsible Daily Breakdown & Sensor Details ──────
          if (dayDetailAsync.value != null &&
              dayDetailAsync.value!.dataStatus !=
                  CalendarDataStatus.unavailable) ...[
            const SizedBox(height: 16),
            FlatCard(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Column(
                children: [
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => setState(
                      () => _showDetailedBreakdown = !_showDetailedBreakdown,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Daily Breakdown & Sensor Stats',
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          Icon(
                            _showDetailedBreakdown
                                ? Icons.expand_less_rounded
                                : Icons.expand_more_rounded,
                            color: AppColors.textMuted,
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_showDetailedBreakdown) ...[
                    const SizedBox(height: 8),
                    Builder(
                      builder: (context) {
                        final day = dayDetailAsync.value!;
                        return Column(
                          children: [
                            if (!day.hasLegacyFallbackOnly) ...[
                              _detailRow(
                                'ToD AC (NL / OP / PK)',
                                '${day.acNlKwh.toStringAsFixed(2)} / ${day.acOpKwh.toStringAsFixed(2)} / ${day.acPkKwh.toStringAsFixed(2)} kWh',
                                AppColors.primary,
                              ),
                              _div(),
                            ],
                            _detailRow(
                              'Avg Power (Solar / AC)',
                              '${day.avgSolarW.toStringAsFixed(1)} W / ${day.avgAcW.toStringAsFixed(1)} W',
                              AppColors.textPrimary,
                            ),
                            _div(),
                            _detailRow(
                              'Battery Voltage (Min / Avg / Max)',
                              '${day.batteryMinV?.toStringAsFixed(2) ?? '--'} / ${day.avgBatteryV?.toStringAsFixed(2) ?? '--'} / ${day.batteryMaxV?.toStringAsFixed(2) ?? '--'} V',
                              AppColors.textPrimary,
                            ),
                            _div(),
                            _detailRow(
                              'AC Voltage & Frequency',
                              '${day.avgAcV?.toStringAsFixed(1) ?? '--'} V (${day.acMinV?.toStringAsFixed(0) ?? '--'}–${day.acMaxV?.toStringAsFixed(0) ?? '--'}) · ${day.acAvgHz?.toStringAsFixed(2) ?? '--'} Hz',
                              AppColors.textSecondary,
                            ),
                            _div(),
                            _detailRow(
                              'Power Factor & Wi-Fi',
                              'PF ${day.acAvgPf?.toStringAsFixed(2) ?? '--'} · ${day.wifiRssiAvg?.round() ?? '--'} dBm',
                              AppColors.textSecondary,
                            ),
                            _div(),
                            _detailRow(
                              'ESP32 Chip Temp (Min / Avg / Peak)',
                              '${day.chipTempMinC?.toStringAsFixed(1) ?? '--'} / ${day.chipTempAvgC?.toStringAsFixed(1) ?? '--'} / ${day.chipTempPeakC?.toStringAsFixed(1) ?? '--'} °C',
                              AppColors.solar,
                            ),
                            _div(),
                            _detailRow(
                              'Coverage & Interruptions',
                              '${_formatDuration(Duration(seconds: day.coveredSeconds.round()))} · ${day.gapCount} gaps · ${day.rebootCount} reboots',
                              AppColors.textSecondary,
                            ),
                            if (!day.hasLegacyFallbackOnly) ...[
                              _div(),
                              _detailRow(
                                'Sensors OK (PV / Curr / Batt / AC)',
                                '${day.solarVoltageValidPct.round()}% / ${day.solarValidPct.round()}% / ${day.batteryValidPct.round()}% / ${day.pzemValidPct.round()}%',
                                AppColors.textMuted,
                              ),
                            ],
                          ],
                        );
                      },
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildClassicChartCard({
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
    Duration? maxGap,
  }) {
    final validVals = [
      for (final p in points)
        if (!p.isMissingGap && p.value.isFinite) p.value,
    ];
    if (validVals.length < 2) {
      return const SizedBox.shrink();
    }

    final min = validVals.reduce((a, b) => a < b ? a : b);
    final max = validVals.reduce((a, b) => a > b ? a : b);
    final avg = validVals.reduce((a, b) => a + b) / validVals.length;
    final latest = validVals.last;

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
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.secondarySurface,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.border),
                ),
                child: Text(
                  '${latest.toStringAsFixed(fractionDigits)} $unit',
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
            maxContinuousGap: maxGap,
            showMinMaxBand: false,
            enableZoom: false,
          ),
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

  Widget _detailRow(String label, String value, Color valueColor) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 11.5,
                color: AppColors.textSecondary,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            value,
            style: GoogleFonts.jetBrainsMono(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: valueColor,
            ),
          ),
        ],
      ),
    );
  }

  Widget _div() => Divider(color: AppColors.borderLight, height: 14);
}

class _SixtyDayCalendarSheet extends StatelessWidget {
  final DateTime selectedDay;
  final DateTime todayIst;
  final DateTime oldestIst;
  final Map<DateTime, CalendarDaySummary> markers;
  final ValueChanged<DateTime> onPickDay;

  const _SixtyDayCalendarSheet({
    required this.selectedDay,
    required this.todayIst,
    required this.oldestIst,
    required this.markers,
    required this.onPickDay,
  });

  @override
  Widget build(BuildContext context) {
    // List latest 60 IST days grouped neatly newest -> oldest or grid
    final days = [
      for (var i = 0; i < 60; i++) todayIst.subtract(Duration(days: i)),
    ];

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.72,
      minChildSize: 0.45,
      maxChildSize: 0.90,
      builder: (ctx, scrollCtrl) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Select Historical Date (60 Days IST)',
                  style: GoogleFonts.inter(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
                TextButton(
                  onPressed: () => onPickDay(todayIst),
                  child: const Text('Jump to Today'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 10,
              runSpacing: 4,
              children: [
                _LegendDot(color: AppColors.success, label: 'Complete'),
                _LegendDot(
                  color: AppColors.warning,
                  label: 'Partial / Summary',
                ),
                _LegendDot(color: AppColors.textMuted, label: 'Unavailable'),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: GridView.builder(
                controller: scrollCtrl,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 4,
                  childAspectRatio: 1.35,
                  crossAxisSpacing: 8,
                  mainAxisSpacing: 8,
                ),
                itemCount: days.length,
                itemBuilder: (_, idx) {
                  final d = days[idx];
                  final info = markers[d];
                  final isSel = d == selectedDay;
                  final status = info?.status ?? CalendarDataStatus.unavailable;
                  final Color dotColor;
                  switch (status) {
                    case CalendarDataStatus.complete:
                      dotColor = AppColors.success;
                    case CalendarDataStatus.partial:
                    case CalendarDataStatus.summaryOnly:
                    case CalendarDataStatus.sparse:
                      dotColor = AppColors.warning;
                    case CalendarDataStatus.unavailable:
                      dotColor = AppColors.border;
                  }

                  return InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => onPickDay(d),
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: isSel
                            ? AppColors.primary.withValues(alpha: 0.16)
                            : AppColors.secondarySurface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isSel ? AppColors.primary : AppColors.border,
                          width: isSel ? 1.6 : 1,
                        ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  color: dotColor,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                d == todayIst
                                    ? 'Today'
                                    : DateFormat('dd MMM').format(d),
                                style: GoogleFonts.inter(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: isSel
                                      ? AppColors.primary
                                      : AppColors.textPrimary,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            info?.solarKwh != null
                                ? '${info!.solarKwh!.toStringAsFixed(2)} kWh'
                                : (info?.hasDailySummary == true
                                      ? 'Summary'
                                      : 'No data'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.jetBrainsMono(
                              fontSize: 9.5,
                              color: AppColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  final Color color;
  final String label;
  const _LegendDot({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 10.5,
            color: AppColors.textSecondary,
          ),
        ),
      ],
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
      padding: const EdgeInsets.all(14),
      borderRadius: 16,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: color, size: 15),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textMuted,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.jetBrainsMono(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              if (unit.isNotEmpty) ...[
                const SizedBox(width: 4),
                Text(
                  unit,
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
