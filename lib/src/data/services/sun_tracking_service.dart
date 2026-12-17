import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/services/solar_position.dart';
import '../providers/solar_site_provider.dart';

/// Fixed default coordinates for Nooradi, Malappuram, Kerala, India (IST UTC+5:30).
const double kNooradiLatitude = 11.0510;
const double kNooradiLongitude = 76.0711;
const String kNooradiLocationLabel = 'Nooradi, Malappuram, Kerala';
const Duration kIstOffset = Duration(hours: 5, minutes: 30);

DateTime currentNooradiIstTime([DateTime? utcNow]) =>
    (utcNow ?? DateTime.now().toUtc()).add(kIstOffset);

class SolarForecastPoint {
  final DateTime instantUtc;
  final double solarElevationDeg;
  final double ghiWm2;
  final double dniWm2;
  final double dhiWm2;
  final double poaWm2;
  final double expectedWatts;
  final int? cloudCoverPct;
  final double? temperatureC;
  final bool usedForecastIrradiance;

  const SolarForecastPoint({
    required this.instantUtc,
    required this.solarElevationDeg,
    required this.ghiWm2,
    required this.dniWm2,
    required this.dhiWm2,
    required this.poaWm2,
    required this.expectedWatts,
    this.cloudCoverPct,
    this.temperatureC,
    this.usedForecastIrradiance = false,
  });
}

class _HourlyWeatherSlot {
  final DateTime utcTime;
  final double? temperatureC;
  final int? cloudCoverPct;
  final int? weatherCode;
  final double? ghiWm2;
  final double? dniWm2;
  final double? dhiWm2;
  final double? gtiWm2;

  const _HourlyWeatherSlot({
    required this.utcTime,
    this.temperatureC,
    this.cloudCoverPct,
    this.weatherCode,
    this.ghiWm2,
    this.dniWm2,
    this.dhiWm2,
    this.gtiWm2,
  });
}

class SunTrackingState {
  final bool isNight;
  final double sunProgress; // 0.0 to 1.0 along daylight or night arc
  final String locationName;
  final DateTime localTimeIst;
  final DateTime? sunriseIst;
  final DateTime? sunsetIst;
  final double? temperatureC;
  final int? cloudCoverPct;
  final int? weatherCode;
  final String weatherLabel;
  final double? shortwaveRadiationWm2;
  final double? directNormalIrradianceWm2;
  final double? diffuseRadiationWm2;
  final double? globalTiltedIrradianceWm2;
  final double poaIrradianceWm2;
  final double expectedPowerWatts;
  final double? estimatedCellTempC;
  final AstronomicalSolarState astro;
  final SolarSiteConfig site;
  final List<SolarForecastPoint> todayForecast;
  final bool usedForecastIrradiance;
  final bool weatherLoaded;
  final DateTime? weatherUpdatedAt;

  const SunTrackingState({
    required this.isNight,
    required this.sunProgress,
    this.locationName = kNooradiLocationLabel,
    required this.localTimeIst,
    this.sunriseIst,
    this.sunsetIst,
    this.temperatureC,
    this.cloudCoverPct,
    this.weatherCode,
    this.weatherLabel = 'Checking weather...',
    this.shortwaveRadiationWm2,
    this.directNormalIrradianceWm2,
    this.diffuseRadiationWm2,
    this.globalTiltedIrradianceWm2,
    this.poaIrradianceWm2 = 0.0,
    this.expectedPowerWatts = 0.0,
    this.estimatedCellTempC,
    required this.astro,
    required this.site,
    this.todayForecast = const [],
    this.usedForecastIrradiance = false,
    this.weatherLoaded = false,
    this.weatherUpdatedAt,
  });

  bool get isHeavyCloudOrRain {
    final code = weatherCode ?? 0;
    final cloud = cloudCoverPct ?? 0;
    return code >= 51 || cloud >= 75;
  }

  /// Clear-sky attenuation factor [0.20 .. 1.0] based on live cloud cover
  /// (only for legacy clear-sky fallback; never double-applied to forecast GHI).
  double get cloudTransmittance {
    final cloud = cloudCoverPct;
    if (cloud == null) return 1.0;
    final c = cloud.clamp(0, 100) / 100.0;
    return (1.0 - 0.72 * c).clamp(0.22, 1.0);
  }

  Duration get remainingDaylight => astro.remainingDaylight;
  Duration get daylightDuration => astro.daylightDuration;

  factory SunTrackingState.initial([SolarSiteConfig? site]) {
    final cfg = site ?? const SolarSiteConfig();
    final nowUtc = DateTime.now().toUtc();
    final astro = SolarPositionCalculator.calculate(nowUtc, site: cfg);
    return SunTrackingState(
      isNight: astro.isNighttime,
      sunProgress: 0.5,
      locationName: cfg.locationName,
      localTimeIst: astro.siteLocalWallClock,
      sunriseIst: astro.sunriseUtc.add(
        Duration(minutes: cfg.timezoneOffsetMinutes),
      ),
      sunsetIst: astro.sunsetUtc.add(
        Duration(minutes: cfg.timezoneOffsetMinutes),
      ),
      astro: astro,
      site: cfg,
    );
  }
}

class SunTrackingNotifier extends AsyncNotifier<SunTrackingState> {
  static const _kWeatherCache = 'nooradi_weather_cache_v2';
  static const _kWeatherCacheAt = 'nooradi_weather_cache_at_v2';

  Timer? _sunTimer;
  Timer? _weatherTimer;

  double? _temperatureC;
  int? _cloudCoverPct;
  int? _weatherCode;
  double? _shortwaveRadiationWm2;
  double? _dniWm2;
  double? _dhiWm2;
  double? _gtiWm2;
  DateTime? _weatherUpdatedAt;
  bool _weatherLoaded = false;
  List<_HourlyWeatherSlot> _hourlySlots = const [];
  SolarSiteConfig _site = const SolarSiteConfig();
  String? _lastFetchedSiteSig;

  @override
  FutureOr<SunTrackingState> build() async {
    _site = await ref.watch(solarSiteProvider.future);
    ref.onDispose(() {
      _sunTimer?.cancel();
      _weatherTimer?.cancel();
    });

    await _loadCachedWeather();
    final initial = _computeState();

    _sunTimer?.cancel();
    _sunTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      state = AsyncData(_computeState());
    });

    final sig =
        '${_site.latitude.toStringAsFixed(3)}:${_site.longitude.toStringAsFixed(3)}:${_site.panelTiltDegrees}:${_site.panelAzimuthDegrees}';
    if (_lastFetchedSiteSig != sig) {
      _lastFetchedSiteSig = sig;
      unawaited(_fetchWeather());
    }

    _weatherTimer?.cancel();
    _weatherTimer = Timer.periodic(const Duration(minutes: 10), (_) {
      unawaited(_fetchWeather());
    });

    return initial;
  }

  Future<void> refreshWeather() => _fetchWeather();

  Future<void> _loadCachedWeather() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kWeatherCache);
      final atIso = prefs.getString(_kWeatherCacheAt);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        _applyWeatherResponse(decoded);
        _weatherUpdatedAt = atIso != null ? DateTime.tryParse(atIso) : null;
      }
    } catch (_) {}
  }

  Future<void> _fetchWeather() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final s = _site;
      final tiltParams = s.hasVerifiedOrientation
          ? '&tilt=${s.panelTiltDegrees!.toStringAsFixed(1)}'
                '&azimuth=${_toOpenMeteoAzimuth(s.panelAzimuthDegrees!).toStringAsFixed(1)}'
          : '';
      final gtiField = s.hasVerifiedOrientation
          ? ',global_tilted_irradiance'
          : '';
      final uri = Uri.parse(
        'https://api.open-meteo.com/v1/forecast'
        '?latitude=${s.latitude.toStringAsFixed(4)}'
        '&longitude=${s.longitude.toStringAsFixed(4)}'
        '&current=temperature_2m,cloud_cover,weather_code,is_day,shortwave_radiation,direct_normal_irradiance,diffuse_radiation$gtiField'
        '&hourly=temperature_2m,cloud_cover,weather_code,shortwave_radiation,direct_normal_irradiance,diffuse_radiation$gtiField'
        '&forecast_days=2'
        '&timezone=GMT'
        '$tiltParams',
      );
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 6));
      final res = await req.close().timeout(const Duration(seconds: 6));
      if (res.statusCode < 200 || res.statusCode >= 300) return;

      final body = await utf8
          .decodeStream(res)
          .timeout(const Duration(seconds: 6));
      final json = jsonDecode(body);
      if (json is! Map<String, dynamic>) return;

      _applyWeatherResponse(json);
      _weatherUpdatedAt = DateTime.now().toUtc();

      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_kWeatherCache, jsonEncode(json));
        await prefs.setString(
          _kWeatherCacheAt,
          _weatherUpdatedAt!.toIso8601String(),
        );
      } catch (_) {}

      state = AsyncData(_computeState());
    } catch (_) {
      // Offline: retain pure astronomical calculation & cached forecast cleanly
    } finally {
      client.close(force: true);
    }
  }

  static double _toOpenMeteoAzimuth(double compassAzDeg) {
    // Compass: 0=N, 90=E, 180=S, 270=W -> Open-Meteo: 0=S, -90=E, 90=W, +-180=N
    var rel = ((compassAzDeg - 180.0 + 180.0) % 360.0) - 180.0;
    if (rel < -180.0) rel += 360.0;
    return rel;
  }

  void _applyWeatherResponse(Map<String, dynamic> root) {
    final current = root['current'];
    if (current is Map<String, dynamic>) {
      _temperatureC = (current['temperature_2m'] as num?)?.toDouble();
      _cloudCoverPct = (current['cloud_cover'] as num?)?.round();
      _weatherCode = (current['weather_code'] as num?)?.toInt();
      _shortwaveRadiationWm2 = (current['shortwave_radiation'] as num?)
          ?.toDouble();
      _dniWm2 = (current['direct_normal_irradiance'] as num?)?.toDouble();
      _dhiWm2 = (current['diffuse_radiation'] as num?)?.toDouble();
      _gtiWm2 = (current['global_tilted_irradiance'] as num?)?.toDouble();
      _weatherLoaded = true;
    }

    final hourly = root['hourly'];
    if (hourly is Map<String, dynamic>) {
      final times = hourly['time'] as List?;
      final temps = hourly['temperature_2m'] as List?;
      final clouds = hourly['cloud_cover'] as List?;
      final codes = hourly['weather_code'] as List?;
      final ghis = hourly['shortwave_radiation'] as List?;
      final dnis = hourly['direct_normal_irradiance'] as List?;
      final dhis = hourly['diffuse_radiation'] as List?;
      final gtis = hourly['global_tilted_irradiance'] as List?;

      if (times != null) {
        final parsed = <_HourlyWeatherSlot>[];
        for (var i = 0; i < times.length; i++) {
          final tsStr = times[i]?.toString();
          if (tsStr == null) continue;
          // timezone=GMT returns ISO strings without offset e.g. 2026-12-17T06:00
          final utc = DateTime.tryParse(
            tsStr.endsWith('Z') ? tsStr : '${tsStr}Z',
          );
          if (utc == null) continue;
          parsed.add(
            _HourlyWeatherSlot(
              utcTime: utc.toUtc(),
              temperatureC: temps != null && i < temps.length
                  ? (temps[i] as num?)?.toDouble()
                  : null,
              cloudCoverPct: clouds != null && i < clouds.length
                  ? (clouds[i] as num?)?.round()
                  : null,
              weatherCode: codes != null && i < codes.length
                  ? (codes[i] as num?)?.toInt()
                  : null,
              ghiWm2: ghis != null && i < ghis.length
                  ? (ghis[i] as num?)?.toDouble()
                  : null,
              dniWm2: dnis != null && i < dnis.length
                  ? (dnis[i] as num?)?.toDouble()
                  : null,
              dhiWm2: dhis != null && i < dhis.length
                  ? (dhis[i] as num?)?.toDouble()
                  : null,
              gtiWm2: gtis != null && i < gtis.length
                  ? (gtis[i] as num?)?.toDouble()
                  : null,
            ),
          );
        }
        _hourlySlots = parsed;
      }
    }
  }

  /// Evaluates state for any explicit UTC instant (exposed for deterministic testing).
  SunTrackingState computeForInstant(DateTime utcNow, {SolarSiteConfig? site}) {
    final s = site ?? _site;
    final utc = utcNow.toUtc();
    final tzDur = Duration(minutes: s.timezoneOffsetMinutes);
    final astro = SolarPositionCalculator.calculate(utc, site: s);

    final isNight = astro.isNighttime;
    double progress;
    if (!isNight) {
      final totalDayMin = astro.sunsetUtc
          .difference(astro.sunriseUtc)
          .inMinutes;
      final elapsedMin = utc.difference(astro.sunriseUtc).inMinutes;
      progress = totalDayMin > 0 ? elapsedMin / totalDayMin : 0.5;
    } else if (!utc.isBefore(astro.sunsetUtc)) {
      final nextAstro = SolarPositionCalculator.calculate(
        utc.add(const Duration(days: 1)),
        site: s,
      );
      final totalNightMin = nextAstro.sunriseUtc
          .difference(astro.sunsetUtc)
          .inMinutes;
      final elapsedMin = utc.difference(astro.sunsetUtc).inMinutes;
      progress = totalNightMin > 0 ? elapsedMin / totalNightMin : 0.5;
    } else {
      final prevAstro = SolarPositionCalculator.calculate(
        utc.subtract(const Duration(days: 1)),
        site: s,
      );
      final totalNightMin = astro.sunriseUtc
          .difference(prevAstro.sunsetUtc)
          .inMinutes;
      final elapsedMin = utc.difference(prevAstro.sunsetUtc).inMinutes;
      progress = totalNightMin > 0 ? elapsedMin / totalNightMin : 0.5;
    }

    // Ignore stale >3h cached weather for radiation fallback calculations cleanly
    final weatherFresh =
        _weatherLoaded &&
        _weatherUpdatedAt != null &&
        utc.difference(_weatherUpdatedAt!).inMinutes.abs() <= 180;

    final plane = SolarPositionCalculator.estimatePlaneIrradiance(
      astro: astro,
      site: s,
      ghiWm2: weatherFresh ? _shortwaveRadiationWm2 : null,
      dniWm2: weatherFresh ? _dniWm2 : null,
      dhiWm2: weatherFresh ? _dhiWm2 : null,
      gtiWm2: weatherFresh ? _gtiWm2 : null,
      cloudCoverPct: weatherFresh ? _cloudCoverPct : null,
      ambientTempC: _temperatureC,
    );

    final expectedWatts = astro.isNighttime
        ? 0.0
        : (s.ratedCapacityWp *
                  (plane.poaWm2 / 1000.0) *
                  (1.0 - s.systemLossesFraction) *
                  plane.tempDeratingFactor)
              .clamp(0.0, s.ratedCapacityWp * 1.15);

    // Build half-hourly predicted curve for the site's local day (48 points)
    final siteLocal = utc.add(tzDur);
    final localStartUtc = DateTime.utc(
      siteLocal.year,
      siteLocal.month,
      siteLocal.day,
    ).subtract(tzDur);
    final forecastCurve = <SolarForecastPoint>[];
    for (var i = 0; i < 48; i++) {
      final ptUtc = localStartUtc.add(Duration(minutes: i * 30));
      final ptAstro = SolarPositionCalculator.calculate(ptUtc, site: s);
      final slot = _nearestHourlySlot(ptUtc);
      final ptPlane = SolarPositionCalculator.estimatePlaneIrradiance(
        astro: ptAstro,
        site: s,
        ghiWm2: slot?.ghiWm2,
        dniWm2: slot?.dniWm2,
        dhiWm2: slot?.dhiWm2,
        gtiWm2: slot?.gtiWm2,
        cloudCoverPct:
            slot?.cloudCoverPct ?? (weatherFresh ? _cloudCoverPct : null),
        ambientTempC: slot?.temperatureC ?? _temperatureC,
      );
      final ptWatts = ptAstro.isNighttime
          ? 0.0
          : (s.ratedCapacityWp *
                    (ptPlane.poaWm2 / 1000.0) *
                    (1.0 - s.systemLossesFraction) *
                    ptPlane.tempDeratingFactor)
                .clamp(0.0, s.ratedCapacityWp * 1.15);
      forecastCurve.add(
        SolarForecastPoint(
          instantUtc: ptUtc,
          solarElevationDeg: ptAstro.elevationDeg,
          ghiWm2: ptPlane.ghiWm2,
          dniWm2: ptPlane.dniWm2,
          dhiWm2: ptPlane.dhiWm2,
          poaWm2: ptPlane.poaWm2,
          expectedWatts: ptWatts,
          cloudCoverPct: slot?.cloudCoverPct,
          temperatureC: slot?.temperatureC,
          usedForecastIrradiance: ptPlane.usedForecastIrradiance,
        ),
      );
    }

    return SunTrackingState(
      isNight: isNight,
      sunProgress: progress.clamp(0.0, 1.0),
      locationName: s.locationName,
      localTimeIst: astro.siteLocalWallClock,
      sunriseIst: astro.sunriseUtc.add(tzDur),
      sunsetIst: astro.sunsetUtc.add(tzDur),
      temperatureC: _temperatureC,
      cloudCoverPct: _cloudCoverPct,
      weatherCode: _weatherCode,
      weatherLabel: describeWmoWeather(
        _weatherCode,
        isNight: isNight,
        cloudCoverPct: _cloudCoverPct,
        weatherLoaded: _weatherLoaded,
      ),
      shortwaveRadiationWm2: _shortwaveRadiationWm2,
      directNormalIrradianceWm2: _dniWm2,
      diffuseRadiationWm2: _dhiWm2,
      globalTiltedIrradianceWm2: _gtiWm2,
      poaIrradianceWm2: plane.poaWm2,
      expectedPowerWatts: expectedWatts,
      estimatedCellTempC: plane.cellTempC,
      astro: astro,
      site: s,
      todayForecast: forecastCurve,
      usedForecastIrradiance: plane.usedForecastIrradiance,
      weatherLoaded: _weatherLoaded,
      weatherUpdatedAt: _weatherUpdatedAt,
    );
  }

  _HourlyWeatherSlot? _nearestHourlySlot(DateTime ptUtc) {
    if (_hourlySlots.isEmpty) return null;
    _HourlyWeatherSlot? best;
    var bestDiff = 99999999;
    for (final s in _hourlySlots) {
      final d = s.utcTime.difference(ptUtc).inMinutes.abs();
      if (d <= 45 && d < bestDiff) {
        best = s;
        bestDiff = d;
      }
    }
    return best;
  }

  SunTrackingState _computeState([DateTime? utcOverride]) =>
      computeForInstant(utcOverride ?? DateTime.now().toUtc());
}

String describeWmoWeather(
  int? code, {
  required bool isNight,
  int? cloudCoverPct,
  bool weatherLoaded = false,
}) {
  if (!weatherLoaded || code == null) {
    return isNight ? 'Nighttime (Clear)' : 'Daylight';
  }
  if (code == 0) return isNight ? 'Clear Night' : 'Clear Sky';
  if (code == 1) return isNight ? 'Mostly Clear Night' : 'Mainly Clear';
  if (code == 2) return 'Partly Cloudy';
  if (code == 3) return 'Overcast';
  if (code == 45 || code == 48) return 'Fog / Mist';
  if (code >= 51 && code <= 57) return 'Drizzle';
  if (code >= 61 && code <= 65) return code == 65 ? 'Heavy Rain' : 'Rain';
  if (code >= 66 && code <= 67) return 'Freezing Rain';
  if (code >= 80 && code <= 82) {
    return code == 82 ? 'Heavy Showers' : 'Rain Showers';
  }
  if (code >= 95) return 'Thunderstorm';
  if ((cloudCoverPct ?? 0) >= 75) return 'Heavy Clouds';
  return isNight ? 'Night' : 'Fair';
}

final sunTrackingProvider =
    AsyncNotifierProvider<SunTrackingNotifier, SunTrackingState>(() {
      return SunTrackingNotifier();
    });
