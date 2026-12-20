// Domain models for Keravolt solar, battery, and AC telemetry.

import 'dart:math' as math;

import 'measurement_quality.dart';
import 'v6_diagnostics.dart';

enum BatteryTrend { charging, discharging, standby }

/// Detailed battery power-flow classification (Phase 3.6).
enum BatteryFlowState {
  charging,
  discharging,
  standby,
  estimatedCharging,
  estimatedDischarging,
  unknown,
}

/// Classifies the PZEM-004T AC output reading into Off, Inverter, or KSEB Grid.
enum AcSourceMode { off, inverter, ksebGrid }

/// Honest software-inferred AC source label (never claims physical sensor confirmation unless confirmed).
enum AcSourceAssessment {
  ksebLikely('KSEB likely'),
  inverterLikely('Inverter likely'),
  reEvaluating('Re-evaluating'),
  unknown('Unknown'),
  off('AC Off');

  final String label;
  const AcSourceAssessment(this.label);
}

/// Multi-evidence AC source classification calibrated to the 1350 VA inverter
/// and real KSEB mains signatures (load vs rating, frequency SD, battery sag/float, voltage).
class AcSourceEvaluation {
  final AcSourceAssessment assessment;
  final AcSourceMode mode;
  final String reason;
  final int confidencePct;
  final List<String> evidenceTags;

  const AcSourceEvaluation({
    required this.assessment,
    required this.mode,
    required this.reason,
    required this.confidencePct,
    this.evidenceTags = const [],
  });
}

/// Transport-aware freshness state (Phase 3.11).
enum FreshnessStatus { live, delayed, stale, offline, unavailable }

/// Supported battery chemistries for SoC lookup & Peukert modeling.
enum BatteryChemistry {
  leadAcidFlooded(
    '12V Lead-Acid (Flooded)',
    1.18,
    12.70,
    10.50,
    14.40,
    11.60,
    11.00,
  ),
  leadAcidAgm('12V AGM Lead-Acid', 1.12, 12.85, 10.50, 14.40, 11.75, 11.10),
  leadAcidGel('12V Gel Lead-Acid', 1.15, 12.80, 10.50, 14.20, 11.70, 11.10),
  lifepo4('12V LiFePO4 (4S)', 1.03, 13.45, 10.80, 14.40, 12.60, 11.60);

  final String label;
  final double defaultPeukert;
  final double fullRestVoltage;
  final double minVoltage;
  final double maxChargeVoltage;
  final double lowVoltage;
  final double criticalVoltage;

  const BatteryChemistry(
    this.label,
    this.defaultPeukert,
    this.fullRestVoltage,
    this.minVoltage,
    this.maxChargeVoltage,
    this.lowVoltage,
    this.criticalVoltage,
  );
}

/// Calculates simple voltage trend from recent history (newest-first or oldest-first).
BatteryTrend calculateBatteryTrend(List<SolarTelemetry>? history) {
  if (history == null || history.length < 2) return BatteryTrend.standby;
  final valid = history.where((e) => e.batteryVoltageValid).toList();
  if (valid.length < 2) return BatteryTrend.standby;

  // Ensure chronological difference regardless of list ordering
  final sorted = List<SolarTelemetry>.from(valid)
    ..sort(
      (a, b) =>
          (a.createdAt ?? DateTime(0)).compareTo(b.createdAt ?? DateTime(0)),
    );
  final newest = sorted.last;
  final lookbackIdx = sorted.length > 5 ? sorted.length - 6 : 0;
  final past = sorted[lookbackIdx];
  final diff = newest.batteryVoltage - past.batteryVoltage;

  if (diff > 0.05) return BatteryTrend.charging;
  if (diff < -0.05) return BatteryTrend.discharging;
  return BatteryTrend.standby;
}

double? _toDouble(dynamic value) {
  if (value is num) {
    final d = value.toDouble();
    return d.isFinite ? d : null;
  }
  if (value is String) {
    final d = double.tryParse(value.trim());
    return (d != null && d.isFinite) ? d : null;
  }
  return null;
}

int? _toInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.isFinite ? value.toInt() : null;
  if (value is String) return int.tryParse(value.trim());
  return null;
}

class SolarTelemetry {
  final double solarVoltage;
  final double solarCurrent;
  final double solarPower;

  final double batteryVoltage;
  final double batteryCurrent;
  final double batteryPower;

  final double gridVoltage;
  final double gridCurrent;
  final double gridPower;
  final double gridFrequency;

  /// Apparent power VA = V * I kept strictly separate from Active Power W.
  final double gridApparentPowerVa;

  final bool? solarValid;
  final bool? solarVoltageValid;
  final bool? solarCurrentValid;
  final bool? batteryCurrentValid;
  final bool? gridValid;
  final bool batteryVoltageValid;
  final bool hasBatteryCurrentSensor;
  final bool gridActivePowerMeasured;
  final bool gridActivePowerCalculated;
  final bool gridPowerFactorValid;
  final bool gridAvailable;
  final bool? relayStatus;
  final bool? autoMode;
  final bool? autoReady;
  final double? gridEnergy;
  final double? gridPowerFactor;
  final int wifiRssi;
  final DateTime? createdAt;

  // Optional firmware/transport diagnostics (null if not reported by firmware)
  final String? systemStatus;
  final int? uptimeSeconds;
  final int? freeHeapBytes;
  final String? firmwareVersion;
  final double? batteryTemperatureC;
  final String? controlRevision;
  final String? ackRevision;
  final String? ackStatus;
  final String sourceTransport;
  final int? packetSequence;
  final String? confirmedAcSource;
  final Map<String, dynamic>? diagnostics;

  const SolarTelemetry({
    this.solarVoltage = 0.0,
    this.solarCurrent = 0.0,
    this.solarPower = 0.0,
    this.batteryVoltage = 0.0,
    this.batteryCurrent = 0.0,
    this.batteryPower = 0.0,
    this.gridVoltage = 0.0,
    this.gridCurrent = 0.0,
    this.gridPower = 0.0,
    this.gridFrequency = 0.0,
    this.gridApparentPowerVa = 0.0,
    this.solarValid,
    this.solarVoltageValid,
    this.solarCurrentValid,
    this.batteryCurrentValid,
    this.gridValid,
    this.batteryVoltageValid = false,
    this.hasBatteryCurrentSensor = false,
    this.gridActivePowerMeasured = false,
    this.gridActivePowerCalculated = false,
    this.gridPowerFactorValid = false,
    this.gridAvailable = false,
    this.relayStatus,
    this.autoMode,
    this.autoReady,
    this.gridEnergy,
    this.gridPowerFactor,
    this.wifiRssi = 0,
    this.createdAt,
    this.systemStatus,
    this.uptimeSeconds,
    this.freeHeapBytes,
    this.firmwareVersion,
    this.batteryTemperatureC,
    this.controlRevision,
    this.ackRevision,
    this.ackStatus,
    this.sourceTransport = 'unknown',
    this.packetSequence,
    this.confirmedAcSource,
    this.diagnostics,
  });

  factory SolarTelemetry.fromJson(
    Map<String, dynamic> json, {
    String? transport,
  }) {
    final rawDiag = json['diagnostics'];
    final diag = rawDiag is Map
        ? Map<String, dynamic>.from(rawDiag)
        : <String, dynamic>{};
    // Merge optional top-level diagnostic fields delivered over compact transports (e.g., BLE)
    const promotedKeys = [
      'chip_temperature_c',
      'chip_temp_c',
      'chip_temperature_peak_c',
      'chip_temperature_estimated',
      'min_free_heap',
      'largest_free_block',
      'cpu_mhz',
      'reset_reason',
      'boot_count',
      'boot_id',
      'wifi_ssid',
      'wifi_profile',
      'wifi_channel',
      'mqtt_enabled',
      'ac_source',
      'ac_source_confirmed',
      'ac_source_reason',
      'ota_free_space_bytes',
    ];
    for (final k in promotedKeys) {
      if (!diag.containsKey(k) && json[k] != null) {
        diag[k] = json[k];
      }
    }
    if (!diag.containsKey('chip_temperature_c') &&
        diag['chip_temp_c'] != null) {
      diag['chip_temperature_c'] = diag['chip_temp_c'];
    }
    final acSource = diag['ac_source'] ?? json['ac_source'];
    final acConfirmed =
        (diag['ac_source_confirmed'] ?? json['ac_source_confirmed']) == true;

    final rawSolarV = _toDouble(json['solar_voltage']);
    final rawSolarI = _toDouble(json['solar_current']);
    final rawSolarP = _toDouble(json['solar_power']);

    // When PV voltage is valid (>=10V) and ESP32 flags `reverse_or_offset_error`
    // only because the ACS712 baseline drifted slightly negative (e.g. -0.5 to -1.2 A
    // against a stale midpoint like 1.250 V vs actual 1.236 V), treat solar current
    // and power as genuine 0.0 while keeping `current_fault` intact in diagnostics.
    final currentFaultCode =
        (diag['current_fault'] ?? json['current_fault'] ?? '')
            .toString()
            .trim()
            .toLowerCase();
    double? rawUnfilteredA = _toDouble(diag['current_unfiltered_a']);
    if (rawUnfilteredA == null) {
      final cAdc = _toDouble(diag['current_adc_v']);
      final cZero = _toDouble(diag['current_zero_v']);
      final cSens = _toDouble(diag['current_sensitivity_v_per_a']);
      if (cAdc != null && cZero != null && cSens != null && cSens > 0) {
        rawUnfilteredA = (cAdc - cZero) / cSens;
      }
    }
    final isSmallZeroOffsetDrift =
        rawSolarV != null &&
        rawSolarV >= solarDisplayThreshold &&
        rawSolarI == null &&
        currentFaultCode == 'reverse_or_offset_error' &&
        rawUnfilteredA != null &&
        rawUnfilteredA >= -1.2 &&
        rawUnfilteredA <= 0.1;

    final solarV = (rawSolarV ?? 0.0).clamp(0.0, double.infinity);
    final solarI = isSmallZeroOffsetDrift ? 0.0 : (rawSolarI ?? 0.0).abs();
    final solarP = isSmallZeroOffsetDrift
        ? 0.0
        : (rawSolarP ??
                  (rawSolarV != null && rawSolarI != null
                      ? solarV * solarI
                      : 0.0))
              .abs();

    final rawBattV = _toDouble(json['battery_voltage']);
    final rawBattI = _toDouble(json['battery_current']);
    final rawBattP = _toDouble(json['battery_power']);

    final battV = (rawBattV ?? 0.0).clamp(0.0, double.infinity);
    final battVValid = rawBattV != null && battV > 0.5 && battV <= 32.0;

    // Legacy firmware mirrors solar_current into battery_current without a shunt.
    // Only trust battery_current as an actual battery shunt reading if firmware
    // explicitly declares `battery_current_measured == true` or `has_battery_shunt == true`.
    final shuntDeclared =
        json['battery_current_measured'] == true ||
        json['has_battery_shunt'] == true;
    final battI = (rawBattI ?? 0.0);
    final battP =
        (rawBattP ??
                (rawBattV != null && rawBattI != null
                    ? battV * battI.abs()
                    : 0.0))
            .abs();

    final rawGridV = _toDouble(json['grid_voltage']);
    final rawGridI = _toDouble(json['grid_current']);
    final rawGridP = _toDouble(json['grid_power']);
    final rawGridF = _toDouble(json['grid_frequency']);
    final rawPf = _toDouble(json['grid_power_factor']);

    final gridFlag = json['grid_available'];
    final gridV = (rawGridV ?? 0.0).clamp(0.0, double.infinity);
    final hasGridVoltage = gridFlag != false && gridV > 5.0;
    final gridI = hasGridVoltage ? (rawGridI ?? 0.0).abs() : 0.0;
    final pfValid = rawPf != null && rawPf >= 0.05 && rawPf <= 1.05;
    final apparentVa = hasGridVoltage && rawGridI != null ? gridV * gridI : 0.0;

    // Primary AC active power: measured PZEM W.
    // Fallback: W = V * I * PF only when PF is valid (never assume PF = 1.0).
    double activeW = 0.0;
    var activeMeasured = false;
    var activeCalculated = false;
    if (hasGridVoltage) {
      if (rawGridP != null) {
        activeW = rawGridP.abs();
        activeMeasured = true;
      } else if (rawGridI != null && pfValid) {
        activeW = (gridV * gridI * rawPf.clamp(0.0, 1.0)).abs();
        activeCalculated = true;
      }
    }

    final gridF = hasGridVoltage
        ? (rawGridF ?? 0.0).clamp(0.0, double.infinity)
        : 0.0;

    final resolvedTransport =
        transport ?? (json['_transport'] as String?) ?? 'unknown';

    return SolarTelemetry(
      solarVoltage: solarV,
      solarCurrent: solarI,
      solarPower: solarP,
      batteryVoltage: battV,
      batteryCurrent: shuntDeclared ? battI : battI.abs(),
      batteryPower: battP,
      gridVoltage: hasGridVoltage ? gridV : 0.0,
      gridCurrent: gridI,
      gridPower: activeW,
      gridFrequency: gridF,
      gridApparentPowerVa: apparentVa,
      solarValid:
          (diag['solar_sensor_valid'] is bool ||
              diag['current_sensor_valid'] is bool)
          ? ((diag['solar_sensor_valid'] != false && rawSolarV != null) ||
                (diag['current_sensor_valid'] != false && rawSolarP != null))
          : (rawSolarV != null || rawSolarP != null),
      solarVoltageValid: diag['solar_sensor_valid'] is bool
          ? (diag['solar_sensor_valid'] == true && rawSolarV != null)
          : (rawSolarV != null),
      solarCurrentValid: isSmallZeroOffsetDrift
          ? true
          : (diag['current_sensor_valid'] is bool
                ? (diag['current_sensor_valid'] == true &&
                      (rawSolarI != null || rawSolarP != null))
                : (rawSolarI != null || rawSolarP != null)),
      batteryCurrentValid:
          shuntDeclared && (rawBattI != null || rawBattP != null),
      batteryVoltageValid: diag['battery_sensor_valid'] is bool
          ? (diag['battery_sensor_valid'] == true && battVValid)
          : battVValid,
      hasBatteryCurrentSensor: shuntDeclared,
      gridValid: diag['pzem_sensor_valid'] is bool
          ? (diag['pzem_sensor_valid'] == true &&
                (rawGridV != null || rawGridP != null || gridFlag is bool))
          : (rawGridV != null || rawGridP != null || gridFlag is bool),
      gridActivePowerMeasured: activeMeasured,
      gridActivePowerCalculated: activeCalculated,
      gridPowerFactorValid: pfValid,
      gridAvailable: hasGridVoltage,
      autoMode: json['auto_mode'] is bool ? json['auto_mode'] as bool : null,
      autoReady: json['auto_ready'] is bool ? json['auto_ready'] as bool : null,
      relayStatus: json['relay_status'] is bool
          ? json['relay_status'] as bool
          : null,
      gridEnergy: _toDouble(json['grid_energy']),
      gridPowerFactor: pfValid ? rawPf.clamp(0.0, 1.0) : rawPf,
      wifiRssi: _toInt(json['wifi_rssi']) ?? 0,
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'].toString())
          : null,
      systemStatus: json['system_status'] as String?,
      uptimeSeconds: _toInt(json['uptime_s'] ?? json['uptime_seconds']),
      freeHeapBytes: _toInt(json['free_heap'] ?? json['free_heap_bytes']),
      firmwareVersion: json['firmware_version'] as String?,
      batteryTemperatureC: _toDouble(
        json['battery_temp_c'] ?? json['temperature_c'],
      ),
      controlRevision: json['control_revision']?.toString(),
      ackRevision: json['ack_revision']?.toString(),
      ackStatus: json['ack_status'] as String?,
      sourceTransport: resolvedTransport,
      packetSequence: _toInt(
        json['seq'] ?? json['packet_seq'] ?? json['sequence'],
      ),
      confirmedAcSource: acConfirmed && acSource is String ? acSource : null,
      diagnostics: diag.isEmpty ? null : diag,
    );
  }

  Map<String, dynamic> toJson() => {
    'solar_voltage': solarVoltage,
    'solar_current': solarCurrent,
    'solar_power': solarPower,
    'battery_voltage': batteryVoltage,
    'battery_current': batteryCurrent,
    'battery_power': batteryPower,
    if (hasBatteryCurrentSensor) 'battery_current_measured': true,
    'grid_voltage': gridVoltage,
    'grid_current': gridCurrent,
    'grid_power': gridPower,
    'grid_frequency': gridFrequency,
    'grid_available': gridAvailable,
    if (relayStatus != null) 'relay_status': relayStatus,
    if (autoMode != null) 'auto_mode': autoMode,
    if (autoReady != null) 'auto_ready': autoReady,
    if (gridEnergy != null) 'grid_energy': gridEnergy,
    if (gridPowerFactor != null) 'grid_power_factor': gridPowerFactor,
    'wifi_rssi': wifiRssi,
    if (createdAt != null) 'created_at': createdAt!.toUtc().toIso8601String(),
    if (systemStatus != null) 'system_status': systemStatus,
    if (uptimeSeconds != null) 'uptime_s': uptimeSeconds,
    if (freeHeapBytes != null) 'free_heap': freeHeapBytes,
    if (firmwareVersion != null) 'firmware_version': firmwareVersion,
    if (batteryTemperatureC != null) 'battery_temp_c': batteryTemperatureC,
    if (controlRevision != null) 'control_revision': controlRevision,
    if (ackRevision != null) 'ack_revision': ackRevision,
    if (ackStatus != null) 'ack_status': ackStatus,
    if (diagnostics != null) 'diagnostics': diagnostics,
    if (confirmedAcSource != null) 'ac_source': confirmedAcSource,
    if (confirmedAcSource != null) 'ac_source_confirmed': true,
  };

  /// Whether solar voltage from the GPIO 35 divider is present in this packet.
  bool get hasSolarVoltage => solarVoltageValid ?? (solarValid == true);

  /// Whether solar current or power is present in this packet.
  bool get hasSolarCurrent => solarCurrentValid ?? (solarValid == true);

  /// Default AC voltage cutoff separating Inverter (~220–228V) from KSEB Grid (>=230V).
  static const double defaultKsebVoltageThreshold = 230.0;

  /// Installed inverter apparent power rating (1350 VA).
  static const double defaultInverterRatingVa = 1350.0;

  /// Solar voltage below 10V is night/noise — display as zero.
  static const double solarDisplayThreshold = 10.0;

  /// Parsed typed V6.2 diagnostics (or null if diagnostics JSON absent).
  V6Diagnostics? get v6Diagnostics =>
      diagnostics == null ? null : V6Diagnostics.fromMap(diagnostics!);

  /// True only if firmware explicitly flags hardware/confirmed AC source identity.
  bool get isAcSourcePhysicallyConfirmed =>
      confirmedAcSource != null && (v6Diagnostics?.acSourceConfirmed == true);

  /// Multi-evidence software AC source evaluation calibrated for a 1350 VA inverter:
  /// 1. Load vs 1350 VA rating (heavy load >1350 VA indicates KSEB bypass even on voltage sag <230 V).
  /// 2. Frequency stability (crystal-locked <=0.025 Hz -> Inverter; drifting >=0.05 Hz -> KSEB).
  /// 3. Battery voltage/sag under low-solar AC load (<12.15 V -> Inverter; >=13.0 V -> KSEB charger).
  /// 4. Voltage level & regulation SD relative to [ksebThreshold].
  /// 5. Firmware ESP32 hint (tie-breaker only, never overrides hard physics).
  AcSourceEvaluation evaluateAcSource([
    double ksebThreshold = defaultKsebVoltageThreshold,
    List<SolarTelemetry>? recentHistory,
    double inverterRatingVa = defaultInverterRatingVa,
  ]) {
    if (!gridAvailable || gridVoltage <= 5.0) {
      return const AcSourceEvaluation(
        assessment: AcSourceAssessment.off,
        mode: AcSourceMode.off,
        reason: 'No AC voltage present',
        confidencePct: 100,
      );
    }

    if (isAcSourcePhysicallyConfirmed) {
      final raw = confirmedAcSource!.trim().toLowerCase();
      if (raw.contains('grid') || raw.contains('kseb')) {
        return AcSourceEvaluation(
          assessment: AcSourceAssessment.ksebLikely,
          mode: AcSourceMode.ksebGrid,
          reason: 'Confirmed by hardware sensor',
          confidencePct: 100,
          evidenceTags: const ['confirmed'],
        );
      }
      if (raw.contains('inverter')) {
        return AcSourceEvaluation(
          assessment: AcSourceAssessment.inverterLikely,
          mode: AcSourceMode.inverter,
          reason: 'Confirmed by hardware sensor',
          confidencePct: 100,
          evidenceTags: const ['confirmed'],
        );
      }
    }

    final diag = v6Diagnostics;
    final rawSource = (confirmedAcSource ?? diag?.acSource ?? '')
        .trim()
        .toLowerCase();

    // Compute rolling frequency SD, voltage SD, and battery drop when history is provided
    double? hzSd = diag?.acSourceFrequencySdHz;
    double? hzMean;
    double? voltSd = diag?.acSourceVoltageSdV;
    double? battDrop;
    final validHist = recentHistory == null
        ? const <SolarTelemetry>[]
        : recentHistory
              .where((e) => e.gridAvailable && e.gridVoltage > 80.0)
              .toList();

    if (validHist.length >= 4) {
      final sorted = List<SolarTelemetry>.from(validHist)
        ..sort(
          (a, b) => (a.createdAt ?? DateTime(0)).compareTo(
            b.createdAt ?? DateTime(0),
          ),
        );
      final recent = sorted.length > 20
          ? sorted.sublist(sorted.length - 20)
          : sorted;

      final freqs = recent
          .where((e) => e.gridFrequency >= 45.0 && e.gridFrequency <= 65.0)
          .map((e) => e.gridFrequency)
          .toList();
      if (freqs.length >= 4) {
        final mean = freqs.reduce((a, b) => a + b) / freqs.length;
        hzMean = mean;
        if (hzSd == null) {
          final variance =
              freqs.fold<double>(0.0, (s, x) => s + (x - mean) * (x - mean)) /
              freqs.length;
          hzSd = math.sqrt(variance);
        }
      }

      if (voltSd == null) {
        final volts = recent.map((e) => e.gridVoltage).toList();
        final vMean = volts.reduce((a, b) => a + b) / volts.length;
        final vVar =
            volts.fold<double>(0.0, (s, x) => s + (x - vMean) * (x - vMean)) /
            volts.length;
        voltSd = math.sqrt(vVar);
      }

      final batts = recent
          .where((e) => e.batteryVoltageValid && e.displaySolarPower < 20.0)
          .toList();
      if (batts.length >= 4) {
        battDrop = batts.last.batteryVoltage - batts.first.batteryVoltage;
      }
    }

    // Positive score => KSEB mains likely; Negative score => 1350 VA Inverter likely
    double score = 0.0;
    final tags = <String>[];
    final reasons = <String>[];

    // 1. Load vs 1350 VA inverter rating (strongest bypass discriminator during grid sag!)
    final effectiveVa = gridApparentPowerVa > 0
        ? gridApparentPowerVa
        : (gridPower > 0 ? gridPower : 0.0);
    final overloadedByVa = effectiveVa > inverterRatingVa;
    final overloadedByW = gridPower > inverterRatingVa * 0.96;
    if (overloadedByVa || overloadedByW) {
      score += 6.0;
      tags.add('>${inverterRatingVa.round()} VA');
      reasons.add(
        'Load ${effectiveVa.round()} VA exceeds ${inverterRatingVa.round()} VA inverter rating',
      );
    }

    // 2. Frequency stability discriminator (live KSEB also sits at 50.00 Hz / SD=0.000
    // at 236–240 V, so only treat crystal-locked 50 Hz as inverter evidence inside <230 V band!).
    if (hzSd != null) {
      final near50 = hzMean == null
          ? (gridFrequency - 50.0).abs() <= 0.08
          : (hzMean - 50.0).abs() <= 0.06;
      if (hzSd >= 0.050) {
        score += 3.0;
        tags.add('Grid Hz drift');
        reasons.add('Grid frequency drift (SD ${hzSd.toStringAsFixed(3)} Hz)');
      } else if (hzSd <= 0.025 &&
          near50 &&
          gridVoltage < ksebThreshold &&
          !overloadedByVa &&
          !overloadedByW) {
        score -= 2.0;
        tags.add('50 Hz lock');
        reasons.add(
          'Crystal-stable 50.00 Hz (SD ${hzSd.toStringAsFixed(3)} Hz)',
        );
      }
    }

    // 3. Battery voltage / sag under low-solar AC load
    final lowSolar = !hasSolarCurrent || displaySolarPower < 20.0;
    if (batteryVoltageValid && lowSolar && gridPower >= 80.0) {
      if (batteryVoltage < 12.15) {
        score -= 2.5;
        tags.add('Batt sag');
        reasons.add(
          'Battery at ${batteryVoltage.toStringAsFixed(2)} V under ${gridPower.round()} W load',
        );
      } else if (batteryVoltage >= 13.0) {
        score += 2.0;
        tags.add('Mains charge');
        reasons.add(
          'Battery elevated (${batteryVoltage.toStringAsFixed(2)} V) with no solar',
        );
      }
    }
    if (battDrop != null &&
        battDrop <= -0.15 &&
        lowSolar &&
        gridPower >= 60.0) {
      score -= 1.5;
      tags.add('Batt drop');
    }

    // 4. AC voltage level & regulation SD
    if (gridVoltage < 195.0) {
      score += 2.5;
      tags.add('Grid sag');
      reasons.add(
        'Mains brownout voltage (${gridVoltage.toStringAsFixed(0)} V)',
      );
    } else if (gridVoltage >= ksebThreshold + 3.0) {
      score += 4.0;
      tags.add('${gridVoltage.toStringAsFixed(0)} V');
      reasons.add('Mains band (${gridVoltage.toStringAsFixed(0)} V)');
    } else if (gridVoltage >= ksebThreshold) {
      score += 2.5;
      tags.add('${gridVoltage.toStringAsFixed(0)} V');
      reasons.add('Above ${ksebThreshold.toStringAsFixed(0)} V threshold');
    } else if (gridVoltage >= 210.0) {
      if (voltSd != null && voltSd <= 1.2) {
        score -= 1.5;
        tags.add('Reg. ${gridVoltage.toStringAsFixed(0)} V');
        reasons.add(
          'Regulated ${gridVoltage.toStringAsFixed(0)} V output (SD ${voltSd.toStringAsFixed(1)} V)',
        );
      } else {
        score -= 1.0;
        tags.add('${gridVoltage.toStringAsFixed(0)} V');
        reasons.add('Below ${ksebThreshold.toStringAsFixed(0)} V band');
      }
    }

    // 5. Mild tie-breaker from ESP32 hint when not conflicting with overload physics
    if (!overloadedByVa && !overloadedByW) {
      if (rawSource.contains('grid') || rawSource.contains('kseb')) {
        score += 0.5;
      } else if (rawSource.contains('inverter')) {
        score -= 0.5;
      }
    }

    final confidence = (50 + (score.abs() * 8.5)).clamp(50.0, 97.0).round();
    final primaryReason = reasons.isNotEmpty
        ? reasons.first
        : 'Inferred from AC signature (${gridVoltage.toStringAsFixed(0)} V)';

    if (score >= 0.75) {
      return AcSourceEvaluation(
        assessment: AcSourceAssessment.ksebLikely,
        mode: AcSourceMode.ksebGrid,
        reason: primaryReason,
        confidencePct: confidence,
        evidenceTags: tags,
      );
    }
    if (score <= -0.75) {
      return AcSourceEvaluation(
        assessment: AcSourceAssessment.inverterLikely,
        mode: AcSourceMode.inverter,
        reason: primaryReason,
        confidencePct: confidence,
        evidenceTags: tags,
      );
    }

    // Never return AcSourceMode.off while AC voltage (> 5 V) is physically present!
    final fallbackMode = gridVoltage < ksebThreshold
        ? AcSourceMode.inverter
        : AcSourceMode.ksebGrid;
    if (rawSource.contains('re_evaluat') || rawSource.contains('reevaluat')) {
      return AcSourceEvaluation(
        assessment: AcSourceAssessment.reEvaluating,
        mode: fallbackMode,
        reason: 'Conflicting AC voltage & frequency signals',
        confidencePct: 45,
        evidenceTags: tags,
      );
    }
    return AcSourceEvaluation(
      assessment: AcSourceAssessment.unknown,
      mode: fallbackMode,
      reason: 'Insufficient evidence (${gridVoltage.toStringAsFixed(0)} V)',
      confidencePct: 40,
      evidenceTags: tags,
    );
  }

  /// Software-inferred AC source classification with explicit uncertainty labels.
  AcSourceAssessment assessAcSource([
    double ksebThreshold = defaultKsebVoltageThreshold,
    List<SolarTelemetry>? recentHistory,
    double inverterRatingVa = defaultInverterRatingVa,
  ]) => evaluateAcSource(
    ksebThreshold,
    recentHistory,
    inverterRatingVa,
  ).assessment;

  /// Classifies the inverter-output PZEM-004T AC reading as Off, Inverter, or KSEB Grid.
  AcSourceMode acSourceMode([
    double ksebThreshold = defaultKsebVoltageThreshold,
    List<SolarTelemetry>? recentHistory,
    double inverterRatingVa = defaultInverterRatingVa,
  ]) {
    final ev = evaluateAcSource(ksebThreshold, recentHistory, inverterRatingVa);
    if (ev.mode != AcSourceMode.off) return ev.mode;
    if (!gridAvailable || gridVoltage <= 5.0) return AcSourceMode.off;
    return gridVoltage < ksebThreshold
        ? AcSourceMode.inverter
        : AcSourceMode.ksebGrid;
  }

  MeasurementQuality solarVoltageQuality({
    bool isStale = false,
    bool isDaylight = true,
  }) {
    if (isStale) return MeasurementQuality.stale;
    if (!hasSolarVoltage) {
      if (!isDaylight) return MeasurementQuality.genuineZero;
      return MeasurementQuality.unavailable;
    }
    if (displaySolarVoltage <= 0.05) {
      return isDaylight
          ? MeasurementQuality.valid
          : MeasurementQuality.genuineZero;
    }
    return MeasurementQuality.valid;
  }

  MeasurementQuality solarCurrentQuality({
    bool isStale = false,
    bool isDaylight = true,
  }) {
    if (isStale) return MeasurementQuality.stale;
    final diag = v6Diagnostics;
    if (diag?.currentAdcNoisy == true) return MeasurementQuality.noisy;
    if (!hasSolarCurrent) {
      if (!isDaylight &&
          (diag?.currentFault == null ||
              diag!.currentFault!.contains('below_adc'))) {
        return MeasurementQuality.genuineZero;
      }
      return MeasurementQuality.unavailable;
    }
    if (displaySolarCurrent <= 0.02) {
      return isDaylight
          ? MeasurementQuality.valid
          : MeasurementQuality.genuineZero;
    }
    return MeasurementQuality.valid;
  }

  MeasurementQuality solarPowerQuality({
    bool isStale = false,
    bool isDaylight = true,
  }) {
    if (isStale) return MeasurementQuality.stale;
    final vq = solarVoltageQuality(isStale: isStale, isDaylight: isDaylight);
    final iq = solarCurrentQuality(isStale: isStale, isDaylight: isDaylight);
    if (iq == MeasurementQuality.unavailable ||
        vq == MeasurementQuality.unavailable) {
      return MeasurementQuality.unavailable;
    }
    if (iq == MeasurementQuality.noisy) return MeasurementQuality.noisy;
    if (displaySolarPower <= 0.5 && !isDaylight) {
      return MeasurementQuality.genuineZero;
    }
    return MeasurementQuality.valid;
  }

  MeasurementQuality batteryVoltageQuality({bool isStale = false}) {
    if (isStale) return MeasurementQuality.stale;
    if (!batteryVoltageValid) return MeasurementQuality.unavailable;
    if (v6Diagnostics?.batteryAdcNoisy == true) return MeasurementQuality.noisy;
    return MeasurementQuality.valid;
  }

  MeasurementQuality pzemQuality({bool isStale = false}) {
    if (isStale) return MeasurementQuality.stale;
    if (gridValid == false) return MeasurementQuality.unavailable;
    if (!gridAvailable) return MeasurementQuality.genuineZero;
    if (!hasValidAcActivePower) return MeasurementQuality.unavailable;
    return MeasurementQuality.valid;
  }

  bool isKsebGrid([double ksebThreshold = defaultKsebVoltageThreshold]) =>
      acSourceMode(ksebThreshold) == AcSourceMode.ksebGrid;

  bool isInverterAc([double ksebThreshold = defaultKsebVoltageThreshold]) =>
      acSourceMode(ksebThreshold) == AcSourceMode.inverter;

  double ksebGridPower([double ksebThreshold = defaultKsebVoltageThreshold]) =>
      isKsebGrid(ksebThreshold) ? gridPower : 0.0;

  double inverterAcPower([
    double ksebThreshold = defaultKsebVoltageThreshold,
  ]) => isInverterAc(ksebThreshold) ? gridPower : 0.0;

  /// True when AC active power (W) is valid (either measured or V*I*PF calculated).
  bool get hasValidAcActivePower =>
      !gridAvailable || gridActivePowerMeasured || gridActivePowerCalculated;

  /// Display-filtered solar voltage (0 when raw < 10V).
  double get displaySolarVoltage =>
      solarVoltage < solarDisplayThreshold ? 0.0 : solarVoltage;

  /// Display-filtered solar current (0 when raw voltage < 10V).
  double get displaySolarCurrent =>
      solarVoltage < solarDisplayThreshold ? 0.0 : solarCurrent;

  /// Display-filtered solar power (0 when raw voltage < 10V).
  double get displaySolarPower =>
      solarVoltage < solarDisplayThreshold ? 0.0 : solarPower;

  /// Whether at least one meaningful telemetry packet has been populated.
  bool get hasAnyReading =>
      createdAt != null ||
      batteryVoltageValid ||
      solarVoltage > 0 ||
      gridVoltage > 0;

  /// Transport-aware freshness evaluation. Cached readings are never `live`.
  FreshnessStatus freshnessFor({
    Duration liveWindow = const Duration(seconds: 20),
    Duration delayedWindow = const Duration(seconds: 45),
    Duration staleWindow = const Duration(minutes: 5),
    DateTime? now,
  }) {
    if (createdAt == null) return FreshnessStatus.unavailable;
    final refNow = (now ?? DateTime.now()).toUtc();
    final ageSec = refNow.difference(createdAt!.toUtc()).inSeconds;
    if (ageSec < -30) return FreshnessStatus.stale;
    if (sourceTransport == 'cache') {
      return ageSec <= staleWindow.inSeconds
          ? FreshnessStatus.stale
          : FreshnessStatus.offline;
    }
    if (ageSec <= liveWindow.inSeconds) return FreshnessStatus.live;
    if (ageSec <= delayedWindow.inSeconds) return FreshnessStatus.delayed;
    if (ageSec <= staleWindow.inSeconds) return FreshnessStatus.stale;
    return FreshnessStatus.offline;
  }

  /// Check if this reading is fresh (`live` or `delayed`, within 45 seconds).
  bool get isFresh {
    if (sourceTransport == 'cache') return false;
    final status = freshnessFor();
    return status == FreshnessStatus.live || status == FreshnessStatus.delayed;
  }

  SolarTelemetry copyWith({
    double? solarVoltage,
    double? solarCurrent,
    double? solarPower,
    double? batteryVoltage,
    double? batteryCurrent,
    double? batteryPower,
    double? gridVoltage,
    double? gridCurrent,
    double? gridPower,
    double? gridFrequency,
    double? gridApparentPowerVa,
    bool? solarValid,
    bool? solarVoltageValid,
    bool? solarCurrentValid,
    bool? batteryCurrentValid,
    bool? batteryVoltageValid,
    bool? hasBatteryCurrentSensor,
    bool? gridValid,
    bool? gridActivePowerMeasured,
    bool? gridActivePowerCalculated,
    bool? gridPowerFactorValid,
    bool? gridAvailable,
    bool? relayStatus,
    bool? autoMode,
    bool? autoReady,
    double? gridEnergy,
    double? gridPowerFactor,
    int? wifiRssi,
    DateTime? createdAt,
    String? systemStatus,
    int? uptimeSeconds,
    int? freeHeapBytes,
    String? firmwareVersion,
    double? batteryTemperatureC,
    String? controlRevision,
    String? ackRevision,
    String? ackStatus,
    String? sourceTransport,
    int? packetSequence,
    String? confirmedAcSource,
    Map<String, dynamic>? diagnostics,
  }) {
    return SolarTelemetry(
      solarVoltage: solarVoltage ?? this.solarVoltage,
      solarCurrent: solarCurrent ?? this.solarCurrent,
      solarPower: solarPower ?? this.solarPower,
      batteryVoltage: batteryVoltage ?? this.batteryVoltage,
      batteryCurrent: batteryCurrent ?? this.batteryCurrent,
      batteryPower: batteryPower ?? this.batteryPower,
      gridVoltage: gridVoltage ?? this.gridVoltage,
      gridCurrent: gridCurrent ?? this.gridCurrent,
      gridPower: gridPower ?? this.gridPower,
      gridFrequency: gridFrequency ?? this.gridFrequency,
      gridApparentPowerVa: gridApparentPowerVa ?? this.gridApparentPowerVa,
      solarValid: solarValid ?? this.solarValid,
      solarVoltageValid: solarVoltageValid ?? this.solarVoltageValid,
      solarCurrentValid: solarCurrentValid ?? this.solarCurrentValid,
      batteryCurrentValid: batteryCurrentValid ?? this.batteryCurrentValid,
      batteryVoltageValid: batteryVoltageValid ?? this.batteryVoltageValid,
      hasBatteryCurrentSensor:
          hasBatteryCurrentSensor ?? this.hasBatteryCurrentSensor,
      gridValid: gridValid ?? this.gridValid,
      gridActivePowerMeasured:
          gridActivePowerMeasured ?? this.gridActivePowerMeasured,
      gridActivePowerCalculated:
          gridActivePowerCalculated ?? this.gridActivePowerCalculated,
      gridPowerFactorValid: gridPowerFactorValid ?? this.gridPowerFactorValid,
      gridAvailable: gridAvailable ?? this.gridAvailable,
      relayStatus: relayStatus ?? this.relayStatus,
      autoMode: autoMode ?? this.autoMode,
      autoReady: autoReady ?? this.autoReady,
      gridEnergy: gridEnergy ?? this.gridEnergy,
      gridPowerFactor: gridPowerFactor ?? this.gridPowerFactor,
      wifiRssi: wifiRssi ?? this.wifiRssi,
      createdAt: createdAt ?? this.createdAt,
      systemStatus: systemStatus ?? this.systemStatus,
      uptimeSeconds: uptimeSeconds ?? this.uptimeSeconds,
      freeHeapBytes: freeHeapBytes ?? this.freeHeapBytes,
      firmwareVersion: firmwareVersion ?? this.firmwareVersion,
      batteryTemperatureC: batteryTemperatureC ?? this.batteryTemperatureC,
      controlRevision: controlRevision ?? this.controlRevision,
      ackRevision: ackRevision ?? this.ackRevision,
      ackStatus: ackStatus ?? this.ackStatus,
      sourceTransport: sourceTransport ?? this.sourceTransport,
      packetSequence: packetSequence ?? this.packetSequence,
      confirmedAcSource: confirmedAcSource ?? this.confirmedAcSource,
      diagnostics: diagnostics ?? this.diagnostics,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SolarTelemetry &&
          runtimeType == other.runtimeType &&
          solarVoltage == other.solarVoltage &&
          solarCurrent == other.solarCurrent &&
          solarPower == other.solarPower &&
          batteryVoltage == other.batteryVoltage &&
          batteryCurrent == other.batteryCurrent &&
          batteryPower == other.batteryPower &&
          gridVoltage == other.gridVoltage &&
          gridCurrent == other.gridCurrent &&
          gridPower == other.gridPower &&
          gridFrequency == other.gridFrequency &&
          wifiRssi == other.wifiRssi &&
          createdAt == other.createdAt &&
          solarValid == other.solarValid &&
          solarVoltageValid == other.solarVoltageValid &&
          solarCurrentValid == other.solarCurrentValid &&
          gridValid == other.gridValid &&
          gridAvailable == other.gridAvailable &&
          batteryCurrentValid == other.batteryCurrentValid &&
          batteryVoltageValid == other.batteryVoltageValid &&
          relayStatus == other.relayStatus &&
          autoMode == other.autoMode &&
          autoReady == other.autoReady &&
          gridEnergy == other.gridEnergy &&
          gridPowerFactor == other.gridPowerFactor &&
          sourceTransport == other.sourceTransport &&
          confirmedAcSource == other.confirmedAcSource;

  @override
  int get hashCode => Object.hashAll([
    solarVoltage,
    solarCurrent,
    solarPower,
    batteryVoltage,
    batteryCurrent,
    batteryPower,
    gridVoltage,
    gridCurrent,
    gridPower,
    gridFrequency,
    wifiRssi,
    createdAt,
    solarValid,
    solarVoltageValid,
    solarCurrentValid,
    gridValid,
    gridAvailable,
    batteryCurrentValid,
    batteryVoltageValid,
    relayStatus,
    autoMode,
    autoReady,
    gridEnergy,
    gridPowerFactor,
    sourceTransport,
    confirmedAcSource,
  ]);

  @override
  String toString() =>
      'SolarTelemetry(solar=${solarPower.toStringAsFixed(1)}W, '
      'batt=${batteryVoltage.toStringAsFixed(2)}V, '
      'grid=${gridPower.toStringAsFixed(1)}W@${gridVoltage.toStringAsFixed(0)}V, '
      'transport=$sourceTransport)';
}

/// Connection status enum for database / socket state
enum ConnectionStatus { disconnected, connecting, connected }

extension ConnectionStatusX on ConnectionStatus {
  String get label {
    switch (this) {
      case ConnectionStatus.disconnected:
        return 'Disconnected';
      case ConnectionStatus.connecting:
        return 'Connecting...';
      case ConnectionStatus.connected:
        return 'Connected';
    }
  }

  bool get isConnected => this == ConnectionStatus.connected;
}

/// Relay command lifecycle (Phase 3.10).
enum RelayCommandPhase {
  idle,
  requested,
  pending,
  acknowledged,
  applied,
  failed,
  timedOut,
}

class RelayCommandState {
  final String? commandId;
  final int? targetCmd; // 0=Off, 1=On, 2=Auto
  final RelayCommandPhase phase;
  final String? transport; // 'cloud' | 'ble'
  final String? message;
  final DateTime? updatedAt;

  const RelayCommandState({
    this.commandId,
    this.targetCmd,
    this.phase = RelayCommandPhase.idle,
    this.transport,
    this.message,
    this.updatedAt,
  });

  bool get isInFlight => phase == RelayCommandPhase.requested;
}

/// Relay command payload for controlling the grid relay
class RelayCommand {
  final String command;
  final bool state;

  const RelayCommand({required this.command, required this.state});

  Map<String, dynamic> toJson() => {'command': command, 'state': state};
}

/// Device configuration model matching device_config table
class DeviceConfig {
  final String deviceId;
  final String description;
  final double solarVoltageMultiplier;
  final double batteryVoltageMultiplier;
  final double currentSensorOffset;
  final double currentSensorDivisor;
  final bool gridRelayActive;
  final String? controlMode;
  final String? controlRevision;

  const DeviceConfig({
    required this.deviceId,
    required this.description,
    this.solarVoltageMultiplier = 16.0,
    this.batteryVoltageMultiplier = 6.6,
    this.currentSensorOffset = 1.65,
    this.currentSensorDivisor = 0.040,
    this.gridRelayActive = false,
    this.controlMode,
    this.controlRevision,
  });

  factory DeviceConfig.fromJson(Map<String, dynamic> json) {
    return DeviceConfig(
      deviceId: json['device_id'] as String? ?? 'UNKNOWN',
      description: json['description'] as String? ?? '',
      solarVoltageMultiplier:
          (json['solar_voltage_multiplier'] as num?)?.toDouble() ?? 16.0,
      batteryVoltageMultiplier:
          (json['battery_voltage_multiplier'] as num?)?.toDouble() ?? 6.6,
      currentSensorOffset:
          (json['current_sensor_offset'] as num?)?.toDouble() ?? 1.65,
      currentSensorDivisor:
          (json['current_sensor_divisor'] as num?)?.toDouble() ?? 0.040,
      gridRelayActive: json['grid_relay_active'] as bool? ?? false,
      controlMode: json['control_mode'] as String?,
      controlRevision: json['control_revision']?.toString(),
    );
  }
}

// ─── Battery & Array Configuration ──────────────────────────────

/// Configurable battery & PV array specification.
class BatteryConfig {
  final double solarMaxVoltage;
  final double ratedSolarWp;
  final double solarVmp;
  final double solarImp;
  final double capacityAh;
  final BatteryChemistry chemistry;
  final double peukertExponent;
  final double inverterEfficiency;
  final double safeReserveSoc; // 0.30..0.80 (default 0.50 for lead-acid)
  final int maxIntegrationGapSeconds;
  final double panelTiltEfficiency; // 0.50..1.05

  const BatteryConfig({
    this.solarMaxVoltage = 45.0,
    this.ratedSolarWp = 360.0,
    this.solarVmp = 40.0,
    this.solarImp = 9.0,
    this.capacityAh = 100.0,
    this.chemistry = BatteryChemistry.leadAcidFlooded,
    this.peukertExponent = 1.18,
    this.inverterEfficiency = 0.85,
    this.safeReserveSoc = 0.50,
    this.maxIntegrationGapSeconds = 30,
    this.panelTiltEfficiency = 0.90,
  });

  double get minVoltage => chemistry.minVoltage;
  double get maxVoltage => chemistry.maxChargeVoltage;
  double get criticalVoltage => chemistry.criticalVoltage;
  double get lowVoltage => chemistry.lowVoltage;
  String get displayLabel =>
      '${capacityAh.toStringAsFixed(0)}Ah ${chemistry.label}';

  /// Lookup-table resting SoC calculation (replaces naive linear scaling).
  /// Note: For live display with charge/load compensation & smoothing, use
  /// [BatteryEstimator.estimate] from `battery_estimator.dart`.
  double calculateSoC(double voltage) {
    if (voltage <= minVoltage) return 0.0;
    if (voltage >= chemistry.fullRestVoltage) return 1.0;

    final table = _restingTable(chemistry);
    for (var i = 0; i < table.length - 1; i++) {
      final (vHigh, socHigh) = table[i];
      final (vLow, socLow) = table[i + 1];
      if (voltage >= vLow && voltage <= vHigh) {
        final t = (voltage - vLow) / (vHigh - vLow);
        return (socLow + t * (socHigh - socLow)).clamp(0.0, 1.0);
      }
    }
    return 0.0;
  }

  static List<(double, double)> _restingTable(BatteryChemistry chem) {
    switch (chem) {
      case BatteryChemistry.leadAcidFlooded:
        return const [
          (12.70, 1.00),
          (12.50, 0.90),
          (12.42, 0.80),
          (12.32, 0.70),
          (12.20, 0.60),
          (12.06, 0.50),
          (11.90, 0.40),
          (11.75, 0.30),
          (11.58, 0.20),
          (11.31, 0.10),
          (10.50, 0.00),
        ];
      case BatteryChemistry.leadAcidAgm:
        return const [
          (12.85, 1.00),
          (12.70, 0.90),
          (12.56, 0.80),
          (12.44, 0.70),
          (12.30, 0.60),
          (12.15, 0.50),
          (11.98, 0.40),
          (11.82, 0.30),
          (11.65, 0.20),
          (11.40, 0.10),
          (10.50, 0.00),
        ];
      case BatteryChemistry.leadAcidGel:
        return const [
          (12.80, 1.00),
          (12.64, 0.90),
          (12.50, 0.80),
          (12.38, 0.70),
          (12.25, 0.60),
          (12.10, 0.50),
          (11.95, 0.40),
          (11.80, 0.30),
          (11.62, 0.20),
          (11.35, 0.10),
          (10.50, 0.00),
        ];
      case BatteryChemistry.lifepo4:
        return const [
          (13.45, 1.00),
          (13.34, 0.90),
          (13.28, 0.80),
          (13.22, 0.70),
          (13.16, 0.60),
          (13.10, 0.50),
          (13.02, 0.40),
          (12.90, 0.30),
          (12.72, 0.20),
          (12.40, 0.10),
          (10.80, 0.00),
        ];
    }
  }

  BatteryConfig copyWith({
    double? solarMaxVoltage,
    double? ratedSolarWp,
    double? solarVmp,
    double? solarImp,
    double? capacityAh,
    BatteryChemistry? chemistry,
    double? peukertExponent,
    double? inverterEfficiency,
    double? safeReserveSoc,
    int? maxIntegrationGapSeconds,
    double? panelTiltEfficiency,
  }) {
    return BatteryConfig(
      solarMaxVoltage: solarMaxVoltage ?? this.solarMaxVoltage,
      ratedSolarWp: ratedSolarWp ?? this.ratedSolarWp,
      solarVmp: solarVmp ?? this.solarVmp,
      solarImp: solarImp ?? this.solarImp,
      capacityAh: capacityAh ?? this.capacityAh,
      chemistry: chemistry ?? this.chemistry,
      peukertExponent: peukertExponent ?? this.peukertExponent,
      inverterEfficiency: inverterEfficiency ?? this.inverterEfficiency,
      safeReserveSoc: safeReserveSoc ?? this.safeReserveSoc,
      maxIntegrationGapSeconds:
          maxIntegrationGapSeconds ?? this.maxIntegrationGapSeconds,
      panelTiltEfficiency: panelTiltEfficiency ?? this.panelTiltEfficiency,
    );
  }
}
