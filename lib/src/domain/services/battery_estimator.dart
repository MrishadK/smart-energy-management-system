import 'dart:math' as math;

import '../models/solar_telemetry.dart';

enum SocConfidence { high, medium, low, unavailable }

enum RuntimeConfidence { high, medium, low, insufficientData }

/// Output of the lead-acid SoC estimator.
class BatterySocEstimate {
  /// Estimated SoC in `[0.0, 1.0]`, or `null` when no valid battery reading exists.
  final double? soc;
  final double? restingEquivalentVoltage;
  final double? rawVoltage;
  final SocConfidence confidence;
  final bool isEstimated;
  final bool isStale;
  final bool isChargingCompensated;
  final bool isLoadCompensated;
  final String summaryLabel;
  final DateTime? timestamp;

  const BatterySocEstimate({
    required this.soc,
    required this.restingEquivalentVoltage,
    required this.rawVoltage,
    required this.confidence,
    this.isEstimated = true,
    this.isStale = false,
    this.isChargingCompensated = false,
    this.isLoadCompensated = false,
    required this.summaryLabel,
    this.timestamp,
  });

  bool get isAvailable =>
      soc != null && confidence != SocConfidence.unavailable;
}

/// Peukert-aware backup runtime prediction.
class BackupRuntimePrediction {
  final double? expectedHours;
  final double? bestCaseHours;
  final double? worstCaseHours;
  final double usableEnergyKwh;
  final double netDischargeWatts;
  final double grossDcLoadWatts;
  final double solarContributionWatts;
  final RuntimeConfidence confidence;
  final String explanation;

  const BackupRuntimePrediction({
    required this.expectedHours,
    required this.bestCaseHours,
    required this.worstCaseHours,
    required this.usableEnergyKwh,
    required this.netDischargeWatts,
    required this.grossDcLoadWatts,
    required this.solarContributionWatts,
    required this.confidence,
    required this.explanation,
  });

  bool get isCalculable =>
      expectedHours != null && confidence != RuntimeConfidence.insufficientData;
}

/// Interface for future bidirectional shunt coulomb counting.
abstract class CoulombCounterAdapter {
  double? integrateDeltaAh(List<SolarTelemetry> chronological);
}

class ShuntCoulombCounter implements CoulombCounterAdapter {
  const ShuntCoulombCounter();

  @override
  double? integrateDeltaAh(List<SolarTelemetry> chronological) {
    final measured = chronological
        .where((e) => e.hasBatteryCurrentSensor && e.createdAt != null)
        .toList();
    if (measured.length < 2) return null;
    var ah = 0.0;
    for (var i = 1; i < measured.length; i++) {
      final dtSec =
          measured[i].createdAt!
              .toUtc()
              .difference(measured[i - 1].createdAt!.toUtc())
              .inMilliseconds /
          1000.0;
      if (dtSec <= 0 || dtSec > 60) continue;
      final iAvg =
          (measured[i - 1].batteryCurrent + measured[i].batteryCurrent) * 0.5;
      ah += iAvg * (dtSec / 3600.0);
    }
    return ah;
  }
}

/// Stateful estimator providing smoothed SoC, hysteresis-backed flow state,
/// and Peukert backup runtime predictions.
class BatteryEstimator {
  double? _smoothedSoc;
  BatterySocEstimate? _lastValidEstimate;
  BatteryFlowState _flowState = BatteryFlowState.unknown;
  BatteryFlowState? _candidateFlow;
  int _candidateConfirmCount = 0;

  void reset() {
    _smoothedSoc = null;
    _lastValidEstimate = null;
    _flowState = BatteryFlowState.unknown;
    _candidateFlow = null;
    _candidateConfirmCount = 0;
  }

  /// Estimates SoC from [telemetry] using a resting-voltage lookup table with
  /// temperature, active-charging surface charge, and inverter-load sag compensation.
  BatterySocEstimate estimateSoc(
    SolarTelemetry telemetry,
    BatteryConfig config, {
    double ksebThreshold = SolarTelemetry.defaultKsebVoltageThreshold,
    List<SolarTelemetry>? recentHistory,
  }) {
    if (!telemetry.batteryVoltageValid) {
      if (_lastValidEstimate != null) {
        return BatterySocEstimate(
          soc: _lastValidEstimate!.soc,
          restingEquivalentVoltage:
              _lastValidEstimate!.restingEquivalentVoltage,
          rawVoltage: _lastValidEstimate!.rawVoltage,
          confidence: SocConfidence.low,
          isEstimated: true,
          isStale: true,
          summaryLabel: 'Stale · Last valid estimate',
          timestamp: _lastValidEstimate!.timestamp,
        );
      }
      return const BatterySocEstimate(
        soc: null,
        restingEquivalentVoltage: null,
        rawVoltage: null,
        confidence: SocConfidence.unavailable,
        isEstimated: false,
        isStale: true,
        summaryLabel: 'Battery sensor unavailable',
      );
    }

    final rawV = telemetry.batteryVoltage;
    final chem = config.chemistry;

    // 1. Temperature compensation (reference 25°C; -18mV/°C for 12V lead-acid)
    final tempC = telemetry.batteryTemperatureC ?? 25.0;
    final tempCoeff = chem == BatteryChemistry.lifepo4 ? -0.002 : -0.018;
    var compensatedV = rawV - (tempC - 25.0) * tempCoeff;

    // 2. Active charging / surface charge compensation
    final solarCharging = telemetry.displaySolarPower > 12.0;
    final aboveResting = rawV > chem.fullRestVoltage + 0.12;
    var isChargingCompensated = false;
    var confidence = SocConfidence.high;

    if (solarCharging || aboveResting) {
      isChargingCompensated = true;
      // Estimate charge current into 12V battery from solar power (when shunt absent)
      final estChargeAmps = telemetry.hasBatteryCurrentSensor
          ? math.max(0.0, telemetry.batteryCurrent)
          : (telemetry.displaySolarPower / math.max(11.5, rawV));
      final rCharge = 0.045 * (100.0 / math.max(20.0, config.capacityAh));
      final overpotential =
          (estChargeAmps * rCharge + (aboveResting ? 0.35 : 0.12)).clamp(
            0.0,
            1.45,
          );

      // Taper detection: high voltage with tiny solar current indicates near-full float/absorption
      if (rawV >= 13.55 && estChargeAmps < 1.2) {
        compensatedV = math.max(
          compensatedV - 0.85,
          chem.fullRestVoltage - 0.05,
        );
        confidence = SocConfidence.medium;
      } else {
        compensatedV -= overpotential;
        confidence = SocConfidence.low;
      }
    }

    // 3. Load-induced voltage sag compensation (only for confirmed Inverter AC load)
    var isLoadCompensated = false;
    final inverterLoadW = telemetry.inverterAcPower(ksebThreshold);
    if (inverterLoadW > 40.0) {
      isLoadCompensated = true;
      final dcDrawAmps =
          inverterLoadW / (math.max(10.5, rawV) * config.inverterEfficiency);
      final rInternal = 0.018 * (100.0 / math.max(20.0, config.capacityAh));
      final sagVolts = (dcDrawAmps * rInternal).clamp(0.0, 0.55);
      compensatedV += sagVolts;
      if (confidence == SocConfidence.high) {
        confidence = SocConfidence.medium;
      }
    }

    // Check voltage stability across recent history
    if (recentHistory != null && recentHistory.length >= 4) {
      final validRecent = recentHistory
          .where((e) => e.batteryVoltageValid)
          .take(6)
          .map((e) => e.batteryVoltage)
          .toList();
      if (validRecent.length >= 3) {
        final span =
            validRecent.reduce(math.max) - validRecent.reduce(math.min);
        if (span > 0.45 && confidence == SocConfidence.high) {
          confidence = SocConfidence.medium;
        }
      }
    }

    final rawSoc = config.calculateSoC(compensatedV);
    final stale =
        telemetry.freshnessFor() == FreshnessStatus.stale ||
        telemetry.freshnessFor() == FreshnessStatus.offline;
    if (stale && confidence == SocConfidence.high) {
      confidence = SocConfidence.medium;
    }

    // 4. EMA smoothing + deadband hysteresis to prevent jitter
    double smoothed;
    if (_smoothedSoc == null) {
      smoothed = rawSoc;
    } else {
      final diff = rawSoc - _smoothedSoc!;
      if (diff.abs() < 0.015) {
        smoothed = _smoothedSoc!;
      } else {
        final alpha = isChargingCompensated ? 0.18 : 0.28;
        smoothed = (_smoothedSoc! + diff * alpha).clamp(0.0, 1.0);
      }
    }
    _smoothedSoc = smoothed;

    final String summary;
    if (stale) {
      summary = 'Estimated · Stale telemetry';
    } else if (isChargingCompensated && confidence == SocConfidence.low) {
      summary = 'Estimated · Charging (surface voltage)';
    } else if (isLoadCompensated) {
      summary = 'Estimated · Load-compensated';
    } else {
      summary = 'Estimated · Resting lookup';
    }

    final estimate = BatterySocEstimate(
      soc: smoothed,
      restingEquivalentVoltage: compensatedV,
      rawVoltage: rawV,
      confidence: confidence,
      isEstimated: true,
      isStale: stale,
      isChargingCompensated: isChargingCompensated,
      isLoadCompensated: isLoadCompensated,
      summaryLabel: summary,
      timestamp: telemetry.createdAt,
    );
    _lastValidEstimate = estimate;
    return estimate;
  }

  /// Classifies battery charging/discharging using solar production, confirmed
  /// inverter AC load, KSEB grid presence, and voltage slope with hysteresis.
  BatteryFlowState classifyFlowState(
    SolarTelemetry current,
    List<SolarTelemetry>? history,
    BatteryConfig config, {
    double ksebThreshold = SolarTelemetry.defaultKsebVoltageThreshold,
  }) {
    if (!current.batteryVoltageValid) {
      return _transitionFlow(BatteryFlowState.unknown);
    }

    // Direct bidirectional shunt when hardware supports it
    if (current.hasBatteryCurrentSensor &&
        current.batteryCurrentValid == true) {
      if (current.batteryCurrent > 0.35) {
        return _transitionFlow(BatteryFlowState.charging);
      }
      if (current.batteryCurrent < -0.35) {
        return _transitionFlow(BatteryFlowState.discharging);
      }
      return _transitionFlow(BatteryFlowState.standby);
    }

    // Compute dV/dt from recent chronological valid readings
    double dv = 0.0;
    var hasSlope = false;
    if (history != null && history.length >= 2) {
      final valid = history.where((e) => e.batteryVoltageValid).toList()
        ..sort(
          (a, b) => (a.createdAt ?? DateTime(0)).compareTo(
            b.createdAt ?? DateTime(0),
          ),
        );
      if (valid.length >= 2) {
        final lookback = valid.length > 6
            ? valid[valid.length - 6]
            : valid.first;
        dv = current.batteryVoltage - lookback.batteryVoltage;
        hasSlope = true;
      }
    }

    final solarW = current.solarValid != false
        ? current.displaySolarPower
        : 0.0;
    final acMode = current.acSourceMode(ksebThreshold, history);
    final inverterAcW = acMode == AcSourceMode.inverter
        ? current.gridPower
        : 0.0;
    final mpptEfficiency = 0.92;
    final solarDcW = solarW * mpptEfficiency;
    final inverterDcDrawW = inverterAcW > 5.0
        ? inverterAcW / config.inverterEfficiency
        : 0.0;

    BatteryFlowState candidate;
    if (acMode == AcSourceMode.inverter && inverterAcW > 15.0) {
      final netDcW = solarDcW - inverterDcDrawW;
      if (netDcW < -30.0) {
        candidate = (hasSlope && dv < -0.05)
            ? BatteryFlowState.discharging
            : BatteryFlowState.estimatedDischarging;
      } else if (netDcW > 30.0) {
        candidate = (hasSlope && dv > 0.05)
            ? BatteryFlowState.charging
            : BatteryFlowState.estimatedCharging;
      } else if (hasSlope && dv > 0.06) {
        candidate = BatteryFlowState.estimatedCharging;
      } else if (hasSlope && dv < -0.06) {
        candidate = BatteryFlowState.estimatedDischarging;
      } else {
        candidate = BatteryFlowState.standby;
      }
    } else if (acMode == AcSourceMode.ksebGrid) {
      // KSEB is supplying the AC load directly; cannot observe charger current directly.
      // When battery voltage eases down above fullRestVoltage + 0.1 V (e.g. 14.01 V -> 13.15 V
      // right after MPPT stops bulk charging), that is surface-charge settling, not inverter discharge.
      if (solarDcW > 20.0 ||
          (hasSlope && dv > 0.06) ||
          current.batteryVoltage >= config.chemistry.fullRestVoltage + 0.55) {
        candidate = BatteryFlowState.estimatedCharging;
      } else if (hasSlope &&
          dv < -0.07 &&
          current.batteryVoltage < config.chemistry.fullRestVoltage + 0.10) {
        candidate = BatteryFlowState.estimatedDischarging;
      } else if (hasSlope) {
        candidate = BatteryFlowState.standby;
      } else {
        candidate = BatteryFlowState.unknown;
      }
    } else {
      // AC Off or low-load standby
      if (solarDcW > 15.0) {
        candidate = (hasSlope && dv > 0.04)
            ? BatteryFlowState.charging
            : BatteryFlowState.estimatedCharging;
      } else if (hasSlope && dv < -0.05) {
        candidate = BatteryFlowState.estimatedDischarging;
      } else if (!hasSlope && current.solarValid == false) {
        candidate = BatteryFlowState.unknown;
      } else {
        candidate = BatteryFlowState.standby;
      }
    }

    return _transitionFlow(candidate);
  }

  BatteryFlowState _transitionFlow(BatteryFlowState next) {
    if (_flowState == BatteryFlowState.unknown || next == _flowState) {
      _flowState = next;
      _candidateFlow = null;
      _candidateConfirmCount = 0;
      return _flowState;
    }

    // Require 2 consecutive agreeing evaluations to avoid single-sample flicker
    if (_candidateFlow == next) {
      _candidateConfirmCount++;
      if (_candidateConfirmCount >= 2) {
        _flowState = next;
        _candidateFlow = null;
        _candidateConfirmCount = 0;
      }
    } else {
      _candidateFlow = next;
      _candidateConfirmCount = 1;
    }
    return _flowState;
  }

  /// Peukert-compensated backup runtime predictor.
  static BackupRuntimePrediction predictRuntime({
    required BatterySocEstimate socEstimate,
    required BatteryConfig config,
    required double acLoadWatts,
    double solarPowerWatts = 0.0,
    double? recentAvgInverterWatts,
    double? customReserveSoc,
  }) {
    final soc = socEstimate.soc;
    if (soc == null || !socEstimate.isAvailable) {
      return const BackupRuntimePrediction(
        expectedHours: null,
        bestCaseHours: null,
        worstCaseHours: null,
        usableEnergyKwh: 0,
        netDischargeWatts: 0,
        grossDcLoadWatts: 0,
        solarContributionWatts: 0,
        confidence: RuntimeConfidence.insufficientData,
        explanation: 'Waiting for valid battery voltage measurement.',
      );
    }

    final reserve = (customReserveSoc ?? config.safeReserveSoc).clamp(
      0.15,
      0.85,
    );
    final usableSoc = math.max(0.0, soc - reserve);
    final nominalKwh = (12.0 * config.capacityAh) / 1000.0;
    final usableKwh = usableSoc * nominalKwh * config.inverterEfficiency;

    final effectiveAcLoad = acLoadWatts > 5.0
        ? acLoadWatts
        : (recentAvgInverterWatts ?? 0.0);
    if (effectiveAcLoad <= 5.0) {
      return BackupRuntimePrediction(
        expectedHours: null,
        bestCaseHours: null,
        worstCaseHours: null,
        usableEnergyKwh: usableKwh,
        netDischargeWatts: 0,
        grossDcLoadWatts: 0,
        solarContributionWatts: solarPowerWatts * 0.92,
        confidence: RuntimeConfidence.insufficientData,
        explanation:
            'No active inverter AC load detected to project backup duration.',
      );
    }

    if (usableSoc <= 0.01) {
      return BackupRuntimePrediction(
        expectedHours: 0.0,
        bestCaseHours: 0.0,
        worstCaseHours: 0.0,
        usableEnergyKwh: 0.0,
        netDischargeWatts: effectiveAcLoad / config.inverterEfficiency,
        grossDcLoadWatts: effectiveAcLoad / config.inverterEfficiency,
        solarContributionWatts: solarPowerWatts * 0.92,
        confidence: socEstimate.confidence == SocConfidence.low
            ? RuntimeConfidence.low
            : RuntimeConfidence.medium,
        explanation:
            'Battery is at or below your ${(reserve * 100).round()}% reserve floor.',
      );
    }

    final vBatt =
        (socEstimate.restingEquivalentVoltage ?? socEstimate.rawVoltage ?? 12.2)
            .clamp(10.5, 13.8);
    final grossDcWatts = effectiveAcLoad / config.inverterEfficiency;
    final solarDcWatts = solarPowerWatts * 0.92;
    final netDischargeW = math.max(0.0, grossDcWatts - solarDcWatts);

    if (netDischargeW <= 5.0) {
      return BackupRuntimePrediction(
        expectedHours: double.infinity,
        bestCaseHours: double.infinity,
        worstCaseHours: null,
        usableEnergyKwh: usableKwh,
        netDischargeWatts: 0,
        grossDcLoadWatts: grossDcWatts,
        solarContributionWatts: solarDcWatts,
        confidence: RuntimeConfidence.medium,
        explanation:
            'Solar input currently covers the confirmed inverter load.',
      );
    }

    // Peukert formula: t = H * (C / (I * H))^k * usableSoc
    const ratedHours = 20.0;
    double peukertHours(double currentAmps, double kExp) {
      if (currentAmps <= 0.05) return 999.0;
      final fullHours =
          ratedHours *
          math.pow(config.capacityAh / (currentAmps * ratedHours), kExp);
      return (fullHours * usableSoc).clamp(0.0, 200.0);
    }

    final iExpected = netDischargeW / vBatt;
    final k = config.peukertExponent.clamp(1.0, 1.45);
    final expected = peukertHours(iExpected, k);
    final best = peukertHours(iExpected * 0.85, math.max(1.02, k - 0.04));
    final worst = peukertHours(iExpected * 1.20, math.min(1.45, k + 0.06));

    final RuntimeConfidence conf;
    if (socEstimate.isStale || socEstimate.confidence == SocConfidence.low) {
      conf = RuntimeConfidence.low;
    } else if (socEstimate.confidence == SocConfidence.high &&
        acLoadWatts > 5.0) {
      conf = RuntimeConfidence.high;
    } else {
      conf = RuntimeConfidence.medium;
    }

    return BackupRuntimePrediction(
      expectedHours: expected,
      bestCaseHours: best,
      worstCaseHours: worst,
      usableEnergyKwh: usableKwh,
      netDischargeWatts: netDischargeW,
      grossDcLoadWatts: grossDcWatts,
      solarContributionWatts: solarDcWatts,
      confidence: conf,
      explanation:
          'Peukert k=${k.toStringAsFixed(2)} on ${config.capacityAh.round()}Ah bank down to ${(reserve * 100).round()}% reserve.',
    );
  }
}
