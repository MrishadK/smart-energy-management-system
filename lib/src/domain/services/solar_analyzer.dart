import 'dart:math' as math;

import '../models/measurement_quality.dart';
import '../models/solar_telemetry.dart';
import 'solar_position.dart';

enum SolarCondition {
  normalProducing,
  noSunlight,
  nightStandby,
  mpptThrottledBatteryFull,
  suspectedShadingOrCloud,
  possibleSensorFault,
  sensorUnavailable,
}

class SolarPerformanceReport {
  final SolarCondition condition;
  final double? currentWatts; // null when sensor unavailable! Never forced to 0
  final double ratedWatts;
  final double capacityRatio; // 0..1 of rated Wp
  final double
  expectedClearSkyWatts; // Scientifically modeled POA expected W (0 at night)
  final double?
  performanceRatioPct; // actual/expected %, null if night or expected too small or sensor invalid
  final double dailyEnergyKwh;
  final double equivalentFullSunHours;
  final double dailyPeakWatts;
  final double? vsYesterdayPercent;
  final double solarElevationDeg;
  final double solarAzimuthDeg;
  final DateTime? sunriseIst;
  final DateTime? sunsetIst;
  final Duration remainingDaylight;
  final MeasurementQuality measurementQuality;
  final bool isNighttime;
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
    this.performanceRatioPct,
    required this.dailyEnergyKwh,
    required this.equivalentFullSunHours,
    required this.dailyPeakWatts,
    this.vsYesterdayPercent,
    this.solarElevationDeg = 0.0,
    this.solarAzimuthDeg = 180.0,
    this.sunriseIst,
    this.sunsetIst,
    this.remainingDaylight = Duration.zero,
    this.measurementQuality = MeasurementQuality.valid,
    this.isNighttime = false,
    required this.headline,
    required this.detail,
    required this.isWarning,
    required this.isConfirmedFault,
  });

  double get displayCurrentWattsOrZero => currentWatts ?? 0.0;
}

/// Performance analyzer for the 2x180W series array (360Wp) paired with
/// Ashapower NOVA-40 MPPT controller & 12V 100Ah lead-acid battery.
class SolarAnalyzer {
  const SolarAnalyzer._();

  /// Scientifically computes expected PV power (W) at [instant] using NOAA
  /// solar position, POA irradiance transposition, NOCT thermal derating,
  /// and system losses. Guarantees EXACTLY 0.0 W when solar elevation <= 0°.
  static double expectedSolarWattsAt({
    required DateTime instant,
    SolarSiteConfig site = const SolarSiteConfig(),
    double? ghiWm2,
    double? dniWm2,
    double? dhiWm2,
    double? gtiWm2,
    int? cloudCoverPct,
    double? ambientTempC,
  }) {
    final astro = SolarPositionCalculator.calculate(
      instant.toUtc(),
      site: site,
    );
    if (astro.isNighttime) return 0.0;
    final plane = SolarPositionCalculator.estimatePlaneIrradiance(
      astro: astro,
      site: site,
      ghiWm2: ghiWm2,
      dniWm2: dniWm2,
      dhiWm2: dhiWm2,
      gtiWm2: gtiWm2,
      cloudCoverPct: cloudCoverPct,
      ambientTempC: ambientTempC,
    );
    return (site.ratedCapacityWp *
            (plane.poaWm2 / 1000.0) *
            (1.0 - site.systemLossesFraction) *
            plane.tempDeratingFactor)
        .clamp(0.0, site.ratedCapacityWp * 1.15);
  }

  /// Backward-compatible wrapper that strictly clamps to 0.0 when night or low elevation.
  static double expectedClearSkyWatts({
    required double sunProgress,
    required bool isNight,
    required BatteryConfig config,
    double? solarElevationDeg,
    DateTime? instantUtc,
    SolarSiteConfig? site,
  }) {
    if (isNight) return 0.0;
    if (solarElevationDeg != null && solarElevationDeg <= 0.0) return 0.0;
    if (instantUtc != null) {
      return expectedSolarWattsAt(
        instant: instantUtc,
        site: (site ?? const SolarSiteConfig()).copyWith(
          ratedCapacityWp: config.ratedSolarWp,
        ),
      );
    }
    if (sunProgress <= 0.0 || sunProgress >= 1.0) return 0.0;
    final elevationFactor = math.pow(
      math.sin(math.pi * sunProgress).clamp(0.0, 1.0),
      1.15,
    );
    return (config.ratedSolarWp * 0.86 * elevationFactor).toDouble();
  }

  static bool isNoSunlight({
    required SolarTelemetry telemetry,
    required bool isNight,
  }) {
    if (isNight) return true;
    if (!telemetry.hasSolarVoltage) return false;
    return telemetry.solarVoltage < SolarTelemetry.solarDisplayThreshold;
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
    int? cloudCoverPct,
    String? weatherLabel,
    bool isHeavyCloudOrRain = false,
    double cloudTransmittance = 1.0,
    double? shortwaveRadiationWm2,
    double? directNormalIrradianceWm2,
    double? diffuseRadiationWm2,
    double? globalTiltedIrradianceWm2,
    double? ambientTempC,
    AstronomicalSolarState? astroState,
    SolarSiteConfig? siteConfig,
    DateTime? atInstant,
    bool isTelemetryStale = false,
  }) {
    final site = (siteConfig ?? const SolarSiteConfig()).copyWith(
      ratedCapacityWp: config.ratedSolarWp,
    );
    final astro =
        astroState ??
        SolarPositionCalculator.calculate(
          (atInstant ?? current.createdAt ?? DateTime.now()).toUtc(),
          site: site,
        );
    final tzDur = Duration(minutes: site.timezoneOffsetMinutes);
    final sunriseIst = astro.sunriseUtc.add(tzDur);
    final sunsetIst = astro.sunsetUtc.add(tzDur);

    final ratedWp = math.max(50.0, config.ratedSolarWp);
    final night = isNight || astro.isNighttime;

    // Crucial: When elevation <= 0, expected power MUST be exactly 0 W!
    final double expectedWatts;
    if (night) {
      expectedWatts = 0.0;
    } else {
      final plane = SolarPositionCalculator.estimatePlaneIrradiance(
        astro: astro,
        site: site,
        ghiWm2: shortwaveRadiationWm2,
        dniWm2: directNormalIrradianceWm2,
        dhiWm2: diffuseRadiationWm2,
        gtiWm2: globalTiltedIrradianceWm2,
        cloudCoverPct: cloudCoverPct,
        ambientTempC: ambientTempC,
      );
      expectedWatts =
          (ratedWp *
                  (plane.poaWm2 / 1000.0) *
                  (1.0 - site.systemLossesFraction) *
                  plane.tempDeratingFactor)
              .clamp(0.0, ratedWp * 1.15);
    }

    final kwPeak = ratedWp / 1000.0;
    final sunHours = kwPeak > 0 ? dailySolarKwh / kwPeak : 0.0;
    final vsYesterday = (yesterdaySolarKwh != null && yesterdaySolarKwh > 0.05)
        ? ((dailySolarKwh - yesterdaySolarKwh) / yesterdaySolarKwh) * 100.0
        : null;

    final quality = current.solarPowerQuality(
      isStale: isTelemetryStale,
      isDaylight: !night,
    );

    final double? measuredWatts = quality.isUsable
        ? (current.hasSolarCurrent ? current.displaySolarPower : null)
        : null;

    // 1. NIGHTTIME BEHAVIOUR (elevation <= 0):
    // Expected is strictly 0 W, disable efficiency/low-production warnings,
    // NEVER compute performance loss against nonexistent expected production,
    // while keeping measured reading honest (Unavailable if missing!).
    if (night) {
      final double? nightWatts =
          current.hasSolarCurrent && current.hasSolarVoltage
          ? current.displaySolarPower
          : (current.hasSolarVoltage && current.solarVoltage < 5.0
                ? 0.0
                : null);
      final vText = current.hasSolarVoltage
          ? '${current.solarVoltage.toStringAsFixed(1)} V PV'
          : 'PV sensor idle/unavailable';
      return SolarPerformanceReport(
        condition: SolarCondition.nightStandby,
        currentWatts: nightWatts,
        ratedWatts: ratedWp,
        capacityRatio: 0.0,
        expectedClearSkyWatts: 0.0,
        performanceRatioPct: null,
        dailyEnergyKwh: dailySolarKwh,
        equivalentFullSunHours: sunHours,
        dailyPeakWatts: dailyPeakWatts,
        vsYesterdayPercent: vsYesterday,
        solarElevationDeg: astro.elevationDeg,
        solarAzimuthDeg: astro.azimuthDeg,
        sunriseIst: sunriseIst,
        sunsetIst: sunsetIst,
        remainingDaylight: Duration.zero,
        measurementQuality: nightWatts == null
            ? MeasurementQuality.unavailable
            : quality,
        isNighttime: true,
        headline: 'Nighttime — No solar production expected',
        detail:
            'Sun elevation ${astro.elevationDeg.toStringAsFixed(1)}° in ${site.locationName} · $vText.',
        isWarning: false,
        isConfirmedFault: false,
      );
    }

    // 2. DAYTIME UNAVAILABLE SENSOR (never force invalid/missing readings to 0)
    if (quality == MeasurementQuality.unavailable || measuredWatts == null) {
      return SolarPerformanceReport(
        condition: SolarCondition.sensorUnavailable,
        currentWatts: null,
        ratedWatts: ratedWp,
        capacityRatio: 0.0,
        expectedClearSkyWatts: expectedWatts,
        performanceRatioPct: null,
        dailyEnergyKwh: dailySolarKwh,
        equivalentFullSunHours: sunHours,
        dailyPeakWatts: dailyPeakWatts,
        vsYesterdayPercent: vsYesterday,
        solarElevationDeg: astro.elevationDeg,
        solarAzimuthDeg: astro.azimuthDeg,
        sunriseIst: sunriseIst,
        sunsetIst: sunsetIst,
        remainingDaylight: astro.remainingDaylight,
        measurementQuality: MeasurementQuality.unavailable,
        isNighttime: false,
        headline: 'Solar measurement unavailable',
        detail: SensorFaultTranslator.explainFaultCode(
          current.v6Diagnostics?.currentFault ??
              current.v6Diagnostics?.solarFault,
          sensorName: 'Solar PV sensor',
          isDaylight: true,
        ),
        isWarning: false,
        isConfirmedFault: false,
      );
    }

    // 3. Impossible V/I fault
    if (current.solarVoltage < 5.0 && current.solarCurrent > 2.0) {
      return SolarPerformanceReport(
        condition: SolarCondition.possibleSensorFault,
        currentWatts: null,
        ratedWatts: ratedWp,
        capacityRatio: 0.0,
        expectedClearSkyWatts: expectedWatts,
        performanceRatioPct: null,
        dailyEnergyKwh: dailySolarKwh,
        equivalentFullSunHours: sunHours,
        dailyPeakWatts: dailyPeakWatts,
        vsYesterdayPercent: vsYesterday,
        solarElevationDeg: astro.elevationDeg,
        solarAzimuthDeg: astro.azimuthDeg,
        sunriseIst: sunriseIst,
        sunsetIst: sunsetIst,
        remainingDaylight: astro.remainingDaylight,
        measurementQuality: MeasurementQuality.unavailable,
        isNighttime: false,
        headline: 'ACS712 / voltage inconsistency',
        detail:
            'Current reads ${current.solarCurrent.toStringAsFixed(2)} A while PV voltage is ${current.solarVoltage.toStringAsFixed(1)} V. Check ACS712 midpoint offset.',
        isWarning: true,
        isConfirmedFault: true,
      );
    }

    final watts = measuredWatts;
    final ratio = (watts / ratedWp).clamp(0.0, 1.2);
    // Calculate performance against expected ONLY when expected > 35 W and sensor adequate
    final double? perfPct = (expectedWatts >= 35.0 && quality.isUsable)
        ? ((watts / expectedWatts) * 100.0).clamp(0.0, 160.0)
        : null;

    // 4. Low daylight irradiance / sunrise-sunset horizon
    if (current.hasSolarVoltage &&
        current.solarVoltage < SolarTelemetry.solarDisplayThreshold) {
      final weatherDesc = isHeavyCloudOrRain && weatherLabel != null
          ? '$weatherLabel (${cloudCoverPct ?? 0}% cloud)'
          : astro.elevationDeg < 10.0
          ? 'Low sun elevation (${astro.elevationDeg.toStringAsFixed(1)}°)'
          : (weatherLabel ?? 'Low array voltage');
      return SolarPerformanceReport(
        condition: SolarCondition.noSunlight,
        currentWatts: 0.0,
        ratedWatts: ratedWp,
        capacityRatio: 0.0,
        expectedClearSkyWatts: expectedWatts,
        performanceRatioPct: perfPct,
        dailyEnergyKwh: dailySolarKwh,
        equivalentFullSunHours: sunHours,
        dailyPeakWatts: dailyPeakWatts,
        vsYesterdayPercent: vsYesterday,
        solarElevationDeg: astro.elevationDeg,
        solarAzimuthDeg: astro.azimuthDeg,
        sunriseIst: sunriseIst,
        sunsetIst: sunsetIst,
        remainingDaylight: astro.remainingDaylight,
        measurementQuality: quality,
        isNighttime: false,
        headline: 'Low Sunlight / Dawn–Dusk',
        detail:
            '$weatherDesc in ${site.locationName} · Array voltage ${current.solarVoltage.toStringAsFixed(1)} V (<10 V threshold).',
        isWarning: false,
        isConfirmedFault: false,
      );
    }

    // 5. NOVA-40 MPPT absorption / float throttling when battery is full!
    // Low solar production does NOT indicate defective panels when battery is ~full.
    final bool batteryNearFull =
        current.batteryVoltageValid &&
        (current.batteryVoltage >= 13.7 ||
            (current.batteryVoltage >= 13.45 &&
                current.solarVoltage >= config.solarVmp * 0.85));
    if (batteryNearFull &&
        expectedWatts > 40.0 &&
        watts < expectedWatts * 0.55) {
      return SolarPerformanceReport(
        condition: SolarCondition.mpptThrottledBatteryFull,
        currentWatts: watts,
        ratedWatts: ratedWp,
        capacityRatio: ratio,
        expectedClearSkyWatts: expectedWatts,
        performanceRatioPct: perfPct,
        dailyEnergyKwh: dailySolarKwh,
        equivalentFullSunHours: sunHours,
        dailyPeakWatts: dailyPeakWatts,
        vsYesterdayPercent: vsYesterday,
        solarElevationDeg: astro.elevationDeg,
        solarAzimuthDeg: astro.azimuthDeg,
        sunriseIst: sunriseIst,
        sunsetIst: sunsetIst,
        remainingDaylight: astro.remainingDaylight,
        measurementQuality: quality,
        isNighttime: false,
        headline: 'Battery Full — MPPT Curtailed',
        detail:
            'Battery at ${current.batteryVoltage.toStringAsFixed(2)} V (absorption/float). Ashapower NOVA-40 is intentionally limiting PV harvest; panels are healthy.',
        isWarning: false,
        isConfirmedFault: false,
      );
    }

    // 6. Daytime cloud/shading deficit check (only when expected >= 80 W)
    var recentPeakW = 0.0;
    if (recentHistory != null && recentHistory.length >= 4) {
      for (final r in recentHistory) {
        if (r.solarValid != false && r.displaySolarPower > recentPeakW) {
          recentPeakW = r.displaySolarPower;
        }
      }
    }
    final suddenDrop = recentPeakW > 120.0 && watts < recentPeakW * 0.30;
    final significantDeficit =
        expectedWatts >= 80.0 &&
        watts < expectedWatts * 0.30 &&
        (!current.batteryVoltageValid || current.batteryVoltage < 13.4);

    if (suddenDrop || significantDeficit) {
      return SolarPerformanceReport(
        condition: SolarCondition.suspectedShadingOrCloud,
        currentWatts: watts,
        ratedWatts: ratedWp,
        capacityRatio: ratio,
        expectedClearSkyWatts: expectedWatts,
        performanceRatioPct: perfPct,
        dailyEnergyKwh: dailySolarKwh,
        equivalentFullSunHours: sunHours,
        dailyPeakWatts: dailyPeakWatts,
        vsYesterdayPercent: vsYesterday,
        solarElevationDeg: astro.elevationDeg,
        solarAzimuthDeg: astro.azimuthDeg,
        sunriseIst: sunriseIst,
        sunsetIst: sunsetIst,
        remainingDaylight: astro.remainingDaylight,
        measurementQuality: quality,
        isNighttime: false,
        headline: suddenDrop
            ? 'Sudden cloud / shading drop'
            : 'Below modeled irradiance',
        detail:
            'Measured ${watts.toStringAsFixed(0)} W vs ${expectedWatts.toStringAsFixed(0)} W modeled (${cloudCoverPct ?? 0}% cloud). Likely passing cloud or partial shading.',
        isWarning: true,
        isConfirmedFault: false,
      );
    }

    return SolarPerformanceReport(
      condition: SolarCondition.normalProducing,
      currentWatts: watts,
      ratedWatts: ratedWp,
      capacityRatio: ratio,
      expectedClearSkyWatts: expectedWatts,
      performanceRatioPct: perfPct,
      dailyEnergyKwh: dailySolarKwh,
      equivalentFullSunHours: sunHours,
      dailyPeakWatts: dailyPeakWatts,
      vsYesterdayPercent: vsYesterday,
      solarElevationDeg: astro.elevationDeg,
      solarAzimuthDeg: astro.azimuthDeg,
      sunriseIst: sunriseIst,
      sunsetIst: sunsetIst,
      remainingDaylight: astro.remainingDaylight,
      measurementQuality: quality,
      isNighttime: false,
      headline: watts > 15.0
          ? 'Healthy MPPT harvest'
          : 'Low irradiance harvest',
      detail:
          '${current.displaySolarVoltage.toStringAsFixed(1)} V · ${current.displaySolarCurrent.toStringAsFixed(2)} A'
          '${perfPct != null ? ' · ${perfPct.round()}% of expected' : ''}',
      isWarning: false,
      isConfirmedFault: false,
    );
  }
}
