import 'dart:math' as math;

import '../models/solar_telemetry.dart';

enum BatteryHealthGrade { good, fair, watch, insufficientData }

class DailyBatterySnapshot {
  final DateTime date;
  final double? minV;
  final double? maxV;
  final double? avgV;
  final double? preDawnRestV; // Optional 05:00-06:00 IST resting voltage

  const DailyBatterySnapshot({
    required this.date,
    this.minV,
    this.maxV,
    this.avgV,
    this.preDawnRestV,
  });
}

class BatteryHealthReport {
  final int? score; // 0-100, or null when insufficient data
  final BatteryHealthGrade grade;
  final int daysEvaluated;
  final int deepDischargeDays; // minV < 11.2 V
  final int severeDischargeDays; // minV < 10.5 V
  final int underchargedDays; // maxV < 14.0 V (sulfation risk)
  final int overVoltageDays; // maxV > 15.0 V (gassing / MPPT check)
  final double? lowestMinV;
  final double? highestMaxV;
  final double? avgPreDawnRestV;
  final double? preDawnTrendDeltaV; // recent half minus older half
  final double? loadSagPer100W; // V drop per 100 W inverter load step
  final String sulfationRisk; // Low / Moderate / Elevated / Unknown
  final String headline;
  final String recommendation;

  const BatteryHealthReport({
    required this.score,
    required this.grade,
    required this.daysEvaluated,
    required this.deepDischargeDays,
    required this.severeDischargeDays,
    required this.underchargedDays,
    required this.overVoltageDays,
    required this.lowestMinV,
    required this.highestMaxV,
    required this.avgPreDawnRestV,
    required this.preDawnTrendDeltaV,
    required this.loadSagPer100W,
    required this.sulfationRisk,
    required this.headline,
    required this.recommendation,
  });

  bool get hasScore =>
      score != null && grade != BatteryHealthGrade.insufficientData;
}

/// Voltage-only lead-acid aging & sulfation estimator requiring NO battery shunt.
class BatteryHealthAnalyzer {
  const BatteryHealthAnalyzer._();

  static BatteryHealthReport evaluate({
    required List<DailyBatterySnapshot> dailyRows,
    List<SolarTelemetry> recentWindow = const [],
    double ksebThreshold = SolarTelemetry.defaultKsebVoltageThreshold,
  }) {
    final validDays =
        dailyRows
            .where((d) => _validBattV(d.minV) || _validBattV(d.maxV))
            .toList()
          ..sort((a, b) => a.date.compareTo(b.date));

    // Measure live inverter load-sag when a >=250 W step occurs with steady solar
    final sagPer100W = _estimateLoadSagPer100W(
      recentWindow,
      ksebThreshold: ksebThreshold,
    );

    if (validDays.length < 2) {
      return BatteryHealthReport(
        score: null,
        grade: BatteryHealthGrade.insufficientData,
        daysEvaluated: validDays.length,
        deepDischargeDays: 0,
        severeDischargeDays: 0,
        underchargedDays: 0,
        overVoltageDays: 0,
        lowestMinV: validDays
            .map((e) => e.minV)
            .whereType<double>()
            .where(_validBattV)
            .fold<double?>(null, (a, b) => a == null ? b : math.min(a, b)),
        highestMaxV: validDays
            .map((e) => e.maxV)
            .whereType<double>()
            .where(_validBattV)
            .fold<double?>(null, (a, b) => a == null ? b : math.max(a, b)),
        avgPreDawnRestV: null,
        preDawnTrendDeltaV: null,
        loadSagPer100W: sagPer100W,
        sulfationRisk: 'Unknown',
        headline: 'Insufficient history for aging score',
        recommendation:
            'Keep logging at least 2 full days to compute deep-discharge stress and sulfation trends.',
      );
    }

    var deepDays = 0;
    var severeDays = 0;
    var underDays = 0;
    var overDays = 0;
    double? lowestMin;
    double? highestMax;
    final preDawn = <double>[];

    for (final d in validDays) {
      if (_validBattV(d.minV)) {
        final v = d.minV!;
        lowestMin = lowestMin == null ? v : math.min(lowestMin, v);
        if (v < 11.2) deepDays++;
        if (v < 10.5) severeDays++;
      }
      if (_validBattV(d.maxV)) {
        final v = d.maxV!;
        highestMax = highestMax == null ? v : math.max(highestMax, v);
        if (v < 14.0) underDays++;
        if (v > 15.0) overDays++;
      }
      if (_validBattV(d.preDawnRestV)) {
        preDawn.add(d.preDawnRestV!);
      }
    }

    double? avgPreDawn;
    double? preDawnDelta;
    if (preDawn.isNotEmpty) {
      avgPreDawn = preDawn.reduce((a, b) => a + b) / preDawn.length;
      if (preDawn.length >= 4) {
        final mid = preDawn.length ~/ 2;
        final olderAvg = preDawn.sublist(0, mid).reduce((a, b) => a + b) / mid;
        final newerAvg =
            preDawn.sublist(mid).reduce((a, b) => a + b) /
            (preDawn.length - mid);
        preDawnDelta = newerAvg - olderAvg;
      }
    }

    // Scoring (estimated voltage-only stress index, 0-100)
    var score = 100.0;
    final n = validDays.length;
    score -= (deepDays / n) * 28.0;
    score -= math.min(20.0, severeDays * 7.0);
    score -= (underDays / n) * 26.0;
    score -= (overDays / n) * 16.0;
    if (preDawnDelta != null && preDawnDelta < -0.15) {
      score -= math.min(14.0, (preDawnDelta.abs() - 0.10) * 40.0);
    }
    if (sagPer100W != null && sagPer100W > 0.25) {
      score -= math.min(12.0, (sagPer100W - 0.25) * 35.0);
    }

    final finalScore = score.round().clamp(10, 100);
    final BatteryHealthGrade grade;
    if (finalScore >= 80) {
      grade = BatteryHealthGrade.good;
    } else if (finalScore >= 58) {
      grade = BatteryHealthGrade.fair;
    } else {
      grade = BatteryHealthGrade.watch;
    }

    final underRatio = underDays / n;
    final String sulfationRisk;
    if (underRatio >= 0.40 || underDays >= 4) {
      sulfationRisk = 'Elevated';
    } else if (underRatio >= 0.15 || underDays >= 2) {
      sulfationRisk = 'Moderate';
    } else {
      sulfationRisk = 'Low';
    }

    final String headline;
    final String rec;
    if (severeDays > 0) {
      headline =
          'Deep-discharge stress detected ($severeDays severe day${severeDays == 1 ? '' : 's'})';
      rec =
          'Battery dipped below 10.5 V (${lowestMin?.toStringAsFixed(2)} V lowest). Ease heavy inverter loads during outages and ensure regular full bulk/absorption charging.';
    } else if (sulfationRisk == 'Elevated') {
      headline =
          'Undercharge / sulfation risk ($underDays/${validDays.length} days < 14.0 V)';
      rec =
          'Allow a full sunny absorption charge (14.2–14.5 V) or check Ashapower NOVA-40 float/bulk settings and electrolyte water levels.';
    } else if (overDays > 0) {
      headline =
          'High charging peaks observed (${highestMax?.toStringAsFixed(2)} V)';
      rec =
          'Repeated spikes above 15.0 V can accelerate water loss. Confirm NOVA-40 absorption voltage setting and inspect battery distilled water levels.';
    } else if (grade == BatteryHealthGrade.good) {
      headline = 'Voltage cycle pattern looks healthy';
      rec =
          'Good daily recovery and low deep-discharge stress. Top up distilled water every 2–3 months on flooded lead-acid cells.';
    } else {
      headline = 'Moderate lead-acid wear signals';
      rec =
          'Watch minimum outage voltage closely. Avoid leaving the battery partially discharged overnight.';
    }

    return BatteryHealthReport(
      score: finalScore,
      grade: grade,
      daysEvaluated: n,
      deepDischargeDays: deepDays,
      severeDischargeDays: severeDays,
      underchargedDays: underDays,
      overVoltageDays: overDays,
      lowestMinV: lowestMin,
      highestMaxV: highestMax,
      avgPreDawnRestV: avgPreDawn,
      preDawnTrendDeltaV: preDawnDelta,
      loadSagPer100W: sagPer100W,
      sulfationRisk: sulfationRisk,
      headline: headline,
      recommendation: rec,
    );
  }

  static bool _validBattV(double? v) =>
      v != null && v.isFinite && v >= 7.0 && v <= 17.5;

  static double? _estimateLoadSagPer100W(
    List<SolarTelemetry> rows, {
    required double ksebThreshold,
  }) {
    if (rows.length < 3) return null;
    final samples = <double>[];
    for (var i = 1; i < rows.length; i++) {
      final a = rows[i - 1];
      final b = rows[i];
      if (!a.batteryVoltageValid || !b.batteryVoltageValid) continue;
      if (a.hasSolarVoltage &&
          a.hasSolarCurrent &&
          b.hasSolarVoltage &&
          b.hasSolarCurrent) {
        if ((b.displaySolarPower - a.displaySolarPower).abs() > 25.0) continue;
      }
      final pa = a.inverterAcPower(ksebThreshold);
      final pb = b.inverterAcPower(ksebThreshold);
      final dp = pb - pa;
      final dv =
          a.batteryVoltage - b.batteryVoltage; // positive = sag under load
      if (dp >= 250.0 && dv >= 0.04 && dv <= 2.0) {
        samples.add((dv / dp) * 100.0);
      }
    }
    if (samples.isEmpty) return null;
    samples.sort();
    return samples[samples.length ~/ 2];
  }
}
