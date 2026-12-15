import 'dart:math' as math;

import '../models/solar_telemetry.dart';

enum SolarCondition {
  normalProducing,
  nightStandby,
  mpptThrottledBatteryFull,
  suspectedShadingOrCloud,
  possibleSensorFault,
  sensorUnavailable,
}

class SolarPerformanceReport {
  final SolarCondition condition;
  final double currentWatts;
  final double ratedWatts;
  final double capacityRatio; // 0..1
  final double expectedClearSkyWatts;
  final double dailyEnergyKwh;
  final double equivalentFullSunHours;
  final double dailyPeakWatts;
  final double? vsYesterdayPercent;
  final String headline;
  final String detail;
  final bool isWarning;
  final bool isConfirmedFault;

  const SolarPerformanceReport({
    required this.condition,
    required this.currentWatts,
    required this.ratedWatts,
    required this.capacityRatio,
    required this.expectedClearSkyWatts,
    required this.dailyEnergyKwh,
    required this.equivalentFullSunHours,
    required this.dailyPeakWatts,
    this.vsYesterdayPercent,
    required this.headline,
    required this.detail,
    required this.isWarning,
    required this.isConfirmedFault,
  });
}

/// Performance analyzer for the 2×180W series array (360Wp, Vmp~40V, Voc~45V, Imp~9A)
/// paired with the Ashapower NOVA-40 MPPT controller.
class SolarAnalyzer {
  const SolarAnalyzer._();

  static double expectedClearSkyWatts({
    required double sunProgress,
    required bool isNight,
    required BatteryConfig config,
  }) {
    if (isNight || sunProgress <= 0.0 || sunProgress >= 1.0) return 0.0;
    // Smooth cosine/sine clear-sky solar elevation envelope (~85% derating for STC->NOCT)
    const thermalDerate = 0.85;
    final elevationFactor = math.pow(
      math.sin(math.pi * sunProgress).clamp(0.0, 1.0),
      1.15,
    );
    return (config.ratedSolarWp *
            config.panelTiltEfficiency *
            thermalDerate *
            elevationFactor)
        .toDouble();
  }

  static SolarPerformanceReport analyze({
    required SolarTelemetry current,
    required BatteryConfig config,
    required double sunProgress,
    required bool isNight,
    required double dailySolarKwh,
    required double dailyPeakWatts,
    double? yesterdaySolarKwh,
    List<SolarTelemetry>? recentHistory,
  }) {
    final ratedWp = math.max(50.0, config.ratedSolarWp);
    final clearSkyW = expectedClearSkyWatts(
      sunProgress: sunProgress,
      isNight: isNight,
      config: config,
    );
    final kwPeak = ratedWp / 1000.0;
    final sunHours = kwPeak > 0 ? dailySolarKwh / kwPeak : 0.0;
    final vsYesterday = (yesterdaySolarKwh != null && yesterdaySolarKwh > 0.05)
        ? ((dailySolarKwh - yesterdaySolarKwh) / yesterdaySolarKwh) * 100.0
        : null;

    if (current.solarValid == false) {
      return SolarPerformanceReport(
        condition: SolarCondition.sensorUnavailable,
        currentWatts: 0,
        ratedWatts: ratedWp,
        capacityRatio: 0,
        expectedClearSkyWatts: clearSkyW,
        dailyEnergyKwh: dailySolarKwh,
        equivalentFullSunHours: sunHours,
        dailyPeakWatts: dailyPeakWatts,
        vsYesterdayPercent: vsYesterday,
        headline: 'Solar telemetry unavailable',
        detail: 'No valid PV voltage/current readings in the active packet.',
        isWarning: true,
        isConfirmedFault: false,
      );
    }

    // Check impossible V/I sensor fault (e.g. ACS712 offset drift while PV V < 5V)
    if (current.solarVoltage < 5.0 && current.solarCurrent > 2.0) {
      return SolarPerformanceReport(
        condition: SolarCondition.possibleSensorFault,
        currentWatts: 0,
        ratedWatts: ratedWp,
        capacityRatio: 0,
        expectedClearSkyWatts: clearSkyW,
        dailyEnergyKwh: dailySolarKwh,
        equivalentFullSunHours: sunHours,
        dailyPeakWatts: dailyPeakWatts,
        vsYesterdayPercent: vsYesterday,
        headline: 'Potential ACS712 zero-offset drift',
        detail:
            'Current reads ${current.solarCurrent.toStringAsFixed(2)} A while PV voltage is ${current.solarVoltage.toStringAsFixed(1)} V. Check ACS712 offset calibration.',
        isWarning: true,
        isConfirmedFault: true,
      );
    }

    final watts = current.displaySolarPower;
    final ratio = (watts / ratedWp).clamp(0.0, 1.2);

    if (isNight || (sunProgress <= 0.03 || sunProgress >= 0.97) && watts < 2.0) {
      return SolarPerformanceReport(
        condition: SolarCondition.nightStandby,
        currentWatts: watts,
        ratedWatts: ratedWp,
        capacityRatio: ratio,
        expectedClearSkyWatts: 0,
        dailyEnergyKwh: dailySolarKwh,
        equivalentFullSunHours: sunHours,
        dailyPeakWatts: dailyPeakWatts,
        vsYesterdayPercent: vsYesterday,
        headline: 'Night standby',
        detail: 'Array idle outside daylight window.',
        isWarning: false,
        isConfirmedFault: false,
      );
    }

    // MPPT absorption/float limiting: PV voltage rises near Voc (~38-46V) with low current
    if (current.batteryVoltageValid &&
        current.batteryVoltage >= 13.7 &&
        current.solarVoltage >= config.solarVmp * 0.85 &&
        watts < clearSkyW * 0.45) {
      return SolarPerformanceReport(
        condition: SolarCondition.mpptThrottledBatteryFull,
        currentWatts: watts,
        ratedWatts: ratedWp,
        capacityRatio: ratio,
        expectedClearSkyWatts: clearSkyW,
        dailyEnergyKwh: dailySolarKwh,
        equivalentFullSunHours: sunHours,
        dailyPeakWatts: dailyPeakWatts,
        vsYesterdayPercent: vsYesterday,
        headline: 'MPPT absorption / float limit',
        detail:
            'Battery is near full (${current.batteryVoltage.toStringAsFixed(2)} V). NOVA-40 MPPT is intentionally limiting panel draw.',
        isWarning: false,
        isConfirmedFault: false,
      );
    }

    // Detect sudden generation drop relative to recent 10-minute rolling peak
    var recentPeakW = 0.0;
    if (recentHistory != null && recentHistory.length >= 4) {
      for (final r in recentHistory) {
        if (r.solarValid != false && r.displaySolarPower > recentPeakW) {
          recentPeakW = r.displaySolarPower;
        }
      }
    }

    final midDayWindow = sunProgress >= 0.22 && sunProgress <= 0.78;
    final suddenDrop = recentPeakW > 120.0 && watts < recentPeakW * 0.30;
    final lowMiddayYield = midDayWindow &&
        clearSkyW > 140.0 &&
        watts < clearSkyW * 0.20 &&
        current.batteryVoltage < 13.4;

    if (suddenDrop || lowMiddayYield) {
      return SolarPerformanceReport(
        condition: SolarCondition.suspectedShadingOrCloud,
        currentWatts: watts,
        ratedWatts: ratedWp,
        capacityRatio: ratio,
        expectedClearSkyWatts: clearSkyW,
        dailyEnergyKwh: dailySolarKwh,
        equivalentFullSunHours: sunHours,
        dailyPeakWatts: dailyPeakWatts,
        vsYesterdayPercent: vsYesterday,
        headline: suddenDrop
            ? 'Sudden solar output drop'
            : 'Below clear-sky irradiance estimate',
        detail:
            'Output (${watts.toStringAsFixed(0)} W) is well below clear-sky expectation (${clearSkyW.toStringAsFixed(0)} W). Likely cloud cover or partial shading; inspect panels if persistent on clear days.',
        isWarning: true,
        isConfirmedFault: false,
      );
    }

    return SolarPerformanceReport(
      condition: SolarCondition.normalProducing,
      currentWatts: watts,
      ratedWatts: ratedWp,
      capacityRatio: ratio,
      expectedClearSkyWatts: clearSkyW,
      dailyEnergyKwh: dailySolarKwh,
      equivalentFullSunHours: sunHours,
      dailyPeakWatts: dailyPeakWatts,
      vsYesterdayPercent: vsYesterday,
      headline: watts > 15.0 ? 'Healthy MPPT harvest' : 'Low irradiance harvest',
      detail:
          'Operating at ${current.displaySolarVoltage.toStringAsFixed(1)} V · ${current.displaySolarCurrent.toStringAsFixed(2)} A (${(ratio * 100).round()}% of ${ratedWp.round()} Wp).',
      isWarning: false,
      isConfirmedFault: false,
    );
  }
}
