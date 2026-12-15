import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../providers/alert_provider.dart';

/// Local (on-device) notifications driven by the debounced [AlertEngine].
class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  bool _ready = false;

  static const _channelId = 'keravolt_alerts';
  static const _channelName = 'Keravolt Alerts';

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
}

class AlertSettings {
  final bool battery;
  final bool offline;
  const AlertSettings({
    this.battery = true,
    this.offline = true,
  });

  AlertSettings copyWith({bool? battery, bool? offline}) => AlertSettings(
        battery: battery ?? this.battery,
        offline: offline ?? this.offline,
      );
}

class AlertSettingsNotifier extends Notifier<AlertSettings> {
  static const _kBattery = 'alert_battery';
  static const _kOffline = 'alert_offline';

  @override
  AlertSettings build() {
    _load();
    return const AlertSettings();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    state = AlertSettings(
      battery: prefs.getBool(_kBattery) ?? true,
      offline: prefs.getBool(_kOffline) ?? true,
    );
  }

  Future<void> setBattery(bool v) async {
    state = state.copyWith(battery: v);
    (await SharedPreferences.getInstance()).setBool(_kBattery, v);
  }

  Future<void> setOffline(bool v) async {
    state = state.copyWith(offline: v);
    (await SharedPreferences.getInstance()).setBool(_kOffline, v);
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
