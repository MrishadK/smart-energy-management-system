import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/models/solar_telemetry.dart';

const String kSupabaseProjectUrl = 'https://bhnvknbfimtalosfczcf.supabase.co';
const String kSupabasePublishableKey =
    'sb_publishable_mawijktJzll6vYXXxFQcoA_dvUapj30';

/// Bridge to Android's native `KeravoltLiveService` foreground service, which
/// continues polling Supabase every 5 s even after the user swipes the app away
/// from Recent Apps.
class NativeLiveNotificationBridge {
  NativeLiveNotificationBridge._();

  static const MethodChannel _channel = MethodChannel(
    'com.example.supply/live_service',
  );

  static bool get isSupported => !kIsWeb && Platform.isAndroid;

  static Future<void> syncAndStart({
    required double ksebThreshold,
    String deviceId = 'ESP32_MAIN_GATEWAY',
  }) async {
    if (!isSupported) return;
    try {
      final session = Supabase.instance.client.auth.currentSession;
      if (session == null || session.accessToken.isEmpty) {
        await stop();
        return;
      }
      await _channel.invokeMethod<bool>('startLiveService', {
        'supabaseUrl': kSupabaseProjectUrl,
        'supabaseApiKey': kSupabasePublishableKey,
        'deviceId': deviceId,
        'accessToken': session.accessToken,
        'refreshToken': session.refreshToken ?? '',
        'ksebThreshold': ksebThreshold,
        'inverterRatingVa': SolarTelemetry.defaultInverterRatingVa,
      });
    } catch (e) {
      debugPrint('NativeLiveNotificationBridge start failed: $e');
    }
  }

  static Future<void> stop() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<bool>('stopLiveService');
    } catch (e) {
      debugPrint('NativeLiveNotificationBridge stop failed: $e');
    }
  }

  /// Syncs back a refresh token if the native service rotated it while the app
  /// was closed from Recent Apps.
  static Future<void> recoverRotatedSessionIfNeeded() async {
    if (!isSupported) return;
    try {
      final rotated = await _channel.invokeMethod<String>(
        'consumeRotatedRefreshToken',
      );
      if (rotated != null && rotated.isNotEmpty) {
        await Supabase.instance.client.auth.setSession(rotated);
      }
    } catch (e) {
      debugPrint('Rotated token recovery skipped: $e');
    }
  }
}
