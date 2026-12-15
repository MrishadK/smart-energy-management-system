import 'dart:io';

import 'package:network_info_plus/network_info_plus.dart';
import 'package:permission_handler/permission_handler.dart';

/// Reads the phone's current Wi-Fi network so provisioning can pre-fill the
/// home SSID — the "app-type logic" consumers expect (they shouldn't have to
/// type their network name).
///
/// Getting the SSID requires location permission + location services ON on
/// Android, and the "Access WiFi Information" entitlement on iOS. When we can't
/// read it, we simply return null and the user types it manually.
class NetworkService {
  NetworkService._();
  static final NetworkService instance = NetworkService._();

  final NetworkInfo _info = NetworkInfo();

  /// The SSID of the Wi-Fi network the phone is currently joined to, or null.
  Future<String?> currentWifiSsid() async {
    try {
      if (Platform.isAndroid) {
        // Android requires location permission to expose the SSID.
        final status = await Permission.locationWhenInUse.status;
        if (!status.isGranted) {
          final requested = await Permission.locationWhenInUse.request();
          if (!requested.isGranted) return null;
        }
      }

      var ssid = await _info.getWifiName();
      if (ssid == null) return null;

      // network_info_plus wraps the SSID in quotes on some platforms.
      ssid = ssid.trim();
      if (ssid.startsWith('"') && ssid.endsWith('"') && ssid.length >= 2) {
        ssid = ssid.substring(1, ssid.length - 1);
      }

      // "<unknown ssid>" / empty are not useful.
      if (ssid.isEmpty || ssid.toLowerCase().contains('unknown')) return null;
      return ssid;
    } catch (_) {
      return null;
    }
  }
}
