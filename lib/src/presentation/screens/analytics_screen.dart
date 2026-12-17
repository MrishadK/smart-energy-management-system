import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../data/providers/historical_analytics_provider.dart';
import '../../data/services/supabase_service.dart';
import '../themes/app_theme.dart';
import '../widgets/glass_card.dart';
import '../widgets/power_history_chart.dart';

class AnalyticsScreen extends ConsumerStatefulWidget {
  const AnalyticsScreen({super.key});

  @override
  ConsumerState<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends ConsumerState<AnalyticsScreen> {
  GraphMetric _selectedMetric = GraphMetric.solarPower;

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
          Navigator.of(ctx).pop();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final selectedDay = ref.watch(selectedHistoryDateProvider);
    final spanDays = ref.watch(selectedHistorySpanDaysProvider);
    final calendarMap =
        ref.watch(historicalCalendarDaysProvider).value ?? const {};
    final dayDetailAsync = ref.watch(selectedDayAnalyticsProvider);
    final bucketsAsync = ref.watch(historicalBucketsV2Provider);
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
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Energy & Graphs',
                      style: Theme.of(context).textTheme.displaySmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    Text(
                      '60-day IST history · Server-side ToD integration & gap-aware trends',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: AppColors.textMuted,
                        fontSize: 12,
                      ),
                    ),
                  ],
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
                                ? 'Live updates active · Tap for 60-day calendar'
                                : 'Historical view (isolated from live updates)',
                            style: GoogleFonts.inter(
                              fontSize: 10.5,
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
                  const SizedBox(height: 12),
                  FlatCard(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      children: [
                        if (!day.hasLegacyFallbackOnly) ...[
                          _detailRow(
                            'ToD AC Breakdown (NL / OP / PK)',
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
                          'Power Factor & Wi-Fi RSSI',
                          'PF ${day.acAvgPf?.toStringAsFixed(2) ?? '--'} · RSSI ${day.wifiRssiAvg?.round() ?? '--'} dBm (min ${day.wifiRssiMin ?? '--'})',
                          AppColors.textSecondary,
                        ),
                        _div(),
                        _detailRow(
                          'Chip Temp (Min / Avg / Peak Est.)',
                          '${day.chipTempMinC?.toStringAsFixed(1) ?? '--'} / ${day.chipTempAvgC?.toStringAsFixed(1) ?? '--'} / ${day.chipTempPeakC?.toStringAsFixed(1) ?? '--'} °C',
                          AppColors.solar,
                        ),
                        _div(),
                        _detailRow(
                          'Coverage & Gaps / Reboots',
                          '${_formatDuration(Duration(seconds: day.coveredSeconds.round()))} · ${day.gapCount} gaps · ${day.rebootCount} reboots',
                          AppColors.textSecondary,
                        ),
                        if (!day.hasLegacyFallbackOnly) ...[
                          _div(),
                          _detailRow(
                            'Sensor Availability (SolarV / Curr / Batt / PZEM)',
                            '${day.solarVoltageValidPct.round()}% / ${day.solarValidPct.round()}% / ${day.batteryValidPct.round()}% / ${day.pzemValidPct.round()}%',
                            AppColors.textMuted,
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              );
            },
            loading: () => const Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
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

          // ─── 12-Metric Chart Explorer & Range Selector ─────────
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Detailed Signal Graphs',
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
              SegmentedButton<int>(
                style: SegmentedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  textStyle: GoogleFonts.inter(fontSize: 10.5),
                ),
                segments: const [
                  ButtonSegment(value: 1, label: Text('Day')),
                  ButtonSegment(value: 7, label: Text('7d')),
                  ButtonSegment(value: 30, label: Text('30d')),
                ],
                selected: {spanDays},
                onSelectionChanged: (s) {
                  HapticFeedback.selectionClick();
                  ref
                      .read(selectedHistorySpanDaysProvider.notifier)
                      .setSpan(s.first);
                },
              ),
            ],
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final metric in GraphMetric.values)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(metric.label),
                      selected: _selectedMetric == metric,
                      onSelected: (_) {
                        HapticFeedback.selectionClick();
                        setState(() => _selectedMetric = metric);
                      },
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          bucketsAsync.when(
            data: (buckets) {
              final metric = _selectedMetric;
              final pts = <TelemetryChartPoint>[];
              for (final b in buckets) {
                final st = b.statsFor(metric);
                if (st.avg == null) {
                  // Explicit gap point so missing sensors never connect as fake zero lines!
                  pts.add(
                    TelemetryChartPoint(
                      value: double.nan,
                      isMissingGap: true,
                      timestamp: b.timestampUtc,
                    ),
                  );
                } else {
                  pts.add(
                    TelemetryChartPoint(
                      value: st.avg!,
                      minValue: st.min,
                      maxValue: st.max,
                      timestamp: b.timestampUtc,
                      detail: st.min != null && st.max != null
                          ? 'Min ${st.min!.toStringAsFixed(1)} · Max ${st.max!.toStringAsFixed(1)} ${metric.unit}'
                          : (st.max != null
                                ? 'Peak ${st.max!.toStringAsFixed(1)} ${metric.unit}'
                                : '${b.sampleCount} samples'),
                    ),
                  );
                }
              }

              final validCount = pts.where((p) => !p.isMissingGap).length;
              if (validCount < 2) {
                return FlatCard(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    'Not enough continuous ${metric.label} readings in this ${spanDays == 1 ? 'day' : '${spanDays}d'} window to plot buckets.',
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      color: AppColors.textMuted,
                    ),
                  ),
                );
              }

              final maxBucketGap = spanDays == 1
                  ? const Duration(minutes: 15)
                  : (spanDays <= 7
                        ? const Duration(hours: 2)
                        : const Duration(hours: 8));

              return FlatCard(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      metric.label,
                      style: GoogleFonts.inter(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    Text(
                      '${metric.subtitle} · Shaded band shows bucket min–max spikes; outages appear as gaps.',
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        color: AppColors.textMuted,
                      ),
                    ),
                    const SizedBox(height: 12),
                    PowerHistoryChart(
                      height: 215,
                      points: pts,
                      unit: metric.unit,
                      fractionDigits:
                          metric == GraphMetric.powerFactor ||
                              metric == GraphMetric.batteryVoltage ||
                              metric == GraphMetric.solarCurrent ||
                              metric == GraphMetric.acCurrent ||
                              metric == GraphMetric.frequency
                          ? 2
                          : 1,
                      lineColor: _colorForMetric(metric),
                      referenceValue: metric == GraphMetric.acVoltage
                          ? ksebThreshold
                          : null,
                      referenceLabel: metric == GraphMetric.acVoltage
                          ? 'KSEB cutoff (${ksebThreshold.round()}V)'
                          : null,
                      maxContinuousGap: maxBucketGap,
                      showMinMaxBand: true,
                      enableZoom: true,
                    ),
                  ],
                ),
              );
            },
            loading: () => const Padding(
              padding: EdgeInsets.symmetric(vertical: 30),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            ),
            error: (_, __) => FlatCard(
              padding: const EdgeInsets.all(16),
              child: Text(
                'Unable to load chart buckets for selected window.',
                style: GoogleFonts.inter(color: AppColors.error),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Color _colorForMetric(GraphMetric m) {
    switch (m) {
      case GraphMetric.solarPower:
      case GraphMetric.solarVoltage:
      case GraphMetric.solarCurrent:
        return AppColors.solar;
      case GraphMetric.batteryVoltage:
        return AppColors.batteryCharge;
      case GraphMetric.acVoltage:
      case GraphMetric.acCurrent:
      case GraphMetric.acPower:
      case GraphMetric.powerFactor:
      case GraphMetric.frequency:
        return AppColors.grid;
      case GraphMetric.chipTemp:
        return AppColors.warning;
      case GraphMetric.wifiRssi:
      case GraphMetric.heapMemory:
        return AppColors.teal;
    }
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
