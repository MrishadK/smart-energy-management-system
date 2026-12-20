import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../providers/alert_provider.dart';
import 'native_live_notification_bridge.dart';

/// Local (on-device) notifications driven by the debounced [AlertEngine].
class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  bool _ready = false;

  static const _channelId = 'keravolt_alerts';
  static const _channelName = 'Keravolt Alerts';
  static const _liveChannelId = 'keravolt_live';
  static const _liveChannelName = 'Live Telemetry';

  static const _idLive = 1000;
  static const _idBattery = 1001;
  static const _idOffline = 1002;

  Future<void> init() async {
    if (_ready) return;
    try {
      const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
      const darwinInit = DarwinInitializationSettings(
        requestAlertPermission: true,
        requestBadgePermission: true,
        requestSoundPermission: true,
      );
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: androidInit,
          iOS: darwinInit,
        ),
      );

      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      if (android != null) {
        await android.createNotificationChannel(
          const AndroidNotificationChannel(
            _channelId,
            _channelName,
            description: 'Battery, connectivity and fault alerts',
            importance: Importance.high,
          ),
        );
        await android.createNotificationChannel(
          const AndroidNotificationChannel(
            _liveChannelId,
            _liveChannelName,
            description:
                'Ongoing silent status showing AC load, solar voltage and production',
            importance: Importance.low,
            playSound: false,
            enableVibration: false,
            showBadge: false,
          ),
        );
        await android.requestNotificationsPermission();
      }
      _ready = true;
    } catch (e) {
      debugPrint('NotificationService init failed: $e');
    }
  }

  NotificationDetails _details({bool urgent = false}) {
    return NotificationDetails(
      android: AndroidNotificationDetails(
        _channelId,
        _channelName,
        importance: urgent ? Importance.max : Importance.high,
        priority: urgent ? Priority.high : Priority.defaultPriority,
        color: const Color(0xFF10B981),
        icon: '@mipmap/ic_launcher',
      ),
      iOS: const DarwinNotificationDetails(),
    );
  }

  Future<void> _show(
    int id,
    String title,
    String body, {
    bool urgent = false,
  }) async {
    if (!_ready) await init();
    try {
      await _plugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: _details(urgent: urgent),
      );
    } catch (e) {
      debugPrint('Notification show failed: $e');
    }
  }

  Future<void> showBatteryAlert({
    required bool critical,
    required double voltage,
  }) {
    return _show(
      _idBattery,
      critical ? 'Battery Critically Low' : 'Battery Low',
      critical
          ? 'Battery is at ${voltage.toStringAsFixed(2)}V — reduce inverter load immediately.'
          : 'Battery is running low (${voltage.toStringAsFixed(2)}V). Consider easing load.',
      urgent: critical,
    );
  }

  Future<void> showOfflineAlert(String deviceName) {
    return _show(
      _idOffline,
      'Gateway Offline',
      '$deviceName stopped reporting telemetry. Check power and Wi-Fi.',
    );
  }

  /// Displays or refreshes a silent ongoing notification with live AC load,
  /// solar voltage, and solar production while the app process is active.
  Future<void> showLiveTelemetry({
    required double? acWatts,
    required double? acVolts,
    required double? solarVolts,
    required double? solarWatts,
    required String sourceLabel,
    required bool isNight,
    String? linkLabel,
  }) async {
    if (!_ready) await init();
    final acPart = acWatts == null
        ? 'AC: Unavailable'
        : (acVolts != null && acVolts > 5.0
              ? 'AC: ${acWatts.toStringAsFixed(0)} W (${acVolts.toStringAsFixed(0)} V · $sourceLabel)'
              : 'AC: 0 W (Off)');
    final pvVPart = solarVolts == null
        ? (isNight ? '0.0 V' : 'Unavail.')
        : '${solarVolts.toStringAsFixed(1)} V';
    final pvWPart = solarWatts == null
        ? (isNight ? '0 W (Night)' : 'Unavail.')
        : (isNight && solarWatts < 1.0
              ? '0 W (Night)'
              : '${solarWatts.toStringAsFixed(0)} W');
    final suffix = (linkLabel != null && linkLabel.isNotEmpty)
        ? ' · $linkLabel'
        : '';
    final body = 'Solar: $pvVPart · $pvWPart$suffix';

    try {
      await _plugin.show(
        id: _idLive,
        title: acPart,
        body: body,
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            _liveChannelId,
            _liveChannelName,
            channelDescription:
                'Ongoing silent status showing AC load, solar voltage and production',
            importance: Importance.low,
            priority: Priority.low,
            ongoing: true,
            autoCancel: false,
            onlyAlertOnce: true,
            silent: true,
            playSound: false,
            enableVibration: false,
            showWhen: true,
            color: Color(0xFF10B981),
            icon: '@mipmap/ic_launcher',
          ),
          iOS: DarwinNotificationDetails(
            presentAlert: false,
            presentSound: false,
            presentBadge: false,
          ),
        ),
      );
    } catch (e) {
      debugPrint('Live notification update failed: $e');
    }
  }

  Future<void> cancelLiveTelemetry() async {
    try {
      await _plugin.cancel(id: _idLive);
    } catch (e) {
      debugPrint('Live notification cancel failed: $e');
    }
  }
}

class AlertSettings {
  final bool battery;
  final bool offline;
  final bool liveNotification;

  const AlertSettings({
    this.battery = true,
    this.offline = false,
    this.liveNotification = true,
  });

  AlertSettings copyWith({
    bool? battery,
    bool? offline,
    bool? liveNotification,
  }) => AlertSettings(
    battery: battery ?? this.battery,
    offline: offline ?? this.offline,
    liveNotification: liveNotification ?? this.liveNotification,
  );
}

class AlertSettingsNotifier extends Notifier<AlertSettings> {
  static const _kBattery = 'alert_battery';
  static const _kOffline = 'alert_offline';
  static const _kOfflineDefaultV2 = 'alert_offline_default_v2';
  static const _kLive = 'alert_live_notification';

  @override
  AlertSettings build() {
    _load();
    return const AlertSettings();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    // Ensure upgrading users also get "Device offline" turned off by default once.
    final migrated = prefs.getBool(_kOfflineDefaultV2) ?? false;
    bool offlineVal;
    if (!migrated) {
      offlineVal = false;
      await prefs.setBool(_kOffline, false);
      await prefs.setBool(_kOfflineDefaultV2, true);
    } else {
      offlineVal = prefs.getBool(_kOffline) ?? false;
    }
    state = AlertSettings(
      battery: prefs.getBool(_kBattery) ?? true,
      offline: offlineVal,
      liveNotification: prefs.getBool(_kLive) ?? true,
    );
  }

  Future<void> setBattery(bool v) async {
    state = state.copyWith(battery: v);
    (await SharedPreferences.getInstance()).setBool(_kBattery, v);
  }

  Future<void> setOffline(bool v) async {
    state = state.copyWith(offline: v);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kOffline, v);
    await prefs.setBool(_kOfflineDefaultV2, true);
  }

  Future<void> setLiveNotification(bool v) async {
    state = state.copyWith(liveNotification: v);
    await (await SharedPreferences.getInstance()).setBool(_kLive, v);
    if (!v) {
      await NativeLiveNotificationBridge.stop();
      await NotificationService.instance.cancelLiveTelemetry();
    }
  }
}

final alertSettingsProvider =
    NotifierProvider<AlertSettingsNotifier, AlertSettings>(
      AlertSettingsNotifier.new,
    );

/// Kept alive by the dashboard to run the debounced, hysteresis-backed alert engine.
final alertMonitorProvider = Provider<void>((ref) {
  ref.watch(alertMonitorStateProvider);
});
