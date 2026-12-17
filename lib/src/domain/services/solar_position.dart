import 'dart:math' as math;

/// Configurable PV installation site & electrical loss parameters.
/// Defaults match Nooradi, Malappuram, Kerala (Asia/Kolkata, 2 x 180 Wp panels,
/// Ashapower NOVA-40 MPPT, 12V 100Ah lead-acid).
class SolarSiteConfig {
  final String locationName;
  final double latitude;
  final double longitude;
  final int timezoneOffsetMinutes; // 330 = Asia/Kolkata (UTC+05:30)
  final double ratedCapacityWp; // 360 Wp
  final double? panelTiltDegrees; // null = unverified / not assumed
  final double? panelAzimuthDegrees; // 180 = South; null = unverified
  final double systemLossesFraction; // 0.14 = 14% losses
  final double tempCoeffPerC; // -0.0040 / °C
  final double noctC; // 45.0 °C
  final double groundAlbedo; // 0.20

  const SolarSiteConfig({
    this.locationName = 'Nooradi, Malappuram, Kerala',
    this.latitude = 11.0510,
    this.longitude = 76.0711,
    this.timezoneOffsetMinutes = 330,
    this.ratedCapacityWp = 360.0,
    this.panelTiltDegrees,
    this.panelAzimuthDegrees,
    this.systemLossesFraction = 0.14,
    this.tempCoeffPerC = -0.0040,
    this.noctC = 45.0,
    this.groundAlbedo = 0.20,
  });

  bool get hasVerifiedOrientation =>
      panelTiltDegrees != null && panelAzimuthDegrees != null;

  SolarSiteConfig copyWith({
    String? locationName,
    double? latitude,
    double? longitude,
    int? timezoneOffsetMinutes,
    double? ratedCapacityWp,
    double? panelTiltDegrees,
    bool clearTilt = false,
    double? panelAzimuthDegrees,
    bool clearAzimuth = false,
    double? systemLossesFraction,
    double? tempCoeffPerC,
  }) {
    return SolarSiteConfig(
      locationName: locationName ?? this.locationName,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      timezoneOffsetMinutes:
          timezoneOffsetMinutes ?? this.timezoneOffsetMinutes,
      ratedCapacityWp: ratedCapacityWp ?? this.ratedCapacityWp,
      panelTiltDegrees: clearTilt
          ? null
          : (panelTiltDegrees ?? this.panelTiltDegrees),
      panelAzimuthDegrees: clearAzimuth
          ? null
          : (panelAzimuthDegrees ?? this.panelAzimuthDegrees),
      systemLossesFraction: systemLossesFraction ?? this.systemLossesFraction,
      tempCoeffPerC: tempCoeffPerC ?? this.tempCoeffPerC,
      noctC: noctC,
      groundAlbedo: groundAlbedo,
    );
  }
}

/// Complete astronomical state of the sun at a specific UTC instant & site.
class AstronomicalSolarState {
  final DateTime instantUtc;
  final DateTime siteLocalWallClock; // Unshifted nominal site clock components
  final double elevationDeg;
  final double zenithDeg;
  final double azimuthDeg;
  final double declinationDeg;
  final double equationOfTimeMin;
  final double localSolarTimeHours;
  final DateTime sunriseUtc;
  final DateTime sunsetUtc;
  final DateTime solarNoonUtc;
  final Duration daylightDuration;
  final Duration remainingDaylight;

  const AstronomicalSolarState({
    required this.instantUtc,
    required this.siteLocalWallClock,
    required this.elevationDeg,
    required this.zenithDeg,
    required this.azimuthDeg,
    required this.declinationDeg,
    required this.equationOfTimeMin,
    required this.localSolarTimeHours,
    required this.sunriseUtc,
    required this.sunsetUtc,
    required this.solarNoonUtc,
    required this.daylightDuration,
    required this.remainingDaylight,
  });

  /// Strictly enforces nighttime whenever sun center/refraction elevation <= 0°.
  bool get isNighttime => elevationDeg <= 0.0;
  bool get isDaylight => elevationDeg > 0.0;

  double get sinElevation =>
      math.sin(elevationDeg.clamp(-90.0, 90.0) * math.pi / 180.0);
}

/// NOAA/Spencer pure-Dart astronomical solar calculator using explicit site
/// timezone offset (never relies on device OS timezone).
class SolarPositionCalculator {
  const SolarPositionCalculator._();

  static const double _deg2rad = math.pi / 180.0;
  static const double _rad2deg = 180.0 / math.pi;

  static AstronomicalSolarState calculate(
    DateTime instant, {
    required SolarSiteConfig site,
  }) {
    final utc = instant.toUtc();
    final siteLocal = utc.add(Duration(minutes: site.timezoneOffsetMinutes));
    // Construct nominal wall-clock DateTime in UTC container for safe arithmetic
    final localMidnightUtc = DateTime.utc(
      siteLocal.year,
      siteLocal.month,
      siteLocal.day,
    );

    final jd = _toJulianDay(utc);
    final t = (jd - 2451545.0) / 36525.0;

    final geom = _solarGeometry(t);
    final eqTimeMin = geom.eqTimeMin;
    final declRad = geom.declRad;
    final declDeg = declRad * _rad2deg;

    final minutesPastMidnight =
        siteLocal.hour * 60.0 + siteLocal.minute + siteLocal.second / 60.0;

    // True solar time in minutes [0, 1440)
    var trueSolarTimeMin =
        (minutesPastMidnight +
            eqTimeMin +
            4.0 * site.longitude -
            site.timezoneOffsetMinutes) %
        1440.0;
    if (trueSolarTimeMin < 0) trueSolarTimeMin += 1440.0;

    // Hour angle [-180, +180)
    var hourAngleDeg = trueSolarTimeMin / 4.0 - 180.0;
    if (trueSolarTimeMin / 4.0 < 0) {
      hourAngleDeg = trueSolarTimeMin / 4.0 + 180.0;
    }
    final haRad = hourAngleDeg * _deg2rad;
    final latRad = site.latitude * _deg2rad;

    final cosZenith =
        (math.sin(latRad) * math.sin(declRad) +
                math.cos(latRad) * math.cos(declRad) * math.cos(haRad))
            .clamp(-1.0, 1.0);
    final zenithDeg = math.acos(cosZenith) * _rad2deg;
    final rawElevDeg = 90.0 - zenithDeg;

    // Atmospheric refraction correction only near/above geometric horizon
    final refractionDeg = _atmosphericRefractionDeg(rawElevDeg);
    final elevationDeg = rawElevDeg + refractionDeg;
    final apparentZenithDeg = (90.0 - elevationDeg).clamp(0.0, 180.0);

    // Solar azimuth clockwise from North (0=N, 90=E, 180=S, 270=W)
    final zenithRad = zenithDeg * _deg2rad;
    double azimuthDeg;
    final denom = math.cos(latRad) * math.sin(zenithRad);
    if (denom.abs() < 1e-6) {
      azimuthDeg = 180.0;
    } else {
      final cosAz = ((math.sin(latRad) * cosZenith - math.sin(declRad)) / denom)
          .clamp(-1.0, 1.0);
      final az = math.acos(cosAz) * _rad2deg;
      azimuthDeg = hourAngleDeg > 0
          ? (az + 180.0) % 360.0
          : (540.0 - az) % 360.0;
    }

    // Sunrise, solar noon, and sunset for the site's local calendar date
    final noonJd = _toJulianDay(
      localMidnightUtc
          .add(const Duration(hours: 12))
          .subtract(Duration(minutes: site.timezoneOffsetMinutes)),
    );
    final noonT = (noonJd - 2451545.0) / 36525.0;
    final noonGeom = _solarGeometry(noonT);
    final solarNoonMinLocal =
        720.0 -
        4.0 * site.longitude -
        noonGeom.eqTimeMin +
        site.timezoneOffsetMinutes;

    // Standard NOAA zenith for sunrise/sunset: 90.833 deg (refraction + solar disc)
    final cosHaSunrise =
        (math.cos(90.833 * _deg2rad) /
                    (math.cos(latRad) * math.cos(noonGeom.declRad)) -
                math.tan(latRad) * math.tan(noonGeom.declRad))
            .clamp(-1.0, 1.0);
    final haSunriseDeg = math.acos(cosHaSunrise) * _rad2deg;
    final sunriseMinLocal = solarNoonMinLocal - haSunriseDeg * 4.0;
    final sunsetMinLocal = solarNoonMinLocal + haSunriseDeg * 4.0;

    final sunriseUtc = localMidnightUtc
        .add(Duration(seconds: (sunriseMinLocal * 60.0).round()))
        .subtract(Duration(minutes: site.timezoneOffsetMinutes));
    final sunsetUtc = localMidnightUtc
        .add(Duration(seconds: (sunsetMinLocal * 60.0).round()))
        .subtract(Duration(minutes: site.timezoneOffsetMinutes));
    final solarNoonUtc = localMidnightUtc
        .add(Duration(seconds: (solarNoonMinLocal * 60.0).round()))
        .subtract(Duration(minutes: site.timezoneOffsetMinutes));

    final daylightDuration = sunsetUtc.difference(sunriseUtc);
    final Duration remainingDaylight;
    if (elevationDeg <= 0.0 || !utc.isBefore(sunsetUtc)) {
      remainingDaylight = Duration.zero;
    } else if (utc.isBefore(sunriseUtc)) {
      remainingDaylight = daylightDuration;
    } else {
      remainingDaylight = sunsetUtc.difference(utc);
    }

    return AstronomicalSolarState(
      instantUtc: utc,
      siteLocalWallClock: DateTime(
        siteLocal.year,
        siteLocal.month,
        siteLocal.day,
        siteLocal.hour,
        siteLocal.minute,
        siteLocal.second,
      ),
      elevationDeg: elevationDeg,
      zenithDeg: apparentZenithDeg,
      azimuthDeg: azimuthDeg,
      declinationDeg: declDeg,
      equationOfTimeMin: eqTimeMin,
      localSolarTimeHours: trueSolarTimeMin / 60.0,
      sunriseUtc: sunriseUtc,
      sunsetUtc: sunsetUtc,
      solarNoonUtc: solarNoonUtc,
      daylightDuration: daylightDuration,
      remainingDaylight: remainingDaylight,
    );
  }

  /// Incidence cosine `cos(theta_i)` onto a tilted plane `(tiltDeg, panelAzimuthDeg)`.
  static double incidenceCosine({
    required double solarZenithDeg,
    required double solarAzimuthDeg,
    required double panelTiltDeg,
    required double panelAzimuthDeg,
  }) {
    final z = solarZenithDeg * _deg2rad;
    final azS = solarAzimuthDeg * _deg2rad;
    final beta = panelTiltDeg * _deg2rad;
    final azP = panelAzimuthDeg * _deg2rad;

    final cosTheta =
        math.cos(z) * math.cos(beta) +
        math.sin(z) * math.sin(beta) * math.cos(azS - azP);
    return math.max(0.0, cosTheta);
  }

  /// Computes Plane-of-Array (POA) irradiance in W/m² and cell temperature factor.
  ///
  /// When [ghiWm2] (Open-Meteo `shortwave_radiation`) is present, it ALREADY
  /// contains cloud attenuation — NEVER apply an extra cloud multiplier on top.
  static ({
    double poaWm2,
    double ghiWm2,
    double dniWm2,
    double dhiWm2,
    double clearSkyGhiWm2,
    double? cellTempC,
    double tempDeratingFactor,
    bool usedForecastIrradiance,
    bool usedTiltedPlane,
  })
  estimatePlaneIrradiance({
    required AstronomicalSolarState astro,
    required SolarSiteConfig site,
    double? ghiWm2,
    double? dniWm2,
    double? dhiWm2,
    double? gtiWm2,
    int? cloudCoverPct,
    double? ambientTempC,
  }) {
    if (astro.isNighttime) {
      return (
        poaWm2: 0.0,
        ghiWm2: 0.0,
        dniWm2: 0.0,
        dhiWm2: 0.0,
        clearSkyGhiWm2: 0.0,
        cellTempC: ambientTempC,
        tempDeratingFactor: 1.0,
        usedForecastIrradiance: ghiWm2 != null || gtiWm2 != null,
        usedTiltedPlane: site.hasVerifiedOrientation,
      );
    }

    final sinEl = math.max(0.02, astro.sinElevation);
    // Kasten-Young air mass for clear-sky baseline
    final elDeg = astro.elevationDeg.clamp(0.1, 90.0);
    final am = 1.0 / (sinEl + 0.50572 * math.pow(elDeg + 6.07995, -1.6364));
    // Extraterrestrial normal & horizontal irradiance (~1367 W/m²)
    final dayOfYear = _dayOfYear(astro.instantUtc);
    final gon =
        1367.0 * (1.0 + 0.033 * math.cos(2 * math.pi * dayOfYear / 365.0));
    final goh = math.max(0.0, gon * sinEl);
    // Meinel/Ineichen-style tropical clear-sky global horizontal estimate
    final clearSkyDni = gon * math.pow(0.7, math.pow(am, 0.678));
    final clearSkyDhi = 0.10 * goh;
    final clearSkyGhi = math.max(0.0, clearSkyDni * sinEl + clearSkyDhi);

    // Determine horizontal components WITHOUT double-counting clouds!
    double effectiveGhi;
    double effectiveDni;
    double effectiveDhi;
    final hasMeasuredOrForecastRad =
        ghiWm2 != null || (dniWm2 != null && dhiWm2 != null) || gtiWm2 != null;

    if (ghiWm2 != null || dniWm2 != null || dhiWm2 != null) {
      effectiveGhi = math.max(0.0, ghiWm2 ?? (clearSkyGhi));
      if (dniWm2 != null && dhiWm2 != null) {
        effectiveDni = math.max(0.0, dniWm2);
        effectiveDhi = math.max(0.0, dhiWm2);
        if (ghiWm2 == null) {
          effectiveGhi = effectiveDni * sinEl + effectiveDhi;
        }
      } else {
        // Erbs diffuse fraction decomposition when only GHI is provided
        final kt = goh > 10.0 ? (effectiveGhi / goh).clamp(0.0, 1.0) : 0.0;
        final double kd;
        if (kt <= 0.22) {
          kd = 1.0 - 0.09 * kt;
        } else if (kt <= 0.80) {
          kd =
              0.9511 -
              0.1604 * kt +
              4.388 * kt * kt -
              16.638 * kt * kt * kt +
              12.336 * kt * kt * kt * kt;
        } else {
          kd = 0.165;
        }
        effectiveDhi = effectiveGhi * kd;
        effectiveDni = ((effectiveGhi - effectiveDhi) / sinEl).clamp(0.0, gon);
      }
    } else {
      // Missing Open-Meteo radiation fallback: derive from clear-sky * cloud transmittance
      final cloud = (cloudCoverPct ?? 0).clamp(0, 100) / 100.0;
      final cloudFactor = (1.0 - 0.75 * math.pow(cloud, 3.0)).clamp(0.18, 1.0);
      effectiveGhi = clearSkyGhi * cloudFactor;
      effectiveDhi =
          clearSkyDhi * (0.4 + 0.6 * cloud) + effectiveGhi * 0.12 * cloud;
      effectiveDni = ((effectiveGhi - effectiveDhi) / sinEl).clamp(
        0.0,
        clearSkyDni,
      );
    }

    double poa;
    final usedTilted = site.hasVerifiedOrientation;
    if (usedTilted) {
      if (gtiWm2 != null && gtiWm2 >= 0) {
        poa = gtiWm2;
      } else {
        final tilt = site.panelTiltDegrees!.clamp(0.0, 90.0);
        final az = site.panelAzimuthDegrees!;
        final cosThetaI = incidenceCosine(
          solarZenithDeg: astro.zenithDeg,
          solarAzimuthDeg: astro.azimuthDeg,
          panelTiltDeg: tilt,
          panelAzimuthDeg: az,
        );
        final betaRad = tilt * _deg2rad;
        final beamPoa = effectiveDni * cosThetaI;
        // Isotropic + sky diffuse + ground reflected albedo
        final skyViewFactor = (1.0 + math.cos(betaRad)) * 0.5;
        final groundViewFactor = (1.0 - math.cos(betaRad)) * 0.5;
        final diffPoa = effectiveDhi * skyViewFactor;
        final reflPoa = effectiveGhi * site.groundAlbedo * groundViewFactor;
        poa = math.max(0.0, beamPoa + diffPoa + reflPoa);
      }
    } else {
      // Orientation unverified -> do not assume fixed tilt; evaluate horizontal GHI directly
      poa = effectiveGhi;
    }

    double? cellTempC;
    var tempFactor = 1.0;
    if (ambientTempC != null && ambientTempC.isFinite) {
      cellTempC = ambientTempC + ((site.noctC - 20.0) / 800.0) * poa;
      tempFactor = (1.0 + site.tempCoeffPerC * (cellTempC - 25.0)).clamp(
        0.65,
        1.08,
      );
    }

    return (
      poaWm2: poa,
      ghiWm2: effectiveGhi,
      dniWm2: effectiveDni,
      dhiWm2: effectiveDhi,
      clearSkyGhiWm2: clearSkyGhi,
      cellTempC: cellTempC,
      tempDeratingFactor: tempFactor,
      usedForecastIrradiance: hasMeasuredOrForecastRad,
      usedTiltedPlane: usedTilted,
    );
  }

  static double _toJulianDay(DateTime utc) {
    var y = utc.year;
    var m = utc.month;
    if (m <= 2) {
      y -= 1;
      m += 12;
    }
    final a = (y / 100).floor();
    final b = 2 - a + (a / 4).floor();
    final dayFrac = (utc.hour + utc.minute / 60.0 + utc.second / 3600.0) / 24.0;
    return (365.25 * (y + 4716)).floor() +
        (30.6001 * (m + 1)).floor() +
        utc.day +
        dayFrac +
        b -
        1524.5;
  }

  static ({double eqTimeMin, double declRad}) _solarGeometry(double t) {
    final l0 = (280.46646 + t * (36000.76983 + t * 0.0003032)) % 360.0;
    final m = 357.52911 + t * (35999.05029 - 0.0001537 * t);
    final e = 0.016708634 - t * (0.000042037 + 0.0000001267 * t);
    final mRad = m * _deg2rad;
    final c =
        math.sin(mRad) * (1.914602 - t * (0.004817 + 0.000014 * t)) +
        math.sin(2 * mRad) * (0.019993 - 0.000101 * t) +
        math.sin(3 * mRad) * 0.000289;
    final sunTrueLong = l0 + c;
    final omega = 125.04 - 1934.136 * t;
    final lambda = sunTrueLong - 0.00569 - 0.00478 * math.sin(omega * _deg2rad);
    final obliq0 =
        23.0 +
        (26.0 + (21.448 - t * (46.815 + t * (0.00059 - t * 0.001813))) / 60.0) /
            60.0;
    final obliqCorr = obliq0 + 0.00256 * math.cos(omega * _deg2rad);

    final declRad = math.asin(
      math.sin(obliqCorr * _deg2rad) * math.sin(lambda * _deg2rad),
    );
    final y = math.pow(math.tan((obliqCorr * 0.5) * _deg2rad), 2).toDouble();
    final l0Rad = l0 * _deg2rad;
    final eqTimeMin =
        4.0 *
        _rad2deg *
        (y * math.sin(2 * l0Rad) -
            2 * e * math.sin(mRad) +
            4 * e * y * math.sin(mRad) * math.cos(2 * l0Rad) -
            0.5 * y * y * math.sin(4 * l0Rad) -
            1.25 * e * e * math.sin(2 * mRad));
    return (eqTimeMin: eqTimeMin, declRad: declRad);
  }

  static double _atmosphericRefractionDeg(double rawElevDeg) {
    if (rawElevDeg > 85.0 || rawElevDeg <= -0.575) return 0.0;
    if (rawElevDeg > 5.0) {
      final te = math.tan(rawElevDeg * _deg2rad);
      return (58.1 / te - 0.07 / (te * te * te) + 0.000086 / math.pow(te, 5)) /
          3600.0;
    }
    if (rawElevDeg > -0.575) {
      final arcsec =
          1735.0 +
          rawElevDeg *
              (-518.2 +
                  rawElevDeg *
                      (103.4 + rawElevDeg * (-12.79 + rawElevDeg * 0.711)));
      return arcsec / 3600.0;
    }
    return 0.0;
  }

  static int _dayOfYear(DateTime utc) =>
      utc.difference(DateTime.utc(utc.year, 1, 1)).inDays + 1;
}
