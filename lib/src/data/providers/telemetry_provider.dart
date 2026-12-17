import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/measurement_quality.dart';
import '../../domain/models/solar_telemetry.dart';
import '../../domain/models/v6_diagnostics.dart';
import '../../domain/services/battery_estimator.dart';
import '../../domain/services/solar_analyzer.dart';
import '../../domain/services/solar_position.dart';
import '../services/home_ble_service.dart';
import '../services/mqtt_service.dart';
import '../services/sun_tracking_service.dart';
import '../services/supabase_service.dart';
import 'battery_config_provider.dart';
import 'ota_session_provider.dart';
import 'solar_site_provider.dart';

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

/// 10-state explicit device & transport availability model.
enum DeviceAvailabilityState {
  online('Device Online'),
  bluetoothOnly('Reachable via Bluetooth Only'),
  cloudDelayed('Cloud Telemetry Delayed'),
  wifiDisconnected('Wi-Fi Disconnected'),
  internetUnavailable('Internet Unavailable'),
  supabaseUnavailable('Supabase Unavailable'),
  firmwareUpdating('Firmware Updating'),
  sensorFailure('Sensor Failure'),
  offline('Device Offline'),
  unknown('Status Unknown');

  final String label;
  const DeviceAvailabilityState(this.label);
}

class CloudFreshnessThresholdNotifier extends Notifier<int> {
  @override
  int build() => 20; // configurable freshness threshold (default 20s for 5s upload target)
  void setSeconds(int sec) => state = sec.clamp(8, 120);
}

final cloudFreshnessThresholdProvider =
    NotifierProvider<CloudFreshnessThresholdNotifier, int>(
      CloudFreshnessThresholdNotifier.new,
    );

class SensorDiagnostic {
  final String name;
  final String hardware;
  final SensorHealthStatus status;
  final MeasurementQuality quality;
  final String detail;
  final String? explanation;
  final List<String> faultTags;
  final DateTime? lastValidAt;
  final double? rawAdcVoltage;
  final double? adcMedianMv;
  final double? adcSpreadMv;
  final double? calibrationValue;
  final int? invalidCount;
  final int? invalidStreak;
  final String? rawFaultCode;

  const SensorDiagnostic({
    required this.name,
    required this.hardware,
    required this.status,
    this.quality = MeasurementQuality.valid,
    required this.detail,
    this.explanation,
    this.faultTags = const [],
    this.lastValidAt,
    this.rawAdcVoltage,
    this.adcMedianMv,
    this.adcSpreadMv,
    this.calibrationValue,
    this.invalidCount,
    this.invalidStreak,
    this.rawFaultCode,
  });
}

class SystemHealthSnapshot {
  final int overallScore; // 0..100
  final FreshnessStatus freshness;
  final DeviceAvailabilityState availabilityState;
  final String availabilityReason;
  final DateTime? esp32LastSeen;
  final MqttHealthSnapshot mqtt;
  final SupabaseSyncHealth supabase;
  final RealtimeHealthSnapshot realtime;
  final BleHealthSnapshot ble;
  final OtaSessionState otaSession;
  final V6Diagnostics? v6;
  final double? avgDeliveryIntervalSec;
  final double? missingTelemetryPct;
  final List<SensorDiagnostic> sensors;
  final List<({DateTime at, double tempC})> chipTempHistory;

  const SystemHealthSnapshot({
    required this.overallScore,
    required this.freshness,
    this.availabilityState = DeviceAvailabilityState.unknown,
    this.availabilityReason = '',
    required this.esp32LastSeen,
    required this.mqtt,
    required this.supabase,
    this.realtime = const RealtimeHealthSnapshot(),
    required this.ble,
    this.otaSession = const OtaSessionState(),
    this.v6,
    required this.avgDeliveryIntervalSec,
    required this.missingTelemetryPct,
    required this.sensors,
    this.chipTempHistory = const [],
  });
}

class DeviceAvailabilityClassifier {
  const DeviceAvailabilityClassifier._();

  /// Picks the freshest valid telemetry between Cloud and BLE so staler Cloud
  /// data never overwrites newer Bluetooth measurements.
  static ({SolarTelemetry effective, TelemetryLinkSource source})
  selectFreshestSource({
    required SolarTelemetry? cloud,
    required SolarTelemetry? ble,
    required int freshThresholdSec,
    DateTime? nowUtc,
  }) {
    final now = (nowUtc ?? DateTime.now()).toUtc();
    final cloudValid = cloud != null && cloud.hasAnyReading;
    final bleValid = ble != null && ble.hasAnyReading;
    final liveWindow = Duration(seconds: freshThresholdSec);
    final cloudFresh =
        cloudValid &&
        cloud.freshnessFor(liveWindow: liveWindow, now: now) !=
            FreshnessStatus.offline &&
        cloud.freshnessFor(liveWindow: liveWindow, now: now) !=
            FreshnessStatus.stale &&
        cloud.sourceTransport != 'cache';
    final bleFresh =
        bleValid &&
        ble.freshnessFor(liveWindow: liveWindow, now: now) !=
            FreshnessStatus.offline &&
        ble.freshnessFor(liveWindow: liveWindow, now: now) !=
            FreshnessStatus.stale;

    if (bleFresh && cloudFresh) {
      final bleTs = ble.createdAt?.toUtc();
      final cloudTs = cloud.createdAt?.toUtc();
      if (bleTs != null &&
          cloudTs != null &&
          !cloudTs.isAfter(bleTs.add(const Duration(seconds: 1)))) {
        return (effective: ble, source: TelemetryLinkSource.bluetoothLive);
      }
      return (effective: cloud, source: TelemetryLinkSource.cloudLive);
    }
    if (bleFresh) {
      return (effective: ble, source: TelemetryLinkSource.bluetoothLive);
    }
    if (cloudFresh) {
      return (effective: cloud, source: TelemetryLinkSource.cloudLive);
    }
    if (bleValid &&
        (!cloudValid ||
            (ble.createdAt != null &&
                cloud.createdAt != null &&
                ble.createdAt!.isAfter(cloud.createdAt!)))) {
      return (effective: ble, source: TelemetryLinkSource.bluetoothLive);
    }
    if (cloudValid) {
      return (effective: cloud, source: TelemetryLinkSource.cached);
    }
    return (
      effective: const SolarTelemetry(),
      source: TelemetryLinkSource.connecting,
    );
  }

  /// Classifies overall availability without falsely marking ESP32 offline when MQTT is disabled.
  static ({DeviceAvailabilityState state, String reason}) classify({
    required SolarTelemetry reading,
    required FreshnessStatus freshness,
    required bool cloudLive,
    required bool bleLive,
    required SupabaseSyncHealth supabase,
    required OtaSessionState ota,
    required List<SensorDiagnostic> sensors,
    bool isDaylight = true,
  }) {
    final v6 = reading.v6Diagnostics;
    if (ota.isBusy || v6?.bleOtaActive == true) {
      return (
        state: DeviceAvailabilityState.firmwareUpdating,
        reason: ota.stageLabel ?? 'Firmware OTA update in progress',
      );
    }

    if (bleLive && !cloudLive) {
      final httpFail = v6?.httpPostCode != null && v6!.httpPostCode! >= 400;
      if (v6 != null &&
          v6.wifiDisconnectCount != null &&
          v6.wifiDisconnectCount! > 0 &&
          (v6.wifiGotIpCount ?? 1) == 0) {
        return (
          state: DeviceAvailabilityState.wifiDisconnected,
          reason:
              'Reachable over Bluetooth; ESP32 Wi-Fi has no active AP link.',
        );
      }
      if (httpFail || supabase.consecutiveFailures >= 3) {
        return (
          state: DeviceAvailabilityState.supabaseUnavailable,
          reason:
              'Reachable over Bluetooth; cloud endpoint unreachable or rejecting posts.',
        );
      }
      return (
        state: DeviceAvailabilityState.bluetoothOnly,
        reason:
            'Live via Bluetooth LE while cloud telemetry is delayed or offline.',
      );
    }

    if (freshness == FreshnessStatus.live) {
      final criticalFault = sensors.any(
        (s) =>
            s.status == SensorHealthStatus.unavailable &&
            // Do not flag expected night solar divider low cutoff as system-wide sensor failure
            !(s.name.startsWith('Solar') && !isDaylight),
      );
      if (criticalFault) {
        return (
          state: DeviceAvailabilityState.sensorFailure,
          reason:
              'Gateway online, but one or more sensors report fault/unavailable readings.',
        );
      }
      return (
        state: DeviceAvailabilityState.online,
        reason: v6?.mqttEnabled == false
            ? 'Online via Supabase Realtime (MQTT intentionally disabled in V6.2).'
            : 'Online with live cloud/stream telemetry.',
      );
    }

    if (freshness == FreshnessStatus.delayed) {
      if (supabase.consecutiveFailures >= 2) {
        return (
          state: DeviceAvailabilityState.supabaseUnavailable,
          reason:
              'App could not reach Supabase REST/Realtime on recent attempts.',
        );
      }
      return (
        state: DeviceAvailabilityState.cloudDelayed,
        reason:
            'Last telemetry exceeds freshness target; awaiting next ESP32 post.',
      );
    }

    if (freshness == FreshnessStatus.stale) {
      if (supabase.consecutiveFailures >= 3) {
        return (
          state: DeviceAvailabilityState.internetUnavailable,
          reason:
              'Cloud fetches failing repeatedly — check internet/Supabase reachability.',
        );
      }
      return (
        state: DeviceAvailabilityState.cloudDelayed,
        reason: 'Cloud telemetry is stale beyond normal 5s logging cadence.',
      );
    }

    if (freshness == FreshnessStatus.offline) {
      if (supabase.consecutiveFailures >= 3) {
        return (
          state: DeviceAvailabilityState.supabaseUnavailable,
          reason:
              'Cloud unreachable from app (${supabase.consecutiveFailures} failed syncs).',
        );
      }
      return (
        state: DeviceAvailabilityState.offline,
        reason: 'No telemetry received from ESP32 over cloud or Bluetooth.',
      );
    }

    return (
      state: DeviceAvailabilityState.unknown,
      reason: 'Awaiting initial gateway handshake or cached snapshot.',
    );
  }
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
  final SunTrackingState sunState;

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
    required this.sunState,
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
  DateTime? lastValidCurrentAt;
  DateTime? lastValidBatteryAt;
  DateTime? lastValidAcAt;
  final List<({DateTime at, double tempC})> chipTempHistory = [];

  void recordChipTemp(DateTime at, double tempC) {
    if (chipTempHistory.isNotEmpty && !at.isAfter(chipTempHistory.last.at)) {
      return;
    }
    chipTempHistory.add((at: at, tempC: tempC));
    if (chipTempHistory.length > 60) {
      chipTempHistory.removeRange(0, chipTempHistory.length - 60);
    }
  }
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
  final realtimeHealth = ref.watch(realtimeHealthProvider);
  final bleHealth = ref.watch(bleHealthProvider);
  final otaSession = ref.watch(otaSessionProvider);
  final config =
      ref.watch(batteryConfigProvider).value ?? const BatteryConfig();
  final siteConfig =
      ref.watch(solarSiteProvider).value ?? const SolarSiteConfig();
  final ksebThreshold = ref.watch(gridVoltageThresholdProvider);
  final freshThresholdSec = ref.watch(cloudFreshnessThresholdProvider);
  final history = ref.watch(telemetryHistoryProvider).value;
  final todaySummary = ref
      .watch(analyticsSummaryProvider(AnalyticsPeriod.day))
      .value;
  final yesterdaySummary = ref.watch(yesterdaySolarSummaryProvider).value;
  final sunState =
      ref.watch(sunTrackingProvider).value ??
      SunTrackingState.initial(siteConfig);
  final refreshRate = ref.watch(dataRefreshRateProvider);

  final estimator = ref.watch(_batteryEstimatorProvider);
  final tracker = ref.watch(_lastEsp32SeenProvider);

  final cloudReading = cloudAsync.value;
  final localReading = bleAsync?.value;
  final picked = DeviceAvailabilityClassifier.selectFreshestSource(
    cloud: cloudReading,
    ble: localReading,
    freshThresholdSec: refreshRate == DataRefreshRate.eco
        ? 35
        : freshThresholdSec,
  );
  final effective = picked.effective;
  final source = picked.source;

  final v6 = effective.v6Diagnostics;
  final cloudFresh =
      cloudReading != null &&
      cloudReading.hasAnyReading &&
      cloudReading.sourceTransport != 'cache' &&
      cloudReading.isFresh;
  final bleFresh =
      localReading != null &&
      localReading.hasAnyReading &&
      localReading.isFresh;

  // Track real (non-cache) last seen timestamps and thermal trend
  if (effective.sourceTransport != 'cache' && effective.createdAt != null) {
    final ts = effective.createdAt!;
    if (tracker.lastSeen == null || ts.isAfter(tracker.lastSeen!)) {
      tracker.lastSeen = ts;
    }
    if (effective.hasSolarVoltage) tracker.lastValidSolarAt = ts;
    if (effective.hasSolarCurrent) tracker.lastValidCurrentAt = ts;
    if (effective.batteryVoltageValid) tracker.lastValidBatteryAt = ts;
    if (effective.gridValid == true) tracker.lastValidAcAt = ts;
    if (v6 != null && v6.hasValidChipTemperature) {
      tracker.recordChipTemp(ts, v6.chipTemperatureC!);
    }
  }

  // Feed live telemetry into relay command state machine (unless OTA in progress)
  if (effective.isFresh && !otaSession.isBusy) {
    Future<void>.microtask(() {
      ref.read(relayCommandProvider.notifier).observeTelemetry(effective);
    });
  }

  final liveWindow = Duration(
    seconds: refreshRate == DataRefreshRate.eco ? 35 : freshThresholdSec,
  );
  final delayedWindow = Duration(
    seconds: refreshRate == DataRefreshRate.eco
        ? 70
        : freshThresholdSec * 2 + 5,
  );

  final freshness = effective.freshnessFor(
    liveWindow: liveWindow,
    delayedWindow: delayedWindow,
  );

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
  final dailyPeakW =
      todaySummary?.peakSolarWatts ?? effective.displaySolarPower;
  final solarReport = SolarAnalyzer.analyze(
    current: effective,
    config: config,
    sunProgress: sunState.sunProgress,
    isNight: sunState.isNight,
    dailySolarKwh: dailyKwh,
    dailyPeakWatts: dailyPeakW,
    yesterdaySolarKwh: yesterdaySummary?.solarKwh,
    recentHistory: history,
    cloudCoverPct: sunState.cloudCoverPct,
    weatherLabel: sunState.weatherLabel,
    isHeavyCloudOrRain: sunState.isHeavyCloudOrRain,
    cloudTransmittance: sunState.cloudTransmittance,
    shortwaveRadiationWm2: sunState.shortwaveRadiationWm2,
    directNormalIrradianceWm2: sunState.directNormalIrradianceWm2,
    diffuseRadiationWm2: sunState.diffuseRadiationWm2,
    globalTiltedIrradianceWm2: sunState.globalTiltedIrradianceWm2,
    ambientTempC: sunState.temperatureC,
    astroState: sunState.astro,
    siteConfig: siteConfig,
    isTelemetryStale:
        freshness == FreshnessStatus.stale ||
        freshness == FreshnessStatus.offline,
  );

  final confirmedInverterW = effective.inverterAcPower(ksebThreshold);
  final runtimePrediction = BatteryEstimator.predictRuntime(
    socEstimate: socEstimate,
    config: config,
    acLoadWatts: confirmedInverterW,
    solarPowerWatts: effective.solarValid != false && effective.hasSolarCurrent
        ? effective.displaySolarPower
        : 0.0,
  );

  final systemHealth = _buildSystemHealth(
    reading: effective,
    freshness: freshness,
    cloudLive: cloudFresh,
    bleLive: bleFresh,
    isDaylight: !sunState.isNight,
    tracker: tracker,
    mqtt: mqttHealth,
    supa: supaHealth,
    realtime: realtimeHealth,
    ble: bleHealth,
    ota: otaSession,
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
    sunState: sunState,
  );
});

SystemHealthSnapshot _buildSystemHealth({
  required SolarTelemetry reading,
  required FreshnessStatus freshness,
  required bool cloudLive,
  required bool bleLive,
  required bool isDaylight,
  required _LastSeenTracker tracker,
  required MqttHealthSnapshot mqtt,
  required SupabaseSyncHealth supa,
  required RealtimeHealthSnapshot realtime,
  required BleHealthSnapshot ble,
  required OtaSessionState ota,
  required List<SolarTelemetry>? history,
  required AnalyticsSummary? todaySummary,
}) {
  final v6 = reading.v6Diagnostics;
  double? avgInterval;
  if (history != null && history.length >= 3) {
    final tsList =
        history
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

  final solarFaultTags = SensorFaultTranslator.detectFaultTags(
    faultCode: v6?.solarFault,
    adcVoltage: v6?.solarAdcV,
    calibrationMultiplier: v6?.solarVoltageMultiplier,
    isValid: reading.hasSolarVoltage,
  );
  final solarExpl = SensorFaultTranslator.explainFaultCode(
    v6?.solarFault,
    sensorName: 'Solar Voltage Divider',
    isDaylight: isDaylight,
  );

  final currentNoisy = v6?.currentAdcNoisy == true;
  final currentFaultTags = SensorFaultTranslator.detectFaultTags(
    faultCode: v6?.currentFault,
    isNoisy: currentNoisy,
    adcVoltage: v6?.currentAdcV,
    calibrationMultiplier: v6?.currentSensitivityVPerA,
    isValid: reading.hasSolarCurrent,
  );
  final currentExpl = SensorFaultTranslator.explainFaultCode(
    v6?.currentFault,
    sensorName: 'ACS712 Solar Current',
    isNoisy: currentNoisy,
    isDaylight: isDaylight,
  );

  final battNoisy = v6?.batteryAdcNoisy == true;
  final battTags = SensorFaultTranslator.detectFaultTags(
    isNoisy: battNoisy,
    adcVoltage: v6?.batteryAdcV,
    calibrationMultiplier: v6?.batteryVoltageMultiplier,
    isValid: reading.batteryVoltageValid,
  );

  final pzemTags = SensorFaultTranslator.detectFaultTags(
    isValid: reading.gridValid == true,
  );

  final sensors = <SensorDiagnostic>[
    SensorDiagnostic(
      name: 'ACS712 Solar Current',
      hardware: 'ACS712 30A (GPIO 32)',
      status: !reading.hasSolarCurrent
          ? (!isDaylight
                ? SensorHealthStatus.unverified
                : SensorHealthStatus.unavailable)
          : (currentNoisy || currentFaultTags.isNotEmpty)
          ? SensorHealthStatus.degraded
          : SensorHealthStatus.healthy,
      quality: reading.solarCurrentQuality(isDaylight: isDaylight),
      detail: reading.hasSolarCurrent
          ? '${reading.solarCurrent.toStringAsFixed(2)} A'
          : (!isDaylight
                ? 'Idle / below ADC threshold at night'
                : 'Sensor unavailable'),
      explanation: currentExpl,
      faultTags: currentFaultTags,
      lastValidAt: tracker.lastValidCurrentAt ?? tracker.lastValidSolarAt,
      rawAdcVoltage: v6?.currentAdcV,
      adcMedianMv: v6?.currentAdcMedianMv,
      adcSpreadMv: v6?.currentAdcSpreadMv,
      calibrationValue: v6?.currentZeroV,
      invalidCount: v6?.currentInvalidCount,
      invalidStreak: v6?.currentInvalidStreak,
      rawFaultCode: v6?.currentFault,
    ),
    SensorDiagnostic(
      name: 'Solar Voltage Divider',
      hardware: 'GPIO 35 ADC',
      status: !reading.hasSolarVoltage
          ? (!isDaylight
                ? SensorHealthStatus.unverified
                : SensorHealthStatus.unavailable)
          : (reading.solarVoltage > 55.0 || solarFaultTags.isNotEmpty)
          ? SensorHealthStatus.degraded
          : SensorHealthStatus.healthy,
      quality: reading.solarVoltageQuality(isDaylight: isDaylight),
      detail: reading.hasSolarVoltage
          ? '${reading.solarVoltage.toStringAsFixed(1)} V'
          : (!isDaylight ? 'Below threshold (night)' : 'Sensor unavailable'),
      explanation: solarExpl,
      faultTags: solarFaultTags,
      lastValidAt: tracker.lastValidSolarAt,
      rawAdcVoltage: v6?.solarAdcV,
      adcMedianMv: v6?.solarAdcMedianMv,
      adcSpreadMv: v6?.solarAdcSpreadMv,
      calibrationValue: v6?.solarVoltageMultiplier,
      invalidCount: v6?.solarInvalidCount,
      rawFaultCode: v6?.solarFault,
    ),
    SensorDiagnostic(
      name: 'Battery Voltage Sensor',
      hardware: 'GPIO 34 ADC (12V Bank)',
      status: !reading.batteryVoltageValid
          ? SensorHealthStatus.unavailable
          : (battNoisy ||
                reading.batteryVoltage > 15.2 ||
                reading.batteryVoltage < 9.5)
          ? SensorHealthStatus.degraded
          : SensorHealthStatus.healthy,
      quality: reading.batteryVoltageQuality(),
      detail: reading.batteryVoltageValid
          ? '${reading.batteryVoltage.toStringAsFixed(2)} V (no DC shunt)'
          : 'Unavailable',
      explanation: battNoisy
          ? 'Battery divider ADC spread is elevated (${v6?.batteryAdcSpreadMv?.toStringAsFixed(0)} mV).'
          : 'Reading 12V battery terminal voltage cleanly.',
      faultTags: battTags,
      lastValidAt: tracker.lastValidBatteryAt,
      rawAdcVoltage: v6?.batteryAdcV,
      adcMedianMv: v6?.batteryAdcMedianMv,
      adcSpreadMv: v6?.batteryAdcSpreadMv,
      calibrationValue: v6?.batteryVoltageMultiplier,
      invalidCount: v6?.batteryInvalidCount,
    ),
    SensorDiagnostic(
      name: 'PZEM-004T AC Sensor',
      hardware: 'PZEM-004T v3.0 (UART)',
      status: reading.gridValid == true
          ? (reading.gridAvailable && !reading.hasValidAcActivePower
                ? SensorHealthStatus.degraded
                : SensorHealthStatus.healthy)
          : SensorHealthStatus.unavailable,
      quality: reading.pzemQuality(),
      detail: reading.gridValid == true
          ? (reading.gridAvailable
                ? '${reading.gridVoltage.toStringAsFixed(1)} V · ${reading.gridCurrent.toStringAsFixed(2)} A · ${reading.gridPower.toStringAsFixed(0)} W'
                : 'AC output off (0 V)')
          : 'PZEM-004T unavailable',
      explanation: reading.gridValid == true
          ? 'AC RMS telemetry frames decoded cleanly.'
          : 'PZEM UART frame missing or AC side offline.',
      faultTags: pzemTags,
      lastValidAt: tracker.lastValidAcAt,
      invalidCount: v6?.acInvalidCount,
    ),
  ];

  final avail = DeviceAvailabilityClassifier.classify(
    reading: reading,
    freshness: freshness,
    cloudLive: cloudLive,
    bleLive: bleLive,
    supabase: supa,
    ota: ota,
    sensors: sensors,
    isDaylight: isDaylight,
  );

  // Score ignores disabled MQTT in V6.2 and normal night solar cutoff!
  var score = 100;
  if (freshness == FreshnessStatus.delayed) score -= 12;
  if (freshness == FreshnessStatus.stale) score -= 28;
  if (freshness == FreshnessStatus.offline) score -= 50;
  if (freshness == FreshnessStatus.unavailable) score -= 60;

  for (final s in sensors) {
    if (s.status == SensorHealthStatus.degraded) score -= 10;
    if (s.status == SensorHealthStatus.unavailable) score -= 15;
  }
  if (supa.consecutiveFailures > 0) score -= 10;
  if (v6?.mqttEnabled == true && mqtt.recentReconnects >= 4) score -= 10;
  if (v6?.minFreeHeap != null && v6!.minFreeHeap! < 12000) score -= 10;

  final missingPct = todaySummary != null && todaySummary.totalReadings > 0
      ? (100.0 - todaySummary.coveragePercent).clamp(0.0, 100.0)
      : null;

  return SystemHealthSnapshot(
    overallScore: score.clamp(0, 100),
    freshness: freshness,
    availabilityState: avail.state,
    availabilityReason: avail.reason,
    esp32LastSeen: tracker.lastSeen ?? reading.createdAt,
    mqtt: mqtt,
    supabase: supa,
    realtime: realtime,
    ble: ble,
    otaSession: ota,
    v6: v6,
    avgDeliveryIntervalSec: avgInterval,
    missingTelemetryPct: missingPct,
    sensors: sensors,
    chipTempHistory: List.unmodifiable(tracker.chipTempHistory),
  );
}
