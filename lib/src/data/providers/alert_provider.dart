import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/models/solar_telemetry.dart';
import '../../domain/services/alert_engine.dart';
import '../services/auth_service.dart';
import '../services/native_live_notification_bridge.dart';
import '../services/notification_service.dart';
import '../services/supabase_service.dart';
import 'telemetry_provider.dart';

class AlertsViewState {
  final List<SystemAlert> activeAlerts;
  final List<SystemAlert> history;
  final AlertThresholds thresholds;

  const AlertsViewState({
    this.activeAlerts = const [],
    this.history = const [],
    this.thresholds = const AlertThresholds(),
  });
}

class AlertMonitorNotifier extends Notifier<AlertsViewState> {
  static const _kHistory = 'keravolt_alert_history_v1';
  static const _kLowBatt = 'alert_thresh_low_batt';
  static const _kCritBatt = 'alert_thresh_crit_batt';
  static const _kMaxLoad = 'alert_thresh_max_load';

  final AlertEngine _engine = AlertEngine();
  DateTime? _zeroSolarSinceUtc;
  DateTime? _lastLiveNotifAt;
  double? _lastLiveAcW;
  double? _lastLivePvV;
  double? _lastLivePvW;
  String? _lastLiveSource;
  String? _lastLiveLink;

  @override
  AlertsViewState build() {
    _loadPersisted();

    ref.listen<EffectiveTelemetryState>(
      effectiveTelemetryProvider,
      (_, next) => _evaluateSnapshot(next),
    );
    ref.listen<AlertSettings>(alertSettingsProvider, (_, next) {
      if (next.liveNotification) {
        _lastLiveNotifAt = null;
        _syncNativeLiveService(next);
        _updateLiveNotification(ref.read(effectiveTelemetryProvider), next);
      } else {
        unawaited(NativeLiveNotificationBridge.stop());
      }
    });
    ref.listen<double>(gridVoltageThresholdProvider, (_, __) {
      _syncNativeLiveService(ref.read(alertSettingsProvider));
    });
    ref.listen(authStateProvider, (_, __) {
      _syncNativeLiveService(ref.read(alertSettingsProvider));
    });

    // Emit/start the live ongoing monitor immediately once mounted.
    Future<void>.microtask(() {
      try {
        final settings = ref.read(alertSettingsProvider);
        _syncNativeLiveService(settings);
        _updateLiveNotification(ref.read(effectiveTelemetryProvider), settings);
      } catch (_) {}
    });

    return AlertsViewState(
      activeAlerts: _engine.activeAlerts,
      history: _engine.history,
    );
  }

  Future<void> _loadPersisted() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final low = prefs.getDouble(_kLowBatt);
      final crit = prefs.getDouble(_kCritBatt);
      final maxLoad = prefs.getDouble(_kMaxLoad);
      final thresholds = AlertThresholds(
        lowBatteryVolts: low ?? 11.6,
        criticalBatteryVolts: crit ?? 11.0,
        maxInverterContinuousWatts: maxLoad ?? 1080.0,
      );

      final rawHist = prefs.getString(_kHistory);
      if (rawHist != null && rawHist.isNotEmpty) {
        final decoded = jsonDecode(rawHist);
        if (decoded is List) {
          final parsed = decoded
              .whereType<Map<String, dynamic>>()
              .map(SystemAlert.fromJson)
              .whereType<SystemAlert>()
              .toList();
          _engine.seedHistory(parsed);
        }
      }

      state = AlertsViewState(
        activeAlerts: _engine.activeAlerts,
        history: _engine.history,
        thresholds: thresholds,
      );
    } catch (_) {}
  }

  void _evaluateSnapshot(EffectiveTelemetryState telemetryState) {
    final service = ref.read(supabaseServiceProvider.notifier);
    final supaHealth = ref.read(supabaseSyncHealthProvider);
    final mqttHealth = ref.read(mqttHealthProvider);
    final ksebThreshold = ref.read(gridVoltageThresholdProvider);
    final relayCmd = ref.read(relayCommandProvider);
    final sunState = telemetryState.sunState;
    final r = telemetryState.reading;
    final nowUtc = DateTime.now().toUtc();
    final cloudPct = sunState.cloudCoverPct?.toDouble();
    final elevDeg = sunState.astro.elevationDeg;
    final validZeroDaylight =
        !sunState.isNight &&
        elevDeg > 25.0 &&
        cloudPct != null &&
        cloudPct < 30.0 &&
        r.hasSolarVoltage &&
        r.hasSolarCurrent &&
        r.displaySolarPower <= 2.0;
    if (validZeroDaylight) {
      _zeroSolarSinceUtc ??= nowUtc;
    } else {
      _zeroSolarSinceUtc = null;
    }
    final zeroSolarMins = _zeroSolarSinceUtc == null
        ? 0
        : nowUtc.difference(_zeroSolarSinceUtc!).inMinutes;

    final input = AlertEvaluationInput(
      telemetry: r,
      rollingWindow: service.recentBuffer,
      solarReport: telemetryState.solarReport,
      ksebThreshold: ksebThreshold,
      mqttReconnectsInWindow: mqttHealth.recentReconnects,
      lastEsp32SeenUtc: telemetryState.esp32LastSeen,
      lastSupabaseSyncUtc: supaHealth.lastSuccessAt,
      relayCommandState: relayCmd,
      cloudCoverPct: cloudPct,
      solarElevationDeg: elevDeg,
      zeroSolarDaylightMinutes: zeroSolarMins,
      nowUtc: nowUtc,
    );

    final prevHistoryCount = _engine.history.length;
    final newlyTriggered = _engine.evaluate(
      input,
      thresholds: state.thresholds,
    );
    final changed =
        newlyTriggered.isNotEmpty ||
        _engine.history.length != prevHistoryCount ||
        _engine.activeAlerts.length != state.activeAlerts.length;

    if (changed) {
      state = AlertsViewState(
        activeAlerts: _engine.activeAlerts,
        history: _engine.history,
        thresholds: state.thresholds,
      );
      unawaited(_persistHistory());
    }

    final settings = ref.read(alertSettingsProvider);
    _updateLiveNotification(telemetryState, settings);

    // Dispatch OS notification only on debounced edge transitions
    if (newlyTriggered.isNotEmpty) {
      for (final alert in newlyTriggered) {
        if ((alert.id == AlertRuleId.criticalLowBattery ||
                alert.id == AlertRuleId.sustainedLowBattery) &&
            settings.battery) {
          unawaited(
            NotificationService.instance.showBatteryAlert(
              critical: alert.severity == AlertSeverity.critical,
              voltage: telemetryState.reading.batteryVoltage,
            ),
          );
        } else if (alert.id == AlertRuleId.esp32Offline && settings.offline) {
          unawaited(
            NotificationService.instance.showOfflineAlert('Keravolt Gateway'),
          );
        }
      }
    }
  }

  void _syncNativeLiveService(AlertSettings settings) {
    if (WidgetsBinding.instance.runtimeType.toString() !=
        'WidgetsFlutterBinding') {
      return;
    }
    if (!NativeLiveNotificationBridge.isSupported) return;
    if (settings.liveNotification) {
      unawaited(
        NativeLiveNotificationBridge.syncAndStart(
          ksebThreshold: ref.read(gridVoltageThresholdProvider),
        ),
      );
    } else {
      unawaited(NativeLiveNotificationBridge.stop());
    }
  }

  void _updateLiveNotification(
    EffectiveTelemetryState telemetryState,
    AlertSettings settings,
  ) {
    // Skip OS notification binder calls during headless widget tests.
    if (WidgetsBinding.instance.runtimeType.toString() !=
        'WidgetsFlutterBinding') {
      return;
    }
    // On Android, the native KeravoltLiveService foreground service owns
    // notification ID 1000 so it keeps updating even when closed from Recents.
    if (NativeLiveNotificationBridge.isSupported) return;
    if (!settings.liveNotification || !telemetryState.hasAnyReading) return;

    final r = telemetryState.reading;
    final ksebThreshold = ref.read(gridVoltageThresholdProvider);
    final history = ref.read(supabaseServiceProvider.notifier).recentBuffer;
    final acEval = r.evaluateAcSource(ksebThreshold, history);
    final isNight = telemetryState.sunState.isNight;

    final double? acW = r.gridValid == false
        ? null
        : (acEval.assessment == AcSourceAssessment.off
              ? 0.0
              : (r.hasValidAcActivePower ? r.gridPower : null));
    final double? acV = r.gridValid == false ? null : r.gridVoltage;
    final double? pvV = r.hasSolarVoltage
        ? r.displaySolarVoltage
        : (isNight ? 0.0 : null);
    final double? pvW = r.hasSolarVoltage && r.hasSolarCurrent
        ? r.displaySolarPower
        : (isNight ? 0.0 : null);

    final sourceLabel = acEval.assessment == AcSourceAssessment.ksebLikely
        ? 'KSEB'
        : (acEval.assessment == AcSourceAssessment.inverterLikely
              ? 'Inverter'
              : (acEval.assessment == AcSourceAssessment.off ? 'Off' : 'AC?'));
    final linkLabel = telemetryState.isUsingBle
        ? 'BLE'
        : (telemetryState.freshness == FreshnessStatus.live
              ? 'Cloud'
              : 'Cached');

    final now = DateTime.now();
    final elapsedMs = _lastLiveNotifAt == null
        ? 999999
        : now.difference(_lastLiveNotifAt!).inMilliseconds;
    final acChanged =
        (acW == null) != (_lastLiveAcW == null) ||
        (acW != null &&
            _lastLiveAcW != null &&
            (acW - _lastLiveAcW!).abs() >= 5);
    final pvVChanged =
        (pvV == null) != (_lastLivePvV == null) ||
        (pvV != null &&
            _lastLivePvV != null &&
            (pvV - _lastLivePvV!).abs() >= 0.5);
    final pvWChanged =
        (pvW == null) != (_lastLivePvW == null) ||
        (pvW != null &&
            _lastLivePvW != null &&
            (pvW - _lastLivePvW!).abs() >= 5);
    final srcChanged = sourceLabel != _lastLiveSource;
    final linkChanged = linkLabel != _lastLiveLink;

    if (elapsedMs < 3000 &&
        !acChanged &&
        !pvVChanged &&
        !pvWChanged &&
        !srcChanged &&
        !linkChanged) {
      return;
    }

    _lastLiveNotifAt = now;
    _lastLiveAcW = acW;
    _lastLivePvV = pvV;
    _lastLivePvW = pvW;
    _lastLiveSource = sourceLabel;
    _lastLiveLink = linkLabel;

    unawaited(
      NotificationService.instance.showLiveTelemetry(
        acWatts: acW,
        acVolts: acV,
        solarVolts: pvV,
        solarWatts: pvW,
        sourceLabel: sourceLabel,
        isNight: isNight,
        linkLabel: linkLabel,
      ),
    );
  }

  Future<void> updateThresholds(AlertThresholds thresholds) async {
    state = AlertsViewState(
      activeAlerts: state.activeAlerts,
      history: state.history,
      thresholds: thresholds,
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_kLowBatt, thresholds.lowBatteryVolts);
    await prefs.setDouble(_kCritBatt, thresholds.criticalBatteryVolts);
    await prefs.setDouble(_kMaxLoad, thresholds.maxInverterContinuousWatts);
  }

  Future<void> clearHistory() async {
    _engine.seedHistory(const []);
    state = AlertsViewState(
      activeAlerts: _engine.activeAlerts,
      history: const [],
      thresholds: state.thresholds,
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kHistory);
  }

  Future<void> _persistHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonList = _engine.history.map((e) => e.toJson()).toList();
      await prefs.setString(_kHistory, jsonEncode(jsonList));
    } catch (_) {}
  }
}

final alertMonitorStateProvider =
    NotifierProvider<AlertMonitorNotifier, AlertsViewState>(
      AlertMonitorNotifier.new,
    );
