import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/models/solar_telemetry.dart';
import '../../domain/services/kseb_tariff_engine.dart';
import '../services/supabase_service.dart';
import 'battery_config_provider.dart';

class TariffSettingsState {
  final KsebTariffSchedule schedule;
  final BillingCycleType billingCycle;
  final ConnectionPhase connectionPhase;
  final double sanctionedLoadKw;
  final PzemCircuitRole pzemCircuitRole;
  final DateTime cycleStartDate; // IST wall-clock calendar date
  final double meterMultiplier;
  final double nlPrevReading;
  final double nlCurrReading;
  final double opPrevReading;
  final double opCurrReading;
  final double pkPrevReading;
  final double pkCurrReading;
  final bool meterRolloverEnabled;
  final double manualAdjustmentKwh;
  final double additionalChargesRs;
  final double arrearsRs;
  final double latePaymentInterestRs;
  final List<KsebBillRecord> billHistory;

  const TariffSettingsState({
    required this.schedule,
    this.billingCycle = BillingCycleType.bimonthly,
    this.connectionPhase = ConnectionPhase.singlePhase,
    this.sanctionedLoadKw = 3.0,
    this.pzemCircuitRole = PzemCircuitRole.inverterOutput,
    required this.cycleStartDate,
    this.meterMultiplier = 1.0,
    this.nlPrevReading = 7227,
    this.nlCurrReading = 7227,
    this.opPrevReading = 7282,
    this.opCurrReading = 7282,
    this.pkPrevReading = 3370,
    this.pkCurrReading = 3370,
    this.meterRolloverEnabled = false,
    this.manualAdjustmentKwh = 0.0,
    this.additionalChargesRs = 0.0,
    this.arrearsRs = 0.0,
    this.latePaymentInterestRs = 0.0,
    this.billHistory = const [],
  });

  factory TariffSettingsState.defaults() => TariffSettingsState(
    schedule: KsebTariffSchedule.ksercDec2024(),
    cycleStartDate: DateTime(2026, 11, 9),
    billHistory: [KsebBillRecord.referenceNov2026()],
  );

  KsebBillRecord? get latestPreviousBill =>
      billHistory.isEmpty ? null : billHistory.first;

  ({
    bool allValid,
    double nlKwh,
    double opKwh,
    double pkKwh,
    List<String> errors,
  })
  evaluateManualMeter() {
    final nl = MeterZoneReading(
      previousReading: nlPrevReading,
      currentReading: nlCurrReading,
      meterMultiplier: meterMultiplier,
      meterReplacedOrRollover: meterRolloverEnabled,
    ).compute();
    final op = MeterZoneReading(
      previousReading: opPrevReading,
      currentReading: opCurrReading,
      meterMultiplier: meterMultiplier,
      meterReplacedOrRollover: meterRolloverEnabled,
    ).compute();
    final pk = MeterZoneReading(
      previousReading: pkPrevReading,
      currentReading: pkCurrReading,
      meterMultiplier: meterMultiplier,
      meterReplacedOrRollover: meterRolloverEnabled,
    ).compute();

    final errors = <String>[
      if (nl.error != null) 'NL meter: ${nl.error}',
      if (op.error != null) 'OP meter: ${op.error}',
      if (pk.error != null) 'PK meter: ${pk.error}',
    ];
    return (
      allValid: nl.valid && op.valid && pk.valid,
      nlKwh: nl.consumptionKwh + manualAdjustmentKwh,
      opKwh: op.consumptionKwh,
      pkKwh: pk.consumptionKwh,
      errors: errors,
    );
  }

  TariffSettingsState copyWith({
    KsebTariffSchedule? schedule,
    BillingCycleType? billingCycle,
    ConnectionPhase? connectionPhase,
    double? sanctionedLoadKw,
    PzemCircuitRole? pzemCircuitRole,
    DateTime? cycleStartDate,
    double? meterMultiplier,
    double? nlPrevReading,
    double? nlCurrReading,
    double? opPrevReading,
    double? opCurrReading,
    double? pkPrevReading,
    double? pkCurrReading,
    bool? meterRolloverEnabled,
    double? manualAdjustmentKwh,
    double? additionalChargesRs,
    double? arrearsRs,
    double? latePaymentInterestRs,
    List<KsebBillRecord>? billHistory,
  }) {
    return TariffSettingsState(
      schedule: schedule ?? this.schedule,
      billingCycle: billingCycle ?? this.billingCycle,
      connectionPhase: connectionPhase ?? this.connectionPhase,
      sanctionedLoadKw: sanctionedLoadKw ?? this.sanctionedLoadKw,
      pzemCircuitRole: pzemCircuitRole ?? this.pzemCircuitRole,
      cycleStartDate: cycleStartDate ?? this.cycleStartDate,
      meterMultiplier: meterMultiplier ?? this.meterMultiplier,
      nlPrevReading: nlPrevReading ?? this.nlPrevReading,
      nlCurrReading: nlCurrReading ?? this.nlCurrReading,
      opPrevReading: opPrevReading ?? this.opPrevReading,
      opCurrReading: opCurrReading ?? this.opCurrReading,
      pkPrevReading: pkPrevReading ?? this.pkPrevReading,
      pkCurrReading: pkCurrReading ?? this.pkCurrReading,
      meterRolloverEnabled: meterRolloverEnabled ?? this.meterRolloverEnabled,
      manualAdjustmentKwh: manualAdjustmentKwh ?? this.manualAdjustmentKwh,
      additionalChargesRs: additionalChargesRs ?? this.additionalChargesRs,
      arrearsRs: arrearsRs ?? this.arrearsRs,
      latePaymentInterestRs:
          latePaymentInterestRs ?? this.latePaymentInterestRs,
      billHistory: billHistory ?? this.billHistory,
    );
  }
}

class TariffSettingsNotifier extends AsyncNotifier<TariffSettingsState> {
  static const _kPrefsKey = 'keravolt_tariff_settings_v1';

  @override
  Future<TariffSettingsState> build() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kPrefsKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final j = jsonDecode(raw) as Map<String, dynamic>;
        final def = TariffSettingsState.defaults();
        return TariffSettingsState(
          schedule: j['schedule'] is Map
              ? KsebTariffSchedule.fromJson(
                  Map<String, dynamic>.from(j['schedule'] as Map),
                )
              : def.schedule,
          billingCycle: BillingCycleType.values.firstWhere(
            (e) => e.name == j['billing_cycle'],
            orElse: () => def.billingCycle,
          ),
          connectionPhase: ConnectionPhase.values.firstWhere(
            (e) => e.name == j['connection_phase'],
            orElse: () => def.connectionPhase,
          ),
          sanctionedLoadKw:
              (j['sanctioned_load_kw'] as num?)?.toDouble() ?? 3.0,
          pzemCircuitRole: PzemCircuitRole.values.firstWhere(
            (e) => e.name == j['pzem_role'],
            orElse: () => PzemCircuitRole.inverterOutput,
          ),
          cycleStartDate:
              DateTime.tryParse(j['cycle_start']?.toString() ?? '') ??
              def.cycleStartDate,
          meterMultiplier: (j['meter_multiplier'] as num?)?.toDouble() ?? 1.0,
          nlPrevReading: (j['nl_prev'] as num?)?.toDouble() ?? 7227,
          nlCurrReading: (j['nl_curr'] as num?)?.toDouble() ?? 7227,
          opPrevReading: (j['op_prev'] as num?)?.toDouble() ?? 7282,
          opCurrReading: (j['op_curr'] as num?)?.toDouble() ?? 7282,
          pkPrevReading: (j['pk_prev'] as num?)?.toDouble() ?? 3370,
          pkCurrReading: (j['pk_curr'] as num?)?.toDouble() ?? 3370,
          meterRolloverEnabled: j['rollover'] == true,
          manualAdjustmentKwh: (j['manual_adj_kwh'] as num?)?.toDouble() ?? 0.0,
          additionalChargesRs: (j['add_charges_rs'] as num?)?.toDouble() ?? 0.0,
          arrearsRs: (j['arrears_rs'] as num?)?.toDouble() ?? 0.0,
          latePaymentInterestRs:
              (j['late_interest_rs'] as num?)?.toDouble() ?? 0.0,
          billHistory: j['bills'] is String
              ? KsebBillRecord.decodeList(j['bills'] as String)
              : def.billHistory,
        );
      } catch (_) {}
    }
    return TariffSettingsState.defaults();
  }

  Future<void> save(TariffSettingsState next) async {
    state = AsyncData(next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _kPrefsKey,
      jsonEncode({
        'schedule': next.schedule.toJson(),
        'billing_cycle': next.billingCycle.name,
        'connection_phase': next.connectionPhase.name,
        'sanctioned_load_kw': next.sanctionedLoadKw,
        'pzem_role': next.pzemCircuitRole.name,
        'cycle_start': next.cycleStartDate.toIso8601String(),
        'meter_multiplier': next.meterMultiplier,
        'nl_prev': next.nlPrevReading,
        'nl_curr': next.nlCurrReading,
        'op_prev': next.opPrevReading,
        'op_curr': next.opCurrReading,
        'pk_prev': next.pkPrevReading,
        'pk_curr': next.pkCurrReading,
        'rollover': next.meterRolloverEnabled,
        'manual_adj_kwh': next.manualAdjustmentKwh,
        'add_charges_rs': next.additionalChargesRs,
        'arrears_rs': next.arrearsRs,
        'late_interest_rs': next.latePaymentInterestRs,
        'bills': KsebBillRecord.encodeList(next.billHistory),
      }),
    );
  }

  Future<void> addBillRecord(KsebBillRecord record) async {
    final cur = state.value ?? TariffSettingsState.defaults();
    final updated = [
      record,
      ...cur.billHistory.where((b) => b.id != record.id),
    ];
    await save(cur.copyWith(billHistory: updated));
  }
}

final tariffSettingsProvider =
    AsyncNotifierProvider<TariffSettingsNotifier, TariffSettingsState>(
      TariffSettingsNotifier.new,
    );

/// Telemetry consumption integrated across the active billing cycle broken down by ToD period.
class CycleTelemetryConsumption {
  final double acNlKwh;
  final double acOpKwh;
  final double acPkKwh;
  final double acTotalKwh;
  final double ksebNlKwh;
  final double ksebOpKwh;
  final double ksebPkKwh;
  final double ksebTotalKwh;
  final double solarKwh;
  final double coveragePct;
  final DateTime fromIst;
  final DateTime toIst;

  const CycleTelemetryConsumption({
    required this.acNlKwh,
    required this.acOpKwh,
    required this.acPkKwh,
    required this.acTotalKwh,
    required this.ksebNlKwh,
    required this.ksebOpKwh,
    required this.ksebPkKwh,
    required this.ksebTotalKwh,
    required this.solarKwh,
    required this.coveragePct,
    required this.fromIst,
    required this.toIst,
  });

  const CycleTelemetryConsumption.empty(this.fromIst, this.toIst)
    : acNlKwh = 0,
      acOpKwh = 0,
      acPkKwh = 0,
      acTotalKwh = 0,
      ksebNlKwh = 0,
      ksebOpKwh = 0,
      ksebPkKwh = 0,
      ksebTotalKwh = 0,
      solarKwh = 0,
      coveragePct = 0;
}

final cycleTelemetryConsumptionProvider =
    FutureProvider<CycleTelemetryConsumption>((ref) async {
      final deviceId = await ref.watch(activeDeviceIdProvider.future);
      final settings =
          ref.watch(tariffSettingsProvider).value ??
          TariffSettingsState.defaults();
      final ksebThreshold = ref.watch(gridVoltageThresholdProvider);
      final config =
          ref.watch(batteryConfigProvider).value ?? const BatteryConfig();

      final fromIst = DateTime(
        settings.cycleStartDate.year,
        settings.cycleStartDate.month,
        settings.cycleStartDate.day,
      );
      final nowUtc = DateTime.now().toUtc();
      final toIst = nowUtc.add(KsebTodPeriod.istOffset);

      if (deviceId == null) {
        return CycleTelemetryConsumption.empty(fromIst, toIst);
      }

      final fromUtc = DateTime.utc(
        fromIst.year,
        fromIst.month,
        fromIst.day,
      ).subtract(KsebTodPeriod.istOffset);

      try {
        final res = await Supabase.instance.client
            .rpc(
              'get_energy_analytics',
              params: {
                'p_device_id': deviceId,
                'p_from': fromUtc.toIso8601String(),
                'p_to': nowUtc.toIso8601String(),
                'p_kseb_threshold': ksebThreshold,
                'p_max_gap_seconds': config.maxIntegrationGapSeconds,
                'p_tz': 'Asia/Kolkata',
              },
            )
            .timeout(const Duration(seconds: 10));

        if (res is Map) {
          return CycleTelemetryConsumption(
            acNlKwh: (res['ac_nl_kwh'] as num?)?.toDouble() ?? 0.0,
            acOpKwh: (res['ac_op_kwh'] as num?)?.toDouble() ?? 0.0,
            acPkKwh: (res['ac_pk_kwh'] as num?)?.toDouble() ?? 0.0,
            acTotalKwh: (res['ac_total_kwh'] as num?)?.toDouble() ?? 0.0,
            ksebNlKwh: (res['kseb_nl_kwh'] as num?)?.toDouble() ?? 0.0,
            ksebOpKwh: (res['kseb_op_kwh'] as num?)?.toDouble() ?? 0.0,
            ksebPkKwh: (res['kseb_pk_kwh'] as num?)?.toDouble() ?? 0.0,
            ksebTotalKwh: (res['kseb_grid_kwh'] as num?)?.toDouble() ?? 0.0,
            solarKwh: (res['solar_kwh'] as num?)?.toDouble() ?? 0.0,
            coveragePct: (res['coverage_pct'] as num?)?.toDouble() ?? 0.0,
            fromIst: fromIst,
            toIst: toIst,
          );
        }
      } catch (_) {}
      return CycleTelemetryConsumption.empty(fromIst, toIst);
    });
