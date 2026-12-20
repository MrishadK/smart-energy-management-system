import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/models/solar_telemetry.dart';
import '../../domain/services/kseb_tariff_engine.dart';
import '../services/sun_tracking_service.dart';
import '../services/supabase_service.dart';
import 'battery_config_provider.dart';

enum CalendarDataStatus {
  complete('Complete'),
  partial('Partial'),
  sparse('Sparse'),
  summaryOnly('Daily summary only'),
  unavailable('No data');

  final String label;
  const CalendarDataStatus(this.label);

  static CalendarDataStatus parse(String? raw) {
    switch (raw) {
      case 'complete':
        return CalendarDataStatus.complete;
      case 'partial':
        return CalendarDataStatus.partial;
      case 'sparse':
        return CalendarDataStatus.sparse;
      case 'summary_only':
        return CalendarDataStatus.summaryOnly;
      default:
        return CalendarDataStatus.unavailable;
    }
  }
}

class CalendarDaySummary {
  final DateTime dayDate; // Local calendar date (year, month, day)
  final bool hasRawData;
  final bool hasDailySummary;
  final int sampleCount;
  final double coveredSeconds;
  final double coveragePct;
  final double? solarKwh;
  final double? acTotalKwh;
  final double? ksebGridKwh;
  final double? peakSolarW;
  final double? peakAcW;
  final double? avgSolarW;
  final double? avgAcW;
  final double? batteryMinV;
  final double? batteryMaxV;
  final double? wifiRssiAvg;
  final double? chipTempPeakC;
  final int? minFreeHeap;
  final CalendarDataStatus status;

  const CalendarDaySummary({
    required this.dayDate,
    required this.hasRawData,
    required this.hasDailySummary,
    required this.sampleCount,
    required this.coveredSeconds,
    required this.coveragePct,
    this.solarKwh,
    this.acTotalKwh,
    this.ksebGridKwh,
    this.peakSolarW,
    this.peakAcW,
    this.avgSolarW,
    this.avgAcW,
    this.batteryMinV,
    this.batteryMaxV,
    this.wifiRssiAvg,
    this.chipTempPeakC,
    this.minFreeHeap,
    required this.status,
  });

  factory CalendarDaySummary.fromRow(Map<String, dynamic> m) {
    final parsed = DateTime.parse(m['day_date'].toString());
    return CalendarDaySummary(
      dayDate: DateTime(parsed.year, parsed.month, parsed.day),
      hasRawData: m['has_raw_data'] == true,
      hasDailySummary: m['has_daily_summary'] == true,
      sampleCount: (m['sample_count'] as num?)?.toInt() ?? 0,
      coveredSeconds: (m['covered_seconds'] as num?)?.toDouble() ?? 0.0,
      coveragePct: (m['coverage_pct'] as num?)?.toDouble() ?? 0.0,
      solarKwh: (m['solar_kwh'] as num?)?.toDouble(),
      acTotalKwh: (m['ac_total_kwh'] as num?)?.toDouble(),
      ksebGridKwh: (m['kseb_grid_kwh'] as num?)?.toDouble(),
      peakSolarW: (m['peak_solar_w'] as num?)?.toDouble(),
      peakAcW: (m['peak_ac_w'] as num?)?.toDouble(),
      avgSolarW: (m['avg_solar_w'] as num?)?.toDouble(),
      avgAcW: (m['avg_ac_w'] as num?)?.toDouble(),
      batteryMinV: (m['battery_min_v'] as num?)?.toDouble(),
      batteryMaxV: (m['battery_max_v'] as num?)?.toDouble(),
      wifiRssiAvg: (m['wifi_rssi_avg'] as num?)?.toDouble(),
      chipTempPeakC: (m['chip_temp_peak_c'] as num?)?.toDouble(),
      minFreeHeap: (m['min_free_heap'] as num?)?.toInt(),
      status: CalendarDataStatus.parse(m['data_status']?.toString()),
    );
  }
}

/// 12 supported chart metrics in Energy & Graphs.
enum GraphMetric {
  solarPower('Solar Power', 'W', 'PV generation'),
  solarVoltage('Solar Voltage', 'V', 'Array open/MPPT voltage'),
  solarCurrent('Solar Current', 'A', 'ACS712 PV current'),
  batteryVoltage('Battery Voltage', 'V', '12V bank terminal'),
  acVoltage('AC Voltage', 'V', 'PZEM RMS voltage'),
  acCurrent('AC Current', 'A', 'PZEM load current'),
  acPower('AC Power', 'W', 'Active AC load'),
  powerFactor('Power Factor', 'PF', 'AC load power factor'),
  frequency('Frequency', 'Hz', 'AC frequency'),
  chipTemp('Chip Temp (Est.)', '°C', 'ESP32 internal estimate'),
  wifiRssi('Wi-Fi RSSI', 'dBm', 'Signal strength'),
  heapMemory('Free Heap', 'KB', 'ESP32 heap memory');

  final String label;
  final String unit;
  final String subtitle;
  const GraphMetric(this.label, this.unit, this.subtitle);
}

class TelemetryBucketV2 {
  final DateTime timestampUtc;
  final int sampleCount;
  final double? solarAvgW;
  final double? solarMinW;
  final double? solarMaxW;
  final double solarKwh;
  final double? solarAvgV;
  final double? solarMinV;
  final double? solarMaxV;
  final double? solarAvgI;
  final double? solarMinI;
  final double? solarMaxI;
  final double? batteryAvgV;
  final double? batteryMinV;
  final double? batteryMaxV;
  final double? gridAvgV;
  final double? gridMinV;
  final double? gridMaxV;
  final double? gridAvgI;
  final double? gridMaxI;
  final double? acAvgW;
  final double? acMinW;
  final double? acMaxW;
  final double acKwh;
  final double? ksebAvgW;
  final double ksebKwh;
  final double inverterKwh;
  final double? gridAvgPf;
  final double? gridMinPf;
  final double? gridAvgHz;
  final double? gridMinHz;
  final double? gridMaxHz;
  final double? chipTempAvgC;
  final double? chipTempMinC;
  final double? chipTempMaxC;
  final double? wifiRssiAvg;
  final int? wifiRssiMin;
  final int? wifiRssiMax;
  final double? freeHeapAvgBytes;
  final int? freeHeapMinBytes;

  const TelemetryBucketV2({
    required this.timestampUtc,
    required this.sampleCount,
    this.solarAvgW,
    this.solarMinW,
    this.solarMaxW,
    this.solarKwh = 0,
    this.solarAvgV,
    this.solarMinV,
    this.solarMaxV,
    this.solarAvgI,
    this.solarMinI,
    this.solarMaxI,
    this.batteryAvgV,
    this.batteryMinV,
    this.batteryMaxV,
    this.gridAvgV,
    this.gridMinV,
    this.gridMaxV,
    this.gridAvgI,
    this.gridMaxI,
    this.acAvgW,
    this.acMinW,
    this.acMaxW,
    this.acKwh = 0,
    this.ksebAvgW,
    this.ksebKwh = 0,
    this.inverterKwh = 0,
    this.gridAvgPf,
    this.gridMinPf,
    this.gridAvgHz,
    this.gridMinHz,
    this.gridMaxHz,
    this.chipTempAvgC,
    this.chipTempMinC,
    this.chipTempMaxC,
    this.wifiRssiAvg,
    this.wifiRssiMin,
    this.wifiRssiMax,
    this.freeHeapAvgBytes,
    this.freeHeapMinBytes,
  });

  factory TelemetryBucketV2.fromRpcRow(Map<String, dynamic> m) {
    double? d(String k) => (m[k] as num?)?.toDouble();
    int? i(String k) => (m[k] as num?)?.toInt();
    return TelemetryBucketV2(
      timestampUtc: DateTime.parse(m['bucket_start'].toString()).toUtc(),
      sampleCount: i('sample_count') ?? 0,
      solarAvgW: d('solar_avg_w'),
      solarMinW: d('solar_min_w'),
      solarMaxW: d('solar_max_w'),
      solarKwh: d('solar_kwh') ?? 0,
      solarAvgV: d('solar_avg_v'),
      solarMinV: d('solar_min_v'),
      solarMaxV: d('solar_max_v'),
      solarAvgI: d('solar_avg_i'),
      solarMinI: d('solar_min_i'),
      solarMaxI: d('solar_max_i'),
      batteryAvgV: d('battery_avg_v'),
      batteryMinV: d('battery_min_v'),
      batteryMaxV: d('battery_max_v'),
      gridAvgV: d('grid_avg_v'),
      gridMinV: d('grid_min_v'),
      gridMaxV: d('grid_max_v'),
      gridAvgI: d('grid_avg_i'),
      gridMaxI: d('grid_max_i'),
      acAvgW: d('ac_avg_w'),
      acMinW: d('ac_min_w'),
      acMaxW: d('ac_max_w'),
      acKwh: d('ac_kwh') ?? 0,
      ksebAvgW: d('kseb_avg_w'),
      ksebKwh: d('kseb_kwh') ?? 0,
      inverterKwh: d('inverter_kwh') ?? 0,
      gridAvgPf: d('grid_avg_pf'),
      gridMinPf: d('grid_min_pf'),
      gridAvgHz: d('grid_avg_hz'),
      gridMinHz: d('grid_min_hz'),
      gridMaxHz: d('grid_max_hz'),
      chipTempAvgC: d('chip_temp_avg_c'),
      chipTempMinC: d('chip_temp_min_c'),
      chipTempMaxC: d('chip_temp_max_c'),
      wifiRssiAvg: d('wifi_rssi_avg'),
      wifiRssiMin: i('wifi_rssi_min'),
      wifiRssiMax: i('wifi_rssi_max'),
      freeHeapAvgBytes: d('free_heap_avg'),
      freeHeapMinBytes: i('free_heap_min'),
    );
  }

  ({double? avg, double? min, double? max}) statsFor(GraphMetric metric) {
    switch (metric) {
      case GraphMetric.solarPower:
        return (avg: solarAvgW, min: solarMinW, max: solarMaxW);
      case GraphMetric.solarVoltage:
        return (avg: solarAvgV, min: solarMinV, max: solarMaxV);
      case GraphMetric.solarCurrent:
        return (avg: solarAvgI, min: solarMinI, max: solarMaxI);
      case GraphMetric.batteryVoltage:
        return (avg: batteryAvgV, min: batteryMinV, max: batteryMaxV);
      case GraphMetric.acVoltage:
        return (avg: gridAvgV, min: gridMinV, max: gridMaxV);
      case GraphMetric.acCurrent:
        return (avg: gridAvgI, min: null, max: gridMaxI);
      case GraphMetric.acPower:
        return (avg: acAvgW, min: acMinW, max: acMaxW);
      case GraphMetric.powerFactor:
        return (avg: gridAvgPf, min: gridMinPf, max: null);
      case GraphMetric.frequency:
        return (avg: gridAvgHz, min: gridMinHz, max: gridMaxHz);
      case GraphMetric.chipTemp:
        return (avg: chipTempAvgC, min: chipTempMinC, max: chipTempMaxC);
      case GraphMetric.wifiRssi:
        return (
          avg: wifiRssiAvg,
          min: wifiRssiMin?.toDouble(),
          max: wifiRssiMax?.toDouble(),
        );
      case GraphMetric.heapMemory:
        return (
          avg: freeHeapAvgBytes != null ? freeHeapAvgBytes! / 1024.0 : null,
          min: freeHeapMinBytes != null ? freeHeapMinBytes! / 1024.0 : null,
          max: null,
        );
    }
  }
}

class HistoricalDayDetail {
  final DateTime dayDate;
  final bool isToday;
  final int totalReadings;
  final double solarKwh;
  final double acTotalKwh;
  final double ksebGridKwh;
  final double inverterAcKwh;
  final double acNlKwh;
  final double acOpKwh;
  final double acPkKwh;
  final double? firmwareSolarKwh;
  final double? firmwareAcKwh;
  final double peakSolarW;
  final double avgSolarW;
  final double peakAcW;
  final double avgAcW;
  final double? avgBatteryV;
  final double? batteryMinV;
  final double? batteryMaxV;
  final double? avgAcV;
  final double? acMinV;
  final double? acMaxV;
  final double? acAvgHz;
  final double? acAvgPf;
  final double? wifiRssiAvg;
  final int? wifiRssiMin;
  final double? chipTempAvgC;
  final double? chipTempMinC;
  final double? chipTempPeakC;
  final int? minFreeHeap;
  final double solarVoltageValidPct;
  final double solarValidPct;
  final double batteryValidPct;
  final double pzemValidPct;
  final double coveredSeconds;
  final double missingSeconds;
  final double coveragePercent;
  final int gapCount;
  final double longestGapSeconds;
  final int rebootCount;
  final CalendarDataStatus dataStatus;
  final Map<String, dynamic>? legacyDailySummary;

  const HistoricalDayDetail({
    required this.dayDate,
    required this.isToday,
    required this.totalReadings,
    required this.solarKwh,
    required this.acTotalKwh,
    required this.ksebGridKwh,
    required this.inverterAcKwh,
    this.acNlKwh = 0,
    this.acOpKwh = 0,
    this.acPkKwh = 0,
    this.firmwareSolarKwh,
    this.firmwareAcKwh,
    required this.peakSolarW,
    required this.avgSolarW,
    required this.peakAcW,
    required this.avgAcW,
    this.avgBatteryV,
    this.batteryMinV,
    this.batteryMaxV,
    this.avgAcV,
    this.acMinV,
    this.acMaxV,
    this.acAvgHz,
    this.acAvgPf,
    this.wifiRssiAvg,
    this.wifiRssiMin,
    this.chipTempAvgC,
    this.chipTempMinC,
    this.chipTempPeakC,
    this.minFreeHeap,
    this.solarVoltageValidPct = 0,
    this.solarValidPct = 0,
    this.batteryValidPct = 0,
    this.pzemValidPct = 0,
    required this.coveredSeconds,
    required this.missingSeconds,
    required this.coveragePercent,
    required this.gapCount,
    required this.longestGapSeconds,
    required this.rebootCount,
    required this.dataStatus,
    this.legacyDailySummary,
  });

  bool get hasLegacyFallbackOnly =>
      totalReadings == 0 && legacyDailySummary != null;
}

/// Pure IST date helper returning today's wall-clock date in Asia/Kolkata.
DateTime currentIstCalendarDate([DateTime? utcNow]) {
  final ist = currentNooradiIstTime(utcNow);
  return DateTime(ist.year, ist.month, ist.day);
}

DateTime oldestPermittedHistoryDate([DateTime? utcNow]) =>
    currentIstCalendarDate(utcNow).subtract(const Duration(days: 59));

class SelectedHistoryDateNotifier extends Notifier<DateTime> {
  @override
  DateTime build() => currentIstCalendarDate();

  bool get isToday => state == currentIstCalendarDate();

  bool canSelect(DateTime candidate) {
    final day = DateTime(candidate.year, candidate.month, candidate.day);
    final today = currentIstCalendarDate();
    final oldest = oldestPermittedHistoryDate();
    return !day.isAfter(today) && !day.isBefore(oldest);
  }

  void selectDate(DateTime date) {
    final day = DateTime(date.year, date.month, date.day);
    if (!canSelect(day)) return;
    state = day;
  }

  void previousDay() {
    final prev = state.subtract(const Duration(days: 1));
    if (canSelect(prev)) state = prev;
  }

  void nextDay() {
    final next = state.add(const Duration(days: 1));
    if (canSelect(next)) state = next;
  }

  void goToday() {
    state = currentIstCalendarDate();
  }
}

final selectedHistoryDateProvider =
    NotifierProvider<SelectedHistoryDateNotifier, DateTime>(
      SelectedHistoryDateNotifier.new,
    );

/// Time windows for interactive Graphs tab (`10m` up to full `60d` history).
enum GraphTimeWindow {
  min10(Duration(minutes: 10), '10 Min', 10),
  min30(Duration(minutes: 30), '30 Min', 20),
  hr1(Duration(hours: 1), '1 Hr', 45),
  hr3(Duration(hours: 3), '3 Hr', 90),
  hr6(Duration(hours: 6), '6 Hr', 180),
  hr12(Duration(hours: 12), '12 Hr', 240),
  hr24(Duration(hours: 24), '24 Hr', 300),
  day7(Duration(days: 7), '7 Days', 1800),
  day30(Duration(days: 30), '30 Days', 7200),
  all(Duration(days: 60), 'All', 14400);

  final Duration duration;
  final String label;
  final int bucketSeconds;
  const GraphTimeWindow(this.duration, this.label, this.bucketSeconds);

  Duration get maxContinuousGap {
    if (duration <= const Duration(hours: 1)) return const Duration(minutes: 3);
    if (duration <= const Duration(hours: 12)) {
      return const Duration(minutes: 15);
    }
    if (duration <= const Duration(hours: 24)) {
      return const Duration(minutes: 30);
    }
    if (duration <= const Duration(days: 7)) return const Duration(hours: 3);
    return const Duration(hours: 8);
  }
}

class SelectedGraphWindowNotifier extends Notifier<GraphTimeWindow> {
  @override
  GraphTimeWindow build() => GraphTimeWindow.hr1;
  void setWindow(GraphTimeWindow w) => state = w;
}

final selectedGraphWindowProvider =
    NotifierProvider<SelectedGraphWindowNotifier, GraphTimeWindow>(
      SelectedGraphWindowNotifier.new,
    );

/// Selected span in days ending at [selectedHistoryDateProvider]: 1, 7, 30, or 60 (All).
class SelectedHistorySpanDaysNotifier extends Notifier<int> {
  @override
  int build() => 1;
  void setSpan(int days) {
    if (days == 1 || days == 7 || days == 30 || days == 60) state = days;
  }
}

final selectedHistorySpanDaysProvider =
    NotifierProvider<SelectedHistorySpanDaysNotifier, int>(
      SelectedHistorySpanDaysNotifier.new,
    );

/// In-memory cache for completed historical days so switching dates stays instantaneous.
final Map<String, HistoricalDayDetail> _completedDayCache = {};
final Map<String, List<TelemetryBucketV2>> _completedBucketCache = {};

final historicalCalendarDaysProvider =
    FutureProvider<Map<DateTime, CalendarDaySummary>>((ref) async {
      final deviceId = await ref.watch(activeDeviceIdProvider.future);
      final config =
          ref.watch(batteryConfigProvider).value ?? const BatteryConfig();
      if (deviceId == null) return const {};

      final todayIst = currentIstCalendarDate();
      final fromIst = oldestPermittedHistoryDate();
      String fmtDate(DateTime d) =>
          '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

      try {
        final res = await Supabase.instance.client
            .rpc(
              'get_historical_calendar_days',
              params: {
                'p_device_id': deviceId,
                'p_from_date': fmtDate(fromIst),
                'p_to_date': fmtDate(todayIst),
                'p_tz': 'Asia/Kolkata',
                'p_max_gap_seconds': config.maxIntegrationGapSeconds,
              },
            )
            .timeout(const Duration(seconds: 10));

        if (res is List) {
          final map = <DateTime, CalendarDaySummary>{};
          for (final row in res) {
            final item = CalendarDaySummary.fromRow(
              Map<String, dynamic>.from(row as Map),
            );
            map[item.dayDate] = item;
          }
          return map;
        }
      } catch (_) {}
      return const {};
    });

final selectedDayAnalyticsProvider = FutureProvider<HistoricalDayDetail>((
  ref,
) async {
  final deviceId = await ref.watch(activeDeviceIdProvider.future);
  final selectedDay = ref.watch(selectedHistoryDateProvider);
  final ksebThreshold = ref.watch(gridVoltageThresholdProvider);
  final config =
      ref.watch(batteryConfigProvider).value ?? const BatteryConfig();

  final todayIst = currentIstCalendarDate();
  final isToday = selectedDay == todayIst;
  final cacheKey =
      '${deviceId ?? "none"}_${selectedDay.toIso8601String()}_${ksebThreshold.round()}_${config.maxIntegrationGapSeconds}';

  if (!isToday && _completedDayCache.containsKey(cacheKey)) {
    return _completedDayCache[cacheKey]!;
  }

  var disposed = false;
  Timer? timer;
  if (isToday) {
    // Only auto-refresh when viewing TODAY; historical dates remain locked & isolated from Realtime.
    timer = Timer(const Duration(seconds: 15), () => ref.invalidateSelf());
  }
  ref.onDispose(() {
    disposed = true;
    timer?.cancel();
  });

  if (deviceId == null) {
    return HistoricalDayDetail(
      dayDate: selectedDay,
      isToday: isToday,
      totalReadings: 0,
      solarKwh: 0,
      acTotalKwh: 0,
      ksebGridKwh: 0,
      inverterAcKwh: 0,
      peakSolarW: 0,
      avgSolarW: 0,
      peakAcW: 0,
      avgAcW: 0,
      coveredSeconds: 0,
      missingSeconds: 86400,
      coveragePercent: 0,
      gapCount: 0,
      longestGapSeconds: 0,
      rebootCount: 0,
      dataStatus: CalendarDataStatus.unavailable,
    );
  }

  final fromUtc = DateTime.utc(
    selectedDay.year,
    selectedDay.month,
    selectedDay.day,
  ).subtract(KsebTodPeriod.istOffset);
  final endDayUtc = fromUtc.add(const Duration(days: 1));
  final nowUtc = DateTime.now().toUtc();
  final toUtc = isToday && nowUtc.isBefore(endDayUtc) ? nowUtc : endDayUtc;

  final res = await Supabase.instance.client
      .rpc(
        'get_energy_analytics',
        params: {
          'p_device_id': deviceId,
          'p_from': fromUtc.toIso8601String(),
          'p_to': toUtc.toIso8601String(),
          'p_kseb_threshold': ksebThreshold,
          'p_max_gap_seconds': config.maxIntegrationGapSeconds,
          'p_tz': 'Asia/Kolkata',
        },
      )
      .timeout(const Duration(seconds: 10));

  if (disposed) throw Exception('Cancelled stale date query');

  final m = res is Map ? Map<String, dynamic>.from(res) : <String, dynamic>{};
  final totalReadings = (m['total_readings'] as num?)?.toInt() ?? 0;
  final daily = m['daily_summary'] is Map
      ? Map<String, dynamic>.from(m['daily_summary'] as Map)
      : null;

  double? d(String k) => (m[k] as num?)?.toDouble();
  int? i(String k) => (m[k] as num?)?.toInt();

  final covPct = d('coverage_pct') ?? 0.0;
  final CalendarDataStatus status;
  if (totalReadings > 0 && covPct >= 80.0) {
    status = CalendarDataStatus.complete;
  } else if (totalReadings > 0 && (d('covered_seconds') ?? 0) > 0) {
    status = CalendarDataStatus.partial;
  } else if (totalReadings > 0) {
    status = CalendarDataStatus.sparse;
  } else if (daily != null) {
    status = CalendarDataStatus.summaryOnly;
  } else {
    status = CalendarDataStatus.unavailable;
  }

  final detail = HistoricalDayDetail(
    dayDate: selectedDay,
    isToday: isToday,
    totalReadings: totalReadings,
    solarKwh: d('solar_kwh') ?? 0.0,
    acTotalKwh: d('ac_total_kwh') ?? 0.0,
    ksebGridKwh: d('kseb_grid_kwh') ?? 0.0,
    inverterAcKwh: d('inverter_ac_kwh') ?? 0.0,
    acNlKwh: d('ac_nl_kwh') ?? 0.0,
    acOpKwh: d('ac_op_kwh') ?? 0.0,
    acPkKwh: d('ac_pk_kwh') ?? 0.0,
    firmwareSolarKwh: d('firmware_solar_kwh'),
    firmwareAcKwh: d('firmware_ac_kwh'),
    peakSolarW:
        d('peak_solar_w') ??
        ((daily?['solar_power_max'] as num?)?.toDouble() ?? 0.0),
    avgSolarW:
        d('avg_solar_w') ??
        ((daily?['solar_power_avg'] as num?)?.toDouble() ?? 0.0),
    peakAcW:
        d('peak_ac_w') ??
        ((daily?['grid_power_max'] as num?)?.toDouble() ?? 0.0),
    avgAcW:
        d('avg_ac_w') ??
        ((daily?['grid_power_avg'] as num?)?.toDouble() ?? 0.0),
    avgBatteryV:
        d('avg_battery_v') ??
        (daily?['battery_voltage_avg'] as num?)?.toDouble(),
    batteryMinV:
        d('battery_min_v') ??
        (daily?['battery_voltage_min'] as num?)?.toDouble(),
    batteryMaxV:
        d('battery_max_v') ??
        (daily?['battery_voltage_max'] as num?)?.toDouble(),
    avgAcV: d('avg_ac_v') ?? (daily?['grid_voltage_avg'] as num?)?.toDouble(),
    acMinV: d('ac_min_v'),
    acMaxV: d('ac_max_v') ?? (daily?['grid_voltage_max'] as num?)?.toDouble(),
    acAvgHz:
        d('ac_avg_hz') ?? (daily?['grid_frequency_avg'] as num?)?.toDouble(),
    acAvgPf:
        d('ac_avg_pf') ?? (daily?['grid_power_factor_avg'] as num?)?.toDouble(),
    wifiRssiAvg:
        d('wifi_rssi_avg') ?? (daily?['wifi_rssi_avg'] as num?)?.toDouble(),
    wifiRssiMin:
        i('wifi_rssi_min') ?? (daily?['wifi_rssi_min'] as num?)?.toInt(),
    chipTempAvgC:
        d('chip_temp_avg_c') ?? (daily?['chip_temp_avg_c'] as num?)?.toDouble(),
    chipTempMinC: d('chip_temp_min_c'),
    chipTempPeakC:
        d('chip_temp_peak_c') ??
        (daily?['chip_temp_peak_c'] as num?)?.toDouble(),
    minFreeHeap:
        i('min_free_heap') ?? (daily?['min_free_heap'] as num?)?.toInt(),
    solarVoltageValidPct: d('solar_voltage_valid_pct') ?? 0.0,
    solarValidPct: d('solar_valid_pct') ?? 0.0,
    batteryValidPct: d('battery_valid_pct') ?? 0.0,
    pzemValidPct: d('pzem_valid_pct') ?? 0.0,
    coveredSeconds:
        d('covered_seconds') ??
        ((daily?['covered_seconds'] as num?)?.toDouble() ?? 0.0),
    missingSeconds: d('missing_seconds') ?? 0.0,
    coveragePercent: covPct,
    gapCount: i('gap_count') ?? 0,
    longestGapSeconds: d('longest_gap_seconds') ?? 0.0,
    rebootCount: i('reboot_count') ?? 0,
    dataStatus: status,
    legacyDailySummary: daily,
  );

  if (!isToday && (totalReadings > 0 || daily != null)) {
    _completedDayCache[cacheKey] = detail;
  }
  return detail;
});

final historicalBucketsV2Provider = FutureProvider<List<TelemetryBucketV2>>((
  ref,
) async {
  final deviceId = await ref.watch(activeDeviceIdProvider.future);
  final selectedDay = ref.watch(selectedHistoryDateProvider);
  final window = ref.watch(selectedGraphWindowProvider);
  final ksebThreshold = ref.watch(gridVoltageThresholdProvider);
  final config =
      ref.watch(batteryConfigProvider).value ?? const BatteryConfig();

  final todayIst = currentIstCalendarDate();
  final includesToday = !selectedDay.isBefore(todayIst);
  final cacheKey =
      '${deviceId ?? "none"}_${selectedDay.toIso8601String()}_${window.name}_${ksebThreshold.round()}';

  if (!includesToday && _completedBucketCache.containsKey(cacheKey)) {
    return _completedBucketCache[cacheKey]!;
  }

  var disposed = false;
  Timer? timer;
  if (includesToday) {
    timer = Timer(const Duration(seconds: 12), () => ref.invalidateSelf());
  }
  ref.onDispose(() {
    disposed = true;
    timer?.cancel();
  });

  if (deviceId == null) return const [];

  final endDayStartUtc = DateTime.utc(
    selectedDay.year,
    selectedDay.month,
    selectedDay.day,
  ).subtract(KsebTodPeriod.istOffset);
  final dayEndUtc = endDayStartUtc.add(const Duration(days: 1));
  final nowUtc = DateTime.now().toUtc();
  final toUtc = includesToday && nowUtc.isBefore(dayEndUtc)
      ? nowUtc
      : dayEndUtc;
  final fromUtc = !includesToday && window == GraphTimeWindow.hr24
      ? endDayStartUtc
      : toUtc.subtract(window.duration);

  final bucketSec = window.bucketSeconds;

  final rows = await Supabase.instance.client
      .rpc(
        'get_telemetry_buckets_v2',
        params: {
          'p_device_id': deviceId,
          'p_from': fromUtc.toIso8601String(),
          'p_to': toUtc.toIso8601String(),
          'p_bucket_seconds': bucketSec,
          'p_kseb_threshold': ksebThreshold,
          'p_max_gap_seconds': config.maxIntegrationGapSeconds,
        },
      )
      .timeout(const Duration(seconds: 10));

  if (disposed) throw Exception('Cancelled stale bucket query');
  if (rows is! List) return const [];

  final list = rows
      .map(
        (r) =>
            TelemetryBucketV2.fromRpcRow(Map<String, dynamic>.from(r as Map)),
      )
      .toList();

  if (!includesToday && list.isNotEmpty) {
    _completedBucketCache[cacheKey] = list;
  }
  return list;
});

class ReliabilityOutageEvent {
  final DateTime startedAt;
  final DateTime endedAt;
  final double durationSeconds;
  final String cause; // 'probable_reboot' | 'network_or_cloud_gap' | 'unknown'
  final int? resetReason;
  final String? bootId;
  final int? bootCount;
  final int wifiDiscDelta;
  final int httpFailDelta;

  const ReliabilityOutageEvent({
    required this.startedAt,
    required this.endedAt,
    required this.durationSeconds,
    required this.cause,
    this.resetReason,
    this.bootId,
    this.bootCount,
    this.wifiDiscDelta = 0,
    this.httpFailDelta = 0,
  });

  factory ReliabilityOutageEvent.fromJson(Map<String, dynamic> j) =>
      ReliabilityOutageEvent(
        startedAt: DateTime.parse(j['started_at'].toString()).toUtc(),
        endedAt: DateTime.parse(j['ended_at'].toString()).toUtc(),
        durationSeconds: (j['duration_s'] as num?)?.toDouble() ?? 0.0,
        cause: j['cause']?.toString() ?? 'unknown',
        resetReason: (j['reset_reason'] as num?)?.toInt(),
        bootId: j['boot_id']?.toString(),
        bootCount: (j['boot_count'] as num?)?.toInt(),
        wifiDiscDelta: (j['wifi_disc_delta'] as num?)?.toInt() ?? 0,
        httpFailDelta: (j['http_fail_delta'] as num?)?.toInt() ?? 0,
      );
}

class DailyAvailabilityRow {
  final DateTime dayDate;
  final int sampleCount;
  final double coveredSeconds;
  final int outageCount;
  final double longestGapSeconds;
  final int? minFreeHeap;
  final double? peakChipTempC;

  const DailyAvailabilityRow({
    required this.dayDate,
    required this.sampleCount,
    required this.coveredSeconds,
    required this.outageCount,
    required this.longestGapSeconds,
    this.minFreeHeap,
    this.peakChipTempC,
  });

  factory DailyAvailabilityRow.fromJson(Map<String, dynamic> j) =>
      DailyAvailabilityRow(
        dayDate: DateTime.parse(j['day_date'].toString()),
        sampleCount: (j['sample_count'] as num?)?.toInt() ?? 0,
        coveredSeconds: (j['covered_seconds'] as num?)?.toDouble() ?? 0.0,
        outageCount: (j['outage_count'] as num?)?.toInt() ?? 0,
        longestGapSeconds:
            (j['longest_gap_seconds'] as num?)?.toDouble() ?? 0.0,
        minFreeHeap: (j['min_free_heap'] as num?)?.toInt(),
        peakChipTempC: (j['peak_chip_temp_c'] as num?)?.toDouble(),
      );
}

class SystemReliabilityReport {
  final int totalSamples;
  final double coveredSeconds;
  final double windowSeconds;
  final double availabilityPct;
  final int outageCount;
  final double longestGapSeconds;
  final int rebootCount;
  final int wifiDisconnectsDelta;
  final int httpFailuresDelta;
  final int? maxWifiDisconnectCount;
  final int? maxHttpFailures;
  final double currentUnavailableSeconds;
  final double solarUnavailableSeconds;
  final double batteryUnavailableSeconds;
  final double pzemUnavailableSeconds;
  final double pzemAvailabilityPct;
  final int? minFreeHeap;
  final double? peakChipTempC;
  final List<ReliabilityOutageEvent> events;
  final List<DailyAvailabilityRow> dailyAvailability;

  const SystemReliabilityReport({
    this.totalSamples = 0,
    this.coveredSeconds = 0,
    this.windowSeconds = 0,
    this.availabilityPct = 0,
    this.outageCount = 0,
    this.longestGapSeconds = 0,
    this.rebootCount = 0,
    this.wifiDisconnectsDelta = 0,
    this.httpFailuresDelta = 0,
    this.maxWifiDisconnectCount,
    this.maxHttpFailures,
    this.currentUnavailableSeconds = 0,
    this.solarUnavailableSeconds = 0,
    this.batteryUnavailableSeconds = 0,
    this.pzemUnavailableSeconds = 0,
    this.pzemAvailabilityPct = 0,
    this.minFreeHeap,
    this.peakChipTempC,
    this.events = const [],
    this.dailyAvailability = const [],
  });

  /// Secret-free JSON export suitable for diagnostic sharing.
  String toRedactedJsonString(String deviceId) =>
      const JsonEncoder.withIndent('  ').convert({
        'exported_at_utc': DateTime.now().toUtc().toIso8601String(),
        'device_id': deviceId,
        'summary': {
          'total_samples': totalSamples,
          'covered_seconds': coveredSeconds,
          'window_seconds': windowSeconds,
          'availability_pct': availabilityPct,
          'outage_count': outageCount,
          'longest_gap_seconds': longestGapSeconds,
          'reboot_count': rebootCount,
          'wifi_disconnects_delta': wifiDisconnectsDelta,
          'http_failures_delta': httpFailuresDelta,
          'min_free_heap_bytes': minFreeHeap,
          'peak_chip_temp_c': peakChipTempC,
          'sensor_downtime_seconds': {
            'solar_current': currentUnavailableSeconds,
            'solar_voltage': solarUnavailableSeconds,
            'battery_voltage': batteryUnavailableSeconds,
            'pzem_ac': pzemUnavailableSeconds,
            'pzem_availability_pct': pzemAvailabilityPct,
          },
        },
        'events': [
          for (final e in events)
            {
              'started_at_utc': e.startedAt.toIso8601String(),
              'ended_at_utc': e.endedAt.toIso8601String(),
              'duration_seconds': e.durationSeconds,
              'cause': e.cause,
              'reset_reason': e.resetReason,
              'boot_id': e.bootId,
              'boot_count': e.bootCount,
              'wifi_disc_delta': e.wifiDiscDelta,
              'http_fail_delta': e.httpFailDelta,
            },
        ],
      });

  String toCsvString(String deviceId) {
    final buf = StringBuffer();
    buf.writeln(
      'device_id,started_at_utc,ended_at_utc,duration_seconds,cause,reset_reason,boot_id,boot_count,wifi_disc_delta,http_fail_delta',
    );
    for (final e in events) {
      buf.writeln(
        '$deviceId,${e.startedAt.toIso8601String()},${e.endedAt.toIso8601String()},${e.durationSeconds.toStringAsFixed(1)},${e.cause},${e.resetReason ?? ""},${e.bootId ?? ""},${e.bootCount ?? ""},${e.wifiDiscDelta},${e.httpFailDelta}',
      );
    }
    return buf.toString();
  }
}

final systemReliabilityProvider =
    FutureProvider.family<SystemReliabilityReport, int>((ref, days) async {
      final deviceId = await ref.watch(activeDeviceIdProvider.future);
      final config =
          ref.watch(batteryConfigProvider).value ?? const BatteryConfig();
      if (deviceId == null) return const SystemReliabilityReport();

      final toUtc = DateTime.now().toUtc();
      final fromUtc = toUtc.subtract(Duration(days: days.clamp(1, 60)));

      try {
        final res = await Supabase.instance.client
            .rpc(
              'get_system_reliability',
              params: {
                'p_device_id': deviceId,
                'p_from': fromUtc.toIso8601String(),
                'p_to': toUtc.toIso8601String(),
                'p_max_gap_seconds': config.maxIntegrationGapSeconds,
                'p_tz': 'Asia/Kolkata',
              },
            )
            .timeout(const Duration(seconds: 10));

        if (res is Map) {
          final m = Map<String, dynamic>.from(res);
          final eventsRaw = m['events'] as List? ?? const [];
          final dailyRaw = m['daily_availability'] as List? ?? const [];
          return SystemReliabilityReport(
            totalSamples: (m['total_samples'] as num?)?.toInt() ?? 0,
            coveredSeconds: (m['covered_seconds'] as num?)?.toDouble() ?? 0,
            windowSeconds: (m['window_seconds'] as num?)?.toDouble() ?? 0,
            availabilityPct: (m['availability_pct'] as num?)?.toDouble() ?? 0,
            outageCount: (m['outage_count'] as num?)?.toInt() ?? 0,
            longestGapSeconds:
                (m['longest_gap_seconds'] as num?)?.toDouble() ?? 0,
            rebootCount: (m['reboot_count'] as num?)?.toInt() ?? 0,
            wifiDisconnectsDelta:
                (m['wifi_disconnects_delta'] as num?)?.toInt() ?? 0,
            httpFailuresDelta: (m['http_failures_delta'] as num?)?.toInt() ?? 0,
            maxWifiDisconnectCount: (m['max_wifi_disconnect_count'] as num?)
                ?.toInt(),
            maxHttpFailures: (m['max_http_failures'] as num?)?.toInt(),
            currentUnavailableSeconds:
                (m['current_unavailable_seconds'] as num?)?.toDouble() ?? 0,
            solarUnavailableSeconds:
                (m['solar_unavailable_seconds'] as num?)?.toDouble() ?? 0,
            batteryUnavailableSeconds:
                (m['battery_unavailable_seconds'] as num?)?.toDouble() ?? 0,
            pzemUnavailableSeconds:
                (m['pzem_unavailable_seconds'] as num?)?.toDouble() ?? 0,
            pzemAvailabilityPct:
                (m['pzem_availability_pct'] as num?)?.toDouble() ?? 0,
            minFreeHeap: (m['min_free_heap'] as num?)?.toInt(),
            peakChipTempC: (m['peak_chip_temp_c'] as num?)?.toDouble(),
            events: [
              for (final e in eventsRaw)
                ReliabilityOutageEvent.fromJson(
                  Map<String, dynamic>.from(e as Map),
                ),
            ],
            dailyAvailability: [
              for (final d in dailyRaw)
                DailyAvailabilityRow.fromJson(
                  Map<String, dynamic>.from(d as Map),
                ),
            ],
          );
        }
      } catch (_) {}
      return const SystemReliabilityReport();
    });
