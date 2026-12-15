import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/solar_telemetry.dart';
import '../../domain/services/battery_estimator.dart';
import '../../domain/services/solar_analyzer.dart';
import '../services/home_ble_service.dart';
import '../services/mqtt_service.dart';
import '../services/sun_tracking_service.dart';
import '../services/supabase_service.dart';
import 'battery_config_provider.dart';

export '../services/supabase_service.dart' show gridVoltageThresholdProvider;

/// Whether the user has enabled direct Bluetooth LE backup telemetry.
class BleEnabledNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void setEnabled(bool enabled) => state = enabled;
  void toggle() => state = !state;
}

final bleEnabledProvider = NotifierProvider<BleEnabledNotifier, bool>(
  BleEnabledNotifier.new,
);

enum TelemetryLinkSource { cloudLive, bluetoothLive, cached, connecting }

enum SensorHealthStatus { healthy, degraded, unavailable, unverified }

class SensorDiagnostic {
  final String name;
  final String hardware;
  final SensorHealthStatus status;
  final String detail;
  final DateTime? lastValidAt;

  const SensorDiagnostic({
    required this.name,
    required this.hardware,
    required this.status,
    required this.detail,
    this.lastValidAt,
  });
}

class SystemHealthSnapshot {
  final int overallScore; // 0..100
  final FreshnessStatus freshness;
  final DateTime? esp32LastSeen;
  final MqttHealthSnapshot mqtt;
  final SupabaseSyncHealth supabase;
  final BleHealthSnapshot ble;
  final double? avgDeliveryIntervalSec;
  final double? missingTelemetryPct;
  final List<SensorDiagnostic> sensors;

  const SystemHealthSnapshot({
    required this.overallScore,
    required this.freshness,
    required this.esp32LastSeen,
    required this.mqtt,
    required this.supabase,
    required this.ble,
    required this.avgDeliveryIntervalSec,
    required this.missingTelemetryPct,
    required this.sensors,
  });
}

class EffectiveTelemetryState {
  final SolarTelemetry reading;
  final SolarTelemetry? localReading;
  final bool cloudLive;
  final bool bluetoothEnabled;
  final bool bluetoothConnecting;
  final bool bluetoothError;
  final TelemetryLinkSource source;
  final FreshnessStatus freshness;
  final DateTime? esp32LastSeen;
  final BatterySocEstimate socEstimate;
  final BatteryFlowState batteryFlow;
  final SolarPerformanceReport solarReport;
  final BackupRuntimePrediction runtimePrediction;
  final SystemHealthSnapshot systemHealth;

  const EffectiveTelemetryState({
    required this.reading,
    required this.localReading,
    required this.cloudLive,
    required this.bluetoothEnabled,
    required this.bluetoothConnecting,
    required this.bluetoothError,
    required this.source,
    required this.freshness,
    required this.esp32LastSeen,
    required this.socEstimate,
    required this.batteryFlow,
    required this.solarReport,
    required this.runtimePrediction,
    required this.systemHealth,
  });

  bool get isLive =>
      freshness == FreshnessStatus.live || freshness == FreshnessStatus.delayed;

  bool get isUsingBle => source == TelemetryLinkSource.bluetoothLive;

  bool get hasAnyReading => reading.hasAnyReading;

  BatteryTrend get batteryTrend {
    switch (batteryFlow) {
      case BatteryFlowState.charging:
      case BatteryFlowState.estimatedCharging:
        return BatteryTrend.charging;
      case BatteryFlowState.discharging:
      case BatteryFlowState.estimatedDischarging:
        return BatteryTrend.discharging;
      case BatteryFlowState.standby:
      case BatteryFlowState.unknown:
        return BatteryTrend.standby;
    }
  }
}

/// Stateful provider holding the smoothed SoC & flow hysteresis session.
final _batteryEstimatorProvider = Provider<BatteryEstimator>((ref) {
  return BatteryEstimator();
});

final _lastEsp32SeenProvider = Provider<_LastSeenTracker>((ref) {
  return _LastSeenTracker();
});

class _LastSeenTracker {
  DateTime? lastSeen;
  DateTime? lastValidSolarAt;
  DateTime? lastValidBatteryAt;
  DateTime? lastValidAcAt;
}

/// Unified live telemetry + intelligence provider combining Cloud (MQTT + Supabase),
/// BLE backup, smoothed SoC estimation, 6-state flow detection, Peukert runtime,
/// 360Wp solar analysis, and sensor/transport diagnostics.
final effectiveTelemetryProvider = Provider<EffectiveTelemetryState>((ref) {
  final cloudAsync = ref.watch(supabaseServiceProvider);
  final bleEnabled = ref.watch(bleEnabledProvider);
  final bleAsync = bleEnabled ? ref.watch(homeBleProvider) : null;
  final mqttHealth = ref.watch(mqttHealthProvider);
  final supaHealth = ref.watch(supabaseSyncHealthProvider);
  final bleHealth = ref.watch(bleHealthProvider);
  final config =
      ref.watch(batteryConfigProvider).value ?? const BatteryConfig();
  final ksebThreshold = ref.watch(gridVoltageThresholdProvider);
  final history = ref.watch(telemetryHistoryProvider).value;
  final todaySummary = ref.watch(analyticsSummaryProvider(AnalyticsPeriod.day)).value;
  final yesterdaySummary = ref.watch(yesterdaySolarSummaryProvider).value;
  final sunState =
      ref.watch(sunTrackingProvider).value ?? SunTrackingState.initial();
  final refreshRate = ref.watch(dataRefreshRateProvider);

  final estimator = ref.watch(_batteryEstimatorProvider);
  final tracker = ref.watch(_lastEsp32SeenProvider);

  final cloudReading = cloudAsync.value;
  final localReading = bleAsync?.value;
  final cloudFresh = cloudReading?.isFresh == true;
  final bleFresh = localReading?.isFresh == true;

  final useBle = !cloudFresh && bleFresh;
  final effective = useBle
      ? localReading!
      : (cloudReading != null && cloudReading.hasAnyReading)
          ? cloudReading
          : (localReading ?? const SolarTelemetry());

  // Track real (non-cache) last seen timestamps
  if (effective.sourceTransport != 'cache' && effective.createdAt != null) {
    if (tracker.lastSeen == null ||
        effective.createdAt!.isAfter(tracker.lastSeen!)) {
      tracker.lastSeen = effective.createdAt;
    }
    if (effective.solarValid == true) {
      tracker.lastValidSolarAt = effective.createdAt;
    }
    if (effective.batteryVoltageValid) {
      tracker.lastValidBatteryAt = effective.createdAt;
    }
    if (effective.gridValid == true) {
      tracker.lastValidAcAt = effective.createdAt;
    }
  }

  // Feed live telemetry into relay command state machine for physical verification
  if (effective.isFresh) {
    Future<void>.microtask(() {
      ref.read(relayCommandProvider.notifier).observeTelemetry(effective);
    });
  }

  final liveWindow = refreshRate == DataRefreshRate.eco
      ? const Duration(seconds: 35)
      : const Duration(seconds: 20);
  final delayedWindow = refreshRate == DataRefreshRate.eco
      ? const Duration(seconds: 65)
      : const Duration(seconds: 45);

  final freshness = effective.freshnessFor(
    liveWindow: liveWindow,
    delayedWindow: delayedWindow,
  );

  final TelemetryLinkSource source;
  if (cloudFresh) {
    source = TelemetryLinkSource.cloudLive;
  } else if (bleFresh) {
    source = TelemetryLinkSource.bluetoothLive;
  } else if (effective.hasAnyReading) {
    source = TelemetryLinkSource.cached;
  } else {
    source = TelemetryLinkSource.connecting;
  }

  final socEstimate = estimator.estimateSoc(
    effective,
    config,
    ksebThreshold: ksebThreshold,
    recentHistory: history,
  );
  final batteryFlow = estimator.classifyFlowState(
    effective,
    history,
    config,
    ksebThreshold: ksebThreshold,
  );

  final dailyKwh = todaySummary?.totalProductionKwh ?? 0.0;
  final dailyPeakW = todaySummary?.peakSolarWatts ?? effective.displaySolarPower;
  final solarReport = SolarAnalyzer.analyze(
    current: effective,
    config: config,
    sunProgress: sunState.sunProgress,
    isNight: sunState.isNight,
    dailySolarKwh: dailyKwh,
    dailyPeakWatts: dailyPeakW,
    yesterdaySolarKwh: yesterdaySummary?.solarKwh,
    recentHistory: history,
  );

  final confirmedInverterW = effective.inverterAcPower(ksebThreshold);
  final runtimePrediction = BatteryEstimator.predictRuntime(
    socEstimate: socEstimate,
    config: config,
    acLoadWatts: confirmedInverterW,
    solarPowerWatts: effective.solarValid != false
        ? effective.displaySolarPower
        : 0.0,
  );

  final systemHealth = _buildSystemHealth(
    reading: effective,
    freshness: freshness,
    tracker: tracker,
    mqtt: mqttHealth,
    supa: supaHealth,
    ble: bleHealth,
    history: history,
    todaySummary: todaySummary,
  );

  return EffectiveTelemetryState(
    reading: effective,
    localReading: localReading,
    cloudLive: cloudFresh,
    bluetoothEnabled: bleEnabled,
    bluetoothConnecting: bleEnabled && bleAsync?.isLoading == true,
    bluetoothError: bleEnabled && bleAsync?.hasError == true,
    source: source,
    freshness: freshness,
    esp32LastSeen: tracker.lastSeen ?? effective.createdAt,
    socEstimate: socEstimate,
    batteryFlow: batteryFlow,
    solarReport: solarReport,
    runtimePrediction: runtimePrediction,
    systemHealth: systemHealth,
  );
});

SystemHealthSnapshot _buildSystemHealth({
  required SolarTelemetry reading,
  required FreshnessStatus freshness,
  required _LastSeenTracker tracker,
  required MqttHealthSnapshot mqtt,
  required SupabaseSyncHealth supa,
  required BleHealthSnapshot ble,
  required List<SolarTelemetry>? history,
  required AnalyticsSummary? todaySummary,
}) {
  // Compute observed mean telemetry interval from recent history
  double? avgInterval;
  if (history != null && history.length >= 3) {
    final tsList = history
        .where((e) => e.createdAt != null)
        .map((e) => e.createdAt!.toUtc())
        .toList()
      ..sort();
    if (tsList.length >= 2) {
      final diffs = <double>[];
      for (var i = 1; i < tsList.length; i++) {
        final d = tsList[i].difference(tsList[i - 1]).inMilliseconds / 1000.0;
        if (d > 0.2 && d <= 60.0) diffs.add(d);
      }
      if (diffs.isNotEmpty) {
        avgInterval = diffs.reduce((a, b) => a + b) / diffs.length;
      }
    }
  }

  final sensors = <SensorDiagnostic>[
    SensorDiagnostic(
      name: 'Solar Voltage Divider',
      hardware: 'GPIO 35 ADC',
      status: reading.solarValid == true
          ? (reading.solarVoltage > 55.0
              ? SensorHealthStatus.degraded
              : SensorHealthStatus.healthy)
          : SensorHealthStatus.unavailable,
      detail: reading.solarValid == true
          ? '${reading.solarVoltage.toStringAsFixed(1)} V raw'
          : 'No valid solar voltage reading',
      lastValidAt: tracker.lastValidSolarAt,
    ),
    SensorDiagnostic(
      name: 'Solar Current Sensor',
      hardware: 'ACS712 30A (GPIO 32)',
      status: reading.solarValid == true
          ? ((reading.solarVoltage < 5.0 && reading.solarCurrent > 0.5)
              ? SensorHealthStatus.degraded
              : SensorHealthStatus.healthy)
          : SensorHealthStatus.unavailable,
      detail: reading.solarValid == true
          ? ((reading.solarVoltage < 5.0 && reading.solarCurrent > 0.5)
              ? 'Zero-offset drift suspected (${reading.solarCurrent.toStringAsFixed(2)} A @ <5V)'
              : '${reading.solarCurrent.toStringAsFixed(2)} A (solar input only)')
          : 'No valid solar current reading',
      lastValidAt: tracker.lastValidSolarAt,
    ),
    SensorDiagnostic(
      name: 'Battery Voltage Sensor',
      hardware: 'GPIO 34 ADC (12V Bank)',
      status: reading.batteryVoltageValid
          ? (reading.batteryVoltage > 15.2 || reading.batteryVoltage < 9.5
              ? SensorHealthStatus.degraded
              : SensorHealthStatus.healthy)
          : SensorHealthStatus.unavailable,
      detail: reading.batteryVoltageValid
          ? '${reading.batteryVoltage.toStringAsFixed(2)} V (no battery shunt installed)'
          : 'Battery voltage unavailable',
      lastValidAt: tracker.lastValidBatteryAt,
    ),
    SensorDiagnostic(
      name: 'AC Power Meter',
      hardware: 'PZEM-004T v3.0 (Inverter Out)',
      status: reading.gridValid == true
          ? (reading.gridAvailable && !reading.hasValidAcActivePower
              ? SensorHealthStatus.degraded
              : SensorHealthStatus.healthy)
          : SensorHealthStatus.unavailable,
      detail: reading.gridValid == true
          ? (reading.gridAvailable
              ? '${reading.gridVoltage.toStringAsFixed(1)} V · ${reading.gridPower.toStringAsFixed(0)} W'
              : 'AC output off (0 V)')
          : 'PZEM-004T reading unavailable',
      lastValidAt: tracker.lastValidAcAt,
    ),
    SensorDiagnostic(
      name: 'Grid Relay & Control',
      hardware: 'GPIO 4 Relay',
      status: reading.relayStatus != null
          ? SensorHealthStatus.healthy
          : SensorHealthStatus.unverified,
      detail: reading.relayStatus != null
          ? (reading.relayStatus! ? 'Relay ON' : 'Relay OFF') +
              (reading.autoMode == true ? ' · Auto' : ' · Manual')
          : 'Relay telemetry not reported in last packet',
      lastValidAt: reading.relayStatus != null ? reading.createdAt : null,
    ),
  ];

  // Overall score (0..100) weighted by freshness + sensor health + sync
  var score = 100;
  if (freshness == FreshnessStatus.delayed) score -= 12;
  if (freshness == FreshnessStatus.stale) score -= 30;
  if (freshness == FreshnessStatus.offline) score -= 50;
  if (freshness == FreshnessStatus.unavailable) score -= 65;

  for (final s in sensors) {
    if (s.status == SensorHealthStatus.degraded) score -= 10;
    if (s.status == SensorHealthStatus.unavailable) score -= 15;
  }
  if (supa.consecutiveFailures > 0) score -= 10;
  if (mqtt.recentReconnects >= 4) score -= 10;

  final missingPct = todaySummary != null && todaySummary.totalReadings > 0
      ? (100.0 - todaySummary.coveragePercent).clamp(0.0, 100.0)
      : null;

  return SystemHealthSnapshot(
    overallScore: score.clamp(0, 100),
    freshness: freshness,
    esp32LastSeen: tracker.lastSeen ?? reading.createdAt,
    mqtt: mqtt,
    supabase: supa,
    ble: ble,
    avgDeliveryIntervalSec: avgInterval,
    missingTelemetryPct: missingPct,
    sensors: sensors,
  );
}
