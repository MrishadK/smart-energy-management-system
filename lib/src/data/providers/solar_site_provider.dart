import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/services/solar_position.dart';

class SolarSiteNotifier extends AsyncNotifier<SolarSiteConfig> {
  static const _kLocation = 'solar_site_location';
  static const _kLat = 'solar_site_lat';
  static const _kLon = 'solar_site_lon';
  static const _kTzMin = 'solar_site_tz_min';
  static const _kCapacity = 'solar_site_capacity_wp';
  static const _kTilt = 'solar_site_tilt_deg';
  static const _kAzimuth = 'solar_site_azimuth_deg';
  static const _kLosses = 'solar_site_losses_fraction';

  @override
  Future<SolarSiteConfig> build() async {
    final prefs = await SharedPreferences.getInstance();
    return SolarSiteConfig(
      locationName:
          prefs.getString(_kLocation) ?? 'Nooradi, Malappuram, Kerala',
      latitude: prefs.getDouble(_kLat) ?? 11.0510,
      longitude: prefs.getDouble(_kLon) ?? 76.0711,
      timezoneOffsetMinutes: prefs.getInt(_kTzMin) ?? 330,
      ratedCapacityWp: prefs.getDouble(_kCapacity) ?? 360.0,
      panelTiltDegrees: prefs.getDouble(_kTilt),
      panelAzimuthDegrees: prefs.getDouble(_kAzimuth),
      systemLossesFraction: prefs.getDouble(_kLosses) ?? 0.14,
    );
  }

  Future<void> updateSite(SolarSiteConfig next) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kLocation, next.locationName);
    await prefs.setDouble(_kLat, next.latitude);
    await prefs.setDouble(_kLon, next.longitude);
    await prefs.setInt(_kTzMin, next.timezoneOffsetMinutes);
    await prefs.setDouble(_kCapacity, next.ratedCapacityWp);
    if (next.panelTiltDegrees != null) {
      await prefs.setDouble(_kTilt, next.panelTiltDegrees!);
    } else {
      await prefs.remove(_kTilt);
    }
    if (next.panelAzimuthDegrees != null) {
      await prefs.setDouble(_kAzimuth, next.panelAzimuthDegrees!);
    } else {
      await prefs.remove(_kAzimuth);
    }
    await prefs.setDouble(_kLosses, next.systemLossesFraction);
    state = AsyncData(next);
  }

  Future<void> resetToNooradiDefaults() => updateSite(const SolarSiteConfig());
}

final solarSiteProvider =
    AsyncNotifierProvider<SolarSiteNotifier, SolarSiteConfig>(
      SolarSiteNotifier.new,
    );
