import 'dart:math' as math;

import '../models/solar_telemetry.dart';
import 'kseb_tariff_engine.dart';

/// Result of timestamp-based trapezoidal integration over a telemetry sequence.
class EnergyIntegrationResult {
  final double solarKwh;
  final double acTotalKwh;
  final double ksebGridKwh;
  final double inverterAcKwh;
  final double acNlKwh;
  final double acOpKwh;
  final double acPkKwh;
  final double ksebNlKwh;
  final double ksebOpKwh;
  final double ksebPkKwh;
  final double? cumulativeCounterAcKwh;
  final double? cumulativeCounterUnattributedOutageKwh;
  final int rebootCount;
  final double solarUptimeHours;
  final double peakSolarWatts;
  final double avgSolarWatts;
  final double peakKsebWatts;
  final double peakInverterWatts;
  final double peakAcWatts;
  final double avgAcWatts;
  final int totalInputRecords;
  final int validRecords;
  final int duplicateTimestamps;
  final int invalidTimestampCount;
  final int gapCount;
  final Duration longestGap;
  final int solarValidSamples;
  final int acValidSamples;
  final Duration coveredDuration;
  final Duration missingDuration;
  final Duration expectedDuration;
  final double coveragePercent;
  final DateTime? firstTimestamp;
  final DateTime? lastTimestamp;

  const EnergyIntegrationResult({
    required this.solarKwh,
    required this.acTotalKwh,
    required this.ksebGridKwh,
    required this.inverterAcKwh,
    this.acNlKwh = 0.0,
    this.acOpKwh = 0.0,
    this.acPkKwh = 0.0,
    this.ksebNlKwh = 0.0,
    this.ksebOpKwh = 0.0,
    this.ksebPkKwh = 0.0,
    this.cumulativeCounterAcKwh,
    this.cumulativeCounterUnattributedOutageKwh,
    this.rebootCount = 0,
    required this.solarUptimeHours,
    required this.peakSolarWatts,
    required this.avgSolarWatts,
    required this.peakKsebWatts,
    required this.peakInverterWatts,
    required this.peakAcWatts,
    required this.avgAcWatts,
    required this.totalInputRecords,
    required this.validRecords,
    required this.duplicateTimestamps,
    required this.invalidTimestampCount,
    required this.gapCount,
    this.longestGap = Duration.zero,
    required this.solarValidSamples,
    required this.acValidSamples,
    required this.coveredDuration,
    required this.missingDuration,
    required this.expectedDuration,
    required this.coveragePercent,
    this.firstTimestamp,
    this.lastTimestamp,
  });

  bool get isPartialCoverage => coveragePercent < 80.0;

  const EnergyIntegrationResult.empty()
    : solarKwh = 0,
      acTotalKwh = 0,
      ksebGridKwh = 0,
      inverterAcKwh = 0,
      acNlKwh = 0,
      acOpKwh = 0,
      acPkKwh = 0,
      ksebNlKwh = 0,
      ksebOpKwh = 0,
      ksebPkKwh = 0,
      cumulativeCounterAcKwh = null,
      cumulativeCounterUnattributedOutageKwh = null,
      rebootCount = 0,
      solarUptimeHours = 0,
      peakSolarWatts = 0,
      avgSolarWatts = 0,
      peakKsebWatts = 0,
      peakInverterWatts = 0,
      peakAcWatts = 0,
      avgAcWatts = 0,
      totalInputRecords = 0,
      validRecords = 0,
      duplicateTimestamps = 0,
      invalidTimestampCount = 0,
      gapCount = 0,
      longestGap = Duration.zero,
      solarValidSamples = 0,
      acValidSamples = 0,
      coveredDuration = Duration.zero,
      missingDuration = Duration.zero,
      expectedDuration = Duration.zero,
      coveragePercent = 0,
      firstTimestamp = null,
      lastTimestamp = null;
}

/// Pure, deterministic timestamp-based numerical integrator for solar and AC telemetry.
///
/// Replaces naive fixed-5s averaging with trapezoidal integration:
/// `Energy (kWh) = ((P_prev + P_curr) / 2) * dt_seconds / 3,600,000`.
class EnergyIntegrator {
  const EnergyIntegrator._();

  /// Prepares raw readings by rejecting null/invalid timestamps, sorting
  /// chronologically in UTC, and deduplicating identical timestamps.
  static ({List<SolarTelemetry> sorted, int duplicates, int invalidTimestamps})
  normalizeChronological(List<SolarTelemetry> raw) {
    var invalidCount = 0;
    final byEpochMs = <int, SolarTelemetry>{};
    var duplicates = 0;

    for (final item in raw) {
      final ts = item.createdAt?.toUtc();
      if (ts == null) {
        invalidCount++;
        continue;
      }
      final key = ts.millisecondsSinceEpoch;
      if (byEpochMs.containsKey(key)) {
        duplicates++;
        // Prefer live/measured packet over cached/sparse packet on collision
        final existing = byEpochMs[key]!;
        if ((item.solarValid == true && existing.solarValid != true) ||
            (item.gridActivePowerMeasured &&
                !existing.gridActivePowerMeasured)) {
          byEpochMs[key] = item;
        }
      } else {
        byEpochMs[key] = item;
      }
    }

    final keys = byEpochMs.keys.toList()..sort();
    return (
      sorted: [for (final k in keys) byEpochMs[k]!],
      duplicates: duplicates,
      invalidTimestamps: invalidCount,
    );
  }

  /// Integrates solar and AC energy independently across [rawReadings].
  ///
  /// - [maxGap]: Maximum elapsed interval between consecutive samples to integrate across
  ///   (defaults to 30s). Larger gaps are recorded in [missingDuration] and NOT integrated.
  /// - [ksebThresholdVolts]: Voltage cutoff separating Inverter (`< cutoff`) from KSEB Grid (`>= cutoff`).
  /// - [windowStartUtc] / [windowEndUtc]: Optional clipping bounds (e.g., local day midnight boundaries).
  static EnergyIntegrationResult integrate(
    List<SolarTelemetry> rawReadings, {
    Duration maxGap = const Duration(seconds: 30),
    double ksebThresholdVolts = SolarTelemetry.defaultKsebVoltageThreshold,
    DateTime? windowStartUtc,
    DateTime? windowEndUtc,
    Duration siteTimezoneOffset = KsebTodPeriod.istOffset,
  }) {
    if (rawReadings.isEmpty) return const EnergyIntegrationResult.empty();

    final norm = normalizeChronological(rawReadings);
    var series = norm.sorted;
    if (series.isEmpty) {
      return EnergyIntegrationResult(
        solarKwh: 0,
        acTotalKwh: 0,
        ksebGridKwh: 0,
        inverterAcKwh: 0,
        solarUptimeHours: 0,
        peakSolarWatts: 0,
        avgSolarWatts: 0,
        peakKsebWatts: 0,
        peakInverterWatts: 0,
        peakAcWatts: 0,
        avgAcWatts: 0,
        totalInputRecords: rawReadings.length,
        validRecords: 0,
        duplicateTimestamps: norm.duplicates,
        invalidTimestampCount: norm.invalidTimestamps,
        gapCount: 0,
        solarValidSamples: 0,
        acValidSamples: 0,
        coveredDuration: Duration.zero,
        missingDuration: Duration.zero,
        expectedDuration: Duration.zero,
        coveragePercent: 0,
      );
    }

    if (windowStartUtc != null || windowEndUtc != null) {
      series = _clipToWindow(series, windowStartUtc, windowEndUtc);
      if (series.isEmpty) return const EnergyIntegrationResult.empty();
    }

    final maxGapMs = maxGap.inMilliseconds;
    var solarKwh = 0.0;
    var acTotalKwh = 0.0;
    var ksebGridKwh = 0.0;
    var inverterAcKwh = 0.0;
    var acNlKwh = 0.0;
    var acOpKwh = 0.0;
    var acPkKwh = 0.0;
    var ksebNlKwh = 0.0;
    var ksebOpKwh = 0.0;
    var ksebPkKwh = 0.0;

    var peakSolar = 0.0;
    var peakKseb = 0.0;
    var peakInverter = 0.0;
    var peakAc = 0.0;

    var solarActiveSeconds = 0.0;
    var solarValidSamples = 0;
    var acValidSamples = 0;
    var solarCoveredSec = 0.0;
    var acCoveredSec = 0.0;
    var coveredMs = 0;
    var missingMs = 0;
    var gapCount = 0;
    var longestGapMs = 0;
    var rebootCount = 0;

    for (var i = 0; i < series.length; i++) {
      final curr = series[i];
      if (curr.solarValid != false && curr.solarCurrentValid != false) {
        solarValidSamples++;
        final sp = curr.solarPower.isFinite ? curr.solarPower.abs() : 0.0;
        if (sp > peakSolar) peakSolar = sp;
      }
      if (curr.gridValid != false && curr.hasValidAcActivePower) {
        acValidSamples++;
        final ap = curr.gridAvailable ? curr.gridPower.abs() : 0.0;
        if (ap > peakAc) peakAc = ap;
        if (curr.isKsebGrid(ksebThresholdVolts)) {
          if (ap > peakKseb) peakKseb = ap;
        } else if (curr.isInverterAc(ksebThresholdVolts)) {
          if (ap > peakInverter) peakInverter = ap;
        }
      }

      if (i == 0) continue;
      final prev = series[i - 1];
      if (_isRebootTransition(prev, curr)) {
        rebootCount++;
      }

      final dtMs = curr.createdAt!
          .toUtc()
          .difference(prev.createdAt!.toUtc())
          .inMilliseconds;

      if (dtMs <= 0) continue;
      if (dtMs > maxGapMs) {
        gapCount++;
        missingMs += dtMs;
        if (dtMs > longestGapMs) longestGapMs = dtMs;
        continue;
      }

      coveredMs += dtMs;
      final dtSec = dtMs / 1000.0;

      // 1. Solar integration (reject invalid/unavailable sensor power; keep genuine zeros)
      if (prev.solarValid != false &&
          curr.solarValid != false &&
          prev.solarCurrentValid != false &&
          curr.solarCurrentValid != false) {
        final p1 = prev.solarPower.isFinite ? prev.solarPower.abs() : 0.0;
        final p2 = curr.solarPower.isFinite ? curr.solarPower.abs() : 0.0;
        solarKwh += ((p1 + p2) * 0.5) * dtSec / 3600000.0;
        solarCoveredSec += dtSec;

        final prevProducing =
            prev.solarVoltage > 5.0 || prev.solarCurrent > 0.05;
        final currProducing =
            curr.solarVoltage > 5.0 || curr.solarCurrent > 0.05;
        if (prevProducing && currProducing) {
          solarActiveSeconds += dtSec;
        } else if (prevProducing || currProducing) {
          solarActiveSeconds += dtSec * 0.5;
        }
      }

      // 2. AC integration split across ToD tariff boundaries (06:00, 18:00, 22:00 IST)
      if (prev.gridValid != false &&
          curr.gridValid != false &&
          prev.hasValidAcActivePower &&
          curr.hasValidAcActivePower) {
        final ac1 = prev.gridAvailable ? prev.gridPower.abs() : 0.0;
        final ac2 = curr.gridAvailable ? curr.gridPower.abs() : 0.0;
        final acSplit = _splitTodTrapezoidal(
          prev.createdAt!.toUtc(),
          curr.createdAt!.toUtc(),
          ac1,
          ac2,
          siteTimezoneOffset,
        );
        acNlKwh += acSplit.nl;
        acOpKwh += acSplit.op;
        acPkKwh += acSplit.pk;
        acTotalKwh += acSplit.nl + acSplit.op + acSplit.pk;
        acCoveredSec += dtSec;

        final k1 = prev.ksebGridPower(ksebThresholdVolts);
        final k2 = curr.ksebGridPower(ksebThresholdVolts);
        final kSplit = _splitTodTrapezoidal(
          prev.createdAt!.toUtc(),
          curr.createdAt!.toUtc(),
          k1,
          k2,
          siteTimezoneOffset,
        );
        ksebNlKwh += kSplit.nl;
        ksebOpKwh += kSplit.op;
        ksebPkKwh += kSplit.pk;
        ksebGridKwh += kSplit.nl + kSplit.op + kSplit.pk;

        final inv1 = prev.inverterAcPower(ksebThresholdVolts);
        final inv2 = curr.inverterAcPower(ksebThresholdVolts);
        inverterAcKwh += ((inv1 + inv2) * 0.5) * dtSec / 3600000.0;
      }
    }

    final firstTs = series.first.createdAt!.toUtc();
    final lastTs = series.last.createdAt!.toUtc();
    final spanMs = windowStartUtc != null && windowEndUtc != null
        ? math.max(
            0,
            windowEndUtc
                .toUtc()
                .difference(windowStartUtc.toUtc())
                .inMilliseconds,
          )
        : math.max(0, lastTs.difference(firstTs).inMilliseconds);

    final totalExpectedMs = spanMs > 0 ? spanMs : (coveredMs + missingMs);
    final actualMissingMs = totalExpectedMs > coveredMs
        ? totalExpectedMs - coveredMs
        : missingMs;

    final coverage = totalExpectedMs > 0
        ? ((coveredMs / totalExpectedMs) * 100.0).clamp(0.0, 100.0)
        : (series.length == 1 ? 0.0 : 100.0);

    final counterStats = integrateCumulativeCounterDetailed(
      series,
      maxAttributableGap: Duration(minutes: 30),
    );

    return EnergyIntegrationResult(
      solarKwh: solarKwh,
      acTotalKwh: acTotalKwh,
      ksebGridKwh: ksebGridKwh,
      inverterAcKwh: inverterAcKwh,
      acNlKwh: acNlKwh,
      acOpKwh: acOpKwh,
      acPkKwh: acPkKwh,
      ksebNlKwh: ksebNlKwh,
      ksebOpKwh: ksebOpKwh,
      ksebPkKwh: ksebPkKwh,
      cumulativeCounterAcKwh: counterStats.attributedKwh,
      cumulativeCounterUnattributedOutageKwh:
          counterStats.unattributedOutageKwh,
      rebootCount: rebootCount,
      solarUptimeHours: solarActiveSeconds / 3600.0,
      peakSolarWatts: peakSolar,
      avgSolarWatts: solarCoveredSec > 0
          ? (solarKwh * 3600000.0) / solarCoveredSec
          : 0.0,
      peakKsebWatts: peakKseb,
      peakInverterWatts: peakInverter,
      peakAcWatts: peakAc,
      avgAcWatts: acCoveredSec > 0
          ? (acTotalKwh * 3600000.0) / acCoveredSec
          : 0.0,
      totalInputRecords: rawReadings.length,
      validRecords: series.length,
      duplicateTimestamps: norm.duplicates,
      invalidTimestampCount: norm.invalidTimestamps,
      gapCount: gapCount,
      longestGap: Duration(milliseconds: longestGapMs),
      solarValidSamples: solarValidSamples,
      acValidSamples: acValidSamples,
      coveredDuration: Duration(milliseconds: coveredMs),
      missingDuration: Duration(milliseconds: actualMissingMs),
      expectedDuration: Duration(milliseconds: totalExpectedMs),
      coveragePercent: coverage,
      firstTimestamp: firstTs,
      lastTimestamp: lastTs,
    );
  }

  static bool _isRebootTransition(SolarTelemetry prev, SolarTelemetry curr) {
    final pDiag = prev.v6Diagnostics;
    final cDiag = curr.v6Diagnostics;
    final pBoot = pDiag?.bootId;
    final cBoot = cDiag?.bootId;
    if (pBoot != null && cBoot != null) {
      if (pBoot != cBoot) return true;
      final pCnt = pDiag?.bootCount;
      final cCnt = cDiag?.bootCount;
      if (pCnt != null && cCnt != null && cCnt > pCnt) return true;
      // Same bootId: small negative uptime step indicates out-of-order queued retry, not reboot
      return false;
    }
    final pUp = prev.uptimeSeconds;
    final cUp = curr.uptimeSeconds;
    if (pUp != null && cUp != null && cUp + 5 < pUp) {
      return true;
    }
    return false;
  }

  static ({double nl, double op, double pk}) _splitTodTrapezoidal(
    DateTime t1Utc,
    DateTime t2Utc,
    double p1,
    double p2,
    Duration siteOffset,
  ) {
    final totalMs = t2Utc.difference(t1Utc).inMilliseconds;
    if (totalMs <= 0) return (nl: 0, op: 0, pk: 0);

    final l1 = t1Utc.add(siteOffset);
    final l2 = t2Utc.add(siteOffset);

    // Find any ToD/midnight cutpoint strictly inside (l1, l2)
    final cutHours = [0, 6, 18, 22];
    final baseDay = DateTime.utc(l1.year, l1.month, l1.day);
    final cuts = <DateTime>[];
    for (var dayShift = 0; dayShift <= 1; dayShift++) {
      final d = baseDay.add(Duration(days: dayShift));
      for (final h in cutHours) {
        final cand = DateTime.utc(d.year, d.month, d.day, h);
        if (cand.isAfter(l1) && cand.isBefore(l2)) {
          cuts.add(cand);
        }
      }
    }
    cuts.sort();

    var nl = 0.0;
    var op = 0.0;
    var pk = 0.0;

    DateTime curL = l1;
    double curP = p1;

    void addSeg(DateTime segStartL, DateTime segEndL, double ps, double pe) {
      final segSec = segEndL.difference(segStartL).inMilliseconds / 1000.0;
      if (segSec <= 0) return;
      final kwh = ((ps + pe) * 0.5) * segSec / 3600000.0;
      final hour = segStartL.hour;
      if (hour >= 6 && hour < 18) {
        nl += kwh;
      } else if (hour >= 18 && hour < 22) {
        pk += kwh;
      } else {
        op += kwh;
      }
    }

    for (final cut in cuts) {
      final frac = cut.difference(l1).inMilliseconds / totalMs;
      final cutP = p1 + (p2 - p1) * frac;
      addSeg(curL, cut, curP, cutP);
      curL = cut;
      curP = cutP;
    }
    addSeg(curL, l2, curP, p2);
    return (nl: nl, op: op, pk: pk);
  }

  /// Integrates cumulative PZEM energy counter (`gridEnergy` in kWh) across sessions.
  static double? integrateCumulativeCounter(
    List<SolarTelemetry> chronological,
  ) => integrateCumulativeCounterDetailed(chronological).attributedKwh;

  static ({double? attributedKwh, double? unattributedOutageKwh})
  integrateCumulativeCounterDetailed(
    List<SolarTelemetry> chronological, {
    Duration? maxAttributableGap,
  }) {
    final samples = chronological
        .where(
          (e) =>
              e.gridEnergy != null &&
              e.gridEnergy!.isFinite &&
              e.gridEnergy! >= 0,
        )
        .toList();
    if (samples.length < 2) {
      return (attributedKwh: null, unattributedOutageKwh: null);
    }

    var attributed = 0.0;
    var unattributed = 0.0;
    for (var i = 1; i < samples.length; i++) {
      final prev = samples[i - 1];
      final curr = samples[i];
      final dt = curr.createdAt != null && prev.createdAt != null
          ? curr.createdAt!.toUtc().difference(prev.createdAt!.toUtc())
          : Duration.zero;
      final prevVal = prev.gridEnergy!;
      final currVal = curr.gridEnergy!;
      final rebooted = _isRebootTransition(prev, curr);

      double stepDelta = 0.0;
      if (currVal >= prevVal && !rebooted) {
        final delta = currVal - prevVal;
        if (delta <= 25.0) stepDelta = delta;
      } else {
        if (currVal <= 25.0) stepDelta = currVal;
      }

      if (maxAttributableGap != null && dt > maxAttributableGap) {
        unattributed += stepDelta;
      } else {
        attributed += stepDelta;
      }
    }
    return (
      attributedKwh: attributed,
      unattributedOutageKwh: unattributed > 0 ? unattributed : null,
    );
  }

  /// Splits telemetry cleanly at explicit site-timezone midnight boundaries (default IST +05:30).
  static Map<DateTime, EnergyIntegrationResult> integrateByLocalDay(
    List<SolarTelemetry> rawReadings, {
    Duration maxGap = const Duration(seconds: 30),
    double ksebThresholdVolts = SolarTelemetry.defaultKsebVoltageThreshold,
    Duration siteTimezoneOffset = KsebTodPeriod.istOffset,
  }) {
    final norm = normalizeChronological(rawReadings);
    if (norm.sorted.isEmpty) return const {};

    final sorted = norm.sorted;
    final firstSite = sorted.first.createdAt!.toUtc().add(siteTimezoneOffset);
    final lastSite = sorted.last.createdAt!.toUtc().add(siteTimezoneOffset);

    var dayCursor = DateTime.utc(
      firstSite.year,
      firstSite.month,
      firstSite.day,
    );
    final finalDay = DateTime.utc(lastSite.year, lastSite.month, lastSite.day);

    final out = <DateTime, EnergyIntegrationResult>{};
    while (!dayCursor.isAfter(finalDay)) {
      final nextDay = dayCursor.add(const Duration(days: 1));
      final startUtc = dayCursor.subtract(siteTimezoneOffset);
      final endUtc = nextDay.subtract(siteTimezoneOffset);
      final dayResult = integrate(
        sorted,
        maxGap: maxGap,
        ksebThresholdVolts: ksebThresholdVolts,
        windowStartUtc: startUtc,
        windowEndUtc: endUtc,
        siteTimezoneOffset: siteTimezoneOffset,
      );
      out[DateTime(dayCursor.year, dayCursor.month, dayCursor.day)] = dayResult;
      dayCursor = nextDay;
    }
    return out;
  }

  /// Clips a chronological list to `[startUtc, endUtc]` and linearly interpolates
  /// boundary points across midnight/window edges when within [maxEdgeSpan].
  static List<SolarTelemetry> _clipToWindow(
    List<SolarTelemetry> sorted,
    DateTime? startUtc,
    DateTime? endUtc,
  ) {
    final start = startUtc?.toUtc();
    final end = endUtc?.toUtc();
    final clipped = <SolarTelemetry>[];

    SolarTelemetry? beforeStart;
    SolarTelemetry? afterStart;
    SolarTelemetry? beforeEnd;
    SolarTelemetry? afterEnd;

    for (final s in sorted) {
      final ts = s.createdAt!.toUtc();
      if (start != null && ts.isBefore(start)) {
        beforeStart = s;
        continue;
      }
      if (end != null && ts.isAfter(end)) {
        afterEnd ??= s;
        continue;
      }
      afterStart ??= s;
      beforeEnd = s;
      clipped.add(s);
    }

    if (start != null &&
        beforeStart != null &&
        afterStart != null &&
        (clipped.isEmpty || clipped.first.createdAt!.toUtc().isAfter(start))) {
      final span = afterStart.createdAt!
          .toUtc()
          .difference(beforeStart.createdAt!.toUtc())
          .inMilliseconds;
      if (span > 0 && span <= 120000) {
        final t =
            start.difference(beforeStart.createdAt!.toUtc()).inMilliseconds /
            span;
        clipped.insert(0, _lerpTelemetry(beforeStart, afterStart, t, start));
      }
    }

    if (end != null &&
        beforeEnd != null &&
        afterEnd != null &&
        (clipped.isEmpty || clipped.last.createdAt!.toUtc().isBefore(end))) {
      final span = afterEnd.createdAt!
          .toUtc()
          .difference(beforeEnd.createdAt!.toUtc())
          .inMilliseconds;
      if (span > 0 && span <= 120000) {
        final t =
            end.difference(beforeEnd.createdAt!.toUtc()).inMilliseconds / span;
        clipped.add(_lerpTelemetry(beforeEnd, afterEnd, t, end));
      }
    }

    return clipped;
  }

  static SolarTelemetry _lerpTelemetry(
    SolarTelemetry a,
    SolarTelemetry b,
    double t,
    DateTime tsUtc,
  ) {
    final k = t.clamp(0.0, 1.0);
    double lerp(double x, double y) => x + (y - x) * k;
    return a.copyWith(
      solarVoltage: lerp(a.solarVoltage, b.solarVoltage),
      solarCurrent: lerp(a.solarCurrent, b.solarCurrent),
      solarPower: lerp(a.solarPower, b.solarPower),
      batteryVoltage: lerp(a.batteryVoltage, b.batteryVoltage),
      gridVoltage: lerp(a.gridVoltage, b.gridVoltage),
      gridCurrent: lerp(a.gridCurrent, b.gridCurrent),
      gridPower: lerp(a.gridPower, b.gridPower),
      gridFrequency: lerp(a.gridFrequency, b.gridFrequency),
      createdAt: tsUtc,
      solarValid: (a.solarValid != false) && (b.solarValid != false),
      gridValid: (a.gridValid != false) && (b.gridValid != false),
      gridAvailable: k < 0.5 ? a.gridAvailable : b.gridAvailable,
    );
  }
}
