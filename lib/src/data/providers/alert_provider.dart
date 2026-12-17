import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/services/alert_engine.dart';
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

  @override
  AlertsViewState build() {
    _loadPersisted();

    ref.listen<EffectiveTelemetryState>(
      effectiveTelemetryProvider,
      (_, next) => _evaluateSnapshot(next),
    );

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

    final input = AlertEvaluationInput(
      telemetry: telemetryState.reading,
      rollingWindow: service.recentBuffer,
      solarReport: telemetryState.solarReport,
      ksebThreshold: ksebThreshold,
      mqttReconnectsInWindow: mqttHealth.recentReconnects,
      lastEsp32SeenUtc: telemetryState.esp32LastSeen,
      lastSupabaseSyncUtc: supaHealth.lastSuccessAt,
      relayCommandState: relayCmd,
      nowUtc: DateTime.now().toUtc(),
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

    // Dispatch OS notification only on debounced edge transitions
    if (newlyTriggered.isNotEmpty) {
      final settings = ref.read(alertSettingsProvider);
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
