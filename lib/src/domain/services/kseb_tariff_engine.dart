import 'dart:convert';

/// Active KSEB domestic Time-of-Day window in IST (`Asia/Kolkata`).
enum KsebTodPeriod {
  normal('NL / T1', 'Normal', 6, 18, 0.90),
  peak('PK / T2', 'Peak', 18, 22, 1.25),
  offPeak('OP / T3', 'Off-Peak', 22, 6, 1.00);

  final String code;
  final String label;
  final int startHourIst;
  final int endHourIst;
  final double defaultMultiplier;

  const KsebTodPeriod(
    this.code,
    this.label,
    this.startHourIst,
    this.endHourIst,
    this.defaultMultiplier,
  );

  static const Duration istOffset = Duration(hours: 5, minutes: 30);

  /// Classifies any instant in IST (`UTC+05:30`), independent of OS timezone.
  static KsebTodPeriod atInstant(DateTime instant) {
    final ist = instant.toUtc().add(istOffset);
    final h = ist.hour;
    if (h >= 6 && h < 18) return KsebTodPeriod.normal;
    if (h >= 18 && h < 22) return KsebTodPeriod.peak;
    return KsebTodPeriod.offPeak;
  }

  static ({KsebTodPeriod period, KsebTodPeriod nextPeriod, Duration remaining})
  statusAt(DateTime instant) {
    final ist = instant.toUtc().add(istOffset);
    final current = atInstant(instant);
    final DateTime boundaryIst;
    final KsebTodPeriod next;
    switch (current) {
      case KsebTodPeriod.normal:
        boundaryIst = DateTime.utc(ist.year, ist.month, ist.day, 18);
        next = KsebTodPeriod.peak;
      case KsebTodPeriod.peak:
        boundaryIst = DateTime.utc(ist.year, ist.month, ist.day, 22);
        next = KsebTodPeriod.offPeak;
      case KsebTodPeriod.offPeak:
        boundaryIst = ist.hour >= 22
            ? DateTime.utc(ist.year, ist.month, ist.day + 1, 6)
            : DateTime.utc(ist.year, ist.month, ist.day, 6);
        next = KsebTodPeriod.normal;
    }
    final remaining = boundaryIst.difference(
      DateTime.utc(
        ist.year,
        ist.month,
        ist.day,
        ist.hour,
        ist.minute,
        ist.second,
      ),
    );
    return (
      period: current,
      nextPeriod: next,
      remaining: remaining.isNegative ? Duration.zero : remaining,
    );
  }
}

enum BillingCycleType {
  bimonthly(2, 60, 'Bimonthly (2 months)'),
  monthly(1, 30, 'Monthly (1 month)');

  final int months;
  final int nominalDays;
  final String label;

  const BillingCycleType(this.months, this.nominalDays, this.label);
}

enum ConnectionPhase {
  singlePhase('Single phase'),
  threePhase('Three phase');

  final String label;
  const ConnectionPhase(this.label);
}

enum TodEligibilityMode {
  autoByThreshold('Auto (>250 kWh/mo threshold)'),
  alwaysEnabled('Always apply ToD'),
  disabled('Standard non-ToD');

  final String label;
  const TodEligibilityMode(this.label);
}

enum PzemCircuitRole {
  inverterOutput(
    'Inverter output',
    'PZEM measures loads supplied through the inverter output (includes battery backup draws and bypass; whole-house main or outside circuits are NOT included).',
  ),
  gridInput(
    'KSEB grid input',
    'PZEM monitors the KSEB AC supply entering the monitored circuit.',
  ),
  otherCircuit(
    'Other sub-circuit',
    'PZEM monitors a sub-circuit; compare directly against KSEB meter readings for authoritative billing.',
  );

  final String label;
  final String limitationNote;
  const PzemCircuitRole(this.label, this.limitationNote);
}

class KsebTariffSlab {
  final double upToMonthlyKwh; // double.infinity for final open-ended band
  final double energyRateRs;
  final double fixedChargeSinglePhaseMonthlyRs;
  final double fixedChargeThreePhaseMonthlyRs;

  const KsebTariffSlab({
    required this.upToMonthlyKwh,
    required this.energyRateRs,
    required this.fixedChargeSinglePhaseMonthlyRs,
    required this.fixedChargeThreePhaseMonthlyRs,
  });

  double fixedChargeMonthly(ConnectionPhase phase) =>
      phase == ConnectionPhase.singlePhase
      ? fixedChargeSinglePhaseMonthlyRs
      : fixedChargeThreePhaseMonthlyRs;

  Map<String, dynamic> toJson() => {
    'up_to_monthly_kwh': upToMonthlyKwh.isFinite ? upToMonthlyKwh : null,
    'energy_rate_rs': energyRateRs,
    'fixed_1ph_monthly_rs': fixedChargeSinglePhaseMonthlyRs,
    'fixed_3ph_monthly_rs': fixedChargeThreePhaseMonthlyRs,
  };

  factory KsebTariffSlab.fromJson(Map<String, dynamic> j) => KsebTariffSlab(
    upToMonthlyKwh:
        (j['up_to_monthly_kwh'] as num?)?.toDouble() ?? double.infinity,
    energyRateRs: (j['energy_rate_rs'] as num).toDouble(),
    fixedChargeSinglePhaseMonthlyRs: (j['fixed_1ph_monthly_rs'] as num)
        .toDouble(),
    fixedChargeThreePhaseMonthlyRs: (j['fixed_3ph_monthly_rs'] as num)
        .toDouble(),
  );
}

class KsebTariffSchedule {
  final String id;
  final String name;
  final DateTime effectiveFrom;
  final DateTime effectiveTo;
  final double telescopicMonthlyLimitKwh;
  final double todMonthlyThresholdKwh;
  final TodEligibilityMode todMode;
  final double nlMultiplier;
  final double opMultiplier;
  final double pkMultiplier;
  final List<KsebTariffSlab> telescopicSlabs;
  final List<KsebTariffSlab> nonTelescopicSlabs;
  final double electricityDutyFraction; // 0.10 = 10%
  final double fuelSurchargePerKwhRs;
  final double meterRentMonthlyRs;
  final bool roundFinalToRupee;

  const KsebTariffSchedule({
    required this.id,
    required this.name,
    required this.effectiveFrom,
    required this.effectiveTo,
    this.telescopicMonthlyLimitKwh = 250.0,
    this.todMonthlyThresholdKwh = 250.0,
    this.todMode = TodEligibilityMode.autoByThreshold,
    this.nlMultiplier = 0.90,
    this.opMultiplier = 1.00,
    this.pkMultiplier = 1.25,
    required this.telescopicSlabs,
    required this.nonTelescopicSlabs,
    this.electricityDutyFraction = 0.10,
    this.fuelSurchargePerKwhRs = 0.0,
    this.meterRentMonthlyRs = 6.0,
    this.roundFinalToRupee = true,
  });

  /// Official KSERC Domestic LT-I schedule (Order dated 05.12.2024, OP No. 18/2023,
  /// clarified 03.01.2025, effective 05.12.2024 to 31.03.2027).
  /// Default fuel surcharge is ₹0.00/kWh unless configured for a specific bill period.
  factory KsebTariffSchedule.ksercDec2024({
    double fuelSurchargePerKwhRs = 0.0,
    double meterRentMonthlyRs = 6.0,
  }) {
    return KsebTariffSchedule(
      id: 'kserc_lt1_2024_12',
      name: 'KSERC LT-I Domestic (Eff. 05 Dec 2024)',
      effectiveFrom: DateTime.utc(2024, 12, 5),
      effectiveTo: DateTime.utc(2027, 3, 31),
      telescopicMonthlyLimitKwh: 250.0,
      todMonthlyThresholdKwh: 250.0,
      todMode: TodEligibilityMode.autoByThreshold,
      nlMultiplier: 0.90,
      opMultiplier: 1.00,
      pkMultiplier: 1.25,
      electricityDutyFraction: 0.10,
      fuelSurchargePerKwhRs: fuelSurchargePerKwhRs,
      meterRentMonthlyRs: meterRentMonthlyRs,
      telescopicSlabs: const [
        KsebTariffSlab(
          upToMonthlyKwh: 50,
          energyRateRs: 3.35,
          fixedChargeSinglePhaseMonthlyRs: 50,
          fixedChargeThreePhaseMonthlyRs: 130,
        ),
        KsebTariffSlab(
          upToMonthlyKwh: 100,
          energyRateRs: 4.25,
          fixedChargeSinglePhaseMonthlyRs: 85,
          fixedChargeThreePhaseMonthlyRs: 175,
        ),
        KsebTariffSlab(
          upToMonthlyKwh: 150,
          energyRateRs: 5.35,
          fixedChargeSinglePhaseMonthlyRs: 105,
          fixedChargeThreePhaseMonthlyRs: 205,
        ),
        KsebTariffSlab(
          upToMonthlyKwh: 200,
          energyRateRs: 7.20,
          fixedChargeSinglePhaseMonthlyRs: 140,
          fixedChargeThreePhaseMonthlyRs: 215,
        ),
        KsebTariffSlab(
          upToMonthlyKwh: 250,
          energyRateRs: 8.50,
          fixedChargeSinglePhaseMonthlyRs: 160,
          fixedChargeThreePhaseMonthlyRs: 235,
        ),
      ],
      nonTelescopicSlabs: const [
        KsebTariffSlab(
          upToMonthlyKwh: 300,
          energyRateRs: 6.75,
          fixedChargeSinglePhaseMonthlyRs: 220,
          fixedChargeThreePhaseMonthlyRs: 240,
        ),
        KsebTariffSlab(
          upToMonthlyKwh: 350,
          energyRateRs: 7.60,
          fixedChargeSinglePhaseMonthlyRs: 240,
          fixedChargeThreePhaseMonthlyRs: 250,
        ),
        KsebTariffSlab(
          upToMonthlyKwh: 400,
          energyRateRs: 7.95,
          fixedChargeSinglePhaseMonthlyRs: 260,
          fixedChargeThreePhaseMonthlyRs: 260,
        ),
        KsebTariffSlab(
          upToMonthlyKwh: 500,
          energyRateRs: 8.25,
          fixedChargeSinglePhaseMonthlyRs: 285,
          fixedChargeThreePhaseMonthlyRs: 285,
        ),
        KsebTariffSlab(
          upToMonthlyKwh: double.infinity,
          energyRateRs: 9.20,
          fixedChargeSinglePhaseMonthlyRs: 310,
          fixedChargeThreePhaseMonthlyRs: 310,
        ),
      ],
    );
  }

  KsebTariffSchedule copyWith({
    String? id,
    String? name,
    DateTime? effectiveFrom,
    DateTime? effectiveTo,
    double? telescopicMonthlyLimitKwh,
    double? todMonthlyThresholdKwh,
    TodEligibilityMode? todMode,
    double? nlMultiplier,
    double? opMultiplier,
    double? pkMultiplier,
    List<KsebTariffSlab>? telescopicSlabs,
    List<KsebTariffSlab>? nonTelescopicSlabs,
    double? electricityDutyFraction,
    double? fuelSurchargePerKwhRs,
    double? meterRentMonthlyRs,
    bool? roundFinalToRupee,
  }) {
    return KsebTariffSchedule(
      id: id ?? this.id,
      name: name ?? this.name,
      effectiveFrom: effectiveFrom ?? this.effectiveFrom,
      effectiveTo: effectiveTo ?? this.effectiveTo,
      telescopicMonthlyLimitKwh:
          telescopicMonthlyLimitKwh ?? this.telescopicMonthlyLimitKwh,
      todMonthlyThresholdKwh:
          todMonthlyThresholdKwh ?? this.todMonthlyThresholdKwh,
      todMode: todMode ?? this.todMode,
      nlMultiplier: nlMultiplier ?? this.nlMultiplier,
      opMultiplier: opMultiplier ?? this.opMultiplier,
      pkMultiplier: pkMultiplier ?? this.pkMultiplier,
      telescopicSlabs: telescopicSlabs ?? this.telescopicSlabs,
      nonTelescopicSlabs: nonTelescopicSlabs ?? this.nonTelescopicSlabs,
      electricityDutyFraction:
          electricityDutyFraction ?? this.electricityDutyFraction,
      fuelSurchargePerKwhRs:
          fuelSurchargePerKwhRs ?? this.fuelSurchargePerKwhRs,
      meterRentMonthlyRs: meterRentMonthlyRs ?? this.meterRentMonthlyRs,
      roundFinalToRupee: roundFinalToRupee ?? this.roundFinalToRupee,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'effective_from': effectiveFrom.toIso8601String(),
    'effective_to': effectiveTo.toIso8601String(),
    'telescopic_limit_monthly': telescopicMonthlyLimitKwh,
    'tod_threshold_monthly': todMonthlyThresholdKwh,
    'tod_mode': todMode.name,
    'nl_mult': nlMultiplier,
    'op_mult': opMultiplier,
    'pk_mult': pkMultiplier,
    'telescopic_slabs': telescopicSlabs.map((e) => e.toJson()).toList(),
    'non_telescopic_slabs': nonTelescopicSlabs.map((e) => e.toJson()).toList(),
    'duty_fraction': electricityDutyFraction,
    'fuel_surcharge_per_kwh': fuelSurchargePerKwhRs,
    'meter_rent_monthly': meterRentMonthlyRs,
    'round_final_rupee': roundFinalToRupee,
  };

  factory KsebTariffSchedule.fromJson(Map<String, dynamic> j) {
    final def = KsebTariffSchedule.ksercDec2024();
    return KsebTariffSchedule(
      id: j['id'] as String? ?? def.id,
      name: j['name'] as String? ?? def.name,
      effectiveFrom:
          DateTime.tryParse(j['effective_from']?.toString() ?? '') ??
          def.effectiveFrom,
      effectiveTo:
          DateTime.tryParse(j['effective_to']?.toString() ?? '') ??
          def.effectiveTo,
      telescopicMonthlyLimitKwh:
          (j['telescopic_limit_monthly'] as num?)?.toDouble() ??
          def.telescopicMonthlyLimitKwh,
      todMonthlyThresholdKwh:
          (j['tod_threshold_monthly'] as num?)?.toDouble() ??
          def.todMonthlyThresholdKwh,
      todMode: TodEligibilityMode.values.firstWhere(
        (m) => m.name == j['tod_mode'],
        orElse: () => def.todMode,
      ),
      nlMultiplier: (j['nl_mult'] as num?)?.toDouble() ?? def.nlMultiplier,
      opMultiplier: (j['op_mult'] as num?)?.toDouble() ?? def.opMultiplier,
      pkMultiplier: (j['pk_mult'] as num?)?.toDouble() ?? def.pkMultiplier,
      telescopicSlabs:
          (j['telescopic_slabs'] as List?)
              ?.map(
                (e) => KsebTariffSlab.fromJson(
                  Map<String, dynamic>.from(e as Map),
                ),
              )
              .toList() ??
          def.telescopicSlabs,
      nonTelescopicSlabs:
          (j['non_telescopic_slabs'] as List?)
              ?.map(
                (e) => KsebTariffSlab.fromJson(
                  Map<String, dynamic>.from(e as Map),
                ),
              )
              .toList() ??
          def.nonTelescopicSlabs,
      electricityDutyFraction:
          (j['duty_fraction'] as num?)?.toDouble() ??
          def.electricityDutyFraction,
      fuelSurchargePerKwhRs:
          (j['fuel_surcharge_per_kwh'] as num?)?.toDouble() ??
          def.fuelSurchargePerKwhRs,
      meterRentMonthlyRs:
          (j['meter_rent_monthly'] as num?)?.toDouble() ??
          def.meterRentMonthlyRs,
      roundFinalToRupee:
          (j['round_final_rupee'] as bool?) ?? def.roundFinalToRupee,
    );
  }
}

class MeterZoneReading {
  final double previousReading;
  final double currentReading;
  final double meterMultiplier;
  final bool meterReplacedOrRollover;
  final double rolloverModulus; // e.g. 10000 or 100000 if rollover
  final double manualAdjustmentKwh;

  const MeterZoneReading({
    required this.previousReading,
    required this.currentReading,
    this.meterMultiplier = 1.0,
    this.meterReplacedOrRollover = false,
    this.rolloverModulus = 100000.0,
    this.manualAdjustmentKwh = 0.0,
  });

  ({bool valid, double consumptionKwh, String? error}) compute() {
    if (!previousReading.isFinite ||
        !currentReading.isFinite ||
        previousReading < 0 ||
        currentReading < 0 ||
        meterMultiplier <= 0) {
      return (
        valid: false,
        consumptionKwh: 0.0,
        error: 'Meter readings must be finite non-negative numbers.',
      );
    }
    if (currentReading >= previousReading) {
      final raw =
          (currentReading - previousReading) * meterMultiplier +
          manualAdjustmentKwh;
      return (
        valid: raw >= 0,
        consumptionKwh: raw < 0 ? 0.0 : raw,
        error: raw < 0 ? 'Adjustment caused negative consumption.' : null,
      );
    }
    if (!meterReplacedOrRollover) {
      return (
        valid: false,
        consumptionKwh: 0.0,
        error:
            'Current reading ($currentReading) is lower than previous ($previousReading). Enable rollover/meter-replacement if the register reset.',
      );
    }
    // Rollover when counter wrapped cleanly, or replaced counter starting from 0
    final delta =
        currentReading <= rolloverModulus * 0.25 &&
            previousReading >= rolloverModulus * 0.75
        ? (rolloverModulus - previousReading) + currentReading
        : currentReading;
    final total = delta * meterMultiplier + manualAdjustmentKwh;
    return (
      valid: total >= 0,
      consumptionKwh: total < 0 ? 0.0 : total,
      error: total < 0 ? 'Adjustment caused negative consumption.' : null,
    );
  }
}

class KsebBillRecord {
  final String id;
  final DateTime periodStart;
  final DateTime periodEnd;
  final double nlUnits;
  final double opUnits;
  final double pkUnits;
  final double? nlPrev;
  final double? nlCurr;
  final double? opPrev;
  final double? opCurr;
  final double? pkPrev;
  final double? pkCurr;
  final double totalAmountRs;
  final double? latePaymentInterestRs;
  final String note;

  const KsebBillRecord({
    required this.id,
    required this.periodStart,
    required this.periodEnd,
    required this.nlUnits,
    required this.opUnits,
    required this.pkUnits,
    this.nlPrev,
    this.nlCurr,
    this.opPrev,
    this.opCurr,
    this.pkPrev,
    this.pkCurr,
    required this.totalAmountRs,
    this.latePaymentInterestRs,
    this.note = '',
  });

  double get totalUnits => nlUnits + opUnits + pkUnits;

  /// Reference household bill: 9 Sep 2026 to 9 Nov 2026 (503 kWh -> ₹4,176 / ₹4,188).
  factory KsebBillRecord.referenceNov2026() => KsebBillRecord(
    id: 'ref_2026_11',
    periodStart: DateTime(2026, 9, 9),
    periodEnd: DateTime(2026, 11, 9),
    nlPrev: 6973,
    nlCurr: 7227,
    nlUnits: 254,
    opPrev: 7118,
    opCurr: 7282,
    opUnits: 164,
    pkPrev: 3285,
    pkCurr: 3370,
    pkUnits: 85,
    totalAmountRs: 4176.0,
    latePaymentInterestRs: 12.0,
    note: 'Actual KSEB LT-I Bimonthly Reference Bill (Sanctioned 3 kW)',
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'period_start': periodStart.toIso8601String(),
    'period_end': periodEnd.toIso8601String(),
    'nl_units': nlUnits,
    'op_units': opUnits,
    'pk_units': pkUnits,
    'nl_prev': nlPrev,
    'nl_curr': nlCurr,
    'op_prev': opPrev,
    'op_curr': opCurr,
    'pk_prev': pkPrev,
    'pk_curr': pkCurr,
    'total_amount_rs': totalAmountRs,
    'late_interest_rs': latePaymentInterestRs,
    'note': note,
  };

  factory KsebBillRecord.fromJson(Map<String, dynamic> j) => KsebBillRecord(
    id: j['id'] as String,
    periodStart: DateTime.parse(j['period_start'] as String),
    periodEnd: DateTime.parse(j['period_end'] as String),
    nlUnits: (j['nl_units'] as num).toDouble(),
    opUnits: (j['op_units'] as num).toDouble(),
    pkUnits: (j['pk_units'] as num).toDouble(),
    nlPrev: (j['nl_prev'] as num?)?.toDouble(),
    nlCurr: (j['nl_curr'] as num?)?.toDouble(),
    opPrev: (j['op_prev'] as num?)?.toDouble(),
    opCurr: (j['op_curr'] as num?)?.toDouble(),
    pkPrev: (j['pk_prev'] as num?)?.toDouble(),
    pkCurr: (j['pk_curr'] as num?)?.toDouble(),
    totalAmountRs: (j['total_amount_rs'] as num).toDouble(),
    latePaymentInterestRs: (j['late_interest_rs'] as num?)?.toDouble(),
    note: j['note'] as String? ?? '',
  );

  static String encodeList(List<KsebBillRecord> items) =>
      jsonEncode([for (final b in items) b.toJson()]);

  static List<KsebBillRecord> decodeList(String raw) {
    final decoded = jsonDecode(raw) as List;
    return [
      for (final m in decoded)
        KsebBillRecord.fromJson(Map<String, dynamic>.from(m as Map)),
    ];
  }
}

class KsebBillCalculation {
  final double nlUnits;
  final double opUnits;
  final double pkUnits;
  final double totalUnits;
  final double monthlyAverageUnits;
  final bool isTelescopic;
  final bool isTodApplied;
  final String slabLabel;
  final double? rulingBaseRateRs;
  final double? nlEffectiveRateRs;
  final double? opEffectiveRateRs;
  final double? pkEffectiveRateRs;
  final double nlEnergyChargeRs;
  final double opEnergyChargeRs;
  final double pkEnergyChargeRs;
  final double energyChargeRs;
  final double electricityDutyRs;
  final double fuelSurchargeRs;
  final double fixedChargeRs;
  final double meterRentRs;
  final double additionalChargesRs;
  final double arrearsRs;
  final double preRoundTotalRs;
  final double roundOffRs;
  final double finalBillAmountRs;
  final double latePaymentInterestRs;
  final double totalPayableIncludingInterestRs;
  final bool isWithinScheduleEffectiveDates;
  final List<SlabCliffProximity> cliffProximity;

  const KsebBillCalculation({
    required this.nlUnits,
    required this.opUnits,
    required this.pkUnits,
    required this.totalUnits,
    required this.monthlyAverageUnits,
    required this.isTelescopic,
    required this.isTodApplied,
    required this.slabLabel,
    required this.rulingBaseRateRs,
    required this.nlEffectiveRateRs,
    required this.opEffectiveRateRs,
    required this.pkEffectiveRateRs,
    required this.nlEnergyChargeRs,
    required this.opEnergyChargeRs,
    required this.pkEnergyChargeRs,
    required this.energyChargeRs,
    required this.electricityDutyRs,
    required this.fuelSurchargeRs,
    required this.fixedChargeRs,
    required this.meterRentRs,
    required this.additionalChargesRs,
    required this.arrearsRs,
    required this.preRoundTotalRs,
    required this.roundOffRs,
    required this.finalBillAmountRs,
    required this.latePaymentInterestRs,
    required this.totalPayableIncludingInterestRs,
    required this.isWithinScheduleEffectiveDates,
    required this.cliffProximity,
  });
}

class SlabCliffProximity {
  final double monthlyThresholdKwh;
  final double cycleThresholdKwh;
  final double remainingKwh;
  final String targetBandLabel;
  final double estimatedJumpRs;

  const SlabCliffProximity({
    required this.monthlyThresholdKwh,
    required this.cycleThresholdKwh,
    required this.remainingKwh,
    required this.targetBandLabel,
    required this.estimatedJumpRs,
  });
}

class KsebTariffEngine {
  const KsebTariffEngine._();

  static double round2(double value) => (value * 100.0).round() / 100.0;

  static KsebBillCalculation calculate({
    required double nlUnits,
    required double opUnits,
    required double pkUnits,
    required KsebTariffSchedule schedule,
    BillingCycleType cycle = BillingCycleType.bimonthly,
    ConnectionPhase phase = ConnectionPhase.singlePhase,
    DateTime? billingDate,
    double? fuelSurchargeOverridePerKwhRs,
    double? meterRentOverrideTotalRs,
    double additionalChargesRs = 0.0,
    double arrearsRs = 0.0,
    double latePaymentInterestRs = 0.0,
  }) {
    final safeNl = nlUnits < 0 ? 0.0 : nlUnits;
    final safeOp = opUnits < 0 ? 0.0 : opUnits;
    final safePk = pkUnits < 0 ? 0.0 : pkUnits;
    final total = safeNl + safeOp + safePk;
    final months = cycle.months.toDouble();
    final monthlyAvg = total / months;

    final isTelescopic =
        monthlyAvg <= schedule.telescopicMonthlyLimitKwh + 1e-9;

    final bool applyTod;
    switch (schedule.todMode) {
      case TodEligibilityMode.alwaysEnabled:
        applyTod = true;
      case TodEligibilityMode.disabled:
        applyTod = false;
      case TodEligibilityMode.autoByThreshold:
        applyTod = monthlyAvg > schedule.todMonthlyThresholdKwh + 1e-9;
    }

    double nlCostRaw = 0.0;
    double opCostRaw = 0.0;
    double pkCostRaw = 0.0;
    double energyChargeRaw = 0.0;
    double? rulingRate;
    double? nlRate;
    double? opRate;
    double? pkRate;
    double fixedMonthlyRs = 0.0;
    String slabLabel;

    if (isTelescopic) {
      var remainingMonthly = monthlyAvg;
      var prevLimit = 0.0;
      KsebTariffSlab matchedSlab = schedule.telescopicSlabs.last;
      for (final slab in schedule.telescopicSlabs) {
        final width = (slab.upToMonthlyKwh - prevLimit).clamp(
          0.0,
          double.infinity,
        );
        final usedInSlabMonthly = remainingMonthly.clamp(0.0, width);
        if (usedInSlabMonthly > 0) {
          energyChargeRaw += usedInSlabMonthly * months * slab.energyRateRs;
          matchedSlab = slab;
        }
        remainingMonthly -= usedInSlabMonthly;
        prevLimit = slab.upToMonthlyKwh;
        if (monthlyAvg <= slab.upToMonthlyKwh + 1e-9) {
          matchedSlab = slab;
          break;
        }
      }
      fixedMonthlyRs = matchedSlab.fixedChargeMonthly(phase);
      final upper = matchedSlab.upToMonthlyKwh.isFinite
          ? matchedSlab.upToMonthlyKwh.round()
          : 250;
      slabLabel = 'Telescopic 0–$upper units/mo';
      if (total > 0) {
        // Proportional attribute to ToD periods if ToD forced; normally telescopic uses blended avg
        nlCostRaw = energyChargeRaw * (safeNl / total);
        opCostRaw = energyChargeRaw * (safeOp / total);
        pkCostRaw = energyChargeRaw * (safePk / total);
      }
    } else {
      KsebTariffSlab selected = schedule.nonTelescopicSlabs.last;
      var bandStart = schedule.telescopicMonthlyLimitKwh.round() + 1;
      for (final slab in schedule.nonTelescopicSlabs) {
        if (monthlyAvg <= slab.upToMonthlyKwh + 1e-9) {
          selected = slab;
          break;
        }
        if (slab.upToMonthlyKwh.isFinite) {
          bandStart = slab.upToMonthlyKwh.round() + 1;
        }
      }
      rulingRate = selected.energyRateRs;
      fixedMonthlyRs = selected.fixedChargeMonthly(phase);
      slabLabel = selected.upToMonthlyKwh.isFinite
          ? 'Non-telescopic $bandStart–${selected.upToMonthlyKwh.round()} units/mo'
          : 'Non-telescopic >${bandStart - 1} units/mo';

      if (applyTod) {
        nlRate = rulingRate * schedule.nlMultiplier;
        opRate = rulingRate * schedule.opMultiplier;
        pkRate = rulingRate * schedule.pkMultiplier;
        nlCostRaw = safeNl * nlRate;
        opCostRaw = safeOp * opRate;
        pkCostRaw = safePk * pkRate;
        energyChargeRaw = nlCostRaw + opCostRaw + pkCostRaw;
      } else {
        nlRate = rulingRate;
        opRate = rulingRate;
        pkRate = rulingRate;
        nlCostRaw = safeNl * rulingRate;
        opCostRaw = safeOp * rulingRate;
        pkCostRaw = safePk * rulingRate;
        energyChargeRaw = total * rulingRate;
      }
    }

    final energyCharge = round2(energyChargeRaw);
    final duty = round2(energyCharge * schedule.electricityDutyFraction);
    final fuelRate =
        fuelSurchargeOverridePerKwhRs ?? schedule.fuelSurchargePerKwhRs;
    final fuelSurcharge = round2(total * fuelRate);
    final fixedCharge = round2(fixedMonthlyRs * months);
    final meterRent = round2(
      meterRentOverrideTotalRs ?? (schedule.meterRentMonthlyRs * months),
    );
    final addCharges = round2(additionalChargesRs);
    final safeArrears = round2(arrearsRs);

    final preRound = round2(
      energyCharge +
          duty +
          fuelSurcharge +
          fixedCharge +
          meterRent +
          addCharges +
          safeArrears,
    );
    final finalBill = schedule.roundFinalToRupee
        ? preRound.roundToDouble()
        : preRound;
    final roundOff = round2(finalBill - preRound);
    final interest = round2(latePaymentInterestRs);
    final totalWithInterest = round2(finalBill + interest);

    final checkDate = (billingDate ?? DateTime.now()).toUtc();
    final inWindow =
        !checkDate.isBefore(schedule.effectiveFrom) &&
        !checkDate.isAfter(schedule.effectiveTo.add(const Duration(days: 1)));

    // Compute exact upcoming non-telescopic slab cliff warnings via tariff engine
    final cliffs = _computeCliffProximity(
      safeNl: safeNl,
      safeOp: safeOp,
      safePk: safePk,
      schedule: schedule,
      cycle: cycle,
      phase: phase,
      fuelRate: fuelRate,
      meterRent: meterRent,
      currentBillRs: finalBill,
    );

    return KsebBillCalculation(
      nlUnits: safeNl,
      opUnits: safeOp,
      pkUnits: safePk,
      totalUnits: total,
      monthlyAverageUnits: monthlyAvg,
      isTelescopic: isTelescopic,
      isTodApplied: applyTod,
      slabLabel: slabLabel,
      rulingBaseRateRs: rulingRate,
      nlEffectiveRateRs: nlRate,
      opEffectiveRateRs: opRate,
      pkEffectiveRateRs: pkRate,
      nlEnergyChargeRs: round2(nlCostRaw),
      opEnergyChargeRs: round2(opCostRaw),
      pkEnergyChargeRs: round2(pkCostRaw),
      energyChargeRs: energyCharge,
      electricityDutyRs: duty,
      fuelSurchargeRs: fuelSurcharge,
      fixedChargeRs: fixedCharge,
      meterRentRs: meterRent,
      additionalChargesRs: addCharges,
      arrearsRs: safeArrears,
      preRoundTotalRs: preRound,
      roundOffRs: roundOff,
      finalBillAmountRs: finalBill,
      latePaymentInterestRs: interest,
      totalPayableIncludingInterestRs: totalWithInterest,
      isWithinScheduleEffectiveDates: inWindow,
      cliffProximity: cliffs,
    );
  }

  /// Calculates actual rupee savings (including duty & slab impact) from shifting
  /// [shiftKwh] from Peak (`18:00-22:00`) to Normal (`06:00-18:00`) or Off-Peak (`22:00-06:00`).
  static ({double toNormalRs, double toOffPeakRs}) calculateShiftSavings({
    required double nlUnits,
    required double opUnits,
    required double pkUnits,
    required double shiftKwh,
    required KsebTariffSchedule schedule,
    BillingCycleType cycle = BillingCycleType.bimonthly,
    ConnectionPhase phase = ConnectionPhase.singlePhase,
  }) {
    final transferable = shiftKwh.clamp(0.0, pkUnits);
    if (transferable <= 0.0) {
      return (toNormalRs: 0.0, toOffPeakRs: 0.0);
    }
    final baseline = calculate(
      nlUnits: nlUnits,
      opUnits: opUnits,
      pkUnits: pkUnits,
      schedule: schedule,
      cycle: cycle,
      phase: phase,
    );
    final shiftedNl = calculate(
      nlUnits: nlUnits + transferable,
      opUnits: opUnits,
      pkUnits: pkUnits - transferable,
      schedule: schedule,
      cycle: cycle,
      phase: phase,
    );
    final shiftedOp = calculate(
      nlUnits: nlUnits,
      opUnits: opUnits + transferable,
      pkUnits: pkUnits - transferable,
      schedule: schedule,
      cycle: cycle,
      phase: phase,
    );
    return (
      toNormalRs: round2(
        (baseline.preRoundTotalRs - shiftedNl.preRoundTotalRs).clamp(0.0, 1e6),
      ),
      toOffPeakRs: round2(
        (baseline.preRoundTotalRs - shiftedOp.preRoundTotalRs).clamp(0.0, 1e6),
      ),
    );
  }

  static List<SlabCliffProximity> _computeCliffProximity({
    required double safeNl,
    required double safeOp,
    required double safePk,
    required KsebTariffSchedule schedule,
    required BillingCycleType cycle,
    required ConnectionPhase phase,
    required double fuelRate,
    required double meterRent,
    required double currentBillRs,
  }) {
    final total = safeNl + safeOp + safePk;
    final months = cycle.months.toDouble();
    final monthlyAvg = total / months;
    final thresholds = <double>[
      schedule.telescopicMonthlyLimitKwh,
      for (final s in schedule.nonTelescopicSlabs)
        if (s.upToMonthlyKwh.isFinite) s.upToMonthlyKwh,
    ];

    final out = <SlabCliffProximity>[];
    for (final mLimit in thresholds) {
      final cycleLimit = mLimit * months;
      if (total > cycleLimit) continue;
      final remaining = cycleLimit - total;
      if (remaining > 80.0 && out.isNotEmpty) continue;

      final probeAdd = remaining + 1.0;
      final nlFrac = total > 0 ? safeNl / total : 0.50;
      final opFrac = total > 0 ? safeOp / total : 0.33;
      final pkFrac = total > 0 ? safePk / total : 0.17;

      final nextTotal = _quickBillPreRound(
        nl: safeNl + probeAdd * nlFrac,
        op: safeOp + probeAdd * opFrac,
        pk: safePk + probeAdd * pkFrac,
        schedule: schedule,
        cycle: cycle,
        phase: phase,
        fuelRate: fuelRate,
        meterRent: meterRent,
      );
      final jump = round2((nextTotal - currentBillRs).clamp(0.0, 1e6));
      out.add(
        SlabCliffProximity(
          monthlyThresholdKwh: mLimit,
          cycleThresholdKwh: cycleLimit,
          remainingKwh: remaining,
          targetBandLabel: monthlyAvg <= mLimit
              ? '>${mLimit.round()} u/mo (${cycleLimit.round()} u cycle)'
              : 'Next band',
          estimatedJumpRs: jump,
        ),
      );
      if (out.length >= 2) break;
    }
    return out;
  }

  static double _quickBillPreRound({
    required double nl,
    required double op,
    required double pk,
    required KsebTariffSchedule schedule,
    required BillingCycleType cycle,
    required ConnectionPhase phase,
    required double fuelRate,
    required double meterRent,
  }) {
    final total = nl + op + pk;
    final months = cycle.months.toDouble();
    final monthlyAvg = total / months;
    if (monthlyAvg <= schedule.telescopicMonthlyLimitKwh + 1e-9) {
      var rem = monthlyAvg;
      var prev = 0.0;
      var e = 0.0;
      var matched = schedule.telescopicSlabs.last;
      for (final s in schedule.telescopicSlabs) {
        final w = (s.upToMonthlyKwh - prev).clamp(0.0, double.infinity);
        final used = rem.clamp(0.0, w);
        e += used * months * s.energyRateRs;
        rem -= used;
        prev = s.upToMonthlyKwh;
        if (monthlyAvg <= s.upToMonthlyKwh + 1e-9) {
          matched = s;
          break;
        }
      }
      final ec = round2(e);
      return round2(
        ec +
            round2(ec * schedule.electricityDutyFraction) +
            round2(total * fuelRate) +
            round2(matched.fixedChargeMonthly(phase) * months) +
            meterRent,
      );
    }

    var selected = schedule.nonTelescopicSlabs.last;
    for (final s in schedule.nonTelescopicSlabs) {
      if (monthlyAvg <= s.upToMonthlyKwh + 1e-9) {
        selected = s;
        break;
      }
    }
    final rate = selected.energyRateRs;
    final applyTod =
        schedule.todMode == TodEligibilityMode.alwaysEnabled ||
        (schedule.todMode == TodEligibilityMode.autoByThreshold &&
            monthlyAvg > schedule.todMonthlyThresholdKwh + 1e-9);
    final eRaw = applyTod
        ? (nl * rate * schedule.nlMultiplier +
              op * rate * schedule.opMultiplier +
              pk * rate * schedule.pkMultiplier)
        : total * rate;
    final ec = round2(eRaw);
    return round2(
      ec +
          round2(ec * schedule.electricityDutyFraction) +
          round2(total * fuelRate) +
          round2(selected.fixedChargeMonthly(phase) * months) +
          meterRent,
    );
  }

  /// Evaluates today's running variable energy cost (NL + OP + PK + duty + fuel)
  /// strictly separated from full-cycle bimonthly fixed charges and meter rent.
  static DailyRunningCostResult calculateDailyRunningCost({
    required double todayNlUnits,
    required double todayOpUnits,
    required double todayPkUnits,
    required KsebTariffSchedule schedule,
    BillingCycleType cycle = BillingCycleType.bimonthly,
    ConnectionPhase phase = ConnectionPhase.singlePhase,
    double? referenceCycleMonthlyAvgUnits,
    String slabSourceLabel = 'Estimated slab',
  }) {
    final safeNl = todayNlUnits < 0 ? 0.0 : todayNlUnits;
    final safeOp = todayOpUnits < 0 ? 0.0 : todayOpUnits;
    final safePk = todayPkUnits < 0 ? 0.0 : todayPkUnits;
    final total = safeNl + safeOp + safePk;

    // Resolve marginal rate & slab from reference monthly average (projected or prev bill),
    // falling back to lowest telescopic only when no higher reference exists.
    final refMonthly = (referenceCycleMonthlyAvgUnits ?? (total * 30.0)).clamp(
      0.0,
      1e6,
    );
    final isTelescopic =
        refMonthly <= schedule.telescopicMonthlyLimitKwh + 1e-9;
    final applyTod =
        schedule.todMode == TodEligibilityMode.alwaysEnabled ||
        (schedule.todMode == TodEligibilityMode.autoByThreshold &&
            refMonthly > schedule.todMonthlyThresholdKwh + 1e-9);

    double nlRate;
    double opRate;
    double pkRate;
    double? rulingBaseRate;
    double fixedMonthly;
    String slabLabel;

    if (isTelescopic) {
      KsebTariffSlab matched = schedule.telescopicSlabs.first;
      var lower = 0;
      for (final s in schedule.telescopicSlabs) {
        matched = s;
        if (refMonthly <= s.upToMonthlyKwh + 1e-9) break;
        if (s.upToMonthlyKwh.isFinite) {
          lower = s.upToMonthlyKwh.round();
        }
      }
      rulingBaseRate = matched.energyRateRs;
      nlRate = rulingBaseRate;
      opRate = rulingBaseRate;
      pkRate = rulingBaseRate;
      fixedMonthly = matched.fixedChargeMonthly(phase);
      final upper = matched.upToMonthlyKwh.isFinite
          ? matched.upToMonthlyKwh.round()
          : 250;
      slabLabel = 'Telescopic $lower–$upper u/mo';
    } else {
      KsebTariffSlab selected = schedule.nonTelescopicSlabs.last;
      var bandStart = schedule.telescopicMonthlyLimitKwh.round() + 1;
      for (final s in schedule.nonTelescopicSlabs) {
        if (refMonthly <= s.upToMonthlyKwh + 1e-9) {
          selected = s;
          break;
        }
        if (s.upToMonthlyKwh.isFinite) {
          bandStart = s.upToMonthlyKwh.round() + 1;
        }
      }
      rulingBaseRate = selected.energyRateRs;
      fixedMonthly = selected.fixedChargeMonthly(phase);
      slabLabel = selected.upToMonthlyKwh.isFinite
          ? 'Non-telescopic $bandStart–${selected.upToMonthlyKwh.round()} u/mo'
          : 'Non-telescopic >${bandStart - 1} u/mo';

      if (applyTod) {
        nlRate = rulingBaseRate * schedule.nlMultiplier;
        opRate = rulingBaseRate * schedule.opMultiplier;
        pkRate = rulingBaseRate * schedule.pkMultiplier;
      } else {
        nlRate = rulingBaseRate;
        opRate = rulingBaseRate;
        pkRate = rulingBaseRate;
      }
    }

    final nlCost = round2(safeNl * nlRate);
    final opCost = round2(safeOp * opRate);
    final pkCost = round2(safePk * pkRate);
    final energyCost = round2(nlCost + opCost + pkCost);
    final duty = round2(energyCost * schedule.electricityDutyFraction);
    final fuel = round2(total * schedule.fuelSurchargePerKwhRs);
    final variableTotal = round2(energyCost + duty + fuel);

    final nominalDays = cycle.nominalDays.toDouble();
    final cycleFixed = fixedMonthly * cycle.months;
    final cycleRent = schedule.meterRentMonthlyRs * cycle.months;
    final proratedDailyFixed = round2(cycleFixed / nominalDays);
    final proratedDailyRent = round2(cycleRent / nominalDays);

    return DailyRunningCostResult(
      nlUnits: safeNl,
      opUnits: safeOp,
      pkUnits: safePk,
      totalUnits: total,
      nlEffectiveRateRs: nlRate,
      opEffectiveRateRs: opRate,
      pkEffectiveRateRs: pkRate,
      nlEnergyChargeRs: nlCost,
      opEnergyChargeRs: opCost,
      pkEnergyChargeRs: pkCost,
      energyChargeRs: energyCost,
      electricityDutyRs: duty,
      fuelSurchargeRs: fuel,
      variableTotalRs: variableTotal,
      proratedDailyFixedChargeRs: proratedDailyFixed,
      proratedDailyMeterRentRs: proratedDailyRent,
      totalWithProratedFixedRs: round2(
        variableTotal + proratedDailyFixed + proratedDailyRent,
      ),
      isTodApplied: applyTod,
      slabLabel: slabLabel,
      slabSourceLabel: slabSourceLabel,
      rulingBaseRateRs: rulingBaseRate,
    );
  }

  /// Evaluates separated Today Cost, Cycle-to-Date Accrued Cost, and
  /// Projected Final Cycle Bill without mixing daily consumption with
  /// unprorated bimonthly fixed charges or treating missing days as 0 kWh.
  static CycleBillingEvaluation evaluateCycleBilling({
    required BillingCycleType cycle,
    required ConnectionPhase phase,
    required KsebTariffSchedule schedule,
    required double measuredCycleNlUnits,
    required double measuredCycleOpUnits,
    required double measuredCyclePkUnits,
    required double todayNlUnits,
    required double todayOpUnits,
    required double todayPkUnits,
    required int totalElapsedCycleDays,
    required int validObservedDays,
    required double observedDayEquivalents,
    required int missingOrLegacyDays,
    required bool usingManualMeter,
    KsebBillRecord? previousBill,
    double additionalChargesRs = 0.0,
    double arrearsRs = 0.0,
    double latePaymentInterestRs = 0.0,
  }) {
    final prevMonthlyAvg = previousBill != null
        ? previousBill.totalUnits / cycle.months
        : null;

    if (usingManualMeter) {
      final manualFull = calculate(
        nlUnits: measuredCycleNlUnits,
        opUnits: measuredCycleOpUnits,
        pkUnits: measuredCyclePkUnits,
        schedule: schedule,
        cycle: cycle,
        phase: phase,
        additionalChargesRs: additionalChargesRs,
        arrearsRs: arrearsRs,
        latePaymentInterestRs: latePaymentInterestRs,
      );
      final refAvg = manualFull.monthlyAverageUnits > 0
          ? manualFull.monthlyAverageUnits
          : prevMonthlyAvg;
      final todayCost = calculateDailyRunningCost(
        todayNlUnits: todayNlUnits,
        todayOpUnits: todayOpUnits,
        todayPkUnits: todayPkUnits,
        schedule: schedule,
        cycle: cycle,
        phase: phase,
        referenceCycleMonthlyAvgUnits: refAvg,
        slabSourceLabel: manualFull.monthlyAverageUnits > 0
            ? 'Current manual meter slab'
            : (prevMonthlyAvg != null
                  ? 'Prev. bill slab (${previousBill!.totalUnits.toStringAsFixed(0)} u)'
                  : 'Default base slab'),
      );
      return CycleBillingEvaluation(
        projectionStatus: CycleProjectionStatus.authoritativeManualMeter,
        todayCost: todayCost,
        cycleAccruedEnergyAndTaxesRs: round2(
          manualFull.energyChargeRs +
              manualFull.electricityDutyRs +
              manualFull.fuelSurchargeRs,
        ),
        cycleProratedFixedAndRentRs: round2(
          manualFull.fixedChargeRs + manualFull.meterRentRs,
        ),
        cycleToDateTotalRs: manualFull.finalBillAmountRs,
        fullCycleCalculation: manualFull,
        projectedFinalBill: manualFull,
        observedDailyAvgKwh: validObservedDays > 0
            ? manualFull.totalUnits /
                  totalElapsedCycleDays.clamp(1, cycle.nominalDays)
            : null,
        insufficientDataReason: null,
      );
    }

    // Telemetry mode: check if sufficient cycle days were actually observed.
    // Missing or legacy_summary_only days must NEVER be averaged as 0 kWh!
    final sufficientTelemetry =
        validObservedDays >= 3 && observedDayEquivalents >= 2.5;
    final cycleMeasuredTotal =
        measuredCycleNlUnits + measuredCycleOpUnits + measuredCyclePkUnits;

    if (!sufficientTelemetry) {
      final todayCost = calculateDailyRunningCost(
        todayNlUnits: todayNlUnits,
        todayOpUnits: todayOpUnits,
        todayPkUnits: todayPkUnits,
        schedule: schedule,
        cycle: cycle,
        phase: phase,
        referenceCycleMonthlyAvgUnits: prevMonthlyAvg,
        slabSourceLabel: prevMonthlyAvg != null
            ? 'Prev. bill slab (${previousBill!.totalUnits.toStringAsFixed(0)} u)'
            : 'Baseline slab (insufficient cycle history)',
      );
      final cycleAccrued = calculateDailyRunningCost(
        todayNlUnits: measuredCycleNlUnits,
        todayOpUnits: measuredCycleOpUnits,
        todayPkUnits: measuredCyclePkUnits,
        schedule: schedule,
        cycle: cycle,
        phase: phase,
        referenceCycleMonthlyAvgUnits: prevMonthlyAvg,
        slabSourceLabel: todayCost.slabSourceLabel,
      );
      final prorateDays = totalElapsedCycleDays.clamp(1, cycle.nominalDays);
      final proratedFixedAndRent = round2(
        (cycleAccrued.proratedDailyFixedChargeRs +
                cycleAccrued.proratedDailyMeterRentRs) *
            prorateDays,
      );
      final obsAvg = observedDayEquivalents >= 0.25
          ? cycleMeasuredTotal / observedDayEquivalents
          : null;

      return CycleBillingEvaluation(
        projectionStatus: CycleProjectionStatus.insufficientData,
        todayCost: todayCost,
        cycleAccruedEnergyAndTaxesRs: cycleAccrued.variableTotalRs,
        cycleProratedFixedAndRentRs: proratedFixedAndRent,
        cycleToDateTotalRs: round2(
          cycleAccrued.variableTotalRs + proratedFixedAndRent,
        ),
        fullCycleCalculation: null,
        projectedFinalBill: null,
        observedDailyAvgKwh: obsAvg,
        insufficientDataReason:
            'Insufficient cycle history ($validObservedDays/${totalElapsedCycleDays}d measured; $missingOrLegacyDays days missing or summary-only). Missing days are not counted as 0 kWh. Collect ≥3 days of telemetry or enter KSEB meter readings.',
      );
    }

    // Reliable telemetry (>=3 observed days, using ONLY observed days as denominator!)
    final projScale = cycle.nominalDays / observedDayEquivalents;
    final projectedFull = calculate(
      nlUnits: measuredCycleNlUnits * projScale,
      opUnits: measuredCycleOpUnits * projScale,
      pkUnits: measuredCyclePkUnits * projScale,
      schedule: schedule,
      cycle: cycle,
      phase: phase,
      additionalChargesRs: additionalChargesRs,
      arrearsRs: arrearsRs,
      latePaymentInterestRs: latePaymentInterestRs,
    );

    final todayCost = calculateDailyRunningCost(
      todayNlUnits: todayNlUnits,
      todayOpUnits: todayOpUnits,
      todayPkUnits: todayPkUnits,
      schedule: schedule,
      cycle: cycle,
      phase: phase,
      referenceCycleMonthlyAvgUnits: projectedFull.monthlyAverageUnits,
      slabSourceLabel: 'Projected cycle slab',
    );
    final cycleAccrued = calculateDailyRunningCost(
      todayNlUnits: measuredCycleNlUnits,
      todayOpUnits: measuredCycleOpUnits,
      todayPkUnits: measuredCyclePkUnits,
      schedule: schedule,
      cycle: cycle,
      phase: phase,
      referenceCycleMonthlyAvgUnits: projectedFull.monthlyAverageUnits,
      slabSourceLabel: 'Projected cycle slab',
    );
    final prorateFraction =
        (totalElapsedCycleDays.clamp(1, cycle.nominalDays)) / cycle.nominalDays;
    final proratedFixedAndRent = round2(
      (projectedFull.fixedChargeRs + projectedFull.meterRentRs) *
          prorateFraction,
    );

    return CycleBillingEvaluation(
      projectionStatus: CycleProjectionStatus.reliableTelemetry,
      todayCost: todayCost,
      cycleAccruedEnergyAndTaxesRs: cycleAccrued.variableTotalRs,
      cycleProratedFixedAndRentRs: proratedFixedAndRent,
      cycleToDateTotalRs: round2(
        cycleAccrued.variableTotalRs + proratedFixedAndRent,
      ),
      fullCycleCalculation: projectedFull,
      projectedFinalBill: projectedFull,
      observedDailyAvgKwh: cycleMeasuredTotal / observedDayEquivalents,
      insufficientDataReason: null,
    );
  }
}

enum CycleProjectionStatus {
  authoritativeManualMeter,
  reliableTelemetry,
  insufficientData,
}

class DailyRunningCostResult {
  final double nlUnits;
  final double opUnits;
  final double pkUnits;
  final double totalUnits;
  final double nlEffectiveRateRs;
  final double opEffectiveRateRs;
  final double pkEffectiveRateRs;
  final double nlEnergyChargeRs;
  final double opEnergyChargeRs;
  final double pkEnergyChargeRs;
  final double energyChargeRs;
  final double electricityDutyRs;
  final double fuelSurchargeRs;
  final double variableTotalRs;
  final double proratedDailyFixedChargeRs;
  final double proratedDailyMeterRentRs;
  final double totalWithProratedFixedRs;
  final bool isTodApplied;
  final String slabLabel;
  final String slabSourceLabel;
  final double? rulingBaseRateRs;

  const DailyRunningCostResult({
    required this.nlUnits,
    required this.opUnits,
    required this.pkUnits,
    required this.totalUnits,
    required this.nlEffectiveRateRs,
    required this.opEffectiveRateRs,
    required this.pkEffectiveRateRs,
    required this.nlEnergyChargeRs,
    required this.opEnergyChargeRs,
    required this.pkEnergyChargeRs,
    required this.energyChargeRs,
    required this.electricityDutyRs,
    required this.fuelSurchargeRs,
    required this.variableTotalRs,
    required this.proratedDailyFixedChargeRs,
    required this.proratedDailyMeterRentRs,
    required this.totalWithProratedFixedRs,
    required this.isTodApplied,
    required this.slabLabel,
    required this.slabSourceLabel,
    required this.rulingBaseRateRs,
  });
}

class CycleBillingEvaluation {
  final CycleProjectionStatus projectionStatus;
  final DailyRunningCostResult todayCost;
  final double cycleAccruedEnergyAndTaxesRs;
  final double cycleProratedFixedAndRentRs;
  final double cycleToDateTotalRs;
  final KsebBillCalculation? fullCycleCalculation;
  final KsebBillCalculation? projectedFinalBill;
  final double? observedDailyAvgKwh;
  final String? insufficientDataReason;

  const CycleBillingEvaluation({
    required this.projectionStatus,
    required this.todayCost,
    required this.cycleAccruedEnergyAndTaxesRs,
    required this.cycleProratedFixedAndRentRs,
    required this.cycleToDateTotalRs,
    required this.fullCycleCalculation,
    required this.projectedFinalBill,
    required this.observedDailyAvgKwh,
    required this.insufficientDataReason,
  });
}
