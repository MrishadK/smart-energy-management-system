import 'dart:math' as math;

import '../models/solar_telemetry.dart';
import 'kseb_tariff_engine.dart';
import 'solar_analyzer.dart';

enum AlertSeverity { info, warning, critical }

enum AlertCategory { electrical, sensor, connectivity, command }

enum AlertRuleId {
  sustainedLowBattery,
  criticalLowBattery,
  highBatteryVoltage,
  abnormalBatteryFluctuation,
  repeatedInvalidSensorReadings,
  suddenSolarLoss,
  unexpectedSolarVoltageCurrent,
  possibleAdcNoiseOrGrounding,
  excessiveInverterLoad,
  esp32Offline,
  repeatedMqttReconnects,
  prolongedSupabaseSyncFailure,
  relayCommandFailure,
  staleMeasurements,
  gridVoltageSurge,
  peakTariffHeavyLoad,
  possibleLoosePanelOrMc4,
}

class AlertThresholds {
  final double lowBatteryVolts;
  final double criticalBatteryVolts;
  final double highBatteryVolts;
  final double batteryJitterSpanVolts;
  final double maxInverterContinuousWatts; // 1350VA ~ 1080W @ 0.8PF
  final double gridSurgeVolts;
  final double peakTariffHeavyLoadWatts;
  final int loosePanelMinutes;
  final int offlineAfterSeconds;
  final int staleAfterSeconds;
  final int mqttStormReconnectThreshold;
  final int supabaseOutageSeconds;
  final int debounceSamples;

  const AlertThresholds({
    this.lowBatteryVolts = 11.6,
    this.criticalBatteryVolts = 11.0,
    this.highBatteryVolts = 14.8,
    this.batteryJitterSpanVolts = 0.85,
    this.maxInverterContinuousWatts = 1080.0,
    this.gridSurgeVolts = 250.0,
    this.peakTariffHeavyLoadWatts = 900.0,
    this.loosePanelMinutes = 30,
    this.offlineAfterSeconds = 90,
    this.staleAfterSeconds = 45,
    this.mqttStormReconnectThreshold = 4,
    this.supabaseOutageSeconds = 120,
    this.debounceSamples = 3,
  });

  AlertThresholds copyWith({
    double? lowBatteryVolts,
    double? criticalBatteryVolts,
    double? highBatteryVolts,
    double? batteryJitterSpanVolts,
    double? maxInverterContinuousWatts,
    double? gridSurgeVolts,
    double? peakTariffHeavyLoadWatts,
    int? loosePanelMinutes,
    int? offlineAfterSeconds,
    int? staleAfterSeconds,
    int? mqttStormReconnectThreshold,
    int? supabaseOutageSeconds,
    int? debounceSamples,
  }) {
    return AlertThresholds(
      lowBatteryVolts: lowBatteryVolts ?? this.lowBatteryVolts,
      criticalBatteryVolts: criticalBatteryVolts ?? this.criticalBatteryVolts,
      highBatteryVolts: highBatteryVolts ?? this.highBatteryVolts,
      batteryJitterSpanVolts:
          batteryJitterSpanVolts ?? this.batteryJitterSpanVolts,
      maxInverterContinuousWatts:
          maxInverterContinuousWatts ?? this.maxInverterContinuousWatts,
      gridSurgeVolts: gridSurgeVolts ?? this.gridSurgeVolts,
      peakTariffHeavyLoadWatts:
          peakTariffHeavyLoadWatts ?? this.peakTariffHeavyLoadWatts,
      loosePanelMinutes: loosePanelMinutes ?? this.loosePanelMinutes,
      offlineAfterSeconds: offlineAfterSeconds ?? this.offlineAfterSeconds,
      staleAfterSeconds: staleAfterSeconds ?? this.staleAfterSeconds,
      mqttStormReconnectThreshold:
          mqttStormReconnectThreshold ?? this.mqttStormReconnectThreshold,
      supabaseOutageSeconds:
          supabaseOutageSeconds ?? this.supabaseOutageSeconds,
      debounceSamples: debounceSamples ?? this.debounceSamples,
    );
  }
}

class SystemAlert {
  final AlertRuleId id;
  final AlertSeverity severity;
  final AlertCategory category;
  final String title;
  final String explanation;
  final String recommendation;
  final DateTime triggeredAt;
  final DateTime? resolvedAt;

  const SystemAlert({
    required this.id,
    required this.severity,
    required this.category,
    required this.title,
    required this.explanation,
    required this.recommendation,
    required this.triggeredAt,
    this.resolvedAt,
  });

  bool get isActive => resolvedAt == null;

  SystemAlert copyWith({DateTime? resolvedAt}) => SystemAlert(
    id: id,
    severity: severity,
    category: category,
    title: title,
    explanation: explanation,
    recommendation: recommendation,
    triggeredAt: triggeredAt,
    resolvedAt: resolvedAt ?? this.resolvedAt,
  );

  Map<String, dynamic> toJson() => {
    'id': id.name,
    'severity': severity.name,
    'category': category.name,
    'title': title,
    'explanation': explanation,
    'recommendation': recommendation,
    'triggeredAt': triggeredAt.toUtc().toIso8601String(),
    if (resolvedAt != null) 'resolvedAt': resolvedAt!.toUtc().toIso8601String(),
  };

  static SystemAlert? fromJson(Map<String, dynamic> json) {
    try {
      final id = AlertRuleId.values.byName(json['id'] as String);
      final sev = AlertSeverity.values.byName(json['severity'] as String);
      final cat = AlertCategory.values.byName(json['category'] as String);
      final triggered = DateTime.parse(json['triggeredAt'] as String);
      final resolved = json['resolvedAt'] != null
          ? DateTime.tryParse(json['resolvedAt'] as String)
          : null;
      return SystemAlert(
        id: id,
        severity: sev,
        category: cat,
        title: json['title'] as String,
        explanation: json['explanation'] as String,
        recommendation: json['recommendation'] as String,
        triggeredAt: triggered,
        resolvedAt: resolved,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Snapshot passed to [AlertEngine.evaluate].
class AlertEvaluationInput {
  final SolarTelemetry telemetry;
  final List<SolarTelemetry> rollingWindow;
  final SolarPerformanceReport? solarReport;
  final double ksebThreshold;
  final int mqttReconnectsInWindow;
  final DateTime? lastEsp32SeenUtc;
  final DateTime? lastSupabaseSyncUtc;
  final RelayCommandState? relayCommandState;
  final double? cloudCoverPct;
  final double? solarElevationDeg;
  final int zeroSolarDaylightMinutes;
  final DateTime nowUtc;

  const AlertEvaluationInput({
    required this.telemetry,
    required this.rollingWindow,
    this.solarReport,
    this.ksebThreshold = SolarTelemetry.defaultKsebVoltageThreshold,
    this.mqttReconnectsInWindow = 0,
    this.lastEsp32SeenUtc,
    this.lastSupabaseSyncUtc,
    this.relayCommandState,
    this.cloudCoverPct,
    this.solarElevationDeg,
    this.zeroSolarDaylightMinutes = 0,
    required this.nowUtc,
  });
}

class _RuleSpec {
  final AlertRuleId id;
  final AlertSeverity severity;
  final AlertCategory category;
  final String title;
  final String explanation;
  final String recommendation;
  final bool triggered;
  final bool cleared;
  final int requiredSamples;

  const _RuleSpec({
    required this.id,
    required this.severity,
    required this.category,
    required this.title,
    required this.explanation,
    required this.recommendation,
    required this.triggered,
    required this.cleared,
    this.requiredSamples = 3,
  });
}

/// Stateful, hysteresis-backed rule engine with debouncing and auto-resolution.
class AlertEngine {
  final Map<AlertRuleId, int> _consecutiveHits = {};
  final Map<AlertRuleId, SystemAlert> _active = {};
  final List<SystemAlert> _history = [];
  static const int maxHistory = 100;

  List<SystemAlert> get activeAlerts =>
      _active.values.toList()
        ..sort((a, b) => b.severity.index.compareTo(a.severity.index));

  List<SystemAlert> get history => List.unmodifiable(_history);

  void seedHistory(List<SystemAlert> items) {
    _history
      ..clear()
      ..addAll(items.take(maxHistory));
  }

  /// Evaluates all monitoring rules against [input] and returns newly triggered alerts.
  List<SystemAlert> evaluate(
    AlertEvaluationInput input, {
    AlertThresholds thresholds = const AlertThresholds(),
  }) {
    final t = input.telemetry;
    final w = input.rollingWindow;
    final debounce = math.max(1, thresholds.debounceSamples);
    final fresh = t.freshnessFor(
      delayedWindow: Duration(seconds: thresholds.staleAfterSeconds),
      now: input.nowUtc,
    );
    final hasFreshLive =
        fresh == FreshnessStatus.live || fresh == FreshnessStatus.delayed;

    // 1. Battery voltage rules (with hysteresis)
    final battValid = t.batteryVoltageValid && hasFreshLive;
    final battV = t.batteryVoltage;
    final critLow = battValid && battV <= thresholds.criticalBatteryVolts;
    final critLowClear =
        battValid && battV >= thresholds.criticalBatteryVolts + 0.35;

    final low =
        battValid &&
        battV > thresholds.criticalBatteryVolts &&
        battV <= thresholds.lowBatteryVolts;
    final lowClear =
        battValid && (battV >= thresholds.lowBatteryVolts + 0.30 || critLow);

    final highV = battValid && battV >= thresholds.highBatteryVolts;
    final highVClear = battValid && battV <= thresholds.highBatteryVolts - 0.30;

    // 2. Battery voltage jitter in rolling window (>= 4 valid samples)
    final validBattSamples = w
        .where((e) => e.batteryVoltageValid)
        .map((e) => e.batteryVoltage)
        .toList();
    final battSpan = validBattSamples.length >= 4
        ? validBattSamples.reduce(math.max) - validBattSamples.reduce(math.min)
        : 0.0;
    final abnormalFluctuation =
        validBattSamples.length >= 4 &&
        battSpan >= thresholds.batteryJitterSpanVolts;
    final fluctuationClear =
        validBattSamples.length >= 4 &&
        battSpan <= thresholds.batteryJitterSpanVolts * 0.5;

    // 3. Repeated invalid sensor readings across rolling window
    // Ignore expected low-PV divider cutoff at night; flag genuine critical/daytime faults.
    final solarReport = input.solarReport;
    final isNight = solarReport?.isNighttime == true;
    final recentSlice = w.length > 6 ? w.sublist(w.length - 6) : w;
    final invalidSensors = recentSlice
        .where(
          (e) => !e.batteryVoltageValid || (!isNight && e.solarValid == false),
        )
        .length;
    final repeatedInvalid = recentSlice.length >= 3 && invalidSensors >= 3;
    final invalidCleared = recentSlice.length >= 3 && invalidSensors == 0;

    // 4. Solar anomalies (never trigger efficiency/low-production alerts at night!)
    final suddenSolarLoss =
        !isNight &&
        solarReport?.condition == SolarCondition.suspectedShadingOrCloud;
    final solarLossClear =
        isNight ||
        (solarReport != null &&
            solarReport.condition != SolarCondition.suspectedShadingOrCloud);

    final unexpectedSolarVi =
        hasFreshLive &&
        t.hasSolarVoltage &&
        t.hasSolarCurrent &&
        ((t.solarVoltage < 5.0 && t.solarCurrent > 1.5) ||
            (t.solarVoltage > 32.0 && t.solarCurrent > 12.5));
    final solarViClear =
        hasFreshLive &&
        !(t.hasSolarVoltage &&
            t.hasSolarCurrent &&
            ((t.solarVoltage < 5.0 && t.solarCurrent > 1.5) ||
                (t.solarVoltage > 32.0 && t.solarCurrent > 12.5)));

    // 5. ADC noise / grounding check (non-zero phantom current when valid at <2V)
    final nightSolarReadings = w
        .where(
          (e) =>
              e.hasSolarVoltage &&
              e.hasSolarCurrent &&
              e.solarVoltage < 2.0 &&
              e.solarCurrent > 0.35,
        )
        .length;
    final adcNoise = w.length >= 4 && nightSolarReadings >= 3;
    final adcNoiseClear = w.length >= 4 && nightSolarReadings == 0;

    // 6. Excessive confirmed inverter load (NOT KSEB bypass!)
    final invLoadW = t.inverterAcPower(input.ksebThreshold);
    final excessiveLoad =
        hasFreshLive && invLoadW > thresholds.maxInverterContinuousWatts;
    final excessiveLoadClear =
        hasFreshLive &&
        invLoadW <= thresholds.maxInverterContinuousWatts * 0.85;

    // 7. Connectivity & sync rules
    final espAge = input.lastEsp32SeenUtc != null
        ? input.nowUtc.difference(input.lastEsp32SeenUtc!.toUtc()).inSeconds
        : null;
    final espOffline =
        espAge != null && espAge >= thresholds.offlineAfterSeconds;
    final espOnline = espAge != null && espAge < thresholds.staleAfterSeconds;

    final mqttDisabled = t.v6Diagnostics?.mqttEnabled == false;
    final mqttStorm =
        !mqttDisabled &&
        input.mqttReconnectsInWindow >= thresholds.mqttStormReconnectThreshold;
    final mqttStable = mqttDisabled || input.mqttReconnectsInWindow <= 1;

    final supaAge = input.lastSupabaseSyncUtc != null
        ? input.nowUtc.difference(input.lastSupabaseSyncUtc!.toUtc()).inSeconds
        : null;
    final supaOutage =
        supaAge != null && supaAge >= thresholds.supabaseOutageSeconds;
    final supaHealthy = supaAge != null && supaAge < 60;

    final relayCmd = input.relayCommandState;
    final relayFailed =
        relayCmd != null &&
        (relayCmd.phase == RelayCommandPhase.failed ||
            relayCmd.phase == RelayCommandPhase.timedOut);
    final relayClear =
        relayCmd != null && relayCmd.phase == RelayCommandPhase.applied;

    final staleData =
        !espOffline &&
        (fresh == FreshnessStatus.stale || fresh == FreshnessStatus.offline);
    final staleClear = fresh == FreshnessStatus.live;

    // 8. Smart alert upgrades (quiet, hysteresis-backed)
    final acPresent =
        hasFreshLive &&
        t.gridValid == true &&
        t.gridAvailable &&
        t.gridVoltage > 50.0;
    final gridSurge = acPresent && t.gridVoltage > thresholds.gridSurgeVolts;
    final gridSurgeClear =
        !acPresent || t.gridVoltage <= thresholds.gridSurgeVolts - 3.0;

    final tod = KsebTodPeriod.atInstant(input.nowUtc);
    final acMode = t.evaluateAcSource(input.ksebThreshold, w).mode;
    final pkHeavyLoad =
        acPresent &&
        tod == KsebTodPeriod.peak &&
        acMode != AcSourceMode.inverter &&
        t.hasValidAcActivePower &&
        t.gridPower > thresholds.peakTariffHeavyLoadWatts;
    final pkHeavyLoadClear =
        tod != KsebTodPeriod.peak ||
        !acPresent ||
        acMode == AcSourceMode.inverter ||
        (t.hasValidAcActivePower &&
            t.gridPower <= thresholds.peakTariffHeavyLoadWatts - 120.0);

    final clearHighSun =
        !isNight &&
        input.solarElevationDeg != null &&
        input.solarElevationDeg! > 25.0 &&
        input.cloudCoverPct != null &&
        input.cloudCoverPct! < 30.0;
    final loosePanelFault =
        hasFreshLive &&
        clearHighSun &&
        t.hasSolarVoltage &&
        t.hasSolarCurrent &&
        t.displaySolarPower <= 2.0 &&
        input.zeroSolarDaylightMinutes >= thresholds.loosePanelMinutes;
    final loosePanelClear =
        !clearHighSun ||
        (t.hasSolarVoltage && t.hasSolarCurrent && t.displaySolarPower > 5.0);

    final specs = <_RuleSpec>[
      _RuleSpec(
        id: AlertRuleId.criticalLowBattery,
        severity: AlertSeverity.critical,
        category: AlertCategory.electrical,
        title: 'Critical Low Battery Voltage',
        explanation:
            'Battery terminal voltage dropped to ${battV.toStringAsFixed(2)} V (≤ ${thresholds.criticalBatteryVolts.toStringAsFixed(1)} V).',
        recommendation:
            'Reduce inverter AC load immediately or switch to KSEB mains to prevent deep-discharge cell damage.',
        triggered: critLow,
        cleared: critLowClear,
        requiredSamples: debounce,
      ),
      _RuleSpec(
        id: AlertRuleId.sustainedLowBattery,
        severity: AlertSeverity.warning,
        category: AlertCategory.electrical,
        title: 'Sustained Low Battery',
        explanation:
            'Battery stayed at ${battV.toStringAsFixed(2)} V (≤ ${thresholds.lowBatteryVolts.toStringAsFixed(1)} V) across multiple readings.',
        recommendation:
            'Ease heavy AC loads until solar charging or KSEB recharge restores voltage above ${(thresholds.lowBatteryVolts + 0.3).toStringAsFixed(1)} V.',
        triggered: low,
        cleared: lowClear,
        requiredSamples: debounce,
      ),
      _RuleSpec(
        id: AlertRuleId.highBatteryVoltage,
        severity: AlertSeverity.critical,
        category: AlertCategory.electrical,
        title: 'High Battery Over-Voltage',
        explanation:
            'Battery voltage reached ${battV.toStringAsFixed(2)} V (≥ ${thresholds.highBatteryVolts.toStringAsFixed(1)} V).',
        recommendation:
            'Inspect Ashapower NOVA-40 MPPT charge voltage limits and battery temperature compensation.',
        triggered: highV,
        cleared: highVClear,
        requiredSamples: debounce,
      ),
      _RuleSpec(
        id: AlertRuleId.abnormalBatteryFluctuation,
        severity: AlertSeverity.warning,
        category: AlertCategory.sensor,
        title: 'Abnormal Battery Voltage Fluctuation',
        explanation:
            'Battery voltage swung by ${battSpan.toStringAsFixed(2)} V within recent samples.',
        recommendation:
            'Check battery terminal lugs for loose clamping, sulfation, or voltage divider contact noise on GPIO 34.',
        triggered: abnormalFluctuation,
        cleared: fluctuationClear,
        requiredSamples: 2,
      ),
      _RuleSpec(
        id: AlertRuleId.repeatedInvalidSensorReadings,
        severity: AlertSeverity.warning,
        category: AlertCategory.sensor,
        title: 'Repeated Invalid Sensor Readings',
        explanation:
            '$invalidSensors of the last ${recentSlice.length} telemetry packets contained missing or out-of-range sensor values.',
        recommendation:
            'Verify ESP32 ADC wiring, PZEM-004T UART lines, and power rail stability.',
        triggered: repeatedInvalid,
        cleared: invalidCleared,
        requiredSamples: 1,
      ),
      _RuleSpec(
        id: AlertRuleId.suddenSolarLoss,
        severity: AlertSeverity.info,
        category: AlertCategory.electrical,
        title: solarReport?.headline ?? 'Low Solar Production',
        explanation:
            solarReport?.detail ??
            'Solar output dropped unexpectedly during daylight.',
        recommendation:
            'Check for cloud cover or partial panel shading; verify MC4 connectors if sky is clear.',
        triggered: suddenSolarLoss,
        cleared: solarLossClear,
        requiredSamples: debounce,
      ),
      _RuleSpec(
        id: AlertRuleId.unexpectedSolarVoltageCurrent,
        severity: AlertSeverity.warning,
        category: AlertCategory.sensor,
        title: 'Unexpected Solar V/I Combination',
        explanation:
            'PV reads ${t.solarVoltage.toStringAsFixed(1)} V with ${t.solarCurrent.toStringAsFixed(2)} A.',
        recommendation:
            'Inspect ACS712 current sensor offset/divisor calibration in Device Tools or check solar divider wiring.',
        triggered: unexpectedSolarVi,
        cleared: solarViClear,
        requiredSamples: debounce,
      ),
      _RuleSpec(
        id: AlertRuleId.possibleAdcNoiseOrGrounding,
        severity: AlertSeverity.warning,
        category: AlertCategory.sensor,
        title: 'Possible ACS712 Offset / Grounding Drift',
        explanation:
            'Non-zero solar current (${t.solarCurrent.toStringAsFixed(2)} A) detected while PV voltage is near 0 V.',
        recommendation:
            'Calibrate ACS712 zero-current offset against a multimeter and verify common ground between ESP32 and ACS712.',
        triggered: adcNoise,
        cleared: adcNoiseClear,
        requiredSamples: 2,
      ),
      _RuleSpec(
        id: AlertRuleId.excessiveInverterLoad,
        severity: AlertSeverity.critical,
        category: AlertCategory.electrical,
        title: 'High Inverter Load Warning',
        explanation:
            'Confirmed inverter AC load is ${invLoadW.toStringAsFixed(0)} W (near 1350 VA continuous limit).',
        recommendation:
            'Turn off high-draw appliances or switch to KSEB mains to avoid inverter overload shutdown.',
        triggered: excessiveLoad,
        cleared: excessiveLoadClear,
        requiredSamples: 2,
      ),
      _RuleSpec(
        id: AlertRuleId.esp32Offline,
        severity: AlertSeverity.critical,
        category: AlertCategory.connectivity,
        title: 'ESP32 Gateway Offline',
        explanation: 'No live telemetry received for ${espAge ?? 0}s.',
        recommendation:
            'Check ESP32 power supply and home Wi-Fi router, or connect via Bluetooth LE backup.',
        triggered: espOffline,
        cleared: espOnline,
        requiredSamples: 1,
      ),
      _RuleSpec(
        id: AlertRuleId.repeatedMqttReconnects,
        severity: AlertSeverity.warning,
        category: AlertCategory.connectivity,
        title: 'Unstable MQTT Connection',
        explanation:
            'MQTT broker reconnected ${input.mqttReconnectsInWindow} times recently.',
        recommendation:
            'Check mobile network stability or HiveMQ broker credentials in Device Tools.',
        triggered: mqttStorm,
        cleared: mqttStable,
        requiredSamples: 1,
      ),
      _RuleSpec(
        id: AlertRuleId.prolongedSupabaseSyncFailure,
        severity: AlertSeverity.warning,
        category: AlertCategory.connectivity,
        title: 'Cloud History Sync Delayed',
        explanation:
            'Supabase cloud telemetry has not updated for ${supaAge ?? 0}s.',
        recommendation:
            'Verify internet connectivity and ESP32 Supabase REST push logs.',
        triggered: supaOutage,
        cleared: supaHealthy,
        requiredSamples: 1,
      ),
      _RuleSpec(
        id: AlertRuleId.relayCommandFailure,
        severity: AlertSeverity.warning,
        category: AlertCategory.command,
        title: 'Relay Command Not Confirmed',
        explanation:
            relayCmd?.message ?? 'Grid relay command failed or timed out.',
        recommendation:
            'Confirm gateway connectivity and physical relay state before retrying manually.',
        triggered: relayFailed,
        cleared: relayClear,
        requiredSamples: 1,
      ),
      _RuleSpec(
        id: AlertRuleId.staleMeasurements,
        severity: AlertSeverity.info,
        category: AlertCategory.connectivity,
        title: 'Stale Telemetry Measurements',
        explanation:
            'Displayed telemetry is older than ${thresholds.staleAfterSeconds}s.',
        recommendation:
            'Pull down to refresh or enable Bluetooth Direct Link if nearby.',
        triggered: staleData,
        cleared: staleClear,
        requiredSamples: 2,
      ),
      _RuleSpec(
        id: AlertRuleId.gridVoltageSurge,
        severity: AlertSeverity.warning,
        category: AlertCategory.electrical,
        title:
            'KSEB Grid Voltage Surge (> ${thresholds.gridSurgeVolts.toStringAsFixed(0)} V)',
        explanation:
            'AC voltage reached ${t.gridVoltage.toStringAsFixed(1)} V (above ${thresholds.gridSurgeVolts.toStringAsFixed(0)} V threshold).',
        recommendation:
            'Monitor sensitive appliances (fridge/TV/chargers) and consider a stabilizer or surge protector if surges recur.',
        triggered: gridSurge,
        cleared: gridSurgeClear,
        requiredSamples: 2,
      ),
      _RuleSpec(
        id: AlertRuleId.peakTariffHeavyLoad,
        severity: AlertSeverity.info,
        category: AlertCategory.electrical,
        title: 'Peak-Tariff Heavy Load (125% PK Rate)',
        explanation:
            'Drawing ${t.gridPower.toStringAsFixed(0)} W during KSEB Peak hours (18:00–22:00 IST, 125% tariff multiplier).',
        recommendation:
            'Shift flexible loads (iron, pump, washing machine) after 22:00 IST (OP) or 06:00–18:00 IST (NL 90%) to cut electricity cost.',
        triggered: pkHeavyLoad,
        cleared: pkHeavyLoadClear,
        requiredSamples: debounce,
      ),
      _RuleSpec(
        id: AlertRuleId.possibleLoosePanelOrMc4,
        severity: AlertSeverity.warning,
        category: AlertCategory.electrical,
        title: 'Possible Loose Panel / MC4 Fault',
        explanation:
            'Clear sky (${(input.cloudCoverPct ?? 0).toStringAsFixed(0)}% cloud) with sun at ${(input.solarElevationDeg ?? 0).toStringAsFixed(0)}°, yet PV stayed ≤ 2 W for ${input.zeroSolarDaylightMinutes} min.',
        recommendation:
            'Check DC solar breaker, MC4 connectors, panel shade, and ACS712 wiring if battery is not full in float.',
        triggered: loosePanelFault,
        cleared: loosePanelClear,
        requiredSamples: 1,
      ),
    ];

    final newlyTriggered = <SystemAlert>[];
    for (final spec in specs) {
      if (spec.triggered) {
        final hits = (_consecutiveHits[spec.id] ?? 0) + 1;
        _consecutiveHits[spec.id] = hits;
        if (hits >= spec.requiredSamples && !_active.containsKey(spec.id)) {
          final alert = SystemAlert(
            id: spec.id,
            severity: spec.severity,
            category: spec.category,
            title: spec.title,
            explanation: spec.explanation,
            recommendation: spec.recommendation,
            triggeredAt: input.nowUtc,
          );
          _active[spec.id] = alert;
          _prependHistory(alert);
          newlyTriggered.add(alert);
        }
      } else {
        _consecutiveHits[spec.id] = 0;
        if (spec.cleared && _active.containsKey(spec.id)) {
          final existing = _active.remove(spec.id)!;
          final resolved = existing.copyWith(resolvedAt: input.nowUtc);
          final idx = _history.indexWhere(
            (h) => h.id == existing.id && h.resolvedAt == null,
          );
          if (idx >= 0) {
            _history[idx] = resolved;
          } else {
            _prependHistory(resolved);
          }
        }
      }
    }

    return newlyTriggered;
  }

  void _prependHistory(SystemAlert alert) {
    _history.insert(0, alert);
    if (_history.length > maxHistory) {
      _history.removeRange(maxHistory, _history.length);
    }
  }
}
