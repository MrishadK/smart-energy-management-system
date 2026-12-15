import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:sunrise_sunset_calc/sunrise_sunset_calc.dart';

class SunTrackingState {
  final bool isNight;
  final double sunProgress; // 0.0 to 1.0 along the arc

  const SunTrackingState({
    required this.isNight,
    required this.sunProgress,
  });

  factory SunTrackingState.initial() => const SunTrackingState(
        isNight: false,
        sunProgress: 0.5,
      );
}

class SunTrackingNotifier extends AsyncNotifier<SunTrackingState> {
  Timer? _timer;

  @override
  FutureOr<SunTrackingState> build() async {
    ref.onDispose(() {
      _timer?.cancel();
    });

    // Update position every minute
    _timer = Timer.periodic(const Duration(minutes: 1), (_) {
      _updatePosition();
    });

    return _updatePosition();
  }

  Future<SunTrackingState> _updatePosition() async {
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) return _fallbackCalculation();

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          return _fallbackCalculation();
        }
      }
      if (permission == LocationPermission.deniedForever) {
        return _fallbackCalculation();
      }

      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.low,
        ),
      );

      return _calculateFromCoordinates(position.latitude, position.longitude);
    } catch (e) {
      return _fallbackCalculation();
    }
  }

  SunTrackingState _calculateFromCoordinates(double lat, double lon) {
    // CRITICAL: sunrise_sunset_calc returns DateTime in UTC (DateTime.utc(...))
    // We must compare everything in UTC to get correct results.
    final nowUtc = DateTime.now().toUtc();
    final utcOffset = DateTime.now().timeZoneOffset;

    final calc = getSunriseSunset(lat, lon, utcOffset, DateTime.now());

    // These are already UTC DateTime objects from the library
    final sunriseUtc = calc.sunrise;
    final sunsetUtc = calc.sunset;

    final isNight = nowUtc.isBefore(sunriseUtc) || nowUtc.isAfter(sunsetUtc);
    double progress = 0.0;

    if (!isNight) {
      // Daytime: sun progress from sunrise (0.0) to sunset (1.0)
      final totalDayMinutes = sunsetUtc.difference(sunriseUtc).inMinutes;
      final elapsedMinutes = nowUtc.difference(sunriseUtc).inMinutes;
      progress = totalDayMinutes > 0 ? elapsedMinutes / totalDayMinutes : 0.5;
    } else {
      // Nighttime: moon progress from sunset (0.0) to next sunrise (1.0)
      if (nowUtc.isAfter(sunsetUtc)) {
        // Evening — after sunset, before midnight or next sunrise
        final tomorrowCalc = getSunriseSunset(
          lat, lon, utcOffset,
          DateTime.now().add(const Duration(days: 1)),
        );
        final nextSunriseUtc = tomorrowCalc.sunrise;

        final totalNightMinutes = nextSunriseUtc.difference(sunsetUtc).inMinutes;
        final elapsedMinutes = nowUtc.difference(sunsetUtc).inMinutes;
        progress = totalNightMinutes > 0 ? elapsedMinutes / totalNightMinutes : 0.5;
      } else {
        // Early morning — before sunrise
        final yesterdayCalc = getSunriseSunset(
          lat, lon, utcOffset,
          DateTime.now().subtract(const Duration(days: 1)),
        );
        final prevSunsetUtc = yesterdayCalc.sunset;

        final totalNightMinutes = sunriseUtc.difference(prevSunsetUtc).inMinutes;
        final elapsedMinutes = nowUtc.difference(prevSunsetUtc).inMinutes;
        progress = totalNightMinutes > 0 ? elapsedMinutes / totalNightMinutes : 0.5;
      }
    }

    final newState = SunTrackingState(
      isNight: isNight,
      sunProgress: progress.clamp(0.0, 1.0),
    );

    state = AsyncData(newState);
    return newState;
  }

  SunTrackingState _fallbackCalculation() {
    // Fallback: 6 AM sunrise, 6 PM sunset in local time
    final now = DateTime.now();
    final sunrise = DateTime(now.year, now.month, now.day, 6, 0);
    final sunset = DateTime(now.year, now.month, now.day, 18, 0);

    final isNight = now.isBefore(sunrise) || now.isAfter(sunset);
    double progress = 0.0;

    if (!isNight) {
      final total = sunset.difference(sunrise).inMinutes;
      final elapsed = now.difference(sunrise).inMinutes;
      progress = total > 0 ? elapsed / total : 0.5;
    } else {
      if (now.isAfter(sunset)) {
        final nextSunrise = sunrise.add(const Duration(days: 1));
        final total = nextSunrise.difference(sunset).inMinutes;
        final elapsed = now.difference(sunset).inMinutes;
        progress = total > 0 ? elapsed / total : 0.5;
      } else {
        final prevSunset = sunset.subtract(const Duration(days: 1));
        final total = sunrise.difference(prevSunset).inMinutes;
        final elapsed = now.difference(prevSunset).inMinutes;
        progress = total > 0 ? elapsed / total : 0.5;
      }
    }

    final newState = SunTrackingState(
      isNight: isNight,
      sunProgress: progress.clamp(0.0, 1.0),
    );

    state = AsyncData(newState);
    return newState;
  }
}

final sunTrackingProvider =
    AsyncNotifierProvider<SunTrackingNotifier, SunTrackingState>(() {
  return SunTrackingNotifier();
});
